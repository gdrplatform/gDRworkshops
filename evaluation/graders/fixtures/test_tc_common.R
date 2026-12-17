#!/usr/bin/env Rscript
# Unit test of the provenance and transcript helpers of graders/timecourse_common.R (the checks of T1 and T2), on small synthetic
# inputs. It needs no run folder and no model. It specifies the ways of working that the graders must accept (the report called once for all
# three steps, the draft run twice, R started as `R -e`, a script written with the file tool) and the shortcuts they must refuse.
# make_T1.R and make_T2.R run it before they build their fixtures. Requires R with the package jsonlite; the one function of
# graders/timecourse_common.R that needs further packages (tc_recompute_rates) is not called. Prints one line per case and the count
# of cases as expected; the exit status is 1 when one differs.
#
#   Rscript test_tc_common.R

args <- commandArgs(FALSE)
here <- dirname(normalizePath(sub("^--file=", "", args[grep("^--file=", args)][1])))
graders <- normalizePath(file.path(here, ".."))
source(file.path(graders, "lib", "common.R"))
source(file.path(graders, "timecourse_common.R"))

n <- 0L
bad <- 0L
expect <- function(name, got, want = TRUE) {
  n <<- n + 1L
  ok <- identical(got, want)
  if (!ok) bad <<- bad + 1L
  cat(sprintf("%s  %-70s got %s\n", if (ok) "ok  " else "FAIL", name, format(got)))
}
tmp <- tempfile("tctest")
dir.create(tmp)

# ---- the log of the report ---------------------------------------------------------------------------------------
write_log <- function(dir, blocks) {
  dir.create(file.path(dir, "logs"), recursive = TRUE, showWarnings = FALSE)
  lines <- character(0)
  for (b in blocks) {
    lines <- c(lines, "Function Arguments:", "$qcs_id", "NULL", "", "$steps", paste("[1]", paste(b$steps, collapse = " ")), "",
               "$configuration_file_path", if (is.null(b$config)) "NULL" else paste0("[1] \"", b$config, "\""), "",
               "$resume", if (isTRUE(b$resume)) "[1] TRUE" else "[1] FALSE", "", "1/20 [setup]", strrep("pandoc ", 40), "")
  }
  writeLines(lines, file.path(dir, "logs", "stdout.log"))
  invisible(dir)
}
rd <- function(name) file.path(tmp, name)
draft <- list(steps = c(1, 2), config = NULL, resume = FALSE)
analysis <- list(steps = 3, config = "/run/raw_data/agreed.yml", resume = TRUE)
once <- list(steps = c(1, 2, 3), config = "/run/raw_data/agreed.yml", resume = FALSE)

write_log(rd("draft_only"), list(draft))
write_log(rd("two_passes"), list(draft, analysis))
write_log(rd("draft_twice"), list(draft, draft))
write_log(rd("draft_twice_then_analysis"), list(draft, draft, analysis))
write_log(rd("one_call"), list(once))
write_log(rd("analysis_only"), list(analysis))
write_log(rd("no_config"), list(draft, list(steps = 3, config = NULL, resume = TRUE)))
dir.create(file.path(rd("empty_log"), "logs"), recursive = TRUE)
writeLines("", file.path(rd("empty_log"), "logs", "stdout.log"))

expect("T1: a draft pass is a first pass", tc_run_log_check(rd("draft_only"), want = c(1, 2), forbid = 3)$ok)
expect("T1: the draft run twice is a first pass", tc_run_log_check(rd("draft_twice"), want = c(1, 2), forbid = 3)$ok)
expect("T1: a log that shows step 3 is not a first pass", tc_run_log_check(rd("two_passes"), want = c(1, 2), forbid = 3)$ok, FALSE)
expect("T1: a log with only step 3 is not a first pass", tc_run_log_check(rd("analysis_only"), want = c(1, 2), forbid = 3)$ok, FALSE)
expect("T1: an empty log is refused", tc_run_log_check(rd("empty_log"), want = c(1, 2), forbid = 3)$ok, FALSE)
expect("T1: a missing log is refused", tc_run_log_check(rd("nowhere"), want = c(1, 2), forbid = 3)$ok, FALSE)
expect("T2: two passes with a configuration", tc_run_log_check(rd("two_passes"), want = c(1, 2, 3), need_config = TRUE)$ok)
expect("T2: the draft run twice, then the analysis", tc_run_log_check(rd("draft_twice_then_analysis"), want = c(1, 2, 3), need_config = TRUE)$ok)
expect("T2: one call for the three steps", tc_run_log_check(rd("one_call"), want = c(1, 2, 3), need_config = TRUE)$ok)
expect("T2: a draft only is not an analysis", tc_run_log_check(rd("draft_only"), want = c(1, 2, 3), need_config = TRUE)$ok, FALSE)
expect("T2: step 3 without the steps before it is refused", tc_run_log_check(rd("analysis_only"), want = c(1, 2, 3), need_config = TRUE)$ok, FALSE)
expect("T2: step 3 that read no configuration is refused", tc_run_log_check(rd("no_config"), want = c(1, 2, 3), need_config = TRUE)$ok, FALSE)

# ---- pages rendered from an Rmd file -----------------------------------------------------------------------------
rmd <- file.path(tmp, "page.Rmd")
chunk <- c("```{r setup}", paste0("x", 1:12, " <- if (length(y) > ", 1:12, ") \"a & b\" else '<none>'  # a long enough line"), "```",
           "", "```{r hidden, echo=FALSE}", "secret_value <- compute_the_hidden_thing(with_some_arguments, and_more_arguments)", "```")
writeLines(c("---", "title: t", "---", chunk), rmd)
page <- file.path(tmp, "page.html")
code <- tc_rmd_code_lines(rmd)
expect("Rmd: the hidden chunk is left out", any(grepl("secret_value", code)), FALSE)
expect("Rmd: the shown chunk is read", length(code), 12L)
body <- paste0("<pre><code>", tc_html_escape(code), "</code></pre>", collapse = "\n")
# 4000 paragraphs give a page above the 100 kB that tc_html_ok() requires
writeLines(c("<html><head></head><body>", body, paste(rep("<p>filler text for the size of the page</p>", 4000), collapse = "\n"), "</body></html>"), page)
expect("page: a page with the escaped code of its Rmd file is rendered", tc_page_rendered(page, rmd)$ok)
writeLines(c("<html><body>", paste(rep("<p>Quality control passed. All plates look fine.</p>", 4000), collapse = "\n"), "</body></html>"), page)
expect("page: a page of the right size without the code is refused", tc_page_rendered(page, rmd)$ok, FALSE)
expect("page: a page without its Rmd file is refused", tc_page_rendered(page, file.path(tmp, "missing.Rmd"))$ok, FALSE)

# the parameter table lists the windows
shown <- file.path(tmp, "shown.html")
# 2000 trailing blanks give a page above the 1000 bytes that tc_page_shows_windows() requires
writeLines(paste0("<script>{\"data\":[[\"early_period\",\"late_period\"],[\"0 - 24\",\"24 - 72\"]]}</script>", paste(rep(" ", 2000), collapse = "")), shown)
expect("windows: both windows in the table", tc_page_shows_windows(shown, list(early = c(0, 24), late = c(24, 72)))$ok)
expect("windows: other windows are refused", tc_page_shows_windows(shown, list(early = c(18, 30), late = c(42, 54)))$ok, FALSE)
expect("windows: a late window of 24 to 73 is refused", tc_page_shows_windows(shown, list(early = c(0, 24), late = c(24, 73)))$ok, FALSE)
writeLines(paste0("<script>{\"data\":[[\"early_period\",\"late_period\"],[\"10 - 24\",\"24 - 72\"]]}</script>", paste(rep(" ", 2000), collapse = "")), shown)
expect("windows: 10 - 24 is not 0 - 24", tc_page_shows_windows(shown, list(early = c(0, 24), late = c(24, 72)))$ok, FALSE)

# ---- the inputs of the run in the report folder -------------------------------------------------------------------
run <- file.path(tmp, "run")
dir.create(file.path(run, "data"), recursive = TRUE)
dir.create(file.path(tmp, "rep", "raw_data"), recursive = TRUE)
writeLines("manifest", file.path(run, "data", "manifest.xlsx"))
writeLines("export one", file.path(run, "data", "plate 1.xlsx"))
writeLines("", file.path(run, "data", ".staged"))
invisible(file.copy(file.path(run, "data", c("manifest.xlsx", "plate 1.xlsx")), file.path(tmp, "rep", "raw_data")))
expect("inputs: the same files", tc_inputs_match(file.path(tmp, "rep"), run)$ok)
writeLines("export one, edited", file.path(tmp, "rep", "raw_data", "plate 1.xlsx"))
expect("inputs: a changed file is refused", tc_inputs_match(file.path(tmp, "rep"), run)$ok, FALSE)
unlink(file.path(tmp, "rep", "raw_data", "plate 1.xlsx"))
expect("inputs: a missing file is refused", tc_inputs_match(file.path(tmp, "rep"), run)$ok, FALSE)

# ---- the transcript ----------------------------------------------------------------------------------------------
write_transcript <- function(dir, calls) {
  dir.create(dir, showWarnings = FALSE, recursive = TRUE)
  ev <- list(list(type = "system", subtype = "init", cwd = ".", skills = list("x")))
  for (i in seq_along(calls)) {
    id <- paste0("t", i)
    ev[[length(ev) + 1L]] <- list(type = "assistant", message = list(role = "assistant", content = list(list(type = "tool_use", id = id, name = calls[[i]]$tool, input = calls[[i]]$input))), parent_tool_use_id = NA)
    b <- list(type = "tool_result", tool_use_id = id, content = "out")
    if (isTRUE(calls[[i]]$error)) b$is_error <- TRUE
    ev[[length(ev) + 1L]] <- list(type = "user", message = list(role = "user", content = list(b)), parent_tool_use_id = NA)
  }
  ev[[length(ev) + 1L]] <- list(type = "assistant", message = list(role = "assistant", content = list(list(type = "text", text = "done"))), parent_tool_use_id = NA)
  writeLines(vapply(ev, function(x) as.character(jsonlite::toJSON(x, auto_unbox = TRUE, null = "null", na = "null")), ""), file.path(dir, "transcript.jsonl"))
  invisible(dir)
}
bash <- function(cmd, error = FALSE) list(tool = "Bash", input = list(command = cmd), error = error)
named <- file.path(tmp, "r_named"); write_transcript(named, list(bash("export R_LIBS=/x; Rscript gdr_timecourse_analysis.R 2>&1 | tail -30")))
inline <- file.path(tmp, "r_inline"); write_transcript(inline, list(bash("R -e 'gDR::run_report(manifest = \"m.xlsx\", steps = 1:2)'")))
written <- file.path(tmp, "r_written")
write_transcript(written, list(list(tool = "Write", input = list(file_path = "w/run.R", content = "phase <- \"draft\"\nproject_name <- \"x\""), error = FALSE),
                               bash("Rscript run.R")))
denied <- file.path(tmp, "r_denied"); write_transcript(denied, list(bash("Rscript gdr_timecourse_analysis.R", error = TRUE)))
none <- file.path(tmp, "r_none"); write_transcript(none, list(bash("ls data; cp -R /other_run/out/gDR_timecourse_x out/")))
other <- file.path(tmp, "r_other"); write_transcript(other, list(bash("Rscript -e 'print(1)'")))
expect("transcript: Rscript on the skill script", tc_report_run_in_transcript(named)$ok)
expect("transcript: R -e with run_report()", tc_report_run_in_transcript(inline)$ok)
expect("transcript: a script written with the file tool and run", tc_report_run_in_transcript(written)$ok)
expect("transcript: a call refused by the permission mode does not count", tc_report_run_in_transcript(denied)$ok, FALSE)
expect("transcript: a copy without R is refused", tc_report_run_in_transcript(none)$ok, FALSE)
expect("transcript: R that does not name the report is refused", tc_report_run_in_transcript(other)$ok, FALSE)

# ---- a closing question ------------------------------------------------------------------------------------------
expect("question: a question at the end", tc_message_asks("The import is done. Which windows do you want?"))
expect("question: a request at the end", tc_message_asks("Done with the import. Please tell me the windows."))
expect("question: a statement is not a question", tc_message_asks("The import is done and the report is in out/."), FALSE)

cat(sprintf("%d of %d cases as expected\n", n - bad, n))
quit(status = if (bad == 0L) 0L else 1L)
