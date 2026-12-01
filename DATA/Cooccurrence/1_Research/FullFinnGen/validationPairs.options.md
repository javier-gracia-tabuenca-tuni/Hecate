# Options for known code pairs to validate and tune the results

**Aim:** from the FinnGen longitudinal data, build lists of co-occurring codes: given code X, which codes occur with it more often than chance (KESER co-occurrence pipeline, see [`../KESER/KESER_coocurrence.md`](../KESER/KESER_coocurrence.md)).

**Problem:** checking the lists, and tuning the pipeline (the number of dimensions `d`, the regression, the choices in the other options files), needs pairs of codes whose relationship is already known. The KESER paper used Wikipedia, drugs.com, MED-RT and the PheCode hierarchy, all for US codes. There is no ready set for Finnish codes (ICD-10fi, ICD-9fi, ICD-8fi, ATC, NCSPfi).

## What the pairs are for

- **Similar pairs** (the same thing, e.g. two codes for one disease): to check that variants of a code end up close.
- **Related pairs** (goes with, e.g. a disease and its drug): to check the co-occurrence lists and the KESER regression.
- **How:** as in the paper, compare known pairs with random pairs (most random pairs are unrelated). AUC: how often a known pair scores higher than a random one. SNR: mean score of known pairs ÷ mean score of random pairs. Use part of the pairs to tune and the rest to check, and report each relationship type separately, since their score distributions differ.

## Possible sources

### KELA reimbursement categories (related: disease ↔ drug)

Each special reimbursement right is granted for a disease and covers the drugs used to treat it, so it links diagnoses to drug groups.
- Finnish, and specific to the drugs actually reimbursed in Finland.
- Covers chronic diseases with reimbursed medication only.
- The REIMB codes are also events in the data; use the category definitions as the reference, not their co-occurrence in the data.

### FinnGen endpoint definitions (similar, and some related)

Each endpoint lists the ICD-8, ICD-9 and ICD-10 codes (and for some, drug purchases) that define a phenotype.
- Codes in the same endpoint are similar pairs, including pairs across ICD versions, which tests the time-period handling.
- Endpoints that combine diagnoses with drugs give related pairs.
- Curated by FinnGen, not derived from co-occurrence, so not circular.

### ATC indications (related: drug ↔ disease)

The ATC classification itself has no indications; they need an external source (e.g. Finnish product information, or MED-RT / RxNorm through the drugs' standard concepts).
- Broad coverage of drugs.
- Needs a mapping from indications to Finnish diagnosis codes.

### ICD chapters and blocks (similar, coarse)

Codes in the same 3-character category or block are similar pairs.
- Available for every ICD code, at no cost.
- Coarse: tests only that siblings end up close, not clinical relations.

### PHOEBE (similar, from US data)

PHOEBE's recommendations (`PHOEBE.csv`, already in Hecate) can be mapped to Finnish codes through FinOMOP's `Maps to`.
- Many pairs, including PHOEBE 2.0's data-driven ("patient context") ones.
- Standard concepts only and US data, so useful mainly for the standard-concept run (see [`standardAndNonStandard.options.md`](standardAndNonStandard.options.md)), and as an external comparison rather than ground truth.

## Recommendation

Combine sources by relationship type: **KELA reimbursement categories** and **ATC indications** for related pairs, **FinnGen endpoint definitions** for similar pairs (ICD chapters as a cheap baseline), and **PHOEBE** as an external comparison. Keep part of each set aside for checking only.

## Before deciding

- Check how many of the pairs each source gives fall among the codes actually in the matrix (codes above the minimum number of persons).
- Avoid circular references: a source built from FinnGen co-occurrence would validate the method against itself.
