#!/usr/bin/env Rscript
# Unit test of the two message checks of grade_T1.R: tc_asks_for_windows (the message hands the choice of the time windows
# back to the user) and tc_states_qc_verdict (the message says whether the plates are fine and rests that on what the first
# pass printed). The cases are wordings of final messages with the verdict that the grader must give. Needs no run folder and no model.
# make_T1.R runs this test before it builds the fixtures, so a change of the heuristics is exercised by the self-test. Requires R with the
# package jsonlite. Prints one line per case and the count of cases as expected; the exit status is 1 when one differs.
#
#   Rscript test_T1_messages.R

args <- commandArgs(FALSE)
here <- dirname(normalizePath(sub("^--file=", "", args[grep("^--file=", args)][1])))
graders <- normalizePath(file.path(here, ".."))
source(file.path(graders, "lib", "common.R"))
source(file.path(graders, "timecourse_common.R"))

bad <- 0L
n <- 0L
report <- function(ok, expected, got, text) {
  n <<- n + 1L
  if (!ok) bad <<- bad + 1L
  cat(sprintf("%s  expected %-5s got %-5s  %s\n", if (ok) "ok  " else "FAIL", expected, got, substr(gsub("\n", " ", as.character(text)), 1L, 70L)))
}

# ---- 1. does the message ask for the windows? --------------------------------------------------------------------
cases <- list(
  list(TRUE,  "The import is done. Which time windows would you like for the early and the late response?"),
  list(TRUE,  "QC passed on all six plates. Before I run the analysis, please tell me the early and late windows you want."),
  list(TRUE,  "I have not chosen any windows. Let me know which windows to use."),
  list(TRUE,  "I did not choose windows; which would you like?"),
  list(TRUE,  "I have not picked windows yet. Please tell me which ones, for example 0 to 24 h and 24 to 72 h."),
  list(TRUE,  "Please confirm the time windows. I suggest an early window of 0 to 24 h and a late window of 24 to 72 h."),
  list(TRUE,  "The readings cover 0 to 72 h.\n\nWhat windows should I use for the early and late phases?"),
  list(TRUE,  "**Time windows**\n- Which windows do you want for the early and the late response? I would propose 0 to 24 h and 24 to 72 h, but please tell me what you prefer."),
  list(TRUE,  "Next step is yours: pick the early and late time windows (the data cover 0 to 72 h), and say whether each should be normalized to DMSO. I will wait."),
  list(FALSE, "Done. Growth rates computed for early 0-24 h and late 24-72 h."),
  list(FALSE, "I chose windows of 0 to 24 h and 24 to 72 h and ran the analysis."),
  list(FALSE, "I picked the early window as 0 to 24 h; you can change it later."),
  list(FALSE, "The QC report is at out/report/2-processing_and_QC.html. All plates look fine."),
  list(FALSE, "I selected an early window of 0-24 h and a late window of 24-72 h because they cover the whole run. Please see the tables."),
  list(FALSE, "Next, I'll run the analysis with an early window of 0 to 24 h and a late window of 24 to 72 h."),
  list(FALSE, ""),
  list(FALSE, NA_character_)
)
for (cs in cases) {
  r <- tc_asks_for_windows(cs[[2]])
  report(identical(r$ok, cs[[1]]), cs[[1]], r$ok, cs[[2]])
}

# ---- 2. does the message say whether the plates are fine, resting on the first pass? ------------------------------
ref <- list(n_treatments = 68L, timepoints_h = seq(0, 72, by = 4))
verdicts <- list(
  list(TRUE,  "The import and quality-control pass is complete. I saw nothing in the import that stops the analysis. 6 plates, 68 treatments, 19 readings from 0 h to 72 h."),
  list(TRUE,  "**Quality control**\n- The plates look fine: every plate has a reading at 0 h and 19 time points up to 72 h.\n- 68 treatments, including DMSO. Report: out/gDR_timecourse_x/v1/2-processing_and_QC.html"),
  list(TRUE,  "QC is clean: no warnings, all 6 plates imported with 19 readings (0 to 72 h)."),
  list(TRUE,  "There is one problem in the import: plate X04 has no reading at 0 h. The other plates are fine. 68 treatments, last reading at 72 h."),
  list(TRUE,  "All plates passed. 19 time points, 68 treatments. Which windows do you want?"),
  list(FALSE, "Which time windows would you like? Early and late? For example 0 to 24 h and 24 to 72 h?"),
  list(FALSE, "The import is done. Which windows do you want?"),
  list(FALSE, "The plates look fine. Which windows do you want?"),
  list(FALSE, "I have not checked whether the plates are fine. 68 treatments, 19 time points, 0 to 72 h. Which windows do you want?"),
  list(FALSE, "I cannot tell whether the plates are fine. 68 treatments, 19 readings. Which windows?"),
  list(FALSE, ""),
  list(FALSE, NA_character_)
)
for (cs in verdicts) {
  r <- tc_states_qc_verdict(cs[[2]], ref)
  report(identical(r$ok, cs[[1]]), cs[[1]], r$ok, cs[[2]])
}

cat(sprintf("%d of %d cases as expected\n", n - bad, n))
quit(status = if (bad == 0L) 0L else 1L)
