# ComputeSvd

## Description

For one run, reduces the SPPMI matrix to `max_dims` dimensions with a truncated singular value decomposition. Each
token's vector is `U · s^power`; related tokens get close vectors even when they never occur together.

## How to use this step

```
./run.sh --run=source [ENV]
```

Read `3_Data/4_ComputeSvd/<RUN>/README.md`: the size of the matrix, d95 (the dimensions explaining 95% of the squared
Frobenius norm) and the share explained at several dimensions. If d95 is not reached, raise `svd.max_dims`.

## Settings

| Key | Meaning |
|---|---|
| `svd.max_dims` | singular vectors computed (at most the number of tokens − 2) |
| `svd.power` | vectors are `U` times the singular values to this power |

## Input

`3_Data/3_ComputePmi/<RUN>/sppmi.parquet` and `tokens.parquet` (ComputePmi).

## Action

1. The symmetric sparse matrix of the positive SPPMI values; tokens without a positive value get no vector.
2. Truncated SVD: dense for up to 2,000 tokens, otherwise randomized (Halko, Martinsson & Tropp 2011: 20 extra
   vectors, 4 power iterations) with sparse products only.
3. `V = U · s^power`; the share explained by the first `d` dimensions is `Σ s² / ‖M‖²_F`.

## Output

| Output | Content |
|---|---|
| `3_Data/4_ComputeSvd/<RUN>/embeddings.parquet` | `token_id` and its vector `d1` ... `d<k>` |
| `3_Data/4_ComputeSvd/<RUN>/singular_values.parquet` | per dimension: singular value, cumulative share explained (full precision) |
| `3_Data/4_ComputeSvd/<RUN>/singular_values.tsv` | the same, formatted |
| `3_Data/4_ComputeSvd/<RUN>/` | `README.md`, `ComputeSvd.log` |
