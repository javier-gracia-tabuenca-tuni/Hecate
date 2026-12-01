# PLAN: co-occurring codes on full FinnGen

**Aim:** from the FinnGen OMOP CDM, build lists of co-occurring codes: given code X, which codes occur with it, within 30 days, more often than chance. Method: the KESER co-occurrence pipeline (counts → PMI → SPPMI, optionally SVD), see [`../KESER/KESER_coocurrence.md`](../KESER/KESER_coocurrence.md).

## Decisions

| Topic | Decision | Details |
|---|---|---|
| Source and standard codes | **Two separate runs** on the same event table: one on source concepts, one on standard concepts | [`standardAndNonStandard.options.md`](standardAndNonStandard.options.md), option 2 |
| Code level | **Like LifeTrack:** each code as recorded, rare codes backed off to their parent | [`codeLevel.options.md`](codeLevel.options.md), "Current LifeTrack" |
| Time periods | **Year-stratified PMI**: expected counts computed within each calendar year | [`accountForTimeDifferences.options.md`](accountForTimeDifferences.options.md), option C |
| Heavy users | **Person-level co-occurrence**: each person counts at most once per pair | [`heavyUsers.options.md`](heavyUsers.options.md), option 3 |
| Duplicates | One row per person, date and code before anything else | step 1 |
| Window | ±30 days around each event (as the KESER paper), joined with a bin equality so BigQuery only compares nearby events | step 3 |

## Steps

```mermaid
flowchart TD
    CDM[("FinnGen OMOP CDM<br/>BigQuery")]
    S1["1. meds table<br/>person, date, source_concept_id, concept_id"]
    S2["2. tokens per run<br/>roll up rare codes via concept_ancestor"]
    S3["3. person-level pairs within ±30 days<br/>by first year of co-occurrence"]
    S4["4. year-stratified PMI → SPPMI"]
    S5["5. lists of co-occurring codes<br/>(optional: SVD embeddings, KESER regression)"]
    CDM --> S1 --> S2 --> S3 --> S4 --> S5
```

Steps 2–5 run twice: once with `source_concept_id` (source run) and once with `concept_id` (standard run).

### Step 1. Build the meds table with both concept columns

Start from FinnGen's `omop_to_meds` step: [`PhenotypeData/SCRIPTS/xTimeCodewas/STEPS/omop_to_meds`](https://github.com/FINNGEN/PhenotypeData/tree/main/SCRIPTS/xTimeCodewas/STEPS/omop_to_meds). It collapses all CDM event tables into one long table of distinct `(person_id, date, concept_id)` rows. Change it to keep **two** concept columns:

| Column | Content |
|---|---|
| `person_id` | OMOP person id |
| `date` | event date (start date for tables with periods) |
| `source_concept_id` | what `omop_to_meds` now writes as `concept_id`: source `*_source_concept_id` for most tables; standard `measurement_concept_id` for measurement; ATC-5 ancestor for drug when `use_atc_for_drugs = TRUE`; provider specialty for speciality |
| `concept_id` | the same, but standard: `*_concept_id` for most tables; standard `measurement_concept_id` for measurement; ATC-5 ancestor for drug when `use_atc_for_drugs = TRUE`; provider specialty for speciality |

So the two columns differ only for the tables read by source code today (condition, procedure, device, observation). For measurement, drug, visit and speciality they hold the same concept.

Changes to `omop_to_meds.R`:

- `events_config` gets a second column (e.g. `standard_concept_col`) next to `concept_col`; `build_select()` projects both.
- **Keep unmapped events.** Today rows with `concept_id` NULL or 0 are dropped. With two columns, drop a row only when **both** are NULL or 0; an unmapped source code (standard `concept_id = 0`) must stay for the source run. Store 0 or NULL consistently.
- `SELECT DISTINCT person_id, date, source_concept_id, concept_id`.
- Validation: no duplicate 4-tuples; at least one concept column positive per row.
- Summary: add the share of rows without a standard concept, per source table and vocabulary (the mapping coverage).

Each run reads its own column and deduplicates again on it:

```sql
-- source run                                         -- standard run
SELECT DISTINCT person_id, date, source_concept_id    SELECT DISTINCT person_id, date, concept_id
FROM meds WHERE source_concept_id > 0                 FROM meds WHERE concept_id > 0
```

This second DISTINCT matters in both directions:

- Two source codes mapping to the same standard concept on the same day are two rows in `meds` but one event in the standard run.
- A source code mapping to two standard concepts gives two rows with the same `source_concept_id`: one event in the source run, but two tokens in the standard run (see open question 2).

### Step 2. Tokens: roll up rare codes via concept_ancestor

Each event becomes one token. A concept with at least `min_persons` (50) persons is kept as it is; otherwise it is replaced by its parent, found in `concept_ancestor` (`min_levels_of_separation = 1`). If the parent is also rare, the event is dropped, as in LifeTrack, or the roll-up continues one more level (open question 3). The number of persons of a parent counts all persons with the parent or any of its descendants.

Output per run: `person_id, date, token`, DISTINCT.

What FinOMOP's `concept_ancestor` contains (checked on `DATA/Vocabulary/FinOMOP_vocabularies.zip`):

- **The Finnish source vocabularies are in it**, although they are non-standard: ICD-10fi, ICD-9fi, ICD-8fi, NCSPfi, ICPC and SPAT (96–100% of their concepts have a parent). So the source run can roll up through `concept_ancestor`.
- **Not in it:** REIMB and non-standard ICD-O-3. These codes can't be rolled up and are kept as they are, or dropped when rare.
- **In FinOMOP, `ICD10fi` holds only the Finnish additions** (e.g. F20.09, C43.94, and the combination codes), whose parents are WHO `ICD10` concepts; the rest of ICD-10 are WHO `ICD10` concepts. The hierarchy: code (J45.0) → 3-character category (J45, class `ICD10 Hierarchy`) → block (J40–J47, `ICD10 SubChapter`) → chapter.
- **Number of direct parents:**

| Vocabulary | Concepts with a parent | 1 parent | 2 parents | 3+ parents |
|---|---|---|---|---|
| ICD-10fi | 4,057 | 2,799 | 341 | 917 |
| ICD-9fi | 9,450 | 9,450 | 0 | 0 |
| ICD-8fi | 6,780 | 6,694 | 86 | 0 |
| NCSPfi | 11,941 | 11,941 | 0 | 0 |
| ICPC | 1,386 | 1,386 | 0 | 0 |
| SPAT | 402 | 402 | 0 | 0 |
| ATC | 6,984 | 6,960 | 9 | 15 |
| SNOMED (standard run) | 356,358 | 207,934 | 93,464 | 54,960 |

- **Where several parents occur:**
  - **ICD-10fi combination codes** (etiology + manifestation, written with `+` or `*`, e.g. `A01.0+G01` "Meningitis in typhoid fever", `D77*A18.8` "Tuberculosis of spleen"): the parents are both component codes and sometimes the category of one of them. They are almost all the ICD-10fi codes with 2–3 parents.
  - **ICD-8fi:** 86 E-codes sit under two overlapping range groups (e.g. E900 under both E890–E999 and E900–E909).
  - **ATC:** 24 level-5 codes, mostly combination vaccines (e.g. J07AG52 under both J07AG and J07AJ).
  - **SNOMED:** a polyhierarchy, so 42% of concepts have 2 or more parents. This matters for the standard run.

### Step 3. Person-level pairs within ±30 days

For each run, all pairs of tokens of the same person less than 30 days apart, each pair counted **once per person**. Each person–pair is assigned to the **first year** in which the pair occurs for that person, so that per-year counts add up to persons (needed for step 4).

```sql
WITH e AS (
  SELECT person_id, date, token,
         DIV(DATE_DIFF(date, DATE '1900-01-01', DAY), 30) AS bin
  FROM tokens
),
y_shifted AS (                          -- each event offered to its own and the neighbouring bins
  SELECT person_id, date, token, bin + s AS bin
  FROM e, UNNEST([-1, 0, 1]) AS s
),
person_pairs AS (
  SELECT x.person_id, x.token AS c1, y.token AS c2,
         MIN(EXTRACT(YEAR FROM LEAST(x.date, y.date))) AS year   -- first year of the pair for this person
  FROM e AS x
  JOIN y_shifted AS y
    ON x.person_id = y.person_id AND x.bin = y.bin   -- equality: only nearby events are compared
  WHERE ABS(DATE_DIFF(y.date, x.date, DAY)) < 30
    AND x.token < y.token                           -- each pair once, no token with itself
  GROUP BY x.person_id, c1, c2
)
SELECT c1, c2, year, COUNT(*) AS n_persons
FROM person_pairs
GROUP BY 1, 2, 3
```

- Pairs with fewer than `min_pair` (10) persons in total (summed over years) are dropped.
- Before the full run: compute the number of pairs the join will produce, and run on a sample of persons (e.g. 10%) to check time and size. If dense periods (long inpatient stays) make it too large, cap the codes per person and window; see the query-cost notes in [`heavyUsers.options.md`](heavyUsers.options.md).

### Step 4. Year-stratified PMI and SPPMI

From the counts per pair and year (`C_year(w,c)`), with the year totals `C_year(w)` (row sums) and `D_year` (sum of all counts in the year) computed from the same person-level matrix:

```
observed(w,c) = Σ_year  C_year(w,c)
expected(w,c) = Σ_year  C_year(w) · C_year(c) / D_year
PMI(w,c)      = log( observed(w,c) / expected(w,c) )
SPPMI(w,c)    = max( PMI(w,c) − log k , 0 )          k = 1
```

- Store each token's first and last year. Pairs whose years don't overlap (expected = 0) are reported as "not comparable", not as 0.
- Small enough to do in R or DuckDB after downloading the counts, if the export rules allow; otherwise in BigQuery.

### Step 5. Outputs

Per run, a table of `token_1, token_2, n_persons, observed, expected, pmi, sppmi`, and for each token its top co-occurring tokens. Optional, later: SVD embeddings and the KESER regression on the SPPMI matrix, as in LifeTrack's `build_keser_embeddings.R`.

All outputs are aggregates of person data: they stay in the Sandbox unless approved for export (minimum counts per person apply).

## Decided after review

The steps are implemented in [`2_CreateTables/`](../../2_CreateTables/README.md) as seven steps: CreateMeds,
CreateCooccurrence, ComputePmi, ComputeSvd, ChooseDimensions, Validation, Regression. The settings are in
`cooccurrence.yaml`.

1. **A code with several parents:** one parent per event: for a combination code the etiology component (the code
   before `+`, or after `*`), elsewhere the parent with the fewest descendants.
2. **One source code mapping to several standard concepts:** each `concept_id` is its own event in the standard run.
   CreateMeds reports how often it happens.
3. **How far to roll up:** up to 2 levels, never to a chapter, block, ICD-10 subchapter or ATC level 1–3; the event is
   dropped when still rare.
4. **Visits and specialties:** left out of the meds table (`include: false`).
5. **Validation pairs:** PHOEBE `concept_recommended`: `Patient context` as related pairs, `Ontology-parent` and
   `Ontology-descendant` as similar pairs; 10% to choose `d`, the rest for Validation.

## Open questions

1. **Same event in several registers under different codes** (e.g. a hospital ICD-10 code and a KELA reimbursement
   code, or a cancer-registry code and its ICD-10 code): not merged by CreateMeds, since the codes differ. In the build
   test they are among the pairs with the highest PMI. Decide whether to leave them, or exclude REIMB and similar codes
   from the pairs.
2. **One drug event with several ATC codes** (e.g. cabergoline, G02CB03 and N04BC06): each ATC code is its own event,
   so the two always co-occur and top the PMI list. Keep, or keep one ATC code per drug.
3. **Age (and sex) strata.** The year-stratified PMI removes era effects but not age effects (codes common at the same
   ages). Consider strata of age band × year later, see
   [`accountForTimeDifferences.options.md`](accountForTimeDifferences.options.md).
