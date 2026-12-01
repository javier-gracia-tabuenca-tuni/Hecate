# Counts

**Step:** produce the per-concept record and patient counts that Hecate shows next to each concept.

| Folder / file | Purpose |
|---|---|
| `build_counts/build_concept_counts.R` | Counts records and patients per concept_id in the FinnGen OMOP CDM, through BigQuery (`FinnGenUtilsR`). Sources: clinical events (`codewas_counts`), person gender, visits, provider specialty. Keeps the maximum across sources and drops concepts with n ≤ 5. |
| `record_counts/` | Output: `ConceptRecordCounts.json` (read by the API), `.tsv`, `README.md` (stats), `log.txt` |

Run from the repo root:

```bash
Rscript DATA/Counts/build_counts/build_concept_counts.R 2>&1 | tee DATA/Counts/record_counts/log.txt
```

The current counts (2026-05-21) are reused for the FinOMOP build. They already include 9,722 custom FinOMOP concepts.
