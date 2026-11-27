# Output: embeddings

**Not generated yet.** The embedding build replaces this file with the stats of the run and writes:

- `qdrant_storage/`: Qdrant storage with the `concepts` and `synonyms` collections. Mounted read-write at `/data/embeddings`.
- `all_pairs.txt`: concept-name → point-id index the API loads at startup.
- `validation_report.txt`: the collections checked against the input vocabulary tables.
- `log.txt`: log of the run.
