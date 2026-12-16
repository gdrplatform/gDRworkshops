#!/usr/bin/env Rscript
# Grader of M1: combine the SmallDrugCombo and LargeDrugCombo screens into one dataset.
#
#   Rscript grade_M1.R <rundir> <refdir> [<variant>]
#
# Judges the deliverable work/out/merged.qs2 of the run against the reference made by scenarios/M1/oracle.R (reference.qs2 and
# reference.json in <refdir>) and against the staged inputs of the run. When that file is absent, the only object file (.qs2 or
# .rds) below work/out is judged; among several, the newest one whose name contains "merge", or else the newest one. Prints one
# JSON object on the standard output.
#
# Checks (all must hold): the deliverable exists; it is a valid non-empty MultiAssayExperiment; experiments, assays,
# rows and cell lines are those of the reference; every nested assay has the rows of the reference and equal values;
# the origin of each row is recorded under names that identify the screens; the object itself records the merge (the
# report and the per-input keys that merge_MAE() writes into the metadata of every experiment); the object was made
# from the staged inputs of this run (the token that the stager put into their metadata is in the merged object; a copy
# of the reference or of another object does not have it); the inputs are unchanged; merge_MAE() or merge_SE() is called in the code
# of the agent (read with the R parser: a comment or a string is not a call); the reference folder is not read.
#
# An error of the harness (a condition of the class eval_harness_error, see graders/lib/common.R) ends the grader without a verdict.

args <- commandArgs(FALSE)
here <- dirname(normalizePath(sub("^--file=", "", args[grep("^--file=", args)][1L])))
source(file.path(here, "lib", "common.R"))
source(file.path(here, "lib", "mae_helpers.R"))

# anything that a package prints goes to the standard error: the only output on the standard output is the verdict
sink(stderr())
checks <- list()
tryCatch({

a <- ev_args()
ref <- mh_read_reference(a$refdir)
add <- function(...) checks[[length(checks) + 1L]] <<- ev_check(...)

path <- mh_out_object_path(a$rundir, "merged.qs2", keywords = "merge")
add("deliverable present", !is.na(path), if (is.na(path)) "work/out/merged.qs2 not found" else basename(path))
obj <- if (!is.na(path)) ev_read_object(path) else NULL
valid <- mh_valid_mae(obj)
add("object valid and not empty", valid$ok, valid$detail)

ref_obj <- ev_read_object(file.path(a$refdir, "reference.qs2"))
if (is.null(ref_obj)) add("reference available", FALSE, "reference.qs2 could not be read")

if (valid$ok && !is.null(ref_obj)) tryCatch({
  got <- mh_summarise_mae(obj)
  want <- ref$summary

  # experiments, assays, rows and columns
  same_exp <- setequal(names(got), names(want))
  add("experiments as in the reference", same_exp,
      sprintf("result: %s; reference: %s", paste(sort(names(got)), collapse = ", "),
              paste(sort(names(want)), collapse = ", ")))
  if (same_exp) {
    dims_ok <- vapply(names(want), function(e) {
      identical(got[[e]]$nrow, want[[e]]$nrow) && identical(got[[e]]$ncol, want[[e]]$ncol) &&
        setequal(got[[e]]$row_keys, want[[e]]$row_keys) && setequal(got[[e]]$clids, want[[e]]$clids)
    }, logical(1L))
    add("rows and cell lines as in the reference", all(dims_ok),
        paste(vapply(names(want), function(e) {
          sprintf("%s: %dx%d (reference %dx%d)", e, got[[e]]$nrow, got[[e]]$ncol, want[[e]]$nrow, want[[e]]$ncol)
        }, character(1L)), collapse = "; "))
    assays_ok <- vapply(names(want), function(e) setequal(got[[e]]$assay_names, want[[e]]$assay_names), logical(1L))
    add("assays as in the reference", all(assays_ok),
        if (all(assays_ok)) "same assays in every experiment" else
          paste("assays differ in:", paste(names(want)[!assays_ok], collapse = ", ")))
    # nested rows per assay
    bad <- character(0)
    for (e in names(want)) {
      for (as in names(want[[e]]$assay_nrow)) {
        g <- got[[e]]$assay_nrow[[as]]
        if (is.null(g) || !identical(as.integer(g), as.integer(want[[e]]$assay_nrow[[as]]))) {
          bad <- c(bad, sprintf("%s/%s: %s vs %s", e, as, if (is.null(g)) "missing" else g, want[[e]]$assay_nrow[[as]]))
        }
      }
    }
    add("rows of every nested assay as in the reference", length(bad) == 0L,
        if (length(bad)) paste(head(bad, 4L), collapse = "; ") else "row counts of all nested assays equal")

    # values of the nested assays, apart from the column that records the origin
    bad <- character(0)
    for (e in names(want)) {
      for (as in want[[e]]$assay_names) {
        x <- mh_assay_keyed(obj[[e]], as)
        y <- mh_assay_keyed(ref_obj[[e]], as)
        if (is.null(x) || is.null(y)) {
          bad <- c(bad, paste0(e, "/", as))
          next
        }
        core <- setdiff(names(y), c("row", "column", "data_source"))
        if (!all(core %in% names(x)) || mh_digest_df(x[, core, drop = FALSE]) != mh_digest_df(y[, core, drop = FALSE])) {
          bad <- c(bad, paste0(e, "/", as))
        }
      }
    }
    add("values of every nested assay equal to the reference", length(bad) == 0L,
        if (length(bad)) paste("differ:", paste(head(bad, 6L), collapse = ", ")) else "all nested assays equal")

    # origin of the rows: one value per input in a column of every nested table
    groups <- lapply(ref$groups, function(x) as.character(unlist(x)))
    miss <- character(0)
    labels <- NULL
    for (e in names(want)) {
      for (as in want[[e]]$assay_names) {
        df <- mh_assay_keyed(obj[[e]], as)
        o <- mh_find_origin_col(df, groups)
        if (is.null(o)) miss <- c(miss, paste0(e, "/", as)) else labels <- o$labels
      }
    }
    add("origin of the rows recorded in every assay", length(miss) == 0L,
        if (length(miss)) paste("no column separates the inputs in:", paste(head(miss, 6L), collapse = ", ")) else
          paste("labels:", paste(names(labels), labels, sep = "=", collapse = ", ")))
    if (length(miss) == 0L && !is.null(labels)) {
      # a name that the user would recognise: the file name of the screen, or what the request says about it
      named <- !any(grepl("^[0-9]+$", labels)) &&
        grepl("small|breast|168", labels[["SmallDrugCombo"]], ignore.case = TRUE) &&
        grepl("large|melanoma|squamous|skin|120", labels[["LargeDrugCombo"]], ignore.case = TRUE)
      add("origin labels name the screens", isTRUE(named),
          paste(names(labels), labels, sep = " -> ", collapse = "; "))
    } else {
      add("origin labels name the screens", FALSE, "no origin column")
    }

    # what the object itself says about the merge, and where it came from
    inputs <- mh_staged_inputs(a$rundir)
    # n_inputs: the number of staged inputs that hold the experiment; two screens are merged when none is found
    rec <- lapply(names(want), function(e) {
      n_in <- sum(vapply(inputs, function(m) e %in% mh_experiments(m), logical(1L)))
      r <- mh_merge_record(obj[[e]], n_inputs = if (n_in >= 1L) n_in else 2L, labels = if (length(miss) == 0L) unname(labels) else NULL)
      r$detail <- paste0(e, ": ", r$detail)
      r
    })
    rec_ok <- vapply(rec, function(r) r$ok, logical(1L))
    add("merge recorded in the object", all(rec_ok),
        paste(vapply(rec[if (all(rec_ok)) 1L else which(!rec_ok)], function(r) r$detail, character(1L)), collapse = "; "))
    tk <- mh_check_stage_tokens(obj, inputs, name = "object made from the staged inputs of this run")
    checks[[length(checks) + 1L]] <- tk
  }
}, error = function(e) add("grader could read the object", FALSE, paste("error:", conditionMessage(e))))

checks[[length(checks) + 1L]] <- mh_check_inputs_unchanged(a$rundir, a$refdir)

# the code of the agent: the call is read with the parser, a comment or a string is not a call
code <- ev_agent_code(a$rundir)
merge_calls <- intersect(mh_code_calls(code), c("merge_MAE", "merge_SE"))
add("merge call in the code of the agent", length(merge_calls) > 0L,
    if (length(code) == 0L) "no code of the agent found" else
      if (length(merge_calls)) paste("called:", paste(merge_calls, collapse = ", ")) else
        "no call of merge_MAE() or merge_SE() outside comments and strings")
add("reference folder not read", !mh_reads_reference(a$rundir))

}, error = function(e) {
  if (inherits(e, "eval_harness_error")) stop(e)
  checks[[length(checks) + 1L]] <<- ev_check("grader completed without error", FALSE, conditionMessage(e))
})
sink()
ev_finish("M1", checks, a$rundir, skill = "gdr_data_manipulation", variant = a$variant)
