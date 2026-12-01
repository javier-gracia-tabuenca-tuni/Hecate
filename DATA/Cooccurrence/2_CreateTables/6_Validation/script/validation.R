#
# validation.R: for one run, measures on the validation split of the known
# pairs how well the cosine of the embeddings, at the chosen d and at d95,
# and the SPPMI value itself separate known pairs from random pairs.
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

STEP_NAME <- "Validation"
setup_run_log(STEP_NAME, args$out)
log_environment(args)

n_random <- settings$dimensions$random_pairs
pmi_dir <- step_dir(args$root, "3_ComputePmi", run)
svd_dir <- step_dir(args$root, "4_ComputeSvd", run)
dims_dir <- step_dir(args$root, "5_ChooseDimensions", run)

#
# --- Input --------------------------------------------------------------------
#

progress("reading the embeddings, SPPMI values and known pairs")
embeddings <- arrow::read_parquet(file.path(svd_dir, "embeddings.parquet"))
sppmi <- arrow::read_parquet(file.path(pmi_dir, "sppmi.parquet"))
known <- arrow::read_parquet(file.path(dims_dir, "known_pairs.parquet")) |> filter(split == "validation")
chosen <- readr::read_tsv(file.path(dims_dir, "chosen_d.tsv"), show_col_types = FALSE)
V <- as.matrix(embeddings[, -1])
token_ids <- embeddings$token_id
log_info("validation pairs: ", fmt_int(nrow(known)), "; chosen d: ", fmt_int(chosen$d), "; d95: ", fmt_int(chosen$d95))

#
# --- Action -------------------------------------------------------------------
#

cosine <- function(d, i, j) {
  U <- V[, seq_len(min(d, ncol(V))), drop = FALSE]
  U <- U / pmax(sqrt(rowSums(U^2)), 1e-12)
  rowSums(U[i, , drop = FALSE] * U[j, , drop = FALSE])
}
auc <- function(known_scores, random_scores) {
  r <- rank(c(known_scores, random_scores))
  n1 <- length(known_scores)
  n2 <- length(random_scores)
  (sum(r[seq_len(n1)]) - n1 * (n1 + 1) / 2) / (n1 * n2)
}
# SPPMI of the pairs (token ids a, b), 0 when the pair has none.
sppmi_key <- paste(pmin(sppmi$token_1, sppmi$token_2), pmax(sppmi$token_1, sppmi$token_2))
sppmi_of <- function(a, b) {
  v <- sppmi$sppmi[match(paste(pmin(a, b), pmax(a, b)), sppmi_key)]
  ifelse(is.na(v), 0, v)
}

progress("drawing random pairs")
set.seed(2)
random <- tibble::tibble(i = sample.int(length(token_ids), n_random, replace = TRUE),
                         j = sample.int(length(token_ids), n_random, replace = TRUE)) |>
  filter(i != j)
known <- known |> mutate(i = match(token_1, token_ids), j = match(token_2, token_ids))

progress("scoring the validation pairs")
scores <- list(
  list(score = paste0("cosine, chosen d = ", chosen$d), f = function(i, j) cosine(chosen$d, i, j)),
  list(score = paste0("cosine, d95 = ", chosen$d95), f = function(i, j) cosine(chosen$d95, i, j)),
  list(score = "SPPMI (no embedding)", f = function(i, j) sppmi_of(token_ids[i], token_ids[j]))
)
groups <- bind_rows(
  known |> mutate(group = type),
  known |> mutate(group = paste0(type, ": ", relationship_id))
) |> distinct(group, i, j, .keep_all = TRUE)
results <- purrr::map_dfr(scores, function(s) {
  random_scores <- s$f(random$i, random$j)
  groups |> group_by(group) |> group_modify(function(g, key) {
    known_scores <- s$f(g$i, g$j)
    tibble::tibble(n_known = nrow(g), auc = auc(known_scores, random_scores),
                   snr = mean(known_scores) / mean(random_scores),
                   mean_known = mean(known_scores), mean_random = mean(random_scores))
  }) |> ungroup() |> mutate(score = s$score, .before = 1)
})

#
# --- Output -------------------------------------------------------------------
#

progress("writing the outputs")
readr::write_tsv(results |> mutate(n_known = fmt_int(n_known), across(c(auc, snr, mean_known, mean_random), fmt_dec)),
                 file.path(args$out, "validation.tsv"), na = "")
write_summary(args$out, "Validation", args, list(
  "Output" = paste0("- `validation.tsv`: per score and group of validation pairs: number of pairs, AUC against ",
                    "random pairs, SNR (mean score of known pairs / mean score of random pairs) and both means."),
  "Scores" = c(
    paste0("Validation pairs: the known pairs of ChooseDimensions not used to choose d. Random pairs: ",
           fmt_int(nrow(random)), "."), "",
    md_table(results |> transmute(score, group, pairs = fmt_int(n_known), auc = fmt_dec(auc), snr = fmt_dec(snr))))
))

progress("done")
main <- results |> filter(score == scores[[1]]$score, group == settings$dimensions$select_by)
if (nrow(main) == 1) log_info("AUC of the ", main$group, " validation pairs at the chosen d: ", fmt_dec(main$auc))
log_timings()
