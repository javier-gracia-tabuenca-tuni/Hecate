#
# compute_svd.R: for one run, reduces the SPPMI matrix to max_dims dimensions
# by a truncated singular value decomposition; each token's vector is U times
# the singular values to the power svd.power.
#

#
# --- Libraries ----------------------------------------------------------------
#

suppressPackageStartupMessages({
  library(dplyr)
  library(Matrix)
})

#
# --- Configuration ------------------------------------------------------------
#

# The shared helpers, found from --root= (the 2_CreateTables folder).
source(file.path(sub("^--root=", "", grep("^--root=", commandArgs(TRUE), value = TRUE)), "R", "common.R"))
args <- parse_args()
run <- check_run(args$run)
settings <- read_settings(args$root)

STEP_NAME <- "ComputeSvd"
setup_run_log(STEP_NAME, args$out)
log_environment(args)

max_dims <- settings$svd$max_dims
power <- settings$svd$power
pmi_dir <- step_dir(args$root, "3_ComputePmi", run)

#
# --- Input --------------------------------------------------------------------
#

progress("reading the SPPMI values")
sppmi <- arrow::read_parquet(file.path(pmi_dir, "sppmi.parquet"))
tokens <- arrow::read_parquet(file.path(pmi_dir, "tokens.parquet"))
log_info("sppmi.parquet: ", fmt_int(nrow(sppmi)), " pairs; tokens.parquet: ", fmt_int(nrow(tokens)), " tokens")

#
# --- Action -------------------------------------------------------------------
#

progress("building the sparse SPPMI matrix")
ids <- sort(unique(c(sppmi$token_1, sppmi$token_2)))
i <- match(sppmi$token_1, ids)
j <- match(sppmi$token_2, ids)
M <- Matrix::sparseMatrix(i = c(i, j), j = c(j, i), x = c(sppmi$sppmi, sppmi$sppmi),
                          dims = c(length(ids), length(ids)))
frobenius2 <- sum(M@x^2)
k <- min(max_dims, length(ids) - 2)
log_info("matrix: ", fmt_int(length(ids)), " tokens, ", fmt_int(length(M@x)), " non-zero values; computing ",
         fmt_int(k), " singular vectors")

# Truncated SVD: dense for a small matrix, otherwise randomized (Halko, Martinsson & Tropp 2011) with sparse
# products only. Both return the singular values of the symmetric matrix, i.e. the absolute eigenvalues.
randomized_svd <- function(M, k, oversample = 20, iterations = 4) {
  set.seed(1)
  orth <- function(Y) qr.Q(qr(as.matrix(Y)))
  Q <- orth(M %*% matrix(stats::rnorm(ncol(M) * (k + oversample)), ncol(M)))
  for (it in seq_len(iterations)) Q <- orth(M %*% orth(Matrix::crossprod(M, Q)))
  s <- svd(as.matrix(Matrix::crossprod(Q, M)), nu = k, nv = 0)
  list(u = as.matrix(Q %*% s$u), d = s$d[seq_len(k)])
}

progress("computing the truncated SVD")
if (length(ids) <= 2000) {
  log_info("dense SVD")
  full <- svd(as.matrix(M), nu = k, nv = 0)
  s <- list(u = full$u, d = full$d[seq_len(k)])
} else {
  log_info("randomized SVD")
  s <- randomized_svd(M, k)
}
V <- s$u %*% diag(s$d^power)
explained <- cumsum(s$d^2) / frobenius2
d95 <- which(explained >= 0.95)[1]
log_info("first ", fmt_int(k), " singular values explain ", fmt_dec(100 * tail(explained, 1)),
         "% of the squared Frobenius norm; d95: ", ifelse(is.na(d95), "not reached", fmt_int(d95)))

#
# --- Output -------------------------------------------------------------------
#

progress("writing the embeddings")
embeddings <- tibble::as_tibble(V, .name_repair = ~ paste0("d", seq_along(.x))) |>
  mutate(token_id = ids, .before = 1)
arrow::write_parquet(embeddings, file.path(args$out, "embeddings.parquet"))
singular_values <- tibble::tibble(dim = seq_len(k), singular_value = s$d, cumulative_share = explained)
arrow::write_parquet(singular_values, file.path(args$out, "singular_values.parquet"))
readr::write_tsv(singular_values |> mutate(singular_value = fmt_dec(singular_value),
                                           cumulative_share = fmt_dec(cumulative_share)),
                 file.path(args$out, "singular_values.tsv"), na = "")

progress("writing the summary")
at <- c(10, 25, 50, 100, 200, 300, 500, 750, 1000)
at <- at[at <= k]
write_summary(args$out, "ComputeSvd", args, list(
  "Output" = c(
    "- `embeddings.parquet`: one row per token: `token_id` and its vector `d1` ... `d<k>`, input to ChooseDimensions.",
    paste0("- `singular_values.parquet`, `singular_values.tsv`: per dimension, the singular value and the cumulative ",
           "share of the squared Frobenius norm (the parquet at full precision).")),
  "Settings" = md_table(tibble::tibble(setting = c("max_dims", "power"), value = c(fmt_int(max_dims), fmt_dec(power)))),
  "Matrix" = md_table(tibble::tibble(
    measure = c("tokens in the matrix", "tokens without a positive SPPMI (no vector)", "non-zero values",
                "singular vectors computed (k)", "d95 (95% of the squared Frobenius norm)"),
    value = c(fmt_int(length(ids)), fmt_int(nrow(tokens) - length(ids)), fmt_int(length(M@x)), fmt_int(k),
              ifelse(is.na(d95), paste0("not reached within ", k), fmt_int(d95))))),
  "Cumulative share explained" = md_table(tibble::tibble(dimensions = fmt_int(at),
                                                         `share explained` = fmt_dec(explained[at])))
))

progress("done")
log_info("embeddings: ", fmt_int(nrow(embeddings)), " tokens x ", fmt_int(k), " dimensions")
log_timings()
