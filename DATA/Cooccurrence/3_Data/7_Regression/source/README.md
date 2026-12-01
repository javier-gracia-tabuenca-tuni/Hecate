# Regression

Run summary written by the step. Environment `build`, run `source`, OMOP CDM `atlas-development-270609.finngen_omop_dev_5k`, written 2026-12-01 13:51.

## Output

- `atlas-development-270609.sandbox.cooccurrence_5k_related_source`, `related.parquet`: per target token, the selected related tokens with their rank, coefficient and cosine to the target, and the concept codes and names of both.

## Settings

| setting | value |
|---|---|
| d (from ChooseDimensions) | 50 |
| n_targets | 50 |
| candidates | 1,000 |
| max_selected | 50 |
| n_lambdas | 40 |

## Selected tokens per target

| measure | value |
|---|---|
| targets | 50 |
| targets with at least one selected token | 50 |
| selected tokens, mean per target | 9.94 |
| selected tokens, maximum per target | 20 |

## Examples: the first 5 selected tokens of the 5 most frequent targets

| target | rank | selected | coef | cosine |
|---|---|---|---|---|
| C07AB07 bisoprolol; oral | 1 | C10AA01 simvastatin; oral | 0.46 | 0.99 |
| C07AB07 bisoprolol; oral | 2 | G03CA03 estradiol; nasal, systemic, rectal, t... | 0.21 | 0.99 |
| C07AB07 bisoprolol; oral | 3 | M01AE01 ibuprofen; systemic, rectal | 0.21 | 0.99 |
| C07AB07 bisoprolol; oral | 4 | N02BE01 paracetamol; systemic, rectal | 0.07 | 0.93 |
| C07AB07 bisoprolol; oral | 5 | M06 Other rheumatoid arthritis | 0.07 | 0.08 |
| A98 Health maint/preventive medicine | 1 | A28 Limited function/disability NOS | 0.94 | 0.99 |
| A98 Health maint/preventive medicine | 2 | W01 Fall on same level from slipping, tri... | 0.09 | 0.40 |
| A98 Health maint/preventive medicine | 3 | AN1 Coronary angiography | 0.03 | 0.14 |
| A98 Health maint/preventive medicine | 4 | CICLOSPORIN-1 CICLOSPORIN - yes | 0.02 | 0.18 |
| A98 Health maint/preventive medicine | 5 | VISUAL_ACUITY-7-5 Visual Acuity - OVISUS: 7 - VVISUS: 5 | 0.01 | 0.12 |
| A28 Limited function/disability NOS | 1 | SPAT1301 No procedures | 0.40 | 1.00 |
| A28 Limited function/disability NOS | 2 | A98 Health maint/preventive medicine | 0.39 | 0.99 |
| A28 Limited function/disability NOS | 3 | SAA01 Simple examination of mouth | 0.11 | 0.98 |
| A28 Limited function/disability NOS | 4 | SPAT1254 Administration of medicine | 0.08 | 0.99 |
| A28 Limited function/disability NOS | 5 | 4019X Essential hypertension, Unspecified | 0.01 | 0.63 |
| W01 Fall on same level from slipping, tri... | 1 | X59 Exposure to unspecified factor | 0.96 | 0.99 |
| W01 Fall on same level from slipping, tri... | 2 | T2D-2 T2D - yes | 0.04 | 0.20 |
| W01 Fall on same level from slipping, tri... | 3 | A98 Health maint/preventive medicine | 0.02 | 0.40 |
| W01 Fall on same level from slipping, tri... | 4 | Z50 Care involving use of rehabilitation ... | 0.01 | 0.09 |
| W01 Fall on same level from slipping, tri... | 5 | AN1 Coronary angiography | 0.01 | 0.05 |
| R02AX02 ibuprofen; oral | 1 | M01AE01 ibuprofen; systemic, rectal | 0.99 | 1.00 |

