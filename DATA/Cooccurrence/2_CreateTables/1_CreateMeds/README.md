# CreateMeds

## Description

Builds the meds table: every event of the OMOP CDM event tables as one row per `person_id`, `date`,
`source_concept_id` and `concept_id`. Both concept columns are kept so that the later steps can run on either: the
source run uses `source_concept_id`, the standard run `concept_id`. Based on FinnGen's
[`omop_to_meds`](https://github.com/FINNGEN/PhenotypeData/tree/main/SCRIPTS/xTimeCodewas/STEPS/omop_to_meds) step.

## How to use this step

```
./run.sh [ENV]
```

Read `3_Data/1_CreateMeds/README.md`: the validation checks, the counts per source table, the share of events without a
standard concept per source vocabulary, and how many source events map to several standard concepts.

## Settings

`meds` in [`cooccurrence.yaml`](../cooccurrence.yaml):

| Key | Meaning |
|---|---|
| `meds.sources` | one entry per CDM event table: `name`, `table`, `date_col`, `source_concept_col`, `standard_concept_col`, `include` |
| `meds.use_atc_for_drugs` | `true`: a drug's RxNorm concept is replaced by its ATC 5th level ancestors, in both columns |

| Table | `source_concept_id` | `concept_id` |
|---|---|---|
| condition, procedure, device, observation | `*_source_concept_id` | `*_concept_id` |
| measurement | `measurement_concept_id` | `measurement_concept_id` |
| drug (`use_atc_for_drugs`) | ATC 5th level ancestor | ATC 5th level ancestor |
| visit | `visit_concept_id`, `include: false` | `visit_concept_id`, `include: false` |

## Input

The event tables and the `concept` and `concept_ancestor` tables of `DATASET_OMOP`.

## Action

1. One SELECT per included table. A concept id 0 is written as NULL; a row is kept when it has a date and at least one
   of the two concepts.
2. Drugs: one row per ATC 5th level ancestor of the drug's RxNorm concept (a drug with several ATC codes gives several
   rows).
3. `SELECT DISTINCT` over the union of all tables. Two source codes on the same day with the same standard concept stay
   two rows; a source code mapping to several standard concepts gives one row per standard concept. Each later run
   deduplicates again on its own column.

## Output

| Output | Content |
|---|---|
| `<DATASET_WRITE>.<OUTPUT_PREFIX>meds` | `person_id`, `date`, `source_concept_id`, `concept_id` (NULL when missing), clustered by `person_id` |
| `3_Data/1_CreateMeds/README.md` | validation checks, counts, mapping coverage |
| `3_Data/1_CreateMeds/CreateMeds.log` | run log |
