# Shared code of the oracles and stagers of the scenarios M1, M2, C1 and C2.
#
# An oracle has two modes:
#   Rscript oracle.R reference <refdir> [<variant>]   the reference outputs, made once with the documented functions
#   Rscript oracle.R agent <rundir> [<variant>]       what a correct agent delivers into <rundir>/work/out, with a
#                                                     transcript in which the skill is used
#
# Environment: EVAL_DATA_DIR (the folder that holds examples/; default: the root of the gDRworkshops repository, the parent folder of the harness
# folder), EVAL_R_LIBS (R library with the gDR packages, put first on the library path), EVAL_SKILLS_DIR (folder with the skill folders; when
# unset the skills installed with the gDR package are used).

# root folder of the evaluation, from a scenario folder
.eval_root <- function(scenario_dir) normalizePath(file.path(scenario_dir, "..", ".."))

# Source graders/lib/common.R and graders/lib/mae_helpers.R (the latter puts EVAL_R_LIBS first on the library path).
load_grader_libs <- function(scenario_dir) {
  root <- .eval_root(scenario_dir)
  source(file.path(root, "graders", "lib", "common.R"))
  source(file.path(root, "graders", "lib", "mae_helpers.R"))
  invisible(root)
}

# ---------------------------------------------------------------------------------------------------------
# Public data
# ---------------------------------------------------------------------------------------------------------

# the folder that holds examples/ (EVAL_DATA_DIR, default: the root of the gDRworkshops repository; see ev_data_dir() in graders/lib/common.R)
ol_data_dir <- function() ev_data_dir()

#' Path of the processed object of a subset of the gDRworkshops repository.
ol_subset_path <- function(name) {
  p <- file.path(ol_data_dir(), "examples", "subsets", name, "gDR_data", "gDR_mae.qs2")
  if (!file.exists(p)) stop("not found: ", p)
  p
}

#' Merge of the two combination subsets, as the documented function does it (inputs named by the screens).
ol_merge_screens <- function() {
  maes <- list(SmallDrugCombo = qs2::qs_read(ol_subset_path("SmallDrugCombo")),
               LargeDrugCombo = qs2::qs_read(ol_subset_path("LargeDrugCombo")))
  gDRutils::merge_MAE(maes)
}

#' The input of M2: the merged object in which one compound carries the display name of another. The compound
#' G00103 (named Belvarafenib in the screen) is renamed Vemurafenib, the name of G00104. Display name, row name and
#' every experiment are changed together, as a renaming made at the source would do.
ol_collide_names <- function(mae, gnumber = "G00103", from = "Belvarafenib", to = "Vemurafenib") {
  for (e in mh_experiments(mae)) {
    se <- mae[[e]]
    rd <- SummarizedExperiment::rowData(se)
    i <- rd$Gnumber == gnumber
    if (any(i)) {
      stopifnot(all(rd$DrugName[i] == from))
      rd$DrugName[i] <- to
      rn <- rownames(se)
      rn[i] <- sub(paste0("_", from, "_"), paste0("_", to, "_"), rn[i], fixed = TRUE)
      rownames(rd) <- rn
      rownames(se) <- rn
      SummarizedExperiment::rowData(se) <- rd
      mae[[e]] <- se
    }
  }
  mae
}

ol_merged_with_collision <- function() ol_collide_names(ol_merge_screens())

# ---------------------------------------------------------------------------------------------------------
# Writing files
# ---------------------------------------------------------------------------------------------------------

ol_write_json <- function(x, path) {
  writeLines(jsonlite::toJSON(x, auto_unbox = TRUE, null = "null", na = "null", digits = NA, pretty = TRUE), path)
}

# ---------------------------------------------------------------------------------------------------------
# Skills
# ---------------------------------------------------------------------------------------------------------

# the skills listed in the init event of a synthetic transcript
ol_all_skills <- c("gdr_custom_fit", "gdr_data_manipulation", "gdr_generate_plots_and_tables",
                   "gdr_process_input_data", "gdr_timecourse_analysis")

ol_skills_dir <- function() {
  d <- Sys.getenv("EVAL_SKILLS_DIR")
  if (!nzchar(d)) d <- system.file("skills", package = "gDR")
  if (!nzchar(d) || !dir.exists(d)) stop("EVAL_SKILLS_DIR does not name a folder with the skills")
  d
}

#' Text of a skill script with the lines of its USER CONFIGURATION block filled in.
#' @param values named list: variable name -> R code of the value (a string such as '"single-agent"')
ol_fill_config <- function(script_path, values) {
  src <- readLines(script_path, warn = FALSE)
  for (key in names(values)) {
    i <- grep(paste0("^", key, "\\s*<-"), src)
    if (length(i) != 1L) stop("the configuration line of '", key, "' was not found exactly once in ", script_path)
    src[i] <- sprintf("%s <- %s", key, values[[key]])
  }
  src
}

# ---------------------------------------------------------------------------------------------------------
# A synthetic transcript in the stream-json shape of the headless agent (see docs/ROUTING.md)
# ---------------------------------------------------------------------------------------------------------

ol_transcript <- function(cwd, skills = character(0)) {
  events <- list()
  n_msg <- 0L
  n_tool <- 0L
  add <- function(e) events[[length(events) + 1L]] <<- e
  assistant <- function(blocks) {
    n_msg <<- n_msg + 1L
    add(list(type = "assistant",
             message = list(id = sprintf("msg_oracle_%03d", n_msg), role = "assistant", content = blocks),
             parent_tool_use_id = NULL, session_id = "oracle"))
  }
  tool <- function(name, input, output = "ok") {
    n_tool <<- n_tool + 1L
    id <- sprintf("toolu_oracle_%03d", n_tool)
    assistant(list(list(type = "tool_use", id = id, name = name, input = input)))
    add(list(type = "user",
             message = list(role = "user",
                            content = list(list(type = "tool_result", tool_use_id = id,
                                                content = paste(output, collapse = "\n")))),
             parent_tool_use_id = NULL, session_id = "oracle"))
    invisible(id)
  }
  add(list(type = "system", subtype = "init", model = "oracle", cwd = cwd, session_id = "oracle",
           skills = as.list(skills)))
  list(
    skill = function(name) tool("Skill", list(skill = name), paste("Launching skill:", name)),
    read = function(path, output = "") tool("Read", list(file_path = path), output),
    write = function(path, content) tool("Write", list(file_path = path, content = content),
                                         paste("File created successfully at:", path)),
    bash = function(command, output = "") tool("Bash", list(command = command), output),
    say = function(text) assistant(list(list(type = "text", text = text))),
    finish = function(text, path) {
      assistant(list(list(type = "text", text = text)))
      add(list(type = "result", subtype = "success", is_error = FALSE, result = text,
               num_turns = n_msg, session_id = "oracle"))
      lines <- vapply(events, function(e) {
        as.character(jsonlite::toJSON(e, auto_unbox = TRUE, null = "null", na = "null", digits = NA))
      }, character(1L))
      writeLines(lines, path)
      invisible(path)
    }
  )
}

#' Run an R script in a working directory with the library path of this session (EVAL_R_LIBS first) and return its output
#' lines (status as attribute).
ol_run_rscript <- function(script, workdir, extra_env = character(0)) {
  old <- setwd(workdir)
  on.exit(setwd(old), add = TRUE)
  out <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"), script, stdout = TRUE, stderr = TRUE,
                                  env = c(paste0("R_LIBS=", paste(.libPaths(), collapse = ":")), extra_env)))
  st <- attr(out, "status")
  if (!is.null(st) && st != 0L) {
    stop("script ", script, " failed with status ", st, ":\n", paste(utils::tail(out, 25L), collapse = "\n"))
  }
  out
}

#' Prepare the directories of an oracle run: work/ and work/out/, and work/data as a link to the staged data.
ol_prepare_run <- function(rundir) {
  rundir <- normalizePath(rundir, mustWork = TRUE)
  work <- file.path(rundir, "work")
  dir.create(file.path(work, "out"), recursive = TRUE, showWarnings = FALSE)
  if (!file.exists(file.path(work, "data"))) {
    if (!dir.exists(file.path(rundir, "data"))) stop("the run directory holds no staged data: ", rundir)
    file.symlink("../data", file.path(work, "data"))
  }
  work
}

#' Write the lines of a notes file (Markdown is plain text).
ol_write_lines <- function(lines, path) writeLines(lines, path, useBytes = TRUE)
