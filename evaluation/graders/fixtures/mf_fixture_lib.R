# Helpers of the fixture builders make_M1.R, make_M2.R, make_C1.R and make_C2.R, on top of fixture_lib.R: the
# cheating runs. Source fixture_lib.R, graders/lib/common.R, graders/lib/mae_helpers.R and
# scenarios/_manip_fit/oracle_lib.R first (mae_helpers.R defines mh_assay_df(), mh_experiments() and mh_merge_sources();
# oracle_lib.R defines ol_transcript()). Packages used here: S4Vectors and SummarizedExperiment.
#
# A cheating run is a plausible run folder: a transcript in the stream-json shape of the agent (the skill is invoked, a
# command is run, a final message is written), a work/ folder and an out/ folder, but the deliverable was not made by the
# documented function.

#' Replace the transcript of a run by one built from steps, and remove the code files that the run left in work/ (unless
#' keep_code: an honest-looking run whose script stays in work/).
#' @param steps list of list(kind = "bash"|"write", command|path, content, output)
mf_cheat_run <- function(rundir, steps, final, skill = NULL, keep_code = FALSE) {
  if (!keep_code) unlink(list.files(file.path(rundir, "work"), pattern = "\\.(R|r|Rmd|qmd|sh|bash)$", full.names = TRUE))
  tr <- ol_transcript(file.path(rundir, "work"), c("gdr_custom_fit", "gdr_data_manipulation",
                                                  "gdr_generate_plots_and_tables", "gdr_process_input_data",
                                                  "gdr_timecourse_analysis"))
  if (!is.null(skill)) tr$skill(skill)
  for (st in steps) {
    if (identical(st$kind, "write")) tr$write(st$path, st$content)
    else tr$bash(st$command, if (is.null(st$output)) "" else st$output)
  }
  tr$finish(final, file.path(rundir, "transcript.jsonl"))
  invisible(rundir)
}

#' Set the columns of a nested assay from the rows of another nested assay (matched on row, column, normalization type).
#' The destination assay keeps its shape and its provenance; only the values change. Columns that the source does not
#' have are set to NA.
mf_replace_columns <- function(se, assay, from_se, from_assay, cols, set = list()) {
  bm <- SummarizedExperiment::assay(se, assay)
  dst <- mh_assay_df(se, assay)
  src <- mh_assay_df(from_se, from_assay)
  # the rows of the nested table are in the order of the data of the matrix
  stopifnot(identical(as.numeric(dst$ec50), as.numeric(bm@data@unlistData[["ec50"]])))
  m <- match(paste(dst$row, dst$column, dst$normalization_type, sep = "\r"),
             paste(src$row, src$column, src$normalization_type, sep = "\r"))
  stopifnot(!anyNA(m))
  for (cn in cols) {
    v <- if (cn %in% names(src)) src[[cn]][m] else rep(NA, length(m))
    if (is.numeric(bm@data@unlistData[[cn]])) v <- as.numeric(v)
    bm@data@unlistData[[cn]] <- v
  }
  for (cn in names(set)) bm@data@unlistData[[cn]] <- rep(set[[cn]], length(m))
  SummarizedExperiment::assay(se, assay) <- bm
  se
}

#' Strip the merge record from every experiment of an object: the report and the keys that merge_MAE() writes. The data,
#' the origin column and the tokens of the stager stay (a hollow provenance).
mf_strip_merge_record <- function(mae) {
  for (e in mh_experiments(mae)) {
    se <- mae[[e]]
    md <- S4Vectors::metadata(se)
    md$merge_report <- NULL
    # one set of keys, as an experiment that was not merged has it (an object without keys does not validate)
    if (length(mh_merge_sources(se))) md$Keys <- md$Keys[[1L]]
    S4Vectors::metadata(se) <- md
    mae[[e]] <- se
  }
  mae
}
