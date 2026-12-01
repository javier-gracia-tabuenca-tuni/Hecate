library(FinnGenUtilsR)
library(dplyr)
library(jsonlite)

# Run from the repo root and keep the log:
#   Rscript DATA/Counts/build_counts/build_concept_counts.R 2>&1 | tee DATA/Counts/record_counts/log.txt
out_dir <- "DATA/Counts/record_counts"

min_count_threshold <- 5  # Filter out concepts with counts <= this value
save_tsv <- TRUE          # Also write TSV output when TRUE

message("Connecting to FinnGen BigQuery (build)...")
fgbq <- get_fg_bq_tables(environment = "build", tablesGroup = "cdm")

# Helper: rename concept column → concept_id, count rows and unique patients, collect
count_concept_col <- function(tbl, concept_col, person_col = person_id) {
  tbl |>
    select(concept_id = {{ concept_col }}, person_id = {{ person_col }}) |>
    filter(!is.na(concept_id), concept_id != 0L) |>
    summarise(
      n = n(),
      n_patients = n_distinct(person_id),
      .by = concept_id
    ) |>
    collect()
}

# --- 1. Main clinical concept counts (precomputed, person-level) ---
message("\nPulling clinical concept counts...")
counts_clinical <- fgbq$tbl$cdm_results_co2_codewas_counts |>
  filter(n_descendants==1) |> 
  filter(!is.na(concept_id), concept_id != 0L) |>
  summarise(
    n = sum(n_records, na.rm = TRUE),
    n_patients = n_distinct(person_id),
    .by = concept_id
  ) |>
  filter(n > 0) |>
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

# --- 4. Provider counts: n visits + n patients per specialty_concept_id ---
message("\nPulling provider counts (cdm_provider.specialty_concept_id via visits)...")
counts_provider <- fgbq$tbl$cdm_visit_occurrence |>
  inner_join(
    fgbq$tbl$cdm_provider |> select(provider_id, concept_id = specialty_concept_id),
    by = "provider_id"
  ) |>
  filter(!is.na(concept_id), concept_id != 0L) |>
  summarise(
    n = n(),
    n_patients = n_distinct(person_id),
    .by = concept_id
  ) |>
  collect()
message(sprintf("  %d concepts", nrow(counts_provider)))

# --- Combine: max across sources (avoids double-counting overlapping concepts) ---
message("\nCombining all counts...")
combined <- list(counts_clinical, counts_sex, counts_visit, counts_visit_source, counts_provider) |>
  bind_rows() |>
  summarise(
    n = max(n, na.rm = TRUE),
    n_patients = max(n_patients, na.rm = TRUE),
    .by = concept_id
  ) |>
  arrange(concept_id)

stopifnot("Duplicate concept_ids detected" = !anyDuplicated(combined$concept_id))
message(sprintf("Total concepts before filtering: %d", nrow(combined)))

# Filter out concepts with counts <= min_count_threshold
filtered_combined <- combined |>
  filter(n > min_count_threshold)
message(sprintf("Total concepts after filtering (n > %d): %d", min_count_threshold, nrow(filtered_combined)))

# Output: {"concept_id": {"n": count, "n_patients": patient_count}, ...}
output_list <- setNames(
  lapply(seq_len(nrow(filtered_combined)), function(i) {
    list(n = filtered_combined$n[i], n_patients = filtered_combined$n_patients[i])
  }),
  as.character(filtered_combined$concept_id)
)
toJSON(output_list, auto_unbox = TRUE, pretty = FALSE) |>
  writeLines(file.path(out_dir, "ConceptRecordCounts.json"))

if (isTRUE(save_tsv)) {
  write.table(
    filtered_combined,
    file = file.path(out_dir, "ConceptRecordCounts.tsv"),
    sep = "\t",
    row.names = FALSE,
    quote = FALSE
  )
  message("Written to ", file.path(out_dir, "ConceptRecordCounts.tsv"))
}

message("Written to ", file.path(out_dir, "ConceptRecordCounts.json"))
