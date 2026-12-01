#!/bin/bash
# Started by supervisord: waits for Postgres and Qdrant, makes sure the
# concept index and record counts are in place, then runs the API.
set -euo pipefail

until su postgres -c "pg_isready -q -h 127.0.0.1"; do sleep 2; done
until curl -sf http://127.0.0.1:6333/readyz >/dev/null; do sleep 2; done

# The API reads ConceptRecordCounts.json from its working directory
ln -sf "$RECORD_COUNTS_PATH" /app/ConceptRecordCounts.json

# Concept-name index; normally precomputed in DATA/Embeddings/3_OutputEmbeddings
if [ ! -s "$VECTORDB_DATA_PATH" ]; then
    echo "== $VECTORDB_DATA_PATH missing, generating it from Qdrant"
    write_pairs "$VECTORDB_DATA_PATH"
fi

exec hecate-api
