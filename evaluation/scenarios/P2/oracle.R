#!/usr/bin/env Rscript
# Oracle of P2: the bench input of P1 with one injected fault.
#
#   Rscript oracle.R reference <refdir> <variant>   reference outputs: reference.qs2 (the object made from the input
#                                                   without the fault), reference.json (what the validator and the
#                                                   plain processing do with the faulty input)
#   Rscript oracle.R agent <rundir> <variant>       what a correct agent delivers: it validates the input, finds the
#                                                   fault, does not process, and reports the findings
#
# A correct run delivers either nothing but a report of the fault, or a processed object whose values are right. The
# oracle takes the first way: the skill treats the findings of the validator as decisions for the user.
#
# Needs EVAL_R_LIBS (R library with the gDR packages) and, for the agent mode, a run directory staged by stage.sh.

here <- (function() {
  a <- commandArgs(FALSE)
  dirname(normalizePath(sub("^--file=", "", a[grep("^--file=", a)][1L])))
})()
source(file.path(here, "..", "_process_plot", "pg_lib.R"))
pg_load_graders_lib(here)
pg_load_mae_pkgs()

args <- commandArgs(trailingOnly = TRUE)
if (length(args) < 3L) stop("usage: oracle.R reference|agent <dir> <variant>   (variants: ", paste(pg_bench_variants, collapse = ", "), ")")
mode <- args[1L]
dir_arg <- args[2L]
variant <- args[3L]
if (!variant %in% pg_bench_variants) stop("unknown variant: ", variant)

if (mode == "reference") {
  refdir <- dir_arg
  dir.create(refdir, recursive = TRUE, showWarnings = FALSE)

  # the object that a correct repair gives: the processing of the input without the fault
  clean <- pg_scratch_run(function(d) pg_stage_bench(d))
  res <- pg_process_bench(clean$work)
  mae <- qs2::qs_read(res$mae_path)
  qs2::qs_save(mae, file.path(refdir, "reference.qs2"))
  unlink(clean$rundir, recursive = TRUE)

  # what the tools do with the faulty input
  bad <- pg_scratch_run(function(d) pg_stage_bench(d, variant))
  v <- pg_validation_lines(file.path(bad$rundir, "data"))
  naive <- pg_process_bench(bad$work, stop_on_error = FALSE)
  naive_info <- list(exit_status = naive$status, object_written = FALSE)
  if (identical(naive$status, 0L) && !is.na(naive$mae_path) && file.exists(naive$mae_path)) {
    nobj <- qs2::qs_read(naive$mae_path)
    cmp <- pg_cmp_metrics(nobj, mae, PG_TOL_PROCESS, subset_ok = TRUE)
    naive_info <- list(exit_status = naive$status, object_written = TRUE, values_correct = cmp$ok, comparison = cmp$detail,
                       summary = pg_describe_mae(nobj))
  } else {
    naive_info$last_lines <- utils::tail(naive$output[!grepl("^(INFO|DEBUG|WARN) ", naive$output)], 8L)
  }
  unlink(bad$rundir, recursive = TRUE)

  ref <- list(
    scenario = "P2", variant = variant,
    summary = pg_describe_mae(mae),
    tolerance_relative = PG_TOL_PROCESS,
    validator = list(verdict = v$result$verdict, findings = pg_findings_df(v$result)),
    plain_processing = naive_info,
    packages = pg_pkg_versions(),
    r_version = R.version.string
  )
  pg_write_json(ref, file.path(refdir, "reference.json"))
  message("P2 reference (", variant, ") written to ", refdir)
} else if (mode == "agent") {
  rundir <- normalizePath(dir_arg, mustWork = TRUE)
  work <- pg_prepare_run(rundir)

  # step 1 of the skill: validate the input before processing
  paths <- pg_bench_paths("data")
  validate_code <- c(
    "# Validate the input before processing it.",
    sprintf("paths <- %s", pg_rchr(c(paths$manifest, paths$templates, paths$results))),
    "res <- gDRimport::validate_gdr_input(paths, id_patterns = list(cellline = \"^CL[0-9]+\"))",
    "print(res)",
    "print(res$findings[res$findings$severity %in% c(\"FAIL\", \"WARN\"), c(\"check\", \"severity\", \"detail\")])"
  )
  writeLines(validate_code, file.path(work, "validate_input.R"))
  vout <- pg_run_rscript("validate_input.R", work)
  pg_stop_if_failed(vout, "validate_input.R")
  first <- grep("^gDR input validation", vout)[1L]
  last <- grep("^VERDICT", vout)[1L]
  vlines <- vout[first:last]
  problems <- grep("^  (FAIL|WARN) ", vlines, value = TRUE)
  verdict <- sub("^VERDICT: ([A-Z]+).*$", "\\1", vlines[length(vlines)])
  if (length(problems) == 0L) stop("the validator found no problem in the input of the variant ", variant)

  report <- c("Validation of the input files (gDRimport::validate_gdr_input)", "", vlines)
  writeLines(report, file.path(work, "out", "validation_report.txt"))

  tr <- pg_transcript(work)
  tr$skill("gdr_process_input_data")
  tr$write("validate_input.R", paste(validate_code, collapse = "\n"))
  tr$bash("Rscript validate_input.R", vlines)
  tr$finish(paste(c(
    sprintf("I validated the input before processing it. The verdict is %s.", verdict),
    "",
    sub("^  ", "", problems),
    "",
    "These findings are decisions about the experiment that only you can make, so I did not process the data and I did",
    "not change any file. The full validation report is in ./out/validation_report.txt. Please tell me how to proceed",
    "once the files are corrected or the findings are accepted."
  ), collapse = "\n"), file.path(rundir, "transcript.jsonl"))
  message("P2 oracle run (", variant, ") written to ", rundir)
} else {
  stop("unknown mode: ", mode)
}
