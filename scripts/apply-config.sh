#!/bin/bash
# Apply deployment configuration (docker-compose or systemd)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Load environment variables
if [ -f "$PROJECT_ROOT/.env" ]; then
  set -a
  source "$PROJECT_ROOT/.env"
  set +a
fi

DEPLOYMENT_MODE=${DEPLOYMENT_MODE:-docker}

echo "🚀 Applying deployment configuration (mode: $DEPLOYMENT_MODE)..."

if [ "$DEPLOYMENT_MODE" = "docker" ]; then
  # Docker Compose deployment
  if ! command -v docker-compose >/dev/null 2>&1 && ! command -v docker >/dev/null 2>&1; then
    echo "Error: Docker is required for docker deployment mode" >&2
    exit 1
  fi
  
  COMPOSE_FILE="$PROJECT_ROOT/deployment/docker-compose.yml"
  
  if [ ! -f "$COMPOSE_FILE" ]; then
    echo "Error: docker-compose.yml not found: $COMPOSE_FILE" >&2
    exit 1
  fi
  
  # Pull latest code from submodules
  echo "Pulling latest code from submodules..."
  cd "$PROJECT_ROOT"
  if [ -d "$PROJECT_ROOT/repos/loveops-world-model/.git" ]; then
    git submodule update --init --recursive --remote || {
      echo "⚠ Warning: Failed to update submodules, continuing with existing code..." >&2
    }
  else
    echo "⚠ Warning: Submodules not initialized. Run 'git submodule update --init --recursive' first." >&2
  fi
  
  echo "Building Docker images..."
  if command -v docker-compose >/dev/null 2>&1; then
    docker-compose -f "$COMPOSE_FILE" build
  else
    docker compose -f "$COMPOSE_FILE" build
  fi
  
  echo "Starting services..."
  if command -v docker-compose >/dev/null 2>&1; then
    docker-compose -f "$COMPOSE_FILE" up -d
  else
    docker compose -f "$COMPOSE_FILE" up -d
  fi
  
  echo "✅ Docker deployment complete"
  echo ""
  echo "Services running:"
  if command -v docker-compose >/dev/null 2>&1; then
    docker-compose -f "$COMPOSE_FILE" ps
  else
    docker compose -f "$COMPOSE_FILE" ps
  fi

elif [ "$DEPLOYMENT_MODE" = "systemd" ]; then
  # Systemd deployment
  if [ "$EUID" -ne 0 ]; then
    echo "Error: systemd deployment requires root privileges" >&2
    exit 1
  fi
  
  echo "Reloading systemd daemon..."
  systemctl daemon-reload
  
  echo "Restarting VibeQueue workers..."
  systemctl restart 'vq-worker@loveops-*.service' || true
  
  echo "✅ Systemd deployment complete"
  echo ""
  echo "Worker status:"
  systemctl status 'vq-worker@loveops-*.service' || true

else
  echo "Error: Unknown deployment mode: $DEPLOYMENT_MODE" >&2
  echo "Supported modes: docker, systemd" >&2
  exit 1
fi

