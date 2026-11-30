# gemini-embedding-001 task types on the benchmark's hard candidates

Each query's candidates: expected concept + top 20 standard concepts from each system (sets A and C, 258 queries, 7008 candidate names). Re-ranked by cosine; this compares task types on near misses, not full-index search. MRR (Hit@1); best per column in bold.

| Query → document task type | A | A/abbreviation | A/eponym | A/lay | A/misspelling | C |
|---|---|---|---|---|---|---|
| current: RETRIEVAL_QUERY → RETRIEVAL_DOCUMENT | 0.625 (0.47) | 0.588 (0.40) | 0.653 (0.46) | 0.378 (0.13) | 0.884 (0.87) | 0.974 (0.95) |
| RETRIEVAL_DOCUMENT both (symmetric, API-only) | 0.702 (0.57) | 0.558 (0.40) | 0.740 (0.62) | 0.610 (0.40) | **0.907 (0.87)** | 0.987 (0.97) |
| SEMANTIC_SIMILARITY both | 0.682 (0.53) | 0.566 (0.40) | 0.703 (0.54) | 0.560 (0.33) | 0.902 (0.87) | **0.989 (0.98)** |
| CLUSTERING both | 0.659 (0.53) | 0.490 (0.33) | **0.778 (0.69)** | 0.502 (0.27) | 0.881 (0.87) | 0.930 (0.89) |
| CLASSIFICATION both | **0.705 (0.57)** | 0.643 (0.47) | 0.693 (0.54) | 0.576 (0.40) | 0.906 (0.87) | 0.973 (0.95) |
| QUESTION_ANSWERING → RETRIEVAL_DOCUMENT | 0.622 (0.47) | 0.548 (0.33) | 0.693 (0.54) | 0.402 (0.20) | 0.854 (0.80) | 0.974 (0.95) |
| FACT_VERIFICATION → RETRIEVAL_DOCUMENT | 0.668 (0.53) | **0.713 (0.60)** | 0.656 (0.46) | 0.409 (0.20) | 0.893 (0.87) | 0.969 (0.95) |
| current pair at 3072 dims | 0.610 (0.47) | 0.578 (0.40) | 0.653 (0.46) | 0.332 (0.13) | 0.884 (0.87) | 0.975 (0.95) |
| SEMANTIC_SIMILARITY both at 3072 dims | 0.683 (0.53) | 0.565 (0.40) | 0.704 (0.54) | 0.567 (0.33) | 0.897 (0.87) | **0.989 (0.98)** |
| RETRIEVAL_DOCUMENT both at 1024 dims | 0.704 (0.57) | 0.564 (0.40) | 0.740 (0.62) | **0.612 (0.40)** | **0.907 (0.87)** | 0.987 (0.97) |
| RETRIEVAL_DOCUMENT both at 1536 dims | 0.700 (0.57) | 0.561 (0.40) | 0.740 (0.62) | 0.610 (0.40) | 0.896 (0.87) | 0.987 (0.97) |
| RETRIEVAL_DOCUMENT both at 3072 dims | 0.700 (0.57) | 0.561 (0.40) | 0.740 (0.62) | 0.608 (0.40) | 0.895 (0.87) | 0.987 (0.97) |
