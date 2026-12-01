# ENVIRONMENTS

Every `run.sh` sources one environment file, `ENVIRONMENTS/<ENV>.env`, named by its last positional argument `[ENV]`
(default `build`). Flags such as `--run=source` may come before or after it.

## The two environments

| `ENV` | Where | Google Cloud project | Used for |
|---|---|---|---|
| `build` | a developer's machine | `atlas-development-270609` | building and testing the steps on the dummy OMOP CDM |
| `preview` | the FinnGen sandbox | `fg-production-sandbox-46` | running the steps on the real OMOP CDM |

The dummy CDM in `build` is synthetic: its co-occurrences are not to be interpreted; it is for testing the code. Two
sizes:

| `DATASET_OMOP` | Persons | Use |
|---|---|---|
| `atlas-development-270609.finngen_omop_dev_5k` | 5,000 | quick test of every step |
| `atlas-development-270609.finngen_omop_dev` | 500,000 | test at real size: time, BigQuery bytes, memory |

Give each its own `OUTPUT_PREFIX` (e.g. `cooccurrence_5k_`, `cooccurrence_dev_`) so their tables don't overwrite each
other. The local output folders in `3_Data/` are overwritten by every run.

## Variables

| Variable | Meaning |
|---|---|
| `GOOGLE_CLOUD_PROJECT` | project BigQuery jobs run and are billed in |
| `GOOGLE_CLOUD_LOCATION` | region of the datasets |
| `DATASET_OMOP` | the OMOP CDM read by the steps: event tables and vocabulary tables |
| `DATASET_WRITE` | the dataset the steps write their tables to |
| `OUTPUT_PREFIX` | prefix of every table the steps write |
| `TABLE_CONCEPT_RECOMMENDED` | PHOEBE recommendations (`concept_recommended`), the known pairs of ChooseDimensions and Validation |
| `RSCRIPT` | the `Rscript` binary (default `Rscript`) |
| `STORAGE_BUCKET` | GCS path for staged files |
| `SANDBOX_SYNC_DEST` | (`build` only) GCS path of the green bucket the repository is synced to |

## Sandbox terms

| Term | Meaning |
|---|---|
| sandbox | the FinnGen production sandbox, Google Cloud project `fg-production-sandbox-46`: the `preview` environment, where the real OMOP CDM is read |
| green bucket | `gs://fg-production-sandbox-46_greenuploads`, the upload-only bucket through which files enter the sandbox. A file written there passes a security scan, then appears inside the sandbox in a local mirror (e.g. `/finngen/green/<user>/...`). |
| red bucket | `gs://fg-production-sandbox-46-red`, the sandbox's own bucket, used from inside it |
| airlock | the sandbox's reviewed way out: a file leaves the sandbox only through it, after review. Only the run summaries in `3_Data/` are meant to leave. |

## Set up

1. Copy the template of the environment:
   ```
   cp ENVIRONMENTS/build.template.env   ENVIRONMENTS/build.env
   cp ENVIRONMENTS/preview.template.env ENVIRONMENTS/preview.env
   ```
2. Replace every `<...>` with this machine's value. Each variable is explained in the template.
3. Authenticate with Google Cloud (`gcloud auth application-default login`, or a service-account key in
   `GOOGLE_APPLICATION_CREDENTIALS`). Steps use whatever credentials are active.
4. Install the R packages: `bigrquery`, `ParallelLogger`, `dplyr`, `tibble`, `readr`, `purrr`, `glue`, `yaml`,
   `arrow`, `Matrix`, `glmnet`.

`*.env` files are gitignored; only the templates are committed. The style rules are in
[`development/STYLE.md`](development/STYLE.md).
