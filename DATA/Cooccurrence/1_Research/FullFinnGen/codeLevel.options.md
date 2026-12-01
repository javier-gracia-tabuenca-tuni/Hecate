# Code level options for co-occurrence on full FinnGen

**Aim:** from the FinnGen longitudinal data, build lists of co-occurring codes: given code X, which codes occur with it more often than chance. The method is the KESER co-occurrence pipeline (counts → PMI/SPPMI → optionally SVD), see [`../KESER/KESER_coocurrence.md`](../KESER/KESER_coocurrence.md). LifeTrack already implements it, see [`../LifeTrack/LifeTrack_vs_keser.md`](../LifeTrack/LifeTrack_vs_keser.md).

**Question:** at which level should codes be counted? A diagnosis can be recorded as J45 or as J450 / J451, and a drug as a 7-character ATC substance or as its group. This document compares the options.

## The rule behind all options: one token per event

Each event must enter a co-occurrence matrix **once**, as exactly one token. If the same event enters twice (as a code and its parent, or as a source code and its standard concept), the two tokens:

- always occur together, so they become each other's strongest partner and fill the top of every list;
- multiply the counts of every real pair (an event pair counted at two levels on both sides becomes 4 pairs);
- weigh double in everyone's context compared with codes that appear once, so PMI values aren't comparable;
- are nearly collinear, so the KESER regression selects the duplicate and little else.

Every option below is judged against this rule.

## How code levels work in FinnGen

`FinnGenUtilsR` (used by LifeTrack's `events_sql()`) gives each event two levels by cutting the recorded code: code5 = `SUBSTRING(code, 1, 5)` and code3 = `SUBSTRING(code, 1, 3)` (ATC: 7 and 3 characters). Codes are not always recorded at the finest level:

```
recorded J450  →  code5 = J450,  code3 = J45
recorded J451  →  code5 = J451,  code3 = J45
recorded J45   →  code5 = J45,   code3 = J45     ← both levels are the same concept
```

Whether a diagnosis is written with 3 or 4–5 characters depends on the register, the era, the hospital and the clinician, not only on the disease. Drug purchases are always recorded at ATC level 5.

The running example below: asthma recorded as J45 (no subtype), J450 and J451 (each with at least 50 persons) and J458 (fewer than 50 persons).

## Current LifeTrack: code5, rare ones backed off to code3

```
J45  recorded       → J45
J450                → J450
J451                → J451
J458 (rare)         → J45       ← mixed in with the records without a subtype
```

`pairs_sql()` uses code5 when at least 50 persons have it, otherwise code3, otherwise drops the event.

- One token per event: no double counting.
- **J45 is not "asthma".** Its token holds the records without a subtype plus the rare subtypes; J450 and J451 events never enter it. It is a sibling of J450 and J451, not their parent. "Co-occurring with J45" describes a subset of asthma patients.
- **Recording precision becomes a signal.** If records without a subtype are more common in some registers or eras, the J45 token picks up their context, so J45 vs J450 partly measures where and when the code was recorded.
- **Family members are each other's top neighbours.** The same patient often has J45 on one visit and J450 on another within 30 days, so J450's list starts with J45 and J451: synonyms rather than treatments and complications.
- **Embeddings:** J45, J450 and J451 share their context, so their vectors are close, which is fine. J45 has its own vector, so it represents the records without a subtype, not the family.
- **ATC:** purchases are always recorded at level 5, so the 3-character token only holds backed-off rare substances, never the whole group.

## Option A: separate the as-recorded J45 from the rolled-up rare children (`J45*`)

```
J45  recorded       → J45       "no subtype recorded"
J450                → J450
J451                → J451
J458 (rare)         → J45*      "rare subtype"
```

- One token per event: no double counting; PMI and the regression behave as in LifeTrack.
- **J45 means one thing only: "no subtype recorded".** This makes the recording-precision effect visible: if J45's neighbours are other codes without a subtype from the same register or era, it is a coding habit, not a disease pattern. Useful as a diagnostic.
- **`J45*` is a mixed bag** of unrelated rare subtypes with small counts, so its PMI is noisy. It can itself fall below 50 persons and then needs a rule: drop it, or merge it into J45, which is the current LifeTrack behaviour.
- The as-recorded J45 can also be rare, for codes almost always recorded with a subtype.
- **Still no "whole asthma" token.** J45, J45*, J450 and J451 are siblings; a question about the whole family needs their rows summed.
- More tokens, so a larger and sparser matrix.

## Option B: J45 = the whole family, and children with ≥50 persons counted separately

```
J45  recorded       → J45
J450                → J45  and  J450
J451                → J45  and  J451
J458 (rare)         → J45              (child dropped, its events stay in J45)
```

### B in one matrix: not recommended

This breaks the one-token-per-event rule:

- Every J450 event is also a J45 event, so each child's top neighbour is always its own parent, with PMI near the maximum.
- If drugs are treated the same way (ATC level 5 and level 3), one asthma event next to one purchase becomes 4 pairs: J45–R03, J45–R03AC02, J450–R03, J450–R03AC02.
- Codes with a frequent child appear twice in every window and codes without one appear once, so they weigh differently in everyone's context and PMI values aren't comparable.
- The KESER regression selects the parent of the target and little else; the SVD spends dimensions encoding the hierarchy rather than clinical relations.

Not counting pairs between an event's own levels removes the trivial parent–child pair, but the multiplied counts and unequal weights remain.

### B as two separate runs: recommended

```
Run 1, family:   every event → its code3                          J45 = all asthma
Run 2, detail:   every event → its code5; children with <50 persons dropped
```

- **Run 1 answers "what co-occurs with asthma"** with the full counts: one token per disease, no recording-precision effect, no siblings in the lists.
- **Run 2 answers "what is specific to J450 vs J451".** Dropping rare children is fine here, because their events are already counted in run 1.
- Each matrix has one token per event, so neither has the problems of B in one matrix.
- Cost: the event table is built once; the second run is only the pair counting.
- Results come from two different matrices: report them as separate lists (e.g. with a `level` column) and never rank their scores together.

## Combination

A and B can be combined: run 1 at code3 for the family lists, and run 2 with A's tokens for the detail, so that the records without a subtype (`J45`) and the rare subtypes (`J45*`) are kept apart.

## Choice by purpose

- **What co-occurs with a condition** (the main aim): B as two runs; run 1 gives it directly.
- **Subtype detail:** run 2 of B, or A.
- **Understanding coding habits** (what records without a subtype look like): A.
- **B in one matrix:** avoid.

## Related choices, decided the same way

- **Source codes and OMOP standard concepts** (e.g. ICD-10 J450 and its SNOMED concept): separate runs, never one matrix. Together, every mapped event is counted twice, the code and its mapping become each other's top neighbour, and mapped codes weigh double compared with unmapped ones. One-to-many mappings need a rule of their own (e.g. weight 1/k per target).
- **ICD-8, ICD-9 and ICD-10** are used in successive eras, and registers start in different years (drug purchases from 1996). Codes from periods that don't overlap can never co-occur, and codes from the same period look related partly because they coexist in time. Possible fixes: restrict to a common period, run per era, or compute the expected count per calendar year (`expected(w,c) = Σ_year C_year(w) · C_year(c) / D_year`) and report pairs without overlapping years as "not comparable" rather than 0. Standard concepts link the ICD versions across eras.

## Before deciding

- Check the share of codes recorded without a subtype (3-character ICD-10) per register and year. If it is small, the difference between the current LifeTrack behaviour and A is small too.
- Check which concepts `fg_codes_info`'s `omop_concept_id` refers to (Finnish source-code concepts or mapped standard concepts) before comparing with OHDSI results such as PHOEBE.
