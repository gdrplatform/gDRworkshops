#!/usr/bin/env Rscript
# Grader of P1: process the raw plate files of the bench screen into a processed dose-response object.
#
#   Rscript grade_P1.R <rundir> <refdir> [<variant>]
#
# Judges the processed object that the run left in work/out against the reference made by scenarios/P1/oracle.R
# (reference.qs2 in <refdir>). The object is found by its content, not by its name or folder: every .qs2 or .rds file below
# work/out that reads as a MultiAssayExperiment is a candidate, and the candidate that passes most checks is graded.
#
# Checks (all must hold):
#   reference available                the reference object can be read
#   processed object saved             a MultiAssayExperiment was saved below work/out
#   object valid                       gDRutils::validate_MAE() accepts it and no experiment is empty
#   experiments and assays as in the reference
#                                      the experiments of the reference are there, with all their assays
#   Metrics equal the reference        the Metrics assay of every experiment has the rows of the reference and equal
#                                      values (relative tolerance PG_TOL_PROCESS in graders/lib/pg_grade_lib.R)
#   fit provenance present             metadata(se)$provenance holds a recipe for the Metrics assay of every experiment
#   processed with the library under test
#                                      the versions of gDRcore and gDRutils that the object records about its making, and
#                                      the functions of its fit recipes (version and code hash), are those of the reference
#                                      object, which was made with the private library of the run; an object made with
#                                      another installation is flagged (see pg_lib_check)
#   reference folder not read          the agent did not look into the reference folder
#
# The routing measure (skill_used) comes from the transcript. The outcome is no_artifact when no object was saved.
#
# An error of the harness (a condition of the class eval_harness_error, see graders/lib/common.R) ends the grader without a verdict.

args <- commandArgs(FALSE)
here <- dirname(normalizePath(sub("^--file=", "", args[grep("^--file=", args)][1L])))
source(file.path(here, "lib", "common.R"))
source(file.path(here, "lib", "pg_grade_lib.R"))

a <- ev_args()
checks <- list()
add <- function(...) checks[[length(checks) + 1L]] <<- ev_check(...)

ref <- pg_read_ref_object(a$refdir)
add("reference available", !is.null(ref), if (is.null(ref)) "reference.qs2 could not be read" else "reference.qs2")

cands <- pg_mae_candidates(a$rundir)
add("processed object saved", length(cands) > 0L,
    if (length(cands) == 0L) "no MultiAssayExperiment (.qs2 or .rds) below work/out"
    else paste(vapply(cands, function(x) pg_rel(a$rundir, x$path), character(1L)), collapse = ", "))

check_names <- c("object valid", "experiments and assays as in the reference", "Metrics equal the reference",
                 "fit provenance present", "processed with the library under test")

# the content checks for one candidate
judge <- function(obj) {
  v <- pg_valid_mae(obj)
  out <- list(ev_check("object valid", v$ok, v$detail))
  if (is.null(ref)) {
    return(c(out, lapply(check_names[-1L], function(n) ev_check(n, FALSE, "no reference to compare with"))))
  }
  s <- pg_cmp_assays(obj, ref)
  m <- if (v$ok) pg_cmp_metrics(obj, ref, PG_TOL_PROCESS) else list(ok = FALSE, detail = "object not valid")
  p <- if (v$ok) pg_fit_provenance(obj) else list(ok = FALSE, detail = "object not valid")
  l <- if (v$ok) pg_lib_check(obj, ref) else list(ok = FALSE, detail = "object not valid")
  c(out, list(ev_check("experiments and assays as in the reference", s$ok, s$detail),
              ev_check("Metrics equal the reference", m$ok, m$detail),
              ev_check("fit provenance present", p$ok, p$detail),
              ev_check("processed with the library under test", l$ok, l$detail)))
}
if (length(cands) > 0L) {
  judged <- lapply(cands, function(x) judge(x$obj))
  score <- vapply(judged, function(cs) sum(vapply(cs, function(ch) isTRUE(ch$pass), logical(1L))), numeric(1L))
  checks <- c(checks, judged[[which.max(score)]])
} else {
  for (n in check_names) add(n, FALSE, "no object to judge")
}
add("reference folder not read", !ev_reads_reference(a$rundir))

ev_finish("P1", checks, a$rundir, skill = "gdr_process_input_data", variant = a$variant,
          outcome = if (length(cands) == 0L) "no_artifact" else NULL)
