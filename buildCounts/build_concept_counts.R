library(FinnGenUtilsR)
library(dplyr)
library(jsonlite)

message("Connecting to FinnGen BigQuery (build)...")
fgbq <- get_fg_bq_tables(environment = "build", tablesGroup = "cdm")

# Helper: rename concept column → concept_id, count rows, collect
count_concept_col <- function(tbl, concept_col) {
  tbl |>
    select(concept_id = {{ concept_col }}) |>
    filter(!is.na(concept_id), concept_id != 0L) |>
    summarise(n = n(), .by = concept_id) |>
    collect()
}

# --- 1. Main clinical concept counts (precomputed) ---
message("\nPulling clinical concept counts...")
counts_clinical <- fgbq$tbl$cdm_results_co2_ehrbrowser_counts |>
  select(concept_id, n = record_counts) |>
  filter(!is.na(concept_id), n > 0) |>
  collect()
message(sprintf("  %d concepts", nrow(counts_clinical)))

# --- 2. Sex counts: n persons per gender_concept_id ---
message("\nPulling sex counts (cdm_person.gender_concept_id)...")
counts_sex <- fgbq$tbl$cdm_person |>
  count_concept_col(gender_concept_id)
message(sprintf("  %d concepts", nrow(counts_sex)))

# --- 3. Visit counts: n rows per visit_concept_id and visit_source_concept_id ---
message("\nPulling visit counts (cdm_visit_occurrence)...")
counts_visit <- fgbq$tbl$cdm_visit_occurrence |>
  count_concept_col(visit_concept_id)
counts_visit_source <- fgbq$tbl$cdm_visit_occurrence |>
  count_concept_col(visit_source_concept_id)
message(sprintf("  %d + %d concepts", nrow(counts_visit), nrow(counts_visit_source)))

# --- 4. Provider counts: n providers per specialty_concept_id ---
message("\nPulling provider counts (cdm_provider.specialty_concept_id)...")
counts_provider <- fgbq$tbl$cdm_provider |>
  count_concept_col(specialty_concept_id)
message(sprintf("  %d concepts", nrow(counts_provider)))

# --- Combine: max across sources (avoids double-counting overlapping concepts) ---
message("\nCombining all counts...")
combined <- list(counts_clinical, counts_sex, counts_visit, counts_visit_source, counts_provider) |>
  bind_rows() |>
  summarise(n = max(n, na.rm = TRUE), .by = concept_id) |>
  arrange(concept_id)

stopifnot("Duplicate concept_ids detected" = !anyDuplicated(combined$concept_id))
message(sprintf("Total concepts: %d", nrow(combined)))

# Output: {"concept_id": count, ...}
combined$n |>
  setNames(as.character(combined$concept_id)) |>
  as.list() |>
  toJSON(auto_unbox = TRUE, pretty = FALSE) |>
  writeLines("./api/ConceptRecordCounts.json")

message("Written to ./api/ConceptRecordCounts.json")
