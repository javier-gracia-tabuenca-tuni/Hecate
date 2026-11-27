# Generate embeddings

Builds the Qdrant collections Hecate searches, from the vocabulary CSVs. Settings come from `DATA/data.yaml`
(model, dimensions, GCP project and region, Qdrant version, price for the cost estimate).

| File | Purpose |
|---|---|
| `build.sh` | Runs the whole step: unzips CONCEPT and CONCEPT_SYNONYM into `work/`, starts a Qdrant container on `../output_embeddings/qdrant_storage`, runs the two scripts below, stops Qdrant. Appends everything to `../output_embeddings/log.txt`. |
| `build_collections.py` | Reads the CSVs with DuckDB, groups by name, embeds each distinct name with Vertex AI (250 names per request, parallel), upserts to Qdrant. Resumable (checkpoint per collection). Writes `build_stats_<collection>.json` with time, requests, retries, tokens and truncated payloads. |
| `validate_collections.py` | Checks the collections against the CSVs, writes `all_pairs.txt`, `validation_report.txt` and the output `README.md` (stats + estimated cost in EUR). |
| `requirements.txt` | duckdb, pyyaml, qdrant-client, google-genai |
| `VM_SETUP.md` | The GCP VM `hecate-embedding`: access, running this step and Hecate there |

## Collections

| Collection | One point per | Payload |
|---|---|---|
| `concepts` | distinct `concept_name` in CONCEPT.csv | `concept_name`, `concept_name_lower` (keyword index), `concepts`: every concept with that name |
| `synonyms` | distinct `concept_synonym_name` (joined to CONCEPT.csv) | same, `concepts` = concepts with that synonym (Finnish names included) |

Point ids are `uuid5("<collection>/<name>")`, so re-runs overwrite instead of duplicating. Vectors are normalised and
stored on disk (memory-mapped). If a payload exceeds Qdrant's request limit (one name has 464,018 concepts), its
`concepts` list is halved until it fits and the point gets `concepts_truncated: true`. The validation report lists those points.

## Run

```bash
export GOOGLE_APPLICATION_CREDENTIALS=~/gcp-key.json   # service account with Vertex AI access
./build.sh --workers 24 --fresh        # full rebuild (~8M names, a few hours)
./build.sh --workers 24                # resume after a stop (Ctrl+C / SIGTERM saves a checkpoint)
./build.sh --limit 20000 --collection concepts --fresh   # quick test
```
