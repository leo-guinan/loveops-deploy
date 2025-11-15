# Quick Start Guide

Get LoveOps deployment up and running in 5 minutes.

## Prerequisites

- Node.js 18+ and pnpm
- Docker and Docker Compose (for Docker deployment)
- Git
- jq (for JSON processing in scripts)

## Setup

```bash
# 1. Clone and setup
git clone <repo-url> loveops-deploy
cd loveops-deploy

# 2. Initialize git submodules (already configured)
git submodule update --init --recursive

# 3. Install dependencies
pnpm install

# 4. Configure environment
cp .env.example .env
# Edit .env with your settings

# 5. Bootstrap
./scripts/bootstrap.sh
```

## Deploy

### Docker Compose (Development)

```bash
# Generate configs
pnpm generate-config

# Start services
docker compose -f deployment/docker-compose.yml up -d

# Check status
docker compose -f deployment/docker-compose.yml ps
```

### AI-Driven Deployment

```bash
# Collect metrics (if services are running)
./scripts/collect-metrics.sh

# Run orchestrator (dry-run first!)
DRY_RUN=true pnpm orchestrate

# Review changes, then deploy
pnpm orchestrate
```

## Verify

```bash
# Check queue directories exist
ls -la /var/queues/loveops-*/

# Check handlers are installed
ls -la /usr/local/bin/handle-loveops-*

# Check services are running
curl http://localhost:8080/health  # worldmodel
curl http://localhost:8090/health  # policy
curl http://localhost:3000/health  # views
```

## Common Tasks

### Add a New Queue

1. Edit `deployment/queues.yml` - add queue definition
2. Create handler script in `scripts/handlers/handle-<queue-name>`
3. Run `pnpm generate-config`
4. Deploy handler: `cp scripts/handlers/handle-<queue-name> /usr/local/bin/`

### Adjust Worker Counts Manually

1. Edit `deployment/queues.yml` - modify `workers.count`
2. Run `pnpm generate-config`
3. Run `./scripts/apply-config.sh`

### View Queue Metrics

```bash
# Count jobs per queue
for q in /var/queues/loveops-*/ready; do
  echo "$(basename $(dirname $q)): $(ls -1 $q 2>/dev/null | wc -l)"
done

# View dead letters
ls -la /var/queues/loveops-*/dead/
```

### Debug Handler Script

```bash
# Test handler with sample job
echo '{"payload": {"kind": "METRIC", "metric": "test", "value": 1}}' | \
  /usr/local/bin/handle-loveops-metrics

# Check handler logs (Docker)
docker compose logs vq-worker-metrics
```

## Next Steps

- Read [DEPLOYMENT.md](./DEPLOYMENT.md) for detailed deployment guide
- Read [ARCHITECTURE.md](./ARCHITECTURE.md) for system architecture
- Configure GitHub Actions secrets for automated deployment
- Set up monitoring and alerting

