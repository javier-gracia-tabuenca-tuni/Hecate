# Validation

Run summary written by the step. Environment `build`, run `standard`, OMOP CDM `atlas-development-270609.finngen_omop_dev_5k`, written 2026-12-01 12:53.

## Output

- `validation.tsv`: per score and group of validation pairs: number of pairs, AUC against random pairs, SNR (mean score of known pairs / mean score of random pairs) and both means.

## Scores

Validation pairs: the known pairs of ChooseDimensions not used to choose d. Random pairs: 99,973.

| score | group | pairs | auc | snr |
|---|---|---|---|---|
| cosine, chosen d = 300 | related | 4,655 | 0.69 | 3.30 |
| cosine, chosen d = 300 | related: Patient context | 4,655 | 0.69 | 3.30 |
| cosine, chosen d = 300 | similar | 4,331 | 0.60 | 2.63 |
| cosine, chosen d = 300 | similar: Ontology-descendant | 927 | 0.69 | 3.05 |
| cosine, chosen d = 300 | similar: Ontology-parent | 3,404 | 0.57 | 2.51 |
| cosine, d95 = 833 | related | 4,655 | 0.67 | 2.69 |
| cosine, d95 = 833 | related: Patient context | 4,655 | 0.67 | 2.69 |
| cosine, d95 = 833 | similar | 4,331 | 0.60 | 3.01 |
| cosine, d95 = 833 | similar: Ontology-descendant | 927 | 0.68 | 3.40 |
| cosine, d95 = 833 | similar: Ontology-parent | 3,404 | 0.58 | 2.90 |
| SPPMI (no embedding) | related | 4,655 | 0.62 | 9.31 |
| SPPMI (no embedding) | related: Patient context | 4,655 | 0.62 | 9.31 |
| SPPMI (no embedding) | similar | 4,331 | 0.58 | 26.17 |
| SPPMI (no embedding) | similar: Ontology-descendant | 927 | 0.53 | 7.31 |
| SPPMI (no embedding) | similar: Ontology-parent | 3,404 | 0.59 | 31.31 |

