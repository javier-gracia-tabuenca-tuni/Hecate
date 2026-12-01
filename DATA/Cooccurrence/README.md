# Cooccurrence

**Step:** concept co-occurrence recommendations. `PHOEBE.csv` is the input to `xCopyToPostgres`, where it becomes the
`phoebe` table read by Hecate's `/phoebe` endpoint. The other folders build co-occurrence tables from FinnGen's OMOP CDM.

| File or folder | Purpose |
|---|---|
| `PHOEBE.csv` | Concept recommendations. It is not in the FinOMOP release, so the OHDSI one (from the vocab_27_feb_2026 setup) is reused. Comma-separated. It only covers standard OHDSI concepts. Gitignored. |
| `1_Research/` | Background: the KESER method, LifeTrack's implementation, the options for FinnGen and the plan ([`FullFinnGen/PLAN.md`](1_Research/FullFinnGen/PLAN.md)). |
| [`2_CreateTables/`](2_CreateTables/README.md) | The steps that build the co-occurrence tables, run in `build` (dummy CDM) and `preview` (the FinnGen sandbox). |
| [`3_Data/`](3_Data/README.md) | The steps' outputs and run summaries. |
