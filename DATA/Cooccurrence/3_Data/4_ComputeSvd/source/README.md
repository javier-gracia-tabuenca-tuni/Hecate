# ComputeSvd

Run summary written by the step. Environment `build`, run `source`, OMOP CDM `atlas-development-270609.finngen_omop_dev_5k`, written 2026-12-01 12:46.

## Output

- `embeddings.parquet`: one row per token: `token_id` and its vector `d1` ... `d<k>`, input to ChooseDimensions.
- `singular_values.parquet`, `singular_values.tsv`: per dimension, the singular value and the cumulative share of the squared Frobenius norm (the parquet at full precision).

## Settings

| setting | value |
|---|---|
| max_dims | 1,000 |
| power | 0.50 |

## Matrix

| measure | value |
|---|---|
| tokens in the matrix | 3,945 |
| tokens without a positive SPPMI (no vector) | 452 |
| non-zero values | 359,284 |
| singular vectors computed (k) | 1,000 |
| d95 (95% of the squared Frobenius norm) | 757 |

## Cumulative share explained

| dimensions | share explained |
|---|---|
| 10 | 0.46 |
| 25 | 0.61 |
| 50 | 0.68 |
| 100 | 0.73 |
| 200 | 0.79 |
| 300 | 0.83 |
| 500 | 0.90 |
| 750 | 0.95 |
| 1,000 | 0.98 |

