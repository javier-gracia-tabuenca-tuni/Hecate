# Vector Search Service: Qdrant vs FAISS vs pgvector

## Problem

New searches in our Hecate took 2.5–5.5 s, while hecate.pantheon-hds.com answers in milliseconds.

Measured on the VM (`hecate-embedding`, 15 GB RAM):

| | Time |
|---|---|
| Repeated query (all cached) | 0.06 s |
| New query, `/api/search` | 2.4–5.5 s |
| One Qdrant search on its own (no embedding) | 2.5–4.3 s |

The cause is **RAM, not the search engine**. 8M vectors × 768 dims × 4 bytes ≈ 24.7 GB do not fit in 15 GB, so the
vectors are stored on disk (memory-mapped). Each new search reads thousands of scattered vectors from disk, and
`/api/search` searches two collections (`concepts`, `synonyms`).

Qdrant storage (29 GB) is over 80% vectors:

| | Size |
|---|---|
| Vectors (float32) | 24.7 GB |
| Payloads (concepts per name) | 3.6 GB |
| Name index (`concept_name_lower`) | 1.3 GB |
| HNSW graph | 0.3 GB |

## Options

Every engine is fast only when it searches data in RAM. So the options are more RAM or smaller vectors.

| | Qdrant (current) | FAISS | pgvector |
|---|---|---|---|
| What it is | Vector database service | Library inside the program; index in RAM or one file | Postgres extension |
| Stores payloads / filters | Yes | No: vectors + numeric ids only | Yes (SQL) |
| Same 24.7 GB problem without compression | Yes | Yes | Yes (indexes don't have to fit in RAM, but are much faster if they do), and shares RAM with the 15 GB vocabulary DB |
| Compression | 8-bit scalar, binary, product quantization | 8-bit scalar, product quantization (its strength, ~0.6 GB), binary | halfvec (16-bit), binary with re-ranking by the original vectors |
| Change needed | Config only | Rewrite the API's search part; payload features (exact names, concept lists, recommendations) move to Postgres | Rewrite the search part; rebuild indexes in Postgres |

FAISS does not need pgvector; they are independent alternatives.

## int8 scalar quantization

Each of the 768 numbers is mapped to one of 256 levels and stored in 1 byte instead of 4 (Qdrant: float32 → uint8).

- **Advantages:** 4× smaller (24.7 → ~6.2 GB, fits in RAM), faster comparisons, no re-embedding or Vertex AI cost.
  Qdrant: "the error introduced by scalar quantization is usually less than 1%".
- **Drawbacks:** distances become approximate (near-ties can swap); value ranges are learned from the data; some
  minutes to build.

| | Qdrant | FAISS (`SQ8`) |
|---|---|---|
| Original float32 vectors | Kept **on disk** | Discarded, unless `IndexRefineFlat` keeps them **in RAM** (+24.7 GB) |
| Search | int8 in RAM for 2× candidates (`oversampling`), then **rescores them with the originals**. Rescoring is **off by default** for scalar quantization; the query must set `rescore: true` | int8 only; two passes with the refine layer, whose `k_factor` (default 1) must be raised to get extra candidates |
| Scores | Recomputed from the original vectors for the returned points | Approximate (unless refined) |
| Value ranges | `quantile: 0.99` ignores the 1% most extreme values (the docs don't say whether ranges are per dimension) | One per dimension by default (`QT_8bit`; `QT_8bit_uniform` shares one) |

Both use the same compression (pgvector can do the same two passes with binary quantization). Qdrant can keep the precise copy on disk and read only the few hundred candidates
it rescores; FAISS's refine layer needs the originals in RAM, which does not fit in 15 GB.

## Decision

**Keep Qdrant and enable int8 scalar quantization** on `concepts` and `synonyms` (2026-11-30):

- `quantization_config: scalar int8, quantile 0.99, always_ram: true`; float32 originals stay on disk.
  (`always_ram` is accepted by our Qdrant 1.18; newer Qdrant docs describe a `memory` setting instead, e.g. `pinned`.)
- The API searches with `rescore: true, oversampling: 2.0` (`quantized_search_params` in `api/src/api.rs`). This is
  required: without it Qdrant would return int8 scores. With it, results are rescored with the originals, so scores
  and thresholds (0.5 neighbour cutoff, 0.9 similarity) behave as before.
- `build_collections.py` creates new collections with the same setting.
- No code rewrite, no re-embedding, reversible (`"quantization_config": "Disabled"`).

**Revisit FAISS** (e.g. IVF-PQ with 64-byte codes, ~0.6 GB) only if a single-file or airgapped deployment becomes a goal.
Alternative without compression: a VM with 32 GB RAM (n2-highmem-4), at a higher monthly cost.

## References

- Qdrant quantization: https://qdrant.tech/documentation/guides/quantization/
- FAISS index types: https://github.com/facebookresearch/faiss/wiki/Faiss-indexes
- FAISS scalar quantizer / refine: https://github.com/facebookresearch/faiss/blob/main/faiss/impl/ScalarQuantizer.h, https://github.com/facebookresearch/faiss/blob/main/faiss/IndexRefine.h
- pgvector: https://github.com/pgvector/pgvector
