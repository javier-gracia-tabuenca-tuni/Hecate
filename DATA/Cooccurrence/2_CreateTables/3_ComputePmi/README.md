# ComputePmi

## Description

For one run, computes the year-stratified PMI (pointwise mutual information) and SPPMI (shifted positive PMI) of every
pair of tokens, and exports the positive SPPMI values for ComputeSvd. The expected count of a pair is summed over
calendar years, so codes recorded only in the same years don't look related for that reason alone (see
[`accountForTimeDifferences.options.md`](../../1_Research/FullFinnGen/accountForTimeDifferences.options.md)).

## How to use this step

```
./run.sh --run=source [ENV]
```

Read `3_Data/3_ComputePmi/<RUN>/README.md`: pairs kept and dropped, the distribution of PMI, how much the stratified PMI
differs from the unstratified one, and the pairs with the highest PMI.

## Settings

| Key | Meaning |
|---|---|
| `pmi.min_pair_persons` | a pair with fewer persons, summed over the years, is dropped |
| `pmi.shift_k` | `SPPMI = max(PMI − log k, 0)` |

## Input

`<OUTPUT_PREFIX>pairs_<RUN>` and `<OUTPUT_PREFIX>tokens_<RUN>` (CreateCooccurrence), `concept` of `DATASET_OMOP`.

## Action

With `n(w,c,y)` the persons with the pair in year `y`, `m(w,y) = Σ_c n(w,c,y)` and `D(y) = Σ_w m(w,y)`, all from every
pair:

```
observed(w,c) = Σ_y n(w,c,y)                         pairs with observed < min_pair_persons are dropped
expected(w,c) = Σ_y m(w,y) · m(c,y) / D(y)
PMI(w,c)      = ln( observed / expected )
SPPMI(w,c)    = max( PMI − ln k , 0 )
```

The unstratified `expected_unstratified = M(w) · M(c) / D` and `pmi_unstratified` are kept for comparison.

## Output

| Output | Content |
|---|---|
| `<OUTPUT_PREFIX>pmi_<RUN>` | `token_1`, `token_2`, `n_persons`, `expected`, `pmi`, `sppmi`, `expected_unstratified`, `pmi_unstratified` |
| `<OUTPUT_PREFIX>token_info_<RUN>` | per token: concept name, vocabulary, code, class, domain, persons, first and last year |
| `3_Data/3_ComputePmi/<RUN>/sppmi.parquet` | the pairs with SPPMI > 0, input to ComputeSvd |
| `3_Data/3_ComputePmi/<RUN>/tokens.parquet` | the token info |
| `3_Data/3_ComputePmi/<RUN>/` | `README.md`, `ComputePmi.log` |
