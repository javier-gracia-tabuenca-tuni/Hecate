# CreateCooccurrence

Run summary written by the step. Environment `build`, run `standard`, OMOP CDM `atlas-development-270609.finngen_omop_dev_5k`, written 2026-12-01 12:51.

## Output

BigQuery tables, concept column `concept_id`:

- `atlas-development-270609.sandbox.cooccurrence_5k_events_standard`: one row per person, date and concept.
- `atlas-development-270609.sandbox.cooccurrence_5k_concept_persons_standard`: persons per concept.
- `atlas-development-270609.sandbox.cooccurrence_5k_token_map_standard`: the token of each concept (itself, a parent, or NULL when dropped) and the roll-up level.
- `atlas-development-270609.sandbox.cooccurrence_5k_tokens_standard`: one row per person, date and token.
- `atlas-development-270609.sandbox.cooccurrence_5k_pairs_standard`: persons per pair of tokens (`token_1 < token_2`) less than 30 days apart, by the first year the pair occurs for the person.

## Settings

| setting | value |
|---|---|
| min_persons | 50 |
| rollup.max_levels | 2 |
| rollup.min_parent_code_length | 3 |
| window_days | 30 |

## Roll-up

| outcome | concepts | events | % of events |
|---|---|---|---|
| dropped | 1,559 | 12,775 | 0.36 |
| kept | 2,730 | 3,437,209 | 98.09 |
| rolled up 1 level(s) | 2,662 | 38,225 | 1.09 |
| rolled up 2 level(s) | 1,561 | 15,763 | 0.45 |

## Tokens and pairs

| measure | value |
|---|---|
| tokens | 4,633 |
| token rows (person, date, token) | 3,490,531 |
| persons | 5,000 |
| token pairs compared by the join | 97,939,509 |
| most tokens in one person and bin | 330 |
| pairs of tokens | 1,860,735 |
| pair-year rows | 6,095,526 |
| person-pairs | 16,059,335 |

