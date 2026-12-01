# Generate embeddings

Builds the Qdrant collections Hecate searches, from the vocabulary CSVs. It runs on the GCP VM (see `VM_SETUP.md`).
Settings come from `DATA/data.yaml` (`embeddings:` section) and the output goes to [`../3_OutputEmbeddings/`](../3_OutputEmbeddings/README.md).

## What the remote needs

This folder holds all the code. Besides it, the VM needs (all synced by the rsync in `VM_SETUP.md`):

| Needed | Where | Used for |
|---|---|---|
| `data.yaml` | `DATA/data.yaml` | Settings: model, dimensions, task type, text prefix, regions, Qdrant image, price |
| Vocabulary zip | `DATA/Vocabulary/FinOMOP_vocabularies.zip` | CONCEPT and CONCEPT_SYNONYM are unzipped into `work/` |
| Service account key | `~/gcp-key.json`, passed as `GOOGLE_APPLICATION_CREDENTIALS` | Vertex AI access |
| Docker, `unzip`, `python3-venv` | the VM | Qdrant container; `build.sh` creates `venv/` and installs `requirements.txt` |

Current settings (from `data.yaml`): `gemini-embedding-001`, 768 dims, task type `RETRIEVAL_DOCUMENT` for stored names and
queries (symmetric), text prefix `Clinical term: ` on every embedded text, requests spread over 9 EU regions. The API must
use the same model, dimensions, task type and prefix (`EMBEDDING_*` in the `Dockerfile`). The reasons are in
[`../1_Research/embeddingSettingComparison.md`](../1_Research/embeddingSettingComparison.md).

## Files

| File | Purpose |
|---|---|
| `build.sh` | Runs the whole step: unzips CONCEPT and CONCEPT_SYNONYM into `work/`, starts a Qdrant container on `../3_OutputEmbeddings/qdrant_storage`, runs the two scripts below, stops Qdrant. Appends everything to `../3_OutputEmbeddings/log.txt`. |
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
