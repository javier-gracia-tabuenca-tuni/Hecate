#
# create_cooccurrence.R: for one run (source or standard concept column),
# turns the meds table into tokens, rolling rare concepts up to a parent, and
# counts the persons with each pair of tokens less than window_days apart.
#

#
# --- Libraries ----------------------------------------------------------------
#

suppressPackageStartupMessages({
  library(dplyr)
})

#
# --- Configuration ------------------------------------------------------------
#

# The shared helpers, found from --root= (the 2_CreateTables folder).
source(file.path(sub("^--root=", "", grep("^--root=", commandArgs(TRUE), value = TRUE)), "R", "common.R"))
args <- parse_args()
run <- check_run(args$run)
settings <- read_settings(args$root)

STEP_NAME <- "CreateCooccurrence"
setup_run_log(STEP_NAME, args$out)
log_environment(args)

concept_col <- if (run == "source") "source_concept_id" else "concept_id"
min_persons <- settings$tokens$min_persons
max_levels <- settings$tokens$rollup$max_levels
min_code_length <- settings$tokens$rollup$min_parent_code_length
excluded_classes <- paste0("'", settings$tokens$rollup$excluded_parent_classes, "'", collapse = ", ")
window_days <- settings$pairs$window_days

meds_table <- write_table("meds")
events_table <- write_table("events", run)
concept_persons_table <- write_table("concept_persons", run)
token_map_table <- write_table("token_map", run)
tokens_table <- write_table("tokens", run)
pairs_table <- write_table("pairs", run)
rollup_table <- function(level) write_table(paste0("tmp_rollup_", level), run)

#
# --- Input --------------------------------------------------------------------
#

progress("reading the meds table")
log_info("meds table: ", meds_table, ", concept column: ", concept_col)
bq_exec(glue::glue("
CREATE OR REPLACE TABLE `{events_table}`
CLUSTER BY person_id AS
SELECT DISTINCT person_id, date, {concept_col} AS concept_id
FROM `{meds_table}`
WHERE {concept_col} IS NOT NULL"), "events")

bq_exec(glue::glue("
CREATE OR REPLACE TABLE `{concept_persons_table}` AS
SELECT concept_id, COUNT(DISTINCT person_id) AS n_persons
FROM `{events_table}`
GROUP BY concept_id"), "persons per concept")

#
# --- Action -------------------------------------------------------------------
#

# Roll-up, one level at a time. A concept with at least min_persons persons is its own token. Otherwise its
# node moves to one parent: for a combination code (A01.0+G01, D77*A18.8) the etiology code, else the parent
# with the fewest descendants. The parent becomes the token when its persons (with the parent or any of its
# descendants) reach min_persons; a node without an allowed parent, or still rare after max_levels, is dropped.
progress("rolling up rare concepts")
bq_exec(glue::glue("
CREATE OR REPLACE TABLE `{rollup_table(0)}` AS
SELECT concept_id, concept_id AS node_id, 0 AS level,
       IF(n_persons >= {min_persons}, concept_id, CAST(NULL AS INT64)) AS token_id,
       FALSE AS dropped
FROM `{concept_persons_table}`"), "roll-up level 0")

for (level in seq_len(max_levels)) {
  bq_exec(glue::glue("
CREATE OR REPLACE TABLE `{rollup_table(level)}` AS
WITH nodes AS (
  SELECT DISTINCT r.node_id, c.concept_code AS node_code
  FROM `{rollup_table(level - 1)}` r
  JOIN `{omop_table('concept')}` c ON c.concept_id = r.node_id
  WHERE r.token_id IS NULL AND NOT r.dropped
),
parents AS (
  SELECT n.node_id, ca.ancestor_concept_id AS parent_id, p.concept_code AS parent_code,
         CASE WHEN STRPOS(n.node_code, '+') > 0 THEN SPLIT(n.node_code, '+')[OFFSET(0)]
              WHEN STRPOS(n.node_code, '*') > 0 THEN SPLIT(n.node_code, '*')[SAFE_OFFSET(1)] END AS etiology_code
  FROM nodes n
  JOIN `{omop_table('concept_ancestor')}` ca
    ON ca.descendant_concept_id = n.node_id AND ca.min_levels_of_separation = 1
  JOIN `{omop_table('concept')}` p ON p.concept_id = ca.ancestor_concept_id
  WHERE p.concept_class_id NOT IN ({excluded_classes})
    AND LENGTH(p.concept_code) >= {min_code_length}
),
descendants AS (
  SELECT ancestor_concept_id AS parent_id, COUNT(*) AS n_descendants
  FROM `{omop_table('concept_ancestor')}`
  WHERE ancestor_concept_id IN (SELECT parent_id FROM parents)
  GROUP BY 1
),
chosen AS (
  SELECT node_id, parent_id
  FROM (
    SELECT p.node_id, p.parent_id,
           ROW_NUMBER() OVER (PARTITION BY p.node_id
                              ORDER BY IF(p.parent_code = p.etiology_code, 0, 1),
                                       COALESCE(d.n_descendants, 0), p.parent_id) AS rn
    FROM parents p LEFT JOIN descendants d USING (parent_id)
  )
  WHERE rn = 1
),
subtree AS (
  SELECT ancestor_concept_id AS parent_id, descendant_concept_id AS concept_id
  FROM `{omop_table('concept_ancestor')}`
  WHERE ancestor_concept_id IN (SELECT parent_id FROM chosen)
  UNION DISTINCT
  SELECT parent_id, parent_id FROM chosen
),
parent_persons AS (
  SELECT s.parent_id, COUNT(DISTINCT e.person_id) AS n_persons
  FROM subtree s JOIN `{events_table}` e ON e.concept_id = s.concept_id
  GROUP BY 1
)
SELECT r.concept_id,
       COALESCE(c.parent_id, r.node_id) AS node_id,
       IF(r.token_id IS NULL AND NOT r.dropped AND c.parent_id IS NOT NULL, {level}, r.level) AS level,
       CASE WHEN r.token_id IS NOT NULL THEN r.token_id
            WHEN NOT r.dropped AND pp.n_persons >= {min_persons} THEN c.parent_id END AS token_id,
       r.dropped OR (r.token_id IS NULL AND c.parent_id IS NULL) AS dropped
FROM `{rollup_table(level - 1)}` r
LEFT JOIN chosen c ON c.node_id = r.node_id AND r.token_id IS NULL AND NOT r.dropped
LEFT JOIN parent_persons pp ON pp.parent_id = c.parent_id"), paste0("roll-up level ", level))
}

bq_exec(glue::glue("
CREATE OR REPLACE TABLE `{token_map_table}` AS
SELECT r.concept_id, r.token_id, IF(r.token_id IS NULL, NULL, r.level) AS level, cp.n_persons
FROM `{rollup_table(max_levels)}` r
JOIN `{concept_persons_table}` cp USING (concept_id)"), "token map")
for (level in 0:max_levels) {
  bigrquery::bq_table_delete(do.call(bigrquery::bq_table, as.list(strsplit(rollup_table(level), ".", fixed = TRUE)[[1]])))
}

progress("creating the tokens table")
bq_exec(glue::glue("
CREATE OR REPLACE TABLE `{tokens_table}`
CLUSTER BY person_id AS
SELECT DISTINCT e.person_id, e.date, m.token_id
FROM `{events_table}` e
JOIN `{token_map_table}` m USING (concept_id)
WHERE m.token_id IS NOT NULL"), "tokens")

# Rows the pair join compares: every token against the tokens of the same person in its own and the two
# neighbouring bins of window_days days.
progress("estimating the size of the pair join")
join_size <- bq_get(glue::glue("
WITH bins AS (
  SELECT person_id, DIV(DATE_DIFF(date, DATE '1900-01-01', DAY), {window_days}) AS bin, COUNT(*) AS n
  FROM `{tokens_table}` GROUP BY 1, 2
),
shifted AS (SELECT person_id, bin + s AS bin, n FROM bins, UNNEST([-1, 0, 1]) AS s)
SELECT SUM(a.n * b.n) AS n_compared, MAX(a.n) AS max_tokens_per_bin
FROM bins a JOIN shifted b USING (person_id, bin)"), "pair join size")
log_info("pair join compares ", fmt_int(join_size$n_compared), " token pairs; at most ",
         fmt_int(join_size$max_tokens_per_bin), " tokens in one bin")

# Pairs of tokens less than window_days apart, once per person, in the first year the pair occurs for the person.
progress("counting persons per pair and year")
bq_exec(glue::glue("
CREATE OR REPLACE TABLE `{pairs_table}`
CLUSTER BY token_1 AS
WITH e AS (
  SELECT person_id, date, token_id, DIV(DATE_DIFF(date, DATE '1900-01-01', DAY), {window_days}) AS bin
  FROM `{tokens_table}`
),
y AS (SELECT person_id, date, token_id, bin + s AS bin FROM e, UNNEST([-1, 0, 1]) AS s),
person_pairs AS (
  SELECT x.person_id, x.token_id AS token_1, y.token_id AS token_2,
         MIN(EXTRACT(YEAR FROM LEAST(x.date, y.date))) AS year
  FROM e AS x
  JOIN y ON x.person_id = y.person_id AND x.bin = y.bin
  WHERE ABS(DATE_DIFF(y.date, x.date, DAY)) < {window_days}
    AND x.token_id < y.token_id
  GROUP BY x.person_id, token_1, token_2
)
SELECT token_1, token_2, year, COUNT(*) AS n_persons
FROM person_pairs
GROUP BY 1, 2, 3"), "pairs")

progress("counting tokens and pairs")
rollup_summary <- bq_get(glue::glue("
SELECT CASE WHEN token_id IS NULL THEN 'dropped' WHEN level = 0 THEN 'kept' ELSE CONCAT('rolled up ', CAST(level AS STRING), ' level(s)') END AS outcome,
       COUNT(*) AS n_concepts, SUM(n_persons) AS sum_persons
FROM `{token_map_table}` GROUP BY 1 ORDER BY 1"), "roll-up summary")
rollup_events <- bq_get(glue::glue("
SELECT CASE WHEN m.token_id IS NULL THEN 'dropped' WHEN m.level = 0 THEN 'kept' ELSE CONCAT('rolled up ', CAST(m.level AS STRING), ' level(s)') END AS outcome,
       COUNT(*) AS n_events
FROM `{events_table}` e JOIN `{token_map_table}` m USING (concept_id) GROUP BY 1 ORDER BY 1"), "events per roll-up outcome")
counts <- bq_get(glue::glue("
SELECT (SELECT COUNT(DISTINCT token_id) FROM `{tokens_table}`) AS n_tokens,
       (SELECT COUNT(*) FROM `{tokens_table}`) AS n_token_rows,
       (SELECT COUNT(DISTINCT person_id) FROM `{tokens_table}`) AS n_persons,
       (SELECT COUNT(*) FROM `{pairs_table}`) AS n_pair_years,
       (SELECT COUNT(*) FROM (SELECT DISTINCT token_1, token_2 FROM `{pairs_table}`)) AS n_pairs,
       (SELECT SUM(n_persons) FROM `{pairs_table}`) AS n_person_pairs"), "token and pair counts")

#
# --- Output -------------------------------------------------------------------
#

progress("writing the summary")
rollup_out <- rollup_summary |> left_join(rollup_events, by = "outcome")
write_summary(args$out, "CreateCooccurrence", args, list(
  "Output" = c(
    paste0("BigQuery tables, concept column `", concept_col, "`:"), "",
    paste0("- `", events_table, "`: one row per person, date and concept."),
    paste0("- `", concept_persons_table, "`: persons per concept."),
    paste0("- `", token_map_table, "`: the token of each concept (itself, a parent, or NULL when dropped) and the roll-up level."),
    paste0("- `", tokens_table, "`: one row per person, date and token."),
    paste0("- `", pairs_table, "`: persons per pair of tokens (`token_1 < token_2`) less than ", window_days,
           " days apart, by the first year the pair occurs for the person.")),
  "Settings" = md_table(tibble::tibble(
    setting = c("min_persons", "rollup.max_levels", "rollup.min_parent_code_length", "window_days"),
    value = c(fmt_int(min_persons), fmt_int(max_levels), fmt_int(min_code_length), fmt_int(window_days)))),
  "Roll-up" = md_table(rollup_out |> transmute(outcome, concepts = fmt_int(n_concepts),
                                               events = fmt_int(n_events),
                                               `% of events` = fmt_dec(100 * n_events / sum(n_events)))),
  "Tokens and pairs" = md_table(tibble::tibble(
    measure = c("tokens", "token rows (person, date, token)", "persons", "token pairs compared by the join",
                "most tokens in one person and bin", "pairs of tokens", "pair-year rows", "person-pairs"),
    value = fmt_int(c(counts$n_tokens, counts$n_token_rows, counts$n_persons, join_size$n_compared,
                      join_size$max_tokens_per_bin, counts$n_pairs, counts$n_pair_years, counts$n_person_pairs))))
))

progress("done")
log_info("pairs table ", pairs_table, ": ", fmt_int(counts$n_pairs), " pairs of tokens")
log_timings()
