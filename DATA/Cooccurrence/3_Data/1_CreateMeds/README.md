# CreateMeds

Run summary written by the step. Environment `build`, OMOP CDM `atlas-development-270609.finngen_omop_dev_5k`, written 2026-12-01 12:24.

## Output

BigQuery table `atlas-development-270609.sandbox.cooccurrence_5k_meds`: one row per `person_id`, `date`, `source_concept_id`, `concept_id`. Sources: condition, drug, procedure, device, measurement, observation. `use_atc_for_drugs`: TRUE.

## Validation

| check_name | check_description | status | n_violations |
|---|---|---|---|
| no_duplicate_rows | no duplicate (person_id, date, source_concept_id, concept_id) rows | PASS | 0 |
| a_concept_per_row | every row has source_concept_id or concept_id | PASS | 0 |
| no_null_person_or_date | no NULL person_id or date | PASS | 0 |
| date_in_plausible_range | date within [1900-01-01, today + 1 year] | FAIL | 3,098 |

## Overall

| rows | persons | source_concepts | standard_concepts | min_date | max_date |
|---|---|---|---|---|---|
| 3,762,700 | 5,000 | 13,636 | 8,512 | 1919-01-23 | 2088-01-12 |

## Rows per source table (before DISTINCT)

| source | rows | % without source concept | % without standard concept |
|---|---|---|---|
| drug | 1,601,987 | 0.00 | 0.00 |
| procedure | 659,018 | 0.00 | 37.79 |
| measurement | 658,434 | 0.00 | 0.00 |
| condition | 551,277 | 0.00 | 4.14 |
| observation | 331,815 | 0.00 | 0.00 |
| device | 281 | 0.00 | 0.00 |

## Mapping coverage per source vocabulary

| vocabulary_id | rows | % without standard concept |
|---|---|---|
| ATC | 1,599,301 | 0.00 |
| LOINC | 637,078 | 0.00 |
| ICD10 | 587,436 | 0.36 |
| NCSPfi | 318,087 | 10.12 |
| ICPC | 224,035 | 3.36 |
| SPAT | 204,334 | 55.54 |
| ICD10fi | 72,957 | 8.67 |
| HPN | 61,644 | 99.75 |
| HPO | 18,588 | 100.00 |
| SNOMED | 15,974 | 0.00 |
| REIMB | 8,859 | 99.32 |
| FGVisitType | 4,693 | 0.00 |
| FHL | 3,942 | 91.37 |
| Cancer Modifier | 2,920 | 0.00 |
| ICD9CM | 1,227 | 0.00 |
| ICDO3 | 1,172 | 0.00 |
| ICD9fi | 453 | 3.75 |

## Standard concepts per source event

A source event (person, date, source concept) with more than one standard concept becomes that many events in the standard run.

| standard_concepts | source_events | % |
|---|---|---|
| 0 | 254,116 | 6.84 |
| 1 | 3,417,762 | 91.98 |
| 2 | 41,041 | 1.10 |
| 3 | 2,842 | 0.08 |
| 4 | 41 | 0.00 |
| 6 | 8 | 0.00 |

