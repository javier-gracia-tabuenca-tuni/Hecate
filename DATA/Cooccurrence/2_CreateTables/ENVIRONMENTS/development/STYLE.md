# STYLE.md

Style rules for the co-occurrence steps in `DATA/Cooccurrence/2_CreateTables/`. The first section is the structure every
step follows; the rest are the rules for each language.

---

## Structure

```
DATA/Cooccurrence/
├── 1_Research/                 background documents and the plan
├── 2_CreateTables/             the steps
│   ├── cooccurrence.yaml       the settings every step reads
│   ├── R/common.R              helpers sourced by every step script
│   ├── ENVIRONMENTS/           <ENV>.env files, their templates, this file
│   └── <n>_<Step>/
│       ├── run.sh              runs the step
│       ├── script/<step>.R     the step's work
│       └── README.md
└── 3_Data/                     the steps' outputs, one folder per step (mirror of 2_CreateTables)
    └── <n>_<Step>/[<RUN>/]
        ├── <Step>.log          run log
        ├── README.md           run summary, written by the step
        └── *.parquet, *.tsv    the step's local files
```

**Step names.** A step folder is `<n>_<Step>`, with `<Step>` in CamelCase (`3_ComputePmi`). In prose and comments a step
is named by its bare name (`ComputePmi`), except in a path. The step's script is `<Step>` in snake case
(`script/compute_pmi.R`).

**`run.sh` contract.** Every step has the same `run.sh`, a copy of the reference
[`1_CreateMeds/run.sh`](../../1_CreateMeds/run.sh). It changes only when the reference does. It:

1. parses `[--run=source|standard] [-h|--help] [ENV]` (`ENV` defaults to `build`);
2. sources `ENVIRONMENTS/<ENV>.env` and checks the variables every step needs;
3. clears and creates the output folder `3_Data/<n>_<Step>/`, or `3_Data/<n>_<Step>/<RUN>/` when `--run` is given;
4. calls `script/<step>.R --env= --run= --out= --root=`.

**Runs.** CreateMeds builds one table for both runs. Every later step works on one concept column, given by `--run`:
`source` (`source_concept_id`) or `standard` (`concept_id`).

**Settings.** Every value a step can be tuned with is in `cooccurrence.yaml`, so `build` and `preview` run the same
settings. Values that depend on the environment (projects, datasets, table names) are in `ENVIRONMENTS/<ENV>.env`.

**Tables.** A step writes its BigQuery tables to `DATASET_WRITE`, named `<OUTPUT_PREFIX><name>[_<RUN>]`
(`write_table()` in `R/common.R`). Large intermediate data stays in BigQuery; a step writes a local parquet file only
when a later step needs the data in R.

**Run log.** Every step writes its run log, `<Step>.log`, with the helpers of `R/common.R` (see **Run log** below).

**Run summary.** Every step writes `README.md` in its output folder with `write_summary()`: the outputs, the settings
used, and the step's checks and counts as tables.

**Published numbers.** A script computes at full precision. Every number in a summary table, a `.tsv` or the run log is
written with `fmt_dec()` (two decimal places, plain notation) or, for counts, `fmt_int()` (whole integers); dates are
written as dates. A script formats a value where it writes it, not where it computes it.

**Leaving the sandbox.** In `preview`, the tables and local files stay in the sandbox. Only the run summaries
(`README.md`, `<Step>.log`, `.tsv`) are meant to leave through the airlock; they hold counts and statistics, never a
person.

---

## Language roles

- **Bash**: every `<n>_<Step>/run.sh`, a copy of the reference. It parses arguments, loads the environment, resolves
  paths and calls the step's script. No step-specific behaviour.
- **R**: the implementation language, in the step's `script/` folder, called by `run.sh`. BigQuery SQL is written
  inside the R script, with `glue::glue()`.

Every script, in any language, is divided into named sections, in order, each headed by the same banner comment:

```
#
# --- Section Name -------------------------------------------------------------
#
```

Use only the sections that apply, but keep them in the order given. `run.sh` has its own banners (**Bash Style**).

**Line length.** A `.md` file wraps at 120 characters. Code and YAML have no line-length rule.

---

## Run log

Every step script calls `setup_run_log(STEP_NAME, args$out)` from `R/common.R` as soon as the output folder is known. It
registers one ParallelLogger logger with a file appender (`<Step>.log`) and a console appender, both with the layout
`layout_run_log()`:

```
<time since the run began> | <clock> | <level> | <message>
+05:16 mins | 2026-11-11 11:04:58.514 | INFO | creating the meds table
```

The time since the run began is `+ss.mm secs` under a minute, `+mm:ss mins` under an hour and `+hh:mm hours` after; the
clock is `YYYY-MM-DD hh:mm:ss.mil`; the level is ParallelLogger's (`INFO`, `WARN`, `ERROR`, `FATAL`).

- `log_info()`, `log_warn()`, `log_error()`: one line at that level.
- `progress("<what>")`: opens a stage, closing the one before, and logs its name; `progress("done")` only closes.
- `log_environment(args)`: called once at the start: environment, run, Google Cloud and dataset settings, R version,
  system, host, user, time zone, working directory and the loaded packages with their versions.
- `log_timings()`: called at the end: one row per stage and a last row for the whole step, with `duration`
  (`hh:mm:ss.mil`).
- `bq_exec()` and `bq_get()` log the gigabytes each BigQuery job billed.

A stage starts with `progress("<what>")`; a fact about the run is `log_info()`. The script ends with `progress("done")`,
a short summary line and `log_timings()`. A line names a stage, a file or a table, never a value of a person. No
`message()`, `cat()` or `print()` for progress.

---

## Documentation

This is a technical project. Write documentation concise and to the point: short sentences, no decoration, no filler, no
marketing tone.

**READMEs form a tree.** A folder's `README.md` summarises its subfolders and links to their `README.md` for detail. A
parent says what each child is for and when to use it; the child holds the detail.

```
DATA/Cooccurrence/README.md                     the co-occurrence data and its folders
├── 1_Research/                                 background documents; FullFinnGen/PLAN.md is the plan
├── 2_CreateTables/README.md                    the steps, how to run them
│   ├── ENVIRONMENTS/README.md                  build and preview, set-up, sandbox terms
│   └── <n>_<Step>/README.md                    one step
└── 3_Data/README.md                            the outputs
    └── <n>_<Step>/[<RUN>/]README.md            one run's summary, written by the step
```

**Links.** A README that refers to another `.md` document links to it with a path relative to itself.

**A step's `README.md`** is recommended to follow this layout:

1. `## Description`: what the step does, in a few lines.
2. `## How to use this step`: the command to run, which output to read and what to change when it is not right.
3. The technical reference: `## Settings` (the `cooccurrence.yaml` keys the step reads), `## Input`, `## Action`,
   `## Output`.

A README leaves out a section it has nothing to say in, or adds sections of its own, wherever that reads better.

## README Style

A README is for a user who wants to understand and run the step, and has not seen the conversation it was written in.
Keep it concise and describe only what the code does now.

- **No history.** Do not record how the step was developed, what was decided in a chat or what changed. That goes in
  the commit message.
- **No absences.** Do not describe what does not exist or what the step does not do, unless a user would otherwise get
  it wrong.
- **No justification essays.** State the behaviour. Add a reason only when a user needs it, in one sentence; the
  reasoning behind the method is in `1_Research/`.
- **No unexplained context.** Every term has to make sense on its own.
- **Say it once.** Do not repeat what this file or another README already says. Link to it instead.
- Prefer short sentences, tables and lists to paragraphs.

## Comment Style

Applies to comments in every language: R, bash, SQL and YAML. A comment is for a reader of the code as it stands.

- **Say what or why, not how it came to be.** Do not narrate the code line by line.
- **No history.** No "was", "used to", "now", "changed to", no dates or incidents, no chat decisions.
- **No absences.** Do not describe what the code does not do, unless a reader would otherwise get it wrong.
- **Short reasons.** A reason is one sentence, given only when a reader would otherwise change the code and break it.
- **No unexplained context.** Every name and term has to make sense from the file itself.
- **Steps by their bare name** (`CreateMeds`), except in a path.
- Keep a comment next to the code it describes, and update or delete it when the code changes.

## R Style

**Data manipulation:** the **tidyverse** (`dplyr`, `tibble`, `tidyr`, `readr`, `purrr`, `stringr`) where possible.

**Pipe:** always `|>` (native), never `%>%`.

**Package-qualified calls:** `package::function()` for all calls outside `dplyr` and `Matrix`, which scripts attach.

**Shared helpers:** every step script sources `R/common.R` first, found from its `--root=` argument. A helper used by
two steps goes there; code used by one step stays in its script.

**Script sections:**

| Section | Purpose |
|---------|---------|
| `Libraries` | `library()` calls |
| `Configuration` | `R/common.R`, arguments, settings, run log, table names, paths |
| `Input` | read or check the step's inputs |
| `Action` | the work the step does |
| `Output` | write the step's outputs and the run summary |

## Bash Style

`run.sh` is copied from the reference [`1_CreateMeds/run.sh`](../../1_CreateMeds/run.sh) and carries no behaviour of
its own. It is divided by one-line, lowercase banners:

```
# --- usage --------------------------------------------------------------------
```

| Banner | Purpose |
|---|---|
| `usage` | the `usage()` text printed by `-h`/`--help` and on a bad argument |
| `arguments` | parse `--run`, the flags and `ENV` |
| `paths` | the step folder, its name, its script and its output folder |
| `environment` | source `ENVIRONMENTS/<ENV>.env`, default the binaries, check the variables every step needs |
| `inputs` | check the step's script exists |
| `output folder` | clear and create the step's output folder |
| `run` | call the step's script with the resolved paths |

**Help.** Every `run.sh` accepts `-h`/`--help`, printing its usage and exiting before touching any input or output.

## YAML Style

`cooccurrence.yaml` holds the settings. Its comments sit above the first key, in this order:

1. `# <Title>`: what the file is.
2. `# <What it is for> (<steps>)`.
3. One `## <key>: <meaning> (<steps>)` line per key, in the file's order. A nested key is written with its path
   (`## tokens.rollup.max_levels: ...`).

An empty value is always null, written as the bare key, never as `""`.

## TSV Style

Every `.tsv` a step writes follows these rules.

- **A missing value is an empty cell**: `readr::write_tsv(..., na = "")`.
- **Numbers are published numbers**: formatted with `fmt_dec()` or `fmt_int()`. A value a later step reads at full
  precision is written to parquet instead.
