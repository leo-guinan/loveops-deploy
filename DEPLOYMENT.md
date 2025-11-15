# Deployment Guide

## Overview

This repository orchestrates the deployment of three LoveOps services:
- `loveops-world-model` - Rhizome event log
- `loveops-policies` - Matching, coaching, safety engines
- `loveops-views` - User-facing API/UI

All services communicate via **VibeQueue**, a file-based message queue system.

## Architecture

### Queue Flow

```
User Action (Views/Interface)
  ↓
loveops-events-ingest → World Model (appends to Rhizome)
  ↓
loveops-policy-matching → Policy Service (generates matches)
  ↓
loveops-policy-coaching → Policy Service (suggests messages)
  ↓
loveops-notifications → Views (sends notifications)
  ↓
loveops-metrics → Metrics Collector (tracks performance)
```

### Queue Structure

Each queue is a directory with subdirectories:
- `ready/` - Jobs waiting to be processed
- `in_progress/` - Jobs currently being processed
- `scheduled/` - Jobs scheduled for future processing
- `dead/` - Jobs that failed after max retries
- `done/` - Successfully processed jobs

## Setup

### 1. Initial Bootstrap

```bash
# Clone this repo
git clone <repo-url> loveops-deploy
cd loveops-deploy

# Add service repos as submodules
git submodule add <world-model-repo> repos/loveops-world-model
git submodule add <policy-repo> repos/loveops-policy
git submodule add <interface-repo> repos/loveops-interface

# Install dependencies
pnpm install

# Configure environment
cp .env.example .env
# Edit .env with your settings

# Bootstrap the environment
./scripts/bootstrap.sh
```

### 2. Verify Submodules

The service repos are already configured as git submodules:
- `repos/loveops-world-model` - World model service
- `repos/loveops-policies` - Policy engines
- `repos/loveops-views` - Views/interface service

Each service repo should expose:
- A `Dockerfile` for containerization
- Health check endpoints (`/health`)
- Queue manifest (optional, for AI orchestrator)

### 3. Generate Initial Configs

```bash
# Generate docker-compose.yml and systemd configs from queues.yml
pnpm generate-config
```

## Deployment Modes

### Docker Compose (Recommended for Development)

```bash
# Build and start all services
docker compose -f deployment/docker-compose.yml up -d

# View logs
docker compose -f deployment/docker-compose.yml logs -f

# Stop services
docker compose -f deployment/docker-compose.yml down
```

### Systemd (Production)

```bash
# Copy systemd overrides
sudo cp -r deployment/systemd/* /etc/systemd/system/

# Reload systemd
sudo systemctl daemon-reload

# Start workers
sudo systemctl start vq-worker@loveops-events-ingest.service
sudo systemctl start vq-worker@loveops-policy-matching.service
# ... etc

# Enable auto-start
sudo systemctl enable vq-worker@*.service
```

## AI-Driven Deployment

The AI orchestrator (`ai/orchestrator.ts`) automatically adjusts queue worker counts based on metrics.

### Manual Run

```bash
# Collect current metrics
./scripts/collect-metrics.sh

# Run orchestrator (dry-run)
DRY_RUN=true pnpm orchestrate

# Run orchestrator (live)
pnpm orchestrate
```

### Automated via GitHub Actions

1. Push to `main` branch, or
2. Manually trigger workflow via GitHub Actions UI

The workflow will:
1. Check out latest code and submodules
2. Collect metrics from current deployment
3. Call AI planner to adjust worker counts
4. Generate new configs
5. Deploy to target server

### Required Secrets

Configure these in GitHub repository settings:

- `OPENAI_API_KEY` or `ANTHROPIC_API_KEY` - For AI planner
- `DEPLOY_HOST` - Target server hostname
- `DEPLOY_USER` - SSH username
- `DEPLOY_SSH_KEY` - SSH private key
- `METRICS_ENDPOINT` - (Optional) Metrics collection endpoint

## Queue Handlers

Handler scripts are located in `scripts/handlers/` and deployed to `/usr/local/bin/`.

Each handler:
- Reads job JSON from stdin
- Extracts payload data
- Calls appropriate service endpoint
- Exits with 0 on success, non-zero on failure

### Adding a New Queue

1. Add queue definition to `deployment/queues.yml`
2. Create handler script in `scripts/handlers/`
3. Run `pnpm generate-config` to update deployment configs
4. Deploy handler: `cp scripts/handlers/handle-<queue-name> /usr/local/bin/`

## Metrics Collection

Metrics are collected into `metrics/last_deploy/`:
- `queues.json` - Queue depths, throughput, dead letter stats
- `services.json` - Service latencies, error rates

The AI orchestrator reads these to optimize worker counts.

### Manual Metrics Collection

```bash
./scripts/collect-metrics.sh
```

This script:
- Scans queue directories for job counts
- Calculates dead letter rates
- Fetches service metrics (if endpoint available)
- Writes JSON files to `metrics/last_deploy/`

## Troubleshooting

### Queue Workers Not Processing

1. Check handler scripts are executable:
   ```bash
   ls -la /usr/local/bin/handle-loveops-*
   ```

2. Check queue directories exist:
   ```bash
   ls -la /var/queues/loveops-*/
   ```

3. Check worker logs:
   ```bash
   # Docker
   docker compose logs vq-worker-*
   
   # Systemd
   journalctl -u vq-worker@loveops-*.service -f
   ```

### High Dead Letter Rate

1. Check handler script errors:
   ```bash
   tail -f /var/log/vq-worker.log
   ```

2. Inspect dead jobs:
   ```bash
   ls -la /var/queues/loveops-*/dead/
   cat /var/queues/loveops-*/dead/<job-id>.json
   ```

3. Adjust `max_retries` in `deployment/queues.yml` if needed

### Services Not Responding

1. Check service health:
   ```bash
curl http://worldmodel:8080/health
curl http://policy:8090/health
curl http://views:3000/health
   ```

2. Check Docker containers:
   ```bash
   docker compose ps
   docker compose logs <service-name>
   ```

## Monitoring

### Queue Depths

```bash
# Count ready jobs per queue
for q in /var/queues/loveops-*/ready; do
  echo "$(basename $(dirname $q)): $(ls -1 $q 2>/dev/null | wc -l)"
done
```

### Worker Status

```bash
# Docker
docker compose ps | grep vq-worker

# Systemd
systemctl status vq-worker@*.service
```

### Metrics Dashboard

Metrics are stored in JSON format. You can:
- Parse with `jq` for ad-hoc queries
- Import into Prometheus/Grafana
- Use the AI orchestrator to analyze trends

## Best Practices

1. **Always test in dry-run mode first:**
   ```bash
   DRY_RUN=true pnpm orchestrate
   ```

2. **Monitor metrics before/after deployment:**
   ```bash
   ./scripts/collect-metrics.sh
   # Deploy
   ./scripts/collect-metrics.sh
   # Compare
   ```

3. **Keep queue manifests in sync:**
   - Update `deployment/queues.yml` when adding queues
   - Run `pnpm generate-config` after changes
   - Commit updated configs

4. **Use versioned Docker images:**
   - Tag images with commit SHA or version
   - Update `docker-compose.yml` to use specific tags

5. **Document handler changes:**
   - Handler scripts should be idempotent
   - Log errors clearly for debugging
   - Test handlers independently before deployment

