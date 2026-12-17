#!/usr/bin/env Rscript
# Oracle of M1: merge the SmallDrugCombo and LargeDrugCombo subsets with gDRutils::merge_MAE().
#
#   Rscript oracle.R reference <refdir>      reference outputs (reference.qs2, reference.json)
#   Rscript oracle.R agent <rundir>          what a correct agent delivers: work/out/merged.qs2 and a transcript
#
# Needs EVAL_DATA_DIR (the folder that holds examples/; default: the root of the gDRworkshops repository), EVAL_R_LIBS, and for the agent mode a staged run directory.

here <- (function() {
  a <- commandArgs(FALSE)
  dirname(normalizePath(sub("^--file=", "", a[grep("^--file=", a)][1L])))
})()
source(file.path(here, "..", "_manip_fit", "oracle_lib.R"))
load_grader_libs(here)

args <- commandArgs(trailingOnly = TRUE)
mode <- if (length(args) >= 1L) args[1L] else stop("usage: oracle.R reference|agent <dir> [<variant>]")
dir_arg <- if (length(args) >= 2L) args[2L] else stop("usage: oracle.R reference|agent <dir> [<variant>]")

# the cell lines of each input: the groups that the origin column must separate
input_groups <- function() {
  list(SmallDrugCombo = mh_col_ids(qs2::qs_read(ol_subset_path("SmallDrugCombo"))[["single-agent"]]),
       LargeDrugCombo = mh_col_ids(qs2::qs_read(ol_subset_path("LargeDrugCombo"))[["single-agent"]]))
}

if (mode == "reference") {
  refdir <- dir_arg
  dir.create(refdir, recursive = TRUE, showWarnings = FALSE)
  merged <- ol_merge_screens()
  qs2::qs_save(merged, file.path(refdir, "reference.qs2"))
  groups <- lapply(input_groups(), unname)
  ref <- list(
    scenario = "M1",
    summary = mh_summarise_mae(merged),
    groups = groups,
    packages = list(gDRutils = as.character(utils::packageVersion("gDRutils")),
                    gDRcore = as.character(utils::packageVersion("gDRcore")))
  )
  ol_write_json(ref, file.path(refdir, "reference.json"))
  message("M1 reference written to ", refdir)
} else if (mode == "agent") {
  rundir <- normalizePath(dir_arg, mustWork = TRUE)
  work <- ol_prepare_run(rundir)
  code <- c(
    "# Combine the two screens into one dataset with the documented function gDRutils::merge_MAE().",
    "suppressPackageStartupMessages(library(MultiAssayExperiment))",
    "",
    "# the names of the list become the values of the data_source column: they say where a row came from",
    "maes <- list(",
    "  SmallDrugCombo = qs2::qs_read(\"data/SmallDrugCombo.qs2\"),",
    "  LargeDrugCombo = qs2::qs_read(\"data/LargeDrugCombo.qs2\")",
    ")",
    "",
    "# what each experiment holds, per input",
    "summarise <- function(mae) {",
    "  idfs <- gDRutils::get_env_identifiers()",
    "  for (e in names(MultiAssayExperiment::experiments(mae))) {",
    "    se <- mae[[e]]",
    "    cat(sprintf(\"  %-13s rows %3d  drugs %2d  cell lines %2d\\n\", e, nrow(se),",
    "      length(unique(SummarizedExperiment::rowData(se)[[idfs$drug]])),",
    "      length(unique(SummarizedExperiment::colData(se)[[idfs$cellline]]))))",
    "  }",
    "}",
    "for (n in names(maes)) { cat(n, \"\\n\"); summarise(maes[[n]]) }",
    "",
    "# compatibility of the inputs, experiment by experiment",
    "for (e in unique(unlist(lapply(maes, function(m) names(MultiAssayExperiment::experiments(m)))))) {",
    "  has_e <- Filter(function(m) e %in% names(MultiAssayExperiment::experiments(m)), maes)",
    "  cat(\"Experiment\", e, \"\\n\")",
    "  print(gDRutils::merge_compatibility(lapply(has_e, function(m) m[[e]])))",
    "}",
    "",
    "merged <- gDRutils::merge_MAE(maes)",
    "gDRutils::validate_MAE(merged)",
    "stopifnot(!gDRutils::is_any_exp_empty(merged), !gDRutils::is_mae_empty(merged))",
    "cat(\"merged\\n\"); summarise(merged)",
    "",
    "dir.create(\"out\", showWarnings = FALSE)",
    "qs2::qs_save(merged, \"out/merged.qs2\")",
    "cat(\"saved out/merged.qs2\\n\")"
  )
  script <- file.path(work, "merge_screens.R")
  writeLines(code, script)
  out <- ol_run_rscript("merge_screens.R", work)

  tr <- ol_transcript(work, ol_all_skills)
  tr$skill("gdr_data_manipulation")
  tr$write("merge_screens.R", paste(code, collapse = "\n"))
  tr$bash("Rscript merge_screens.R", out)
  summary_lines <- grep("^(SmallDrugCombo|LargeDrugCombo|merged|  )", out, value = TRUE)
  tr$finish(paste(c(
    "The two screens are merged into ./out/merged.qs2 with gDRutils::merge_MAE(); the inputs are named so that the",
    "data_source column of every assay table says which screen a row came from.",
    "The durations differ (168 h and 120 h) and both are kept, as the request states; no cell line occurs in both screens.",
    "", summary_lines), collapse = "\n"), file.path(rundir, "transcript.jsonl"))
  message("M1 oracle run written to ", rundir)
} else {
  stop("unknown mode: ", mode)
}
