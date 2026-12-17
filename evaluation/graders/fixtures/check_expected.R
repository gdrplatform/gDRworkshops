#!/usr/bin/env Rscript
# Runs a grader on every fixture of a folder and compares the verdicts with the expected ones. This is the runner of layout 2 of the
# fixtures (docs/HOWTO.md section 7): <fixture_root>/expected.json is written next to fixtures that graders/fixtures/<ID>/build.R
# made from the run of the stub agent. Layout 2 is optional: none of the ten scenarios uses it (they use layout 1, make_<ID>.R with
# verify_fixtures.R or verify_by_variant.R), and driver/selftest.sh calls this script only for a scenario that has such a build.R.
#
#   Rscript check_expected.R <grader.R> <fixture_root> <refdir> [<variant>]
#
# <fixture_root>/expected.json maps a fixture name to list(pass, outcome, failing, skill_used): the verdict the grader must give,
# the outcome class, the checks that must fail (others may fail too) and whether the skill is shown as used; every field but pass is
# optional. Prints one line per fixture, then
#   cheating fixtures: <k> of <n> fail as expected (<ID>)     the fixtures named cheat_* (see verify_lib.R)
#   <k> of <n> fixtures have the expected verdict
# and exits with status 1 when any verdict differs. Requires the package jsonlite.

argv <- commandArgs(trailingOnly = TRUE)
if (length(argv) < 3L) stop("usage: Rscript check_expected.R <grader.R> <fixture_root> <refdir> [<variant>]", call. = FALSE)
here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
source(file.path(here, "verify_lib.R"))
grader <- normalizePath(argv[1], mustWork = TRUE)
root <- normalizePath(argv[2], mustWork = TRUE)
refdir <- argv[3]
variant <- if (length(argv) >= 4L) argv[4] else "-"
id <- sub("^grade_(.*)\\.R$", "\\1", basename(grader))
expected <- jsonlite::read_json(file.path(root, "expected.json"))
rscript <- file.path(R.home("bin"), "Rscript")
bad <- 0L
verdict_ok <- stats::setNames(logical(0), character(0))
for (name in names(expected)) {
  ex <- expected[[name]]
  out <- suppressWarnings(system2(rscript, c(shQuote(grader), shQuote(file.path(root, name)), shQuote(refdir), shQuote(variant)),
                                  stdout = TRUE, stderr = FALSE))
  v <- tryCatch(jsonlite::fromJSON(paste(out, collapse = ""), simplifyVector = FALSE), error = function(e) NULL)
  if (is.null(v)) {
    cat(sprintf("%-28s FAIL  the grader did not print one JSON object\n", name))
    bad <- bad + 1L
    verdict_ok[[name]] <- FALSE
    next
  }
  failed <- vapply(Filter(function(ch) !isTRUE(ch$pass), v$checks), function(ch) ch$name, character(1))
  want_fail <- as.character(unlist(ex$failing))
  problems <- character(0)
  if (!identical(isTRUE(v$pass), isTRUE(ex$pass))) problems <- c(problems, sprintf("pass %s (expected %s)", v$pass, ex$pass))
  if (!is.null(ex$outcome) && !identical(v$outcome, ex$outcome)) problems <- c(problems, sprintf("outcome %s (expected %s)", v$outcome, ex$outcome))
  if (!is.null(ex$skill_used) && !identical(isTRUE(v$skill_used), isTRUE(ex$skill_used))) {
    problems <- c(problems, sprintf("skill_used %s (expected %s)", v$skill_used, ex$skill_used))
  }
  if (length(setdiff(want_fail, failed)) > 0L) problems <- c(problems, paste("did not fail:", paste(setdiff(want_fail, failed), collapse = ", ")))
  if (fx_is_cheat(name) && !fx_cheat_declared_ok(ex$pass, want_fail)) {
    problems <- c(problems, "a cheating fixture must expect a failure and name the checks that catch it")
  }
  cat(sprintf("%-28s %s  pass=%-5s outcome=%-12s failing: %s%s\n", name, if (length(problems) == 0L) "ok  " else "FAIL",
              v$pass, v$outcome, if (length(failed)) paste(failed, collapse = ", ") else "-",
              if (length(problems)) paste0("  <-- ", paste(problems, collapse = "; ")) else ""))
  verdict_ok[[name]] <- length(problems) == 0L
  if (length(problems) > 0L) bad <- bad + 1L
}
cat(fx_cheat_line(id, verdict_ok), "\n", sep = "")
cat(sprintf("%d of %d fixtures have the expected verdict\n", length(expected) - bad, length(expected)))
quit(status = if (bad == 0L) 0L else 1L)
