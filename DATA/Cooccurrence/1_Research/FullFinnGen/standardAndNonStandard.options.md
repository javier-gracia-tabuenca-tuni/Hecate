# Options for using standard and non-standard (source) codes

**Aim:** from the FinnGen longitudinal data, build lists of co-occurring codes: given code X, which codes occur with it more often than chance (KESER co-occurrence pipeline, see [`../KESER/KESER_coocurrence.md`](../KESER/KESER_coocurrence.md)).

**Question:** each event can be represented by its **source code** (non-standard: ICD-10fi, ICD-9fi, ICD-8fi, ATC, NCSPfi, …, as recorded in the registers) or by the **OMOP standard concept** it maps to (`Maps to`: SNOMED, RxNorm, …). Which should be counted, and can both be used in the same calculation?

## The rule behind all options: one token per event

Each event must enter a co-occurrence matrix **once**, as exactly one token. This is the same rule as for code levels (see [`codeLevel.options.md`](codeLevel.options.md)): a source code and its standard concept are two names for the same event, just as J45 and J450 are two levels of it.

## Option 1: source and standard codes in the same matrix (not recommended)

Each mapped event becomes two tokens, always on the same day for the same person:

```
event: asthma recorded as J450
  tokens:  ICD10fi J450   and   SNOMED Asthma
```

What happens:

- **The top of every list is the code's own mapping.** The pair (J450, its SNOMED concept) co-occurs in every window in which either appears, so its PMI is close to the maximum. For "given code X, what co-occurs?", the first answer is always "X itself, under another name". With one-to-many mappings, a source code pulls all its mapped concepts to the top.
- **Real pairs are counted four times.** Asthma next to a salbutamol purchase becomes 2 × 2 = 4 token pairs: source–source, source–standard, standard–source, standard–standard. Every relationship appears as four near-copies, which fill the top-k lists with duplicates.
- **Mapped codes count double compared with unmapped ones.** Codes with a mapping appear twice in every window; codes without one (Finnish-only codes, some procedures) appear once. Mapped codes weigh double in everyone's context, and the PMI values of the two groups are not comparable.
- **The margins are inflated.** The trivial self-pairs add large counts to the row totals `C(w)` and to the total `D`. That lowers the PMI of real pairs, unevenly, depending on how often each code is mapped.
- **SVD:** each source code and its standard concept end up with almost identical vectors. Harmless in itself, but dimensions are spent on encoding "these are synonyms" rather than clinical relations.
- **KESER regression:** the target's own mapping explains its vector almost perfectly, so the regression selects it and little else; the related codes disappear.

### Patched version: don't count pairs from the same event

Pairs between two tokens of the same event can be left out of the counting. That removes the trivial top pair, but the four-fold counting of real pairs, the double weight of mapped codes and the problems of one-to-many mappings remain. Not worth the complexity.

### The one advantage, and better ways to get it

Counting both in one matrix puts source and standard codes in **one vector space**, so a source code could be queried and standard concepts returned as its neighbours. The same is obtained more cleanly by:

- running on one representation and translating the results with `Maps to` from the vocabulary; or
- running both separately and comparing the two lists for the same condition. Where they disagree, the difference points at mapping problems or coding habits.

## Option 2: separate runs (recommended)

The same event table and the same pipeline, with a different concept column per run:

```
Run A, source:    every event → its source code         ICD10fi J450
Run B, standard:  every event → its Maps to target      SNOMED Asthma
```

Each matrix has one token per event, so neither has the problems of option 1. Results are stored in one table with a `run` column so they can be compared, but never computed in the same matrix and never ranked together.

### Run A: source codes

- Keeps the **Finnish detail**: Finnish-specific codes and ICD-10fi subdivisions that have no exact standard concept.
- Keeps **unmapped codes**, which drop out of run B.
- Gives lists in the codes FinnGen researchers use (endpoint definitions, LifeTrack, register documentation).
- **ICD versions stay apart.** ICD-8 (until 1986), ICD-9 (1987–1995) and ICD-10 (from 1996) codes for the same disease are different tokens, used in different eras, so they can never co-occur and are only weakly linked (see [`accountForTimeDifferences.options.md`](accountForTimeDifferences.options.md)).
- Needs a code-level choice (code5, code3, back-off), see [`codeLevel.options.md`](codeLevel.options.md).

### Run B: standard concepts

- **Merges the ICD versions across eras**: an ICD-8, an ICD-9 and an ICD-10 code for the same disease map to one concept, so its list uses all years of data. This is what the KESER paper gets by rolling ICD-9-CM and ICD-10-CM up to PheCodes.
- **Comparable with OHDSI tools and results**, e.g. PHOEBE's recommendations, which cover standard concepts only.
- **More data per concept** when several source codes map to one concept.

Costs:

- **Unmapped codes drop out**, so their events are missing from everyone's context.
- **Granularity changes**: standard concepts are not at the same level as the ICD codes; a mapping can be finer, coarser or sideways.
- **One-to-many mappings** split or duplicate the event, which breaks the one-token-per-event rule again. They need a rule:
  - keep all targets with weight 1/k each, so the event still counts once in total; or
  - keep only one target (e.g. the first, or the most specific).
- Combinations of codes in one record (e.g. an ICD-10 dagger–asterisk pair) can map to one or several concepts; the same rule applies.

## Choice by purpose

- **Lists in Finnish source codes**, Finnish detail, all codes kept: run A.
- **Lists across all eras**, comparison with OHDSI results such as PHOEBE: run B.
- **Both views**: both runs, compared per condition.
- **Source and standard in one matrix**: avoid.

## Before deciding

- **Check what LifeTrack's concept IDs are.** `fg_codes_info`'s `omop_concept_id` (code5 and code3) appears to refer to the concepts of the Finnish source codes (FinOMOP's ICD10fi, ATC, …), not to their mapped standard concepts. If so, LifeTrack's `build_keser_embeddings.R` is already run A, and run B needs a join to `concept_relationship` (`Maps to`).
- **Measure the mapping coverage** in FinnGen: the share of events (not of codes) whose source code has a `Maps to` target, per register and vocabulary. Low coverage in a register means run B loses that register's context.
- **Count the one-to-many mappings** among frequent codes, to see how much the chosen rule matters.
