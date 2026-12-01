# Regression

## Description

For one run, the KESER regression: for each target token, its vector is regressed on the vectors of its nearest tokens
with a non-negative LASSO, and the tokens with a positive coefficient are the target's related tokens.

## How to use this step

```
./run.sh --run=source [ENV]
```

Read `3_Data/7_Regression/<RUN>/README.md`: how many tokens were selected per target, and examples.

## Settings

| Key | Meaning |
|---|---|
| `regression.n_targets` | the tokens with the most persons used as targets |
| `regression.candidates` | each target is regressed on this many nearest tokens by cosine |
| `regression.max_selected` | at most this many selected tokens per target |
| `regression.n_lambdas` | penalty values on the LASSO path, from the largest down to 1% of it |

## Input

`3_Data/3_ComputePmi/<RUN>/tokens.parquet`, `3_Data/4_ComputeSvd/<RUN>/embeddings.parquet` and
`3_Data/5_ChooseDimensions/<RUN>/chosen_d.tsv`.

## Action

1. The first `d` dimensions of every vector, scaled to length 1.
2. For each target: the `candidates` tokens with the highest cosine; the non-negative LASSO path of the target's vector
   on theirs (`glmnet`, no intercept, no standardisation), `n_lambdas` penalties from the largest down to 1% of it.
3. Among the penalties selecting between 1 and `max_selected` tokens, the one with the lowest BIC,
   `n · ln(RSS / n) + df · ln(n)` with `n = d`; the tokens with a positive coefficient are selected.

## Output

| Output | Content |
|---|---|
| `<OUTPUT_PREFIX>related_<RUN>` | per target: selected tokens with `rank`, `coef`, `cosine`, and both concepts' codes and names |
| `3_Data/7_Regression/<RUN>/related.parquet` | the same |
| `3_Data/7_Regression/<RUN>/` | `README.md`, `Regression.log` |
