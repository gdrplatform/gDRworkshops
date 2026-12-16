#!/usr/bin/env Rscript
# Oracle of scenario T2 (growth rates for an early window of 0 to 24 h and a late window of 24 to 72 h).
#
#   Rscript oracle.R reference <refdir> [<variant>]   stage the inputs in a scratch folder, run both passes of the skill
#                                                     script and keep the tables, the config and summary.json in <refdir>
#   Rscript oracle.R agent <rundir> [<variant>]       do what a correct agent does in <rundir>: both passes into
#                                                     <rundir>/work/out, a synthetic transcript, and nothing else
#
# The windows are checked against the data first: the oracle stops when the data do not support them, and the prompt of the
# scenario must then be changed to windows that exist (see scenarios/NOTES_T2.md).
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

# Both passes of the skill script. Returns the paths and the time of each pass.
run_both_passes <- function(datadir, outdir, workdir, logdir) {
  inp <- tc_inputs(datadir)
  skill_script <- tc_skill_script()

  draft <- file.path(workdir, "gdr_timecourse_analysis.R")
  tc_fill_script(skill_script, draft, list(
    phase = "draft", project_name = TC_PROJECT,
    manifest_file = inp$manifest_file, template_files = inp$template_files, results_files = inp$results_files,
    output_dir = outdir
  ))
  t_draft <- tc_run_script(draft, workdir, file.path(logdir, "oracle_draft.log"))
  report_dir <- tc_report_dir(outdir)
  s <- tc_summarise_report(report_dir)
  tc_check_windows(s, TC_WINDOWS)

  config <- file.path(workdir, "time_course_plot_params_agreed.yml")
  tc_write_config(file.path(report_dir, "raw_data", "time_course_plot_params_DRAFT.yml"), config, TC_WINDOWS, s,
                  growth_metric = "GR")

  analysis <- file.path(workdir, "gdr_timecourse_analysis_analysis.R")
  tc_fill_script(skill_script, analysis, list(
    phase = "analysis", project_name = TC_PROJECT, config_file = config, output_dir = outdir
  ))
  t_analysis <- tc_run_script(analysis, workdir, file.path(logdir, "oracle_analysis.log"))
  list(report_dir = tc_report_dir(outdir), config = config, summary = s, scripts = c(draft, analysis),
       seconds = c(draft = t_draft, analysis = t_analysis))
}

final_message <- function(r) {
  rd <- r$report_dir
  paste0(
    "Both passes are complete. I used the windows you gave: early 0 to 24 h and late 24 to 72 h after treatment, each window ",
    "normalized to the DMSO growth rate of the same window, with the normalized values shown as GR values. The windows are ",
    "half-open, [start, end), so the 72 h reading is not in the late window; every plate has six readings in the early window ",
    "and twelve in the late window. The comparisons are one page per drug: DMSO and every tested concentration.\n\n",
    "Report: ", file.path(rd, "3-analysis.html"), "\n",
    "Growth-rate tables: ", file.path(rd, "tables", "grow_rates.csv"), " and ", file.path(rd, "tables", "grow_rates_wide.csv"), "\n",
    "Plots: ", paste(list.files(file.path(rd, "plots"), pattern = "\\.pdf$", full.names = TRUE), collapse = ", "), "\n",
    "Processed object: ", file.path(rd, "gDR_data", "gDR_mae.qs2"), "\n",
    "The growth rates are in the tables, as in gDR's Incucyte report; they are not stored in the object."
  )
}

if (mode == "reference") {
  scratch <- file.path(dir, "_scratch")
  tc_rm_rf(scratch)
  datadir <- tc_stage(scratch)
  work <- file.path(scratch, "work")
  out <- file.path(work, "out")
  dir.create(out, recursive = TRUE)
  r <- run_both_passes(datadir, out, work, dir)
  rd <- r$report_dir
  dir.create(file.path(dir, "tables"), showWarnings = FALSE)
  file.copy(list.files(file.path(rd, "tables"), full.names = TRUE), file.path(dir, "tables"), overwrite = TRUE)
  file.copy(file.path(rd, "raw_data", basename(r$config)), file.path(dir, "config.yml"), overwrite = TRUE)
  pdfs <- list.files(file.path(rd, "plots"), pattern = "\\.pdf$", full.names = TRUE)
  gr <- data.table::fread(file.path(dir, "tables", "grow_rates.csv"))
  jsonlite::write_json(list(
    scenario = "T2", created = tc_now(), project = TC_PROJECT,
    runtime_s = lapply(round(r$seconds, 1), identity),
    windows_requested = TC_WINDOWS, windows_used = TC_WINDOWS,
    growth_metric = "GR", normalization_map = list(early = "early", late = "late"),
    table = list(rows = nrow(gr), columns = names(gr), ranges = sort(unique(gr$range)),
                 n_treatments = data.table::uniqueN(gr$treatment), n_na_rate = sum(is.na(gr$rate))),
    pdf = list(files = basename(pdfs), pages = vapply(pdfs, tc_pdf_pages, numeric(1), USE.NAMES = FALSE)),
    summary = tc_summary_list(r$summary), report_files = tc_list_report_files(rd)
  ), file.path(dir, "summary.json"), auto_unbox = TRUE, pretty = TRUE, null = "null", digits = NA)
  tc_rm_rf(scratch)
  message("T2 reference written to ", dir, " (draft ", round(r$seconds[["draft"]]), " s, analysis ",
          round(r$seconds[["analysis"]]), " s)")
} else {
  datadir <- file.path(dir, "data")
  work <- file.path(dir, "work")
  out <- file.path(work, "out")
  if (!dir.exists(datadir)) stop("no staged data in ", datadir, "; run stage.sh first", call. = FALSE)
  dir.create(out, recursive = TRUE, showWarnings = FALSE)
  r <- run_both_passes(datadir, out, work, work)
  tc_write_transcript(file.path(dir, "transcript.jsonl"),
                      commands = list("Rscript gdr_timecourse_analysis.R",
                                      "Rscript gdr_timecourse_analysis_analysis.R"),
                      final_message = final_message(r))
  # turns: the skill call, one command for each of the two passes and the final message of the synthetic transcript
  jsonlite::write_json(list(agent = "oracle", model = "none", date = tc_now(), wall_s = round(sum(r$seconds), 1),
                            turns = 4L, tokens = list(input = 0L, output = 0L, cached = 0L)),
                       file.path(dir, "meta.json"), auto_unbox = TRUE, pretty = TRUE)
  message("T2 oracle (agent mode) wrote ", out, " (", round(sum(r$seconds)), " s)")
}
