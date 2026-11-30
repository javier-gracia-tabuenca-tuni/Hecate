# Embedding settings on the benchmark's hard candidates

gemini-embedding-001 rows: task types; `g2:` rows: gemini-embedding-2 with task prefixes. 768 dims unless stated.

Each query's candidates: expected concept + top 20 standard concepts from each system (sets A and C, 611 queries, 14934 candidate names). Re-ranked by cosine; this compares task types on near misses, not full-index search. MRR (Hit@1); best per column in bold.

| Query → document task type | A | A/abbreviation | A/eponym | A/lay | A/misspelling | C |
|---|---|---|---|---|---|---|
| current: RETRIEVAL_QUERY → RETRIEVAL_DOCUMENT | 0.531 (0.38) | 0.436 (0.26) | 0.512 (0.36) | 0.359 (0.17) | 0.814 (0.73) | 0.974 (0.95) |
| RETRIEVAL_DOCUMENT both (symmetric, API-only) | 0.585 (0.45) | 0.421 (0.28) | 0.546 (0.41) | 0.528 (0.35) | 0.836 (0.75) | 0.987 (0.97) |
| SEMANTIC_SIMILARITY both | 0.577 (0.44) | 0.376 (0.20) | 0.547 (0.40) | 0.510 (0.32) | 0.866 (0.80) | 0.989 (0.98) |
| CLUSTERING both | 0.555 (0.42) | 0.406 (0.24) | 0.608 (0.49) | 0.395 (0.20) | 0.814 (0.74) | 0.930 (0.89) |
| CLASSIFICATION both | 0.612 (0.48) | 0.499 (0.36) | 0.597 (0.48) | 0.495 (0.30) | 0.854 (0.79) | 0.973 (0.95) |
| QUESTION_ANSWERING → RETRIEVAL_DOCUMENT | 0.533 (0.38) | 0.430 (0.24) | 0.521 (0.37) | 0.385 (0.22) | 0.794 (0.68) | 0.975 (0.95) |
| FACT_VERIFICATION → RETRIEVAL_DOCUMENT | 0.556 (0.41) | 0.478 (0.31) | 0.531 (0.39) | 0.387 (0.20) | 0.823 (0.74) | 0.969 (0.95) |
| current pair at 3072 dims | 0.521 (0.37) | 0.421 (0.24) | 0.510 (0.36) | 0.349 (0.17) | 0.803 (0.71) | 0.975 (0.95) |
| SEMANTIC_SIMILARITY both at 3072 dims | 0.578 (0.44) | 0.376 (0.20) | 0.549 (0.41) | 0.514 (0.32) | 0.866 (0.80) | 0.989 (0.98) |
| RETRIEVAL_DOCUMENT both at 1024 dims | 0.580 (0.45) | 0.418 (0.28) | 0.540 (0.40) | 0.524 (0.35) | 0.831 (0.75) | 0.987 (0.97) |
| RETRIEVAL_DOCUMENT both at 1536 dims | 0.580 (0.45) | 0.421 (0.28) | 0.543 (0.40) | 0.525 (0.35) | 0.823 (0.74) | 0.987 (0.97) |
| RETRIEVAL_DOCUMENT both at 3072 dims | 0.579 (0.45) | 0.415 (0.27) | 0.540 (0.40) | 0.524 (0.35) | 0.829 (0.75) | 0.987 (0.97) |
| g2: search result query → document | 0.556 (0.41) | 0.343 (0.17) | 0.581 (0.45) | 0.473 (0.29) | 0.826 (0.75) | 0.979 (0.96) |
| g2: document format both | 0.585 (0.44) | 0.386 (0.20) | 0.599 (0.47) | 0.512 (0.31) | 0.841 (0.77) | 0.983 (0.97) |
| g2: sentence similarity both | 0.671 (0.53) | 0.590 (0.43) | 0.675 (0.54) | 0.569 (0.37) | 0.852 (0.77) | 0.982 (0.96) |
| g2: classification both | 0.643 (0.50) | 0.476 (0.27) | 0.686 (0.57) | 0.544 (0.34) | 0.869 (0.81) | 0.940 (0.91) |
| g2: clustering both | 0.596 (0.45) | 0.463 (0.29) | 0.596 (0.44) | 0.505 (0.33) | 0.819 (0.74) | 0.913 (0.86) |
| g2: no prefix both | 0.546 (0.40) | 0.456 (0.31) | 0.583 (0.44) | 0.366 (0.19) | 0.783 (0.67) | 0.959 (0.94) |
| g2: search result query → document at 3072 dims | 0.560 (0.41) | 0.348 (0.17) | 0.586 (0.46) | 0.481 (0.28) | 0.823 (0.75) | 0.977 (0.96) |
| g2: document format both at 3072 dims | 0.587 (0.44) | 0.381 (0.19) | 0.600 (0.47) | 0.525 (0.33) | 0.841 (0.77) | 0.985 (0.97) |
| 001 RETRIEVAL_DOCUMENT both + 'Medical term:' | **0.741 (0.59)** | 0.724 (0.53) | 0.700 (0.55) | 0.659 (0.47) | 0.878 (0.81) | 0.991 (0.98) |
| 001 RETRIEVAL_DOCUMENT both + 'Medical term:' on the query only (no rebuild) | 0.689 (0.53) | **0.751 (0.59)** | **0.787 (0.69)** | 0.516 (0.31) | 0.716 (0.55) | 0.977 (0.96) |
| g2: 'Medical term:' (no task prefix) both | 0.702 (0.55) | 0.645 (0.45) | 0.725 (0.57) | 0.577 (0.38) | 0.865 (0.79) | 0.968 (0.94) |
| g2: sentence similarity + 'Medical term:' both | 0.741 (0.59) | 0.710 (0.53) | 0.667 (0.49) | **0.689 (0.52)** | **0.888 (0.82)** | 0.993 (0.98) |
| g2: custom task 'medical term similarity' both | 0.722 (0.57) | 0.694 (0.51) | 0.694 (0.53) | 0.648 (0.47) | 0.850 (0.77) | **0.995 (0.99)** |
| g2: sentence similarity + full medical instruction both | 0.711 (0.57) | 0.712 (0.54) | 0.662 (0.52) | 0.586 (0.40) | 0.881 (0.80) | 0.992 (0.98) |
