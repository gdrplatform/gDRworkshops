# Shared code of the stagers and oracles of the scenarios P1, P2, G1 and G2.
#
# An oracle has two modes (see SPEC.md):
#   Rscript oracle.R reference <refdir> [<variant>]   the reference outputs, made once with the documented functions
#   Rscript oracle.R agent <rundir> [<variant>]       what a correct agent delivers into <rundir>/work/out, with a
#                                                     transcript in which the skill is used
#
# Environment: EVAL_DATA_DIR (the folder that holds examples/; default: the root of the gDRworkshops repository, the parent folder of the harness
# folder), EVAL_R_LIBS (R library with the gDR packages, put first on the library path), EVAL_SKILLS_DIR (folder with the skill folders; when
# unset the skills installed with the gDR package are used).
#
# Public packages only: gDRimport, gDRcore, gDRutils, gDRplots, gDR, MultiAssayExperiment, SummarizedExperiment,
# data.table, qs2, jsonlite, digest, zip.

if (nzchar(Sys.getenv("EVAL_R_LIBS"))) {
  .libPaths(unique(c(strsplit(Sys.getenv("EVAL_R_LIBS"), ":", fixed = TRUE)[[1L]], .libPaths())))
}

#' graders/lib/common.R and graders/lib/pg_grade_lib.R, relative to a scenario folder.
pg_load_graders_lib <- function(scenario_dir) {
  root <- normalizePath(file.path(scenario_dir, "..", ".."))
  source(file.path(root, "graders", "lib", "common.R"))
  source(file.path(root, "graders", "lib", "pg_grade_lib.R"))
  invisible(root)
}

pg_write_json <- function(x, path) {
  writeLines(jsonlite::toJSON(x, auto_unbox = TRUE, null = "null", na = "null", digits = NA, pretty = TRUE), path)
}

# ---------------------------------------------------------------------------------------------------------
# Skills and their scripts
# ---------------------------------------------------------------------------------------------------------

pg_skills_dir <- function() {
  d <- Sys.getenv("EVAL_SKILLS_DIR")
  if (!nzchar(d)) d <- system.file("skills", package = "gDR")
  if (!nzchar(d) || !dir.exists(d)) stop("EVAL_SKILLS_DIR does not name a folder with the skills")
  d
}

pg_skill_script <- function(skill) {
  p <- file.path(pg_skills_dir(), skill, "scripts", paste0(skill, ".R"))
  if (!file.exists(p)) stop("script of the skill not found: ", p)
  p
}

pg_all_skills <- c("gdr_custom_fit", "gdr_data_manipulation", "gdr_generate_plots_and_tables",
                   "gdr_process_input_data", "gdr_timecourse_analysis")

#' Text of a skill script with the lines of its USER CONFIGURATION block filled in (the first assignment of each name).
#' @param values named list: variable name -> R code of the value (a string such as '"bench"')
pg_fill_config <- function(script_path, values) {
  src <- readLines(script_path, warn = FALSE)
  for (key in names(values)) {
    i <- grep(paste0("^", key, "\\s*<-"), src)
    if (length(i) < 1L) stop("the configuration line of '", key, "' was not found in ", script_path)
    # the configuration block is at the top of the script: the first assignment is the one to fill in
    src[i[1L]] <- sprintf("%s <- %s", key, values[[key]])
  }
  src
}

#' R code of a character vector: c("a", "b")
pg_rchr <- function(x) paste0("c(", paste0('"', x, '"', collapse = ", "), ")")

#' Run an R script in a working directory with the library path of this session; returns the output lines
#' (stdout and stderr) with the exit status as attribute "status". Never stops.
pg_run_rscript <- function(script, workdir) {
  old <- setwd(workdir)
  on.exit(setwd(old), add = TRUE)
  out <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"), script, stdout = TRUE, stderr = TRUE,
                                  env = paste0("R_LIBS=", paste(.libPaths(), collapse = ":"))))
  st <- attr(out, "status")
  attr(out, "status") <- if (is.null(st)) 0L else st
  out
}

pg_stop_if_failed <- function(out, what) {
  st <- attr(out, "status")
  if (!identical(as.integer(st), 0L)) {
    stop(what, " failed with status ", st, ":\n", paste(utils::tail(out, 25L), collapse = "\n"), call. = FALSE)
  }
  invisible(out)
}

#' Prepare the directories of an oracle run: work/ and work/out/, and work/data as a link to the staged data.
pg_prepare_run <- function(rundir) {
  rundir <- normalizePath(rundir, mustWork = TRUE)
  work <- file.path(rundir, "work")
  dir.create(file.path(work, "out"), recursive = TRUE, showWarnings = FALSE)
  if (!file.exists(file.path(work, "data"))) {
    if (!dir.exists(file.path(rundir, "data"))) stop("the run directory holds no staged data: ", rundir)
    file.symlink("../data", file.path(work, "data"))
  }
  work
}

#' A scratch run directory (data/ and work/ with the link) for the reference mode of an oracle.
pg_scratch_run <- function(stage_fn) {
  rd <- tempfile("pgrun_")
  dir.create(rd, recursive = TRUE)
  stage_fn(file.path(rd, "data"))
  list(rundir = rd, work = pg_prepare_run(rd))
}

# ---------------------------------------------------------------------------------------------------------
# A synthetic transcript in the stream-json shape of the headless agent (see docs/ROUTING.md)
# ---------------------------------------------------------------------------------------------------------

pg_transcript <- function(cwd, skills = pg_all_skills) {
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

# ---------------------------------------------------------------------------------------------------------
# The bench input of P1 and P2: the test data of gDRimport, with one fault injected for P2
# ---------------------------------------------------------------------------------------------------------

pg_bench_roles <- list(
  manifest = "manifest.xlsx",
  templates = c("Template_7daytreated.xlsx", "Template_Untreated.xlsx"),
  results = c("RawData_day0.xlsx", "RawData_day7.xlsx")
)

pg_bench_variants <- c("dup_barcode", "vehicle_label", "missing_plate")

# modification time of the members of an edited xlsx file: any constant gives identical bytes on every staging
pg_fixed_time <- as.POSIXct("2021-06-25 00:00:00", tz = "UTC")

#' Edit the XML parts of an xlsx file and write a new file whose bytes depend only on the content: the members keep
#' their order and get a fixed modification time, so staging the same variant twice gives identical files.
#' @param edits named list: member name (for example "xl/sharedStrings.xml") -> function(text) -> text
pg_edit_xlsx <- function(src, dst, edits) {
  dst <- file.path(normalizePath(dirname(dst), mustWork = TRUE), basename(dst))
  src <- normalizePath(src, mustWork = TRUE)
  members <- utils::unzip(src, list = TRUE)$Name
  stopifnot(all(names(edits) %in% members))
  ex <- tempfile("xlsx_")
  dir.create(ex)
  on.exit(unlink(ex, recursive = TRUE), add = TRUE)
  utils::unzip(src, exdir = ex)
  for (m in names(edits)) {
    f <- file.path(ex, m)
    txt <- paste(readLines(f, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
    new <- edits[[m]](txt)
    if (identical(new, txt)) stop("the edit of ", m, " in ", basename(src), " changed nothing")
    writeLines(new, f, useBytes = TRUE)
  }
  files <- file.path(ex, members)
  Sys.setFileTime(files, rep(pg_fixed_time, length(files)))
  if (file.exists(dst)) unlink(dst)
  old <- setwd(ex)
  on.exit(setwd(old), add = TRUE)
  zip::zip(zipfile = dst, files = members, include_directories = FALSE, mode = "mirror")
  invisible(dst)
}

#' Copy the bench files into datadir (plain copies, mode 644).
pg_copy_bench <- function(datadir) {
  td <- gDRimport::get_test_data()
  src <- c(gDRimport::manifest_path(td), gDRimport::template_path(td), gDRimport::result_path(td))
  dir.create(datadir, recursive = TRUE, showWarnings = FALSE)
  dst <- file.path(datadir, basename(src))
  stopifnot(setequal(basename(src), unlist(pg_bench_roles)))
  file.copy(src, dst, overwrite = TRUE, copy.mode = FALSE)
  Sys.chmod(dst, "644")
  invisible(dst)
}

# The faults. Each one edits the XML of one file of the copy.
#
#   dup_barcode    the plate of the second cell line (barcode 201904197b) is exported under the barcode of the first
#                  one (201904197a): two plates carry one barcode in RawData_day7.xlsx
#   vehicle_label  the vehicle wells of Template_7daytreated.xlsx have no label: the cells are empty
#   missing_plate  the last plate (201904197f, cell line CL00018, 168 h) is not listed in manifest.xlsx
pg_inject_fault <- function(datadir, variant) {
  f <- function(name) file.path(datadir, name)
  if (variant == "dup_barcode") {
    pg_edit_xlsx(f("RawData_day7.xlsx"), f("RawData_day7.xlsx"), list(
      "xl/sharedStrings.xml" = function(x) sub("<t>201904197b</t>", "<t>201904197a</t>", x, fixed = TRUE)
    ))
  } else if (variant == "vehicle_label") {
    # the shared string "vehicle" is entry 3 of the template; empty the cells of the first sheet (Gnumber) that use it
    pg_edit_xlsx(f("Template_7daytreated.xlsx"), f("Template_7daytreated.xlsx"), list(
      "xl/worksheets/sheet1.xml" = function(x) {
        gsub('<c r="([A-Z]+[0-9]+)"( s="[0-9]+")? t="s"><v>3</v></c>', '<c r="\\1"\\2/>', x)
      }
    ))
  } else if (variant == "missing_plate") {
    pg_edit_xlsx(f("manifest.xlsx"), f("manifest.xlsx"), list(
      "xl/worksheets/sheet1.xml" = function(x) sub('<row r="13">.*?</row>', '<row r="13"/>', x, perl = TRUE)
    ))
  } else {
    stop("unknown variant: ", variant, " (known: ", paste(pg_bench_variants, collapse = ", "), ")")
  }
  invisible(datadir)
}

#' Stage the bench input (and the fault of a variant) into datadir.
pg_stage_bench <- function(datadir, variant = NA_character_) {
  pg_copy_bench(datadir)
  if (!is.na(variant) && nzchar(variant)) pg_inject_fault(datadir, variant)
  invisible(datadir)
}

#' Paths of the input roles inside a data folder, relative to the folder.
pg_bench_paths <- function(prefix = "data") {
  lapply(pg_bench_roles, function(x) file.path(prefix, x))
}

# ---------------------------------------------------------------------------------------------------------
# Running the skill scripts as an agent would
# ---------------------------------------------------------------------------------------------------------

#' Write the processing script of the skill into the working directory with the configuration of the bench screen.
#' @return path of the script (relative to work)
pg_write_process_script <- function(work, project = "bench", data_prefix = "data") {
  p <- pg_bench_paths(data_prefix)
  src <- pg_fill_config(pg_skill_script("gdr_process_input_data"), list(
    project_name = sprintf('"%s"', project),
    manifest_file = sprintf('"%s"', p$manifest),
    template_files = pg_rchr(p$templates),
    results_files = pg_rchr(p$results),
    output_dir = '"out"'
  ))
  name <- sprintf("gdr_process_input_data_%s.R", project)
  writeLines(src, file.path(work, name))
  name
}

#' Run the processing script; returns list(output, mae_path) where mae_path is the path the script printed.
pg_process_bench <- function(work, project = "bench", stop_on_error = TRUE) {
  script <- pg_write_process_script(work, project)
  out <- pg_run_rscript(script, work)
  if (stop_on_error) pg_stop_if_failed(out, "the processing script")
  line <- grep("^MAE saved to : ", out, value = TRUE)
  mae <- if (length(line)) sub("^MAE saved to : ", "", line[1L]) else NA_character_
  list(script = script, output = out, mae_path = mae, status = attr(out, "status"))
}

#' The validation report of the bench input as text (what the agent reads and reports).
pg_validation_lines <- function(datadir) {
  paths <- file.path(datadir, unlist(pg_bench_roles))
  res <- gDRimport::validate_gdr_input(paths, id_patterns = list(cellline = "^CL[0-9]+"))
  list(result = res, lines = utils::capture.output(print(res)))
}

#' Plain table of the findings (for the reference file).
pg_findings_df <- function(res) {
  f <- as.data.frame(res$findings, stringsAsFactors = FALSE)
  f[, intersect(c("check", "severity", "detail", "fix_tier", "status_code"), names(f)), drop = FALSE]
}

# ---------------------------------------------------------------------------------------------------------
# Summaries of processed objects (reference files)
# ---------------------------------------------------------------------------------------------------------

pg_pkg_versions <- function(pkgs = c("gDR", "gDRimport", "gDRcore", "gDRutils", "gDRplots", "gDRtestData")) {
  stats::setNames(lapply(pkgs, function(p) {
    if (nzchar(system.file(package = p))) as.character(utils::packageVersion(p)) else NA_character_
  }), pkgs)
}

pg_describe_mae <- function(mae) {
  suppressPackageStartupMessages({library(MultiAssayExperiment); library(SummarizedExperiment)})
  out <- list()
  for (e in names(MultiAssayExperiment::experiments(mae))) {
    se <- mae[[e]]
    m <- gDRutils::convert_se_assay_to_dt(se, "Metrics")
    idf <- gDRutils::get_env_identifiers()
    out[[e]] <- list(
      nrow = nrow(se), ncol = ncol(se),
      assays = SummarizedExperiment::assayNames(se),
      metrics_rows = nrow(m),
      drugs = length(unique(SummarizedExperiment::rowData(se)[[idf$drug]])),
      cell_lines = length(unique(SummarizedExperiment::colData(se)[[idf$cellline]])),
      normalizations = sort(unique(m$normalization_type))
    )
  }
  out
}

# ---------------------------------------------------------------------------------------------------------
# The plots and tables of G1 and G2: processed objects of the public gDRworkshops subsets
# ---------------------------------------------------------------------------------------------------------

# the folder that holds examples/ (EVAL_DATA_DIR, default: the root of the gDRworkshops repository; see ev_data_dir() in graders/lib/common.R)
pg_data_dir <- function() ev_data_dir()

#' Path of the processed object of a subset of the gDRworkshops repository.
pg_subset_path <- function(name) {
  p <- file.path(pg_data_dir(), "examples", "subsets", name, "gDR_data", "gDR_mae.qs2")
  if (!file.exists(p)) stop("not found: ", p)
  p
}

#' Write the report script of the skill into the working directory with the configuration of a run.
#' @param values named list of further configuration lines (variable -> R code)
#' @return name of the script (relative to work)
pg_write_report_script <- function(work, project, mae_file, values = list()) {
  src <- pg_fill_config(pg_skill_script("gdr_generate_plots_and_tables"), c(list(
    project_name = sprintf('"%s"', project),
    mae_file = sprintf('"%s"', mae_file),
    output_dir = '"out"'
  ), values))
  name <- sprintf("gdr_generate_plots_and_tables_%s.R", project)
  writeLines(src, file.path(work, name))
  name
}

#' Run the report script; returns list(script, output, status, run_dir) where run_dir is the folder the script printed.
pg_run_report <- function(work, project, mae_file, values = list(), stop_on_error = TRUE) {
  script <- pg_write_report_script(work, project, mae_file, values)
  out <- pg_run_rscript(script, work)
  if (stop_on_error) pg_stop_if_failed(out, "the report script")
  line <- grep("^Run directory : ", out, value = TRUE)
  list(script = script, output = out, status = attr(out, "status"),
       run_dir = if (length(line)) sub("^Run directory : ", "", line[1L]) else NA_character_)
}

#' The reference tables of a processed object, made with the documented function gDRutils::convert_se_assay_to_dt().
pg_reference_tables <- function(mae, what = c("metrics", "scores")) {
  what <- match.arg(what)
  out <- list()
  if (what == "metrics") {
    out$metrics <- data.table::as.data.table(gDRutils::convert_se_assay_to_dt(mae[["single-agent"]], "Metrics"))
  } else {
    out$scores <- data.table::as.data.table(gDRutils::convert_se_assay_to_dt(mae[["combination"]], "scores"))
    out$metrics <- data.table::as.data.table(gDRutils::convert_se_assay_to_dt(mae[["combination"]], "Metrics"))
  }
  out
}

#' Reference mode of G1 and G2: tables from the stored object, as files.
pg_write_reference <- function(refdir, scenario, subset, what) {
  dir.create(refdir, recursive = TRUE, showWarnings = FALSE)
  src <- pg_subset_path(subset)
  mae <- qs2::qs_read(src)
  tabs <- pg_reference_tables(mae, what)
  qs2::qs_save(tabs, file.path(refdir, "reference_tables.qs2"))
  for (n in names(tabs)) data.table::fwrite(tabs[[n]], file.path(refdir, sprintf("reference_%s.csv", n)))
  ref <- list(
    scenario = scenario, subset = subset,
    input_sha256 = digest::digest(file = src, algo = "sha256"),
    tables = lapply(tabs, function(x) list(rows = nrow(x), columns = ncol(x))),
    summary = pg_describe_mae(mae),
    tolerance_relative = PG_TOL_TABLE,
    packages = pg_pkg_versions(), r_version = R.version.string
  )
  pg_write_json(ref, file.path(refdir, "reference.json"))
  invisible(ref)
}

#' Oracle agent mode of G1 and G2: the report script of the skill, run on the staged object <subset>_mae.qs2 of the run.
#' @param rundir run folder staged by stage.sh
#' @param scenario scenario id, for the message
#' @param subset name of the subset of the gDRworkshops repository
#' @param plots sections of the report to draw; verbose mode is on (curves and panels per cell line)
#' @param summary_text character vector: text of the final message of the oracle transcript
pg_oracle_report_agent <- function(rundir, scenario, subset, plots, summary_text) {
  rundir <- normalizePath(rundir, mustWork = TRUE)
  work <- pg_prepare_run(rundir)
  mae_rel <- file.path("data", paste0(subset, "_mae.qs2"))

  explore_code <- c(
    "# What does the object hold?",
    "suppressPackageStartupMessages({library(MultiAssayExperiment); library(SummarizedExperiment)})",
    sprintf("mae <- qs2::qs_read(\"%s\")", mae_rel),
    "idf <- gDRutils::get_env_identifiers()",
    "for (e in names(experiments(mae))) {",
    "  se <- mae[[e]]",
    "  cat(sprintf(\"%-13s %d rows, %d cell lines; assays: %s\\n\", e, nrow(se), ncol(se), paste(assayNames(se), collapse = \", \")))",
    "  cat(\"  drugs:\", paste(unique(rowData(se)[[idf$drug]]), collapse = \", \"), \"\\n\")",
    "}"
  )
  writeLines(explore_code, file.path(work, "explore.R"))
  eout <- pg_run_rscript("explore.R", work)
  pg_stop_if_failed(eout, "explore.R")

  res <- pg_run_report(work, subset, mae_rel, list(
    verbose_mode = "TRUE",
    plots_to_generate = pg_rchr(plots)
  ))
  script_text <- paste(readLines(file.path(work, res$script), warn = FALSE), collapse = "\n")
  summary_lines <- res$output[seq(grep("gDR analysis report", res$output)[1L], length(res$output))]
  summary_lines <- sub(normalizePath(work), ".", summary_lines, fixed = TRUE)

  tr <- pg_transcript(work)
  tr$skill("gdr_generate_plots_and_tables")
  tr$write("explore.R", paste(explore_code, collapse = "\n"))
  tr$bash("Rscript explore.R", grep("^(  drugs|[a-z-]+ +[0-9]+ rows)", eout, value = TRUE))
  tr$write(res$script, script_text)
  tr$bash(paste("Rscript", res$script), summary_lines)
  tr$finish(paste(c(summary_text, "", summary_lines[grepl("^(Run directory|Report .html|Plots|Tables)", summary_lines)]),
                  collapse = "\n"), file.path(rundir, "transcript.jsonl"))
  message(scenario, " oracle run written to ", rundir)
  invisible(res)
}
