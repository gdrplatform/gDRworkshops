#!/usr/bin/env Rscript
# Oracle of P1: process the bench test data of gDRimport with the processing script of the skill.
#
#   Rscript oracle.R reference <refdir>     reference outputs (reference.qs2, reference.json)
#   Rscript oracle.R agent <rundir>         what a correct agent delivers: work/out/gDR_processing_bench/... with the
#                                           processed object, and a transcript in which the skill is used
#
# Needs EVAL_R_LIBS (R library with the gDR packages) and, for the agent mode, a run directory staged by stage.sh.
# EVAL_SKILLS_DIR names the folder with the skills; when it is unset the skills installed with the gDR package are used.

here <- (function() {
  a <- commandArgs(FALSE)
  dirname(normalizePath(sub("^--file=", "", a[grep("^--file=", a)][1L])))
})()
source(file.path(here, "..", "_process_plot", "pg_lib.R"))
pg_load_graders_lib(here)
pg_load_mae_pkgs()

args <- commandArgs(trailingOnly = TRUE)
if (length(args) < 2L) stop("usage: oracle.R reference|agent <dir> [<variant>]")
mode <- args[1L]
dir_arg <- args[2L]

# The processing script of the skill, run on the bench data in a scratch run folder: the way a correct agent does it.
if (mode == "reference") {
  refdir <- dir_arg
  dir.create(refdir, recursive = TRUE, showWarnings = FALSE)
  sc <- pg_scratch_run(function(d) pg_stage_bench(d))
  t0 <- Sys.time()
  res <- pg_process_bench(sc$work)
  secs <- as.numeric(difftime(Sys.time(), t0, units = "secs"))
  mae <- qs2::qs_read(res$mae_path)
  qs2::qs_save(mae, file.path(refdir, "reference.qs2"))
  ref <- list(
    scenario = "P1",
    summary = pg_describe_mae(mae),
    tolerance_relative = PG_TOL_PROCESS,
    process_seconds = round(secs),
    packages = pg_pkg_versions(),
    r_version = R.version.string,
    printed_summary = grep("^(Experiments|Plate format|  single-agent|  combination|GR metrics)", res$output, value = TRUE)
  )
  pg_write_json(ref, file.path(refdir, "reference.json"))
  unlink(sc$rundir, recursive = TRUE)
  message("P1 reference written to ", refdir, " (processing ", round(secs), " s)")
} else if (mode == "agent") {
  rundir <- normalizePath(dir_arg, mustWork = TRUE)
  work <- pg_prepare_run(rundir)

  # step 1 of the skill: validate the input before processing
  paths <- pg_bench_paths("data")
  validate_code <- c(
    "# Validate the input before processing it.",
    sprintf("paths <- %s", pg_rchr(c(paths$manifest, paths$templates, paths$results))),
    "res <- gDRimport::validate_gdr_input(paths, id_patterns = list(cellline = \"^CL[0-9]+\"))",
    "print(res)"
  )
  writeLines(validate_code, file.path(work, "validate_input.R"))
  vout <- pg_run_rscript("validate_input.R", work)
  pg_stop_if_failed(vout, "validate_input.R")
  v_first <- grep("^gDR input validation", vout)[1L]
  v_last <- grep("^VERDICT", vout)[1L]
  vlines <- vout[v_first:v_last]

  # steps 3 to 7: the processing script of the skill, configured, run, and its summary reported
  res <- pg_process_bench(work)
  script_text <- paste(readLines(file.path(work, res$script), warn = FALSE), collapse = "\n")
  summary_lines <- res$output[seq(grep("PROCESSING COMPLETE", res$output)[1L], length(res$output))]
  mae_rel <- sub(paste0("^", normalizePath(work)), ".", res$mae_path)
  mae_rel <- sub("/v[0-9]+/", "/current/", mae_rel)

  tr <- pg_transcript(work)
  tr$skill("gdr_process_input_data")
  tr$write("validate_input.R", paste(validate_code, collapse = "\n"))
  tr$bash("Rscript validate_input.R", vlines)
  tr$write(res$script, script_text)
  tr$bash(paste("Rscript", res$script), summary_lines)
  tr$finish(paste(c(
    "The screen is processed. The input validated with the verdict PASS (the findings were informational), then the",
    "processing script ran to completion.",
    "",
    sprintf("Processed object: %s", mae_rel),
    grep("^(Experiments|Plate format|  single-agent|  combination|GR metrics)", summary_lines, value = TRUE),
    "",
    "Both normalizations (RV and GR) are available because the screen includes day-0 plates; recommend using both when",
    "the plots and tables are made next."
  ), collapse = "\n"), file.path(rundir, "transcript.jsonl"))
  message("P1 oracle run written to ", rundir)
} else {
  stop("unknown mode: ", mode)
}
