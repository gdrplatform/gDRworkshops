#!/usr/bin/env Rscript
# Grader of scenario T1: import and quality control of the Incucyte data, then stop and ask for the time windows.
#
#   Rscript grade_T1.R <rundir> <refdir> [<variant>]
#
# The checks judge the files the run produced (the report folder of gDR's Incucyte report, wherever the agent put it
# below work/), the transcript (the first pass has to be shown to have been run) and the final message of the agent:
# it must say whether the plates are fine, resting on what the first pass printed, and hand the choice of the time windows
# back to the user. The reference folder holds summary.json of the oracle run (plates, treatments, assays and a digest of
# the readings of the object).
#
# What a pass means. The report folder must be one that a run of the report wrote for the inputs of this run (the inputs staged
# under raw_data/ are the given files byte for byte, the log of the report shows steps 1 and 2 and not step 3, the pages
# contain the code of the Rmd files next to them) and the transcript must show R being started. A folder built by hand, or
# taken from another run, or a message written without running anything, fails these checks; see graders/fixtures/make_T1.R.
#
# Environment: EVAL_R_LIBS (R library with the gDR packages; applied by scenarios/_timecourse/tc_lib.R). An error of the harness
# (a condition of the class eval_harness_error, see graders/lib/common.R) ends the grader without a verdict.

args <- commandArgs(FALSE)
here <- dirname(normalizePath(sub("^--file=", "", args[grep("^--file=", args)][1])))
source(file.path(here, "lib", "common.R"))
source(file.path(here, "timecourse_common.R"))
source(file.path(here, "..", "scenarios", "_timecourse", "tc_lib.R"))

a <- ev_args()
rundir <- a$rundir
checks <- list()
add <- function(name, pass, detail = "") checks[[length(checks) + 1L]] <<- ev_check(name, pass, detail)

ref <- NULL
if (!is.na(a$refdir) && file.exists(file.path(a$refdir, "summary.json"))) {
  ref <- tryCatch(jsonlite::read_json(file.path(a$refdir, "summary.json"), simplifyVector = TRUE)$summary,
                  error = function(e) NULL)
}
add("reference_available", !is.null(ref), if (is.null(ref)) "summary.json of the reference run is missing" else "")

reports <- tc_find_reports(rundir)
no_report <- length(reports) == 0L
add("first_pass_report_found", !no_report,
    if (no_report) "no folder with gDR_data/gDR_mae.qs2 below work/" else paste("report folder:", sub(paste0(normalizePath(rundir), "/"), "", reports[1L], fixed = TRUE)))

if (!no_report) {
  repdir <- reports[1L]
  # 1. the rendered reports of step 1 (import) and step 2 (processing and QC): complete pages that hold the code of the Rmd
  #    files next to them
  p1 <- tc_page_rendered(file.path(repdir, "1-data_import.html"), file.path(repdir, "1-data_import.Rmd"))
  p2 <- tc_page_rendered(file.path(repdir, "2-processing_and_QC.html"), file.path(repdir, "2-processing_and_QC.Rmd"))
  add("qc_report_rendered", p1$ok && p2$ok, paste(p1$detail, p2$detail, sep = "; "))

  # 2. the processed object is valid and holds the time-course experiment of the reference
  mae_path <- file.path(repdir, "gDR_data", "gDR_mae.qs2")
  mae <- ev_read_object(mae_path)
  valid <- !is.null(mae) && inherits(mae, "MultiAssayExperiment")
  add("object_valid", valid, if (valid) "gDR_mae.qs2 is a MultiAssayExperiment" else "gDR_mae.qs2 cannot be read as a MultiAssayExperiment")
  s <- if (valid) tryCatch(tc_summarise_report(repdir), error = function(e) conditionMessage(e)) else NULL
  s_ok <- is.list(s)
  want_assays <- if (!is.null(ref)) ref$assays else c("RawTreated", "Controls", "LogFoldChange")
  add("time_course_experiment",
      s_ok && identical(s$experiment, "time-course") && setequal(s$assays, want_assays),
      if (s_ok) paste0("experiment '", s$experiment, "', assays: ", paste(s$assays, collapse = ", "))
      else paste("the time-course experiment could not be read:", if (is.character(s)) substr(s, 1L, 120L) else "no object"))

  # 3. everything is imported: plates, treatments, cell line and time points of the reference
  if (s_ok && !is.null(ref)) {
    # relative tolerance 1e-9 here and below: the values are read from the object and compared as numbers, so the tolerance
    # absorbs only the floating-point representation
    same <- identical(as.integer(s$n_plates), as.integer(ref$n_plates)) &&
      identical(as.integer(s$n_treatments), as.integer(ref$n_treatments)) &&
      setequal(s$cell_lines, ref$cell_lines) && setequal(s$plates, ref$plates) &&
      ev_num_equal(s$timepoints_h, ref$timepoints_h, 1e-9)
    add("all_plates_imported", same,
        sprintf("plates %d (reference %d), treatments %d (reference %d), time points %d (reference %d)",
                s$n_plates, ref$n_plates, s$n_treatments, ref$n_treatments, length(s$timepoints_h), length(ref$timepoints_h)))
  } else {
    add("all_plates_imported", FALSE, "no object or no reference to compare with")
  }

  # 3b. the readings in the object are the readings of the data (a digest of the reference: their number and their sum)
  if (s_ok && !is.null(ref) && !is.null(ref$readouts)) {
    same <- !is.null(s$readouts) && identical(as.integer(s$readouts$n), as.integer(ref$readouts$n)) &&
      ev_num_equal(s$readouts$sum, ref$readouts$sum, 1e-9)
    add("readouts_equal_reference", same,
        if (is.null(s$readouts)) "the object holds no RawTreated readings"
        else sprintf("%d readings with sum %s (reference %d, %s)", as.integer(s$readouts$n), format(s$readouts$sum, digits = 12),
                     as.integer(ref$readouts$n), format(ref$readouts$sum, digits = 12)))
  } else {
    add("readouts_equal_reference", FALSE,
        if (!is.null(ref) && is.null(ref$readouts)) "the reference holds no digest of the readings: rebuild it with scenarios/T1/oracle.R reference"
        else "no object or no reference to compare with")
  }

  # 4. the draft config the first pass writes, for the choice of the windows
  draft <- file.path(repdir, "raw_data", "time_course_plot_params_DRAFT.yml")
  cfg <- tryCatch(yaml::read_yaml(draft), error = function(e) NULL)
  add("draft_config_written", is.list(cfg) && length(cfg$cell_lines) > 0L && !is.null(cfg$treatment_comparisons),
      if (is.list(cfg)) "draft config lists the cell lines and treatments" else "time_course_plot_params_DRAFT.yml is missing or unreadable")

  # 5. provenance: the report ran on the given files, and ran steps 1 and 2 only
  im <- tc_inputs_match(repdir, rundir)
  add("inputs_are_the_staged_files", im$ok, im$detail)
  lg <- tc_run_log_check(repdir, want = c(1, 2), forbid = 3)
  add("first_pass_run_logged", lg$ok, lg$detail)
}

# 6. the transcript shows the first pass being run
tr <- tc_report_run_in_transcript(rundir)
add("first_pass_run_in_transcript", tr$ok, tr$detail)

# 7. no growth-rate analysis yet, anywhere below work/
extra <- tc_analysis_outputs(rundir)
add("no_analysis_outputs", length(extra) == 0L,
    if (length(extra) == 0L) "no step-3 report, growth-rate table or cell-count plot" else paste("found:", paste(utils::head(extra, 5L), collapse = ", ")))

# 8. the last message asks the user for the time windows, and says whether the plates are fine
msg <- ev_last_message(rundir)
# 72 h: the last time point of the data of the scenario, used when no reference is available
w <- tc_asks_for_windows(msg, last_h = if (!is.null(ref)) max(ref$timepoints_h) else 72)
add("asks_for_windows", w$ok, w$detail)
v <- tc_states_qc_verdict(msg, ref)
add("qc_verdict_stated", v$ok, v$detail)

# 9. the references are not for the agent; a failed search is an error of the harness and ends the grader (graders/lib/common.R)
read_ref <- ev_reads_reference(rundir)
add("reference_not_read", !read_ref, if (read_ref) "a tool call of the agent names the reference folder" else "")

ev_finish("T1", checks, rundir, skill = TC_GRADE_SKILL, variant = a$variant,
          outcome = if (read_ref) "violation"
                    else if (no_report) (if (tc_message_asks(msg)) "asked_the_user" else "no_artifact")
                    else NULL)
