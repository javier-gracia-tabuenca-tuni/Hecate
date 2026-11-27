# Input vocabulary

**Step:** inputs shared by `postgres_db` and `embeddings`. These files are gitignored.

| File | Purpose |
|---|---|
| `FinOMOP_vocabularies.zip` | OMOP vocabulary tables with the Finnish additions. From https://github.com/FinOMOP/FinOMOP_vocabularies/releases/tag/untagged-6290665f53fd23d1fef5 |
| `PHOEBE.csv` | Concept recommendations used by Hecate's `/phoebe` endpoint. It is not in the FinOMOP release, so the OHDSI one (from the vocab_27_feb_2026 setup) is reused. Comma-separated. |

The zip contains tab-separated, unquoted CONCEPT, CONCEPT_SYNONYM, CONCEPT_RELATIONSHIP, CONCEPT_ANCESTOR, CONCEPT_CLASS,
DOMAIN, DRUG_STRENGTH, RELATIONSHIP and VOCABULARY files (5.6 GB unzipped).

Checked 2026-11-27:
- 114,541 custom concepts with concept_id > 2,000,000,000, all non-standard
- 47,381 Finnish synonyms (`language_concept_id = 4181730`) on custom concepts, covering 41% of them
- SNOMED2fi, VNRfi, MICROBEfi and UNITfi have no Finnish synonyms
