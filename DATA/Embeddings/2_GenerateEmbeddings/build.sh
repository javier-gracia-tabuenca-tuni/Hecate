#!/bin/bash
# Builds the Hecate embeddings (the whole step):
#   1. unzip CONCEPT.csv and CONCEPT_SYNONYM.csv into ./work/
#   2. start a Qdrant container whose storage is ../3_OutputEmbeddings/qdrant_storage
#   3. build_collections.py   embed all names with Vertex AI and upsert to Qdrant
#   4. validate_collections.py  check against the CSVs; write all_pairs.txt, validation_report.txt, README.md
#   5. stop the Qdrant container (the storage folder is the result)
# Everything is appended to ../3_OutputEmbeddings/log.txt.
#
# Needs: docker, unzip, python3 (+venv), GOOGLE_APPLICATION_CREDENTIALS with Vertex AI access.
#   ./build.sh [--limit N] [--fresh] [--workers N]     (args go to build_collections.py)
# Stopping (Ctrl+C) saves a checkpoint; running again resumes.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATA_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="$DATA_DIR/Embeddings/3_OutputEmbeddings"
WORK="$SCRIPT_DIR/work"
CONTAINER="hecate-qdrant-build"
QDRANT_PORT=6343

cfg() { python3 -c "import yaml,sys; d=yaml.safe_load(open('$DATA_DIR/data.yaml'))
for k in sys.argv[1].split('.'): d=d[k]
print(d)" "$1"; }

mkdir -p "$OUT_DIR/qdrant_storage"
exec > >(tee -a "$OUT_DIR/log.txt") 2>&1
echo "== build.sh started $(date -u +%Y-%m-%dT%H:%M:%SZ) args: $*"

# ── 1. Inputs ───────────────────────────────────────────────────────────────
ZIP="$DATA_DIR/$(cfg vocabulary.zip)"
if [ ! -f "$WORK/CONCEPT.csv" ] || [ ! -f "$WORK/CONCEPT_SYNONYM.csv" ]; then
    mkdir -p "$WORK"
    unzip -o -q "$ZIP" CONCEPT.csv CONCEPT_SYNONYM.csv -d "$WORK"
fi
ls -la "$WORK"/*.csv

# ── 2. Qdrant ───────────────────────────────────────────────────────────────
if ! docker ps --format '{{.Names}}' | grep -q "^$CONTAINER$"; then
    docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
    docker run -d --name "$CONTAINER" -p 127.0.0.1:$QDRANT_PORT:6333 \
        -v "$OUT_DIR/qdrant_storage":/qdrant/storage "$(cfg embeddings.qdrant_image)" >/dev/null
fi
until curl -sf "http://127.0.0.1:$QDRANT_PORT/readyz" >/dev/null; do sleep 1; done
echo "== Qdrant ready on port $QDRANT_PORT"

# ── 3–4. Python ─────────────────────────────────────────────────────────────
cd "$SCRIPT_DIR"
[ -x venv/bin/python ] || python3 -m venv venv
venv/bin/pip install -q --upgrade pip
venv/bin/pip install -q -r requirements.txt

export QDRANT_URL="http://127.0.0.1:$QDRANT_PORT"
venv/bin/python -u build_collections.py --work-dir "$WORK" "$@"
venv/bin/python -u validate_collections.py --work-dir "$WORK" || echo "== VALIDATION FAILED (see validation_report.txt)"

# ── 5. Stop Qdrant so the storage folder is consistent ──────────────────────
docker stop "$CONTAINER" >/dev/null && docker rm "$CONTAINER" >/dev/null
echo "== build.sh finished $(date -u +%Y-%m-%dT%H:%M:%SZ)"
