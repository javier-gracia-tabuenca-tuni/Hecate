# ChooseDimensions

Run summary written by the step. Environment `build`, run `source`, OMOP CDM `atlas-development-270609.finngen_omop_dev_5k`, written 2026-12-01 12:46.

## Output

- `atlas-development-270609.sandbox.cooccurrence_5k_known_pairs_source`: the known pairs of tokens with their PHOEBE `relationship_id`, type and split.
- `known_pairs.parquet`: the same, restricted to tokens with a vector; input to Validation.
- `dimensions.tsv`: per candidate d and type: number of tuning pairs, AUC and SNR.
- `chosen_d.tsv`: the chosen d, d95 and the rule used; input to Validation and Regression.

## Settings

| setting | value |
|---|---|
| candidates | 25, 50, 100, 200, 300, 500, 750, 1000 |
| select_by | related |
| tuning_share | 0.10 |
| random_pairs | 100,000 |
| max_known_pairs | 100,000 |
| related_phoebe | Patient context |
| similar_phoebe | Ontology-parent, Ontology-descendant |

## Known pairs

| type | relationship_id | split | pairs |
|---|---|---|---|
| related | Patient context | tuning | 577 |
| related | Patient context | validation | 5,521 |
| similar | Ontology-descendant | tuning | 231 |
| similar | Ontology-descendant | validation | 2,099 |
| similar | Ontology-parent | tuning | 362 |
| similar | Ontology-parent | validation | 3,431 |

## Candidate dimensions (tuning pairs)

| d | type | tuning_pairs | auc | snr |
|---|---|---|---|---|
| 25 | related | 577 | 0.70 | 2.55 |
| 25 | similar | 593 | 0.62 | 1.93 |
| 50 | related | 577 | 0.71 | 2.73 |
| 50 | similar | 593 | 0.63 | 2.16 |
| 100 | related | 577 | 0.71 | 2.83 |
| 100 | similar | 593 | 0.64 | 2.29 |
| 200 | related | 577 | 0.70 | 3.26 |
| 200 | similar | 593 | 0.65 | 2.73 |
| 300 | related | 577 | 0.71 | 3.31 |
| 300 | similar | 593 | 0.65 | 2.97 |
| 500 | related | 577 | 0.69 | 3.03 |
| 500 | similar | 593 | 0.65 | 3.22 |
| 750 | related | 577 | 0.69 | 2.69 |
| 750 | similar | 593 | 0.65 | 3.29 |
| 1,000 | related | 577 | 0.68 | 2.33 |
| 1,000 | similar | 593 | 0.65 | 3.28 |

## Chosen d

| d | d95 | rule |
|---|---|---|
| 50 | 757 | highest AUC of the related tuning pairs |

