# 3_Data

The outputs of the steps in [`2_CreateTables/`](../2_CreateTables/README.md), one folder per step, and one subfolder per
run (`source`, `standard`) for the steps after CreateMeds. Each run of a step clears its folder and writes:

| File | Content |
|---|---|
| `README.md` | run summary: outputs, settings, checks and counts |
| `<Step>.log` | run log |
| `*.parquet` | data a later step reads (gitignored) |
| `*.tsv` | tables of results |

The BigQuery tables of each step are listed in its `README.md`. In `preview`, everything here stays in the sandbox;
only the run summaries are meant to leave through the airlock.
