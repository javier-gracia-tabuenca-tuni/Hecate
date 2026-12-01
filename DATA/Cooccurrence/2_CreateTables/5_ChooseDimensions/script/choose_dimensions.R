#
# choose_dimensions.R: for one run, builds the known pairs of tokens from PHOEBE
# (concept_recommended), splits them into tuning and validation pairs, and
# picks the number of dimensions d whose cosine best separates the tuning
# pairs from random pairs.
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

STEP_NAME <- "ChooseDimensions"
setup_run_log(STEP_NAME, args$out)
log_environment(args)

dims <- settings$dimensions
related <- settings$known_pairs$related_phoebe
similar <- settings$known_pairs$similar_phoebe
sql_list <- function(x) paste0("'", x, "'", collapse = ", ")

pmi_table <- write_table("pmi", run)
known_pairs_table <- write_table("known_pairs", run)
concept_recommended <- env_var("TABLE_CONCEPT_RECOMMENDED")
svd_dir <- step_dir(args$root, "4_ComputeSvd", run)

#
# --- Input --------------------------------------------------------------------
#

progress("reading the embeddings")
embeddings <- arrow::read_parquet(file.path(svd_dir, "embeddings.parquet"))
singular_values <- arrow::read_parquet(file.path(svd_dir, "singular_values.parquet"))
V <- as.matrix(embeddings[, -1])
token_ids <- embeddings$token_id
log_info("embeddings: ", fmt_int(nrow(V)), " tokens x ", fmt_int(ncol(V)), " dimensions")

#
# --- Action -------------------------------------------------------------------
#

# Known pairs: two tokens whose concepts, or the standard concepts they map to, are a PHOEBE pair. Each pair
# goes to the tuning split (ChooseDimensions) or the validation split (Validation) by a hash of the pair.
progress("building the known pairs")
bq_exec(glue::glue("
CREATE OR REPLACE TABLE `{known_pairs_table}` AS
WITH tokens AS (
  SELECT token_1 AS token_id FROM `{pmi_table}` WHERE sppmi > 0
  UNION DISTINCT
  SELECT token_2 FROM `{pmi_table}` WHERE sppmi > 0
),
token_standard AS (
  SELECT t.token_id, cr.concept_id_2 AS standard_id
  FROM tokens t
  JOIN `{omop_table('concept_relationship')}` cr
    ON cr.concept_id_1 = t.token_id AND cr.relationship_id = 'Maps to'
  UNION DISTINCT
  SELECT token_id, token_id FROM tokens
),
recommended AS (
  SELECT concept_id_1, concept_id_2, relationship_id,
         IF(relationship_id IN ({sql_list(related)}), 'related', 'similar') AS type
  FROM `{concept_recommended}`
  WHERE relationship_id IN ({sql_list(c(related, similar))})
),
pairs AS (
  SELECT LEAST(a.token_id, b.token_id) AS token_1, GREATEST(a.token_id, b.token_id) AS token_2,
         r.type, MIN(r.relationship_id) AS relationship_id
  FROM recommended r
  JOIN token_standard a ON a.standard_id = r.concept_id_1
  JOIN token_standard b ON b.standard_id = r.concept_id_2
  WHERE a.token_id != b.token_id
  GROUP BY 1, 2, 3
)
SELECT token_1, token_2, type, relationship_id,
       IF(MOD(ABS(FARM_FINGERPRINT(CONCAT(CAST(token_1 AS STRING), '-', CAST(token_2 AS STRING)))), 1000)
          < {round(1000 * dims$tuning_share)}, 'tuning', 'validation') AS split
FROM pairs
QUALIFY ROW_NUMBER() OVER (PARTITION BY type
                           ORDER BY FARM_FINGERPRINT(CONCAT(CAST(token_1 AS STRING), '-', CAST(token_2 AS STRING))))
        <= {dims$max_known_pairs}"), "known pairs")
known <- bq_get(glue::glue("SELECT * FROM `{known_pairs_table}`"), "known pairs")
known <- known |> filter(token_1 %in% token_ids, token_2 %in% token_ids)

progress("drawing random pairs")
set.seed(1)
random <- tibble::tibble(i = sample.int(length(token_ids), dims$random_pairs, replace = TRUE),
                         j = sample.int(length(token_ids), dims$random_pairs, replace = TRUE)) |>
  filter(i != j)
log_info("random pairs: ", fmt_int(nrow(random)))

# Cosine of the pairs (index vectors i, j) on the first d dimensions.
cosine <- function(d, i, j) {
  U <- V[, seq_len(d), drop = FALSE]
  U <- U / pmax(sqrt(rowSums(U^2)), 1e-12)
  rowSums(U[i, , drop = FALSE] * U[j, , drop = FALSE])
}
# AUC: the probability that a known pair has a higher cosine than a random pair.
auc <- function(known_scores, random_scores) {
  r <- rank(c(known_scores, random_scores))
  n1 <- length(known_scores)
  n2 <- length(random_scores)
  (sum(r[seq_len(n1)]) - n1 * (n1 + 1) / 2) / (n1 * n2)
}

progress("comparing the candidate dimensions")
candidates <- sort(unique(dims$candidates[dims$candidates <= ncol(V)]))
tuning <- known |> filter(split == "tuning") |>
  mutate(i = match(token_1, token_ids), j = match(token_2, token_ids))
results <- purrr::map_dfr(candidates, function(d) {
  random_cos <- cosine(d, random$i, random$j)
  purrr::map_dfr(c("related", "similar"), function(tp) {
    kp <- tuning |> filter(type == tp)
    if (nrow(kp) == 0) return(tibble::tibble(d = d, type = tp, n_known = 0, auc = NA_real_, snr = NA_real_))
    known_cos <- cosine(d, kp$i, kp$j)
    tibble::tibble(d = d, type = tp, n_known = nrow(kp), auc = auc(known_cos, random_cos),
                   snr = mean(known_cos) / mean(random_cos))
  })
})

d95 <- singular_values$dim[which(singular_values$cumulative_share >= 0.95)[1]]
if (is.na(d95)) d95 <- ncol(V)
by_type <- results |> filter(type == dims$select_by, !is.na(auc))
if (nrow(by_type) > 0) {
  chosen <- by_type |> slice_max(auc, n = 1, with_ties = FALSE)
  chosen_d <- chosen$d
  rule <- paste0("highest AUC of the ", dims$select_by, " tuning pairs")
} else {
  chosen_d <- d95
  rule <- paste0("d95 (no ", dims$select_by, " tuning pairs)")
  log_warn("no ", dims$select_by, " tuning pairs: d set to d95")
}
log_info("chosen d: ", fmt_int(chosen_d), " (", rule, ")")

#
# --- Output -------------------------------------------------------------------
#

progress("writing the outputs")
arrow::write_parquet(known, file.path(args$out, "known_pairs.parquet"))
readr::write_tsv(results |> mutate(n_known = fmt_int(n_known), auc = fmt_dec(auc), snr = fmt_dec(snr)),
                 file.path(args$out, "dimensions.tsv"), na = "")
readr::write_tsv(tibble::tibble(d = chosen_d, d95 = d95, rule = rule), file.path(args$out, "chosen_d.tsv"), na = "")

known_counts <- known |> count(type, relationship_id, split) |> arrange(type, relationship_id, split)
write_summary(args$out, "ChooseDimensions", args, list(
  "Output" = c(
    paste0("- `", known_pairs_table, "`: the known pairs of tokens with their PHOEBE `relationship_id`, type and split."),
    "- `known_pairs.parquet`: the same, restricted to tokens with a vector; input to Validation.",
    "- `dimensions.tsv`: per candidate d and type: number of tuning pairs, AUC and SNR.",
    "- `chosen_d.tsv`: the chosen d, d95 and the rule used; input to Validation and Regression."),
  "Settings" = md_table(tibble::tibble(
    setting = c("candidates", "select_by", "tuning_share", "random_pairs", "max_known_pairs", "related_phoebe",
                "similar_phoebe"),
    value = c(paste(dims$candidates, collapse = ", "), dims$select_by, fmt_dec(dims$tuning_share),
              fmt_int(dims$random_pairs), fmt_int(dims$max_known_pairs), paste(related, collapse = ", "),
              paste(similar, collapse = ", ")))),
  "Known pairs" = md_table(known_counts |> transmute(type, relationship_id, split, pairs = fmt_int(n))),
  "Candidate dimensions (tuning pairs)" = md_table(results |> transmute(
    d = fmt_int(d), type, tuning_pairs = fmt_int(n_known), auc = fmt_dec(auc), snr = fmt_dec(snr))),
  "Chosen d" = md_table(tibble::tibble(d = fmt_int(chosen_d), d95 = fmt_int(d95), rule = rule))
))

progress("done")
log_info("chosen d ", fmt_int(chosen_d))
log_timings()
