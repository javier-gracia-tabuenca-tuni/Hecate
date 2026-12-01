# ComputeSvd

Run summary written by the step. Environment `build`, run `standard`, OMOP CDM `atlas-development-270609.finngen_omop_dev_5k`, written 2026-12-01 12:53.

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
| tokens in the matrix | 3,189 |
| tokens without a positive SPPMI (no vector) | 1,444 |
| non-zero values | 281,362 |
| singular vectors computed (k) | 1,000 |
| d95 (95% of the squared Frobenius norm) | 833 |

## Cumulative share explained

| dimensions | share explained |
|---|---|
| 10 | 0.44 |
| 25 | 0.58 |
| 50 | 0.64 |
| 100 | 0.69 |
| 200 | 0.76 |
| 300 | 0.80 |
| 500 | 0.87 |
| 750 | 0.94 |
| 1,000 | 0.97 |

