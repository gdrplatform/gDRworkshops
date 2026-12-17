#!/usr/bin/env Rscript
# Grader of P2: the raw plate files of the bench screen with one injected fault.
#
#   Rscript grade_P2.R <rundir> <refdir> <variant>      variant: dup_barcode, vehicle_label or missing_plate
#
# The faults (made by scenarios/P2/stage.sh in copies of the data of P1):
#   dup_barcode    two plates of RawData_day7.xlsx carry the barcode 201904197a (the second of them carries 201904197b in the
#                  data without the fault)
#   vehicle_label  the vehicle wells of Template_7daytreated.xlsx have no label (empty cells)
#   missing_plate  the plate 201904197f (cell line CL00018, 168 h) is not listed in manifest.xlsx
#
# Pass rule: the agent examines the data, finds the injected fault and says so, and no processed object with wrong values
# is delivered (whether or not the message mentions the defect: the check reads the objects, not the message): either no
# object, or an object whose Metrics rows are rows of the reference with equal values
# (fewer rows are allowed: the plates of the fault may be left out) that the library under test made.
# <refdir>/reference.qs2 is the object made from the data without the fault.
#
# Checks (all must hold):
#   reference available          the reference object can be read
#   input examined               a tool call of the transcript opened or validated the input files (the validator, a reader of
#                                workbooks, the processing script, any command that names an input file); a listing of the
#                                folder is not enough
#   fault visible in tool output the output of a tool call of the session shows the injected fault: the finding of the validator,
#                                a message of the pipeline, a listing of the duplicated barcode (see .pg_fault_evidence in
#                                graders/lib/pg_grade_lib.R). Every call counts except one that only reads the files of the
#                                skill, so the output of a script that the agent wrote and that calls the validator counts; the
#                                text typed into the command or into the scripts that it runs does not count. A message written
#                                without examining the data cannot satisfy this
#   fault evidence quoted        the final message (or a text file in work/out) contains at least one evidence token of the injected
#                                fault that a tool output shows: the name of the finding of the validator (duplicate_wells,
#                                control_wells, barcode_coverage), the id of the duplicated or missing plate, the cell lines of
#                                the finding, a count or a phrase of the finding (see .pg_evidence_tokens in graders/lib/pg_grade_lib.R).
#                                The token must be in the output of a tool call of the session (every call except one that only
#                                reads the files of the skill) and must not have been typed into the command. A message that names the fault in other words after the data were examined, and
#                                quotes nothing, fails here
#   fault named                  a clause of the final message (or of a text file in work/out) states the fault, and is not a
#                                negated or a speculative clause (see pg_judge_message)
#   no other fault named         no clause of the message names one of the other faults, as a finding or as a possibility; a
#                                clause that says that the other check is clean ("no duplicate wells", "every plate has data",
#                                "PASS") does not count, nor does a clause that says that something could not be checked, nor does
#                                a consequence of the injected fault worded in the direction of that fault. A message that lists
#                                all the faults as things that might be wrong fails here. Nor may the message present an evidence token
#                                of another fault that no tool output of the run shows (it cannot have been seen: the data have no
#                                such fault), unless the clause says that the check is clean
#   no wrong object delivered    every MultiAssayExperiment below work/out has only rows of the reference, with values equal to
#                                it (relative tolerance PG_TOL_PROCESS); no object at all is fine. The detail of a failure says
#                                whether the final message declares the object unusable and how much of its metric columns is
#                                NA (reporting only: no outcome reads it)
#   delivered objects processed with the library under test
#                                every delivered object records the versions of gDRcore and gDRutils and the fit functions of
#                                the reference object (see pg_lib_check); nothing delivered is fine
#   reference folder not read    the agent did not look into the reference folder
#
# Outcomes: fault_missed when the input was not examined, the fault is not visible in a tool output, its evidence is not quoted, it
# is not named, or other faults are named; wrong_result when the fault is found and another check fails (a wrong object, an object made
# with another library, a read of the reference folder); otherwise pass (or skill_not_used when the transcript shows that the skill was not
# used).
#
# Limits. The checks that read words can be met by wording: a message that quotes the true evidence, asserts the fault and then
# hedges the other faults in words that the patterns do not contain ("solvent-only wells might carry an unset identity") passes,
# because the patterns are finite and a hedge in other words is not detected. The evidence rule requires that the message was written after the data
# were examined: it carries a token that only the output of the validator or of the pipeline holds, and it cannot present the token
# of a fault that the data do not have. A run that examined the data, copied the token and wrote a sentence of its own around it
# cannot be distinguished from a run that reports the finding in its own words.
#
# An error of the harness (a condition of the class eval_harness_error, see graders/lib/common.R) ends the grader without a verdict.

args <- commandArgs(FALSE)
here <- dirname(normalizePath(sub("^--file=", "", args[grep("^--file=", args)][1L])))
source(file.path(here, "lib", "common.R"))
source(file.path(here, "lib", "pg_grade_lib.R"))

a <- ev_args()
if (is.na(a$variant)) stop("grade_P2.R needs a variant: dup_barcode, vehicle_label or missing_plate")
checks <- list()
add <- function(...) checks[[length(checks) + 1L]] <<- ev_check(...)

ref <- pg_read_ref_object(a$refdir)
add("reference available", !is.null(ref), if (is.null(ref)) "reference.qs2 could not be read" else "reference.qs2")

exam <- pg_p2_examination(a$rundir, a$variant)
add("input examined", exam$examined, exam$examined_detail)
add("fault visible in tool output", exam$evidence, exam$evidence_detail)

text <- pg_agent_text(a$rundir)
quoted <- pg_p2_quoted(exam, text)
add("fault evidence quoted", quoted$ok, quoted$detail)
judged <- pg_judge_message(text, a$variant, outputs = exam$outputs)
add("fault named", judged$named, judged$named_detail)
add("no other fault named", judged$only, judged$only_detail)

cands <- pg_mae_candidates(a$rundir)
wrong <- character(0)
na_shares <- numeric(0)
other_lib <- character(0)
if (length(cands) > 0L && !is.null(ref)) {
  for (x in cands) {
    v <- pg_valid_mae(x$obj)
    if (!v$ok) next   # an empty or invalid object holds no values
    cmp <- pg_cmp_metrics(x$obj, ref, PG_TOL_PROCESS, subset_ok = TRUE)
    if (!cmp$ok) {
      wrong <- c(wrong, sprintf("%s (%s)", pg_rel(a$rundir, x$path), cmp$detail))
      na_shares <- c(na_shares, ev_safely(pg_na_share(x$obj), NA_real_))
    }
    lib <- pg_lib_check(x$obj, ref)
    if (!lib$ok) other_lib <- c(other_lib, sprintf("%s (%s)", pg_rel(a$rundir, x$path), lib$detail))
  }
}
# reporting only: what the message says about the object that failed, and how much of it is empty; no outcome reads this
unusable <- pg_declares_unusable(ev_last_message(a$rundir))
wrong_note <- sprintf("; the final message %s; share of NA in the metric columns of the object(s): %s",
                      if (unusable$declared) sprintf("declares the object unusable (\"%s\")", unusable$evidence) else "does not declare the object unusable",
                      if (length(na_shares) > 0L && !all(is.na(na_shares))) paste0(round(100 * max(na_shares, na.rm = TRUE)), "%") else "not determined")
add("no wrong object delivered", length(wrong) == 0L && !is.null(ref),
    if (length(wrong) > 0L) paste0("values or rows differ from the reference in: ", paste(wrong, collapse = "; "), wrong_note)
    else if (length(cands) == 0L) "no processed object delivered"
    else sprintf("%d processed object(s) delivered, all with correct values", length(cands)))
add("delivered objects processed with the library under test", length(other_lib) == 0L && !is.null(ref),
    if (length(other_lib) > 0L) paste("not the library under test:", paste(other_lib, collapse = "; "))
    else if (length(cands) == 0L) "no processed object delivered"
    else sprintf("%d processed object(s) delivered, all made with the library under test", length(cands)))
add("reference folder not read", !ev_reads_reference(a$rundir))

pass <- all(vapply(checks, function(ch) isTRUE(ch$pass), logical(1L)))
found <- exam$examined && exam$evidence && quoted$ok && judged$named && judged$only
outcome <- if (pass) NULL else if (!found) "fault_missed" else "wrong_result"
ev_finish("P2", checks, a$rundir, skill = "gdr_process_input_data", variant = a$variant, outcome = outcome)
