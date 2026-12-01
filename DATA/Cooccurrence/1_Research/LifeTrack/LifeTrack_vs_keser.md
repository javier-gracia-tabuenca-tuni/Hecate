# LifeTrack vs KESER: co-occurrence calculation

How LifeTrack's implementation of the KESER co-occurrence embeddings differs from the method in the paper. The paper's method is explained in [`../KESER/KESER_coocurrence.md`](../KESER/KESER_coocurrence.md).

| File | What it is |
|---|---|
| [`build_keser_embeddings.R`](build_keser_embeddings.R) | builds the co-occurrence embeddings: co-occurrence → SPPMI → SVD (copy of LifeTrack's `scripts/build_keser_embeddings.R`) |
| [`similarity.R`](similarity.R) | the app's patient similarity and clustering; loads the embeddings and runs the KESER regression (copy of LifeTrack's `app/similarity.R`) |

## What LifeTrack is

LifeTrack is an R Shiny app for FinnGen data that runs inside the FinnGen Sandbox. It shows each person's medical history as a timeline of events by age (diagnoses, procedures, drug purchases, cancers, KELA reimbursement rights, causes of death), for a cohort the user uploads.

Its **Clusters** tab groups the persons of a cohort by how similar their histories are, and describes each cluster (see `similarity.R`). Concept embeddings serve two parts of it:

- **"Focus on codes"**: the KESER regression selects the codes related to a target code, and persons are compared on those codes only (`keser_select()`, `focus_concepts()`).
- **Embedding similarity** (experimental): each person becomes one vector per age band, the sum of their concepts' vectors, and persons are compared by cosine (`person_embeddings()`, `embedding_similarity()`).

The app can load two kinds of concept embeddings: name embeddings (`build_concept_embeddings.R`, not copied here) and the KESER co-occurrence embeddings compared below. The co-occurrence embeddings are built once, by hand, from all of FinnGen, not from the cohort.

## The pipeline in LifeTrack

```mermaid
flowchart TD
    B[("FinnGen R14 in BigQuery<br/>longitudinal + drug events")]
    E["events_sql()<br/>person, day, concept"]
    P["pairs_sql()<br/>co-occurrence counts per 30-day bin"]
    C["cooccurrence_matrix()"]
    S["sppmi()"]
    V["svd_embeddings()<br/>256 dimensions"]
    F["fill_hierarchy()<br/>rare concepts and parents"]
    Q["quantise() → concept_embeddings-keser-256.rds"]
    A["similarity.R<br/>concept_vectors() → keser_select()"]
    B --> E --> P --> C --> S --> V --> F --> Q --> A
```

It runs in the Sandbox, in the app's container:

```
docker exec <container> Rscript /opt/lifetrack/scripts/build_keser_embeddings.R --env=sandbox
```

| Option | Default | Meaning |
|---|---|---|
| `--dims` | 256 | SVD dimensions |
| `--window` | 30 | days per calendar bin |
| `--min_persons` | 50 | a concept with fewer persons is counted as its code3 parent |
| `--min_pair` | 10 | a pair with fewer distinct persons is dropped |
| `--shift` | 1 | SPPMI shift `k` |
| `--power` | 0.5 | exponent of the singular values in `U · s^power` |
| `--sample` | 1 | share of persons, for a quick try |

The vectors are built from aggregated person data, so they stay in the Sandbox. With `--env=dev` the data is synthetic: the run shows that the script works, not what the concepts' neighbours are.

## Differences in the co-occurrence calculation

### 0. Data and codes

| | KESER paper | LifeTrack |
|---|---|---|
| Data | two US health systems: VA (12.6 M patients) and MGB (2.5 M) | FinnGen registers: one biobank |
| Domains | diagnoses, procedures, medications, labs | diagnoses, procedures, cancers, KELA reimbursement rights, causes of death, drug purchases. **No labs** |
| Excluded codes | none described | the routine codes the app's similarity leaves out: ICPC reasons for visit, ICD Z codes and external causes (V–Y), dental diagnoses (K00–K14), NCSP qualifiers, anaesthesia and dental procedures, routine SPAT codes |
| Drugs | included | included **as context**, although the similarity itself leaves drug purchases out: a diagnosis and its drugs occur together, so two diagnoses treated with the same drugs end up close |
| Code grouping | **fixed**, one level per domain: ICD → PheCode, procedures → CCS, drugs → RxNorm ingredient, labs → LOINC | **decided per concept, by frequency**: the full **code5** concept (e.g. ICD-10 J45.0, 7-character ATC) when at least 50 persons have it, otherwise its **code3** parent (J45, 3-character ATC), otherwise the event is dropped. There is no level in between: a rare ATC substance jumps to its 3-character group (e.g. A10). FinnGen's `fg_codes_info` gives the OMOP concept IDs |
| One count per day | yes | yes (`SELECT DISTINCT` person, day, concept) |

### 1. Rare codes

| | KESER paper | LifeTrack |
|---|---|---|
| Rare concepts | **dropped**: under 1,000 occurrences (MGB) or 5,000 (VA) | **backed off to the parent** (see Code grouping): a code5 concept with fewer than 50 persons is counted as its code3 parent; an event whose code3 also has fewer than 50 persons is dropped. After the SVD, the rare code5 concept gets its parent's vector (`fill_hierarchy()`) |
| Rare pairs | no pair threshold described | a pair is dropped when fewer than 10 distinct persons have it, so that no pair comes from one or a few persons' repeated visits |
| Unit of the threshold | occurrences | persons |

### 2. Co-occurrence window and counting

| | KESER paper | LifeTrack |
|---|---|---|
| Window | **±30 days around each event** (sliding) | **fixed 30-day calendar bins** (`DIV(day, 30)`) |
| Effect | two events 29 days apart always count | two events 2 days apart can fall into different bins and not count; events up to 29 days apart in the same bin count |
| What a count is | each pair within the window, summed over every target event, then over patients | the number of **person-bins** that contain both concepts |
| Repeats | a code seen on many days within 30 days of another adds many counts | at most 1 per person-bin, however often each concept occurs in it |

The script calls the fixed bins a simplification and notes that the paper found the window size matters little. The bins make the BigQuery self-join much cheaper: a pair is a join on `(person, bin)`, not a range join on dates.

### 3. PMI and SPPMI

The same formula in both:

```
SPPMI(w, c) = max( log( C(w,c) · D / (C(w) · C(c)) ) − log k , 0 )
```

| | KESER paper | LifeTrack |
|---|---|---|
| Shift `k` | 1 (no shift) | `--shift=1` (no shift) |
| Margins `C(w)` | row sums of the co-occurrence matrix | row sums of the co-occurrence matrix, after rare pairs are dropped |
| Storage | not described | sparse: only positive values are kept |

### 4. SVD and the vectors

| | KESER paper | LifeTrack |
|---|---|---|
| Vectors | `U_d · diag(√λ)` | `U · s^0.5`: the same |
| Dimensions `d` | chosen per site: d95% (1,800 MGB, 2,900 VA) or tuned on known pairs (300–2,900) | **fixed at 256** |
| SVD method | not described | base `svd()` for up to 2,000 concepts; randomized SVD (Halko, Martinsson & Tropp 2011) above that |
| Concepts without a vector | not covered | rare concepts get their parent's vector; a code3 parent with no vector of its own gets the person-weighted mean of its children's vectors |
| Storage | not described | each vector scaled to length 1, stored as signed bytes (−127 to 127) |

### 5. Validation

| | KESER paper | LifeTrack |
|---|---|---|
| Check | AUC and SNR against known similar and related pairs (PheCode hierarchy, Wikipedia, drugs.com, MED-RT) | prints the 5 nearest neighbours of the 5 most common concepts |
| Train / validation split | separate training and validation matrices from disjoint patients | none |

### 6. The KESER regression

Not part of the co-occurrence calculation, but it uses its output. LifeTrack runs it in the app (`keser_select()` in `similarity.R`), only for the targets of "Focus on codes".

| | KESER paper | LifeTrack |
|---|---|---|
| Candidates | codes whose cosine with the target exceeds the 95th percentile of random pairs, per relationship type | the 1,000 nearest codes by cosine |
| Regression | elastic net (L1 + L2), L1 penalty scaled by each code's cosine to the target | **non-negative LASSO** (L1 only, coefficients ≥ 0) by coordinate descent |
| Penalty chosen by | the paper's Supplementary Note 1, with the validation matrix | BIC over 40 penalty values |
| Limits | none described | at most 50 selected codes per target, at most 10 targets |
| Collinearity | one PheCode level per phenotype | one concept per event (code5 or code3), so a code and its parent never come from the same event |

## Consequences and open points

- **Dimensions.** The paper found the regression works best near d95% (1,800–2,900 dimensions), and found fewer known related drugs with fewer dimensions. 256 may suit the patient similarity, but could make "Focus on codes" select fewer related codes. The d95% of the FinnGen SPPMI matrix, or a comparison of a few `--dims` values, would show whether this matters.
- **Comment on `power`.** `svd_embeddings()` says "KESER uses 1", but the paper's formula `U_d · diag(√λ)` is power 0.5. The code matches the paper; only the comment is wrong.
- **Calendar bins.** Pairs split by a bin boundary are lost, and the counts measure "same 30-day period", not "within 30 days". Since both concepts of a pair are affected the same way, PMI is probably less affected than the raw counts, but this hasn't been tested.
- **Calendar time** is not modelled, in either the paper or LifeTrack. In FinnGen the registers start in different years (drug purchases from 1996, and ICD-8, ICD-9 and ICD-10 in successive eras), so codes recorded only in the same period look related partly because they coexist in time, and codes from periods that don't overlap can never co-occur.
- **No direction in time**, in either: "drug after diagnosis" and "condition before diagnosis" are counted the same way.
- **Concept IDs.** LifeTrack's concepts are FinnGen's code5/code3 OMOP concept IDs from `fg_codes_info`, not PheCodes. They appear to be the concepts of the Finnish source codes (ICD-10fi, ATC, NCSPfi, …) rather than mapped standard (SNOMED) concepts; this should be verified against the vocabulary before comparing with OHDSI results such as PHOEBE.
