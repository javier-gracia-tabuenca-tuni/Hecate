# Embeddings

**Step:** embed every distinct concept name and synonym with Vertex AI and store the vectors in Qdrant. Hecate's
search compares a query's embedding against these.

| Folder / file | Purpose |
|---|---|
| `generate_embeddings/build_collections.py` | Builds the Qdrant collections: `meddra` (one point per distinct concept_name) and `synonyms` (one point per distinct concept_synonym_name). Each point's payload lists the concepts with that name. |
| `generate_embeddings/build.sh` | Sets up the Python venv and Qdrant, then runs the builder |
| `generate_embeddings/config.template`, `requirements.txt`, `test_connection.py` | Builder configuration, dependencies, connection check |
| `generate_embeddings/VM_SETUP.md` | How to create and use the GCP VM `hecate-embedding` that runs the build |
| `output_embeddings/` | Output: `qdrant_storage/`, `all_pairs.txt`, `validation_report.txt`, `README.md` (stats), `log.txt` |

⚠️ Being updated (PLAN steps 4–5): read the CSVs from the zip directly, switch to `gemini-embedding-001` at 768 dims,
read settings from `DATA/data.yaml`, and write the stats README, log and validation report.
