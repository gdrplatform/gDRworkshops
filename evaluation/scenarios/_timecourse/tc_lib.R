# Helpers shared by the oracles, the fixture builders and the graders (grade_T1.R, grade_T2.R) of the time-course scenarios (T1, T2).
#
# The oracle does what a correct agent does, with the documented tools and nothing else: it takes the script of the
# skill (EVAL_SKILLS_DIR/gdr_timecourse_analysis/scripts/gdr_timecourse_analysis.R), fills in its USER CONFIGURATION
# block and runs it with Rscript, once per phase. Nothing of the analysis is re-implemented here.
#
# Environment: EVAL_DATA_DIR (the folder that holds examples/; default: the root of the gDRworkshops repository, the parent folder of the
# harness folder; read by stage_inputs.sh and, through ev_data_dir() in graders/lib/common.R, by the fixture builders), EVAL_SKILLS_DIR
# (folder with the skill folders; default system.file("skills", package = "gDR")), EVAL_R_LIBS (R library with the gDR packages; put first
# on the library path of this process and, through it, of the child processes), EVAL_TC_DIR (folder of this file; set by the oracle
# scripts, read by tc_stage() to find stage_inputs.sh).

if (nzchar(Sys.getenv("EVAL_R_LIBS"))) {
  .libPaths(unique(c(strsplit(Sys.getenv("EVAL_R_LIBS"), ":", fixed = TRUE)[[1L]], .libPaths())))
}
suppressPackageStartupMessages({
  library(jsonlite)
  library(data.table)
})

TC_SKILL <- "gdr_timecourse_analysis"
TC_PROJECT <- "niepel"          # project_name given to the skill script
TC_WINDOWS <- list(early = c(0, 24), late = c(24, 72))   # the windows of T2, hours after treatment

tc_getenv <- function(name, default = "") {
  v <- Sys.getenv(name, unset = NA_character_)
  if (is.na(v) || !nzchar(v)) default else v
}

tc_skill_script <- function() {
  skills <- tc_getenv("EVAL_SKILLS_DIR", system.file("skills", package = "gDR"))
  f <- file.path(skills, TC_SKILL, "scripts", paste0(TC_SKILL, ".R"))
  if (!nzchar(skills) || !file.exists(f)) {
    stop("skill script not found: ", f, " (set EVAL_SKILLS_DIR to the folder with the skill folders)", call. = FALSE)
  }
  f
}

# R code of a value, on one line
tc_code <- function(x) paste(deparse(x, width.cutoff = 500L), collapse = "")

# Copy the skill script and set the assignments of its USER CONFIGURATION block.
# `values` is a named list of R values; every name must be assigned exactly once inside the block,
# so a change of the script is noticed instead of silently ignored.
tc_fill_script <- function(src, dst, values) {
  lines <- readLines(src, warn = FALSE)
  start <- grep("^# 1\\. USER CONFIGURATION", lines)
  end <- grep("^# 2\\. SETUP", lines)
  if (length(start) != 1L || length(end) != 1L || start >= end) {
    stop("the USER CONFIGURATION block of ", src, " was not found", call. = FALSE)
  }
  for (nm in names(values)) {
    idx <- which(grepl(paste0("^", nm, " <- "), lines))
    idx <- idx[idx > start & idx < end]
    if (length(idx) != 1L) {
      stop("'", nm, " <-' is not assigned exactly once in the USER CONFIGURATION block of ", src, call. = FALSE)
    }
    lines[idx] <- paste0(nm, " <- ", tc_code(values[[nm]]))
  }
  writeLines(lines, dst)
  invisible(dst)
}

# Run an R script in a child process with the library path of this session; stdout and stderr go to `log`.
tc_run_script <- function(script, wd, log) {
  script <- normalizePath(script, mustWork = TRUE)
  log <- file.path(normalizePath(dirname(log), mustWork = TRUE), basename(log))
  old <- setwd(wd)
  on.exit(setwd(old), add = TRUE)
  rscript <- file.path(R.home("bin"), "Rscript")
  libs <- paste(.libPaths(), collapse = ":")
  t0 <- Sys.time()
  status <- system2(rscript, shQuote(script), stdout = log, stderr = log, env = paste0("R_LIBS=", libs))
  secs <- as.numeric(difftime(Sys.time(), t0, units = "secs"))
  if (!identical(status, 0L)) {
    tail_log <- if (file.exists(log)) paste(tail(readLines(log, warn = FALSE), 25L), collapse = "\n") else ""
    stop("Rscript ", basename(script), " failed (status ", status, "), see ", log, "\n", tail_log, call. = FALSE)
  }
  secs
}

# The three input roles in <datadir> as staged by stage.sh
tc_inputs <- function(datadir) {
  datadir <- normalizePath(datadir, mustWork = TRUE)
  list(
    manifest_file = list.files(datadir, pattern = "^manifest_.*\\.xlsx$", full.names = TRUE),
    template_files = list.files(datadir, pattern = "^Template_.*\\.xlsx$", full.names = TRUE),
    results_files = list.files(datadir, pattern = " total\\.xlsx$", full.names = TRUE)
  )
}

# The folder of the report that the script of the skill wrote below <output_dir>
tc_report_dir <- function(output_dir, project = TC_PROJECT) {
  normalizePath(file.path(output_dir, paste0("gDR_timecourse_", project), "current"), mustWork = TRUE)
}

# Time points, plates and treatments of a report folder (read from its MAE, as the skill script does)
tc_summarise_report <- function(report_dir) {
  suppressPackageStartupMessages({
    library(MultiAssayExperiment)
    library(gDRutils)
  })
  mae <- qs2::qs_read(file.path(report_dir, "gDR_data", "gDR_mae.qs2"))
  exp_name <- get_supported_experiments("time-course")
  se <- mae[[exp_name]]
  input_assay <- get_fit_profile("time-course")$input_assay
  dt <- as.data.table(convert_se_assay_to_dt(se, input_assay))
  dt <- gDR::add_treatment_column(dt)
  col_barcode <- intersect(get_env_identifiers("barcode"), names(dt))[1]
  col_cl <- get_env_identifiers("cellline_name")
  col_dur <- get_env_identifiers("duration")
  per_plate <- dt[, .(first_h = min(get(col_dur)), last_h = max(get(col_dur)),
                      n_timepoints = uniqueN(get(col_dur))), by = c(col_barcode)]
  setorderv(per_plate, col_barcode)
  # A digest of the imported readings, their number and their sum. It ties an object to the data of the run: a report run on
  # other readings, or an object taken from elsewhere, has another digest.
  readouts <- tryCatch({
    raw <- as.data.table(convert_se_assay_to_dt(se, "RawTreated"))
    list(n = nrow(raw), sum = sum(raw$ReadoutValue, na.rm = TRUE))
  }, error = function(e) NULL)
  list(
    experiment = exp_name,
    assays = SummarizedExperiment::assayNames(se),
    readouts = readouts,
    dim = as.integer(dim(se)),
    plates = sort(unique(dt[[col_barcode]])),
    n_plates = uniqueN(dt[[col_barcode]]),
    n_treatments = uniqueN(dt$treatment),
    cell_lines = sort(unique(dt[[col_cl]])),
    timepoints_h = sort(unique(dt[[col_dur]])),
    per_plate = lapply(seq_len(nrow(per_plate)), function(i) as.list(per_plate[i])),
    treatments = sort(unique(dt$treatment)),
    drug_of_treatment = unique(dt[, .(treatment, drug = get(get_env_identifiers("drug_name")),
                                      conc = get(get_env_identifiers("concentration")))])
  )
}

# The oracle stops when a requested window is not supported by the data (every plate needs at least two time points
# in [start, end), the rule of the skill script); the prompt of the scenario must then be changed to windows that exist.
tc_check_windows <- function(summary, windows) {
  for (p in names(windows)) {
    w <- windows[[p]]
    n <- vapply(summary$per_plate, function(pl) {
      # 1e-9 h: the last time point of a plate counts as inside the range of that plate
      sum(summary$timepoints_h >= max(w[1], pl$first_h) & summary$timepoints_h < min(w[2], pl$last_h + 1e-9))
    }, numeric(1))
    if (any(n < 2)) {
      stop("window '", p, "' [", w[1], ", ", w[2], ") holds fewer than 2 time points on a plate; the data end at ",
           max(summary$timepoints_h), " h. Change the windows of the scenario prompt.", call. = FALSE)
    }
  }
  invisible(TRUE)
}

# Treatment comparisons of the analysis config: one per drug, "DMSO" first and then every concentration, lowest first.
tc_comparisons <- function(summary) {
  dd <- as.data.table(summary$drug_of_treatment)
  dd <- dd[treatment != "DMSO"]
  setorder(dd, drug, conc)
  lapply(unique(dd$drug), function(d) c("DMSO", unique(dd[drug == d, treatment])))
}

# Config of the analysis phase: the draft with the windows of the request, the normalization and the comparisons.
tc_write_config <- function(draft_yml, dst, windows, summary, growth_metric = "GR") {
  cfg <- yaml::read_yaml(draft_yml)
  cfg$cell_lines <- as.list(summary$cell_lines)
  cfg$early_period <- as.list(windows$early)
  cfg$late_period <- as.list(windows$late)
  cfg$mid_period <- NULL
  cfg$normalization_map <- list(early = "early", late = "late")
  cfg$growth_metric <- growth_metric
  cfg$treatment_comparisons <- lapply(tc_comparisons(summary), as.list)
  yaml::write_yaml(cfg, dst)
  invisible(dst)
}

# The pages of a PDF written by R (uncompressed page objects): objects "/Type /Page" that are not the "/Pages" root
tc_pdf_pages <- function(f) {
  x <- readBin(f, "raw", file.size(f))
  x[x == as.raw(0)] <- as.raw(32)
  m <- gregexpr("/Type\\s*/Page[^s]", rawToChar(x), useBytes = TRUE)[[1]]
  sum(m > 0)
}

# Synthetic transcript in the stream-json shape of the headless agent (see docs/ROUTING.md); the stub agent replays it.
tc_write_transcript <- function(path, commands, final_message, use_skill = TRUE, skill = TC_SKILL) {
  ev <- list()
  add <- function(x) ev[[length(ev) + 1L]] <<- x
  msg <- function(role, content) list(role = role, content = content)
  add(list(type = "system", subtype = "init", model = "oracle-stub", session_id = "oracle", cwd = ".",
           skills = list(skill)))
  if (use_skill) {
    add(list(type = "assistant", message = msg("assistant", list(
      list(type = "tool_use", id = "toolu_oracle_skill", name = "Skill", input = list(skill = skill)))),
      parent_tool_use_id = NA))
    add(list(type = "user", message = msg("user", list(
      list(type = "tool_result", tool_use_id = "toolu_oracle_skill", content = paste("Launching skill:", skill)))),
      parent_tool_use_id = NA, tool_use_result = list(success = TRUE, commandName = skill)))
  }
  for (i in seq_along(commands)) {
    id <- sprintf("toolu_oracle_%d", i)
    add(list(type = "assistant", message = msg("assistant", list(
      list(type = "tool_use", id = id, name = "Bash", input = list(command = commands[[i]])))),
      parent_tool_use_id = NA))
    add(list(type = "user", message = msg("user", list(
      list(type = "tool_result", tool_use_id = id, content = "done"))), parent_tool_use_id = NA))
  }
  add(list(type = "assistant", message = msg("assistant", list(list(type = "text", text = final_message))),
           parent_tool_use_id = NA))
  add(list(type = "result", subtype = "success", is_error = FALSE, result = final_message,
           num_turns = length(commands) + 2L, duration_ms = 0L, total_cost_usd = 0,
           usage = list(input_tokens = 0L, output_tokens = 0L), permission_denials = list(),
           terminal_reason = "completed"))
  lines <- vapply(ev, function(x) as.character(toJSON(x, auto_unbox = TRUE, null = "null", na = "null")), character(1))
  writeLines(lines, path)
  invisible(path)
}

# The summary of a report folder as JSON-ready list (no tables of the object itself)
tc_summary_list <- function(summary) {
  s <- summary
  s$drug_of_treatment <- NULL
  s
}

# Files of a report folder relative to it (the draft or the analysis outputs; the staged inputs in raw_data/ with the extension
# xlsx, csv or tsv are left out), sorted
tc_list_report_files <- function(report_dir) {
  f <- list.files(report_dir, recursive = TRUE, all.files = FALSE)
  sort(f[!grepl("^raw_data/.*\\.(xlsx|csv|tsv)$", f)])
}

# Stage the inputs below <scratch> with the stage script of the scenarios (used by the reference mode, which has no run folder).
# The stage script keeps a cache next to the folder it stages, so the run folder is <scratch>/run and the cache lies in <scratch>.
tc_stage <- function(scratch) {
  here <- tc_getenv("EVAL_TC_DIR")
  st <- file.path(here, "stage_inputs.sh")
  run <- file.path(scratch, "run")
  dir.create(run, recursive = TRUE, showWarnings = FALSE)
  status <- system2("bash", c(shQuote(st), shQuote(run)), stdout = FALSE)
  if (!identical(status, 0L)) stop("staging the inputs failed", call. = FALSE)
  file.path(run, "data")
}

# Remove a folder that may hold read-only subfolders (the staged data folder is read-only)
tc_rm_rf <- function(path) {
  if (dir.exists(path)) {
    system2("chmod", c("-R", "u+w", shQuote(path)))
    unlink(path, recursive = TRUE)
  }
  invisible(!dir.exists(path))
}

# Time stamp of an oracle run, written to summary.json
tc_now <- function() format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
