# Benchmark: runs of our system vs pantheon

MRR per set (Hit@1 in brackets); the best per row in bold. Same 608 queries; pantheon's responses are the same cached ones for every run.

| Set | ours previous (RETRIEVAL_QUERY) | ours symmetric (RETRIEVAL_DOCUMENT) | pantheon |
|---|---|---|---|
| A. Curated (all) | 0.677 (0.53) | 0.732 (0.66) | **0.880** (0.84) |
|   abbreviations | 0.511 (0.27) | 0.444 (0.33) | **0.875** (0.87) |
|   eponyms | 0.622 (0.46) | 0.769 (0.69) | **0.894** (0.85) |
|   lay terms | 0.691 (0.60) | 0.752 (0.67) | **0.754** (0.67) |
|   misspellings | 0.876 (0.80) | 0.967 (0.93) | **1.000** (1.00) |
| B. ICD names | **1.000** (1.00) | **1.000** (1.00) | **1.000** (1.00) |
| C. Perturbed (all) | 0.969 (0.94) | **0.987** (0.98) | 0.978 (0.96) |
|   typo | 0.972 (0.95) | **1.000** (1.00) | 0.995 (0.99) |
|   word order | 0.967 (0.94) | **0.975** (0.96) | 0.961 (0.93) |
| D. Finnish | **1.000** (1.00) | **1.000** (1.00) | 0.304 (0.20) |

Paired comparison with pantheon (MRR ours − pantheon, 95% CI; Hit@1 only ours / only pantheon; McNemar p):

| Set | previous (RETRIEVAL_QUERY) | symmetric (RETRIEVAL_DOCUMENT) |
|---|---|---|
| A | -0.203 (-0.288 to -0.126); 0/18; p=7.6e-06 | -0.148 (-0.252 to -0.054); 2/13; p=0.0074 |
| B | +0.000 (+0.000 to +0.000); 0/0; p=1 | +0.000 (+0.000 to +0.000); 0/0; p=1 |
| C | -0.009 (-0.032 to +0.014); 7/10; p=0.63 | +0.009 (-0.010 to +0.030); 8/4; p=0.39 |
| D | +0.696 (+0.635 to +0.752); 120/0; p=1.5e-36 | +0.696 (+0.635 to +0.752); 120/0; p=1.5e-36 |

Latency of ours (`/api/search_standard`): previous (RETRIEVAL_QUERY): p50 1.52 s, p95 2.41 s; symmetric (RETRIEVAL_DOCUMENT): p50 1.42 s, p95 2.06 s
