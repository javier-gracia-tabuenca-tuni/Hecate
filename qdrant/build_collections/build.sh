#!/bin/bash
#
# Build Qdrant collections for Hecate using Gemini embeddings
# Starts postgres and qdrant containers if not already running.
#

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

echo "=========================================="
echo "Hecate Qdrant Collection Builder"
echo "=========================================="
echo

# Parse --limit N
LIMIT_ARG=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --limit) LIMIT_ARG="--limit $2"; shift 2 ;;
        *) echo "Unknown arg: $1"; exit 1 ;;
    esac
done
[ -n "$LIMIT_ARG" ] && echo "Mode: TEST — limit $LIMIT_ARG names per collection"

if [ ! -f .env ]; then
    echo "Error: .env file not found"
    echo "  cp config.template .env"
    echo "  # then edit .env with your credentials"
    exit 1
fi

# Load .env to get PG_PASSWORD
set -a
source .env
set +a

# ── Docker services ────────────────────────────────────────────────────────

POSTGRES_IMAGE="hecate-postgres"
QDRANT_IMAGE="qdrant/qdrant:latest"

if docker ps --format '{{.Names}}' | grep -q "^hecate-db$"; then
    echo "PostgreSQL already running"
else
    echo "Starting PostgreSQL..."
    docker run -d --name hecate-db \
        -p 5432:5432 \
        -e POSTGRES_PASSWORD="${PG_PASSWORD}" \
        "$POSTGRES_IMAGE"

    echo "Waiting for PostgreSQL to be ready (may take 10-20 min on first run)..."
    until docker exec hecate-db pg_isready -U postgres -q 2>/dev/null; do
        sleep 5
        printf "."
    done
    echo " ready"
fi

if docker ps --format '{{.Names}}' | grep -q "^qdrant$"; then
    # Verify it has the storage volume mount; if not, recreate it
    if ! docker inspect qdrant --format '{{range .Mounts}}{{.Source}}{{end}}' | grep -q "collections"; then
        echo "Qdrant running without storage volume — recreating..."
        docker rm -f qdrant
        docker run -d --name qdrant \
            -p 6333:6333 -p 6334:6334 \
            -v "${SCRIPT_DIR}/collections:/qdrant/storage" \
            "$QDRANT_IMAGE"
        sleep 3
        echo "Qdrant ready"
    else
        echo "Qdrant already running"
    fi
else
    echo "Starting Qdrant..."
    docker run -d --name qdrant \
        -p 6333:6333 -p 6334:6334 \
        -v "${SCRIPT_DIR}/collections:/qdrant/storage" \
        "$QDRANT_IMAGE"
    sleep 3
    echo "Qdrant ready"
fi

echo

# ── Python env ────────────────────────────────────────────────────────────

if ! python3 -m venv --help &>/dev/null; then
    echo "Installing python3-venv..."
    sudo apt-get install -y python3-venv
fi

if [ ! -f "venv/bin/activate" ]; then
    rm -rf venv
    echo "Creating Python virtual environment..."
    python3 -m venv venv
fi

source venv/bin/activate

echo "Installing dependencies..."
pip install -q --upgrade pip
pip install -q -r requirements.txt
echo "Done"
echo

# ── Run builder ───────────────────────────────────────────────────────────

echo "Starting collection builder..."
echo
python build_collections.py $LIMIT_ARG

echo
echo "=========================================="
echo "Build complete!"
echo "=========================================="
echo
echo "Next steps:"
echo "  1. Copy Qdrant storage to ./collections/:"
echo "     docker cp qdrant:/qdrant/storage/. ./collections/"
echo "  2. Build Docker images from project root:"
echo "     cd ../.."
echo "     ./build.sh"
