#
# similarity.R
#
# Age-overlap similarity between persons — a simple approximation of how a
# human compares two LifeTrack plots: "do they have the same kinds of events
# at roughly the same ages?"
#
# For each person and plot sub-category (CLASSIFICATION, from
# classify_events() in build_plot_values.R) the events are turned into age
# intervals ("episodes"), in days since birth. For a pair of persons, the
# overlap of their intervals is summed over all sub-categories and divided by
# the summed union of the intervals (a weighted interval Jaccard index):
#
#   similarity(a, b) = sum_c w_c * overlap(a_c, b_c) / (sum_c w_c * union(a_c, b_c) + shrink)
#
# where c runs over every sub-category either person has. A sub-category
# only one of them has adds to the union but not to the overlap, so it lowers
# the score. The result is in [0, 1); near 1 means long identical intervals.
#
# Refinements over plain first-to-last intervals, each optional:
#   - padding: every interval is widened by `pad_days` on both sides so that
#     single events (first == last) have a length and can overlap at all
#   - episodes: a sub-category's events are split wherever the gap between
#     consecutive events exceeds `gap_days`, so two events decades apart are
#     not treated as continuous (gap_days = Inf keeps one interval)
#   - weights: rare sub-categories count more than ones nearly everyone has
#     (w_c = log(1 + N / n_c), n_c = persons in the cohort with c), or by
#     how rare they are in all of FinnGen (population_category_weights())
#   - observation windows: each pair is compared only over the ages both
#     persons were covered by the registers feeding that sub-category, so
#     missing overlap caused by register start dates or end of follow-up
#     doesn't count against them. A pair with nothing comparable gets NA.
#   - shrinkage: `shrink_days` is added to the union, so pairs that could
#     only be compared over a few years (tiny overlap / tiny union) don't
#     outrank pairs with long shared histories. A person's similarity to
#     themselves is then slightly below 1.
#
# Sourced by server.R via source("similarity.R", local = TRUE).
# Dependencies: dplyr, tibble.
#

SIMILARITY_PAD_DAYS <- 365
SIMILARITY_GAP_DAYS <- 2 * 365
SIMILARITY_SHRINK_DAYS <- 10 * 365.25

# Per-person, per-sub-category age intervals (episodes) in days. `df` must
# already have CLASSIFICATION (see classify_events()). Returns one row per
# finngenid × CLASSIFICATION × episode with columns start and end. Episodes of
# the same person and sub-category never overlap: the split gap is at least
# twice the padding.
category_age_intervals <- function(df, pad_days = SIMILARITY_PAD_DAYS,
                                   gap_days = SIMILARITY_GAP_DAYS){
  gap_days <- max(gap_days, 2 * pad_days)
  df |>
    dplyr::filter(!is.na(event_age), !is.na(CLASSIFICATION)) |>
    dplyr::transmute(finngenid, CLASSIFICATION, day = event_age * 365.25) |>
    dplyr::arrange(finngenid, CLASSIFICATION, day) |>
    dplyr::group_by(finngenid, CLASSIFICATION) |>
    dplyr::mutate(episode = cumsum(c(TRUE, diff(day) > gap_days))) |>
    dplyr::group_by(episode, .add = TRUE) |>
    dplyr::summarise(
      start = min(day) - pad_days,
      end   = max(day) + pad_days,
      .groups = "drop"
    ) |>
    dplyr::select(finngenid, CLASSIFICATION, start, end)
}

# Weight per sub-category: log(1 + N / n_c). A sub-category every person has
# gets log(2) ≈ 0.69; one only a single person in 500 has gets ≈ 6.2.
category_weights <- function(intervals){
  n_c <- intervals |>
    dplyr::distinct(finngenid, CLASSIFICATION) |>
    dplyr::count(CLASSIFICATION)
  n <- dplyr::n_distinct(intervals$finngenid)
  stats::setNames(log1p(n / n_c$n), n_c$CLASSIFICATION)
}

# Ages (in days since birth) each person was observable in each
# sub-category. A sub-category's coverage starts at the earliest start date of
# the registers its events come from (df_register_spans), or at its earliest
# event in the cohort if that is earlier; it ends at the person's death / end
# of follow-up, or their last event if that is later.
# Returns list(lo = persons × sub-categories matrix, hi = per-person vector).
observation_windows <- function(df, df_register_spans){
  df <- df |> dplyr::filter(!is.na(CLASSIFICATION))

  category_start <- df |>
    dplyr::left_join(dplyr::select(df_register_spans, source, START_DATE), by = "source") |>
    dplyr::group_by(CLASSIFICATION) |>
    dplyr::summarise(
      start_date = min(c(START_DATE, approx_event_day), na.rm = TRUE),
      .groups = "drop"
    )

  person <- df |>
    dplyr::group_by(finngenid) |>
    dplyr::summarise(
      birth = dplyr::first(APPROX_BIRTH_DATE),
      hi    = max(c(AGE_AT_DEATH_OR_END_OF_FOLLOWUP, event_age), na.rm = TRUE) * 365.25,
      .groups = "drop"
    )

  lo <- outer(as.numeric(person$birth), as.numeric(category_start$start_date),
              function(birth, start) start - birth)
  dimnames(lo) <- list(person$finngenid, category_start$CLASSIFICATION)
  lo[is.na(lo)] <- -Inf
  hi <- stats::setNames(person$hi, person$finngenid)
  hi[!is.finite(hi)] <- Inf
  list(lo = lo, hi = hi)
}

# Weighted overlap, weighted union and plain overlap in days of `anchors`
# (rows) against every person in `intervals` (columns). weights = NULL gives
# every sub-category weight 1; windows = NULL compares over all ages.
interval_overlaps <- function(intervals, anchors = NULL, weights = NULL, windows = NULL){
  persons <- sort(unique(intervals$finngenid))
  if(is.null(anchors)) anchors <- persons
  anchors <- intersect(anchors, persons)
  ai  <- match(anchors, persons)
  n_a <- length(ai)
  n   <- length(persons)
  categories <- sort(unique(intervals$CLASSIFICATION))

  # observation window bounds; unknown persons / categories are unbounded
  lo <- matrix(-Inf, n, length(categories), dimnames = list(persons, categories))
  hi <- stats::setNames(rep(Inf, n), persons)
  if(!is.null(windows)){
    wp <- match(persons, rownames(windows$lo))
    wc <- match(categories, colnames(windows$lo))
    lo[!is.na(wp), !is.na(wc)] <- windows$lo[wp[!is.na(wp)], wc[!is.na(wc)], drop = FALSE]
    hk <- windows$hi[persons]
    hi[!is.na(hk)] <- hk[!is.na(hk)]
  }

  # length of intervals [s, e] clipped to windows [wlo, whi]; the window
  # matrix comes first so the result keeps its shape
  clipped <- function(wlo, whi, s, e){
    x <- pmin(whi, e) - pmax(wlo, s)
    x[x < 0] <- 0
    x
  }

  dims <- list(anchors, persons)
  overlap <- union <- days <- matrix(0, n_a, n, dimnames = dims)

  for(cat in categories){
    w <- if(is.null(weights)) 1 else unname(weights[cat])
    if(is.na(w) || w == 0) next
    k  <- match(cat, categories)
    iv <- intervals[intervals$CLASSIFICATION == cat, ]
    iv$p <- match(iv$finngenid, persons)
    iv   <- iv[order(iv$p, iv$start), ]
    iv$slot <- stats::ave(iv$p, iv$p, FUN = seq_along)
    slots <- split(iv, iv$slot)   # slot i = everyone's i-th episode

    # each pair's common window: the later start, the earlier end
    wlo <- outer(lo[ai, k], lo[, k], pmax)
    whi <- outer(hi[ai], hi, pmin)

    len <- ov <- matrix(0, n_a, n)
    for(si in slots){
      # column person's episodes, and row (anchor) person's episodes
      cols <- si$p
      len[, cols] <- len[, cols] +
        clipped(wlo[, cols, drop = FALSE], whi[, cols, drop = FALSE],
                rep(si$start, each = n_a), rep(si$end, each = n_a))
      ra   <- match(si$p, ai)
      keep <- !is.na(ra)
      if(!any(keep)) next
      rows <- ra[keep]
      s_i  <- si$start[keep]
      e_i  <- si$end[keep]
      len[rows, ] <- len[rows, ] +
        clipped(wlo[rows, , drop = FALSE], whi[rows, , drop = FALSE], s_i, e_i)
      for(sj in slots){
        cols <- sj$p
        m <- length(rows)
        x <- pmin(whi[rows, cols, drop = FALSE], e_i, rep(sj$end, each = m)) -
             pmax(wlo[rows, cols, drop = FALSE], s_i, rep(sj$start, each = m))
        x[x < 0] <- 0
        ov[rows, cols] <- ov[rows, cols] + x
      }
    }
    overlap <- overlap + w * ov
    union   <- union + w * (len - ov)
    days    <- days + ov
  }
  list(overlap = overlap, union = union, days = days)
}

# Similarity of `anchors` (rows) against every person in `intervals`
# (columns); anchors = NULL gives the full symmetric all-pairs matrix.
# normalise = FALSE returns the plain summed overlap in days instead.
# Pairs with nothing comparable (empty union) are NA.
interval_similarity <- function(intervals, anchors = NULL, weights = NULL,
                                windows = NULL, normalise = TRUE,
                                shrink_days = SIMILARITY_SHRINK_DAYS){
  o <- interval_overlaps(intervals, anchors, weights, windows)
  if(!normalise) return(o$days)
  overlap_ratio(o, shrink_days)
}

overlap_ratio <- function(o, shrink_days){
  sim <- o$overlap / (o$union + shrink_days)
  sim[o$union == 0] <- NA
  sim
}

# All pairs in long form (each unordered pair once), most similar first, for
# export.
similarity_pairs <- function(intervals, weights = NULL, windows = NULL,
                             shrink_days = SIMILARITY_SHRINK_DAYS){
  o    <- interval_overlaps(intervals, weights = weights, windows = windows)
  sim  <- overlap_ratio(o, shrink_days)
  keep <- upper.tri(sim)
  tibble::tibble(
    finngenid_a  = rownames(sim)[row(sim)[keep]],
    finngenid_b  = colnames(sim)[col(sim)[keep]],
    similarity   = sim[keep],
    overlap_days = o$days[keep]
  ) |>
    dplyr::arrange(dplyr::desc(similarity))
}

# Everything the similarity needs for a whole cohort, from its (unclassified)
# cached event table: episodes, weights and observation windows.
cohort_similarity_inputs <- function(df, df_register_spans){
  similarity_inputs(classify_events(df), df_register_spans)
}

# Episodes, weights and observation windows from an already classified event
# table. With `index_age` (years, named by finngenid) all times are measured
# relative to each person's index event instead of from birth, and persons
# without an index age are left out; `range_years` then limits the
# comparison to that many years before and after the index event.
similarity_inputs <- function(df, df_register_spans, index_age = NULL, range_years = Inf,
                              sources = SIMILARITY_DEFAULT_SOURCES){
  df <- ages_from_dates(similarity_events(df, sources))
  windows <- observation_windows(df, df_register_spans)
  if(!is.null(index_age)){
    index_age <- index_age[!is.na(index_age)]
    df <- df[df$finngenid %in% names(index_age), ]
    df$event_age <- df$event_age - index_age[df$finngenid]
    windows <- shift_windows(windows, index_age, range_years)
  }
  intervals <- category_age_intervals(df)
  list(
    intervals = intervals,
    weights   = category_weights(intervals),
    windows   = windows
  )
}

# Experiment: sub-categories left out of the similarity. They are frequent,
# routine or uninformative (drug purchases, lab results, health service
# contacts, reasons for visit, NCSP qualifier codes, non-individual,
# care planning and preventive SPAT activities, unclassified events,
# external causes, dental care, anaesthesia, routine care actions),
# and could dominate the score over the diagnoses and procedures a human
# compares. Medications are
# matched by register, since they are split into ATC sub-categories.
SIMILARITY_EXCLUDED_SOURCES <- c("PURCH", "LAB")

# The registers the Clusters view lets the user choose from ("Registers"),
# in the order shown; those not in SIMILARITY_EXCLUDED_SOURCES are on by
# default. A source not listed here is always kept.
SIMILARITY_SOURCES <- c(
  "Hospital stays (INPAT)"             = "INPAT",
  "Specialist outpatient (OUTPAT)"     = "OUTPAT",
  "Primary care (PRIM_OUT)"            = "PRIM_OUT",
  "Inpatient procedures (OPER_IN)"     = "OPER_IN",
  "Outpatient procedures (OPER_OUT)"   = "OPER_OUT",
  "Cancer (CANC)"                      = "CANC",
  "Special reimbursements (REIMB)"     = "REIMB",
  "Causes of death (DEATH)"            = "DEATH",
  "Births (BIRTH)"                     = "BIRTH",
  "Visual impairment (VISION)"         = "VISION",
  "Kidney diseases (KIDNEY)"           = "KIDNEY",
  "Drug purchases (PURCH)"             = "PURCH",
  "Laboratory tests (LAB)"             = "LAB"
)
SIMILARITY_DEFAULT_SOURCES <- setdiff(unname(SIMILARITY_SOURCES), SIMILARITY_EXCLUDED_SOURCES)

# The Persons menu of the Clusters tab: at most this many persons are
# compared, a random sample of a larger cohort; "all" compares the whole
# cohort. LIFETRACK_SIMILARITY_MAX sets the default, and a number not in the
# menu (e.g. 300, to try the sampling out on a small cohort) is added to it.
SIMILARITY_PERSONS_CHOICES <- local({
  sizes <- c(2000, 5000, 10000, 20000)
  default <- Sys.getenv("LIFETRACK_SIMILARITY_MAX", "2000")
  extra <- suppressWarnings(as.integer(default))
  if(!is.na(extra) && extra >= 3) sizes <- sort(unique(c(sizes, extra)))
  c(stats::setNames(as.character(sizes), paste("At most", format(sizes, big.mark = ",", trim = TRUE))),
    "All" = "all")
})
SIMILARITY_DEFAULT_PERSONS <- local({
  default <- Sys.getenv("LIFETRACK_SIMILARITY_MAX", "2000")
  if(default %in% SIMILARITY_PERSONS_CHOICES) default else "2000"
})

# The most persons a Persons menu choice compares (Inf for "all").
similarity_max_persons <- function(choice){
  n <- suppressWarnings(as.integer(choice[1]))
  if(identical(choice, "all")) Inf else if(length(n) == 0 || is.na(n)) similarity_max_persons(SIMILARITY_DEFAULT_PERSONS) else n
}

# Memory needed to compare n persons, in MB: the persons x persons matrices
# held at once (the scores, the expected ones, the adjusted ones, the
# distances and the copies made along the way), 8 bytes a score.
SIMILARITY_MATRIX_COPIES <- 12
similarity_memory_mb <- function(n) SIMILARITY_MATRIX_COPIES * 8 * as.numeric(n)^2 / 2^20

# The listed registers left out when `sources` are kept. Drug purchases are
# the ATC codes (left out by vocabulary, see similarity_kept_unclassified()),
# lab tests are the plot row "Lab".
similarity_left_out_sources <- function(sources = SIMILARITY_DEFAULT_SOURCES)
  setdiff(unname(SIMILARITY_SOURCES), sources)
SIMILARITY_EXCLUDED_CATEGORIES <- c(
  "Unclassified",
  "Lab",
  "Z00-Z99 Health status/service factors",
  "Reason for visit (ICPC)",
  "NCSP ZC-ZZ: Cross-chapter general qualifiers",
  "SPAT 1327-32: Non-individual",
  "SPAT 1303-13: Prevention & health",
  "SPAT 1315-25: Other prevention",
  # external causes of injuries (falls, exposures), dental care, the
  # anaesthesia that comes with other procedures, and routine care actions
  # ("No procedures", administration of medicine, injections, sampling)
  "V01-Y98 Ext. causes",
  "NCSP RA-RW: Dental",
  "NCSP WX: Anaesthesia",
  "SPAT 1249-01: Other procedures"
)

# Codes left out within sub-categories that are otherwise kept: dental
# X-rays and tooth extractions (NCSP EB, among the oral cavity and pharynx
# procedures) and dental diagnoses (ICD-10 K00-K14, among the digestive
# system). Named by vocabulary, a regular expression on code1.
#
# SPAT: the plot row "SPAT 1334-20: Care planning" also holds the codes
# added to SPAT later (1348 on), which don't follow the sections; many are
# clinical (1349 tonsil operation, 1358 referral to psychiatric observation,
# 1377 polysomnography, 1415 examinations for a suspected occupational
# disease) and are kept. Left out: the care planning proper (1334-1347:
# referrals, appointments, "No further measures"), and of the later codes
# 1362-1370 and 1379-1414: routine check-ups and counselling, left out as
# the prevention sections 1303-1325 are, and administrative ones (student
# welfare and occupational health meetings, referrals, opinions on ability
# to work, acknowledgement of paternity).
SIMILARITY_EXCLUDED_CODES <- c(
  NCSPfi  = "^EB",
  ICD10fi = "^K(0[0-9]|1[0-4])",
  SPAT    = "^SPAT(133[4-9]|134[0-7]|136[2-9]|1370|1379|13[89][0-9]|140[0-9]|141[0-4])$"
)

# Which events of df the similarity is computed from: all but the excluded
# ones above (TRUE = kept). df needs CLASSIFICATION (classify_events()).
# Also used by the Profile view, so both leave out the same routine events.
similarity_kept <- function(df, sources = SIMILARITY_DEFAULT_SOURCES){
  categories <- SIMILARITY_EXCLUDED_CATEGORIES
  if("LAB" %in% sources) categories <- setdiff(categories, "Lab")
  similarity_kept_unclassified(df, sources) & !(df$CLASSIFICATION %in% categories)
}

# The exclusions that need no classification: by source, the ATC
# vocabulary (drug purchases) and code. TRUE = kept. Most events are left
# out by these (in the Sandbox, 80% of a cohort's events are left out), so
# they are left out before classifying, the slow step.
similarity_kept_unclassified <- function(df, sources = SIMILARITY_DEFAULT_SOURCES){
  vocab <- if("vocabulary_id" %in% names(df)) dplyr::coalesce(df$vocabulary_id, "") else rep("", nrow(df))
  atc <- if("PURCH" %in% sources) rep(FALSE, nrow(df)) else stringr::str_detect(vocab, "ATC")
  src <- if("source" %in% names(df)) df$source %in% similarity_left_out_sources(sources) else FALSE
  code <- rep(FALSE, nrow(df))
  if("code1" %in% names(df))
    for(v in names(SIMILARITY_EXCLUDED_CODES))
      code <- code | (vocab == v & stringr::str_detect(dplyr::coalesce(df$code1, ""), SIMILARITY_EXCLUDED_CODES[[v]]))
  !(src | atc | code)
}

# The source and ATC exclusions as an SQL condition for DuckDB
# (read_cohort_cache(where = )), so those events aren't even read; the
# codes are left out after reading, by similarity_kept_unclassified().
similarity_kept_sql <- function(sources = SIMILARITY_DEFAULT_SOURCES){
  out <- similarity_left_out_sources(sources)
  conditions <- c(
    if(length(out) > 0)
      paste0("coalesce(source, '') NOT IN (",
             paste(DBI::dbQuoteString(DBI::ANSI(), out), collapse = ", "), ")"),
    if(!"PURCH" %in% sources) "NOT contains(coalesce(vocabulary_id, ''), 'ATC')")
  if(length(conditions) == 0) NULL else paste(conditions, collapse = " AND ")
}

# The events the similarity is computed from.
similarity_events <- function(df, sources = SIMILARITY_DEFAULT_SOURCES) df[similarity_kept(df, sources), ]

# The events whose CODE1 matches `pattern` (a regular expression, as in the
# search) left out: the Clusters view's "Leave out codes", for the codes
# that define the cohort. Everyone has them, so they say nothing about how
# the persons differ, yet their timing and what comes with them can shape
# the clusters, and they top the comparison with the population. NULL or
# "" keeps every event.
drop_codes <- function(df, pattern){
  if(is.null(pattern) || !nzchar(pattern) || nrow(df) == 0) return(df)
  df[!stringr::str_detect(dplyr::coalesce(as.character(df$code1), ""), pattern), ]
}

#
# Focus on target codes: KESER's last step ####
#
# KESER (Hong et al. 2021) ends with a sparse regression for each target
# code: the target's vector is regressed on the vectors of all other codes
# with an L1 (LASSO) penalty, and the few codes with a coefficient are the
# ones that belong with it (its treatments, complications, related
# diagnoses). The Clusters view's "Focus on codes" uses it as feature
# selection: the similarity is computed from the targets and their selected
# codes only, so the persons are compared on what concerns the target and
# not on the rest of their records. As here, only codes that go with the
# target are wanted: the coefficients are kept non-negative. The penalty is
# chosen by BIC. To keep it fast, each target's regression is on its
# KESER_FOCUS_CANDIDATES nearest codes by cosine (a code far from the target
# gets no coefficient anyway).
KESER_FOCUS_CANDIDATES  <- 1000
KESER_FOCUS_MAX_TARGETS <- 10
KESER_FOCUS_MAX_SELECTED <- 50   # per target: BIC is not let to choose more

# Non-negative LASSO by coordinate descent, in the covariance form: G = X'X
# and c = X'y over n observations, the objective
#   ||y - X b||^2 / (2n) + lambda * sum(b),  b >= 0,
# for each of `lambdas` (decreasing, warm-started). Each step visits only
# the codes the "strong rule" (Tibshirani et al. 2012) lets enter, then
# checks the optimality conditions of all the others at once and goes on
# while any is broken. The path stops once more than `max_active` codes
# are in (the columns after it are NA). Returns a p x L matrix of
# coefficients.
nn_lasso <- function(G, c, n, lambdas, tol = 1e-7, max_sweeps = 500, max_active = Inf){
  p <- length(c)
  d <- diag(G) / n
  b <- numeric(p)
  r <- c          # c - G b, kept up to date as b changes
  out <- matrix(0, p, length(lambdas))
  # one coordinate pass over js; returns the largest change
  pass <- function(js, lambda){
    delta <- 0
    for(j in js){
      new <- max(0, r[j] / n + d[j] * b[j] - lambda) / d[j]
      step <- new - b[j]
      if(step != 0){
        r <<- r - G[, j] * step
        b[j] <<- new
        delta <- max(delta, abs(step))
      }
    }
    delta
  }
  previous <- max(c) / n
  for(l in seq_along(lambdas)){
    lambda <- lambdas[l]
    strong <- which(b > 0 | r / n > 2 * lambda - previous)
    for(sweep in seq_len(max_sweeps)){
      # the strong set, then passes over the active set until it settles
      changed <- pass(strong, lambda)
      repeat{ if(pass(which(b > 0), lambda) < tol) break }
      # any code outside it that should be in (b = 0 but r / n > lambda)?
      missed <- setdiff(which(b == 0 & r / n > lambda + 1e-12), strong)
      if(length(missed) > 0){ strong <- union(strong, missed); next }
      if(changed < tol) break
    }
    out[, l] <- b
    previous <- lambda
    if(sum(b > 0) > max_active){
      if(l < length(lambdas)) out[, (l + 1):length(lambdas)] <- NA
      break
    }
  }
  out
}

# The codes KESER's regression selects for one target: `V` holds unit
# vectors in rows (named by concept), `target` the target's row name.
# data.frame(id, coef), largest first; empty when none.
keser_select <- function(V, target, candidates = KESER_FOCUS_CANDIDATES, max_selected = KESER_FOCUS_MAX_SELECTED){
  y <- V[target, ]
  cos <- drop(V %*% y)
  others <- which(rownames(V) != target)
  keep <- others[utils::head(order(cos[others], decreasing = TRUE), candidates)]
  X <- t(V[keep, , drop = FALSE])   # n (dimensions) x p (codes)
  n <- length(y)
  G <- crossprod(X)
  c <- drop(crossprod(X, y))
  lambda_max <- max(c) / n
  if(!is.finite(lambda_max) || lambda_max <= 0) return(data.frame(id = character(), coef = numeric()))
  lambdas <- lambda_max * exp(seq(0, log(0.01), length.out = 40))
  B <- nn_lasso(G, c, n, lambdas, max_active = max_selected)
  done <- colSums(is.na(B)) == 0
  B <- B[, done, drop = FALSE]
  df  <- colSums(B > 0)
  rss <- colSums((y - X %*% B)^2)
  bic <- n * log(pmax(rss, 1e-12) / n) + df * log(n)
  bic[df == 0 | df > max_selected] <- Inf
  if(all(!is.finite(bic))) return(data.frame(id = character(), coef = numeric()))
  b <- B[, which.min(bic)]
  sel <- which(b > 0)
  out <- data.frame(id = rownames(V)[keep][sel], coef = b[sel])
  out[order(-out$coef), , drop = FALSE]
}

# The focus codes of `targets` (concept ids, most important first): every
# target, and the codes the regression selects for the first
# KESER_FOCUS_MAX_TARGETS of those with a vector (each takes a second or
# two; the rest are kept as targets). data.frame(id, name, vocabulary,
# coef, target, of): coef is a selected code's largest coefficient (NA for
# a target), `of` the target it was selected for. `memo`, an environment,
# keeps each target's selection for the next call.
focus_concepts <- function(emb, targets, max_targets = KESER_FOCUS_MAX_TARGETS, memo = NULL){
  targets <- unique(targets)
  with_vector <- intersect(targets, emb$id)
  if(length(with_vector) == 0) return(NULL)
  V <- NULL
  sel <- dplyr::bind_rows(lapply(utils::head(with_vector, max_targets), function(t){
    s <- if(!is.null(memo)) memo[[t]]
    if(is.null(s)){
      if(is.null(V)) V <<- concept_vectors(emb, emb$id)
      s <- keser_select(V, t)
      if(!is.null(memo)) assign(t, s, envir = memo)
    }
    if(nrow(s) > 0) s$of <- t
    s
  }))
  sel <- sel[!sel$id %in% targets, , drop = FALSE]
  if(nrow(sel) > 0)
    sel <- sel[order(-sel$coef), , drop = FALSE][!duplicated(sel$id[order(-sel$coef)]), , drop = FALSE]
  out <- rbind(data.frame(id = targets, coef = NA_real_, of = targets),
               if(nrow(sel) > 0) sel[, c("id", "coef", "of")])
  i <- match(out$id, emb$id)
  data.frame(id = out$id, name = emb$name[i], vocabulary = emb$vocabulary[i], coef = out$coef,
             target = is.na(out$coef), of = out$of, stringsAsFactors = FALSE)
}

# The events whose concept (code5 or its code3 parent: the vectors include
# the parents) is one of `ids`.
keep_concepts <- function(df, ids){
  c5 <- as.character(df$omop_concept_id_code5)
  c3 <- as.character(df$omop_concept_id_code3)
  df[(!is.na(c5) & c5 %in% ids) | (!is.na(c3) & c3 %in% ids), ]
}

# The target concepts of a "Focus on codes" pattern: the concepts of the
# events whose CODE1 matches it, the most persons first.
focus_targets <- function(events, pattern){
  hit <- events[stringr::str_detect(dplyr::coalesce(as.character(events$code1), ""), pattern), ]
  if(nrow(hit) == 0) return(character(0))
  d <- unique(data.frame(finngenid = hit$finngenid, id = event_concepts(hit)))
  d <- d[!is.na(d$id) & nzchar(d$id) & d$id != "0", ]
  if(nrow(d) == 0) return(character(0))
  n <- table(d$id)
  names(n)[order(-n, names(n))]
}

# The codes at least `min_share` of the persons of `events` have, most
# shared first (at most `top`): likely the codes the cohort was defined by.
# ICD codes count by their 3-character category (a cohort defined by K51
# has K510, K513, ... in different persons), other codes as they are.
# data.frame(code, vocabulary, share).
SHARED_CODES_MIN_SHARE <- 0.8
shared_codes <- function(events, min_share = SHARED_CODES_MIN_SHARE, top = 5){
  empty <- data.frame(code = character(), vocabulary = character(), share = numeric())
  if(is.null(events) || nrow(events) == 0) return(empty)
  n <- dplyr::n_distinct(events$finngenid)
  vocab <- dplyr::coalesce(as.character(events$vocabulary_id), "")
  code1 <- dplyr::coalesce(as.character(events$code1), "")
  key <- ifelse(vocab %in% c("ICD10fi", "ICD9fi", "ICD8fi"), substr(code1, 1, 3), code1)
  d <- unique(data.frame(finngenid = events$finngenid, code = key, vocabulary = vocab)[nzchar(key), ])
  if(nrow(d) == 0) return(empty)
  d <- dplyr::summarise(d, share = dplyr::n_distinct(finngenid) / n, .by = c(code, vocabulary))
  d <- d[d$share >= min_share, ]
  d <- d[order(-d$share, d$code), ]
  utils::head(as.data.frame(d), top)
}

# The pattern leaving out `codes` (as the codes begin), added to `current`.
leave_out_pattern <- function(codes, current = ""){
  escaped <- gsub("([][{}()+*^$|\\\\?.])", "\\\\\\1", unique(codes))
  new <- paste0("^(", paste(escaped, collapse = "|"), ")")
  if(is.null(current) || !nzchar(current)) new else paste0(current, "|", new)
}

# Event ages (years) recomputed from the event and birth dates where both are
# known, keeping the stored event_age only where they are not. The Plot view
# places events by date, so ages taken from the dates keep the similarity (and
# its bands in the plot) where the points are drawn even when the stored age
# disagrees with the date, as it does for many rows of the development data.
ages_from_dates <- function(df){
  if(!all(c("approx_event_day", "APPROX_BIRTH_DATE") %in% names(df))) return(df)
  from_dates <- as.numeric(as.Date(df$approx_event_day) - as.Date(df$APPROX_BIRTH_DATE)) / 365.25
  df$event_age <- dplyr::coalesce(from_dates, df$event_age)
  df
}

# Age (years) at each person's first event whose CODE1 matches `pattern`
# (a regular expression, as for "CODE1 for ordering"); NA for persons
# without one. Named by finngenid, covering every person in `df`.
index_ages <- function(df, pattern){
  df <- ages_from_dates(df)
  persons <- sort(unique(df$finngenid))
  hits <- df |>
    dplyr::filter(!is.na(event_age), !is.na(code1), stringr::str_detect(code1, pattern)) |>
    dplyr::group_by(finngenid) |>
    dplyr::summarise(age = min(event_age), .groups = "drop")
  stats::setNames(hits$age[match(persons, hits$finngenid)], persons)
}

# Observation windows relative to each person's index event, limited to
# `range_years` around it. Persons without an index age are dropped.
shift_windows <- function(windows, index_age, range_years = Inf){
  keep <- intersect(rownames(windows$lo), names(index_age))
  shift <- index_age[keep] * 365.25
  lo <- windows$lo[keep, , drop = FALSE] - shift       # recycled down columns = per person
  hi <- windows$hi[keep] - shift
  r  <- range_years * 365.25
  list(lo = pmax(lo, -r), hi = pmin(hi, r))
}

#
# Concept embeddings (experiment) ####
#
# An alternative to the age-overlap similarity above: each event's concept
# has a vector (scripts/build_concept_embeddings.R) in which related concepts
# are close, e.g. I21 myocardial infarction and I25 chronic ischaemic heart
# disease, which the overlap only counts when they share a plot row. A
# person's events in each age band add up to one vector per band (rare
# concepts weighted more, as in category_weights()), and two persons are
# compared band by band, over the bands both have events in (see
# embedding_similarity()), after the band's average person is subtracted,
# so that what everyone in the cohort shares doesn't make them all look
# alike.
#

# The age bands (years) a person's events are summed over. Finer in
# childhood, where a few years make a large difference: with 20-year bands
# an infant's intensive care and a teenager's appendectomy were the same
# band, and the embeddings missed a group of infants with heart conditions
# that the age-overlap similarity found in an asthma cohort.
EMBEDDING_AGE_BANDS <- c(0, 1, 5, 10, 20, 40, 60, Inf)

# The embeddings file of build_concept_embeddings.R, or NULL when there is
# none (the app then uses the age-overlap similarity only).
read_concept_embeddings <- function(path){
  if(is.null(path) || !file.exists(path)) return(NULL)
  tryCatch(readRDS(path), error = function(e) NULL)
}

# The vectors of the concepts `ids` that have one: a numeric matrix with the
# ids as row names, each row of length 1.
concept_vectors <- function(emb, ids){
  rows <- match(unique(ids), emb$id)
  rows <- rows[!is.na(rows)]
  q <- as.integer(emb$q[rows, , drop = FALSE])
  m <- matrix(ifelse(q > 127L, q - 256L, q), length(rows)) / 127
  m <- m / sqrt(rowSums(m^2))
  rownames(m) <- emb$id[rows]
  m
}

# An event's concept: the finer OMOP concept (code5) when it has one,
# otherwise code3 (lab tests have only code3, a LOINC concept).
event_concepts <- function(df){
  c5 <- as.character(df$omop_concept_id_code5)
  c3 <- as.character(df$omop_concept_id_code3)
  dplyr::if_else(!is.na(c5) & nzchar(c5) & c5 != "0", c5, c3)
}

# How well the embeddings cover the events: the shares with a vector, with
# no concept at all (no embeddings can cover those), and with a concept
# missing from the embeddings (a build from a newer code table could), and
# for the last two the registers they come from, largest first. Shares
# only, no persons or concepts.
concept_coverage <- function(df, emb){
  concept <- event_concepts(df)
  none <- is.na(concept) | !nzchar(concept)
  missing <- !none & !(concept %in% emb$id)
  src <- if("source" %in% names(df)) as.character(df$source) else rep(NA_character_, nrow(df))
  by_source <- function(hit){
    if(!any(hit)) return(stats::setNames(numeric(0), character(0)))
    sort(table(src[hit], useNA = "ifany") / length(hit), decreasing = TRUE) |>
      (\(x) stats::setNames(as.numeric(x), names(x)))()
  }
  list(
    events  = nrow(df),
    vector  = mean(!none & !missing),
    none    = mean(none),
    missing = mean(missing),
    none_by_source    = by_source(none),
    missing_by_source = by_source(missing)
  )
}

#
# Population weights
#
# The cohort weights log(1 + N / n_c) make a concept count less the more of
# the cohort has it, so in a cohort built around a diagnosis that diagnosis
# counts least of all (G35 in a cohort of MS patients). The population
# weights use how rare the concept is in all of FinnGen instead: the cached
# events carry N_PERSONS_WITH_CODE / N_PERSONS_IN_OBSERVATION, the share of
# persons of the same sex, birth year and age decade with the code (the
# code5 concept). Weight log(1 + 1 / p), p the median of a concept's events;
# concepts without a prevalence (e.g. REIMB, CANC) keep their cohort weight.
#

# Each event's population prevalence, NA where it has none.
event_prevalence <- function(df){
  if(!all(c("N_PERSONS_WITH_CODE", "N_PERSONS_IN_OBSERVATION") %in% names(df))) return(rep(NA_real_, nrow(df)))
  with_code <- suppressWarnings(as.numeric(df$N_PERSONS_WITH_CODE))
  observed  <- suppressWarnings(as.numeric(df$N_PERSONS_IN_OBSERVATION))
  ifelse(!is.na(with_code) & !is.na(observed) & with_code > 0 & observed > 0,
         pmin(with_code / observed, 1), NA_real_)
}

# The median population prevalence of each concept, named by concept.
concept_prevalence <- function(df){
  tibble::tibble(concept = event_concepts(df), p = event_prevalence(df)) |>
    dplyr::filter(!is.na(concept), !is.na(p)) |>
    dplyr::summarise(p = stats::median(p), .by = concept) |>
    (\(x) stats::setNames(x$p, x$concept))()
}

# Population weights of the concepts (person_embeddings()).
population_concept_weights <- function(df){
  log1p(1 / concept_prevalence(df))
}

# Population weights of the plot sub-categories (the age-overlap
# similarity): a sub-category's prevalence is taken as that of its most
# common concept, a lower bound for how many have any of them. `fallback`
# (category_weights()) gives the sub-categories without a prevalence.
population_category_weights <- function(df, fallback){
  p <- concept_prevalence(df)
  cat_p <- tibble::tibble(CLASSIFICATION = df$CLASSIFICATION, concept = event_concepts(df)) |>
    dplyr::distinct() |>
    dplyr::mutate(p = unname(p[concept])) |>
    dplyr::filter(!is.na(CLASSIFICATION), !is.na(p)) |>
    dplyr::summarise(p = max(p), .by = CLASSIFICATION)
  w <- fallback
  hit <- names(w) %in% cat_p$CLASSIFICATION
  w[hit] <- log1p(1 / cat_p$p[match(names(w)[hit], cat_p$CLASSIFICATION)])
  w
}

# One vector per person: per age band, the sum of the person's distinct
# concepts' vectors, each weighted log(1 + N / n_c) (n_c = persons in the
# cohort with the concept), scaled to length 1; the bands side by side.
# `weights` (named by concept, e.g. population_concept_weights()) replaces
# the cohort weights of the concepts it has. With `repetition`, a concept
# also counts more the more days in the band the person has it:
# weight × (1 + log(days)), so a condition seen year after year (MS,
# depression) outweighs a one-off event of the same rarity, but 30 days
# count about 4.4 times one day, not 30.
# A band without events is zeros. Returns a matrix, persons x (bands x
# dims), with the finngenids as row names; persons without any concept
# that has a vector are left out.
person_embeddings <- function(df, emb, bands = EMBEDDING_AGE_BANDS, weights = NULL, repetition = FALSE){
  ev <- embedding_events(df, emb, bands)
  if(nrow(ev) == 0) return(matrix(0, 0, 0))
  ev$weight <- unname(embedding_cohort_weights(ev)[ev$concept])
  if(!is.null(weights)) ev$weight <- dplyr::coalesce(unname(weights[ev$concept]), ev$weight)
  if(repetition) ev$weight <- ev$weight * (1 + log(ev$days))

  V <- concept_vectors(emb, ev$concept)
  persons <- sort(unique(ev$finngenid))
  n_bands <- length(bands) - 1
  # persons x bands rows, concepts columns, weights as values
  A <- Matrix::sparseMatrix(
    i = (match(ev$finngenid, persons) - 1) * n_bands + ev$band,
    j = match(ev$concept, rownames(V)),
    x = ev$weight,
    dims = c(length(persons) * n_bands, nrow(V))
  )
  B <- as.matrix(A %*% V)
  norm <- sqrt(rowSums(B^2))
  B[norm > 0, ] <- B[norm > 0, ] / norm[norm > 0]
  # each person's bands side by side: rows person1-band1, person1-band2, ...
  P <- matrix(t(B), nrow = length(persons), byrow = TRUE)
  rownames(P) <- persons
  attr(P, "n_bands") <- n_bands
  P
}

# The events person_embeddings() uses: each person's distinct concepts with
# a vector per age band, with the days the person has them there
embedding_events <- function(df, emb, bands = EMBEDDING_AGE_BANDS){
  tibble::tibble(finngenid = as.character(df$finngenid),
                 age = suppressWarnings(as.numeric(df$event_age)),
                 concept = event_concepts(df)) |>
    dplyr::filter(!is.na(age), !is.na(concept), concept %in% emb$id) |>
    dplyr::mutate(band = findInterval(age, bands, rightmost.closed = TRUE),
                  day = floor(age * 365.25)) |>
    dplyr::filter(band >= 1, band < length(bands)) |>
    # the days of each concept in the band (several rows of one visit are one day)
    dplyr::summarise(days = dplyr::n_distinct(day), .by = c(finngenid, band, concept))
}

# The cohort weights of person_embeddings(), log(1 + N / n_c), named by
# concept, of embedding_events()' events (or of an event table, with `emb`)
embedding_cohort_weights <- function(ev, emb = NULL, bands = EMBEDDING_AGE_BANDS){
  if(!is.null(emb)) ev <- embedding_events(ev, emb, bands)
  if(nrow(ev) == 0) return(stats::setNames(numeric(0), character(0)))
  w <- ev |> dplyr::distinct(finngenid, concept) |> dplyr::count(concept)
  stats::setNames(log1p(dplyr::n_distinct(ev$finngenid) / w$n), w$concept)
}

# The persons x persons similarity of person_embeddings(): per age band,
# the cosine of the two persons' band vectors after the average of the
# persons with events in that band is subtracted (centre = TRUE), averaged
# over the bands both have events in. Bands only one of them has don't
# count: otherwise all persons without events in a band (e.g. everyone
# under 60 in the 60+ band) would look alike there, and the similarity
# would mostly find persons of the same age. NA for pairs without a band in
# common.
# With `Q` (another person_embeddings() matrix, of the same bands), the
# persons of P (rows) against those of Q (columns), each band centred on
# the average of Q's persons, so that P's rows score against Q as Q's own
# persons do (the whole cohort against the sample clustered).
embedding_similarity <- function(P, centre = TRUE, Q = NULL){
  square <- is.null(Q)
  if(square) Q <- P
  n_bands <- attr(P, "n_bands")
  if(is.null(n_bands)) n_bands <- attr(Q, "n_bands")
  if(is.null(n_bands)) n_bands <- 1
  dims <- ncol(P) / n_bands
  num <- den <- matrix(0, nrow(P), nrow(Q), dimnames = list(rownames(P), rownames(Q)))
  # the band's rows, centred on `means`, as unit vectors; rows without
  # events in the band zero
  unit <- function(X, has, means){
    if(centre) X[has, ] <- sweep(X[has, , drop = FALSE], 2, means)
    norm <- sqrt(rowSums(X^2))
    U <- X / ifelse(norm > 0, norm, 1)
    U[!has, ] <- 0
    U
  }
  for(b in seq_len(n_bands)){
    cols <- (b - 1) * dims + seq_len(dims)
    Y <- Q[, cols, drop = FALSE]
    has_y <- rowSums(Y != 0) > 0
    if(!any(has_y)) next
    means <- if(centre) colMeans(Y[has_y, , drop = FALSE])
    V <- unit(Y, has_y, means)
    if(square){
      num <- num + tcrossprod(V)
      den <- den + tcrossprod(as.numeric(has_y))
    } else {
      X <- P[, cols, drop = FALSE]
      has_x <- rowSums(X != 0) > 0
      num <- num + tcrossprod(unit(X, has_x, means), V)
      den <- den + tcrossprod(as.numeric(has_x), as.numeric(has_y))
    }
  }
  S <- num / den
  S[den == 0] <- NA
  S
}

# How two persons x persons similarities differ, over the pairs both score:
#   pairs       the number of such pairs
#   agreement   Spearman correlation of the two
#   neighbours  how many of each person's k most similar persons they share,
#               on average (k = the same neighbours)
#   birth_a, birth_b  Spearman correlation of each with how close the pair's
#               birth years are: high means it mostly finds persons of the
#               same age
# `birth_year` is named by finngenid. Used by the Clusters tab's log and
# scripts/compare_similarity.R.
similarity_comparison <- function(a, b, birth_year, k = 5){
  persons <- intersect(rownames(a), rownames(b))
  a <- a[persons, persons]
  b <- b[persons, persons]
  ok <- upper.tri(a) & !is.na(a) & !is.na(b)
  year <- unname(birth_year[persons])
  closeness <- -abs(outer(year, year, "-"))
  spearman <- function(x, y) suppressWarnings(stats::cor(x, y, method = "spearman", use = "complete.obs"))
  top <- function(S){
    diag(S) <- NA
    lapply(seq_len(nrow(S)), function(i) utils::head(order(S[i, ], decreasing = TRUE, na.last = NA), k))
  }
  list(
    pairs      = sum(ok),
    agreement  = spearman(a[ok], b[ok]),
    neighbours = mean(mapply(function(x, y) length(intersect(x, y)), top(a), top(b))),
    birth_a    = spearman(a[ok], closeness[ok]),
    birth_b    = spearman(b[ok], closeness[ok])
  )
}

# What a cluster's persons have in common ####
#
# Diagnoses are grouped to their category for the tables: ICD-10 F2000,
# F209 and F20 differ only in how precisely they were recorded, and listed
# apart they split one condition over several rows, each with too low a
# share. An ICD-10 category is the code's first 3 characters. ICD-9 and
# ICD-8 group on 4: their 3-digit categories are much broader (ICD-9 271
# spans glycogenosis, galactosaemia and lactose malabsorption, which ICD-10
# splits over E73, E74, ...), and their 4-digit ones are about as fine as
# ICD-10's 3-character ones (2713, lactose malabsorption, ~ E73). Codes of
# other vocabularies aren't grouped. diagnosis_group() gives
# "ICD10fi:F20", "ICD9fi:2713", or NA for no group.
SIMILARITY_GROUPED_VOCABULARIES <- c("ICD10fi", "ICD9fi", "ICD8fi")
diagnosis_group <- function(vocabulary, code){
  vocabulary <- as.character(vocabulary)
  code <- toupper(as.character(code))
  len <- ifelse(vocabulary %in% c("ICD9fi", "ICD8fi"), 4L, 3L)
  # as.character(): ifelse() of no codes is logical
  as.character(ifelse(vocabulary %in% SIMILARITY_GROUPED_VOCABULARIES & !is.na(code) & nchar(code) >= len,
                      paste0(vocabulary, ":", substr(code, 1, len)), NA_character_))
}

# The bridge from ICD-9 and ICD-8 to ICD-10: `bridge` (named by concept
# id) gives the ICD-10 category an ICD-9 or ICD-8 diagnosis joins, e.g.
# ICD-9 3320A Parkinson's disease -> G20, so that persons diagnosed before
# 1996 count in the same row as those diagnosed after. It comes from the
# OMOP vocabulary (the server's get_icd_bridge()): the codes are bridged
# when they map to the same standard concept, and only when that leads to
# a single ICD-10 category; a code without such a bridge keeps its own
# group (lactose malabsorption, 2713, has no ICD-10 code on its concept).
# A bridged code shows in the row's "Recorded as" (G20, 3320A).

# person_concepts(): each person's concepts, once, at their first
# occurrence: finngenid, concept, age (years), subcode (code1) and label
# (the concept's name in the embeddings when given, otherwise the event's
# own); and the row the tables count it under: key (the diagnosis group
# with `grouped`, otherwise the concept) and its code. A group is named by
# `group_names` (named by diagnosis_group()) when it has the name; ICD-9
# and ICD-8 diagnoses join an ICD-10 group through `bridge`.
person_concepts <- function(events, emb = NULL, grouped = FALSE, group_names = NULL, bridge = NULL){
  name_of_event <- dplyr::coalesce(dplyr::na_if(as.character(events$name_en), ""),
                                   dplyr::na_if(as.character(events$name_en_top), ""),
                                   as.character(events$code1))
  vocabulary <- if("vocabulary_id" %in% names(events)) as.character(events$vocabulary_id) else rep(NA_character_, nrow(events))
  pc <- tibble::tibble(finngenid = as.character(events$finngenid),
                       concept = event_concepts(events),
                       age = suppressWarnings(as.numeric(events$event_age)),
                       subcode = as.character(events$code1),
                       vocabulary = vocabulary,
                       label = name_of_event) |>
    dplyr::filter(!is.na(concept), nzchar(concept)) |>
    dplyr::arrange(finngenid, concept, age) |>
    dplyr::distinct(finngenid, concept, .keep_all = TRUE) |>
    dplyr::mutate(label = if(is.null(emb)) label
                          else dplyr::coalesce(emb$name[match(concept, emb$id)], label))
  group <- if(grouped) diagnosis_group(pc$vocabulary, pc$subcode) else rep(NA_character_, nrow(pc))
  if(grouped && !is.null(bridge)){
    category <- unname(bridge[pc$concept])
    bridged <- !is.na(group) & pc$vocabulary %in% c("ICD9fi", "ICD8fi") & !is.na(category)
    group[bridged] <- paste0("ICD10fi:", category[bridged])
  }
  group_name <- if(is.null(group_names)) rep(NA_character_, nrow(pc)) else unname(group_names[group])
  if(grouped){
    # ICD-9 and ICD-8 names repeat their 3-digit category ("Disorders of
    # carbohydrate transport and metabolism, Intestinal disaccharidase
    # deficiencies ...[MALABSORPTIO LACTOSI]"): a group is named by the
    # specific part
    old <- !is.na(group) & !startsWith(dplyr::coalesce(group, ""), "ICD10fi:") &
      pc$vocabulary %in% c("ICD9fi", "ICD8fi")
    category <- if(is.null(group_names)) rep(NA_character_, sum(old)) else
      unname(group_names[paste0(pc$vocabulary[old], ":", substr(toupper(pc$subcode[old]), 1, 3))])
    pc$label[old] <- specific_name(pc$label[old], category)
  }
  pc |>
    dplyr::mutate(key   = dplyr::coalesce(group, concept),
                  code  = ifelse(is.na(group), subcode, sub("^[^:]*:", "", group)),
                  label = dplyr::coalesce(group_name, label))
}

# The share of the ICD-9 and ICD-8 diagnoses among `events` that `bridge`
# joins to an ICD-10 category (NA when there are none), for the log.
bridged_share <- function(events, bridge){
  old <- if("vocabulary_id" %in% names(events)) events$vocabulary_id %in% c("ICD9fi", "ICD8fi") else FALSE
  if(!any(old)) return(NA_real_)
  mean(!is.na(unname(bridge[event_concepts(events[old, ])])))
}

# An ICD-9 or ICD-8 name without its category's name in front and its
# Latin term in brackets at the end: "Intestinal disaccharidase
# deficiencies and disaccharide malabsorption".
specific_name <- function(name, category = NA_character_){
  name <- stringr::str_trim(stringr::str_remove(name, "\\s*\\[[^\\]]*\\]\\s*$"))
  prefix <- paste0(category, ", ")
  cut <- !is.na(category) & !is.na(name) & startsWith(name, prefix) & nchar(name) > nchar(prefix)
  name[cut] <- substring(name[cut], nchar(prefix[cut]) + 1)
  name
}

# The codes a table row stands for, most common first, when they aren't
# just the row's own code: "F2000, F209, F20" for the row F20.
row_subcodes <- function(pc, max = 4){
  pc |>
    dplyr::filter(subcode != code | dplyr::n_distinct(subcode) > 1, .by = key) |>
    dplyr::count(key, subcode) |>
    dplyr::arrange(key, dplyr::desc(n), subcode) |>
    dplyr::summarise(subcodes = paste0(paste(utils::head(subcode, max), collapse = ", "),
                                       if(dplyr::n() > max) ", ..." else ""), .by = key)
}

# The events most characteristic of cluster `k`: the concepts whose share of
# persons is most above their share among the other persons of the matrix
# (share_in - share_out), had by at least `min_persons` of the cluster, so
# that a concept a single person has doesn't top the list. `cluster` is
# named by finngenid (cluster_persons()). Returns the top `top` with
# concept, code, label, n_in, share_in, share_out and age (the median age at
# first occurrence in the cluster).
characteristic_events <- function(events, cluster, k, emb = NULL, top = 10, min_persons = 2,
                                  grouped = FALSE, group_names = NULL, bridge = NULL){
  members <- names(cluster)[cluster == k]
  others  <- setdiff(names(cluster), members)
  pc <- person_concepts(events[events$finngenid %in% names(cluster), ], emb, grouped, group_names, bridge)
  # a person counts once per row, at the first of its codes
  pc |>
    dplyr::summarise(age = suppressWarnings(min(age, na.rm = TRUE)), code = dplyr::first(code),
                     label = dplyr::first(label), .by = c(key, finngenid)) |>
    dplyr::mutate(age = ifelse(is.finite(age), age, NA_real_)) |>
    dplyr::summarise(
      n_in  = sum(finngenid %in% members),
      n_out = sum(finngenid %in% others),
      age   = stats::median(age[finngenid %in% members], na.rm = TRUE),
      code  = dplyr::first(code[finngenid %in% members]),
      label = dplyr::first(label),
      .by = key
    ) |>
    dplyr::left_join(row_subcodes(pc[pc$finngenid %in% members, ]), by = "key") |>
    dplyr::rename(concept = key) |>
    dplyr::mutate(share_in  = n_in / length(members),
                  share_out = n_out / max(1, length(others))) |>
    dplyr::filter(n_in >= min(min_persons, length(members)), share_in > share_out) |>
    dplyr::arrange(dplyr::desc(share_in - share_out), dplyr::desc(n_in)) |>
    utils::head(top)
}

# The theme of cluster `k` by the concept embeddings: the direction from the
# average person of the matrix to the average person of the cluster (each
# person's events over their whole life, person_embeddings() with one age
# band), and the cluster's concepts closest to it (cosine). Unlike
# characteristic_events() it finds what the cluster has in common even when
# its persons share no single code, e.g. different coronary procedures.
# Concepts fewer than `min_persons` of the cluster have are left out, as in
# characteristic_events(), and so are those fewer than `min_share` of it
# have: close in wording to the theme but (nearly) absent from the cluster,
# they said nothing about it (elbow MRI for a cluster of men). With embeddings made from the names, "closest"
# is partly closest in wording (bladder catheterisation next to cardiac
# catheterisation). `weights` and `repetition` as in person_embeddings(). Returns the top `top` with concept, code, label, n_in,
# share_in and closeness.
cluster_theme <- function(events, cluster, k, emb, top = 10, min_persons = 2, min_share = 0.05,
                          weights = NULL, repetition = FALSE, grouped = FALSE, group_names = NULL,
                          bridge = NULL){
  members <- names(cluster)[cluster == k]
  ev <- events[events$finngenid %in% names(cluster), ]
  P <- person_embeddings(ev, emb, bands = c(0, Inf), weights = weights, repetition = repetition)
  inside <- rownames(P) %in% members
  if(!any(inside) || all(inside)) return(NULL)
  direction <- colMeans(P[inside, , drop = FALSE]) - colMeans(P)
  direction <- direction / sqrt(sum(direction^2))
  pc <- person_concepts(ev[ev$finngenid %in% members, ], emb, grouped, group_names, bridge) |>
    dplyr::filter(concept %in% emb$id)
  if(nrow(pc) == 0) return(NULL)
  V <- concept_vectors(emb, unique(pc$concept))
  pc$closeness <- as.numeric(V %*% direction)[match(pc$concept, rownames(V))]
  # a group is as close as its closest code, and has its persons once
  rows <- pc |>
    dplyr::summarise(n_in = dplyr::n_distinct(finngenid), closeness = max(closeness),
                     code = dplyr::first(code), label = dplyr::first(label), .by = key) |>
    dplyr::filter(n_in >= min(min_persons, length(members)),
                  n_in >= min_share * length(members))
  if(nrow(rows) == 0) return(NULL)
  rows |>
    dplyr::left_join(row_subcodes(pc), by = "key") |>
    dplyr::rename(concept = key) |>
    dplyr::mutate(share_in = n_in / length(members)) |>
    dplyr::arrange(dplyr::desc(closeness)) |>
    utils::head(top)
}

#
# Clustering (the "Clusters" tab)
#
# Persons are clustered hierarchically on distance = 1 - similarity. Pairs
# that are not comparable (NA) count as maximally distant.
#

similarity_distance <- function(sim){
  d <- 1 - sim
  d[is.na(d)] <- 1
  d[d < 0] <- 0
  diag(d) <- 0
  (d + t(d)) / 2    # guard against floating-point asymmetry
}

# Silhouette width of every person for a given clustering (a named or
# positional integer vector), from a full distance matrix. Persons in
# single-person clusters get 0.
silhouette_widths <- function(d, cluster){
  ks <- sort(unique(cluster))
  own <- match(cluster, ks)
  # mean distance from every person to every cluster (self excluded: the
  # diagonal is 0). d is symmetric, so the sums of its rows by cluster are
  # those of its columns; rowsum() adds them up without copying d.
  sums <- t(rowsum(d, own, reorder = TRUE))
  size <- tabulate(own, length(ks))
  n <- matrix(size, nrow = length(cluster), ncol = length(ks), byrow = TRUE)
  n[cbind(seq_along(cluster), own)] <- n[cbind(seq_along(cluster), own)] - 1
  mean_to <- ifelse(n > 0, sums / n, NA_real_)
  a <- mean_to[cbind(seq_along(cluster), own)]
  mean_to[cbind(seq_along(cluster), own)] <- NA
  b <- if(length(ks) < 2) rep(NA_real_, length(cluster))
       else do.call(pmin, c(lapply(seq_along(ks), function(j) mean_to[, j]), na.rm = TRUE))
  s <- (b - a) / pmax(a, b)
  s[is.na(s) | tabulate(own)[own] == 1] <- 0
  s
}

# Hierarchical clustering of a full similarity matrix. k = NULL picks the
# number of clusters (2..max_k) with the highest mean silhouette width.
# Clusters are numbered 1, 2, ... in the order they appear along the
# dendrogram, so they read left to right in the matrix.
# Returns list(order = persons in dendrogram order, cluster = named integer
# vector, k, silhouette = mean width, silhouettes = mean width per tried k).
cluster_persons <- function(sim, k = NULL, max_k = 12, method = "average"){
  persons <- rownames(sim)
  n <- length(persons)
  d <- similarity_distance(sim)
  hc <- stats::hclust(stats::as.dist(d), method = method)
  ord <- persons[hc$order]

  cut_ordered <- function(k){
    cl <- stats::cutree(hc, k = k)[ord]
    relabel <- match(cl, unique(cl))   # number by first appearance
    stats::setNames(relabel, ord)[persons]
  }

  ks <- if(is.null(k)) seq(2, max(2, min(max_k, n - 1))) else k
  ks <- ks[ks >= 1 & ks <= n]
  sil <- vapply(ks, function(k) if(k < 2) 0 else mean(silhouette_widths(d, cut_ordered(k))), 0)
  best <- if(is.null(k)) ks[which.max(sil)] else k
  list(
    order       = ord,
    cluster     = cut_ordered(best),
    k           = best,
    silhouette  = sil[match(best, ks)],
    silhouettes = stats::setNames(sil, ks),
    tree        = hc
  )
}

# Leiden clustering (Traag, Waltman & van Eck 2019), an alternative to the
# hierarchical clustering above: hierarchical clustering always returns a
# tree to cut, however little structure there is, and an early wrong merge
# is never undone. Here each person is linked to their `neighbours` most
# similar persons, and each link weighted by the share of those neighbours
# the two have in common (shared nearest neighbours, Jaccard), which makes
# the weights independent of the scale of the scores (the age-adjusted
# ones can be negative). Leiden splits the graph into communities, more of
# them the higher the resolution.
#
# Not comparable pairs (NA) rank below every comparable one, so they are
# neighbours only of a person with too few comparable ones.
similarity_knn_graph <- function(sim, neighbours = 15){
  n <- nrow(sim)
  k <- min(neighbours, n - 1)
  s <- sim
  lowest <- suppressWarnings(min(s, na.rm = TRUE))
  s[is.na(s)] <- if(is.finite(lowest)) lowest - 1 else 0
  diag(s) <- -Inf
  # each row's k highest, highest first (ties by position, as order() has
  # them): a partial sort finds the k-th highest, and only those at least
  # as high are sorted
  top <- function(x){
    kth <- -sort(-x, partial = k)[k]
    above <- which(x >= kth)
    above[order(x[above], decreasing = TRUE)][seq_len(k)]
  }
  nn <- matrix(t(apply(s, 1, top)), n)
  rm(s)
  # each person's neighbourhood, themselves included
  A <- Matrix::sparseMatrix(i = c(rep(seq_len(n), k), seq_len(n)), j = c(as.vector(nn), seq_len(n)),
                            x = 1, dims = c(n, n))
  # the links, each once, in the order they are first met
  from <- rep(seq_len(n), k)
  to <- as.vector(nn)
  lo <- pmin(from, to)
  hi <- pmax(from, to)
  first <- !duplicated(lo * (n + 1) + hi)
  edges <- cbind(lo[first], hi[first])
  # the neighbours the two ends of each link have in common, from the rows
  # of the links only (all of tcrossprod(A) is n x n)
  common <- Matrix::rowSums(A[edges[, 1], , drop = FALSE] * A[edges[, 2], , drop = FALSE])
  g <- igraph::make_empty_graph(n, directed = FALSE)
  g <- igraph::add_edges(g, as.vector(t(edges)), weight = common / (2 * (k + 1) - common))
  igraph::V(g)$name <- rownames(sim)
  g
}

# The resolutions tried: from a few large communities to many small ones
LEIDEN_RESOLUTIONS <- exp(seq(log(0.001), log(5), length.out = 50))

# Leiden clustering of a full similarity matrix, returned as
# cluster_persons() returns: k = NULL picks the number of clusters (2..max_k)
# with the highest mean silhouette width. Leiden has no k, only a
# resolution, so the partitions of all LEIDEN_RESOLUTIONS are made and, for
# each number of clusters found, the one with the best silhouette is kept
# (`partitions`, named by k, for label_agreement()). A k no resolution gives
# exactly gets the closest one found. Clusters are numbered by size, from
# the largest, placed so that similar clusters are next to each other, and
# within a cluster the persons run from the most to the least typical.
# `tree` is NULL; `resolution` is the chosen partition's.
# `partitions`: leiden_partitions() of sim, when made already (they don't
# depend on k, so changing the number of clusters needn't make them again).
cluster_persons_leiden <- function(sim, k = NULL, max_k = 12, neighbours = 15, seed = 1, partitions = NULL){
  if(is.null(partitions)) partitions <- leiden_partitions(sim, neighbours = neighbours, seed = seed)
  leiden_choose(sim, partitions$runs, k, max_k)
}

# The Leiden partitions of the neighbour graph `g` (similarity_knn_graph()
# of sim, made here when not given) at every one of LEIDEN_RESOLUTIONS, each
# with its number of clusters and mean silhouette width: list(runs, g).
leiden_partitions <- function(sim, neighbours = 15, seed = 1, g = NULL){
  n <- nrow(sim)
  d <- similarity_distance(sim)
  if(is.null(g)) g <- similarity_knn_graph(sim, neighbours)
  # neighbouring resolutions often give the same partition: its silhouette
  # is computed once
  seen <- list()
  runs <- lapply(LEIDEN_RESOLUTIONS, function(r){
    # seeded without touching the session's random numbers (withr)
    p <- withr::with_seed(seed,
      igraph::cluster_leiden(g, objective_function = "modularity", weights = igraph::E(g)$weight,
                             resolution = r, n_iterations = -1)$membership)
    nk <- length(unique(p))
    key <- paste(p, collapse = ",")
    sil <- seen[[key]]
    if(is.null(sil)){
      sil <- if(nk < 2 || nk >= n) NA_real_ else mean(silhouette_widths(d, p))
      seen[[key]] <<- sil
    }
    list(p = p, k = nk, r = r, sil = sil)
  })
  list(runs = runs, g = g)
}

# The partition of leiden_partitions()' runs cluster_persons_leiden()
# returns, numbered and ordered.
leiden_choose <- function(sim, runs, k = NULL, max_k = 12){
  persons <- rownames(sim)
  n <- length(persons)
  ks  <- vapply(runs, `[[`, 0L, "k")
  sil <- vapply(runs, `[[`, 0, "sil")
  # the best partition of each number of clusters
  best_of <- function(nk){
    i <- which(ks == nk)
    i[which.max(replace(sil[i], is.na(sil[i]), -Inf))]
  }
  found <- sort(unique(ks[ks >= 2 & ks <= max(max_k, if(is.null(k)) 0 else k)]))
  partitions <- stats::setNames(lapply(found, function(nk) stats::setNames(runs[[best_of(nk)]]$p, persons)), found)
  sils <- stats::setNames(vapply(found, function(nk) sil[best_of(nk)], 0), found)

  chosen <- if(!is.null(k)) {
    near <- which(abs(ks - k) == min(abs(ks - k)))
    near[which.max(replace(sil[near], is.na(sil[near]), -Inf))]
  } else if(length(found) > 0) best_of(found[which.max(sils)])
  else which.min(abs(ks - 2))
  p <- runs[[chosen]]$p

  # number the clusters by size and place similar ones next to each other
  sizes <- table(p)
  by_size <- as.integer(names(sizes))[order(-sizes, as.integer(names(sizes)))]
  number <- match(p, by_size)
  nk <- length(by_size)
  cluster_order <- if(nk > 2) {
    # mean distance between the members of every two clusters, from each
    # person's sums by cluster (the matrix of distances isn't made)
    sums <- group_row_sums(sim, number, nk, f = function(x){
      x <- 1 - x; x[is.na(x)] <- 1; x[x < 0] <- 0; x })$sum
    size <- tabulate(number, nk)
    between <- rowsum(sums, number, reorder = TRUE) / outer(size, size)
    stats::hclust(stats::as.dist((between + t(between)) / 2), method = "average")$order
  } else seq_len(nk)
  number <- match(number, cluster_order)
  cluster <- stats::setNames(as.integer(number), persons)
  typical <- cluster_typicality(sim, cluster)
  ord <- persons[order(cluster, -replace(typical, is.na(typical), -Inf))]
  # numbered along the order, as cluster_persons() does
  cluster <- stats::setNames(match(cluster, unique(cluster[ord])), persons)

  list(
    order       = ord,
    cluster     = cluster,
    k           = runs[[chosen]]$k,
    silhouette  = if(is.na(sil[chosen])) 0 else sil[chosen],
    silhouettes = if(is.null(k)) sils else stats::setNames(if(is.na(sil[chosen])) 0 else sil[chosen], runs[[chosen]]$k),
    tree        = NULL,
    partitions  = partitions,
    resolution  = runs[[chosen]]$r,
    typicality  = typical
  )
}

# The clustering methods of the Clusters tab
# The neighbour graph of similarity_knn_graph() laid out for drawing
# (Fruchterman-Reingold, edges pulling by their weight; seeded, so the same
# matrix gives the same picture): x and y scaled to 0..1, in the order of
# rownames(sim), and the edges as 1-based index pairs with their weights.
# `g`: the graph, when made already.
similarity_graph_layout <- function(sim, neighbours = 15, seed = 1, g = NULL){
  if(is.null(g)) g <- similarity_knn_graph(sim, neighbours)
  xy <- withr::with_seed(seed, igraph::layout_with_fr(g, weights = igraph::E(g)$weight))
  unit <- function(v){ r <- range(v); if(diff(r) > 0) (v - r[1]) / diff(r) else rep(0.5, length(v)) }
  ends <- igraph::ends(g, igraph::E(g), names = FALSE)
  list(x = unit(xy[, 1]), y = unit(xy[, 2]),
       from = ends[, 1], to = ends[, 2], weight = igraph::E(g)$weight)
}

CLUSTERING_METHODS <- c(ward = "Ward", leiden = "Leiden")

# `partitions`: Leiden's (leiden_partitions()), when made already.
cluster_similarity <- function(sim, k = NULL, method = "ward", partitions = NULL){
  cl <- if(identical(method, "leiden")) cluster_persons_leiden(sim, k = k, partitions = partitions)
        else cluster_persons(sim, k = k, method = "ward.D2")
  cl$clustering <- if(identical(method, "leiden")) "leiden" else "ward"
  cl
}

# Each person's sums of scores to the members of each group (1..m), and the
# number of scores summed (NA ones are left out): list(sum, n), persons x
# groups, in the order of rownames(sim). sim is symmetric, so a person's
# column holds their scores: taken a block of columns at a time, so the
# whole matrix is never copied. `f` transforms a block's scores first.
group_row_sums <- function(sim, group, m = max(group), f = NULL, block = 2000){
  n <- nrow(sim)
  S <- N <- matrix(0, n, m)
  # rowsum() leaves out groups no one is in: a column of zeros for them
  present <- sort(unique(group))
  size <- tabulate(group, m)[present]
  for(start in seq(1, n, by = block)){
    J <- start:min(n, start + block - 1)
    x <- sim[, J, drop = FALSE]
    if(!is.null(f)) x <- f(x)
    S[J, present] <- t(rowsum(x, group, reorder = TRUE, na.rm = TRUE))
    N[J, present] <- if(anyNA(x)) t(rowsum((!is.na(x)) + 0, group, reorder = TRUE))
                     else matrix(size, length(J), length(present), byrow = TRUE)
  }
  list(sum = S, n = N)
}

# The sums of group_row_sums() over the persons' own cluster, less their
# score with themselves: list(sum, n, own = cluster index, ks = clusters).
own_cluster_sums <- function(sim, cluster){
  ks <- sort(unique(cluster))
  own <- match(cluster, ks)
  s <- group_row_sums(sim, own, length(ks))
  self <- diag(sim)
  known <- !is.na(self)
  i <- cbind(seq_along(own), own)
  s$sum[i] <- s$sum[i] - ifelse(known, self, 0)
  s$n[i]   <- s$n[i] - known
  c(s, list(own = own, ks = ks))
}

# How typical each person is of their own cluster: mean similarity to the
# other members (NA pairs ignored; single-person clusters get NA).
cluster_typicality <- function(sim, cluster){
  cluster <- cluster[rownames(sim)]
  s <- own_cluster_sums(sim, cluster)
  i <- cbind(seq_along(s$own), s$own)
  typical <- s$sum[i] / s$n[i]    # NaN when all the pairs are NA, as mean() gives
  typical[tabulate(s$own)[s$own] == 1] <- NA
  stats::setNames(typical, rownames(sim))
}

# Standard deviation of the scores above the diagonal (NA ones left out);
# sim is symmetric, so those are half of the scores off the diagonal. A
# block of columns at a time; `centre`: about their mean, which keeps the
# sums of squares accurate.
upper_sd <- function(sim, centre = 0, block = 2000){
  n <- nrow(sim)
  total <- squares <- count <- 0
  for(start in seq(1, n, by = block)){
    J <- start:min(n, start + block - 1)
    x <- sim[, J, drop = FALSE] - centre
    x[cbind(J, seq_along(J))] <- NA    # the diagonal
    total <- total + sum(x, na.rm = TRUE)
    squares <- squares + sum(x^2, na.rm = TRUE)
    count <- count + sum(!is.na(x))
  }
  total <- total / 2; squares <- squares / 2; count <- count / 2
  if(count < 2) NA_real_ else sqrt((squares - total^2 / count) / (count - 1))
}

# One row per cluster: size, mean similarity within the cluster and to
# everyone outside it, their difference in standard deviations of all the
# pairwise similarities (`separation`: the raw scores sit in a narrow band,
# so the difference alone says little), and optionally the members'
# birth-year range.
cluster_summary <- function(sim, cluster, birth_year = NULL){
  cluster <- cluster[rownames(sim)]
  s <- own_cluster_sums(sim, cluster)
  # sums and counts between every two clusters
  T <- rowsum(s$sum, s$own, reorder = TRUE)
  N <- rowsum(s$n, s$own, reorder = TRUE)
  spread <- upper_sd(sim, centre = sum(T) / sum(N))
  within  <- unname(diag(T) / diag(N))
  between <- unname((rowSums(T) - diag(T)) / (rowSums(N) - diag(N)))
  purrr::map_dfr(seq_along(s$ks), function(j){
    inside <- s$own == j
    row <- tibble::tibble(
      cluster = s$ks[j],
      persons = sum(inside),
      within  = within[j],
      between = between[j]
    )
    row$separation <- (row$within - row$between) / spread
    if(!is.null(birth_year)){
      by <- birth_year[names(cluster)[inside]]
      row$born_from   <- suppressWarnings(min(by, na.rm = TRUE))
      row$born_median <- stats::median(by, na.rm = TRUE)
      row$born_to     <- suppressWarnings(max(by, na.rm = TRUE))
    }
    row
  }) |>
    dplyr::mutate(dplyr::across(c(within, between, separation), ~ifelse(is.nan(.x) | is.infinite(.x), NA_real_, .x)))
}

#
# Age adjustment
#
# Similarity falls off smoothly with the difference in birth years (persons
# born far apart share few observable ages, and lived them in different
# register eras), so clustering the raw scores mostly recovers birth cohorts.
# expected_similarity() estimates, for every pair, the similarity expected
# from their birth years alone: the mean score of pairs in the same bin of
# (mean birth year, birth-year gap), smoothed with loess. Clustering then
# uses the difference from that expectation.
#

# Birth-year bin of a pair; kept trivial so www/similarity.js can compute
# the same key (floor, not round: R's round() rounds half to even).
age_pair_bin <- function(b1, b2){
  list(mid = 2 * floor((b1 + b2) / 4), gap = abs(b1 - b2))
}

# The scores of the pairs of persons summed by the groups the two are in
# (birth years, sexes): `group` is each person's group, 1..m or NA. Returns
# list(sum, n, pairs) of m x m matrices over the pairs of different persons
# with a score (sum, n) and all of them (pairs), each pair counted once
# (in [a, b] and [b, a] alike), and total and total_n over everyone. sim is
# taken to be symmetric. Grouping the n^2 scores with rowsum() instead of
# listing the pairs: of 11,681 persons, listing the 68 million pairs took
# two minutes in the Sandbox.
group_pair_sums <- function(sim, group, m){
  n <- nrow(sim)
  g <- ifelse(is.na(group), m + 1L, group)
  has_na <- anyNA(sim)
  s <- sim
  if(has_na) s[is.na(s)] <- 0
  diag(s) <- 0
  by_group <- function(x){
    r <- rowsum(t(rowsum(x, g, reorder = TRUE)), g, reorder = TRUE)
    out <- matrix(0, m + 1, m + 1)
    groups <- as.integer(rownames(r))
    out[groups, groups] <- r
    out[seq_len(m), seq_len(m), drop = FALSE]
  }
  sums <- by_group(s)
  total <- sum(s)
  rm(s)
  sizes <- tabulate(group[!is.na(group)], m)
  pairs <- outer(sizes, sizes)
  diag(pairs) <- sizes * (sizes - 1)
  if(has_na){
    known <- !is.na(sim) + 0
    diag(known) <- 0
    counts <- by_group(known)
    total_n <- sum(known)
    rm(known)
  } else {
    counts <- pairs
    total_n <- n * (n - 1)
  }
  # the pairs within a group are in its diagonal twice
  half <- function(x){ diag(x) <- diag(x) / 2; x }
  list(sum = half(sums), n = half(counts), pairs = half(pairs), total = total / 2, total_n = total_n / 2)
}

# Returns list(expected = matrix like sim, grid = tibble(mid, gap, expected),
# mean = mean score over all pairs). Pairs with an unknown birth year get
# the overall mean. The scores are summed by the persons' birth years
# (group_pair_sums()), and the pairs of two birth years go to one bin.
expected_similarity <- function(sim, birth_year, span = 0.5){
  persons <- rownames(sim)
  by  <- unname(birth_year[persons])
  n   <- length(persons)
  years <- sort(unique(by[!is.na(by)]))
  m   <- length(years)
  p   <- group_pair_sums(sim, match(by, years), m)
  overall <- p$total / p$total_n
  if(is.nan(overall)) overall <- 0

  # the year pairs (a <= b) with any pair of persons, and their bins
  yp <- which(upper.tri(p$pairs, diag = TRUE) & p$pairs > 0, arr.ind = TRUE)
  bin <- age_pair_bin(years[yp[, 1]], years[yp[, 2]])
  grid <- tibble::tibble(mid = bin$mid, gap = bin$gap, s = p$sum[yp], k = p$n[yp]) |>
    dplyr::group_by(mid, gap) |>
    dplyr::summarise(n = sum(k), mean = sum(s) / sum(k), .groups = "drop")
  grid$expected <- overall
  fit_bins <- grid[grid$n > 0, ]
  if(nrow(fit_bins) >= 10 && dplyr::n_distinct(fit_bins$mid) >= 2 && dplyr::n_distinct(fit_bins$gap) >= 2){
    fit <- tryCatch(
      suppressWarnings(stats::loess(mean ~ mid + gap, data = fit_bins, weights = n,
                                    span = span, degree = 1,
                                    control = stats::loess.control(surface = "direct"))),
      error = function(e) NULL
    )
    if(!is.null(fit)){
      e <- suppressWarnings(stats::predict(fit, newdata = grid))
      e[is.na(e)] <- overall
      # unnamed: predict() names it, and a named vector sent to the browser
      # (the Clusters tab) makes jsonlite warn
      grid$expected <- unname(pmin(pmax(e, 0), 1))
    }
  }

  # the expected score of every two birth years (the unknown one last,
  # with the overall mean), spread to the persons
  X <- matrix(overall, m + 1, m + 1)
  if(m > 0){
    all_years <- expand.grid(a = seq_len(m), b = seq_len(m))
    b <- age_pair_bin(years[all_years$a], years[all_years$b])
    v <- grid$expected[match(paste(b$mid, b$gap), paste(grid$mid, grid$gap))]
    X[seq_len(m), seq_len(m)] <- ifelse(is.na(v), overall, v)
  }
  idx <- match(by, years)
  idx[is.na(idx)] <- m + 1L
  E <- X[idx, idx, drop = FALSE]
  dimnames(E) <- dimnames(sim)
  diag(E) <- overall
  list(expected = E, grid = dplyr::select(grid, mid, gap, expected), mean = overall)
}

# Similarity relative to what the birth years predict, shifted back by the
# cohort mean so values stay on the familiar scale. The diagonal is kept.
age_adjusted_similarity <- function(sim, expected){
  adj <- sim - expected$expected + expected$mean
  diag(adj) <- diag(sim)
  adj
}

#
# Sex adjustment
#
# Codes only one sex can have (prostate, gynaecology, mammography, ...) make
# pairs of the same sex more alike, so clustering the scores tends to split
# the cohort by sex. sex_effect() is how much the mean score of each kind of
# pair (both female, both male, one of each) differs from the mean of all
# pairs; the adjustment subtracts it, so that the three kinds have the same
# mean. Applied after the age adjustment, on its scores, when both are on.
# Pairs with an unknown sex are left as they are.
#

SEX_PAIRS <- c("ff", "mm", "fm")

# kind of pair from two sexes ("female", "male" or NA): "ff", "mm", "fm" or NA
sex_pair <- function(s1, s2){
  ifelse(is.na(s1) | is.na(s2), NA_character_,
         ifelse(s1 != s2, "fm", ifelse(s1 == "female", "ff", "mm")))
}

# list(offset = named c(ff, mm, fm), sex = each person's sex as 1 (female),
# 2 (male) or NA). A kind of pair the cohort doesn't have gets offset 0. The
# scores are summed by sex (group_pair_sums()), not listed pair by pair.
sex_effect <- function(sim, sex){
  sx <- if(is.null(sex)) rep(NA_character_, nrow(sim)) else unname(sex[rownames(sim)])
  code <- match(sx, c("female", "male"))
  p <- group_pair_sums(sim, code, 2L)
  overall <- p$total / p$total_n
  kinds <- list(ff = c(1, 1), mm = c(2, 2), fm = c(1, 2))
  offset <- vapply(SEX_PAIRS, function(k){
    ab <- kinds[[k]]
    n <- p$n[ab[1], ab[2]]
    if(is.nan(overall) || n == 0) 0 else p$sum[ab[1], ab[2]] / n - overall
  }, 0)
  list(offset = offset, sex = code)
}

# The scores less their kind of pair's offset; the diagonal is kept.
sex_adjusted_similarity <- function(sim, sex, effect = sex_effect(sim, sex)){
  # the offset of every two sexes, the unknown one (3) with none
  L <- matrix(0, 3, 3)
  L[1, 1] <- effect$offset[["ff"]]
  L[2, 2] <- effect$offset[["mm"]]
  L[1, 2] <- L[2, 1] <- effect$offset[["fm"]]
  idx <- effect$sex
  idx[is.na(idx)] <- 3L
  adj <- sim - L[idx, idx, drop = FALSE]
  diag(adj) <- diag(sim)
  adj
}

# The scores the clusters are made from: `sim` age-adjusted (with
# `expected`, from expected_similarity()) and/or sex-adjusted (with `sex`,
# named by person). With the sex adjustment, attribute "sex_offset" holds
# sex_effect()'s offsets, for the browser.
similarity_basis <- function(sim, expected = NULL, sex = NULL, adjust_age = FALSE, adjust_sex = FALSE){
  basis <- if(adjust_age) age_adjusted_similarity(sim, expected) else sim
  if(adjust_sex){
    effect <- sex_effect(basis, sex)
    basis <- sex_adjusted_similarity(basis, sex, effect)
    attr(basis, "sex_offset") <- effect$offset
  }
  basis
}

#
# The whole cohort ####
#
# A cohort larger than the sample clustered (the Persons menu, in
# server.R) can be clustered whole: each person not in the sample is scored
# against the sample, as the sample's persons are against each other, and
# joins the cluster most of their ASSIGN_NEIGHBOURS most similar sampled
# persons are in. Done in chunks, so the memory needed grows with the
# sample, not with the cohort.
#

# as many as the neighbours of the graph Leiden clusters (similarity_knn_graph())
ASSIGN_NEIGHBOURS <- 15
# the persons scored at a time
ASSIGN_CHUNK <- 2000

# similarity_basis() of a rectangle of scores, persons not in the sample
# (rows) against the sample (columns): `expected` and `sex_offset` are the
# sample's (expected_similarity(), the "sex_offset" attribute of its
# basis), so a pair is adjusted as a pair of sampled persons of the same
# birth years and sexes is. A pair of birth years the sample has no pair of
# gets the sample's mean.
similarity_basis_between <- function(S, birth_rows, birth_cols, sex_rows = NULL, sex_cols = NULL,
                                     expected = NULL, sex_offset = NULL,
                                     adjust_age = FALSE, adjust_sex = FALSE){
  if(adjust_age && !is.null(expected)){
    b1 <- rep(unname(birth_rows), times = length(birth_cols))
    b2 <- rep(unname(birth_cols), each = length(birth_rows))
    bin <- age_pair_bin(b1, b2)
    e <- expected$grid$expected[match(paste(bin$mid, bin$gap), paste(expected$grid$mid, expected$grid$gap))]
    e[is.na(e)] <- expected$mean
    S <- S - matrix(e, nrow(S)) + expected$mean
  }
  if(adjust_sex && !is.null(sex_offset)){
    sr <- if(is.null(sex_rows)) rep(NA_character_, nrow(S)) else unname(sex_rows)
    sc <- if(is.null(sex_cols)) rep(NA_character_, ncol(S)) else unname(sex_cols)
    off <- unname(sex_offset[outer(sr, sc, sex_pair)])
    off[is.na(off)] <- 0
    S <- S - matrix(off, nrow(S))
  }
  S
}

# The cluster of each row of `S` (scores against the sample, columns named
# by sampled person): the cluster most of the row's `neighbours` most
# similar sampled persons are in, of a tie the one they are more similar
# to in sum. NA scores don't count; a row without any gets NA. Returns
# list(cluster = named integer, score = the mean score to the neighbours in
# that cluster, for ordering the members).
assign_to_clusters <- function(S, cluster, neighbours = ASSIGN_NEIGHBOURS){
  cl <- unname(cluster[colnames(S)])
  ks <- sort(unique(cl[!is.na(cl)]))
  ci <- match(cl, ks)
  out <- rep(NA_integer_, nrow(S))
  score <- rep(NA_real_, nrow(S))
  for(i in seq_len(nrow(S))){
    s <- S[i, ]
    ok <- which(!is.na(s) & !is.na(ci))
    if(length(ok) == 0) next
    nn <- ok[order(s[ok], decreasing = TRUE)[seq_len(min(neighbours, length(ok)))]]
    votes <- tabulate(ci[nn], length(ks))
    top <- which(votes == max(votes))
    if(length(top) > 1) top <- top[which.max(vapply(top, function(t) sum(s[nn][ci[nn] == t]), 0))]
    out[i] <- ks[top]
    score[i] <- mean(s[nn][ci[nn] == top])
  }
  list(cluster = stats::setNames(as.integer(out), rownames(S)), score = stats::setNames(score, rownames(S)))
}

# The observation windows (observation_windows()) of two sets of persons
# in one; a sub-category one set doesn't have is unbounded for its persons
combine_windows <- function(a, b){
  if(is.null(a) || is.null(b)) return(NULL)
  categories <- union(colnames(a$lo), colnames(b$lo))
  widen <- function(lo){
    m <- matrix(-Inf, nrow(lo), length(categories), dimnames = list(rownames(lo), categories))
    m[, colnames(lo)] <- lo
    m
  }
  keep <- !rownames(b$lo) %in% rownames(a$lo)
  list(lo = rbind(widen(a$lo), widen(b$lo)[keep, , drop = FALSE]),
       hi = c(a$hi, b$hi[!names(b$hi) %in% names(a$hi)]))
}

# " (birth-year-adjusted)", " (sex-adjusted)", " (birth-year- and sex-adjusted)" or ""
adjustment_label <- function(age, sex, brackets = TRUE){
  label <- if(isTRUE(age) && isTRUE(sex)) "birth-year- and sex-adjusted" else if(isTRUE(age)) "birth-year-adjusted" else
    if(isTRUE(sex)) "sex-adjusted" else ""
  if(nzchar(label) && brackets) paste0(" (", label, ")") else label
}

# Share of the birth-year variance explained by the clusters (eta squared):
# near 1 means the clusters are essentially birth cohorts.
birth_year_explained <- function(cluster, birth_year){
  by <- birth_year[names(cluster)]
  ok <- !is.na(by)
  by <- by[ok]
  cl <- cluster[ok]
  total <- sum((by - mean(by))^2)
  if(length(by) < 2 || total == 0) return(NA_real_)
  within <- sum(tapply(by, cl, function(x) sum((x - mean(x))^2)))
  1 - within / total
}

#
# Agreement with known groups
#
# When the uploaded cohort file has a COHORT_NAME column (e.g. two known
# cohorts combined into one file), the clusters can be checked against it.
#

# One label per person from the file's FINNGENID and COHORT_NAME columns: a
# person listed under several names gets them all, joined by " + ", and is
# named in attribute "several". NULL when there are fewer than two distinct
# labels.
cohort_labels <- function(ids, names){
  ok <- !is.na(ids) & !is.na(names) & names != ""
  if(!any(ok)) return(NULL)
  pairs <- unique(data.frame(id = ids[ok], name = as.character(names[ok])))
  labels <- tapply(pairs$name, pairs$id, function(x) paste(sort(x), collapse = " + "))
  n_names <- tapply(pairs$name, pairs$id, length)
  labels <- stats::setNames(as.character(labels), names(labels))
  if(length(unique(labels)) < 2) return(NULL)
  attr(labels, "several") <- names(n_names)[n_names > 1]
  labels
}

# Adjusted Rand index of two groupings of the same persons: 1 = the same
# groups, 0 = no better than chance (slightly negative is possible).
adjusted_rand <- function(a, b){
  tab <- table(a, b)
  pairs <- function(x) sum(as.numeric(x) * (as.numeric(x) - 1) / 2)
  index <- pairs(tab)
  rows <- pairs(rowSums(tab))
  cols <- pairs(colSums(tab))
  expected <- rows * cols / pairs(sum(tab))
  top <- (rows + cols) / 2
  if(top == expected) return(NA_real_)
  (index - expected) / (top - expected)
}

# Cramér's V of two groupings of the same persons (NA left out): how
# strongly knowing one tells the other, 0 = not at all, 1 = completely,
# whatever the number of groups (unlike the adjusted Rand index, which stays
# low when 10 clusters are compared with 2 sexes even if every cluster is of
# one sex). Bias-corrected (Bergsma 2013): the plain V of two unrelated
# groupings is well above 0 when there are many groups for the persons
# (about 0.3 for 10 clusters × 5 quintiles of 100 persons), this one is
# about 0. NA when either has fewer than 2 groups.
cramers_v <- function(a, b){
  keep <- !is.na(a) & !is.na(b)
  tab <- table(a[keep], b[keep])
  tab <- tab[rowSums(tab) > 0, colSums(tab) > 0, drop = FALSE]
  n <- sum(tab); r <- nrow(tab); k <- ncol(tab)
  if(r < 2 || k < 2 || n < 3) return(NA_real_)
  expected <- outer(rowSums(tab), colSums(tab)) / n
  phi2 <- sum((tab - expected)^2 / expected) / n
  phi2 <- max(0, phi2 - (k - 1) * (r - 1) / (n - 1))
  rc <- r - (r - 1)^2 / (n - 1)
  kc <- k - (k - 1)^2 / (n - 1)
  d <- min(rc - 1, kc - 1)
  if(d <= 0) return(NA_real_)
  sqrt(phi2 / d)
}

# Quintiles of a number (1..5, NA kept): persons in order of x, the ties in
# the same quintile as far as they go (a birth year shared by many persons
# isn't split).
quintiles <- function(x){
  breaks <- unique(stats::quantile(x, probs = seq(0, 1, 0.2), na.rm = TRUE, names = FALSE))
  if(length(breaks) < 2) return(rep(NA_integer_, length(x)))
  as.integer(cut(x, breaks, include.lowest = TRUE, labels = FALSE))
}

# How strongly the clusters track what they shouldn't be about: Cramér's V
# of the cluster with sex, birth-year quintile and event-count quintile (the
# events the similarity was computed from). Named numeric, NA when not
# computable. TRACKING_WARN and above is warned about, TRACKING_STRONG and
# above as strong (the usual rules of thumb: 0.1 small, 0.3 moderate, 0.5
# strong).
TRACKING_WARN   <- 0.3
TRACKING_STRONG <- 0.5
TRACKING_LABELS <- c(sex = "sex", birth_year = "birth year", events = "event count")
cluster_tracking <- function(cluster, sex, birth_year, n_events){
  c(sex        = cramers_v(cluster, sex),
    birth_year = cramers_v(cluster, quintiles(birth_year)),
    events     = cramers_v(cluster, quintiles(n_events)))
}

# The line about it, under the line above the graph and in the report:
# the three values, and a warning when one is TRACKING_WARN or more.
tracking_text <- function(v){
  if(is.null(v) || all(is.na(v))) return("")
  shown <- !is.na(v)
  values <- paste0(TRACKING_LABELS[names(v)][shown], " ", sprintf("%.2f", v[shown]), collapse = ", ")
  high <- names(v)[shown & v >= TRACKING_WARN]
  if(length(high) == 0)
    return(paste0("Cluster membership against sex, birth-year quintile and event-count quintile: Cramér's V ",
                  values, " (0 = unrelated, 1 = the same grouping); none reaches ", TRACKING_WARN, "."))
  strong <- any(v[high] >= TRACKING_STRONG)
  paste0("\u26a0 Cluster membership ", if(strong) "strongly " else "", "tracks ",
         paste(TRACKING_LABELS[high], collapse = " and "),
         " (Cramér's V ", values, "; 0.3 moderate, 0.5 strong): the clusters may reflect ",
         paste(c(sex = "sex", birth_year = "when persons were born",
                 events = "how much care persons had")[high], collapse = " and "),
         " more than what kind of histories they have.")
}

# Adjusted Rand index of the clusters of cluster_persons() against the
# labels, for each number of clusters in ks. Persons without a label are
# left out, and so are those with several cohort names (attribute "several"
# of cohort_labels()): a person in both an MS and a depression cohort is
# right in either cluster. Named by k, with attribute "several" the number
# of the clustered persons left out for several names.
label_agreement <- function(cl, labels, ks = 2:6){
  # a tree is cut at each k; Leiden's partitions are those it found
  cut <- if(!is.null(cl$tree)) function(k) stats::cutree(cl$tree, k = k)
         else function(k) cl$partitions[[as.character(k)]]
  persons <- intersect(if(!is.null(cl$tree)) cl$tree$labels else names(cl$cluster), names(labels))
  several <- intersect(persons, attr(labels, "several"))
  persons <- setdiff(persons, several)
  ks <- ks[ks < length(persons)]
  if(is.null(cl$tree)) ks <- ks[as.character(ks) %in% names(cl$partitions)]
  if(length(persons) < 3 || length(ks) == 0) return(NULL)
  r <- vapply(ks, function(k) adjusted_rand(cut(k)[persons], labels[persons]), 0) |>
    stats::setNames(ks)
  attr(r, "several") <- length(several)
  r
}

#
# Cluster description (the Clusters tab's "Describe this cluster")
#
# A few sentences of plain English about a cluster, written by the local
# language model of the life summary (ollama_generate() in life_summary.R)
# from the tables of "What characterises cluster": the model gets the
# rows of characteristic_events() and cluster_theme(), shares and code
# names only, never persons. Only these within-cohort comparisons: the
# comparison with the population (cohort_profile.R) is left out, as what
# sets FinnGen participants apart from the population (age-related
# cardiovascular disease, the psychiatric histories of those recruited for
# psychiatric disorders) came to the fore in every cohort's descriptions. It is asked to cite the codes of the rows each
# sentence relies on, and check_cluster_description() marks the cited codes
# that aren't in the rows.
#

# Smaller clusters aren't described: their shares come close to describing
# individual persons.
CLUSTER_DESCRIPTION_MIN_PERSONS <- 10
CLUSTER_DESCRIPTION_MAX_WORDS   <- 130

CLUSTER_DESCRIPTION_SYSTEM_PROMPT <- paste0(
  "You describe a group of persons (a cluster) found in a health register cohort, for a ",
  "medical researcher.\n",
  "\n",
  "The input gives the cluster's size and birth years. Then come its characteristic events: the ",
  "events more common in the cluster than among the other persons of the cohort, one per line: ",
  "code | name | share of the cluster | share of the others | median age at first. It may also ",
  "give theme events: events whose names are close in meaning to what sets the cluster apart. ",
  "The theme events are hints only, partly chosen by their wording.\n",
  "\n",
  "Rules:\n",
  "1. Start with a label of at most 12 words on its own line, beginning with \"Label: \", ",
  "e.g. \"Label: Mostly young women with pregnancies and childbirths\".\n",
  "2. Then write at most ", CLUSTER_DESCRIPTION_MAX_WORDS, " words of plain English prose, ",
  "without headings or lists. Begin with what sets the cluster apart from the others in the ",
  "cohort most clearly.\n",
  "3. Use only the input. After every sentence, cite the codes of the rows it relies on in square ",
  "brackets, for example [G35] or [G35, H46].\n",
  "4. Give the shares as in the input and compare them with the others, for example \"55% of the ",
  "cluster against 28% of the others\".\n",
  "5. Write \"had\" or \"was recorded with\". Don't call the persons patients of a condition, ",
  "don't write \"all\" or \"most\" unless the shares say so, and don't call a share or a ",
  "difference \"significant\": nothing was tested.\n",
  "6. In the text, call every event by its name from the input, for example \"Parkinson disease ",
  "was recorded in 40% of the cluster against 2% of the others [G20]\", never by its code alone: ",
  "the codes go in the square brackets. Only if a row has no name, write the code ",
  "alone and don't name the condition.\n",
  "7. Don't state causes or links between events, don't guess anything that is not in the input, ",
  "and don't give advice."
)

# Female and male persons among `sex` ("female", "male", NA for not known).
sex_counts <- function(sex){
  sex <- tolower(as.character(sex))
  c(female = sum(sex == "female", na.rm = TRUE), male = sum(sex == "male", na.rm = TRUE))
}

# The input the model gets, as text. `ch` and `th` are the rows of
# characteristic_events() and cluster_theme() (th may be NULL); `born` is
# c(from, median, to) or NULL; `sex` is sex_counts() or NULL.
cluster_description_input <- function(ch, th, size, n_persons, born = NULL, method = NULL, sex = NULL){
  pct <- function(x) paste0(round(100 * x), "%")
  name <- function(x) ifelse(is.na(x) | !nzchar(x), "(no name in the data)", x)
  # a grouped diagnosis: the codes it was recorded as ("codes:", not
  # "recorded as", which the model mixed with rule 5's "was recorded with")
  recorded_as <- function(subcodes) if(is.null(subcodes)) "" else
    ifelse(is.na(subcodes), "", paste0(" (codes: ", subcodes, ")"))
  paste0(
    "Cluster: ", size, " of ", n_persons, " persons",
    if(!is.null(sex)) paste0(" (", sex[["female"]], " female, ", sex[["male"]], " male)") else "",
    if(!is.null(born) && all(is.finite(born)))
      paste0(", born ", born[1], "-", born[3], " (median ", round(born[2]), ")") else "",
    if(!is.null(method)) paste0("; persons grouped by ", method) else "",
    ".",
    "\n\nCharacteristic events (code | name | share of the cluster | share of the others | median age at first):\n",
    paste0(ch$code, " | ", name(ch$label), recorded_as(ch[["subcodes"]]), " | ", pct(ch$share_in), " | ",
           pct(ch$share_out), " | ", round(ch$age), collapse = "\n"),
    if(!is.null(th) && nrow(th) > 0)
      paste0("\n\nTheme events (code | name | share of the cluster):\n",
             paste0(th$code, " | ", name(th$label), recorded_as(th[["subcodes"]]), " | ", pct(th$share_in),
                    collapse = "\n")) else ""
  )
}

cluster_description_prompt <- function(input_text){
  paste0(input_text, "\n\nWrite the label and the description now. Use only these rows, and cite ",
         "their codes after every sentence.")
}

# Whether a bracketed part of the text is a citation: codes only, each
# without spaces and with a digit (G20, 4019X, SPAT1153, 112). Names have
# brackets of their own ("Gonarthrosis [arthrosis of knee]"), which are
# text.
is_code_citation <- function(group){
  vapply(group, function(g){
    items <- stringr::str_trim(stringr::str_split(stringr::str_remove_all(g, "[\\[\\]]"), ",")[[1]])
    all(stringr::str_detect(items, "^[A-Za-z0-9.]{1,12}$") & stringr::str_detect(items, "[0-9]"))
  }, logical(1), USE.NAMES = FALSE)
}

# The model's text split into the label and the description, with the codes
# it cites and those of them that aren't in the rows (`codes`).
check_cluster_description <- function(text, codes){
  lines <- stringr::str_split(stringr::str_trim(text), "\n")[[1]]
  at <- which(stringr::str_detect(lines, "^\\**\\s*Label\\s*:"))[1]
  label <- if(is.na(at)) NA_character_ else
    stringr::str_trim(stringr::str_remove_all(stringr::str_remove(lines[at], "^\\**\\s*Label\\s*:"), "\\*"))
  body <- stringr::str_trim(paste(if(is.na(at)) lines else lines[-at], collapse = " "))
  groups <- stringr::str_extract_all(body, "\\[[^\\]]+\\]")[[1]]
  groups <- groups[is_code_citation(groups)]
  cited <- unique(stringr::str_trim(unlist(stringr::str_split(stringr::str_remove_all(groups, "[\\[\\]]"), ","))))
  list(label = label, body = body, cited = cited, unknown = setdiff(cited, codes))
}

# The description as html: the label in bold, the citations small, and a
# cited code that isn't in the rows struck through.
cluster_description_html <- function(checked){
  esc <- function(x) htmltools::htmlEscape(x)
  cite <- function(group){
    codes <- stringr::str_trim(stringr::str_split(stringr::str_remove_all(group, "[\\[\\]]"), ",")[[1]])
    marked <- ifelse(codes %in% checked$unknown,
                     paste0("<span class=\"lt-cite-unknown\" title=\"Not in the tables\">", esc(codes), "</span>"),
                     esc(codes))
    paste0("<span class=\"lt-cite\">[", paste(marked, collapse = ", "), "]</span>")
  }
  parts <- stringr::str_split(checked$body, "\\[[^\\]]+\\]")[[1]]
  groups <- stringr::str_extract_all(checked$body, "\\[[^\\]]+\\]")[[1]]
  body <- esc(parts[1])
  for(i in seq_along(groups))
    body <- paste0(body, if(is_code_citation(groups[i])) cite(groups[i]) else esc(groups[i]), esc(parts[i + 1]))
  paste0(if(!is.na(checked$label)) paste0("<p><b>", esc(checked$label), "</b></p>") else "",
         "<p>", body, "</p>")
}

# Saved similarity matrices: computing one for 2,000 persons takes minutes
# in the Sandbox, so the Clusters tab saves it, one file per cohort table,
# settings and persons (the sample is drawn with a fixed seed, so the same
# cohort gives the same persons). The events left out are part of the key,
# so changing them computes again; raise SIMILARITY_CACHE_VERSION when the
# similarity itself changes. The file holds the persons' FINNGENIDs (the
# matrix row names), like the cohort tables in the same directory.
SIMILARITY_CACHE_VERSION <- 1L
similarity_cache_path <- function(cache_dir, ...){
  key <- digest::digest(list(SIMILARITY_CACHE_VERSION, SIMILARITY_EXCLUDED_CATEGORIES,
                             SIMILARITY_EXCLUDED_CODES, ...), algo = "md5")
  paste0(cache_dir, "similarity_", key, ".rds")
}

# Saved descriptions: one file per model and input, so the same cluster
# described again is instant (the input holds no persons).
cluster_description_cache_path <- function(cache_dir, model, input_text){
  key <- digest::digest(list(model, CLUSTER_DESCRIPTION_SYSTEM_PROMPT, input_text), algo = "md5")
  paste0(cache_dir, "cluster_description_", key, ".rds")
}
