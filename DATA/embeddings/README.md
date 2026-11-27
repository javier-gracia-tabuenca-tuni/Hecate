# Embeddings

**Step:** embed every distinct concept name and synonym with Vertex AI (`gemini-embedding-001`, 768 dims) and store
the vectors in Qdrant. Hecate's search compares a query's embedding against these.

| Folder / file | Purpose |
|---|---|
| `generate_embeddings/build.sh` | Runs the whole step (inputs, Qdrant container, build, validation) |
| `generate_embeddings/build_collections.py` | Builds the Qdrant collections: `concepts` (one point per distinct concept_name) and `synonyms` (one point per distinct concept_synonym_name). Each point's payload lists the concepts with that name. |
| `generate_embeddings/validate_collections.py` | Checks the collections against the input tables; writes `all_pairs.txt`, the validation report and the output README |
| `generate_embeddings/requirements.txt` | Python dependencies |
| `generate_embeddings/VM_SETUP.md` | The GCP VM `hecate-embedding` that runs the build and Hecate |
| `output_embeddings/` | Output: `qdrant_storage/`, `all_pairs.txt`, `validation_report.txt`, `build_stats_*.json`, `README.md` (stats, time, estimated cost), `log.txt` |

The `concepts` collection was called `meddra` in the original Hecate.
