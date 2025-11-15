#!/bin/bash
# Bootstrap script for LoveOps deployment
# Installs VibeQueue, creates queue directories, sets up handlers

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Load environment variables
if [ -f "$PROJECT_ROOT/.env" ]; then
  set -a
  source "$PROJECT_ROOT/.env"
  set +a
fi

# Determine queue directory based on permissions
# Use /var/queues for root, fallback to local directory for regular users
if [ "$EUID" -eq 0 ]; then
  VQ_QUEUES_DIR=${VQ_QUEUES_DIR:-/var/queues}
else
  # For non-root users, use a local directory
  VQ_QUEUES_DIR=${VQ_QUEUES_DIR:-$PROJECT_ROOT/queues}
fi

# Determine handlers directory based on permissions
if [ "$EUID" -eq 0 ]; then
  VQ_HANDLERS_DIR=${VQ_HANDLERS_DIR:-/usr/local/bin}
else
  # For non-root users, use local bin directory
  VQ_HANDLERS_DIR=${VQ_HANDLERS_DIR:-$HOME/.local/bin}
fi

echo "🚀 Bootstrapping LoveOps deployment environment..."

# Check for required tools
echo "Checking dependencies..."
command -v jq >/dev/null 2>&1 || { echo "Error: jq is required but not installed. Aborting." >&2; exit 1; }
command -v docker >/dev/null 2>&1 || { echo "Warning: docker not found. Docker-based deployment will not work." >&2; }

# Install VibeQueue (if not already installed)
VQ_BINARIES=("vq-enqueue" "vq-worker" "vq-promote" "vq-reap")
VQ_INSTALLED=true

for bin in "${VQ_BINARIES[@]}"; do
  if ! command -v "$bin" >/dev/null 2>&1; then
    VQ_INSTALLED=false
    break
  fi
done

if [ "$VQ_INSTALLED" = false ]; then
  echo "Installing VibeQueue..."
  
  # Check for Go (required to build VibeQueue)
  if ! command -v go >/dev/null 2>&1; then
    echo "Error: Go is required to build VibeQueue but not found." >&2
    echo "  Install Go from https://go.dev/dl/ or via package manager:" >&2
    echo "    macOS: brew install go" >&2
    echo "    Ubuntu/Debian: sudo apt-get install golang-go" >&2
    exit 1
  fi
  
  # Check for make (required for build)
  if ! command -v make >/dev/null 2>&1; then
    echo "Error: make is required to build VibeQueue but not found." >&2
    echo "  Install make via package manager:" >&2
    echo "    macOS: xcode-select --install" >&2
    echo "    Ubuntu/Debian: sudo apt-get install build-essential" >&2
    exit 1
  fi
  
  # Create temporary directory for building
  BUILD_DIR=$(mktemp -d)
  trap "rm -rf $BUILD_DIR" EXIT
  
  echo "  Cloning VibeQueue repository..."
  git clone --depth 1 https://github.com/leo-guinan/vibequeue.git "$BUILD_DIR/vibequeue" || {
    echo "Error: Failed to clone VibeQueue repository" >&2
    exit 1
  }
  
  cd "$BUILD_DIR/vibequeue"
  
  echo "  Building VibeQueue binaries..."
  make build || {
    echo "Error: Failed to build VibeQueue" >&2
    exit 1
  }
  
  # Check if binaries were built
  if [ ! -d "bin" ]; then
    echo "Error: Build directory 'bin' not found after build" >&2
    exit 1
  fi
  
  # Install binaries to /usr/local/bin (or $HOME/.local/bin if no sudo)
  INSTALL_DIR="/usr/local/bin"
  if [ "$EUID" -ne 0 ]; then
    # Not running as root, try user-local install
    INSTALL_DIR="$HOME/.local/bin"
    mkdir -p "$INSTALL_DIR"
    # Add to PATH if not already there
    if [[ ":$PATH:" != *":$INSTALL_DIR:"* ]]; then
      echo "  Adding $INSTALL_DIR to PATH in ~/.bashrc and ~/.zshrc..."
      echo "export PATH=\"\$PATH:$INSTALL_DIR\"" >> "$HOME/.bashrc" 2>/dev/null || true
      echo "export PATH=\"\$PATH:$INSTALL_DIR\"" >> "$HOME/.zshrc" 2>/dev/null || true
      export PATH="$PATH:$INSTALL_DIR"
    fi
  fi
  
  echo "  Installing binaries to $INSTALL_DIR..."
  for bin in "${VQ_BINARIES[@]}"; do
    if [ -f "bin/$bin" ]; then
      cp "bin/$bin" "$INSTALL_DIR/$bin"
      chmod +x "$INSTALL_DIR/$bin"
      echo "    ✓ Installed $bin"
    else
      echo "    ⚠ Warning: $bin not found in build output" >&2
    fi
  done
  
  cd "$PROJECT_ROOT"
  echo "✓ VibeQueue installed successfully"
else
  echo "✓ VibeQueue binaries already installed:"
  for bin in "${VQ_BINARIES[@]}"; do
    if command -v "$bin" >/dev/null 2>&1; then
      echo "    ✓ $bin: $(which $bin)"
    fi
  done
fi

# Create queue directories
echo "Creating queue directories..."
echo "  Using queue directory: $VQ_QUEUES_DIR"

# Try to create the base directory, fallback if permission denied
if ! mkdir -p "$VQ_QUEUES_DIR" 2>/dev/null; then
  echo "  ⚠ Warning: Cannot create $VQ_QUEUES_DIR (permission denied)" >&2
  if [ "$EUID" -ne 0 ]; then
    echo "  Falling back to local directory: $PROJECT_ROOT/queues" >&2
    VQ_QUEUES_DIR="$PROJECT_ROOT/queues"
    mkdir -p "$VQ_QUEUES_DIR"
  else
    echo "  Error: Running as root but still cannot create directory" >&2
    exit 1
  fi
fi

mkdir -p "$VQ_QUEUES_DIR"/{loveops-events-ingest,loveops-policy-matching,loveops-policy-coaching,loveops-notifications,loveops-metrics}

for queue_dir in "$VQ_QUEUES_DIR"/*; do
  if [ -d "$queue_dir" ]; then
    mkdir -p "$queue_dir"/{ready,in_progress,scheduled,dead,done}
    echo "  ✓ Created queue structure: $(basename "$queue_dir")"
  fi
done

echo "  ✓ Queue directory: $VQ_QUEUES_DIR"

# Install handler scripts
echo "Installing handler scripts..."
HANDLERS_DIR="$PROJECT_ROOT/scripts/handlers"
if [ ! -d "$HANDLERS_DIR" ]; then
  echo "Error: Handlers directory not found: $HANDLERS_DIR" >&2
  exit 1
fi

# Ensure handlers directory exists
if ! mkdir -p "$VQ_HANDLERS_DIR" 2>/dev/null; then
  echo "  ⚠ Warning: Cannot create $VQ_HANDLERS_DIR (permission denied)" >&2
  if [ "$EUID" -ne 0 ]; then
    echo "  Falling back to local directory: $PROJECT_ROOT/bin" >&2
    VQ_HANDLERS_DIR="$PROJECT_ROOT/bin"
    mkdir -p "$VQ_HANDLERS_DIR"
  else
    echo "  Error: Running as root but still cannot create directory" >&2
    exit 1
  fi
fi

echo "  Using handlers directory: $VQ_HANDLERS_DIR"
for handler in "$HANDLERS_DIR"/handle-loveops-*; do
  if [ -f "$handler" ]; then
    handler_name=$(basename "$handler")
    cp "$handler" "$VQ_HANDLERS_DIR/$handler_name"
    chmod +x "$VQ_HANDLERS_DIR/$handler_name"
    echo "    ✓ Installed handler: $handler_name"
  fi
done

# Create metrics directory
echo "Creating metrics directory..."
METRICS_DIR=${METRICS_DIR:-$PROJECT_ROOT/metrics/last_deploy}
mkdir -p "$METRICS_DIR"
echo "  ✓ Metrics directory: $METRICS_DIR"

# Initialize metrics files if they don't exist
if [ ! -f "$METRICS_DIR/queues.json" ]; then
  echo '{"queues": {}}' > "$METRICS_DIR/queues.json"
fi
if [ ! -f "$METRICS_DIR/services.json" ]; then
  echo '{"services": {}}' > "$METRICS_DIR/services.json"
fi

# Create repos directory for submodules
echo "Creating repos directory..."
mkdir -p "$PROJECT_ROOT/repos"

echo ""
echo "✅ Bootstrap complete!"
echo ""
echo "Configuration:"
echo "  Queue directory: $VQ_QUEUES_DIR"
echo "  Handlers directory: $VQ_HANDLERS_DIR"
if [ "$EUID" -ne 0 ]; then
  echo ""
  echo "⚠ Note: Running as non-root user"
  echo "  Queues are in: $VQ_QUEUES_DIR"
  echo "  Handlers are in: $VQ_HANDLERS_DIR"
  echo "  Set VQ_QUEUES_DIR and VQ_HANDLERS_DIR in .env to override"
fi
echo ""
echo "Next steps:"
echo "  1. Configure .env file (copy from .env.example)"
echo "     Set VQ_QUEUES_DIR=$VQ_QUEUES_DIR if needed"
echo "  2. Git submodules should already be configured:"
echo "     - repos/loveops-world-model"
echo "     - repos/loveops-policies"
echo "     - repos/loveops-views"
echo "  3. Run: pnpm ts-node scripts/generate-config.ts"
echo "  4. Run: ./scripts/apply-config.sh"

