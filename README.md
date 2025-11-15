# loveops-deploy

Orchestration + VibeQueue wiring + AI-driven deployment pipeline for LoveOps.

## What This Repo Owns

This repo is **not app logic**. It owns:

### Integration
- Pulls the latest `loveops-world-model`, `loveops-policies`, `loveops-views`
- Builds & runs them (Docker or bare metal)

### Messaging Layer
- Sets up VibeQueue as a file-based message bus between services
- Defines all queues and handlers

### Deployment Pipeline
- AI-assisted script that:
  - Checks out latest versions of the 3 repos
  - Reads their queue manifests / metrics
  - Decides which queues + worker counts you need
  - Generates deployment configs (docker-compose/systemd)
  - Reads metrics from the last deployment
  - Adjusts targets (worker counts, backoff, etc.)
  - Deploys the new version

## Architecture

### Queue Flow

```
Views (Interface) → loveops-events-ingest → World Model (Rhizome)
Views (Interface) → loveops-policy-matching → Policy Service
Views (Interface) → loveops-policy-coaching → Policy Service
Policy → loveops-notifications → Views (Interface)
All Services → loveops-metrics → Metrics Collector
```

### Queue Definitions

See `deployment/queues.yml` for declarative queue configurations.

### Handler Scripts

Handler scripts live in `scripts/handlers/` and are deployed to `/usr/local/bin/`.

## Quick Start

1. **Bootstrap the environment:**
   ```bash
   ./scripts/bootstrap.sh
   ```

2. **Configure environment:**
   ```bash
   cp .env.example .env
   # Edit .env with your settings
   ```

3. **Run AI orchestrator (local):**
   ```bash
   pnpm ts-node ai/orchestrator.ts
   ```

4. **Deploy via GitHub Actions:**
   - Push to `main` branch, or
   - Trigger workflow manually via GitHub Actions UI

## Development

### Local Testing

```bash
# Generate configs from current state
pnpm ts-node scripts/generate-config.ts

# Collect metrics (requires running services)
./scripts/collect-metrics.sh

# Apply configs locally
./scripts/apply-config.sh
```

### Queue Handlers

Handler scripts are pure Unix scripts that:
- Read job JSON from stdin
- Call appropriate service endpoints
- Exit with 0 on success, non-zero on failure

See `scripts/handlers/` for examples.

## Structure

```
loveops-deploy/
├── README.md
├── .env.example
├── deployment/
│   ├── docker-compose.yml
│   ├── queues.yml
│   └── systemd/
├── scripts/
│   ├── bootstrap.sh
│   ├── generate-config.ts
│   ├── apply-config.sh
│   ├── collect-metrics.sh
│   └── handlers/
├── ai/
│   └── orchestrator.ts
├── metrics/
│   └── last_deploy/
└── .github/
    └── workflows/
        └── deploy.yml
```

## Metrics

Metrics are collected into `metrics/last_deploy/`:
- `queues.json` - Queue depths, throughput, dead letter stats
- `services.json` - Latencies, errors, match outcomes

The AI orchestrator reads these to adjust deployment parameters.

## License

[Your License Here]

