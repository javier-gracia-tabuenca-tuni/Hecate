# CreateCooccurrence

Run summary written by the step. Environment `build`, run `source`, OMOP CDM `atlas-development-270609.finngen_omop_dev_5k`, written 2026-12-01 12:26.

## Output

BigQuery tables, concept column `source_concept_id`:

- `atlas-development-270609.sandbox.cooccurrence_5k_events_source`: one row per person, date and concept.
- `atlas-development-270609.sandbox.cooccurrence_5k_concept_persons_source`: persons per concept.
- `atlas-development-270609.sandbox.cooccurrence_5k_token_map_source`: the token of each concept (itself, a parent, or NULL when dropped) and the roll-up level.
- `atlas-development-270609.sandbox.cooccurrence_5k_tokens_source`: one row per person, date and token.
- `atlas-development-270609.sandbox.cooccurrence_5k_pairs_source`: persons per pair of tokens (`token_1 < token_2`) less than 30 days apart, by the first year the pair occurs for the person.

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
| dropped | 5,091 | 37,496 | 1.01 |
| kept | 3,340 | 3,614,137 | 97.26 |
| rolled up 1 level(s) | 4,590 | 59,117 | 1.59 |
| rolled up 2 level(s) | 615 | 5,060 | 0.14 |

## Tokens and pairs

| measure | value |
|---|---|
| tokens | 4,397 |
| token rows (person, date, token) | 3,678,156 |
| persons | 5,000 |
| token pairs compared by the join | 115,397,146 |
| most tokens in one person and bin | 397 |
| pairs of tokens | 2,528,950 |
| pair-year rows | 7,746,278 |
| person-pairs | 18,764,517 |

