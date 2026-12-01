#!/usr/bin/env Rscript
#
# build_keser_embeddings.R: a vector for every medical concept, learnt from
# which concepts occur together in the registers, as in the first steps of
# KESER (Hong et al. 2021, npj Digital Medicine 4:151,
# doi:10.1038/s41746-021-00519-z):
#
#   1. co-occurrence  for every pair of concepts, the number of times a
#                     person has both within the same WINDOW days
#   2. SPPMI          the counts as shifted positive pointwise mutual
#                     information: how much more often the pair occurs
#                     together than their frequencies alone would give
#   3. SVD            the SPPMI matrix reduced to DIMS dimensions
#
# Unlike the name embeddings of build_concept_embeddings.R, these know that
# concepts with unrelated names go together (a diagnosis and the procedures
# that treat it). KESER's last step, a sparse regression that picks each
# concept's few related concepts, is left out: the app needs the vectors only.
#
#   Rscript scripts/build_keser_embeddings.R --env=sandbox [--dims=256]
#           [--window=30] [--min_persons=50] [--min_pair=10] [--shift=1]
#           [--sample=1] [--project=...] [--out=FILE]
#
# --env=dev uses the atlas-development tables, whose data is synthetic: the
# result shows the script works, not what the concepts' neighbours are. The
# real vectors have to be made in the Sandbox (--env=sandbox, the tables the
# app's SANDBOX_DOCKER uses). They are made from aggregated person data, so
# unlike the name embeddings they stay in the Sandbox: copy the file to the
# app's cache directory there.
#
# The events are diagnoses, procedures, cancers, KELA rights, causes of
# death and drug purchases (the drug events table, as the app reads it),
# without lab results and the routine codes the similarity leaves out
# (similarity_kept() in app/similarity.R). The similarity itself leaves the
# drug purchases out too; here they are context: a diagnosis and the drugs
# that treat it occur together, and so two diagnoses treated with the same
# drugs end up close. Each event's concept is the one the app gives it
# (event_concepts()): the finer code5 concept (for drugs the 7-character
# ATC), or code3 (the 3-character ATC) when there is none. A concept fewer
# than --min_persons persons have is counted as its code3 parent instead,
# and a pair of concepts fewer than --min_pair persons have is left out.
# Simplification: the windows are fixed WINDOW-day bins of the calendar, not
# a window around each event; KESER found the window size matters little.
#
# The output has the format of build_concept_embeddings.R, so the app reads
# it as one more model ("keser", the file concept_embeddings-keser-256.rds):
#   id, vocabulary, name, q (signed bytes), meta
# plus rows for the rare concepts, with their parent's vector, and for the
# code3 parents counted only through their children, with the children's
# person-weighted mean.
#
# --sample=0.1 uses a tenth of the persons, for a quick try.
# Needs bigrquery, Matrix, SqlRender and FinnGenUtilsR, all in the app's
# image, which has this script as /opt/lifetrack/scripts/; in the Sandbox:
#   docker exec <container> Rscript /opt/lifetrack/scripts/build_keser_embeddings.R --env=sandbox
# (docker exec starts in /root, the app's directory, so R finds the app's
# packages, and the container has the app's BUCKET_SANDBOX_IVM)
# writes /root/.lifetrack_cache/concept_embeddings-keser-256.rds, where the
# app finds it. `make build` never copies KESER files into an image.

suppressMessages(library(dplyr))

# Co-occurrence counts as a symmetric sparse matrix: pairs has columns c1,
# c2 (concept ids, c1 != c2, each unordered pair once) and n.
cooccurrence_matrix <- function(pairs){
  ids <- sort(unique(c(pairs$c1, pairs$c2)))
  i <- match(pairs$c1, ids)
  j <- match(pairs$c2, ids)
  Matrix::sparseMatrix(i = c(i, j), j = c(j, i), x = as.numeric(c(pairs$n, pairs$n)),
                       dims = c(length(ids), length(ids)), dimnames = list(ids, ids))
}

# SPPMI(w, c) = max(0, log(C(w,c) * D / (C(w) * C(c))) - log(shift)),
# C(w) the row sums, D the sum of all counts. Zeros stay zeros (sparse).
sppmi <- function(C, shift = 1){
  C <- methods::as(C, "TsparseMatrix")
  marg <- Matrix::rowSums(C)
  D <- sum(C@x)
  pmi <- log(C@x * D / (marg[C@i + 1] * marg[C@j + 1])) - log(shift)
  keep <- pmi > 0
  Matrix::sparseMatrix(i = C@i[keep] + 1, j = C@j[keep] + 1, x = pmi[keep],
                       dims = dim(C), dimnames = dimnames(C))
}

# The SVD of the (symmetric) SPPMI matrix to `dims` dimensions: U times the
# singular values to the power `power` (0.5, as Levy & Goldberg's symmetric
# SVD; KESER uses 1). Base svd for small matrices; for large ones a
# randomized SVD (Halko, Martinsson & Tropp 2011) with sparse products only,
# so that the image needs no package for it.
svd_embeddings <- function(M, dims, power = 0.5){
  dims <- min(dims, nrow(M) - 1)
  s <- if(nrow(M) > 2000) randomized_svd(M, dims) else {
    full <- svd(as.matrix(M), nu = dims, nv = 0)
    list(u = full$u, d = full$d[seq_len(dims)])
  }
  V <- s$u %*% diag(s$d^power, dims)
  rownames(V) <- rownames(M)
  V
}

randomized_svd <- function(M, k, oversample = 20, iterations = 4){
  set.seed(1)
  orth <- function(Y) qr.Q(qr(as.matrix(Y)))
  Q <- orth(M %*% matrix(stats::rnorm(ncol(M) * (k + oversample)), ncol(M)))
  for(i in seq_len(iterations)) Q <- orth(M %*% orth(Matrix::crossprod(M, Q)))
  s <- svd(as.matrix(Matrix::crossprod(Q, M)), nu = k, nv = 0)
  list(u = Q %*% s$u, d = s$d[seq_len(k)])
}

# Rows for the concepts without their own vector: a rare concept gets its
# parent's vector; a parent with no vector of its own the mean of its
# children's, weighted by their persons. hierarchy: c5, c3, n (persons with
# c5). Returns the vectors to add, ids as row names.
fill_hierarchy <- function(V, hierarchy){
  h <- hierarchy |> filter(!is.na(c5), nzchar(c5), !is.na(c3), nzchar(c3), c5 != c3)
  kids <- h |> filter(c5 %in% rownames(V), !(c3 %in% rownames(V)))
  parents <- if(nrow(kids) == 0) NULL else {
    groups <- split(kids, kids$c3)
    P <- t(vapply(groups, function(g) colSums(V[g$c5, , drop = FALSE] * g$n), numeric(ncol(V))))
    if(ncol(V) == 1) P <- t(P)
    rownames(P) <- names(groups)
    P
  }
  have <- rbind(V, parents)
  rare <- h |> filter(!(c5 %in% rownames(have)), c3 %in% rownames(have)) |> distinct(c5, .keep_all = TRUE)
  R <- have[rare$c3, , drop = FALSE]
  rownames(R) <- rare$c5
  rbind(parents, R)
}

# Vectors to length 1, stored as signed bytes (as build_concept_embeddings.R)
quantise <- function(m){
  m <- m / sqrt(rowSums(m^2))
  m[!is.finite(m)] <- 0
  q <- round(m * 127)
  matrix(as.raw(ifelse(q < 0, q + 256, q)), nrow(m))
}

# The SQL ---------------------------------------------------------------------

# The events, one row per person, day and concept, with both concept levels
# (c5 may be empty). The drug events get an INDEX of their own, so that
# their two concept levels can be joined like the others'. The exclusions
# mirror similarity_kept() as far as they don't need the app's
# classification, except for the drug purchases:
# ICPC reasons for visit, Z codes, external causes (V-Y),
# NCSP qualifiers (Z) and anaesthesia (WX), dental care, and the routine SPAT
# codes.
events_sql <- function(tables, sample){
  code_info <- function(precision, suffix)
    SqlRender::translate(
      FinnGenUtilsR::fg_append_code_info_to_longitudinal_data_sql(
        "person_data", tables$codes,
        ICD10fi_precision = precision, ICD9fi_precision = precision, ICD8fi_precision = precision,
        ATC_precision = if(precision == 3) 3 else 7, new_colums_sufix = suffix),
      "bigquery")
  sampled <- function(id) if(sample < 1)
    sprintf("AND MOD(ABS(FARM_FINGERPRINT(%s)), 1000) < %d ", id, round(sample * 1000)) else ""
  paste0(
    "WITH person_data AS (",
    "SELECT FINNGENID, SOURCE, EVENT_AGE, APPROX_EVENT_DAY, CODE1, CODE2, CODE3, CODE4, CODE5, CODE6, ",
    "CODE7, CODE8, CODE9, ICDVER, CATEGORY, INDEX ",
    "FROM `", tables$longitudinal, "` ",
    "WHERE SOURCE != 'PURCH' AND APPROX_EVENT_DAY IS NOT NULL ", sampled("FINNGENID"),
    "UNION ALL ",
    "SELECT ",
    "finngenid AS FINNGENID, ",
    "'PURCH' AS SOURCE, ",
    "CAST(COALESCE(MEDICATION_AGE, PRESCRIPTION_AGE) AS FLOAT64) AS EVENT_AGE, ",
    "CAST(COALESCE(MEDICATION_APPROX_EVENT_DAY, PRESCRIPTION_APPROX_EVENT_DAY) AS DATE) AS APPROX_EVENT_DAY, ",
    "CAST(COALESCE(MEDICATION_ATC, PRESCRIPTION_ATC) AS STRING) AS CODE1, ",
    "CAST(COALESCE(MEDICATION_VNR, PRESCRIPTION_VNR) AS STRING) AS CODE2, ",
    "CAST(NULL AS STRING) AS CODE3, CAST(NULL AS STRING) AS CODE4, CAST(NULL AS STRING) AS CODE5, ",
    "CAST(NULL AS STRING) AS CODE6, CAST(NULL AS STRING) AS CODE7, CAST(NULL AS STRING) AS CODE8, ",
    "CAST(NULL AS STRING) AS CODE9, ",
    "CAST('' AS STRING) AS ICDVER, ",
    "COALESCE(MERGED_SOURCE, '') AS CATEGORY, ",
    "CONCAT('DRUG_', CAST(COALESCE(MEDICATION_APPROX_EVENT_DAY, PRESCRIPTION_APPROX_EVENT_DAY) AS STRING), '_', ",
    "COALESCE(MEDICATION_ATC, PRESCRIPTION_ATC)) AS INDEX ",
    "FROM `", tables$drugs, "` ",
    "WHERE COALESCE(MEDICATION_ATC, PRESCRIPTION_ATC) IS NOT NULL ",
    "AND COALESCE(MEDICATION_APPROX_EVENT_DAY, PRESCRIPTION_APPROX_EVENT_DAY) IS NOT NULL ", sampled("finngenid"),
    "), ",
    "codes_info3 AS (", code_info(3, "_code3"), "), ",
    "codes_info5 AS (", code_info(5, "_code5"), ") ",
    "SELECT DISTINCT C3.FINNGENID AS person, ",
    "DATE_DIFF(C3.APPROX_EVENT_DAY, DATE '1900-01-01', DAY) AS day, ",
    "CAST(C3.omop_concept_id_code3 AS STRING) AS c3, ",
    "CAST(C5.omop_concept_id_code5 AS STRING) AS c5 ",
    "FROM codes_info3 AS C3 ",
    "LEFT JOIN codes_info5 AS C5 ",
    "ON (C3.FINNGENID = C5.FINNGENID AND C3.INDEX = C5.INDEX AND C3.CATEGORY = C5.CATEGORY ",
    "AND C3.CODE1 IS NOT DISTINCT FROM C5.CODE1) ",
    "WHERE C3.omop_concept_id_code3 IS NOT NULL ",
    "AND COALESCE(C3.vocabulary_id, '') != 'ICPC' ",
    "AND NOT (C3.vocabulary_id IN ('ICD10fi', 'ICD9fi', 'ICD8fi') AND REGEXP_CONTAINS(COALESCE(C3.CODE1, ''), r'^(Z|[V-Y])')) ",
    "AND NOT (C3.vocabulary_id = 'ICD10fi' AND REGEXP_CONTAINS(COALESCE(C3.CODE1, ''), r'^K(0[0-9]|1[0-4])')) ",
    "AND NOT (C3.vocabulary_id = 'NCSPfi' AND REGEXP_CONTAINS(COALESCE(C3.CODE1, ''), r'^(Z[C-Z]|WX|EB|S[A-X])')) ",
    "AND NOT (C3.vocabulary_id = 'SPAT' AND (",
    "C3.CODE1 BETWEEN 'SPAT1249' AND 'SPAT1301' OR C3.CODE1 BETWEEN 'SPAT1303' AND 'SPAT1313' OR ",
    "C3.CODE1 BETWEEN 'SPAT1315' AND 'SPAT1325' OR C3.CODE1 BETWEEN 'SPAT1327' AND 'SPAT1332' OR ",
    "REGEXP_CONTAINS(COALESCE(C3.CODE1, ''), ",
    "r'^SPAT(133[4-9]|134[0-7]|136[2-9]|1370|1379|13[89][0-9]|140[0-9]|141[0-4])$')))"
  )
}

# Persons per concept at both levels, and which code3 each code5 belongs to
hierarchy_sql <- function(events)
  paste0(
    "SELECT c5, c3, COUNT(DISTINCT person) AS n FROM `", events, "` GROUP BY c5, c3"
  )

# The co-occurrence counts: each event's concept (code5, else code3, the
# rare ones as their code3), once per person and WINDOW-day bin; then the
# number of person-bins with both concepts of a pair. A pair is kept only
# when at least min_pair different persons have it, so that no pair comes
# from one or a few persons' repeated visits.
pairs_sql <- function(events, window, min_persons, min_pair)
  paste0(
    "WITH n5 AS (SELECT c5, COUNT(DISTINCT person) AS n FROM `", events, "` ",
    "WHERE c5 IS NOT NULL AND c5 NOT IN ('', '0') GROUP BY c5), ",
    "n3 AS (SELECT c3, COUNT(DISTINCT person) AS n FROM `", events, "` GROUP BY c3), ",
    "binned AS (",
    "SELECT DISTINCT E.person, DIV(E.day, ", window, ") AS bin, ",
    "CASE WHEN n5.n >= ", min_persons, " THEN E.c5 WHEN n3.n >= ", min_persons, " THEN E.c3 END AS concept ",
    "FROM `", events, "` AS E ",
    "LEFT JOIN n5 ON E.c5 = n5.c5 LEFT JOIN n3 ON E.c3 = n3.c3), ",
    "kept AS (SELECT * FROM binned WHERE concept IS NOT NULL) ",
    "SELECT A.concept AS c1, B.concept AS c2, COUNT(*) AS n ",
    "FROM kept AS A JOIN kept AS B ON A.person = B.person AND A.bin = B.bin AND A.concept < B.concept ",
    "GROUP BY 1, 2 HAVING COUNT(DISTINCT A.person) >= ", min_pair
  )

# Main ------------------------------------------------------------------------

if(sys.nframe() == 0) {
  args <- commandArgs(trailingOnly = TRUE)
  arg <- function(name, default) {
    hit <- sub(paste0("^--", name, "="), "", grep(paste0("^--", name, "="), args, value = TRUE))
    if(length(hit) == 0) default else hit[1]
  }
  ENV         <- arg("env", "dev")
  DIMS        <- as.integer(arg("dims", "256"))
  WINDOW      <- as.integer(arg("window", "30"))
  MIN_PERSONS <- as.integer(arg("min_persons", "50"))
  MIN_PAIR    <- as.integer(arg("min_pair", "10"))
  SHIFT       <- as.numeric(arg("shift", "1"))
  POWER       <- as.numeric(arg("power", "0.5"))
  SAMPLE      <- as.numeric(arg("sample", "1"))
  OUT <- path.expand(arg("out", paste0(if(ENV == "sandbox") "/root" else "~",
                                       "/.lifetrack_cache/concept_embeddings-keser-", DIMS, ".rds")))

  TABLES <- switch(ENV,
    dev = list(
      project      = "atlas-development-270609",
      longitudinal = "atlas-development-270609.sandbox_tools_dev.finngen_dev_service_sector_detailed_longitudinal",
      drugs        = "atlas-development-270609.sandbox_tools_dev.drug_events_dev",
      codes        = "atlas-development-270609.medical_codes_dev.fg_codes_info_dev"),
    sandbox = list(
      # the Sandbox's project, as server.R makes it from BUCKET_SANDBOX_IVM
      project      = arg("project", sub("_ivm$", "", sub("-red$", "", Sys.getenv("BUCKET_SANDBOX_IVM")))),
      longitudinal = "finngen-production-library.sandbox_tools_r14.finngen_r14_service_sector_detailed_longitudinal_v1",
      drugs        = "finngen-production-library.sandbox_tools_r14.drug_events_r14_v1",
      codes        = "finngen-production-library.medical_codes.fg_codes_info_v11"),
    stop("--env is dev or sandbox"))
  if(!nzchar(TABLES$project)) stop("no BigQuery project: give --project=")

  if(ENV == "dev") {
    bigrquery::bq_auth(path = "app/bq_auth/atlas-development-270609-0c4bdf74dad0.json")
  } else {
    options(gargle_oauth_cache = FALSE)
    bigrquery::bq_auth(scopes = "https://www.googleapis.com/auth/bigquery")
  }
  run <- function(sql) bigrquery::bq_project_query(TABLES$project, sql, quiet = TRUE)
  download <- function(tb) bigrquery::bq_table_download(tb, quiet = TRUE, page_size = 50000)
  started <- Sys.time()
  step <- function(...) message(sprintf("[%5.1f min] ", as.numeric(difftime(Sys.time(), started, units = "mins"))), ...)

  step("events", if(SAMPLE < 1) sprintf(" (%.0f%% of the persons)", 100 * SAMPLE))
  events <- run(events_sql(TABLES, SAMPLE))
  events_id <- paste(events$project, events$dataset, events$table, sep = ".")
  step(format(as.numeric(bigrquery::bq_table_meta(events)$numRows), big.mark = ","), " person-day-concepts")

  hierarchy <- download(run(hierarchy_sql(events_id)))
  step("co-occurrence")
  pairs <- download(run(pairs_sql(events_id, WINDOW, MIN_PERSONS, MIN_PAIR)))
  step(format(nrow(pairs), big.mark = ","), " pairs")

  C <- cooccurrence_matrix(pairs)
  M <- sppmi(C, SHIFT)
  step(nrow(M), " concepts, SPPMI ", round(100 * Matrix::nnzero(M) / prod(dim(M)), 2), "% non-zero")
  V <- svd_embeddings(M, DIMS, POWER)
  V <- rbind(V, fill_hierarchy(V, hierarchy))
  step(nrow(V), " concepts with the rare ones and parents")

  ids <- paste0("'", rownames(V), "'", collapse = ", ")
  names <- download(run(paste0(
    "SELECT CAST(omop_concept_id AS STRING) AS id, ANY_VALUE(vocabulary_id) AS vocabulary, ",
    "ANY_VALUE(name_en) AS name FROM `", TABLES$codes, "` ",
    "WHERE CAST(omop_concept_id AS STRING) IN (", ids, ") GROUP BY 1")))
  names <- names[match(rownames(V), names$id), ]

  # a look at the result: the nearest neighbours of a few common concepts
  U <- V / sqrt(rowSums(V^2))
  for(k in head(order(-Matrix::rowSums(C)), 5)) {
    near <- order(-(U %*% U[k, ]))[2:6]
    message("  ", names$name[k], ": ", paste(names$name[near], collapse = "; "))
  }

  saveRDS(list(
    id = rownames(V), vocabulary = names$vocabulary, name = names$name, q = quantise(V),
    meta = list(model = "keser", dims = ncol(V), window = WINDOW, min_persons = MIN_PERSONS,
                min_pair = MIN_PAIR, shift = SHIFT, power = POWER, sample = SAMPLE,
                tables = unlist(TABLES[c("longitudinal", "drugs", "codes")]),
                n = nrow(V), date = Sys.Date())
  ), OUT)
  step("Saved ", OUT, " (", round(file.size(OUT) / 1e6, 1), " MB)")
}
