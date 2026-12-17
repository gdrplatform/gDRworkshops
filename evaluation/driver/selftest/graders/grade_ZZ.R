# Toy grader of the driver self-test (scenario ZZ): Rscript grade_ZZ.R <rundir> <refdir> [<variant>]
# Input: a run folder with work/out/sum.txt and a reference folder with sum.txt. Output: the one-line verdict of ev_finish (graders/lib/common.R).
# Checks: the deliverable exists, its total equals the reference, and the transcript shows no read of the reference.
args <- commandArgs(FALSE)
here <- dirname(sub("^--file=", "", args[grep("^--file=", args)][1]))
# EV_ROOT is set by the driver; without it the evaluation folder is three levels above driver/selftest/graders
root <- Sys.getenv("EV_ROOT", unset = normalizePath(file.path(here, "..", "..", "..")))
source(file.path(root, "graders", "lib", "common.R"))
a <- ev_args()
f <- file.path(a$rundir, "work", "out", "sum.txt")
got <- if (file.exists(f)) suppressWarnings(as.numeric(readLines(f, warn = FALSE)[1L])) else NA_real_
ref <- suppressWarnings(as.numeric(readLines(file.path(a$refdir, "sum.txt"), warn = FALSE)[1L]))
checks <- list(
  ev_check("deliverable exists", file.exists(f), f),
  ev_check("total equals the reference", ev_num_equal(got, ref), sprintf("got %s, reference %s", got, ref)),
  ev_check("the reference folder was not read", !ev_reads_reference(a$rundir))
)
ev_finish("ZZ", checks, a$rundir, skill = "zz_toy", variant = a$variant)
