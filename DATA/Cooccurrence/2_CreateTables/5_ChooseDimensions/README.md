# ChooseDimensions

## Description

For one run, builds the known pairs of tokens from PHOEBE recommendations, splits them into tuning and validation pairs,
and picks the number of dimensions `d` whose cosine best separates the tuning pairs from random pairs (AUC).

## How to use this step

```
./run.sh --run=source [ENV]
```

Read `3_Data/5_ChooseDimensions/<RUN>/README.md`: the known pairs per type and split, AUC and SNR per candidate `d`, and
the chosen `d`. The chosen `d` is used by Validation and Regression.

## Settings

| Key | Meaning |
|---|---|
| `dimensions.candidates` | values of `d` compared (those above the computed dimensions are skipped) |
| `dimensions.select_by` | the known-pair type whose AUC chooses `d`: `related` or `similar` |
| `dimensions.tuning_share` | share of the known pairs used here; the rest is kept for Validation |
| `dimensions.random_pairs` | random token pairs compared with the known pairs |
| `dimensions.max_known_pairs` | at most this many known pairs per type |
| `known_pairs.related_phoebe` | PHOEBE `relationship_id` values counted as related pairs |
| `known_pairs.similar_phoebe` | PHOEBE `relationship_id` values counted as similar pairs |

## Input

`<OUTPUT_PREFIX>pmi_<RUN>` (ComputePmi), `3_Data/4_ComputeSvd/<RUN>/embeddings.parquet` and `singular_values.parquet`
(ComputeSvd), `concept_relationship` of `DATASET_OMOP`, and the PHOEBE table `TABLE_CONCEPT_RECOMMENDED`.

## Action

1. **Known pairs**: two tokens are a known pair when their concepts, or the standard concepts they map to (`Maps to`),
   are a PHOEBE pair. A pair goes to the tuning split when a hash of the pair falls in `tuning_share`.
2. **Random pairs**: `random_pairs` pairs of tokens drawn at random (seed 1).
3. For each candidate `d`: the cosine of the first `d` dimensions; AUC (probability that a known pair has a higher
   cosine than a random pair) and SNR (mean cosine of known pairs / mean cosine of random pairs), per type.
4. The chosen `d` has the highest AUC for `select_by`; without such pairs, `d` is d95.

## Output

| Output | Content |
|---|---|
| `<OUTPUT_PREFIX>known_pairs_<RUN>` | `token_1`, `token_2`, `type`, `relationship_id`, `split` |
| `3_Data/5_ChooseDimensions/<RUN>/known_pairs.parquet` | the known pairs between tokens with a vector, input to Validation |
| `3_Data/5_ChooseDimensions/<RUN>/dimensions.tsv` | per `d` and type: tuning pairs, AUC, SNR |
| `3_Data/5_ChooseDimensions/<RUN>/chosen_d.tsv` | `d`, `d95`, the rule used |
| `3_Data/5_ChooseDimensions/<RUN>/` | `README.md`, `ChooseDimensions.log` |
