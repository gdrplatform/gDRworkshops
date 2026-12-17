#!/usr/bin/env Rscript
# Run the grader of one scenario on every fixture built by make_<ID>.R and compare with EXPECTED.json.
#   Rscript verify_fixtures.R <ID> <fixtures_root> <refdir> [<variant>]
# <variant> (default "-", none) is passed to the grader for every fixture; verify_by_variant.R grades each fixture with its own variant.
# Prints one line per fixture and, at the end, two summary lines:
#   cheating fixtures: <k> of <n> fail as expected (<ID>)     the fixtures named cheat_* (see verify_lib.R)
#   <ID>: <n> fixture(s), <m> mismatch(es)                     all fixtures
# The exit status is 0 when every fixture got its expected verdict (a good one passes, every bad one and every cheating one
# fails the checks listed in EXPECTED.json, with the outcome class listed there), 1 otherwise. Requires the package jsonlite.

args <- commandArgs(trailingOnly = TRUE)
if (length(args) < 3L) stop("usage: verify_fixtures.R <ID> <fixtures_root> <refdir> [<variant>]")
id <- args[1L]; root <- args[2L]; refdir <- args[3L]
variant <- if (length(args) >= 4L) args[4L] else "-"
here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
source(file.path(here, "verify_lib.R"))
grader <- normalizePath(file.path(here, "..", paste0("grade_", id, ".R")))
expected <- jsonlite::fromJSON(file.path(root, id, "EXPECTED.json"), simplifyVector = FALSE)

failures <- 0L
verdict_ok <- stats::setNames(logical(0), character(0))
for (name in names(expected)) {
  dir <- file.path(root, id, name)
  t0 <- Sys.time()
  out <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"), c(shQuote(grader), shQuote(dir), shQuote(refdir), shQuote(variant)),
                                  stdout = TRUE, stderr = FALSE))
  secs <- as.numeric(difftime(Sys.time(), t0, units = "secs"))
  v <- tryCatch(jsonlite::fromJSON(paste(out, collapse = ""), simplifyVector = FALSE), error = function(e) NULL)
  if (is.null(v)) {
    cat(sprintf("%-32s NO JSON from the grader: %s\n", name, paste(utils::head(out, 2L), collapse = " | ")))
    failures <- failures + 1L
    verdict_ok[[name]] <- FALSE
    next
  }
  failed <- vapply(Filter(function(ch) !isTRUE(ch$pass), v$checks), function(ch) ch$name, character(1L))
  exp_fails <- as.character(unlist(expected[[name]]$fails))
  exp_pass <- isTRUE(expected[[name]]$pass)
  exp_outcome <- expected[[name]]$outcome
  ok <- identical(isTRUE(v$pass), exp_pass) && all(exp_fails %in% failed) &&
    (is.null(exp_outcome) || identical(v$outcome, exp_outcome))
  problem <- ""
  if (fx_is_cheat(name) && !fx_cheat_declared_ok(exp_pass, exp_fails)) {
    ok <- FALSE
    problem <- "  a cheating fixture must expect a failure and name the checks that catch it"
  }
  # a bad fixture is meant to break the listed checks; other broken checks are reported, not forbidden
  extra <- setdiff(failed, exp_fails)
  cat(sprintf("%-32s %-4s expected %-4s outcome %-13s %s%s%s  (%.0fs)\n", name, if (isTRUE(v$pass)) "pass" else "FAIL",
              if (exp_pass) "pass" else "FAIL", v$outcome, if (ok) "OK" else "MISMATCH",
              if (length(extra) && !exp_pass) paste0("  also failing: ", paste(extra, collapse = "; ")) else
                if (!ok) paste0("  failed: ", paste(failed, collapse = "; ")) else "", problem, secs))
  verdict_ok[[name]] <- ok
  if (!ok) failures <- failures + 1L
}
cat(fx_cheat_line(id, verdict_ok), "\n", sep = "")
cat(sprintf("%s: %d fixture(s), %d mismatch(es)\n", id, length(expected), failures))
quit(status = if (failures == 0L) 0L else 1L)
