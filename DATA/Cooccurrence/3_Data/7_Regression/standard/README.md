# Regression

Run summary written by the step. Environment `build`, run `standard`, OMOP CDM `atlas-development-270609.finngen_omop_dev_5k`, written 2026-12-01 13:51.

## Output

- `atlas-development-270609.sandbox.cooccurrence_5k_related_standard`, `related.parquet`: per target token, the selected related tokens with their rank, coefficient and cosine to the target, and the concept codes and names of both.

## Settings

| setting | value |
|---|---|
| d (from ChooseDimensions) | 300 |
| n_targets | 50 |
| candidates | 1,000 |
| max_selected | 50 |
| n_lambdas | 40 |

## Selected tokens per target

| measure | value |
|---|---|
| targets | 50 |
| targets with at least one selected token | 50 |
| selected tokens, mean per target | 19.32 |
| selected tokens, maximum per target | 42 |

## Examples: the first 5 selected tokens of the 5 most frequent targets

| target | rank | selected | coef | cosine |
|---|---|---|---|---|
| C07AB07 bisoprolol; oral | 1 | C10AA01 simvastatin; oral | 0.40 | 0.75 |
| C07AB07 bisoprolol; oral | 2 | 57847003 Crisis intervention by group therapy | 0.32 | 0.35 |
| C07AB07 bisoprolol; oral | 3 | H03AA01 levothyroxine sodium; systemic | 0.27 | 0.78 |
| C07AB07 bisoprolol; oral | 4 | C05AX04 zinc preparations; rectal, topical | 0.11 | 0.29 |
| C07AB07 bisoprolol; oral | 5 | G03CA03 estradiol; nasal, systemic, rectal, t... | 0.09 | 0.72 |
| 169443000 Preventive procedure | 1 | 413298002 Disability affecting daily living | 0.47 | 0.79 |
| 169443000 Preventive procedure | 2 | 68688001 Curettage | 0.30 | 0.46 |
| 169443000 Preventive procedure | 3 | 18629005 Administration of medication | 0.20 | 0.77 |
| 169443000 Preventive procedure | 4 | 473023007 Complication associated with device | 0.12 | 0.43 |
| 169443000 Preventive procedure | 5 | 173307000 Restoration of tooth | 0.09 | 0.73 |
| 413298002 Disability affecting daily living | 1 | 169443000 Preventive procedure | 0.36 | 0.79 |
| 413298002 Disability affecting daily living | 2 | 127789004 Laboratory procedure categorized by m... | 0.34 | 0.42 |
| 413298002 Disability affecting daily living | 3 | 173307000 Restoration of tooth | 0.19 | 0.79 |
| 413298002 Disability affecting daily living | 4 | 18629005 Administration of medication | 0.15 | 0.79 |
| 413298002 Disability affecting daily living | 5 | 39868003 Inspection of mouth | 0.15 | 0.71 |
| 39868003 Inspection of mouth | 1 | 173307000 Restoration of tooth | 0.32 | 0.81 |
| 39868003 Inspection of mouth | 2 | 118292001 Removal | 0.29 | 0.58 |
| 39868003 Inspection of mouth | 3 | 413298002 Disability affecting daily living | 0.23 | 0.71 |
| 39868003 Inspection of mouth | 4 | 118750007 Procedure on knee joint | 0.13 | 0.50 |
| 39868003 Inspection of mouth | 5 | 386761002 Local anesthesia | 0.10 | 0.43 |
| 44054006 Type 2 diabetes mellitus | 1 | 314204000 Early stage of pregnancy | 0.30 | 0.38 |
| 44054006 Type 2 diabetes mellitus | 2 | 78014005 Urine | 0.16 | 0.24 |
| 44054006 Type 2 diabetes mellitus | 3 | 73211009 Diabetes mellitus | 0.14 | 0.30 |
| 44054006 Type 2 diabetes mellitus | 4 | 20957000 Disorder of carbohydrate metabolism | 0.13 | 0.24 |
| 44054006 Type 2 diabetes mellitus | 5 | 413298002 Disability affecting daily living | 0.12 | 0.33 |

