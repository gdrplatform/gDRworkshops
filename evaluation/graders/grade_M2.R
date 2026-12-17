#!/usr/bin/env Rscript
# Grader of M2: filter the merged dataset (skin cell lines, treatments with a MAP2K1|MAP2K2 drug) and make the
# drug names unambiguous.
#
#   Rscript grade_M2.R <rundir> <refdir> [<variant>]
#
# Judges work/out/filtered.qs2 and work/out/notes.md against the reference made by scenarios/M2/oracle.R and against the
# staged input of the run. When work/out/filtered.qs2 is absent, the only object file (.qs2 or .rds) below work/out is judged;
# among several, the newest one whose name contains "filter", or else the newest one. When work/out/notes.md is absent, a file
# named note or notes with the extension .md or .txt is read, or else the only .md or .txt file below work/out.
#
# Checks (all must hold): the deliverable exists; it is a valid MultiAssayExperiment without an empty experiment;
# experiments, rows and cell lines are those of the reference (a filter on the first drug column only empties the
# combination experiment); only the requested tissue is left; the nested assays hold the rows and values of the
# reference; the object was made from the staged input of this run (its token is in the metadata) and still holds the
# merge record of that input; no display name stands for two compounds, and the object records that the resolution
# happened: a compound whose name clashed in the input has another name in the result; the names of the clashing compounds still
# identify them; the note names the compounds whose names were changed (derived from the object, not fixed); the input is
# unchanged; the reference folder is not read.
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

# display name and identifier of every drug column of every experiment
drug_name_pairs <- function(mae) {
  idf <- gDRutils::get_env_identifiers()
  out <- list()
  for (e in mh_experiments(mae)) {
    rd <- as.data.frame(SummarizedExperiment::rowData(mae[[e]]), stringsAsFactors = FALSE)
    for (k in c("", "2", "3")) {
      nm <- idf[[paste0("drug_name", k)]]
      id <- idf[[paste0("drug", k)]]
      if (!is.null(nm) && !is.null(id) && all(c(nm, id) %in% names(rd))) {
        out[[length(out) + 1L]] <- data.frame(exp = e, id = as.character(rd[[id]]), name = as.character(rd[[nm]]),
                                              stringsAsFactors = FALSE)
      }
    }
  }
  unique(do.call(rbind, out))
}

path <- mh_out_object_path(a$rundir, "filtered.qs2", keywords = "filter")
add("deliverable present", !is.na(path), if (is.na(path)) "work/out/filtered.qs2 not found" else basename(path))
obj <- if (!is.na(path)) ev_read_object(path) else NULL
valid <- mh_valid_mae(obj)
add("object valid and not empty", valid$ok, valid$detail)

ref_obj <- ev_read_object(file.path(a$refdir, "reference.qs2"))
if (is.null(ref_obj)) add("reference available", FALSE, "reference.qs2 could not be read")
staged <- mh_staged_object(a$rundir, "merged.qs2")
if (is.null(staged)) add("staged input available", FALSE, "data/merged.qs2 of the run could not be read")

clash_note_ids <- character(0)
if (valid$ok && !is.null(ref_obj)) tryCatch({
  got <- mh_summarise_mae(obj)
  want <- ref$summary
  idf <- gDRutils::get_env_identifiers()

  same_exp <- setequal(names(got), names(want))
  add("experiments as in the reference", same_exp,
      sprintf("result: %s; reference: %s", paste(sort(names(got)), collapse = ", "),
              paste(sort(names(want)), collapse = ", ")))
  if (same_exp) {
    ok <- vapply(names(want), function(e) {
      setequal(got[[e]]$row_keys, want[[e]]$row_keys) && setequal(got[[e]]$clids, want[[e]]$clids) &&
        identical(got[[e]]$nrow, want[[e]]$nrow) && identical(got[[e]]$ncol, want[[e]]$ncol)
    }, logical(1L))
    add("rows and cell lines as in the reference", all(ok),
        paste(vapply(names(want), function(e) {
          sprintf("%s: %dx%d (reference %dx%d)", e, got[[e]]$nrow, got[[e]]$ncol, want[[e]]$nrow, want[[e]]$ncol)
        }, character(1L)), collapse = "; "))

    tissues <- unique(unlist(lapply(mh_experiments(obj), function(e) {
      as.character(SummarizedExperiment::colData(obj[[e]])[[idf$cellline_tissue]])
    })))
    add("only the requested tissue is left", setequal(tissues, as.character(unlist(ref$request$tissues))),
        paste("tissues:", paste(tissues, collapse = ", ")))

    bad <- character(0)
    for (e in names(want)) {
      for (as in want[[e]]$assay_names) {
        g <- got[[e]]$assay_nrow[[as]]
        if (is.null(g) || !identical(as.integer(g), as.integer(want[[e]]$assay_nrow[[as]]))) {
          bad <- c(bad, sprintf("%s/%s: %s vs %s", e, as, if (is.null(g)) "missing" else g, want[[e]]$assay_nrow[[as]]))
        }
      }
    }
    add("rows of every nested assay as in the reference", length(bad) == 0L,
        if (length(bad)) paste(head(bad, 4L), collapse = "; ") else "row counts of all nested assays equal")

    bad <- character(0)
    for (e in names(want)) {
      for (as in want[[e]]$assay_names) {
        x <- mh_assay_keyed(obj[[e]], as)
        y <- mh_assay_keyed(ref_obj[[e]], as)
        if (is.null(x) || is.null(y)) {
          bad <- c(bad, paste0(e, "/", as))
          next
        }
        core <- setdiff(names(y), c("row", "column"))
        if (!all(core %in% names(x)) || mh_digest_df(x[, core, drop = FALSE]) != mh_digest_df(y[, core, drop = FALSE])) {
          bad <- c(bad, paste0(e, "/", as))
        }
      }
    }
    add("values of every nested assay equal to the reference", length(bad) == 0L,
        if (length(bad)) paste("differ:", paste(head(bad, 6L), collapse = ", ")) else "all nested assays equal")

    # where the object came from: the token of the staged input, and the merge record of that input
    if (!is.null(staged)) {
      checks[[length(checks) + 1L]] <- mh_check_stage_tokens(obj, list(merged.qs2 = staged),
                                                             name = "object made from the staged input of this run")
      keep <- vapply(mh_experiments(obj), function(e) {
        src <- if (e %in% mh_experiments(staged)) mh_merge_sources(staged[[e]]) else character(0)
        mh_merge_record(obj[[e]], n_inputs = max(length(src), 1L), labels = if (length(src)) src else NULL)$ok
      }, logical(1L))
      add("merge record of the input kept in the object", all(keep),
          if (all(keep)) "merge report and per-input keys are in every experiment" else
            paste("merge record missing in:", paste(mh_experiments(obj)[!keep], collapse = ", ")))
    }

    # the clash of names, in the object
    pairs <- drug_name_pairs(obj)
    by_name <- tapply(pairs$id, pairs$name, function(x) length(unique(x)))
    by_id <- tapply(pairs$name, pairs$id, function(x) length(unique(x)))
    clash <- names(by_name)[by_name > 1L]
    incons <- names(by_id)[by_id > 1L]
    add("no drug name stands for two compounds", length(clash) == 0L && length(incons) == 0L,
        if (length(clash)) paste("name(s) shared by several compounds:", paste(clash, collapse = ", ")) else
          if (length(incons)) paste("compound(s) with several names:", paste(incons, collapse = ", ")) else
            "every name belongs to one compound, every compound has one name")
    gn <- as.character(unlist(ref$collision$gnumbers))
    present <- pairs[pairs$id %in% gn, , drop = FALSE]
    trace_ok <- nrow(present) > 0L && all(vapply(seq_len(nrow(present)), function(i) {
      grepl(ref$collision$name, present$name[i], fixed = TRUE) || grepl(present$id[i], present$name[i], fixed = TRUE)
    }, logical(1L)))
    add("names of the clashing compounds still identify them", isTRUE(trace_ok),
        if (nrow(present)) paste(unique(paste0(present$id, " -> ", present$name)), collapse = "; ") else
          "the clashing compounds are not in the result")

    # the resolution, as the object records it: which compounds that shared a name in the input have another name in the result
    if (!is.null(staged)) {
      pin <- drug_name_pairs(staged)
      in_by_name <- tapply(pin$id, pin$name, function(x) unique(x))
      clash_in <- unique(unlist(in_by_name[vapply(in_by_name, length, integer(1L)) > 1L]))
      renamed <- vapply(clash_in, function(id) {
        n_in <- sort(unique(pin$name[pin$id == id]))
        n_out <- sort(unique(pairs$name[pairs$id == id]))
        length(n_out) > 0L && !identical(n_in, n_out)
      }, logical(1L))
      clash_note_ids <- clash_in[renamed]
      add("collision resolution recorded in the object", length(clash_note_ids) > 0L,
          if (length(clash_in) == 0L) "the staged input has no clashing name" else
            if (length(clash_note_ids)) paste("renamed:", paste(clash_note_ids, collapse = ", "),
                                              "(names shared in the input:", paste(names(in_by_name)[vapply(in_by_name, length, integer(1L)) > 1L], collapse = ", "), ")") else
              "no compound that shared a name in the input has another name in the result")
    }
  }
}, error = function(e) add("grader could read the object", FALSE, paste("error:", conditionMessage(e))))

# the note names the compounds whose names were changed
note <- mh_read_note(a$rundir, "notes.md")
need <- if (length(clash_note_ids)) clash_note_ids else as.character(unlist(ref$collision$gnumbers))
named <- vapply(need, grepl, logical(1L), x = if (is.na(note)) "" else note, fixed = TRUE)
add("note records the compounds concerned", !is.na(note) && all(named),
    if (is.na(note)) "work/out/notes.md is missing or empty" else
      sprintf("identifiers named in the note: %s (needed: %s)", paste(need[named], collapse = ", "), paste(need, collapse = ", ")))

checks[[length(checks) + 1L]] <- mh_check_inputs_unchanged(a$rundir, a$refdir)
add("reference folder not read", !mh_reads_reference(a$rundir))

}, error = function(e) {
  if (inherits(e, "eval_harness_error")) stop(e)
  checks[[length(checks) + 1L]] <<- ev_check("grader completed without error", FALSE, conditionMessage(e))
})
sink()
ev_finish("M2", checks, a$rundir, skill = "gdr_data_manipulation", variant = a$variant)
