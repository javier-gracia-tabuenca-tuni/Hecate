#
# create_meds.R: builds the meds table, one row per person, date and concept
# pair (source_concept_id, concept_id), from the OMOP CDM event tables.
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
settings <- read_settings(args$root)

STEP_NAME <- "CreateMeds"
setup_run_log(STEP_NAME, args$out)
log_environment(args)

sources <- Filter(function(s) isTRUE(s$include), settings$meds$sources)
use_atc <- isTRUE(settings$meds$use_atc_for_drugs)
meds_table <- write_table("meds")

#
# --- Input --------------------------------------------------------------------
#

progress("checking the OMOP CDM tables")
for (s in sources) log_info("source ", s$name, ": ", omop_table(s$table))

#
# --- Action -------------------------------------------------------------------
#

# One SELECT per event table: (source, person_id, date, source_concept_id, concept_id).
# A concept id 0 is written as NULL; a row is kept when either column has a concept.
source_select <- function(s) {
  if (s$name == "drug" && use_atc) {
    glue::glue("
SELECT '{s$name}' AS source, de.person_id, de.{s$date_col} AS date,
       ca.ancestor_concept_id AS source_concept_id, ca.ancestor_concept_id AS concept_id
FROM `{omop_table(s$table)}` de
JOIN `{omop_table('concept_ancestor')}` ca ON ca.descendant_concept_id = de.{s$source_concept_col}
JOIN `{omop_table('concept')}` c ON c.concept_id = ca.ancestor_concept_id
WHERE c.vocabulary_id = 'ATC' AND c.concept_class_id = 'ATC 5th'
  AND de.{s$date_col} IS NOT NULL")
  } else {
    glue::glue("
SELECT '{s$name}' AS source, person_id, {s$date_col} AS date,
       NULLIF({s$source_concept_col}, 0) AS source_concept_id,
       NULLIF({s$standard_concept_col}, 0) AS concept_id
FROM `{omop_table(s$table)}`
WHERE {s$date_col} IS NOT NULL
  AND (COALESCE({s$source_concept_col}, 0) != 0 OR COALESCE({s$standard_concept_col}, 0) != 0)")
  }
}
union_sql <- paste(vapply(sources, source_select, ""), collapse = "\nUNION ALL\n")

progress("creating the meds table")
bq_exec(glue::glue("
CREATE OR REPLACE TABLE `{meds_table}`
CLUSTER BY person_id AS
SELECT DISTINCT person_id, date, source_concept_id, concept_id
FROM ({union_sql})"), "meds table")

progress("validating the meds table")
validation <- bq_get(glue::glue("
SELECT 'no_duplicate_rows' AS check_name,
       'no duplicate (person_id, date, source_concept_id, concept_id) rows' AS check_description,
       IFNULL(SUM(n - 1), 0) AS n_violations
FROM (SELECT COUNT(*) AS n FROM `{meds_table}`
      GROUP BY person_id, date, source_concept_id, concept_id)
UNION ALL
SELECT 'a_concept_per_row', 'every row has source_concept_id or concept_id',
       COUNTIF(source_concept_id IS NULL AND concept_id IS NULL) FROM `{meds_table}`
UNION ALL
SELECT 'no_null_person_or_date', 'no NULL person_id or date',
       COUNTIF(person_id IS NULL OR date IS NULL) FROM `{meds_table}`
UNION ALL
SELECT 'date_in_plausible_range', 'date within [1900-01-01, today + 1 year]',
       COUNTIF(date < DATE '1900-01-01' OR date > DATE_ADD(CURRENT_DATE(), INTERVAL 365 DAY))
FROM `{meds_table}`"), "validation") |>
  mutate(n_violations = as.numeric(n_violations),
         status = ifelse(n_violations == 0, "PASS", "FAIL"))
for (i in seq_len(nrow(validation))) {
  log_info("check ", validation$check_name[i], ": ", validation$status[i])
}

progress("counting rows, persons and concepts")
overall <- bq_get(glue::glue("
SELECT COUNT(*) AS n_rows, COUNT(DISTINCT person_id) AS n_persons,
       COUNT(DISTINCT source_concept_id) AS n_source_concepts,
       COUNT(DISTINCT concept_id) AS n_standard_concepts,
       MIN(date) AS min_date, MAX(date) AS max_date
FROM `{meds_table}`"), "overall counts")

per_source <- bq_get(glue::glue("
SELECT source, COUNT(*) AS n_rows,
       COUNTIF(source_concept_id IS NULL) AS n_without_source,
       COUNTIF(concept_id IS NULL) AS n_without_standard
FROM ({union_sql})
GROUP BY source ORDER BY n_rows DESC"), "rows per source table")

# Mapping coverage by the vocabulary of the source concept.
per_vocabulary <- bq_get(glue::glue("
SELECT COALESCE(c.vocabulary_id, '(none)') AS vocabulary_id, COUNT(*) AS n_rows,
       COUNTIF(m.concept_id IS NULL) AS n_without_standard
FROM `{meds_table}` m
LEFT JOIN `{omop_table('concept')}` c ON c.concept_id = m.source_concept_id
GROUP BY 1 ORDER BY n_rows DESC"), "mapping coverage per vocabulary")

# Source events that map to several standard concepts (each becomes its own event in the standard run).
fan_out <- bq_get(glue::glue("
SELECT n_standard, COUNT(*) AS n_source_events
FROM (SELECT person_id, date, source_concept_id, COUNT(concept_id) AS n_standard
      FROM `{meds_table}` WHERE source_concept_id IS NOT NULL
      GROUP BY 1, 2, 3)
GROUP BY 1 ORDER BY 1"), "standard concepts per source event")

#
# --- Output -------------------------------------------------------------------
#

progress("writing the summary")
share <- function(part, total) fmt_dec(100 * part / total)
write_summary(args$out, "CreateMeds", args, list(
  "Output" = paste0("BigQuery table `", meds_table, "`: one row per `person_id`, `date`, `source_concept_id`, ",
                    "`concept_id`. Sources: ", paste(vapply(sources, `[[`, "", "name"), collapse = ", "),
                    ". `use_atc_for_drugs`: ", use_atc, "."),
  "Validation" = md_table(validation |> transmute(check_name, check_description, status,
                                                   n_violations = fmt_int(n_violations))),
  "Overall" = md_table(overall |> transmute(
    rows = fmt_int(n_rows), persons = fmt_int(n_persons), source_concepts = fmt_int(n_source_concepts),
    standard_concepts = fmt_int(n_standard_concepts), min_date = as.character(min_date),
    max_date = as.character(max_date))),
  "Rows per source table (before DISTINCT)" = md_table(per_source |> transmute(
    source, rows = fmt_int(n_rows),
    `% without source concept` = share(n_without_source, n_rows),
    `% without standard concept` = share(n_without_standard, n_rows))),
  "Mapping coverage per source vocabulary" = md_table(per_vocabulary |> transmute(
    vocabulary_id, rows = fmt_int(n_rows), `% without standard concept` = share(n_without_standard, n_rows))),
  "Standard concepts per source event" = c(
    "A source event (person, date, source concept) with more than one standard concept becomes that many events in the standard run.",
    "",
    md_table(fan_out |> transmute(standard_concepts = fmt_int(n_standard), source_events = fmt_int(n_source_events),
                                  `%` = share(n_source_events, sum(n_source_events)))))
))

progress("done")
log_info("meds table ", meds_table, ": ", fmt_int(overall$n_rows), " rows")
log_timings()
