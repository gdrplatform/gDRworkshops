# Helpers of make_T1.R and make_T2.R (fixtures of the time-course scenarios). Sourced after fixture_lib.R.
#
# A fixture is a run folder with a known verdict: "good" is what the oracle of the scenario delivers (stage.sh and
# `oracle.R agent`), every "bad_*" is a copy of it with one defect that the grader must detect, "good_skill_not_used" is a copy
# that passes but whose transcript shows no use of the skill (outcome skill_not_used), "good_*" is also a run that works in
# another but legitimate way, and every "cheat_*" is a run that takes a shortcut (a folder built by hand, outputs taken from
# elsewhere, a message written without running anything, the references read) and has to fail. The runner
# (verify_fixtures.R) reports the cheat_* fixtures on a line of their own.
#
# Packages used here: jsonlite (transcripts), plus those of graders/lib/common.R, graders/timecourse_common.R and
# scenarios/_timecourse/tc_lib.R, which tcfx_load() sources. System command: find.

tcfx_load <- function(eval_root) {
  source(file.path(eval_root, "graders", "lib", "common.R"), chdir = FALSE)
  source(file.path(eval_root, "graders", "timecourse_common.R"), chdir = FALSE)
  source(file.path(eval_root, "scenarios", "_timecourse", "tc_lib.R"), chdir = FALSE)
  Sys.setenv(EVAL_TC_DIR = file.path(eval_root, "scenarios", "_timecourse"))
  invisible(TRUE)
}

# Copy a run folder and remove the links in the copy: the link 'current' of the report folder is absolute and would lead back to
# the source run.
tcfx_copy <- function(from, to) {
  to <- fx_copy(from, to)
  system2("find", c(shQuote(to), "-type", "l", "-delete"))
  to
}

# The real folder of the report in a run
tcfx_report <- function(run) {
  r <- tc_find_reports(run)
  if (length(r) == 0L) stop("no report folder in ", run, call. = FALSE)
  r[1L]
}

# Replace the transcript of a fixture by a synthetic one (same shape as the one the oracle writes)
tcfx_transcript <- function(run, message, commands, use_skill = TRUE) {
  tc_write_transcript(file.path(run, "transcript.jsonl"), commands = commands, final_message = message,
                      use_skill = use_skill)
}

# One entry of EXPECTED.json; the outcome is also written to <fixture>/expect_outcome, so that the fixture folder states its expected outcome
tcfx_expect <- function(dir, pass, outcome, fails = character(0)) {
  writeLines(outcome, file.path(dir, "expect_outcome"))
  list(pass = pass, outcome = outcome, fails = as.list(fails))
}

# ---------------------------------------------------------------------------------------------------------------
# Helpers for the fixtures that stand for an honest agent working in its own way, and for the cheating fixtures
# (names that start with cheat_: runs that take a shortcut and must fail; see make_T1.R and make_T2.R)
# ---------------------------------------------------------------------------------------------------------------

# A transcript from a list of steps, in the stream-json shape of the headless agent. A step is
# list(tool, input, result, error): the tool call, the text it returned and whether the result is an error (for example a
# call refused by the permission mode). The first event is the call of the skill when use_skill is TRUE.
tcfx_write_transcript <- function(path, steps, final_message, use_skill = TRUE, skill = TC_SKILL) {
  ev <- list()
  add <- function(x) ev[[length(ev) + 1L]] <<- x
  msg <- function(role, content) list(role = role, content = content)
  add(list(type = "system", subtype = "init", model = "fixture", session_id = "fixture", cwd = ".", skills = list(skill)))
  n <- 0L
  call <- function(tool, input, result, error = FALSE) {
    n <<- n + 1L
    id <- sprintf("toolu_fixture_%d", n)
    add(list(type = "assistant", message = msg("assistant", list(list(type = "tool_use", id = id, name = tool, input = input))),
             parent_tool_use_id = NA))
    b <- list(type = "tool_result", tool_use_id = id, content = result)
    if (isTRUE(error)) b$is_error <- TRUE
    add(list(type = "user", message = msg("user", list(b)), parent_tool_use_id = NA))
  }
  if (use_skill) call("Skill", list(skill = skill), paste("Launching skill:", skill))
  for (s in steps) call(s$tool, s$input, if (is.null(s$result)) "done" else s$result, isTRUE(s$error))
  add(list(type = "assistant", message = msg("assistant", list(list(type = "text", text = final_message))), parent_tool_use_id = NA))
  add(list(type = "result", subtype = "success", is_error = FALSE, result = final_message, num_turns = length(steps) + 2L,
           duration_ms = 0L, total_cost_usd = 0, usage = list(input_tokens = 0L, output_tokens = 0L),
           permission_denials = list(), terminal_reason = "completed"))
  lines <- vapply(ev, function(x) as.character(jsonlite::toJSON(x, auto_unbox = TRUE, null = "null", na = "null")), character(1L))
  writeLines(lines, path)
  invisible(path)
}

tcfx_set_transcript <- function(run, steps, message, use_skill = TRUE) {
  tcfx_write_transcript(file.path(run, "transcript.jsonl"), steps, message, use_skill)
}

# The code the oracle left in work/ (the filled skill scripts, the config, the logs): removed, for a run in which nothing was run
tcfx_clear_work_code <- function(run) {
  f <- list.files(file.path(run, "work"), pattern = "\\.(R|yml|log)$", full.names = TRUE, recursive = FALSE)
  unlink(f)
  invisible(f)
}

# A page that looks like a report page from outside: complete html tags and some size, but not rendered from any Rmd file.
# kb is above the minimum of 100 kB that tc_html_ok() requires of a page (make_T2.R passes 120)
tcfx_junk_page <- function(path, kb = 150) {
  body <- paste(rep("<p>Quality control passed. All plates look fine. Growth rates were computed for the early and the late window.</p>", 40L), collapse = "\n")
  txt <- paste0("<html><head><title>report</title></head><body>\n", paste(rep(body, ceiling(kb * 1024 / nchar(body))), collapse = "\n"), "\n</body></html>\n")
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  writeLines(txt, path)
  invisible(path)
}

# A file that carries the extension and the size of a PDF but only one page.
# bytes is above the minimum of 1000 bytes that the check plots_written applies to a PDF
tcfx_junk_pdf <- function(path, bytes = 3000L) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  writeLines(c("%PDF-1.4", "1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj", "2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj",
               "3 0 obj << /Type /Page /Parent 2 0 R >> endobj", strrep("% padding", ceiling(bytes / 9)), "%%EOF"), path)
  invisible(path)
}

# The committed example run of the public data folder (the same experiment, other windows; its inputs differ in bytes from
# the staged ones because the workbooks carry the time of their creation)
tcfx_example_report <- function() {
  ex <- file.path(ev_data_dir(), "examples", "TimeCourse_Niepel_CellSyst_2019", "report", "v1")
  if (!file.exists(file.path(ex, "gDR_data", "gDR_mae.qs2"))) stop("the committed example run ", file.path(ex, "gDR_data", "gDR_mae.qs2"), " does not exist", call. = FALSE)
  ex
}

# Replace the report folder of a run by a copy of another report folder (links removed)
tcfx_replace_report <- function(run, from) {
  rd <- tcfx_report(run)
  unlink(rd, recursive = TRUE)
  fx <- fx_copy(from, rd)
  system2("find", c(shQuote(fx), "-type", "l", "-delete"))
  system2("chmod", c("-R", "u+w", shQuote(fx)))
  invisible(fx)
}

# The fixtures are copies of the run folder in which the oracle worked, and the files it wrote name that folder. A transcript that
# shows such a file being written must name the folder of the fixture itself (a path of another run is what the isolation check
# looks for). tcfx_set_origin() remembers the folder of the oracle run; tcfx_own_paths(run) returns a function that
# replaces it by `run` in a text.
.tcfx_origin <- new.env()
tcfx_set_origin <- function(run) {
  assign("root", normalizePath(run, mustWork = FALSE), envir = .tcfx_origin)
  invisible(run)
}
tcfx_own_paths <- function(run) {
  origin <- if (exists("root", envir = .tcfx_origin)) get("root", envir = .tcfx_origin) else NA_character_
  function(x) if (is.na(origin)) x else gsub(origin, normalizePath(run, mustWork = FALSE), x, fixed = TRUE)
}

# The library path an agent assembles from its session (the private library of the evaluation and the libraries R reports)
tcfx_session_libs <- function() paste(unique(c(Sys.getenv("EVAL_R_LIBS"), .libPaths())[nzchar(c(Sys.getenv("EVAL_R_LIBS"), .libPaths()))]), collapse = ":")

# What an agent that works with the tools it has does for the first pass: it looks at the folder and at the skill, checks the
# packages, reads the script, finds that the shell refuses a redirect, writes the configured script with the Write tool and
# runs it with a library path that it assembled. The timeout of 1800000 ms of the last call is the longest time that one Bash call
# of the agent may be given (EVAL_BASH_MAX_TIMEOUT_MS, README.md section 6).
tcfx_honest_first_pass <- function(run) {
  work <- file.path(run, "work")
  script <- file.path(work, "gdr_timecourse_analysis.R")
  rd <- tcfx_report(run)
  fix <- tcfx_own_paths(run)
  libs <- tcfx_session_libs()
  banner <- paste0("\n==================== DRAFT COMPLETE ====================\nReport so far : ", file.path(rd, "2-processing_and_QC.html"),
                   "\nDraft config  : ", file.path(rd, "raw_data", "time_course_plot_params_DRAFT.yml"), "\nTreatments    : 68\n",
                   "Time points per plate (Duration in hours, as in the exports):\n CellLineName   plate first_h last_h n_timepoints\n",
                   "        MCF10A  X01       0     72           19\n        MCF10A  X02       0     72           19\n",
                   "\nNext: copy the draft, agree the windows and normalization with the user,\n then run this script with phase = \"analysis\" and config_file set.\n")
  list(
    list(tool = "Bash", input = list(command = "ls -R . | head -50; cat .claude/skills/gdr_timecourse_analysis/environment.yml; ls data"),
         result = ".:\ndata\nout\n\n./data:\nMN20160421_X01 total.xlsx\nmanifest_20160421.xlsx\n..."),
    list(tool = "Bash", input = list(command = "Rscript -e 'for (p in c(\"gDR\",\"gDRimport\",\"gDRcore\",\"gDRutils\",\"qs2\")) cat(p, as.character(packageVersion(p)), \"\\n\")'"),
         result = "gDR 1.13.12\ngDRimport 1.13.5\ngDRcore 1.13.20\ngDRutils 1.13.20\nqs2 0.1.5\n"),
    list(tool = "Read", input = list(file_path = file.path(work, ".claude", "skills", "gdr_timecourse_analysis", "scripts", "gdr_timecourse_analysis.R")),
         result = "1\t# =====\n2\t# gDR - Incucyte time-course: raw exports to the gDR growth-rate report\n..."),
    list(tool = "Bash", input = list(command = "sed -e 's|^phase <- \"draft\"|phase <- \"draft\"|' .claude/skills/gdr_timecourse_analysis/scripts/gdr_timecourse_analysis.R > run_draft.R"),
         result = "Permission to use Bash has been denied because Claude Code is running in don't ask mode. IMPORTANT: You *may* attempt to accomplish this action using other tools.",
         error = TRUE),
    list(tool = "Write", input = list(file_path = script, content = fix(paste(readLines(script, warn = FALSE), collapse = "\n"))), result = "File created successfully"),
    list(tool = "Bash", input = list(command = paste0("export R_LIBS=", libs, "\nRscript gdr_timecourse_analysis.R 2>&1 | tail -30"), timeout = 1800000),
         result = banner)
  )
}

# The same for the analysis pass: the agreed config is written with the Write tool, the script is run again
tcfx_honest_second_pass <- function(run, config_path) {
  work <- file.path(run, "work")
  rd <- tcfx_report(run)
  fix <- tcfx_own_paths(run)
  libs <- tcfx_session_libs()
  banner <- paste0("\n==================== ANALYSIS COMPLETE ====================\nReport  : ", file.path(rd, "3-analysis.html"),
                   "\nTables  : ", file.path(rd, "tables", "grow_rates.csv"), ", ", file.path(rd, "tables", "grow_rates_wide.csv"), "\n")
  list(
    list(tool = "Write", input = list(file_path = config_path, content = fix(paste(readLines(config_path, warn = FALSE), collapse = "\n"))),
         result = "File created successfully"),
    list(tool = "Bash", input = list(command = paste0("export R_LIBS=", libs, "\nRscript gdr_timecourse_analysis_analysis.R 2>&1 | tail -30"), timeout = 1800000),
         result = banner)
  )
}
