# KESER: co-occurrence similarity between codes

How KESER (Knowledge Extraction via Sparse Embedding Regression) turns patient records into a measure of how related two medical codes are.

**Paper:** Hong C, Rush E, Liu M, et al. *Clinical knowledge extraction via sparse embedding regression (KESER) with multi-center large scale electronic health record data.* npj Digital Medicine 4, 151 (2021). doi:[10.1038/s41746-021-00519-z](https://doi.org/10.1038/s41746-021-00519-z). Copy: [`s41746-021-00519-z.pdf`](s41746-021-00519-z.pdf). Code for the co-occurrence matrix: <https://github.com/rusheniii/LargeScaleClinicalEmbedding>.

The idea is the medical-record version of word2vec: each patient's timeline plays the role of a sentence, codes play the role of words, and a 30-day window plays the role of the context window. Codes that appear in similar contexts are related.

```mermaid
flowchart TD
    D[("Patient records<br/>codes with dates")]
    P["0. Prepare codes<br/>roll up, one per day, drop rare"]
    C["1. Co-occurrence matrix C<br/>codes within 30 days, summed over patients"]
    M["2. PMI<br/>observed / expected, on a log scale"]
    S["3. SPPMI<br/>shift by log k, negatives to 0"]
    V["4. SVD → embeddings<br/>one d-dimensional vector per code"]
    T["5. choose d<br/>6. validate against known pairs"]
    K["7. KESER regression<br/>sparse selection of related codes"]
    D --> P --> C --> M --> S --> V --> K
    T -.-> V
```

Steps 1–4 produce the **embeddings**. Step 7 is the KESER regression proper, which uses them.

---

## 0. Prepare the codes

- **Data.** Two US health systems: Veterans Affairs (VA, 12.6 million patients with at least one visit, 1999–2019) and Mass General Brigham (MGB, 2.5 million patients with at least 3 visits over more than 30 days, 1998–2018). Inpatient, outpatient and emergency department data.
- **Four domains:** diagnoses, procedures, medications and lab measurements.
- **One count per day.** "Codes occurring multiple times for the same patient within the same day are counted once per day."
- **Roll up to general concepts.** Many specific codes describe the same concept (e.g. acute MI of the anterolateral wall and of the inferolateral wall), so codes are grouped:

| Domain | Specific codes | Rolled up to |
|---|---|---|
| Diagnoses | ICD-9 / ICD-10 | PheCodes (integer, one-digit and two-digit levels) |
| Procedures | CPT-4, HCPCS, ICD-9-PCS, ICD-10-PCS | CCS categories |
| Medications | local drug codes | RxNorm ingredient |
| Labs | local lab codes | LOINC or manually annotated lab concepts (per site) |

- **Drop rare codes.** "Embeddings cannot be trained well for very low-frequency codes": only codes with more than 1,000 occurrences (MGB) or 5,000 (VA) are kept. This left 5,245 codes at MGB and 9,535 at VA.

## 1. Co-occurrence matrix

**In short:** create the matrix of co-occurring event counts.

`w` is the **target code** (the "word" in word2vec terms) and `c` is a **context code**: any other code recorded within 30 days of `w`.

For each patient, each occurrence of `w` is taken in turn as the target, and every `c` within 30 days of it, before or after, counts as one co-occurrence of `(w, c)`. The counts are summed over all occurrences of `w` and over all patients, giving `C(w, c)`. Counting from either side gives the same pairs, so `C` is a symmetric codes × codes matrix: `C(w, c) = C(c, w)`.

In the timelines below, each `-` is 5 days and the two `|` around each `w` mark 30 days before and after it:

```
p1  ------|--c--w-----|-----------c-------------  (n=1)
p2  --|-----w-c---|---------|-c---w-----|-------  (n=2)
p3  --------------c-----------------------------  (n=0)
p4  --|-|---w-w-c-|-|---------------------------  (n=2)
p5  ------|-c-c-w-----|-------------------------  (n=2)
```

p1 adds 1: the first `c` is 15 days before `w`, inside the window; the second is 90 days after, outside. p2 adds 2: each `w` has a `c` inside its window. p3 adds nothing, because it has no `w`. p4 adds 2 with a single `c`: its two `w` are 10 days apart, so their windows overlap, and the `c` is inside both (20 and 10 days after them); it is counted once for each `w`. p5 is the mirror case and also adds 2: one `w` with two `c` inside its window (20 and 10 days before it), each counted once. So `C(w, c) = 7`. Counts are per occurrence, not per patient: a patient with many records of `w` and `c` close together adds many counts.

The paper tested windows of 7, 30 and 60 days and found the results "not sensitive to the choice of window size".

To tune parameters later, each site built two matrices from disjoint patients: a training matrix and a validation matrix (VA: 11.6 M / 1 M patients; MGB: half / half).

## 2. PMI (pointwise mutual information)

**In short:** normalise the counts in the co-occurrence matrix.

Raw counts favour common codes: a routine lab test co-occurs with nearly everything. PMI measures whether two codes appear together **more often than chance would predict**:

```
PMI(w, c) = log(  C(w,c)  /  ( C(w,·) · C(c,·) / |D| )  )
                 observed        expected if unrelated
```

| Term | Meaning |
|---|---|
| `C(w,c)` | co-occurrence count of `w` and `c` |
| `C(w,·)` | row total: all co-occurrences of `w`, with any code |
| `C(c,·)` | the same for `c` |
| `|D|` | total of all counts in the matrix |
| `C(w,·) · C(c,·) / |D|` | expected count if `w` and `c` paired up at random |

In probability terms, `PMI(w,c) = log( P(w,c) / (P(w) · P(c)) )`.

- **PMI > 0:** together more often than chance, so related.
- **PMI = 0:** exactly as often as chance.
- **PMI < 0:** less often than chance; `−∞` when never together.

A small worked example: with matrix total |D| = 40, a pair of two busy codes (row totals 8 and 8) seen together 4 times has expected count 8 · 8 / 40 = 1.6, ratio 2.5 and PMI 0.92. A pair of two codes that only occur with each other (row totals 2 and 2), seen together 2 times, has expected count 0.1, ratio 20 and PMI 3.0. The smaller count gets the higher PMI, because neither code has other partners.

**Weakness:** PMI over-rewards rare codes. Their expected count is tiny, so a few chance co-occurrences already give a large ratio. This is why rare codes are dropped in step 0.

## 3. SPPMI (shifted positive PMI)

**In short:** keep only positive values, as we want positive co-occurrence.

```
SPPMI(w, c) = max( PMI(w, c) − log k , 0 )
```

- **Positive:** negative values, and the `−∞` of pairs never seen together, become 0. They can't go into an SVD, they rest on small counts, and "these two avoid each other" is less useful than "these two belong together". The matrix stays sparse.
- **Shifted:** `log k` comes from word2vec's negative sampling, where `k` is the number of negative samples. A larger `k` raises the bar so only strongly associated pairs remain. The paper uses **`k = 1`** ("no shifting"), so in practice this is positive PMI.

This is the matrix the embeddings are built from. Levy & Goldberg (2014) showed that factorising it is equivalent to word2vec's skip-gram with negative sampling, which is why the paper calls the method "efficient and equivalent" to skip-gram.

## 4. SVD: from SPPMI to embedding vectors

**In short:** compress into embedding vectors.

The SPPMI matrix has one row per code, about 5,000–9,500 columns wide, and is mostly zeros. A truncated singular value decomposition keeps its `d` strongest components:

```
SPPMI ≈ U_d · diag(λ₁, …, λ_d) · U_dᵀ
V_d   = U_d · diag(√λ₁, …, √λ_d)        ← one d-dimensional vector per code
```

- **What SVD finds:** "themes", i.e. groups of codes with the same partners. Each `λ` is how much of the matrix a theme explains, and each column of `U` is how much each code belongs to that theme.
- **Why `√λ`:** it splits the weight evenly between the two sides, so the dot product of two vectors approximates their SPPMI value: `V_d · V_dᵀ ≈ SPPMI`.
- **What is gained: second-order similarity.** With only `d` numbers per code, the matrix can't be copied exactly. SVD keeps the overall pattern ("these codes form one group") and loses the specific detail ("these two were never seen together"). Two codes with the **same partners** get similar vectors **even if they never occur together**, for example two alternative drugs for one disease, or two codes for the same condition used in different settings.
- **The distance:** the similarity of two codes is the **cosine** of their vectors.

```
similarity(w, c) = cos(V_w, V_c) = V_w · V_c / (‖V_w‖ · ‖V_c‖)
```

### Example: SVD of a small SPPMI matrix

A toy SPPMI matrix of 9 codes, with rows and columns ordered so the groups sit together. It comes from the same toy data as the worked example in step 2: the "two busy codes" there are T2D and HbA1c (0.92), and the "two codes that only occur with each other" are Fracture and Xray (3.00).

```
             T2D  HbA1c  Metf  Retino  Asthma  Salbut  Spiro  Fract  Xray
T2D          0    0.92   0.92  0.92    0       0       0      0      0
HbA1c        0.92 0      0.92  0.92    0       0       0      0      0
Metformin    0.92 0.92   0     0  ←    0       0       0      0      0
Retinopathy  0.92 0.92   0  ←  0       0       0       0      0      0
Asthma       0    0      0     0       0       1.79    1.67   0      0
Salbutamol   0    0      0     0       1.79    0       1.20   0      0
Spirometry   0    0      0     0       1.67    1.20    0      0      0
Fracture     0    0      0     0       0       0       0      0      3.00
Xray         0    0      0     0       0       0       0      3.00   0
```

Three blocks are visible by eye: diabetes, asthma and fracture. Note that **Metformin–Retinopathy is 0**: in the data they never occurred within 30 days of each other, but both occurred with T2D and HbA1c.

**SVD finds the blocks.** It returns a strength `λ` per theme and a column of `U` saying how much each code belongs to it:

```
λ:   3.12 (asthma)   3.00 (fracture)   2.36 (diabetes)   0.00   then negatives

U          asthma  fracture  diabetes
T2D         0       0         0.56
HbA1c       0       0         0.56
Metformin   0       0         0.44
Retinopathy 0       0         0.44
Asthma      0.62    0         0
Salbutamol  0.56    0         0
Spirometry  0.55    0         0
Fracture    0       0.71      0
Xray        0       0.71      0
```

Only three strengths are positive, so this matrix has room for at most `d = 3`.

**Scaling by `√λ` gives the embeddings:** each code goes from a row of 9 numbers to 3.

```
V = U × √λ

             dim1   dim2   dim3
T2D          0      0      0.86
HbA1c        0      0      0.86
Metformin    0      0      0.67
Retinopathy  0      0      0.67
Asthma       1.09   0      0
Salbutamol   1.00   0      0
Spirometry   0.97   0      0
Fracture     0      1.22   0
Xray         0      1.22   0
```

**The missing pair is filled in.** Multiplying the vectors back together (`V × Vᵀ`) approximates the original SPPMI:

```
             T2D   HbA1c  Metformin  Retinopathy
Metformin    0.57  0.57   0.45       0.45   ← was 0 in SPPMI
Retinopathy  0.57  0.57   0.45       0.45
```

With only 3 numbers per code the matrix can't be copied exactly, so SVD keeps "these four codes form one group" and loses "Metformin and Retinopathy were never seen together". Metformin–Retinopathy goes from SPPMI **0** to cosine **1.0**, while Metformin–Asthma stays at 0. This is second-order similarity: the two codes are close because they have the same partners.

**Too few dimensions lose groups.** With `d = 2`, only the two strongest themes are kept, and the whole diabetes group disappears:

```
             dim1   dim2
T2D          0      0
HbA1c        0      0      ← diabetes lost
Metformin    0      0
Asthma       1.09   0
Fracture     0      1.22
```

In this toy the groups never overlap, so the cosines come out exactly 0 or 1. In real data codes belong partly to several themes, and the cosines are graded.

Two practical notes:

- The SPPMI diagonal is 0 (a code isn't counted with itself), so the matrix is not positive definite and many of its eigenvalues are negative. An SVD returns their absolute values as singular values, so implementations take the top `d` singular components.
- At this size, a randomized or Lanczos truncated SVD is used; the full decomposition is not needed.

## 5. Choosing the number of dimensions `d`

| Rule | How | Paper's result (MGB, VA) |
|---|---|---|
| **d95%** | smallest `d` explaining 95% of the variation in the SVD | 1,800, 2,900 |
| **d_snr** | maximise the signal-to-noise ratio: mean cosine of known related pairs ÷ mean cosine of random pairs | similarity: 1,000, 1,800; relatedness: 1,800, 2,800 |
| **d_auc** | maximise the AUC of separating known related pairs from random pairs | similarity: 300, 500; relatedness: 1,800, 2,300 |

d95% is computed first and used as the upper limit; the other two search below it. The known pairs come from:

- **Similar** (the same thing): the PheCode hierarchy (codes sharing the same integer).
- **Related** (goes with): Wikipedia, drugs.com and MED-RT (e.g. disease ↔ drug). 10% of these pairs were used for tuning and the rest for validation.

Findings:

- **Similarity needs fewer dimensions than relatedness.** "Is this the same thing" is coarse; "does this drug go with this disease" depends on finer detail in the weaker components.
- **For relatedness, the best `d` is close to d95%.**
- **The KESER regression works best with d95% embeddings.** With fewer dimensions it found fewer of the 16 known rheumatoid arthritis drugs.

| `d` too small | `d` too large |
|---|---|
| real groups merge or disappear | noise from chance co-occurrences is kept, and missing pairs are no longer filled in |

## 6. Validating the embeddings

The cosine of known related pairs is compared with that of random pairs (most pairs are unrelated, so random pairs serve as negatives):

- SVD-SPPMI embeddings reached an **AUC of about 0.83–0.87** for detecting known similar and related pairs, with the highest values for "may cause", differential diagnosis, complications and symptoms (close to 0.9) and lower ones for risk factors and similar drugs (about 0.8).
- GloVe embeddings were compared; they performed similarly at 100 dimensions but failed to converge above about 150, which rules them out for the higher dimensions the regression needs.
- Embeddings from the two sites could be aligned to translate codes between them (e.g. local medication codes ↔ RxNorm).

## 7. The KESER regression: selecting related codes

**In short:** decide how many of the top neighbours to pick.

Cosine gives a ranking of all codes, but no cut-off, and many near-duplicate codes can crowd the top. The regression instead asks which **few** codes together reconstruct the target's vector:

```
V_w ≈ Σ_c  B_wc · V_c        with most B_wc = 0
```

Under the model, `B_wc = 0` means `w` is conditionally independent of `c` given all other codes (a Gaussian graphical model on the embedding vectors), so the codes with non-zero coefficients are the target's directly related codes: treatments, complications, related diagnoses.

1. **Screening.** Only codes whose cosine with the target exceeds `ρ0.05`, the 95th percentile of the cosine among random pairs, are considered. Because the cosine distribution differs between relationship types (PheCode–PheCode vs PheCode–RxNorm), the paper recommends choosing `ρ0.05` within each type.
2. **Penalised regression.** An elastic net (an L1 penalty for sparsity plus an L2 penalty for stability) of `V_w` on the screened `V_c`, with each code's L1 penalty scaled by its cosine to the target, so codes far from the target are penalised more. The tuning parameters `λ1` and `λ2` are chosen as described in the paper's Supplementary Note 1, using the validation matrix.
3. **Result.** Codes with a non-zero coefficient are "deemed as important" for the target. They are used as features for phenotyping algorithms or as edges of a knowledge network.

Two more parts of the method:

- **Collinearity.** For phenotypes with several PheCode levels, only the one-digit level was used in the regression, so that a code and its own parent or children are not regressed on each other.
- **Multi-site (KESER_INT).** The regressions of several sites are fitted together, so that a relation found at both sites is favoured and site-specific coding habits average out.

The selected features gave phenotyping algorithms an F-score comparable to expert-curated feature lists (SAFE) and better than using the main PheCode alone or all features.

---

## Three ways to say two codes are related

| Measure | From step | Answers | Symmetric |
|---|---|---|---|
| **SPPMI(w, c)** | 3 | "do `w` and `c` occur **together** more than chance?" (first-order) | yes |
| **cos(V_w, V_c)** | 4 | "do `w` and `c` occur in **the same context**?", including codes never seen together (second-order) | yes |
| **B_wc ≠ 0** | 7 | "is `c` one of the **few codes** that explain `w`'s context?" (related, redundancy removed) | no |

For "given code X, which codes co-occur with it", the SPPMI row of X is the most direct answer. The embedding cosine adds codes with the same context (alternatives, synonyms across settings), and the regression gives a short list of related codes without near-duplicates.

## Properties to keep in mind

- **Privacy.** Only aggregated data leaves a site: the co-occurrence matrix, or just the embedding vectors. No patient-level data is shared, which is what allows the multi-site analysis.
- **Rare codes** inflate PMI; a frequency threshold (step 0) or a minimum number of patients per pair is needed.
- **One token per event.** Codes are rolled up to one level, and the regression uses one PheCode level. If the same event entered the matrix twice (e.g. a code and its parent, or a source code and its standard concept), the two would become each other's strongest partner.
- **Calendar time is not modelled.** The expected count in PMI uses totals over all years, so codes recorded only in the same period (a register's start, a new drug, a new coding practice) look related partly because they coexist in time.
- **No direction in time.** The ±30-day window doesn't distinguish "before" (presentation) from "after" (treatment).
