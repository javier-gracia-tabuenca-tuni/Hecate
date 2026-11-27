# Output: record counts

Mounted into the Hecate container at `/data/counts`. The API shows these counts next to each concept.

- `ConceptRecordCounts.json`: `{"concept_id": {"n": records, "n_patients": patients}, ...}`. This is the file the API reads.
- `ConceptRecordCounts.tsv`: the same data as a table.
- `log.txt`: log of the run. **There is none for the current file.** It was generated on 2026-05-21, before logging was added. The next run of `../build_counts/build_concept_counts.R` writes one.

## Stats (current file, computed 2026-11-27)

| | |
|---|---|
| Generated | 2026-05-21, from FinnGen OMOP CDM (BigQuery, "build" environment), with concepts where n ≤ 5 removed |
| Concepts | 35,327 |
| Custom FinOMOP concepts (concept_id > 2,000,000,000) | 9,722 |
| Records per concept (n): min / median / max | 6 / 1,306 / 129,747,633 |
| Total records | 3,318,107,332 |
| Max patients for one concept | 496,887 |
| Concept IDs not in the FinOMOP CONCEPT table | 4 |

Concepts by vocabulary (top 10): SNOMED 15,790 · ICD10 6,674 · NCSPfi 5,330 · ATC 1,815 · ICD10fi 1,386 · ICPC 939 · FGVisitType 662 · FHL 628 · ICDO3 460 · LOINC 456
