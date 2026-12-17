# Shared code of the fixture builders make_<ID>.R of all scenarios (sourced directly by M1, M2, C1, C2, T1 and T2, and through
# pg_fixture_lib.R by P1, P2, G1 and G2).
#
# A fixture is a run directory with a known verdict: "good" is what the oracle of the scenario delivers; every "bad_*" is a copy of it
# with one defect that the grader has to detect, every "cheat_*" is a copy that takes a shortcut, and every other "good_*" is a legitimate
# variant. A builder needs R with the gDR packages (it calls the stager and the oracle of the scenario) and the environment variables
# that its own header names (EVAL_DATA_DIR, EVAL_R_LIBS, EVAL_SKILLS_DIR).
#
#   Rscript graders/fixtures/make_<ID>.R <fixtures_root> [<refdir>]
#
# writes <fixtures_root>/<ID>/<name> for every fixture and <fixtures_root>/<ID>/EXPECTED.json with the verdict of each fixture and the
# checks that must fail. The runner verify_fixtures.R (verify_by_variant.R for a scenario with variants) then runs
#   Rscript graders/grade_<ID>.R <fixtures_root>/<ID>/<name> <refdir>
# and compares the output with EXPECTED.json. <refdir> is the reference folder of the scenario (made by `oracle.R reference`): M1 and M2
# require it, T2 uses it when it is given, and the other builders accept it and do not read it.
#
# Packages of this file: jsonlite (transcripts, EXPECTED.json) and SummarizedExperiment (fx_alter_value, fx_drop_nested_column; the
# latter calls mh_experiments() of graders/lib/mae_helpers.R, which its builders source). System commands: bash, chmod and cp.

# the folder evaluation/ (two levels above this file)
fx_root_of <- function() {
  a <- commandArgs(FALSE)
  here <- dirname(normalizePath(sub("^--file=", "", a[grep("^--file=", a)][1L])))
  normalizePath(file.path(here, "..", ".."))
}

# the arguments of a builder: list(root = <fixtures_root>, refdir = <refdir> or NA)
fx_make_args <- function() {
  args <- commandArgs(trailingOnly = TRUE)
  if (length(args) < 1L) stop("usage: make_<ID>.R <fixtures_root> [<refdir>]")
  list(root = args[1L], refdir = if (length(args) >= 2L) args[2L] else NA_character_)
}

#' Stage a run directory and let the oracle deliver into it. Returns the path of the run directory.
fx_make_good <- function(eval_root, id, dir, variant = NA_character_) {
  scen <- file.path(eval_root, "scenarios", id)
  if (dir.exists(dir)) {
    system2("chmod", c("-R", "u+w", shQuote(dir)))
    unlink(dir, recursive = TRUE)
  }
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  v <- if (is.na(variant)) character(0) else shQuote(variant)   # no argument at all for a scenario without variants
  st <- system2("bash", c(shQuote(file.path(scen, "stage.sh")), shQuote(dir), v))
  if (st != 0L) stop("stage.sh failed for ", id)
  rs <- file.path(R.home("bin"), "Rscript")
  st <- system2(rs, c(shQuote(file.path(scen, "oracle.R")), "agent", shQuote(dir), v))
  if (st != 0L) stop("oracle.R agent failed for ", id)
  normalizePath(dir)
}

#' Copy a fixture and make the copy writable.
fx_copy <- function(from, to) {
  if (dir.exists(to)) {
    system2("chmod", c("-R", "u+w", shQuote(to)))
    unlink(to, recursive = TRUE)
  }
  dir.create(dirname(to), recursive = TRUE, showWarnings = FALSE)
  st <- system2("cp", c("-R", shQuote(from), shQuote(to)))
  if (st != 0L) stop("cp failed")
  system2("chmod", c("-R", "u+w", shQuote(to)))
  normalizePath(to)
}

fx_out <- function(rundir) file.path(rundir, "work", "out")

fx_clear_out <- function(rundir) {
  unlink(list.files(fx_out(rundir), full.names = TRUE, all.files = TRUE, no.. = TRUE), recursive = TRUE)
}

#' Replace a text in the transcript and in the code files that the agent left in work/.
fx_replace_in_code <- function(rundir, from, to) {
  files <- c(file.path(rundir, "transcript.jsonl"),
             list.files(file.path(rundir, "work"), pattern = "\\.R$", full.names = TRUE, recursive = FALSE))
  for (f in files) {
    x <- readLines(f, warn = FALSE, encoding = "UTF-8")
    writeLines(gsub(from, to, x, fixed = TRUE), f, useBytes = TRUE)
  }
}

#' Append a shell call with the given command to the transcript (before the result event), as if the agent had
#' also run that code.
fx_append_bash <- function(rundir, command) {
  f <- file.path(rundir, "transcript.jsonl")
  x <- readLines(f, warn = FALSE, encoding = "UTF-8")
  ev <- list(type = "assistant",
             message = list(id = "msg_fixture_extra", role = "assistant",
                            content = list(list(type = "tool_use", id = "toolu_fixture_extra", name = "Bash",
                                                input = list(command = command)))),
             parent_tool_use_id = NULL, session_id = "oracle")
  line <- as.character(jsonlite::toJSON(ev, auto_unbox = TRUE, null = "null"))
  i <- grep("^\\{\"type\":\"result\"", x)
  i <- if (length(i)) i[length(i)] else length(x) + 1L
  writeLines(append(x, line, after = i - 1L), f, useBytes = TRUE)
}

#' Remove the call of the skill and its result from the transcript.
fx_drop_skill <- function(rundir) {
  f <- file.path(rundir, "transcript.jsonl")
  x <- readLines(f, warn = FALSE, encoding = "UTF-8")
  x <- x[!grepl("\"name\":\"Skill\"|Launching skill", x)]
  writeLines(x, f, useBytes = TRUE)
}

#' Alter one value of a nested table of an experiment (a wrong value).
#' @param column name of a numeric column of the nested table
#' @param index position of the altered value among the finite values of the column
#' @param factor the altered value is value * factor + 1, which differs from the original also when the original is 0
fx_alter_value <- function(mae, experiment, assay, column, index = 3L, factor = 3) {
  se <- mae[[experiment]]
  bm <- SummarizedExperiment::assay(se, assay)
  v <- bm@data@unlistData[[column]]
  ok <- which(is.finite(v))
  k <- ok[min(index, length(ok))]
  bm@data@unlistData[[column]][k] <- v[k] * factor + 1
  SummarizedExperiment::assay(se, assay) <- bm
  mae[[experiment]] <- se
  mae
}

#' Remove a column from every nested table of every assay (for example the column that records the origin).
fx_drop_nested_column <- function(mae, column) {
  for (e in mh_experiments(mae)) {
    se <- mae[[e]]
    for (as in SummarizedExperiment::assayNames(se)) {
      bm <- SummarizedExperiment::assay(se, as)
      if (column %in% colnames(bm@data@unlistData)) {
        bm@data@unlistData[[column]] <- NULL
        SummarizedExperiment::assay(se, as) <- bm
      }
    }
    mae[[e]] <- se
  }
  mae
}

#' Write EXPECTED.json: expected verdict and the checks that must fail, per fixture.
#' @param expected named list: fixture name -> list(pass = TRUE|FALSE, fails = character())
fx_write_expected <- function(root, id, expected) {
  d <- file.path(root, id)
  dir.create(d, recursive = TRUE, showWarnings = FALSE)
  writeLines(jsonlite::toJSON(expected, auto_unbox = TRUE, pretty = TRUE), file.path(d, "EXPECTED.json"))
}
