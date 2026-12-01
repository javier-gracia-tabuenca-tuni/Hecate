# ComputePmi

Run summary written by the step. Environment `build`, run `source`, OMOP CDM `atlas-development-270609.finngen_omop_dev_5k`, written 2026-12-01 12:28.

## Output

- `atlas-development-270609.sandbox.cooccurrence_5k_pmi_source`: per pair of tokens with at least 10 persons: `n_persons`, year-stratified `expected`, `pmi`, `sppmi`, and the unstratified `expected_unstratified`, `pmi_unstratified`.
- `atlas-development-270609.sandbox.cooccurrence_5k_token_info_source`: per token: concept, persons, first and last year.
- `sppmi.parquet`: the pairs with SPPMI > 0 (`token_1`, `token_2`, `sppmi`), input to ComputeSvd.
- `tokens.parquet`: the tokens (as `token_info`).

## Settings

| setting | value |
|---|---|
| min_pair_persons | 10 |
| shift_k | 1.00 |

## Pairs

| measure | value |
|---|---|
| pairs of tokens | 2,528,950 |
| pairs below min_pair_persons (dropped) | 2,222,205 |
| pairs kept | 306,745 |
| pairs with SPPMI > 0 | 179,642 |
| tokens | 4,397 |

## PMI

| measure | value |
|---|---|
| minimum | -1.73 |
| first quartile | -0.24 |
| median | 0.15 |
| third quartile | 0.46 |
| maximum | 8.51 |
| mean | 0.16 |
| mean, unstratified | 0.20 |
| mean absolute difference stratified vs unstratified | 0.14 |
| correlation stratified vs unstratified | 0.97 |

## Highest PMI, pairs with at least 50 persons

| code_1 | name_1 | code_2 | name_2 | persons | pmi | pmi_unstratified |
|---|---|---|---|---|---|---|
| R05CB01 | acetylcysteine; inhalant, oral | V03AB23 | acetylcysteine; systemic | 60 | 8.51 | 8.97 |
| G02CB03 | cabergoline; oral | N04BC06 | cabergoline; oral | 89 | 8.03 | 8.45 |
| OMOP5031802 | Metastasis to peritoneum | C78.6 | Secondary malignant neoplasm of retro... | 71 | 7.96 | 8.42 |
| C02AC01 | clonidine; systemic | N02CX02 | clonidine; oral | 53 | 7.93 | 8.67 |
| OMOP5031838 | Metastasis to retroperitoneum | C78.6 | Secondary malignant neoplasm of retro... | 71 | 7.78 | 8.22 |
| OMOP5031802 | Metastasis to peritoneum | OMOP5031838 | Metastasis to retroperitoneum | 71 | 7.78 | 8.22 |
| C05AX04 | zinc preparations; rectal, topical | D09AB01 | zinc bandage without supplements; top... | 84 | 7.70 | 8.23 |
| D01AC | Imidazole and triazole derivatives | G01AF | Imidazole derivatives | 51 | 7.62 | 7.97 |
| S01BA04 | prednisolone; ophthalmic | S03BA02 | prednisolone; ophthalmic, otic | 162 | 7.24 | 7.58 |
| A07DA03 | loperamide; oral | A07DA05 | loperamide oxide; oral | 151 | 7.18 | 7.56 |
| J06BA01 | immunoglobulins, normal human, for ex... | J06BA02 | immunoglobulins, normal human, for in... | 166 | 7.18 | 7.54 |
| N07CA02 | cinnarizine; oral | N07CA52 | cinnarizine, combinations; oral | 55 | 7.12 | 8.47 |
| A06AG04 | glycerol; rectal | A06AX01 | glycerol; oral, rectal | 219 | 7.12 | 7.40 |
| D07AA01 | methylprednisolone; topical | D07AC14 | methylprednisolone aceponate; topical | 126 | 7.10 | 7.69 |
| A01AB10 | natamycin; local oral | A07AA03 | natamycin; oral | 98 | 7.09 | 7.87 |
| G02CB01 | bromocriptine; systemic | N04BC01 | bromocriptine; oral | 184 | 7.02 | 7.46 |
| OMOP4999962 | Metastasis to lung | C78.0 | Secondary malignant neoplasm of lung | 223 | 6.99 | 7.40 |
| G03AC02 | lynestrenol; systemic | G03DC03 | lynestrenol; oral | 178 | 6.98 | 7.40 |
| H40.1 | Primary open-angle glaucoma | 114 | Glaucoma | 64 | 6.95 | 7.09 |
| G01AF21 | tinidazole; oral, vaginal | P01AB02 | tinidazole; oral, rectal | 66 | 6.94 | 7.93 |

