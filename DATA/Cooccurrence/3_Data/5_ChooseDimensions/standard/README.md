# ChooseDimensions

Run summary written by the step. Environment `build`, run `standard`, OMOP CDM `atlas-development-270609.finngen_omop_dev_5k`, written 2026-12-01 12:53.

## Output

- `atlas-development-270609.sandbox.cooccurrence_5k_known_pairs_standard`: the known pairs of tokens with their PHOEBE `relationship_id`, type and split.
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
| related | Patient context | tuning | 494 |
| related | Patient context | validation | 4,655 |
| similar | Ontology-descendant | tuning | 103 |
| similar | Ontology-descendant | validation | 927 |
| similar | Ontology-parent | tuning | 355 |
| similar | Ontology-parent | validation | 3,404 |

## Candidate dimensions (tuning pairs)

| d | type | tuning_pairs | auc | snr |
|---|---|---|---|---|
| 25 | related | 494 | 0.69 | 2.54 |
| 25 | similar | 458 | 0.57 | 1.72 |
| 50 | related | 494 | 0.69 | 2.86 |
| 50 | similar | 458 | 0.59 | 2.04 |
| 100 | related | 494 | 0.69 | 3.01 |
| 100 | similar | 458 | 0.59 | 2.16 |
| 200 | related | 494 | 0.70 | 3.32 |
| 200 | similar | 458 | 0.60 | 2.61 |
| 300 | related | 494 | 0.71 | 3.38 |
| 300 | similar | 458 | 0.59 | 2.80 |
| 500 | related | 494 | 0.68 | 3.13 |
| 500 | similar | 458 | 0.60 | 3.14 |
| 750 | related | 494 | 0.68 | 2.85 |
| 750 | similar | 458 | 0.61 | 3.30 |
| 1,000 | related | 494 | 0.67 | 2.40 |
| 1,000 | similar | 458 | 0.61 | 3.42 |

## Chosen d

| d | d95 | rule |
|---|---|---|
| 300 | 833 | highest AUC of the related tuning pairs |

