# Validation

Run summary written by the step. Environment `build`, run `source`, OMOP CDM `atlas-development-270609.finngen_omop_dev_5k`, written 2026-12-01 12:47.

## Output

- `validation.tsv`: per score and group of validation pairs: number of pairs, AUC against random pairs, SNR (mean score of known pairs / mean score of random pairs) and both means.

## Scores

Validation pairs: the known pairs of ChooseDimensions not used to choose d. Random pairs: 99,976.

| score | group | pairs | auc | snr |
|---|---|---|---|---|
| cosine, chosen d = 50 | related | 5,521 | 0.71 | 2.69 |
| cosine, chosen d = 50 | related: Patient context | 5,521 | 0.71 | 2.69 |
| cosine, chosen d = 50 | similar | 5,530 | 0.63 | 2.10 |
| cosine, chosen d = 50 | similar: Ontology-descendant | 2,099 | 0.76 | 3.03 |
| cosine, chosen d = 50 | similar: Ontology-parent | 3,431 | 0.54 | 1.54 |
| cosine, d95 = 757 | related | 5,521 | 0.67 | 2.47 |
| cosine, d95 = 757 | related: Patient context | 5,521 | 0.67 | 2.47 |
| cosine, d95 = 757 | similar | 5,530 | 0.63 | 3.01 |
| cosine, d95 = 757 | similar: Ontology-descendant | 2,099 | 0.70 | 3.66 |
| cosine, d95 = 757 | similar: Ontology-parent | 3,431 | 0.58 | 2.61 |
| SPPMI (no embedding) | related | 5,521 | 0.60 | 9.61 |
| SPPMI (no embedding) | related: Patient context | 5,521 | 0.60 | 9.61 |
| SPPMI (no embedding) | similar | 5,530 | 0.56 | 24.84 |
| SPPMI (no embedding) | similar: Ontology-descendant | 2,099 | 0.51 | 2.22 |
| SPPMI (no embedding) | similar: Ontology-parent | 3,431 | 0.60 | 38.68 |

