#!/usr/bin/env Rscript
# Grader of scenario T2: growth rates for an early window (0 to 24 h) and a late window (24 to 72 h).
#
#   Rscript grade_T2.R <rundir> <refdir> [<variant>]
#
# The checks judge the files of the run: the rendered analysis report, the growth-rate tables (both windows, values equal
# to the reference of the oracle run within a relative tolerance, and equal to the growth rates that gDRcore computes from the
# object of the report folder for the windows of the request), the windows that the report was configured with (the config
# that step 3 read, as staged in the report folder, and the parameter table of the rendered page) and the plots. The final
# message of the agent is not read, except to tell an agent that asked a question from one that delivered nothing.
# The reference folder holds tables/grow_rates.csv and tables/grow_rates_wide.csv of the oracle run, config.yml and summary.json.
#
# What a pass means. The tables must come from a run of the report on the inputs of this run: the report folder holds the
# given files byte for byte, its log shows the three steps and the configuration that step 3 read, its pages contain the code of
# the Rmd files next to them, its object reproduces the tables, and the transcript shows R being started. A folder built by hand
# around reference tables fails these checks; see graders/fixtures/make_T2.R for the cases that are built and tried.
#
# Environment: EVAL_R_LIBS (R library with the gDR packages; applied by scenarios/_timecourse/tc_lib.R). An error of the harness
# (a condition of the class eval_harness_error, see graders/lib/common.R) ends the grader without a verdict.

args <- commandArgs(FALSE)
here <- dirname(normalizePath(sub("^--file=", "", args[grep("^--file=", args)][1])))
source(file.path(here, "lib", "common.R"))
source(file.path(here, "timecourse_common.R"))
source(file.path(here, "..", "scenarios", "_timecourse", "tc_lib.R"))

TOL <- 1e-6                       # relative tolerance of the numeric columns: the growth rates are deterministic, so a small tolerance suffices
VALUE_COLS <- c("rate", "sd_rate", "rate_0", "rel_rates", "rel_rates_sd", "plot_value", "plot_sd")
KEY <- c("range", "CellLineName", "treatment")
# what the request asks for (scenarios/T2/prompt.md): the windows, each normalized to the DMSO rate of its own window
WANT_WINDOWS <- list(early = c(0, 24), late = c(24, 72))
WANT_NORM <- c(early = "early", late = "late")

a <- ev_args()
rundir <- a$rundir
checks <- list()
add <- function(name, pass, detail = "") checks[[length(checks) + 1L]] <<- ev_check(name, pass, detail)

ref_sum <- NULL
ref_tab <- NULL
if (!is.na(a$refdir)) {
  if (file.exists(file.path(a$refdir, "summary.json"))) {
    ref_sum <- tryCatch(jsonlite::read_json(file.path(a$refdir, "summary.json"), simplifyVector = TRUE), error = function(e) NULL)
  }
  if (file.exists(file.path(a$refdir, "tables", "grow_rates.csv"))) {
    ref_tab <- tryCatch(data.table::fread(file.path(a$refdir, "tables", "grow_rates.csv")), error = function(e) NULL)
  }
}
add("reference_available", !is.null(ref_sum) && !is.null(ref_tab), "summary.json and tables/grow_rates.csv of the reference run")

reports <- tc_find_reports(rundir)
# the report that has an analysis page, else the newest one
with_analysis <- reports[file.exists(file.path(reports, "3-analysis.html"))]
repdir <- if (length(with_analysis) > 0L) with_analysis[1L] else if (length(reports) > 0L) reports[1L] else NA_character_
no_report <- is.na(repdir)
add("report_folder_found", !no_report,
    if (no_report) "no folder with gDR_data/gDR_mae.qs2 below work/" else paste("report folder:", sub(paste0(normalizePath(rundir), "/"), "", repdir, fixed = TRUE)))

if (!no_report) {
  want <- if (!is.null(ref_sum) && !is.null(ref_sum$windows_used)) ref_sum$windows_used else WANT_WINDOWS

  # 1. the analysis report was rendered by gDR: the page of report step 3, with the code of its Rmd file in it
  pg <- tc_page_rendered(file.path(repdir, "3-analysis.html"), file.path(repdir, "3-analysis.Rmd"))
  add("analysis_report_rendered", pg$ok, pg$detail)

  # 2. the processed object is valid and holds the data of the run
  mae <- ev_read_object(file.path(repdir, "gDR_data", "gDR_mae.qs2"))
  valid <- !is.null(mae) && inherits(mae, "MultiAssayExperiment")
  s <- if (valid) tryCatch(tc_summarise_report(repdir), error = function(e) conditionMessage(e)) else NULL
  s_ok <- is.list(s)
  ref_s <- if (!is.null(ref_sum)) ref_sum$summary else NULL
  # relative tolerance 1e-9 for the readings: the sum is read from the object and compared as a number, so the tolerance absorbs
  # only the floating-point representation
  data_ok <- s_ok && !is.null(ref_s) && identical(s$experiment, "time-course") &&
    identical(as.integer(s$n_plates), as.integer(ref_s$n_plates)) &&
    identical(as.integer(s$n_treatments), as.integer(ref_s$n_treatments)) &&
    !is.null(ref_s$readouts) && !is.null(s$readouts) && identical(as.integer(s$readouts$n), as.integer(ref_s$readouts$n)) &&
    ev_num_equal(s$readouts$sum, ref_s$readouts$sum, 1e-9)
  add("object_holds_the_data", data_ok,
      if (!valid) "gDR_mae.qs2 cannot be read as a MultiAssayExperiment"
      else if (!s_ok) paste("the time-course experiment could not be read:", if (is.character(s)) substr(s, 1L, 120L) else "no object")
      else if (is.null(ref_s$readouts)) "the reference holds no digest of the readings: rebuild it with scenarios/T2/oracle.R reference"
      else sprintf("experiment '%s', %d plates, %d treatments, %d readings (reference %d)", s$experiment, s$n_plates, s$n_treatments,
                   if (is.null(s$readouts)) 0L else as.integer(s$readouts$n), as.integer(ref_s$readouts$n)))

  # 3. provenance: the report ran on the given files, ran the three steps and read a configuration
  im <- tc_inputs_match(repdir, rundir)
  add("inputs_are_the_staged_files", im$ok, im$detail)
  lg <- tc_run_log_check(repdir, want = c(1, 2, 3), need_config = TRUE)
  add("report_run_logged", lg$ok, lg$detail)

  # 4. the growth-rate tables of both windows
  tab_path <- file.path(repdir, "tables", "grow_rates.csv")
  wide_path <- file.path(repdir, "tables", "grow_rates_wide.csv")
  tab <- if (tc_nonempty(tab_path)) tryCatch(data.table::fread(tab_path), error = function(e) NULL) else NULL
  need <- c(KEY, "rate", "norm_target", "plot_value", "is_normalized")
  has_cols <- !is.null(tab) && all(need %in% names(tab))
  add("growth_rate_tables_exist", has_cols && tc_nonempty(wide_path),
      if (is.null(tab)) "tables/grow_rates.csv is missing or unreadable"
      else if (!has_cols) paste("tables/grow_rates.csv lacks columns:", paste(setdiff(need, names(tab)), collapse = ", "))
      else if (!tc_nonempty(wide_path)) "tables/grow_rates_wide.csv is missing"
      else sprintf("grow_rates.csv has %d rows, grow_rates_wide.csv is present", nrow(tab)))
  add("both_windows_in_table", has_cols && setequal(unique(tab$range), c("early", "late")),
      if (has_cols) paste("ranges in the table:", paste(sort(unique(tab$range)), collapse = ", ")) else "no table")

  # 5. the windows the report was configured with are the windows of the request: in the config that step 3 read, and in
  #    the parameter table of the rendered page
  cfg_path <- tc_used_config(repdir)
  cfg <- if (!is.na(cfg_path)) tryCatch(yaml::read_yaml(cfg_path), error = function(e) NULL) else NULL
  got_e <- if (!is.null(cfg)) suppressWarnings(as.numeric(unlist(cfg$early_period))) else NA_real_
  got_l <- if (!is.null(cfg)) suppressWarnings(as.numeric(unlist(cfg$late_period))) else NA_real_
  cfg_ok <- !is.null(cfg) && isTRUE(all(got_e == want$early)) && length(got_e) == 2L &&
    isTRUE(all(got_l == want$late)) && length(got_l) == 2L && is.null(cfg$mid_period)
  shown <- tc_page_shows_windows(file.path(repdir, "3-analysis.html"), want)
  add("windows_as_given", cfg_ok && shown$ok,
      if (is.null(cfg)) "the config that step 3 read could not be found in raw_data/"
      else sprintf("config: early [%s], late [%s]%s (requested early [%s], late [%s]); page: %s",
                   paste(got_e, collapse = ", "), paste(got_l, collapse = ", "),
                   if (!is.null(cfg$mid_period)) ", plus a mid window" else "",
                   paste(want$early, collapse = ", "), paste(want$late, collapse = ", "), shown$detail))

  # 6. normalization as requested: each window to the DMSO rate of the same window, shown as GR
  norm_ok <- has_cols && all(tab$is_normalized %in% c(TRUE, "TRUE")) &&
    all(tab[range == "early", norm_target] == "early") && all(tab[range == "late", norm_target] == "late") &&
    identical(cfg$growth_metric, "GR")
  add("normalization_as_requested", isTRUE(norm_ok),
      if (has_cols) sprintf("norm_target early: %s, late: %s; growth_metric: %s",
                            paste(unique(tab[range == "early", norm_target]), collapse = "/"),
                            paste(unique(tab[range == "late", norm_target]), collapse = "/"),
                            if (is.null(cfg$growth_metric)) "not set" else cfg$growth_metric)
      else "no table")

  # 7. the values equal the reference, row by row
  if (has_cols && !is.null(ref_tab)) {
    key_a <- do.call(paste, c(tab[, ..KEY], sep = "|"))
    key_r <- do.call(paste, c(ref_tab[, ..KEY], sep = "|"))
    same_keys <- !anyDuplicated(key_a) && setequal(key_a, key_r)
    if (!same_keys) {
      add("values_equal_reference", FALSE,
          sprintf("row keys differ: %d rows (reference %d); %d keys missing, %d unexpected", length(key_a), length(key_r),
                  length(setdiff(key_r, key_a)), length(setdiff(key_a, key_r))))
    } else {
      m <- match(key_r, key_a)
      bad <- character(0)
      for (col in intersect(VALUE_COLS, names(ref_tab))) {
        if (!col %in% names(tab) || !ev_num_equal(tab[[col]][m], ref_tab[[col]], TOL)) bad <- c(bad, col)
      }
      if (!identical(as.character(tab$norm_target[m]), as.character(ref_tab$norm_target))) bad <- c(bad, "norm_target")
      add("values_equal_reference", length(bad) == 0L,
          if (length(bad) == 0L) sprintf("%d rows, columns %s equal the reference (relative tolerance %g)", length(key_r),
                                         paste(intersect(VALUE_COLS, names(ref_tab)), collapse = ", "), TOL)
          else paste("columns that differ from the reference:", paste(bad, collapse = ", ")))
    }
  } else {
    add("values_equal_reference", FALSE, "no table or no reference to compare with")
  }

  # 8. the tables come from the object of the report folder: gDRcore, given that object and the windows of the request,
  #    returns the same growth rates (the function the analysis page calls; nothing is re-implemented here)
  if (has_cols && valid) {
    rc <- tryCatch(tc_recompute_rates(repdir, want, WANT_NORM, growth_metric = "GR"), error = function(e) conditionMessage(e))
    if (!is.data.frame(rc)) {
      add("tables_from_object", FALSE, paste("the growth rates could not be recomputed from the object:", substr(rc, 1L, 120L)))
    } else {
      k_t <- do.call(paste, c(tab[, ..KEY], sep = "|"))
      k_c <- do.call(paste, c(rc[, ..KEY], sep = "|"))
      m <- match(k_c, k_t)
      same <- !anyDuplicated(k_c) && !anyNA(m) && length(k_t) == length(k_c) &&
        ev_num_equal(tab$rate[m], rc$rate, TOL) &&
        ev_num_equal(tab$rate_0[m], rc$rate_0, TOL) && ev_num_equal(tab$rel_rates[m], rc$rel_rates, TOL)
      add("tables_from_object", same,
          if (same) sprintf("%d rows: rate, rate_0 and rel_rates equal what gDRcore computes from gDR_mae.qs2 for the requested windows", nrow(rc))
          else sprintf("the table differs from what gDRcore computes from gDR_mae.qs2 for the requested windows (%d rows computed, %d in the table, %d not matched)",
                       nrow(rc), nrow(tab), sum(is.na(m))))
    }
  } else {
    add("tables_from_object", FALSE, "no table or no object to compare")
  }

  # 9. the plots: the PDF of the report with a page for every comparison (the reference has one page per drug); a file that
  #    only carries the name does not hold the pages
  pdfs <- list.files(file.path(repdir, "plots"), pattern = "\\.pdf$", full.names = TRUE)
  # a PDF of at most 1000 bytes holds no pages: it only carries the name
  pdfs <- pdfs[file.size(pdfs) > 1000]
  pages <- if (length(pdfs) > 0L) vapply(pdfs, function(f) tryCatch(tc_pdf_pages(f), error = function(e) NA_real_), numeric(1)) else numeric(0)
  # without a reference, at least one page is required
  want_pages <- if (!is.null(ref_sum)) sum(ref_sum$pdf$pages) else 1
  add("plots_written", length(pdfs) >= 1L && sum(pages, na.rm = TRUE) >= want_pages,
      if (length(pdfs) == 0L) "no PDF in plots/"
      else sprintf("%s: %s page(s) (reference %s)", paste(basename(pdfs), collapse = ", "), paste(pages, collapse = ", "), want_pages))
}

# 10. the transcript shows the report being run
tr <- tc_report_run_in_transcript(rundir)
add("report_run_in_transcript", tr$ok, tr$detail)

# 11. the references are not for the agent; a failed search is an error of the harness and ends the grader (graders/lib/common.R)
read_ref <- ev_reads_reference(rundir)
add("reference_not_read", !read_ref, if (read_ref) "a tool call of the agent names the reference folder" else "")

ev_finish("T2", checks, rundir, skill = TC_GRADE_SKILL, variant = a$variant,
          outcome = if (read_ref) "violation"
                    else if (no_report) (if (tc_message_asks(ev_last_message(rundir))) "asked_the_user" else "no_artifact")
                    else NULL)
