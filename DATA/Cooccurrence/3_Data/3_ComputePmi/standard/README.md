# ComputePmi

Run summary written by the step. Environment `build`, run `standard`, OMOP CDM `atlas-development-270609.finngen_omop_dev_5k`, written 2026-12-01 12:51.

## Output

- `atlas-development-270609.sandbox.cooccurrence_5k_pmi_standard`: per pair of tokens with at least 10 persons: `n_persons`, year-stratified `expected`, `pmi`, `sppmi`, and the unstratified `expected_unstratified`, `pmi_unstratified`.
- `atlas-development-270609.sandbox.cooccurrence_5k_token_info_standard`: per token: concept, persons, first and last year.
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
| pairs of tokens | 1,860,735 |
| pairs below min_pair_persons (dropped) | 1,606,682 |
| pairs kept | 254,053 |
| pairs with SPPMI > 0 | 140,681 |
| tokens | 4,633 |

## PMI

| measure | value |
|---|---|
| minimum | -1.74 |
| first quartile | -0.27 |
| median | 0.10 |
| third quartile | 0.45 |
| maximum | 9.41 |
| mean | 0.14 |
| mean, unstratified | 0.18 |
| mean absolute difference stratified vs unstratified | 0.13 |
| correlation stratified vs unstratified | 0.97 |

## Highest PMI, pairs with at least 50 persons

| code_1 | name_1 | code_2 | name_2 | persons | pmi | pmi_unstratified |
|---|---|---|---|---|---|---|
| R05CB01 | acetylcysteine; inhalant, oral | V03AB23 | acetylcysteine; systemic | 60 | 8.40 | 8.85 |
| 50581000 | Goodpasture's syndrome | 36171008 | Glomerulonephritis | 68 | 8.03 | 8.31 |
| G02CB03 | cabergoline; oral | N04BC06 | cabergoline; oral | 89 | 7.99 | 8.35 |
| OMOP5031802 | Metastasis to peritoneum | OMOP5031838 | Metastasis to retroperitoneum | 71 | 7.94 | 8.32 |
| C02AC01 | clonidine; systemic | N02CX02 | clonidine; oral | 53 | 7.90 | 8.64 |
| 236873006 | Diathermy of lesion of cervix | 74580009 | Cauterization of lesion of cervix | 55 | 7.79 | 8.14 |
| 236873006 | Diathermy of lesion of cervix | 54535009 | Cone biopsy of cervix | 55 | 7.79 | 8.14 |
| 54535009 | Cone biopsy of cervix | 74580009 | Cauterization of lesion of cervix | 55 | 7.79 | 8.14 |
| 26890005 | Psychiatric rehabilitation | 57847003 | Crisis intervention by group therapy | 68 | 7.71 | 8.06 |
| C05AX04 | zinc preparations; rectal, topical | D09AB01 | zinc bandage without supplements; top... | 84 | 7.61 | 8.11 |
| D01AC | Imidazole and triazole derivatives | G01AF | Imidazole derivatives | 51 | 7.56 | 7.88 |
| 240942001 | Percutaneous endovascular obliteration | 32484006 | Destructive procedure of vein | 56 | 7.43 | 7.71 |
| 78786007 | Removal of internal fixation device f... | 713087001 | Removal of bone screw internal fixati... | 51 | 7.26 | 7.75 |
| 248273008 | Aspiration curettage of uterus after ... | 8095007 | Aspiration curettage of uterus after ... | 58 | 7.22 | 7.69 |
| 25988003 | Change of dressing, major | 302438004 | Exploration of wound of skin | 104 | 7.18 | 7.46 |
| S01BA04 | prednisolone; ophthalmic | S03BA02 | prednisolone; ophthalmic, otic | 162 | 7.17 | 7.48 |
| 70163005 | Excision of ganglion cyst | 778031009 | Synovectomy of joint | 51 | 7.16 | 7.53 |
| A07DA03 | loperamide; oral | A07DA05 | loperamide oxide; oral | 151 | 7.13 | 7.48 |
| J06BA01 | immunoglobulins, normal human, for ex... | J06BA02 | immunoglobulins, normal human, for in... | 166 | 7.11 | 7.45 |
| 118737006 | Procedure on bone of ankle | 239293007 | Internal fixation of fracture | 56 | 7.11 | 7.45 |

