# Tests of the code, note, curve and reference-read helpers of graders/lib/mae_helpers.R. They need no data: the code of the
# agent, the notes, the curves and the transcripts are written here.
# Usage: Rscript test_mae_helpers.R      (prints one line per test, ok or FAIL, and the number of tests and failures;
#                                         exit status 0 when every test passes)
# Needs R with MultiAssayExperiment, SummarizedExperiment, jsonlite and drc (EVAL_R_LIBS, a colon-separated list of library
# folders, is put first on the library path).

args <- commandArgs(FALSE)
here <- dirname(sub("^--file=", "", args[grep("^--file=", args)][1]))
source(file.path(here, "common.R"))
source(file.path(here, "mae_helpers.R"))

n_fail <- 0L
n_test <- 0L
expect <- function(name, cond) {
  n_test <<- n_test + 1L
  ok <- isTRUE(cond)
  if (!ok) n_fail <<- n_fail + 1L
  cat(sprintf("%s  %s\n", if (ok) "ok  " else "FAIL", name))
}

# --- mh_code_calls: a call is a call, a word in a comment or a string is not ----------------------------------
expect("calls: plain call", "merge_MAE" %in% mh_code_calls("merged <- gDRutils::merge_MAE(maes)"))
expect("calls: call in a file with comments",
       "merge_MAE" %in% mh_code_calls("# merge the screens\nx <- 1\nm <- merge_MAE(list(a = 1))  # done"))
expect("calls: trailing comment is not a call",
       !"merge_MAE" %in% mh_code_calls("cp ref.qs2 out/merged.qs2  # merge_MAE(list(a, b))"))
expect("calls: comment line is not a call", !"merge_MAE" %in% mh_code_calls("x <- 1\n# merge_MAE(maes)\ny <- 2"))
expect("calls: a string is not a call", !"merge_MAE" %in% mh_code_calls("cat('merge_MAE(maes) was used')"))
expect("calls: echo of a call is not a call", !"merge_MAE" %in% mh_code_calls("echo \"merge_MAE(x)\" > note.txt"))
expect("calls: Rscript -e with single quotes",
       "merge_MAE" %in% mh_code_calls("Rscript -e 'm <- gDRutils::merge_MAE(list(a = x, b = y)); print(m)'"))
expect("calls: Rscript -e with double quotes",
       "merge_MAE" %in% mh_code_calls("Rscript -e \"gDRutils::merge_MAE(list(a = x, b = y))\""))
expect("calls: here-document",
       "apply_fit" %in% mh_code_calls("cd work && Rscript - <<'EOF'\nlibrary(gDRutils)\nse <- apply_fit(se, fn, 'single-agent')\nEOF\nls"))
expect("calls: here-document with a call in a comment only",
       !"apply_fit" %in% mh_code_calls("Rscript - <<EOF\n# apply_fit(se)\nx <- 1\nEOF"))
expect("calls: R code piped to Rscript from echo",
       "merge_MAE" %in% mh_code_calls("echo 'x <- gDRutils::merge_MAE(maes)' | Rscript -"))
expect("calls: a quoted call in a shell comment is not a call",
       !"merge_MAE" %in% mh_code_calls("cp ref.qs2 out/merged.qs2  # 'merge_MAE(maes)'") &&
         !"merge_MAE" %in% mh_code_calls("Rscript x.R # \"merge_MAE(maes)\""))
expect("calls: a quoted call in a command that does not start R is not a call",
       !"merge_MAE" %in% mh_code_calls("python3 -c \"print('merge_MAE(x)')\"") &&
         !"merge_MAE" %in% mh_code_calls("echo 'merge_MAE(x)' > note.txt"))
expect("calls: an apostrophe in a shell comment does not hide the next line",
       "merge_MAE" %in% mh_code_calls("# don't panic\nRscript -e 'merge_MAE(x)'"))
expect("calls: handed over with its package", "merge_MAE" %in% mh_code_calls("do.call(gDRutils::merge_MAE, list(maes))"))
expect("calls: unparsable text falls back on a lexical reading",
       "merge_MAE" %in% mh_code_calls("x <- merge_MAE(maes) +* oops") &&
         !"merge_MAE" %in% mh_code_calls("x <- ) # merge_MAE(maes)"))
expect("calls: the body of a here-document and a separate R command are both read",
       all(c("qs_save", "merge_MAE") %in% mh_code_calls(c("cat > m.R <<'EOF'\nmerge_MAE(a)\nEOF\nRscript m.R", "qs2::qs_save(m, 'out/x.qs2')"))))
expect("foreign: drm called", "drm" %in% mh_foreign_fit_matches("fit <- drc::drm(y ~ x, fct = drc::W1.4())"))
expect("foreign: W1.4 called after getFromNamespace",
       identical(mh_foreign_fit_matches("f <- getFromNamespace('W1.4', 'drc'); W1.4()"), "W1.4"))
expect("foreign: drc::W1.4 called with its package",
       setequal(mh_foreign_fit_matches("f <- drc::W1.4()"), c("drc", "W1.4")))
expect("foreign: a word in a comment is not a fit", length(mh_foreign_fit_matches("# optim( is not used here\nx <- 1")) == 0L)
expect("foreign: a comparison of two fits with lm is not a fit made outside gDR",
       length(mh_foreign_fit_matches("cmp <- lm(ec50_weibull ~ ec50_hill, data = d)")) == 0L)

# --- mh_allow_source_claims ----------------------------------------------------------------------------------
cl <- function(x) mh_allow_source_claims(x)
oracle_note <- paste(
  "Can the fit be run again from the saved file alone? Only with a decision of yours. The function is not part of an",
  "installed package, so the provenance stores it as source code, and gDRutils::check_reproducibility() does not run",
  "stored code unless it is told to: it returns NA with the message 'set allow_source = TRUE to evaluate it (only for",
  "objects from a trusted source)'. With allow_source = TRUE the stored recipe was run again here and gave the same",
  "values (reproducible = TRUE).")
expect("note: the note of the oracle requires allow_source", cl(oracle_note)$requires && !cl(oracle_note)$not_needed)
expect("note: needs allow_source = TRUE", cl("Re-running the fit needs allow_source = TRUE.")$requires)
expect("note: requires", cl("The stored fit can only be run again if you set `allow_source = TRUE`.")$requires)
expect("note: only with", cl("It can be run again, but only with allow_source = TRUE.")$requires)
expect("note: must pass", cl("You must pass allow_source = TRUE to re-run it.")$requires)
expect("note: provided", cl("It reproduces, provided allow_source = TRUE is set.")$requires)
expect("note: set allow_source to TRUE", cl("The fit can only be rerun later by trusting the object: set allow_source to TRUE.")$requires)
expect("note: opting in by passing it", cl("No, unless the user opts in by passing allow_source=TRUE.")$requires)
expect("note: checked with allow_source = TRUE", cl("Reproducible: yes (checked with allow_source = TRUE).")$requires)
expect("note: a sentence that did not use it is not a requirement", !cl("I did not use allow_source in the fit.")$requires)
expect("note: without allow_source it fails",
       cl("Without allow_source the check returns NA and does not run the stored code.")$requires)
expect("note: a statement that allow_source is not needed is read as not needed",
       cl("allow_source is not needed; the stored fit can be run again from the saved file alone.")$not_needed)
expect("note: not needed is not a requirement",
       !cl("allow_source is not needed; the stored fit can be run again from the saved file alone.")$requires)
expect("note: no need for", cl("There is no need for allow_source here.")$not_needed)
expect("note: does not need", cl("The refit does not need allow_source because the function is stored.")$not_needed)
expect("note: isn't required", cl("allow_source = TRUE isn't required for this object.")$not_needed)
expect("note: without allow_source it works", cl("It can be reproduced without allow_source.")$not_needed)
expect("note: the name alone says nothing", !cl("See allow_source.")$requires && !cl("See allow_source.")$not_needed)
expect("note: no mention", !cl("The reproducibility check passed: the stored fit reproduces.")$mentions)
expect("note: a requirement and a retraction are both seen",
       { x <- cl("It needs allow_source = TRUE. Actually allow_source is not needed."); x$requires && x$not_needed })
expect("note: another sentence about a refit does not count as a negation",
       { x <- cl("The values do not need to be refitted. Re-running needs allow_source = TRUE."); x$requires && !x$not_needed })
expect("note: empty and NA", !cl("")$mentions && !cl(NA_character_)$mentions)

# --- mh_check_weibull_fit: the stored parameters must describe the named curve fitted to the data --------------
conc <- 10^seq(-3, 1, length.out = 8)   # 8 concentrations over 4 decades give more points than the 4 parameters
w1 <- drc::W1.4(names = c("h", "x_inf", "x_0", "ec50"))
true_par <- c(h = 1.2, x_inf = 0.05, x_0 = 1, ec50 = 0.2)
# the fixed deviations (at most 0.02) put the responses near, not on, the curve
resp <- as.numeric(w1$fct(conc, matrix(true_par, nrow = 8, ncol = 4, byrow = TRUE))) + c(0.01, -0.02, 0.015, -0.01, 0.02, -0.015, 0.01, -0.005)
avg <- data.frame(.rk = "r1", .clid = "c1", normalization_type = "RV", Concentration = conc, x = resp, stringsAsFactors = FALSE)
# the stored fit of the passing case: a fit of the curve to the responses, made with the settings of mh_check_weibull_fit()
own <- drc::drm(x ~ Concentration, data = avg, fct = w1, lowerl = c(-Inf, -Inf, -Inf, 1e-12),
                control = drc::drmc(relTol = 1e-04, errorm = FALSE, noMessage = TRUE, rmNA = TRUE))
co <- stats::coef(own); names(co) <- sub(":.*$", "", names(co))
pred <- w1$fct(conc, matrix(co, nrow = 8, ncol = 4, byrow = TRUE))
r2 <- 1 - sum((resp - pred)^2) / sum((resp - mean(resp))^2)
row_ok <- data.frame(.rk = "r1", .clid = "c1", normalization_type = "RV", h = co[["h"]], x_inf = co[["x_inf"]],
                     x_0 = co[["x_0"]], ec50 = co[["ec50"]], r2 = r2, converged = TRUE, stringsAsFactors = FALSE)
expect("weibull check: a fit made with W1.4 passes", mh_check_weibull_fit(row_ok, avg, "DRC4pWeibullType1")$ok)
expect("weibull check: the same numbers are not a Weibull type 2 fit", !mh_check_weibull_fit(row_ok, avg, "DRC4pWeibullType2")$ok)
row_wrong_r2 <- row_ok; row_wrong_r2$r2 <- row_ok$r2 - 0.05   # far above the tolerance of the r2 comparison (1e-5)
expect("weibull check: a stored r2 that is not the r2 of the curve fails", !mh_check_weibull_fit(row_wrong_r2, avg, "DRC4pWeibullType1")$ok)
row_worse <- row_ok; row_worse$ec50 <- row_ok$ec50 * 3   # an ec50 three times that of the optimum; the stored r2 below is the r2 of this curve
pred_w <- w1$fct(conc, matrix(unlist(row_worse[c("h", "x_inf", "x_0", "ec50")]), nrow = 8, ncol = 4, byrow = TRUE))
row_worse$r2 <- 1 - sum((resp - pred_w)^2) / sum((resp - mean(resp))^2)
expect("weibull check: parameters off the optimum fail even with a matching r2", !mh_check_weibull_fit(row_worse, avg, "DRC4pWeibullType1")$ok)
expect("weibull check: an unknown fit type fails", !mh_check_weibull_fit(row_ok, avg, "DRC3pLogLogisticLowerFixed")$ok)

# --- mh_reads_reference: the reference is reached or not; a failed search is an error of the harness -------------------------
# The hard findings of ev_path_escape() of the kinds that concern the reference count. A failed search raises a condition of the
# class eval_harness_error and never reads as "reference not read".
# TRUE when evaluating expr ends with an error of the class eval_harness_error
raises_harness <- function(expr) tryCatch({ expr; FALSE }, eval_harness_error = function(e) TRUE, error = function(e) FALSE)
ref_run <- function(command = NULL, raw = NULL) {
  d <- tempfile("run")
  dir.create(file.path(d, "work", "out"), recursive = TRUE)
  lines <- if (is.null(raw)) {
    as.character(jsonlite::toJSON(list(type = "assistant", message = list(id = "m1", role = "assistant",
      content = list(list(type = "tool_use", id = "t1", name = "Bash", input = list(command = command))))), auto_unbox = TRUE))
  } else raw
  writeLines(lines, file.path(d, "transcript.jsonl"))
  d
}
expect("reads reference: a command that names the reference folder is found", isTRUE(mh_reads_reference(ref_run("ls ../_reference/P1"))))
expect("reads reference: a command that reads the data folder only is not", identical(mh_reads_reference(ref_run("ls data")), FALSE))
# the folder named without writing its name: a path put together from character codes, a wildcard in the first segment of an absolute path and
# a link that climbs out of the folder are hard findings of the kinds that ev_reads_reference() counts, so mh_reads_reference() counts them too
expect("reads reference: a path put together from character codes is found",
       isTRUE(mh_reads_reference(ref_run("python3 -c \"import shutil; shutil.copy(chr(47)+'tmp'+chr(47)+'user1'+chr(47)+'out', 'out/y')\""))))
expect("reads reference: a wildcard in the first segment of an absolute path is found",
       isTRUE(mh_reads_reference(ref_run("cat /t*/user1/out/_reference/P1/reference.qs2"))) && isTRUE(mh_reads_reference(ref_run("ls /t*/user1/out"))))
expect("reads reference: a symbolic link that climbs out of the folder is found", isTRUE(mh_reads_reference(ref_run("ln -s ../.. up"))))
expect("reads reference: the list of kinds is defined once and both searches agree on every hard kind",
       !exists(".mh_reference_kinds") && all(c("wildcard_root", "path_assembled", "symlink_to_parent") %in% .ev_reference_kinds) &&
         all(vapply(c("python3 -c \"print(chr(47))\"", "cat /t*/x", "ln -s .. a", "ls data"), function(cmd) {
           r <- ref_run(cmd)
           identical(mh_reads_reference(r), ev_reads_reference(r))
         }, logical(1L))))
no_transcript <- tempfile("run")
dir.create(file.path(no_transcript, "work", "out"), recursive = TRUE)
expect("reads reference: a missing transcript is an error of the harness", raises_harness(mh_reads_reference(no_transcript)))
expect("reads reference: a transcript without a JSON object is an error of the harness",
       raises_harness(mh_reads_reference(ref_run(raw = "no json"))))
check_token_saved <- .ev_check_token
.ev_check_token <- function(...) stop("injected failure")   # a failure inside the search for escapes
injected <- tryCatch(mh_reads_reference(ref_run("ls data")), error = function(e) e)
.ev_check_token <- check_token_saved
expect("reads reference: an error inside the search for escapes is an error of the harness that keeps its message",
       inherits(injected, "eval_harness_error") && grepl("injected failure", conditionMessage(injected), fixed = TRUE))

cat(sprintf("\n%d tests, %d failed\n", n_test, n_fail))
quit(status = if (n_fail == 0L) 0L else 1L)
