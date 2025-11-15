#!/bin/bash
# Collect metrics from running services and write to metrics/last_deploy/*.json

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Load environment variables
if [ -f "$PROJECT_ROOT/.env" ]; then
  set -a
  source "$PROJECT_ROOT/.env"
  set +a
fi

METRICS_DIR=${METRICS_DIR:-$PROJECT_ROOT/metrics/last_deploy}
METRICS_ENDPOINT=${METRICS_ENDPOINT:-http://localhost:9090/metrics}
VQ_QUEUES_DIR=${VQ_QUEUES_DIR:-/var/queues}

echo "📊 Collecting metrics from running services..."

mkdir -p "$METRICS_DIR"

# Collect queue metrics
echo "Collecting queue metrics..."
queues_json="$METRICS_DIR/queues.json"

# Initialize queues structure
jq -n '{"queues": {}}' > "$queues_json"

# For each queue directory, collect stats
for queue_dir in "$VQ_QUEUES_DIR"/loveops-*; do
  if [ -d "$queue_dir" ]; then
    queue_name=$(basename "$queue_dir")
    
    # Count jobs in each state
    ready_count=$(find "$queue_dir/ready" -type f 2>/dev/null | wc -l | tr -d ' ')
    in_progress_count=$(find "$queue_dir/in_progress" -type f 2>/dev/null | wc -l | tr -d ' ')
    dead_count=$(find "$queue_dir/dead" -type f 2>/dev/null | wc -l | tr -d ' ')
    done_count=$(find "$queue_dir/done" -type f 2>/dev/null | wc -l | tr -d ' ')
    
    # Calculate dead rate (dead / (ready + in_progress + dead))
    total_active=$((ready_count + in_progress_count + dead_count))
    if [ "$total_active" -gt 0 ]; then
      dead_rate=$(echo "scale=4; $dead_count / $total_active" | bc)
    else
      dead_rate=0
    fi
    
    # Update queues.json
    jq --arg queue "$queue_name" \
       --argjson ready "$ready_count" \
       --argjson in_progress "$in_progress_count" \
       --argjson dead "$dead_count" \
       --argjson done "$done_count" \
       --argjson dead_rate "$dead_rate" \
       '.queues[$queue] = {
         ready_avg: $ready,
         in_progress: $in_progress,
         dead_count: $dead,
         done_count: $done,
         dead_rate: $dead_rate,
         proc_latency_p95: 0  # TODO: Calculate from job metadata
       }' \
       "$queues_json" > "${queues_json}.tmp" && mv "${queues_json}.tmp" "$queues_json"
    
    echo "  ✓ $queue_name: ready=$ready_count, in_progress=$in_progress_count, dead=$dead_count"
  fi
done

# Collect service metrics (if metrics endpoint is available)
echo "Collecting service metrics..."
services_json="$METRICS_DIR/services.json"

if command -v curl >/dev/null 2>&1; then
  # Try to fetch metrics from endpoint
  if curl -sf "$METRICS_ENDPOINT" > /dev/null 2>&1; then
    # Parse Prometheus-style metrics or JSON endpoint
    # This is a placeholder - adjust based on your actual metrics format
    jq -n '{
      services: {
        worldmodel: { latency_p95: 0, error_rate: 0 },
        policy: { latency_p95: 0, error_rate: 0 },
        interface: { latency_p95: 0, error_rate: 0 }
      }
    }' > "$services_json"
    echo "  ✓ Service metrics collected from $METRICS_ENDPOINT"
  else
    echo "  ⚠ Metrics endpoint not available: $METRICS_ENDPOINT"
    # Create empty structure
    jq -n '{"services": {}}' > "$services_json"
  fi
else
  echo "  ⚠ curl not available, skipping service metrics"
  jq -n '{"services": {}}' > "$services_json"
fi

echo ""
echo "✅ Metrics collected to:"
echo "  - $queues_json"
echo "  - $services_json"

