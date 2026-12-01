# Hecate: one image with Postgres, Qdrant, the Rust API and the UI (nginx),
# run together by supervisord.
#
# The data is NOT in the image. It is precomputed in DATA/ and mounted at runtime
# (see docker-compose.yml):
#   /data/postgres_db  DATA/xCopyToPostgres/output_postgres_db   hecate.pgdump, restored on first start
#   /data/embeddings   DATA/Embeddings/3_OutputEmbeddings     qdrant_storage/, all_pairs.txt
#   /data/counts       DATA/Counts/record_counts             ConceptRecordCounts.json

# ── Stage 1: Rust API ─────────────────────────────────────────────────────────
FROM rust:1-slim AS builder
WORKDIR /usr/src/hecate
COPY api/ ./api/
WORKDIR /usr/src/hecate/api
RUN cargo build --release

# ── Stage 2: UI ──────────────────────────────────────────────────────────────
FROM node:20-slim AS ui-builder
WORKDIR /ui
COPY ui/ ./
RUN npm ci && npm run build

# ── Stage 3: Qdrant binary (same Debian release as the runtime) ──────────────
FROM qdrant/qdrant:v1.18.0 AS qdrant

# ── Stage 4: Runtime ─────────────────────────────────────────────────────────
FROM debian:trixie-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates curl nginx supervisor postgresql-17 libunwind8 \
    && rm -rf /var/lib/apt/lists/*

COPY --from=qdrant /qdrant/qdrant /usr/local/bin/qdrant
COPY --from=qdrant /qdrant/config /qdrant/config
COPY --from=builder /usr/src/hecate/api/target/release/hecate-api /usr/local/bin/hecate-api
COPY --from=builder /usr/src/hecate/api/target/release/write_pairs /usr/local/bin/write_pairs
COPY --from=ui-builder /ui/dist /var/www/html

COPY docker/nginx.conf /etc/nginx/sites-available/default
COPY docker/supervisord.conf /etc/supervisor/conf.d/hecate.conf
COPY docker/entrypoint.sh docker/start_api.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/entrypoint.sh /usr/local/bin/start_api.sh

WORKDIR /app

# Postgres (inside the container)
ENV PGDATA="/var/lib/postgresql/data"
ENV PG_DUMP_PATH="/data/postgres_db/hecate.pgdump"
# Qdrant (inside the container)
ENV QDRANT__STORAGE__STORAGE_PATH="/data/embeddings/qdrant_storage"
ENV QDRANT__SERVICE__HOST="127.0.0.1"
# API
ENV SERVER_ADDR="0.0.0.0:8080"
ENV QDRANT_URI="http://127.0.0.1:6334"
ENV VECTORDB_DATA_PATH="/data/embeddings/all_pairs.txt"
ENV RECORD_COUNTS_PATH="/data/counts/ConceptRecordCounts.json"
ENV CORS_ORIGINS="http://localhost:8000"
ENV PG__HOST="127.0.0.1"
ENV PG__PORT="5432"
ENV PG__USER="postgres"
ENV PG__PASSWORD="password"
ENV PG__DBNAME="hecate"
ENV VOCAB_SCHEMA="vocab_finomop_2026_11"
ENV CACHE_MAX_CAPACITY="64"
ENV CACHE_TTL_DAYS="21"
ENV GOOGLE_CLOUD_PROJECT="your-gcp-project-id"
ENV GOOGLE_CLOUD_LOCATION="europe-west1"
# Query embeddings; must match DATA/data.yaml (embeddings.model / dimensions)
ENV EMBEDDING_MODEL="gemini-embedding-001"
ENV EMBEDDING_DIMENSIONS="768"
ENV EMBEDDING_QUERY_TASK_TYPE="RETRIEVAL_DOCUMENT"
ENV EMBEDDING_TEXT_PREFIX="Clinical term: "
ENV GOOGLE_APPLICATION_CREDENTIALS="/run/secrets/gcp-sa-key.json"
ENV UMLS_API_KEY="your-umls-api-key"
ENV RUST_LOG="info"

EXPOSE 8000 8080

ENTRYPOINT ["entrypoint.sh"]
CMD ["supervisord", "-n", "-c", "/etc/supervisor/supervisord.conf"]
