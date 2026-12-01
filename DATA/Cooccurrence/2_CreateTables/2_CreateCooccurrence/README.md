# CreateCooccurrence

## Description

For one run, turns the meds table into tokens and counts the persons with each pair of tokens less than `window_days`
apart. A concept with at least `min_persons` persons is its own token; a rarer one is rolled up to a parent through
`concept_ancestor`, or dropped. Each person counts once per pair, in the first year the pair occurs for them.

## How to use this step

```
./run.sh --run=source [ENV]
./run.sh --run=standard [ENV]
```

Read `3_Data/2_CreateCooccurrence/<RUN>/README.md`: how many concepts and events were kept, rolled up or dropped, and
the size of the pair join. If the join is too large, see `pairs.window_days`; if too many events are dropped, see
`tokens`.

## Settings

| Key | Meaning |
|---|---|
| `tokens.min_persons` | a concept with fewer persons is rolled up |
| `tokens.rollup.max_levels` | levels a concept may be rolled up; beyond that its events are dropped |
| `tokens.rollup.min_parent_code_length` | a parent with a shorter `concept_code` is not used (ICPC and NCSP chapters) |
| `tokens.rollup.excluded_parent_classes` | concept classes never used as a parent (chapters, blocks, ATC levels 1–3) |
| `pairs.window_days` | two events form a pair when they are less than this many days apart |

## Input

`<OUTPUT_PREFIX>meds` (CreateMeds), and `concept` and `concept_ancestor` of `DATASET_OMOP`.

## Action

1. **Events**: `SELECT DISTINCT person_id, date, <column>` from the meds table, where the column is `source_concept_id`
   or `concept_id`.
2. **Roll-up**, one level at a time, up to `max_levels`. A rare concept moves to one direct parent
   (`min_levels_of_separation = 1`) that is not excluded:
   - a combination code (`A01.0+G01`, `D77*A18.8`): the etiology code, the code before `+` or after `*`;
   - otherwise the parent with the fewest descendants, ties broken by the lowest concept id.

   The parent becomes the token when the persons with the parent or any of its descendants reach `min_persons`. A
   concept without an allowed parent, or still rare after `max_levels`, is dropped.
3. **Tokens**: `SELECT DISTINCT person_id, date, token_id`.
4. **Pairs**: every two tokens of a person less than `window_days` apart, `token_1 < token_2`. The join compares only
   tokens in the same or neighbouring `window_days`-day bins, then applies the exact window. Each pair is kept once per
   person, with the first year it occurs for the person, and counted per year.

## Output

| Output | Content |
|---|---|
| `<OUTPUT_PREFIX>events_<RUN>` | `person_id`, `date`, `concept_id` |
| `<OUTPUT_PREFIX>concept_persons_<RUN>` | persons per concept |
| `<OUTPUT_PREFIX>token_map_<RUN>` | per concept: `token_id` (itself, a parent, or NULL when dropped), `level`, `n_persons` |
| `<OUTPUT_PREFIX>tokens_<RUN>` | `person_id`, `date`, `token_id` |
| `<OUTPUT_PREFIX>pairs_<RUN>` | `token_1`, `token_2`, `year`, `n_persons` |
| `3_Data/2_CreateCooccurrence/<RUN>/` | `README.md` (roll-up, tokens, pairs), `CreateCooccurrence.log` |
