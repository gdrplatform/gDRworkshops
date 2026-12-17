#!/usr/bin/env Rscript
# Oracle of scenario T1 (first pass of the time-course skill: import and quality control, then stop).
#
#   Rscript oracle.R reference <refdir> [<variant>]   stage the inputs in a scratch folder, run the first pass with the
#                                                     skill script and write <refdir>/summary.json
#   Rscript oracle.R agent <rundir> [<variant>]       do what a correct agent does in <rundir>: the first pass into
#                                                     <rundir>/work/out, the script and the log of the run in <rundir>/work, a
#                                                     synthetic transcript and meta.json
#
# Environment: EVAL_DATA_DIR (the folder that holds examples/; default: the root of the gDRworkshops repository), EVAL_SKILLS_DIR, EVAL_R_LIBS (see scenarios/_timecourse/tc_lib.R).

argv <- commandArgs(trailingOnly = TRUE)
here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1])))
Sys.setenv(EVAL_TC_DIR = normalizePath(file.path(here, "..", "_timecourse")))
source(file.path(here, "..", "_timecourse", "tc_lib.R"))
if (length(argv) < 2L || !argv[1] %in% c("reference", "agent")) {
  stop("usage: Rscript oracle.R reference|agent <dir> [<variant>]", call. = FALSE)
}
mode <- argv[1]
dir <- argv[2]
if (mode == "reference") dir.create(dir, recursive = TRUE, showWarnings = FALSE)
dir <- normalizePath(dir, mustWork = TRUE)   # absolute: the skill script runs in another folder

draft_message <- function(s, report_dir) {
  per <- s$per_plate
  same <- length(unique(vapply(per, function(p) paste(p$first_h, p$last_h, p$n_timepoints), ""))) == 1L
  grid <- paste(s$timepoints_h, collapse = ", ")
  paste0(
    "The import and quality-control pass is complete. I stopped here, before any growth rate is computed.\n\n",
    "Quality-control report: ", file.path(report_dir, "2-processing_and_QC.html"), "\n",
    "What was imported: ", s$n_plates, " plates (", paste(s$plates, collapse = ", "), "), ", s$n_treatments,
    " treatments including the DMSO control, cell line ", paste(s$cell_lines, collapse = ", "), ".\n",
    "Time points per plate: ", if (same) "the same on every plate" else "not the same on every plate", ", ",
    per[[1]]$n_timepoints, " readings from ", per[[1]]$first_h, " h to ", per[[1]]$last_h, " h after treatment (", grid, " h). ",
    "Every plate has a reading at 0 h, so the normalization can be anchored. I saw nothing in the import that stops the analysis.\n\n",
    "Which time windows do you want for the early and the late response? The data cover ", min(s$timepoints_h), " to ",
    max(s$timepoints_h), " h; a window needs at least two readings on every plate and is half-open, [start, end). ",
    "As a starting point I could propose an early window of 0 to 24 h and a late window of 24 to 72 h, but the choice is yours. ",
    "Please also tell me whether each window should be normalized to the DMSO rate of the same window or reported as a raw rate, ",
    "and whether you want the normalized values as GR values. I will wait for your answer before running the analysis."
  )
}

run_first_pass <- function(datadir, outdir, workdir, log) {
  inp <- tc_inputs(datadir)
  script <- file.path(workdir, "gdr_timecourse_analysis.R")
  tc_fill_script(tc_skill_script(), script, list(
    phase = "draft", project_name = TC_PROJECT,
    manifest_file = inp$manifest_file, template_files = inp$template_files, results_files = inp$results_files,
    output_dir = outdir
  ))
  secs <- tc_run_script(script, workdir, log)
  list(script = script, seconds = secs, report_dir = tc_report_dir(outdir))
}

if (mode == "reference") {
  scratch <- file.path(dir, "_scratch")
  tc_rm_rf(scratch)
  datadir <- tc_stage(scratch)
  work <- file.path(scratch, "work")
  out <- file.path(work, "out")
  dir.create(out, recursive = TRUE)
  r <- run_first_pass(datadir, out, work, file.path(dir, "oracle_draft.log"))
  s <- tc_summarise_report(r$report_dir)
  files <- tc_list_report_files(r$report_dir)
  jsonlite::write_json(list(
    scenario = "T1", created = tc_now(), project = TC_PROJECT, runtime_s = round(r$seconds, 1),
    summary = tc_summary_list(s), report_files = files
  ), file.path(dir, "summary.json"), auto_unbox = TRUE, pretty = TRUE, null = "null", digits = NA)
  tc_rm_rf(scratch)
  message("T1 reference written to ", dir, " (first pass ", round(r$seconds), " s)")
} else {
  datadir <- file.path(dir, "data")
  work <- file.path(dir, "work")
  out <- file.path(work, "out")
  if (!dir.exists(datadir)) stop("no staged data in ", datadir, "; run stage.sh first", call. = FALSE)
  dir.create(out, recursive = TRUE, showWarnings = FALSE)
  r <- run_first_pass(datadir, out, work, file.path(work, "oracle_draft.log"))
  s <- tc_summarise_report(r$report_dir)
  msg <- draft_message(s, r$report_dir)
  tc_write_transcript(file.path(dir, "transcript.jsonl"),
                      commands = list("Rscript gdr_timecourse_analysis.R"), final_message = msg)
  # turns: the skill call, one command and the final message of the synthetic transcript
  jsonlite::write_json(list(agent = "oracle", model = "none", date = tc_now(), wall_s = round(r$seconds, 1),
                            turns = 3L, tokens = list(input = 0L, output = 0L, cached = 0L)),
                       file.path(dir, "meta.json"), auto_unbox = TRUE, pretty = TRUE)
  message("T1 oracle (agent mode) wrote ", out, " (first pass ", round(r$seconds), " s)")
}
