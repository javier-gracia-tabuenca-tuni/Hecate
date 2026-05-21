# Stage 1: Build Rust API
FROM rust:1-slim as builder

WORKDIR /usr/src/hecate

COPY api/ ./api/

WORKDIR /usr/src/hecate/api
RUN cargo build --release

# Stage 2: Build UI
FROM node:20-slim as ui-builder

WORKDIR /ui
COPY ui/ ./
RUN npm ci && npm run build

# Stage 3: Runtime
FROM debian:stable-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates nginx && rm -rf /var/lib/apt/lists/*

COPY --from=builder /usr/src/hecate/api/target/release/hecate-api /usr/local/bin/hecate-api
COPY --from=builder /usr/src/hecate/api/target/release/write_pairs /usr/local/bin/write_pairs
COPY --from=ui-builder /ui/dist /var/www/html

COPY nginx.conf /etc/nginx/sites-available/default

WORKDIR /app

COPY api/ConceptRecordCounts.json ./ConceptRecordCounts.json

ENV SERVER_ADDR="0.0.0.0:8080"
ENV QDRANT_URI="http://qdrant:6334"
ENV VECTORDB_DATA_PATH="/app/all_pairs.txt"
ENV CORS_ORIGINS="http://localhost:8000"
ENV PG__HOST="hecate-db"
ENV PG__PORT="5432"
ENV PG__USER="postgres"
ENV PG__PASSWORD="password"
ENV PG__DBNAME="hecate"
ENV VOCAB_SCHEMA="vocab_27_feb_2026"
ENV CACHE_MAX_CAPACITY="64"
ENV CACHE_TTL_DAYS="21"
ENV GOOGLE_CLOUD_PROJECT="your-gcp-project-id"
ENV GOOGLE_CLOUD_LOCATION="europe-west1"
ENV GOOGLE_APPLICATION_CREDENTIALS="/run/secrets/gcp-sa-key.json"
ENV UMLS_API_KEY="your-umls-api-key"
ENV RUST_LOG="info"

EXPOSE 8000 8080

COPY docker-entrypoint.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/docker-entrypoint.sh
ENTRYPOINT ["docker-entrypoint.sh"]

CMD ["hecate-api"]
