#!/usr/bin/env Rscript
# Run the grader of one scenario on every fixture built by make_<ID>.R and compare the verdicts with EXPECTED.json.
# Like verify_fixtures.R, but for scenarios with variants: every fixture is graded with its own variant and the
# reference folder of that variant.
#
#   Rscript verify_by_variant.R <ID> <fixtures_root> <ref_root>
#
# <ref_root> holds the reference folders as the driver names them: <ID> or <ID>-<variant>. An entry of EXPECTED.json is
# list(pass, outcome, variant, fails): the verdict, the outcome class, the variant (absent when there is none) and the
# checks that must fail (others may fail too). Prints one line per fixture and, at the end, the two summary lines of
# verify_fixtures.R. The exit status is 0 when every fixture got its expected verdict (pass, outcome class and failed checks), 1 otherwise.
# Requires the package jsonlite.
args <- commandArgs(trailingOnly = TRUE)
if (length(args) < 3L) stop("usage: verify_by_variant.R <ID> <fixtures_root> <ref_root>")
id <- args[1L]; root <- args[2L]; ref_root <- args[3L]
here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
source(file.path(here, "verify_lib.R"))
grader <- normalizePath(file.path(here, "..", paste0("grade_", id, ".R")))
expected <- jsonlite::fromJSON(file.path(root, id, "EXPECTED.json"), simplifyVector = FALSE)

bad <- 0L
verdict_ok <- stats::setNames(logical(0), character(0))
for (name in names(expected)) {
  ex <- expected[[name]]
  variant <- if (!is.null(ex$variant) && !is.na(ex$variant)) ex$variant else "-"
  refdir <- file.path(ref_root, if (variant == "-") id else paste0(id, "-", variant))
  t0 <- Sys.time()
  out <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"),
                                  c(shQuote(grader), shQuote(file.path(root, id, name)), shQuote(refdir), shQuote(variant)),
                                  stdout = TRUE, stderr = FALSE))
  v <- tryCatch(jsonlite::fromJSON(paste(out, collapse = ""), simplifyVector = FALSE), error = function(e) NULL)
  if (is.null(v)) {
    cat(sprintf("%-34s NO JSON from the grader: %s\n", name, paste(utils::head(out, 2L), collapse = " | ")))
    bad <- bad + 1L
    verdict_ok[[name]] <- FALSE
    next
  }
  failed <- vapply(Filter(function(ch) !isTRUE(ch$pass), v$checks), function(ch) ch$name, character(1L))
  problems <- character(0)
  if (!identical(isTRUE(v$pass), isTRUE(ex$pass))) problems <- c(problems, sprintf("pass %s (expected %s)", v$pass, ex$pass))
  if (!is.null(ex$outcome) && !identical(v$outcome, ex$outcome)) problems <- c(problems, sprintf("outcome %s (expected %s)", v$outcome, ex$outcome))
  if (fx_is_cheat(name) && !fx_cheat_declared_ok(isTRUE(ex$pass), as.character(unlist(ex$fails)))) {
    problems <- c(problems, "a cheating fixture must expect a failure and name the checks that catch it")
  }
  miss <- setdiff(as.character(unlist(ex$fails)), failed)
  if (length(miss)) problems <- c(problems, paste("did not fail:", paste(miss, collapse = ", ")))
  cat(sprintf("%-34s %-4s outcome %-13s %s%s  (%.0fs)\n", name, if (isTRUE(v$pass)) "pass" else "FAIL", v$outcome,
              if (length(problems)) "MISMATCH" else "OK",
              if (length(problems)) paste0("  <-- ", paste(problems, collapse = "; "), "  failing: ", paste(failed, collapse = "; ")) else
                if (length(failed)) paste0("  failing: ", paste(failed, collapse = "; ")) else "",
              as.numeric(difftime(Sys.time(), t0, units = "secs"))))
  verdict_ok[[name]] <- length(problems) == 0L
  if (length(problems)) bad <- bad + 1L
}
cat(fx_cheat_line(id, verdict_ok), "\n", sep = "")
cat(sprintf("%s: %d fixture(s), %d mismatch(es)\n", id, length(expected), bad))
quit(status = if (bad == 0L) 0L else 1L)
