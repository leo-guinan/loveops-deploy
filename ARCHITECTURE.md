# LoveOps Deployment Architecture

## Overview

`loveops-deploy` is the orchestration layer that wires together three LoveOps services using VibeQueue as a file-based message bus, with an AI-driven deployment pipeline that optimizes queue worker counts based on metrics.

## Components

### 1. Service Repositories (Git Submodules)

- **loveops-world-model** - Rhizome event log service
- **loveops-policies** - Matching, coaching, safety engines
- **loveops-views** - User-facing API/UI

These are checked out as git submodules in `repos/`.

### 2. Queue System (VibeQueue)

File-based message queues connecting services:

```
/var/queues/
├── loveops-events-ingest/     # Events → World Model
│   ├── ready/
│   ├── in_progress/
│   ├── scheduled/
│   ├── dead/
│   └── done/
├── loveops-policy-matching/    # Matching requests → Policy
├── loveops-policy-coaching/   # Coaching requests → Policy
├── loveops-notifications/      # Notifications → Interface
└── loveops-metrics/            # Metrics → Collector
```

### 3. Handler Scripts

Pure Unix scripts that:
- Read job JSON from stdin
- Call appropriate service HTTP endpoints
- Exit 0 on success, non-zero on failure

Located in `scripts/handlers/`, deployed to `/usr/local/bin/`.

### 4. Deployment Configuration

**`deployment/queues.yml`** - Declarative queue definitions:
- Queue names and paths
- Handler scripts
- Worker counts and parameters (batch size, timeouts, retries)

**`deployment/docker-compose.yml`** - Docker Compose configuration:
- Service containers (worldmodel, policy, interface)
- VibeQueue worker containers (one per queue)
- Network and volume definitions

**`deployment/systemd/`** - Systemd override configs for bare-metal deployment

### 5. AI Orchestrator

**`ai/orchestrator.ts`** - AI-driven deployment pipeline:

1. **Pull Latest Code**
   - Updates git submodules
   - Checks out latest main branches

2. **Collect Metrics**
   - Reads `metrics/last_deploy/queues.json` (queue depths, dead rates)
   - Reads `metrics/last_deploy/services.json` (latencies, errors)

3. **AI Planning**
   - Calls LLM (OpenAI/Anthropic) with:
     - Current queue configuration
     - Last deployment metrics
   - LLM recommends:
     - Worker count adjustments
     - Batch size optimizations
     - Timeout adjustments
     - Retry policy changes

4. **Generate Configs**
   - Updates `deployment/queues.yml` with AI recommendations
   - Runs `scripts/generate-config.ts` to regenerate:
     - `docker-compose.yml` worker services
     - Systemd override configs

5. **Deploy**
   - Runs `scripts/apply-config.sh` to:
     - Build Docker images
     - Start/restart services
     - Reload systemd units

### 6. Utility Scripts

**`scripts/bootstrap.sh`** - Initial setup:
- Installs VibeQueue (if needed)
- Creates queue directories
- Installs handler scripts
- Sets up metrics directory

**`scripts/generate-config.ts`** - Config generation:
- Reads `queues.yml`
- Generates Docker Compose worker services
- Generates systemd override configs

**`scripts/collect-metrics.sh`** - Metrics collection:
- Scans queue directories for job counts
- Calculates dead letter rates
- Fetches service metrics (if endpoint available)
- Writes JSON to `metrics/last_deploy/`

**`scripts/apply-config.sh`** - Deployment:
- Docker Compose mode: builds and starts containers
- Systemd mode: reloads daemon and restarts workers

## Data Flow

### Event Ingestion

```
User Action (Views/Interface API)
  ↓ HTTP POST
Views Service
  ↓ Enqueue job
loveops-events-ingest (VibeQueue)
  ↓ Worker picks up job
handle-loveops-events-ingest script
  ↓ HTTP POST /events/append
World Model Service
  ↓ Appends to Rhizome
Event stored in event log
```

### Matching Flow

```
User triggers "find matches" (Views)
  ↓ Enqueue job
loveops-policy-matching (VibeQueue)
  ↓ Worker picks up job
handle-loveops-policy-matching script
  ↓ HTTP POST /matching/run
Policy Service
  ↓ Reads from World Model (Rhizome)
  ↓ Generates matches
  ↓ Emits MATCH_CREATED events
loveops-events-ingest (back to event log)
  ↓ Also emits notification job
loveops-notifications (VibeQueue)
  ↓ Worker sends notification
Views Service (sends push/email/in-app)
```

### Coaching Flow

```
User requests opener OR scheduler triggers
  ↓ Enqueue job
loveops-policy-coaching (VibeQueue)
  ↓ Worker picks up job
handle-loveops-policy-coaching script
  ↓ HTTP POST /coaching/suggest
Policy Service
  ↓ Generates suggestion
  ↓ Emits notification job
loveops-notifications (VibeQueue)
```

### Metrics Flow

```
All Services
  ↓ Emit metric jobs
loveops-metrics (VibeQueue)
  ↓ Worker processes
handle-loveops-metrics script
  ↓ Writes to JSON files
metrics/last_deploy/queues.json
metrics/last_deploy/services.json
  ↓ Read by AI orchestrator
Next deployment optimization
```

## Job Payload Formats

### Events Ingest

```json
{
  "id": "uuid...",
  "payload": {
    "kind": "EVENT_APPEND",
    "event": {
      "id": "event-uuid",
      "timestamp": "2025-11-14T17:00:00Z",
      "source": "interface:api",
      "actorId": "user:123",
      "targetId": "user:456",
      "domain": "match",
      "type": "LIKE_SUBMITTED",
      "payload": { "via": "swipe" },
      "confidence": 0.9
    }
  }
}
```

### Policy Matching

```json
{
  "payload": {
    "kind": "RUN_MATCHING",
    "user_id": "user:123",
    "limit": 5
  }
}
```

### Policy Coaching

```json
{
  "payload": {
    "kind": "SUGGEST_MESSAGE",
    "match_id": "match:789",
    "sender_id": "user:123"
  }
}
```

### Notifications

```json
{
  "payload": {
    "kind": "NOTIFY",
    "channel": "in_app",
    "user_id": "user:123",
    "template": "new_match",
    "data": { "match_id": "match:789" }
  }
}
```

### Metrics

```json
{
  "payload": {
    "kind": "METRIC",
    "metric": "match_throughput_per_min",
    "value": 42,
    "tags": { "env": "prod", "queue": "loveops-policy-matching" },
    "ts": 1731600000.123
  }
}
```

## AI Orchestrator Decision Logic

The AI planner receives:

1. **Current Configuration** (`queues.yml`):
   - Worker counts per queue
   - Batch sizes
   - Visibility timeouts
   - Max retries

2. **Metrics** (`metrics/last_deploy/*.json`):
   - Queue depths (ready_avg)
   - Dead letter rates
   - Processing latencies (p95)
   - Service error rates

3. **Constraints**:
   - Max total workers (default: 20)
   - Worker count >= 1
   - Max retries <= 10

The AI makes recommendations:

- **Increase workers** when:
  - `ready_avg > 100` (backlog building)
  - `dead_rate < 0.05` (low failure rate)
  - Total workers < max limit

- **Decrease workers** when:
  - `ready_avg < 10` (low utilization)
  - `dead_rate > 0.1` (high failure rate)
  - Can free up workers for other queues

- **Adjust batch size**:
  - Larger batches (50-100) for high-throughput queues
  - Smaller batches (10-20) for low-latency requirements

- **Adjust timeouts**:
  - Longer (300s+) for slow operations (matching, coaching)
  - Shorter (60-120s) for fast operations (notifications, metrics)

## Deployment Pipeline

### GitHub Actions Workflow

1. **Trigger**: Push to `main` or manual dispatch
2. **Checkout**: Repo + submodules
3. **Setup**: Node.js, pnpm, dependencies
4. **Collect Metrics**: From current production deployment
5. **AI Orchestrator**: Adjusts configuration
6. **Build**: Docker images
7. **Deploy**: SSH to target server, pull, restart
8. **Smoke Test**: Enqueue test job, verify processing

### Local Development

```bash
# Bootstrap
./scripts/bootstrap.sh

# Collect metrics
./scripts/collect-metrics.sh

# Run orchestrator (dry-run)
DRY_RUN=true pnpm orchestrate

# Generate configs
pnpm generate-config

# Apply configs
./scripts/apply-config.sh
```

## Monitoring & Observability

### Queue Health

- **Queue Depth**: Jobs in `ready/` directory
- **Dead Letter Rate**: `dead_count / (ready + in_progress + dead)`
- **Throughput**: Jobs moved to `done/` per time period

### Service Health

- **Latency**: p95 processing time
- **Error Rate**: Failed jobs / total jobs
- **Availability**: Health check endpoint responses

### Metrics Collection

Metrics are written to JSON files:
- `metrics/last_deploy/queues.json` - Queue statistics
- `metrics/last_deploy/services.json` - Service statistics

These can be:
- Parsed with `jq` for ad-hoc queries
- Imported into Prometheus/Grafana
- Analyzed by the AI orchestrator for trends

## Security Considerations

1. **Handler Scripts**: Executable scripts, validate inputs
2. **Queue Directories**: File permissions, access control
3. **Service Endpoints**: Internal network only (Docker)
4. **SSH Keys**: Stored as GitHub secrets
5. **API Keys**: LLM API keys stored as secrets

## Scaling Considerations

- **Horizontal Scaling**: Add more worker containers/processes
- **Vertical Scaling**: Increase worker counts per queue
- **Queue Partitioning**: Split high-volume queues (future)
- **Service Replication**: Multiple instances behind load balancer (future)

## Future Enhancements

1. **Queue Partitioning**: Split queues by user ID or region
2. **Priority Queues**: High-priority vs. batch processing
3. **Dead Letter Queue Processing**: Automatic retry with backoff
4. **Metrics Dashboard**: Real-time visualization
5. **A/B Testing**: Deploy multiple configs, compare metrics
6. **Rollback**: Automatic rollback on error rate spikes

