# DATA

Everything Hecate needs as data is **precomputed here, separately from the code and the Docker image**.
The Hecate container (root `Dockerfile` / `docker-compose.yml`) only mounts the output folders.

```
DATA/
├── data.yaml            settings for every step (GCP, VM, model, schema, paths)
├── input_vocabulary/    FinOMOP vocabulary zip + PHOEBE.csv (input to postgres_db and embeddings)
├── postgres_db/         vocabulary CSVs → Postgres → hecate.pgdump
├── embeddings/          concept names and synonyms → Vertex AI embeddings → Qdrant storage
└── counts/              FinnGen CDM → record/patient counts per concept
```

| Step | Generate with | Output (mounted into the container) |
|---|---|---|
| Postgres database | `postgres_db/generate_postgres_db/generate_postgres_db.sh` | `postgres_db/output_postgres_db/` → `/data/postgres_db` |
| Embeddings | `embeddings/generate_embeddings/` | `embeddings/output_embeddings/` → `/data/embeddings` |
| Counts | `counts/build_counts/build_concept_counts.R` | `counts/record_counts/` → `/data/counts` |

Each folder has a `README.md` with its purpose and files. Each output folder has a `README.md` with stats about the
result and a `log.txt` of the run that produced it.

Large files (zip, dump, Qdrant storage) are gitignored; READMEs, logs and the counts are committed.
