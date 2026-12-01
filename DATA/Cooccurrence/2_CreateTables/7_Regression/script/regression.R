#
# regression.R: for one run, the KESER regression. For each target token, the
# target's vector is regressed on its nearest tokens' vectors with a
# non-negative LASSO; the penalty is chosen by BIC, and the tokens with a
# positive coefficient are the target's related tokens.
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

STEP_NAME <- "Regression"
setup_run_log(STEP_NAME, args$out)
log_environment(args)

reg <- settings$regression
related_table <- write_table("related", run)
pmi_dir <- step_dir(args$root, "3_ComputePmi", run)
svd_dir <- step_dir(args$root, "4_ComputeSvd", run)
dims_dir <- step_dir(args$root, "5_ChooseDimensions", run)

#
# --- Input --------------------------------------------------------------------
#

progress("reading the embeddings and tokens")
embeddings <- arrow::read_parquet(file.path(svd_dir, "embeddings.parquet"))
tokens <- arrow::read_parquet(file.path(pmi_dir, "tokens.parquet"))
chosen <- readr::read_tsv(file.path(dims_dir, "chosen_d.tsv"), show_col_types = FALSE)
d <- min(chosen$d, ncol(embeddings) - 1)
V <- as.matrix(embeddings[, 1 + seq_len(d)])
V <- V / pmax(sqrt(rowSums(V^2)), 1e-12)
rownames(V) <- as.character(embeddings$token_id)
log_info("embeddings: ", fmt_int(nrow(V)), " tokens; d = ", fmt_int(d))

#
# --- Action -------------------------------------------------------------------
#

# The tokens the regression selects for one target (a row name of V): tibble(token_id, coef), largest first.
keser_select <- function(V, target) {
  y <- V[target, ]
  cos <- drop(V %*% y)
  others <- which(rownames(V) != target)
  keep <- others[utils::head(order(cos[others], decreasing = TRUE), reg$candidates)]
  X <- t(V[keep, , drop = FALSE])
  n <- length(y)
  lambda_max <- max(drop(crossprod(X, y))) / n
  empty <- tibble::tibble(token_id = numeric(), coef = numeric(), cosine = numeric())
  if (!is.finite(lambda_max) || lambda_max <= 0) return(empty)
  lambdas <- lambda_max * exp(seq(0, log(0.01), length.out = reg$n_lambdas))
  # Non-negative LASSO, ||y - X b||^2 / (2n) + lambda * sum(b) with b >= 0, without intercept or standardisation.
  fit <- glmnet::glmnet(X, y, lower.limits = 0, intercept = FALSE, standardize = FALSE, lambda = lambdas)
  B <- as.matrix(fit$beta)
  df <- colSums(B > 0)
  rss <- colSums((y - X %*% B)^2)
  bic <- n * log(pmax(rss, 1e-12) / n) + df * log(n)
  bic[df == 0 | df > reg$max_selected] <- Inf
  if (all(!is.finite(bic))) return(empty)
  b <- B[, which.min(bic)]
  sel <- which(b > 0)
  tibble::tibble(token_id = as.numeric(rownames(V)[keep][sel]), coef = b[sel], cosine = cos[keep][sel]) |>
    arrange(desc(coef))
}

progress("selecting the targets")
targets <- tokens |> filter(token_id %in% embeddings$token_id) |>
  arrange(desc(n_persons)) |> head(reg$n_targets)
log_info("targets: the ", fmt_int(nrow(targets)), " tokens with the most persons")

progress("running the regression")
related <- purrr::map_dfr(seq_len(nrow(targets)), function(t) {
  keser_select(V, as.character(targets$token_id[t])) |>
    mutate(target_id = targets$token_id[t], rank = row_number(), .before = 1)
})
log_info("selected ", fmt_int(nrow(related)), " related tokens for ", fmt_int(n_distinct(related$target_id)),
         " targets")

#
# --- Output -------------------------------------------------------------------
#

progress("writing the outputs")
names_of <- tokens |> select(token_id, concept_code, concept_name, vocabulary_id)
related_out <- related |>
  left_join(names_of |> rename_with(~ paste0("target_", .x)), by = c("target_id" = "target_token_id")) |>
  left_join(names_of, by = "token_id")
arrow::write_parquet(related_out, file.path(args$out, "related.parquet"))
bq_put(related_out, related_table, "related tokens")

per_target <- related_out |> count(target_id, target_concept_code, target_concept_name, name = "n_selected")
per_target <- targets |> select(token_id, concept_code, concept_name, n_persons) |>
  left_join(per_target |> select(target_id, n_selected), by = c("token_id" = "target_id")) |>
  mutate(n_selected = coalesce(n_selected, 0L))
short <- function(x) ifelse(nchar(x) > 40, paste0(substr(x, 1, 37), "..."), x)
examples <- related_out |> filter(target_id %in% head(targets$token_id, 5), rank <= 5)
write_summary(args$out, "Regression", args, list(
  "Output" = c(
    paste0("- `", related_table, "`, `related.parquet`: per target token, the selected related tokens with their ",
           "rank, coefficient and cosine to the target, and the concept codes and names of both.")),
  "Settings" = md_table(tibble::tibble(
    setting = c("d (from ChooseDimensions)", "n_targets", "candidates", "max_selected", "n_lambdas"),
    value = fmt_int(c(d, reg$n_targets, reg$candidates, reg$max_selected, reg$n_lambdas)))),
  "Selected tokens per target" = md_table(tibble::tibble(
    measure = c("targets", "targets with at least one selected token", "selected tokens, mean per target",
                "selected tokens, maximum per target"),
    value = c(fmt_int(nrow(per_target)), fmt_int(sum(per_target$n_selected > 0)),
              fmt_dec(mean(per_target$n_selected)), fmt_int(max(per_target$n_selected))))),
  "Examples: the first 5 selected tokens of the 5 most frequent targets" = md_table(examples |> transmute(
    target = paste(target_concept_code, short(target_concept_name)), rank = fmt_int(rank),
    selected = paste(concept_code, short(concept_name)), coef = fmt_dec(coef), cosine = fmt_dec(cosine)))
))

progress("done")
log_timings()
