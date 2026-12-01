# 2_CreateTables

The steps that build the co-occurrence tables of the OMOP CDM: for each code, the codes that occur with it within 30
days more often than chance, as PMI, as embedding vectors and as KESER-selected related codes. The method and the
decisions behind it are in [`1_Research/FullFinnGen/PLAN.md`](../1_Research/FullFinnGen/PLAN.md).

## Steps

| Step | Run | What it does | Output |
|---|---|---|---|
| [`1_CreateMeds`](1_CreateMeds/README.md) | both | one row per person, date and concept pair (source, standard) | BQ `meds` |
| [`2_CreateCooccurrence`](2_CreateCooccurrence/README.md) | per run | tokens (rare concepts rolled up), persons per pair of tokens and year | BQ `tokens_<RUN>`, `pairs_<RUN>` |
| [`3_ComputePmi`](3_ComputePmi/README.md) | per run | year-stratified PMI and SPPMI | BQ `pmi_<RUN>`, `sppmi.parquet` |
| [`4_ComputeSvd`](4_ComputeSvd/README.md) | per run | embedding vectors from the SPPMI matrix | `embeddings.parquet` |
| [`5_ChooseDimensions`](5_ChooseDimensions/README.md) | per run | known pairs from PHOEBE; the number of dimensions `d` | BQ `known_pairs_<RUN>`, `chosen_d.tsv` |
| [`6_Validation`](6_Validation/README.md) | per run | AUC and SNR on the held-out known pairs | `validation.tsv` |
| [`7_Regression`](7_Regression/README.md) | per run | KESER regression: related tokens per target | BQ `related_<RUN>` |

A run is the concept column the steps work on: `source` (`source_concept_id`) or `standard` (`concept_id`). BigQuery
tables are written to `DATASET_WRITE` with the prefix `OUTPUT_PREFIX`; local files and run summaries go to
[`3_Data/`](../3_Data/README.md).

## Run

Set up the environment first: [`ENVIRONMENTS/README.md`](ENVIRONMENTS/README.md). Then, from this folder:

```
ENV=build                          # or preview in the sandbox
1_CreateMeds/run.sh $ENV
for RUN in source standard; do
  for STEP in 2_CreateCooccurrence 3_ComputePmi 4_ComputeSvd 5_ChooseDimensions 6_Validation 7_Regression; do
    $STEP/run.sh --run=$RUN $ENV || break
  done
done
```

Every `run.sh` takes `-h` for its usage. A step reads the outputs of the steps before it, so a changed step is re-run
with all the steps after it.

## Files

| File | Content |
|---|---|
| [`cooccurrence.yaml`](cooccurrence.yaml) | the settings every step reads |
| `R/common.R` | helpers sourced by every step script: arguments, table names, BigQuery, run log, summary |
| [`ENVIRONMENTS/`](ENVIRONMENTS/README.md) | environment files and their templates; [`development/STYLE.md`](ENVIRONMENTS/development/STYLE.md), the style rules |
