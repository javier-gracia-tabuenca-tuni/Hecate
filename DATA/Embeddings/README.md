# Embeddings

**Step:** embed every distinct concept name and synonym with Vertex AI (`gemini-embedding-001`, 768 dims) and store
the vectors in Qdrant. Hecate's search compares a query's embedding against these. The folders are numbered in the
order the work was done.

| Folder | Purpose | README |
|---|---|---|
| `1_Research/` | Why these settings: embedding model, vector search service, and embedding settings (task type, dimensions, instruction label) compared | [1_Research/README.md](1_Research/README.md) |
| `2_GenerateEmbeddings/` | Everything needed to build the embeddings on the remote VM: `build.sh`, the Python scripts, requirements and the VM setup | [2_GenerateEmbeddings/README.md](2_GenerateEmbeddings/README.md) |
| `3_OutputEmbeddings/` | The result: `qdrant_storage/`, `all_pairs.txt`, validation report, build stats, run log (mounted into the Hecate container) | [3_OutputEmbeddings/README.md](3_OutputEmbeddings/README.md) |
| `4_Benchmark/` | Our Hecate vs hecate.pantheon-hds.com: code, results and the final results table | [4_Benchmark/README.md](4_Benchmark/README.md) |

The `concepts` collection was called `meddra` in the original Hecate.

Large files (`qdrant_storage/`, `all_pairs.txt`, the benchmark's raw API responses) are gitignored; READMEs, logs and
stats are committed.
