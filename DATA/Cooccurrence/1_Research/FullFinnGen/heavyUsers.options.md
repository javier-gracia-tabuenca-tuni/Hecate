# Options to keep heavy healthcare users from dominating the counts

**Aim:** from the FinnGen longitudinal data, build lists of co-occurring codes: given code X, which codes occur with it more often than chance (KESER co-occurrence pipeline, see [`../KESER/KESER_coocurrence.md`](../KESER/KESER_coocurrence.md)).

**Problem:** the co-occurrence count `C(w, c)` grows with every visit. A person with many visits adds many pairs, a person with one visit adds one. The lists then mostly describe the comorbidities of the heaviest healthcare users: people with chronic or multiple conditions, long inpatient stays, frequent primary care visits or drug purchases every few months.

```
p1  --wc----wc----wc----wc----wc----wc----wc----wc--   8 windows with w and c
p2  --------wc--------------------------------------   1 window with w and c
```

Counted per occurrence or per window, p1 weighs 8 times as much as p2 for the pair `(w, c)`. Counted per person, both weigh 1.

## Options

### 1. Per occurrence (the KESER paper)

Each pair of occurrences within 30 days counts (see section 1 of the KESER document). The most sensitive to heavy users: a person with many records of `w` and `c` close together adds many counts, and repeats of `c` around one `w` add more.

### 2. Per person-bin (LifeTrack)

`build_keser_embeddings.R` counts the number of 30-day calendar bins, per person, that contain both codes (`COUNT(*)` in `pairs_sql()`). Repeats within one bin count once, but a person with the pair in 40 bins still adds 40. Persons are used only for the threshold: a pair needs at least 10 distinct persons (`HAVING COUNT(DISTINCT A.person) >= min_pair`).

### 3. Per person (recommended)

Count the number of **persons** who have `w` and `c` within 30 days of each other at least once:

```
C(w, c) = number of persons with at least one window containing both w and c
```

The rest of the pipeline is unchanged: PMI and SPPMI are computed from this matrix and its row totals.

- Each person counts once per pair, so the lists describe how common the pair is among persons, not among visits.
- Easy to explain: "N persons had J45 and salbutamol within 30 days".
- Consistent with the threshold, which is already in persons, and with export rules, which are about numbers of persons.
- In LifeTrack's SQL it is a one-line change in `pairs_sql()`: `COUNT(*)` becomes `COUNT(DISTINCT A.person)`.
- Loses intensity: a pair that recurs for years (a chronic disease and its drug) counts the same as a one-off. Usually acceptable, since the aim is "which codes go together", not "how often".

### 4. Capped or down-weighted per person

A middle ground: each person adds at most `k` windows per pair, or a weight that grows slowly with the number of windows (e.g. `1 + log(windows)`, as LifeTrack's embedding similarity does with repeated concepts). Keeps some intensity, but adds a parameter to choose and is harder to explain.

## Recommendation

**Option 3, person-level co-occurrence.** It removes the dominance of heavy users with the smallest change, and its counts are persons, like the threshold and the export rules. Option 4 is worth trying only if lists from option 3 lose relations that matter because they show up through repetition.

## Before deciding

- Look at how concentrated the counts are: the share of all pair counts that comes from the top 1% of persons by number of windows. If it is high, the choice matters.
- Compare the top lists of options 2 and 3 for a few common codes (e.g. a chronic disease with frequent drug purchases) to see what changes.
