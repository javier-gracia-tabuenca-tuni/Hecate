# Cooccurrence

**Step:** concept co-occurrence recommendations (PHOEBE). Input to `xCopyToPostgres`, where it becomes the `phoebe` table
read by Hecate's `/phoebe` endpoint. The file is gitignored.

| File | Purpose |
|---|---|
| `PHOEBE.csv` | Concept recommendations. It is not in the FinOMOP release, so the OHDSI one (from the vocab_27_feb_2026 setup) is reused. Comma-separated. It only covers standard OHDSI concepts. |
