# Options to account for codes recorded in different time periods

**Aim:** from the FinnGen longitudinal data, build lists of co-occurring codes: given code X, which codes occur with it more often than chance (KESER co-occurrence pipeline, see [`../KESER/KESER_coocurrence.md`](../KESER/KESER_coocurrence.md)).

**Problem:** codes are not recorded over the same years. Registers start (and end) at different times, coding systems change, drugs enter the market. Neither the KESER paper nor LifeTrack's `build_keser_embeddings.R` accounts for this: both count all years together.

```
year          1970      1980      1990      2000      2010      2020
              |---------|---------|---------|---------|---------|----
ICD-8         ==================                                        (until 1986)
ICD-9                           ==========                              (1987–1995)
ICD-10                                    ============================  (from 1996)
ATC purchases                             ============================  (from 1996)
ICPC                                           =======================  (from 2000)
```

The years after each line are examples to show the shape of the problem; the actual start and end of each register should be taken from the data (see [Before deciding](#before-deciding)).

## What goes wrong

### 1. Pairs that can't co-occur look unrelated

An ICD-8 or ICD-9 diagnosis can never share a 30-day window with a drug purchase, because purchases are only recorded from 1996. Its count with every drug is 0, and its SPPMI is 0: the same value as for two codes that are genuinely unrelated. In the results, **"never together"** can't be told apart from **"could never be together"**.

The effect carries into the embeddings:

- Codes recorded only before 1996 get vectors built from diagnoses and procedures only; later codes also have drugs in their context.
- An ICD-9 code and its ICD-10 equivalent have different kinds of context, so the second-order similarity links them only weakly, although they mean the same thing.

### 2. Codes common in the same period get inflated PMI

PMI's expected count uses totals over all years:

```
expected(w,c) = C(w) · C(c) / D
```

This assumes each code's share of the co-occurrences is the same in every year. When it isn't, the expected count is wrong. If `w` and `c` are both more common in the same years than on average, the expected count computed over all years is **too low**, so the observed/expected ratio and the PMI are **too high**. The two codes look related partly because they coexist in time.

Codes that exist only in one period are the extreme case (all of their activity is concentrated in those years), but the same happens without any register boundary:

- **Drugs entering the market** (e.g. new anticoagulants after 2010) look related to everything that became more common in the same years.
- **New codes or coding practices** (a new code version, a change in how primary care is recorded) do the same.
- **Short events**, like COVID-19 codes in 2020–21, pair with everything recorded more often in those years.

This is the co-occurrence version of a problem LifeTrack already corrects in its patient similarity: `observation_windows()` compares patients only over the ages both registers covered, and the age adjustment removes the birth-cohort effect. The co-occurrence script has no equivalent.

## Options

### A. Restrict to a common period

Use only events after the last register of interest starts (e.g. from 2000), so every pair could have occurred.

- Simplest and cleanest: no impossible pairs, and the register-start part of the era effect is gone.
- The other era effects (drugs entering the market, coding changes, COVID-19) remain.
- Loses all older data, including every ICD-8 and ICD-9 code.

### B. Run per period

Run the pipeline separately per era, e.g. 1969–1986 (ICD-8), 1987–1995 (ICD-9) and 1996 onwards (ICD-10 with drugs).

- Each list is valid within its era, with no impossible pairs inside a run.
- The older eras have smaller and thinner matrices (no drug context).
- The eras can be linked afterwards through standard concepts, which merge ICD-8, ICD-9 and ICD-10 codes into one concept.
- Several lists for the same condition, which must be reported separately.

### C. Compare within the same calendar year (year-stratified PMI)

Compute the expected count per calendar year and sum it, instead of over all years at once:

```
observed(w,c) = Σ_year  C_year(w,c)
expected(w,c) = Σ_year  C_year(w) · C_year(c) / D_year
PMI(w,c)      = log( observed(w,c) / expected(w,c) )
```

`C_year(w)` is `w`'s total co-occurrences in that year, and `D_year` the total of all counts in that year. The rest of the pipeline (SPPMI, SVD) is unchanged.

- Each year is compared only with itself: years in which one of the two codes isn't recorded add nothing to the expected count.
- Removes the era effect in general (register starts, drugs entering the market, coding changes, short events), the same way LifeTrack's age adjustment removes birth-cohort effects.
- Uses all the data.
- Fits the existing SQL easily: the pair counts and the marginal totals get a `year` column (e.g. `DIV(day, 365)` or the year of the bin), and the sums are done afterwards in R.
- Pairs with no year in common get expected = 0 and observed = 0: they must be reported as "not comparable", see D.
- Costs a larger intermediate table: counts per pair and year rather than per pair.

### D. Record each code's coverage

Whichever of A–C is used:

- Store each code's first and last year (and its register) next to the results.
- Report pairs with no overlapping years as **"not comparable" (NA)**, not as 0. LifeTrack's `similarity.R` does the same for patient pairs with nothing comparable.
- In lists of co-occurring codes, say which codes could not have been compared with the target, so their absence isn't read as "unrelated".

## Recommendation

For "given code X, which codes co-occur with it": **C + D**. Year-stratified PMI over all years, with an explicit "not comparable" for pairs whose periods don't overlap. A is a quick first version, and B is useful when separate lists per era are wanted anyway.

## Before deciding

- **Take each register's coverage from the data**: the first and last complete year of each source, and of each vocabulary within it. Registers also end, or lag in their updates, at different times; the last complete year matters as much as the first. LifeTrack keeps register start dates in `df_register_spans` (`source`, `START_DATE`), used by `observation_windows()`; the same table can set the limits for D.
- **ICPC is excluded** in LifeTrack's `build_keser_embeddings.R` (`vocabulary_id != 'ICPC'`). To include it, change that filter and handle its later start with C or D.
- **Check the size of the era effect** on a few known cases: compare plain and year-stratified PMI for a code that only exists in a recent period, and for a code whose use changed over time.
