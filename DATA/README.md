# DATA

Everything Hecate needs as data is **precomputed here, separately from the code and the Docker image**.
The Hecate container (root `Dockerfile` / `docker-compose.yml`) only mounts the output folders.

```
DATA/
├── data.yaml            settings for every step (GCP, VM, model, schema, paths)
├── Vocabulary/          FinOMOP vocabulary zip (input to xCopyToPostgres and Embeddings)
├── Cooccurrence/        PHOEBE.csv: concept co-occurrence recommendations (input to xCopyToPostgres)
├── xCopyToPostgres/     vocabulary CSVs + PHOEBE → Postgres → hecate.pgdump
├── Embeddings/          1_Research, 2_GenerateEmbeddings, 3_OutputEmbeddings, 4_Benchmark: concept names and synonyms → Vertex AI embeddings → Qdrant storage
└── Counts/              FinnGen CDM → record/patient counts per concept
```

| Step | Generate with | Output (mounted into the container) |
|---|---|---|
| Postgres database | `xCopyToPostgres/generate_postgres_db/generate_postgres_db.sh` | `xCopyToPostgres/output_postgres_db/` → `/data/postgres_db` |
| Embeddings | `Embeddings/2_GenerateEmbeddings/` (see [Embeddings/README.md](Embeddings/README.md)) | `Embeddings/3_OutputEmbeddings/` → `/data/embeddings` |
| Counts | `Counts/build_counts/build_concept_counts.R` | `Counts/record_counts/` → `/data/counts` |

Each folder has a `README.md` with its purpose and files. Each output folder has a `README.md` with stats about the
result and a `log.txt` of the run that produced it.

Large files (zip, dump, Qdrant storage) are gitignored; READMEs, logs and the counts are committed.
