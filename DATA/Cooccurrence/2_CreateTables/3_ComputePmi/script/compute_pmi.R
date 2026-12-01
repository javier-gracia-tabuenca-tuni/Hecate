#
# compute_pmi.R: for one run, computes the year-stratified PMI and SPPMI of
# every pair of tokens from the persons per pair and year, and exports the
# positive SPPMI values and the tokens for ComputeSvd.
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

STEP_NAME <- "ComputePmi"
setup_run_log(STEP_NAME, args$out)
log_environment(args)

min_pair_persons <- settings$pmi$min_pair_persons
shift_k <- settings$pmi$shift_k

pairs_table <- write_table("pairs", run)
tokens_table <- write_table("tokens", run)
pmi_table <- write_table("pmi", run)
token_info_table <- write_table("token_info", run)

#
# --- Input --------------------------------------------------------------------
#

progress("checking the input tables")
log_info("pairs: ", pairs_table, "; tokens: ", tokens_table)

#
# --- Action -------------------------------------------------------------------
#

# observed(w,c) = sum over years of persons; expected(w,c) = sum over years of m(w,y) m(c,y) / D(y), where
# m(w,y) is the row total of w in year y and D(y) the total of the year, both from all pairs. The
# unstratified expected count M(w) M(c) / D is kept for comparison.
progress("computing PMI and SPPMI")
bq_exec(glue::glue("
CREATE OR REPLACE TABLE `{pmi_table}`
CLUSTER BY token_1 AS
WITH margins AS (
  SELECT token_id, year, SUM(n_persons) AS m
  FROM (SELECT token_1 AS token_id, year, n_persons FROM `{pairs_table}`
        UNION ALL
        SELECT token_2, year, n_persons FROM `{pairs_table}`)
  GROUP BY 1, 2
),
year_totals AS (SELECT year, SUM(m) AS d FROM margins GROUP BY year),
token_totals AS (SELECT token_id, SUM(m) AS m_all FROM margins GROUP BY token_id),
total AS (SELECT SUM(d) AS d FROM year_totals),
observed AS (
  SELECT token_1, token_2, SUM(n_persons) AS n_observed
  FROM `{pairs_table}`
  GROUP BY 1, 2
  HAVING n_observed >= {min_pair_persons}
),
expected AS (
  SELECT o.token_1, o.token_2, SUM(m1.m * m2.m / y.d) AS expected
  FROM observed o
  JOIN margins m1 ON m1.token_id = o.token_1
  JOIN margins m2 ON m2.token_id = o.token_2 AND m2.year = m1.year
  JOIN year_totals y ON y.year = m1.year
  GROUP BY 1, 2
)
SELECT o.token_1, o.token_2, o.n_observed AS n_persons, e.expected,
       LN(o.n_observed / e.expected) AS pmi,
       GREATEST(LN(o.n_observed / e.expected) - LN({shift_k}), 0) AS sppmi,
       t1.m_all * t2.m_all / t.d AS expected_unstratified,
       LN(o.n_observed / (t1.m_all * t2.m_all / t.d)) AS pmi_unstratified
FROM observed o
JOIN expected e USING (token_1, token_2)
JOIN token_totals t1 ON t1.token_id = o.token_1
JOIN token_totals t2 ON t2.token_id = o.token_2
CROSS JOIN total t"), "PMI")

progress("describing the tokens")
bq_exec(glue::glue("
CREATE OR REPLACE TABLE `{token_info_table}` AS
SELECT t.token_id, c.concept_name, c.vocabulary_id, c.concept_code, c.concept_class_id, c.domain_id,
       COUNT(DISTINCT t.person_id) AS n_persons,
       MIN(EXTRACT(YEAR FROM t.date)) AS first_year, MAX(EXTRACT(YEAR FROM t.date)) AS last_year
FROM `{tokens_table}` t
LEFT JOIN `{omop_table('concept')}` c ON c.concept_id = t.token_id
GROUP BY 1, 2, 3, 4, 5, 6"), "token info")

progress("downloading the positive SPPMI values")
sppmi <- bq_get(glue::glue("
SELECT token_1, token_2, sppmi FROM `{pmi_table}` WHERE sppmi > 0"), "positive SPPMI")
tokens <- bq_get(glue::glue("SELECT * FROM `{token_info_table}` ORDER BY token_id"), "tokens")

progress("summarising PMI")
pmi_summary <- bq_get(glue::glue("
SELECT COUNT(*) AS n_pairs, COUNTIF(sppmi > 0) AS n_positive,
       APPROX_QUANTILES(pmi, 4) AS pmi_quartiles,
       AVG(pmi) AS mean_pmi, AVG(pmi_unstratified) AS mean_pmi_unstratified,
       AVG(ABS(pmi - pmi_unstratified)) AS mean_abs_difference,
       CORR(pmi, pmi_unstratified) AS correlation
FROM `{pmi_table}`"), "PMI summary")
dropped <- bq_get(glue::glue("
SELECT COUNT(*) AS n_pairs_all, COUNTIF(n < {min_pair_persons}) AS n_pairs_dropped
FROM (SELECT token_1, token_2, SUM(n_persons) AS n FROM `{pairs_table}` GROUP BY 1, 2)"), "pairs below min_pair_persons")
top_pairs <- bq_get(glue::glue("
SELECT c1.concept_code AS code_1, c1.concept_name AS name_1, c2.concept_code AS code_2, c2.concept_name AS name_2,
       p.n_persons, p.pmi, p.pmi_unstratified
FROM `{pmi_table}` p
JOIN `{token_info_table}` c1 ON c1.token_id = p.token_1
JOIN `{token_info_table}` c2 ON c2.token_id = p.token_2
WHERE p.n_persons >= 50
ORDER BY p.pmi DESC LIMIT 20"), "top pairs")

#
# --- Output -------------------------------------------------------------------
#

progress("writing the parquet files")
arrow::write_parquet(sppmi, file.path(args$out, "sppmi.parquet"))
arrow::write_parquet(tokens, file.path(args$out, "tokens.parquet"))
log_info("sppmi.parquet: ", fmt_int(nrow(sppmi)), " pairs; tokens.parquet: ", fmt_int(nrow(tokens)), " tokens")

progress("writing the summary")
q <- unlist(pmi_summary$pmi_quartiles)
short <- function(x) ifelse(nchar(x) > 40, paste0(substr(x, 1, 37), "..."), x)
write_summary(args$out, "ComputePmi", args, list(
  "Output" = c(
    paste0("- `", pmi_table, "`: per pair of tokens with at least ", min_pair_persons,
           " persons: `n_persons`, year-stratified `expected`, `pmi`, `sppmi`, and the unstratified ",
           "`expected_unstratified`, `pmi_unstratified`."),
    paste0("- `", token_info_table, "`: per token: concept, persons, first and last year."),
    "- `sppmi.parquet`: the pairs with SPPMI > 0 (`token_1`, `token_2`, `sppmi`), input to ComputeSvd.",
    "- `tokens.parquet`: the tokens (as `token_info`)."),
  "Settings" = md_table(tibble::tibble(setting = c("min_pair_persons", "shift_k"),
                                       value = c(fmt_int(min_pair_persons), fmt_dec(shift_k)))),
  "Pairs" = md_table(tibble::tibble(
    measure = c("pairs of tokens", "pairs below min_pair_persons (dropped)", "pairs kept", "pairs with SPPMI > 0",
                "tokens"),
    value = fmt_int(c(dropped$n_pairs_all, dropped$n_pairs_dropped, pmi_summary$n_pairs, pmi_summary$n_positive,
                      nrow(tokens))))),
  "PMI" = md_table(tibble::tibble(
    measure = c("minimum", "first quartile", "median", "third quartile", "maximum", "mean",
                "mean, unstratified", "mean absolute difference stratified vs unstratified",
                "correlation stratified vs unstratified"),
    value = fmt_dec(c(q, pmi_summary$mean_pmi, pmi_summary$mean_pmi_unstratified,
                      pmi_summary$mean_abs_difference, pmi_summary$correlation)))),
  "Highest PMI, pairs with at least 50 persons" = md_table(top_pairs |> transmute(
    code_1, name_1 = short(name_1), code_2, name_2 = short(name_2), persons = fmt_int(n_persons),
    pmi = fmt_dec(pmi), pmi_unstratified = fmt_dec(pmi_unstratified)))
))

progress("done")
log_info("PMI table ", pmi_table, ": ", fmt_int(pmi_summary$n_pairs), " pairs")
log_timings()
