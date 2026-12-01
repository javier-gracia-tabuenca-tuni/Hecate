# Benchmark: runs of our system vs pantheon

MRR per set (Hit@1 in brackets); the best per row in bold. Same 961 queries; pantheon's responses are the same cached ones for every run.

| Set | ours run 3 (no label) | ours run 4 (Clinical term:) | pantheon |
|---|---|---|---|
| A. Curated (all) | 0.647 (0.56) | **0.776** (0.69) | 0.727 (0.65) |
|   abbreviations | 0.320 (0.20) | **0.599** (0.46) | 0.534 (0.45) |
|   eponyms | 0.650 (0.56) | **0.817** (0.74) | 0.781 (0.70) |
|   lay terms | 0.709 (0.60) | **0.763** (0.65) | 0.666 (0.56) |
|   misspellings | 0.898 (0.86) | 0.925 (0.90) | **0.928** (0.90) |
| B. ICD names | **1.000** (1.00) | **1.000** (1.00) | **1.000** (1.00) |
| C. Perturbed (all) | 0.987 (0.98) | **0.990** (0.98) | 0.978 (0.96) |
|   typo | **1.000** (1.00) | 0.995 (0.99) | 0.995 (0.99) |
|   word order | 0.975 (0.96) | **0.985** (0.98) | 0.961 (0.93) |
| D. Finnish | **1.000** (1.00) | **1.000** (1.00) | 0.304 (0.20) |

Paired comparison with pantheon (MRR ours − pantheon, 95% CI; Hit@1 only ours / only pantheon; McNemar p):

| Set | run 3 (no label) | run 4 (Clinical term:) |
|---|---|---|
| A | -0.080 (-0.114 to -0.047); 26/64; p=7.7e-05 | +0.049 (+0.021 to +0.078); 43/29; p=0.12 |
| B | +0.000 (+0.000 to +0.000); 0/0; p=1 | +0.000 (+0.000 to +0.000); 0/0; p=1 |
| C | +0.009 (-0.011 to +0.029); 8/4; p=0.39 | +0.012 (-0.008 to +0.031); 8/3; p=0.23 |
| D | +0.696 (+0.630 to +0.757); 120/0; p=1.5e-36 | +0.696 (+0.630 to +0.757); 120/0; p=1.5e-36 |

Latency of ours (`/api/search_standard`): run 3 (no label): p50 1.31 s, p95 2.01 s; run 4 (Clinical term:): p50 1.06 s, p95 1.67 s
