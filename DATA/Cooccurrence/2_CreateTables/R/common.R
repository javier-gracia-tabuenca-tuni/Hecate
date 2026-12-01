#
# common.R: helpers sourced by every step script (script/<name>.R).
# Arguments, settings, table names, BigQuery, the run log and the summary.
#

#
# --- Libraries ----------------------------------------------------------------
#

library(dplyr)

#
# --- Configuration ------------------------------------------------------------
#

# Arguments passed by run.sh: --env=, --run=, --out=, --root=.
parse_args <- function(args = commandArgs(trailingOnly = TRUE)) {
  get <- function(name) {
    hit <- sub(paste0("^--", name, "="), "", grep(paste0("^--", name, "="), args, value = TRUE))
    if (length(hit) == 0 || !nzchar(hit[1])) NA_character_ else hit[1]
  }
  list(env = get("env"), run = get("run"), out = get("out"), root = get("root"))
}

# The run, source or standard, for the steps that work on one concept column.
check_run <- function(run) {
  if (is.na(run) || !run %in% c("source", "standard")) {
    stop("this step needs --run=source or --run=standard")
  }
  run
}

# An environment variable the step needs.
env_var <- function(name) {
  value <- Sys.getenv(name)
  if (!nzchar(value)) stop("environment variable ", name, " is not set")
  value
}

read_settings <- function(root) {
  yaml::read_yaml(file.path(root, "cooccurrence.yaml"))
}

# Table names: OMOP CDM tables, and the tables the steps write.
omop_table <- function(name) paste0(env_var("DATASET_OMOP"), ".", name)
write_table <- function(name, run = NULL) {
  paste0(env_var("DATASET_WRITE"), ".", env_var("OUTPUT_PREFIX"), name,
         if (!is.null(run)) paste0("_", run) else "")
}

# The output folder of another step, e.g. step_dir(root, "3_ComputePmi", run).
step_dir <- function(root, step_folder, run = NULL) {
  path <- file.path(dirname(root), "3_Data", step_folder)
  if (!is.null(run)) path <- file.path(path, run)
  path
}

#
# --- BigQuery -----------------------------------------------------------------
#

bq_billing <- function() env_var("GOOGLE_CLOUD_PROJECT")

# Runs a statement (DDL or a query whose result is not needed) and logs the bytes billed.
bq_exec <- function(sql, what) {
  job <- bigrquery::bq_perform_query(sql, billing = bq_billing())
  bigrquery::bq_job_wait(job, quiet = TRUE)
  meta <- bigrquery::bq_job_meta(job)
  billed <- as.numeric(meta$statistics$query$totalBytesBilled %||% 0)
  log_info(sprintf("%s: %s GB billed", what, fmt_dec(billed / 1e9)))
  invisible(job)
}

# Runs a query and downloads its result as a tibble.
bq_get <- function(sql, what) {
  job <- bq_exec(sql, what)
  meta <- bigrquery::bq_job_meta(job)
  dest <- meta$configuration$query$destinationTable
  table <- bigrquery::bq_table(dest$projectId, dest$datasetId, dest$tableId)
  tibble::as_tibble(bigrquery::bq_table_download(table, quiet = TRUE, page_size = 100000))
}

# Uploads a data frame to a table, replacing it.
bq_put <- function(df, table, what) {
  parts <- strsplit(table, ".", fixed = TRUE)[[1]]
  tb <- bigrquery::bq_table(parts[1], parts[2], parts[3])
  if (bigrquery::bq_table_exists(tb)) bigrquery::bq_table_delete(tb)
  bigrquery::bq_table_upload(tb, df, quiet = TRUE)
  log_info(sprintf("%s: uploaded %s rows to %s", what, fmt_int(nrow(df)), table))
}

`%||%` <- function(a, b) if (is.null(a)) b else a

#
# --- Run log ------------------------------------------------------------------
#

.run_log <- new.env()

# Time since the run began: +ss.mm secs, +mm:ss mins, +hh:mm hours.
as_elapsed <- function(seconds) {
  if (seconds < 60) return(sprintf("+%05.2f secs", seconds))
  if (seconds < 3600) return(sprintf("+%02d:%02d mins", as.integer(seconds %/% 60), as.integer(seconds %% 60)))
  sprintf("+%02d:%02d hours", as.integer(seconds %/% 3600), as.integer((seconds %% 3600) %/% 60))
}

layout_run_log <- function(level, message) {
  elapsed <- as.numeric(difftime(Sys.time(), .run_log$start, units = "secs"))
  clock <- format(Sys.time(), "%Y-%m-%d %H:%M:%OS3")
  paste(as_elapsed(elapsed), clock, level, message, sep = " | ")
}

# Registers the run log: <out>/<step_name>.log and the console, both in layout_run_log().
setup_run_log <- function(step_name, out_dir) {
  .run_log$start <- Sys.time()
  .run_log$stages <- tibble::tibble(step_name = character(), start_time = as.POSIXct(character()),
                                    end_time = as.POSIXct(character()))
  .run_log$current <- NULL
  .run_log$step_name <- step_name
  ParallelLogger::clearLoggers()
  ParallelLogger::registerLogger(ParallelLogger::createLogger(
    name = "RUN_LOG",
    threshold = "INFO",
    appenders = list(
      ParallelLogger::createFileAppender(layout = layout_run_log,
                                         fileName = file.path(out_dir, paste0(step_name, ".log")),
                                         overwrite = TRUE),
      ParallelLogger::createConsoleAppender(layout = layout_run_log)
    )
  ))
  # ParallelLogger adds its default console logger (SIMPLE) on the first log line; it would print every line twice.
  invisible(ParallelLogger::unregisterLogger("SIMPLE", silent = TRUE))
}

log_info <- function(...) ParallelLogger::logInfo(paste0(...))
log_warn <- function(...) ParallelLogger::logWarn(paste0(...))
log_error <- function(...) ParallelLogger::logError(paste0(...))

# Opens a stage, closing the one before; progress("done") only closes.
progress <- function(what) {
  now <- Sys.time()
  if (!is.null(.run_log$current)) {
    .run_log$stages <- dplyr::bind_rows(.run_log$stages, tibble::tibble(
      step_name = .run_log$current, start_time = .run_log$current_start, end_time = now))
  }
  if (identical(what, "done")) {
    .run_log$current <- NULL
    return(invisible())
  }
  .run_log$current <- what
  .run_log$current_start <- now
  log_info(what)
}

log_environment <- function(args) {
  log_info("environment: ", args$env, ", run: ", ifelse(is.na(args$run), "-", args$run))
  for (v in c("GOOGLE_CLOUD_PROJECT", "DATASET_OMOP", "DATASET_WRITE", "OUTPUT_PREFIX",
              "TABLE_CONCEPT_RECOMMENDED")) {
    log_info(v, ": ", Sys.getenv(v))
  }
  info <- Sys.info()
  log_info("R: ", R.version.string, "; system: ", info[["sysname"]], " ", info[["release"]],
           "; host: ", info[["nodename"]], "; user: ", info[["user"]])
  log_info("time zone: ", Sys.timezone(), "; working directory: ", getwd())
  pkgs <- sort(loadedNamespaces())
  log_info("packages: ", paste0(pkgs, " ", vapply(pkgs, function(p) as.character(utils::packageVersion(p)), ""),
                                collapse = ", "))
}

log_timings <- function() {
  fmt_duration <- function(s) {
    sprintf("%02d:%02d:%06.3f", as.integer(s %/% 3600), as.integer((s %% 3600) %/% 60), s %% 60)
  }
  stages <- dplyr::bind_rows(.run_log$stages, tibble::tibble(
    step_name = .run_log$step_name, start_time = .run_log$start, end_time = Sys.time()))
  stages <- stages |>
    dplyr::mutate(duration = fmt_duration(as.numeric(difftime(end_time, start_time, units = "secs"))))
  log_info("timings:\n", paste(utils::capture.output(print(as.data.frame(stages), row.names = FALSE)),
                               collapse = "\n"))
}

#
# --- Summary ------------------------------------------------------------------
#

# Published numbers: decimals with two places, counts as whole integers.
fmt_dec <- function(x) ifelse(is.na(x), "", formatC(x, format = "f", digits = 2, big.mark = ","))
fmt_int <- function(x) ifelse(is.na(x), "", formatC(round(x), format = "d", big.mark = ","))

# A data frame as a markdown table; numeric columns must already be formatted text.
md_table <- function(df) {
  if (nrow(df) == 0) return("_(empty)_")
  df <- as.data.frame(lapply(df, as.character), check.names = FALSE)
  c(paste0("| ", paste(names(df), collapse = " | "), " |"),
    paste0("|", paste(rep("---", ncol(df)), collapse = "|"), "|"),
    apply(df, 1, function(r) paste0("| ", paste(r, collapse = " | "), " |")))
}

# Writes <out>/README.md: the step's title, the run's settings and the given sections.
write_summary <- function(out_dir, title, args, sections) {
  header <- c(
    paste0("# ", title), "",
    paste0("Run summary written by the step. Environment `", args$env, "`",
           if (!is.na(args$run)) paste0(", run `", args$run, "`") else "",
           ", OMOP CDM `", Sys.getenv("DATASET_OMOP"), "`, written ",
           format(Sys.time(), "%Y-%m-%d %H:%M"), "."), ""
  )
  body <- unlist(lapply(names(sections), function(n) c(paste0("## ", n), "", sections[[n]], "")))
  writeLines(c(header, body), file.path(out_dir, "README.md"))
}
