# Validation

## Description

For one run, measures on the validation split of the known pairs, not used to choose `d`, how well three scores
separate known pairs from random pairs: the cosine at the chosen `d`, the cosine at d95, and the SPPMI value itself.

## How to use this step

```
./run.sh --run=source [ENV]
```

Read `3_Data/6_Validation/<RUN>/README.md`: AUC and SNR per score, per type and per PHOEBE `relationship_id`.

## Settings

| Key | Meaning |
|---|---|
| `dimensions.random_pairs` | random token pairs compared with the known pairs |

## Input

`3_Data/3_ComputePmi/<RUN>/sppmi.parquet`, `3_Data/4_ComputeSvd/<RUN>/embeddings.parquet`,
`3_Data/5_ChooseDimensions/<RUN>/known_pairs.parquet` and `chosen_d.tsv`.

## Action

For each score and group of validation pairs (type, and type with `relationship_id`): AUC against random pairs (seed
2), SNR, and the mean score of known and random pairs. A pair without a positive SPPMI scores 0 on the SPPMI score.

## Output

| Output | Content |
|---|---|
| `3_Data/6_Validation/<RUN>/validation.tsv` | per score and group: pairs, AUC, SNR, mean scores |
| `3_Data/6_Validation/<RUN>/` | `README.md`, `Validation.log` |
