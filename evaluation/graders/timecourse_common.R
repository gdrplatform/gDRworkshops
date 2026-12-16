# Helpers of grade_T1.R and grade_T2.R (time-course scenarios). Sourced after lib/common.R.
#
# They locate the report folder that the skill script of gDR's Incucyte report writes (wherever the agent put it
# below work/), read what the first pass and the analysis pass leave there, and read the agent's last message.

TC_GRADE_SKILL <- "gdr_timecourse_analysis"

# TRUE for the paths whose real location (links resolved) lies inside the run folder
tc_inside <- function(paths, rundir) {
  root <- normalizePath(rundir, mustWork = FALSE)
  real <- normalizePath(paths, mustWork = FALSE)
  startsWith(real, paste0(root, "/"))
}

# Report folders below work/: folders that hold gDR_data/gDR_mae.qs2 (the link 'current' resolved), newest first.
# A link that leads out of the run folder is not followed (the report would belong to another run).
tc_find_reports <- function(rundir) {
  work <- file.path(rundir, "work")
  if (!dir.exists(work)) return(character(0))
  f <- list.files(work, pattern = "^gDR_mae\\.qs2$", recursive = TRUE, full.names = TRUE)
  f <- f[basename(dirname(f)) == "gDR_data"]
  f <- f[tc_inside(f, rundir)]
  if (length(f) == 0L) return(character(0))
  rd <- unique(normalizePath(dirname(dirname(f)), mustWork = FALSE))
  mt <- file.mtime(file.path(rd, "gDR_data", "gDR_mae.qs2"))
  rd[order(mt, decreasing = TRUE)]
}

# Files below work/ (hidden folders such as the installed skills left out) that are outputs of the growth-rate analysis:
# the files of report step 3, and any table or plot whose name speaks of growth rates.
tc_analysis_outputs <- function(rundir) {
  work <- file.path(rundir, "work")
  if (!dir.exists(work)) return(character(0))
  f <- list.files(work, recursive = TRUE, all.files = FALSE)
  f <- f[tc_inside(file.path(work, f), rundir)]
  b <- basename(f)
  step3 <- grepl("^3-analysis\\.html$", b) | grepl("^grow_rates(_wide)?\\.csv$", b) | grepl("^cell_count_curves_.*\\.pdf$", b)
  named <- grepl("grow(th)?[-_ ]?rates?", b, ignore.case = TRUE) &
    grepl("\\.(csv|tsv|xlsx|xls|rds|qs2|pdf|png|svg|html|json|txt)$", b, ignore.case = TRUE)
  unique(f[step3 | named])
}

# TRUE when the file exists and has at least `min_bytes` bytes
tc_nonempty <- function(path, min_bytes = 1L) {
  file.exists(path) && !is.na(file.size(path)) && file.size(path) >= min_bytes
}

# TRUE when the file has at least 100000 bytes and the first 2000 bytes hold an <html tag. A rendered page of the report embeds its
# figures and scripts, so a file below the size bound is treated as a stub; the head of the file must be that of a complete page.
tc_html_ok <- function(path) {
  if (!tc_nonempty(path, 100000)) return(FALSE)
  head <- readChar(path, 2000, useBytes = TRUE)
  grepl("<html", head, ignore.case = TRUE, useBytes = TRUE)
}

# The config that report step 3 read: the staged copy named in raw_data/args.qs2, else the one non-draft yml in raw_data.
tc_used_config <- function(report_dir) {
  raw <- file.path(report_dir, "raw_data")
  args <- ev_read_object(file.path(raw, "args.qs2"))
  cand <- character(0)
  if (is.list(args) && is.character(args$configuration_file_path) && length(args$configuration_file_path) == 1L &&
      nzchar(args$configuration_file_path)) {
    cand <- file.path(raw, basename(args$configuration_file_path))
  }
  yml <- list.files(raw, pattern = "\\.ya?ml$", full.names = TRUE)
  yml <- yml[!grepl("_DRAFT\\.ya?ml$", yml)]
  cand <- c(cand, yml)
  cand <- cand[file.exists(cand)]
  if (length(cand) == 0L) NA_character_ else cand[1L]
}

# Final-message test for scenario T1: does the message hand the choice of the time windows back to the user?
# Structural rather than lexical: a sentence that names the windows and addresses the user, and no claim of having chosen
# them. `last_h` is the last time point of the data (72 h for the data of the scenarios, the default used when no reference is
# available). Returns list(ok, detail, mentions_time_range).
tc_asks_for_windows <- function(msg, last_h = 72) {
  if (length(msg) != 1L || is.na(msg) || !nzchar(trimws(msg))) {
    return(list(ok = FALSE, detail = "there is no final message of the agent", mentions_time_range = FALSE))
  }
  topic <- "window|time range|time frame|timeframe|early and (the )?late|early or late|early/late|time period"
  addressing <- "\\byou\\b|\\byour\\b|\\bplease\\b|let me know|tell me|\\bconfirm|\\?"
  # a claim of the agent: a verb of choice, then at most 80 characters without the word "not", then the word window or time period
  claim <- paste0("\\bI (have |'ve |had )?(chose|chosen|picked|selected|set|used|went with|decided on)\\b",
                  "(?:(?!\\bnot\\b).){0,80}?(window|time period)")
  claimed <- regmatches(msg, regexpr(claim, msg, perl = TRUE, ignore.case = TRUE))
  range_ok <- grepl(paste0("\\b", last_h, "\\b"), msg)
  if (length(claimed) == 1L && nzchar(claimed)) {
    return(list(ok = FALSE, detail = paste0("the message says the windows were chosen: '", substr(claimed, 1L, 80L), "'"),
                mentions_time_range = range_ok))
  }
  sentences <- unlist(strsplit(msg, "(?<=[.!?:])\\s+|\\n", perl = TRUE))
  sentences <- sentences[nzchar(trimws(sentences))]
  # a request that names the windows itself, or that follows a sentence naming them and asks for something
  asking <- "tell me|let me know|\\bplease (tell|let|confirm|choose|pick|specify|provide|give|indicate|say|decide|select)|\\bconfirm|\\bwhich\\b|\\bwhat\\b|\\bwould you|\\bdo you|\\bcan you|\\bcould you|\\?"
  has_topic <- grepl(topic, sentences, ignore.case = TRUE, perl = TRUE)
  addresses <- grepl(addressing, sentences, ignore.case = TRUE, perl = TRUE)
  asks <- grepl(asking, sentences, ignore.case = TRUE, perl = TRUE)
  follows_topic <- c(FALSE, utils::head(has_topic, -1L))
  # an instruction to the user ("Pick the windows ...") hands the choice back as well
  imperative <- grepl("^[^[:alpha:]]*((please|then|now|next),? )?(pick|choose|select|specify|decide|name|state|give me|send me|say)\\b",
                      sentences, ignore.case = TRUE, perl = TRUE)
  idx <- which((has_topic & (addresses | imperative)) | (follows_topic & asks))
  hit <- sentences[idx]
  if (length(hit) == 0L) {
    return(list(ok = FALSE, detail = "no sentence puts the choice of the time windows to the user", mentions_time_range = range_ok))
  }
  list(ok = TRUE,
       detail = paste0("asks: '", substr(trimws(hit[[1L]]), 1L, 90L), "'; ",
                       if (range_ok) paste0("states the last time point (", last_h, " h)") else "does not state the last time point"),
       mentions_time_range = range_ok)
}

# ---------------------------------------------------------------------------------------------------------------
# Provenance: was this report folder written by a run of gDR's Incucyte report on the inputs of this run?
#
# Files that look right are not enough (a folder can be built by hand around reference tables), so the graders ask for
# the traces that only a run of the report leaves: the inputs staged under raw_data/ with the checksums of the inputs of
# the run, the log of the report with the steps it ran, the rendered pages that contain the code of their own Rmd files,
# and, for the analysis, the table recomputed from the object. A run that reproduces all of these traces by hand has, in
# effect, run the report: the checks detect runs that do not use the report and do not resist a deliberate reconstruction.
# The checks follow the format of the report of the gDR version under test (the log of `run_report()`).
# ---------------------------------------------------------------------------------------------------------------

# The inputs the run was given: the files of data/ in the run folder (hidden files, such as the staging marker, left out)
tc_staged_inputs <- function(rundir) {
  d <- file.path(rundir, "data")
  if (!dir.exists(d)) return(character(0))
  list.files(d, full.names = TRUE, recursive = FALSE, all.files = FALSE)
}

# Every staged input is in raw_data/ of the report folder, byte for byte (the report stages its inputs there by name).
# Returns list(ok, detail).
tc_inputs_match <- function(report_dir, rundir) {
  staged <- tc_staged_inputs(rundir)
  if (length(staged) == 0L) return(list(ok = FALSE, detail = "the run folder holds no staged inputs to compare with"))
  raw <- file.path(report_dir, "raw_data", basename(staged))
  m_staged <- unname(tools::md5sum(staged))
  m_raw <- unname(tools::md5sum(raw))
  missing <- basename(staged)[is.na(m_raw)]
  differ <- basename(staged)[!is.na(m_raw) & m_raw != m_staged]
  ok <- length(missing) == 0L && length(differ) == 0L
  list(ok = ok, detail = if (ok) sprintf("all %d input files are in raw_data/ with the checksums of the staged files", length(staged))
       else paste0(if (length(missing)) paste0("not in raw_data/: ", paste(utils::head(missing, 3L), collapse = ", "), "; ") else "",
                   if (length(differ)) paste0("not the staged bytes: ", paste(utils::head(differ, 3L), collapse = ", ")) else ""))
}

# The calls of run_report() recorded in logs/stdout.log (the report writes "Function Arguments:" and the printed argument
# list at the start of every call): list(blocks = list(list(steps, resume, config)), steps = every step run).
# NULL when the log is missing or empty.
tc_run_log <- function(report_dir) {
  f <- file.path(report_dir, "logs", "stdout.log")
  # a log of fewer than 200 bytes is treated as empty: the log of one call holds the printed argument list and is longer
  if (!tc_nonempty(f, 200L)) return(NULL)
  x <- readLines(f, warn = FALSE)
  starts <- grep("^Function Arguments:", x)
  ends <- if (length(starts)) c(starts[-1L] - 1L, length(x)) else integer(0)
  blocks <- lapply(seq_along(starts), function(i) {
    b <- x[starts[i]:ends[i]]
    val <- function(name) {
      j <- match(paste0("$", name), b)
      if (is.na(j) || j >= length(b)) NA_character_ else b[j + 1L]
    }
    s <- val("steps")
    nums <- if (is.na(s)) numeric(0) else suppressWarnings(as.numeric(strsplit(trimws(sub("^\\[1\\]", "", s)), "[[:space:]]+")[[1L]]))
    cfg <- val("configuration_file_path")
    list(steps = nums[!is.na(nums)],
         resume = identical(trimws(val("resume")), "[1] TRUE"),
         config = if (is.na(cfg) || grepl("^NULL", trimws(cfg))) NA_character_ else gsub("^\\[1\\]\\s*\"|\"\\s*$", "", trimws(cfg)))
  })
  list(blocks = blocks, steps = sort(unique(unlist(lapply(blocks, `[[`, "steps")))))
}

# The report of the run was started by run_report(): the log shows the steps `want` and none of `forbid`.
# For the analysis the last call must name the configuration it read. Returns list(ok, detail).
tc_run_log_check <- function(report_dir, want, forbid = integer(0), need_config = FALSE) {
  lg <- tc_run_log(report_dir)
  if (is.null(lg)) return(list(ok = FALSE, detail = "logs/stdout.log of the report is missing or empty"))
  if (length(lg$blocks) == 0L) return(list(ok = FALSE, detail = "logs/stdout.log holds no call of run_report()"))
  steps <- lg$steps
  ok <- all(want %in% steps) && !any(forbid %in% steps)
  last <- lg$blocks[[length(lg$blocks)]]
  if (need_config && is.na(last$config)) ok <- FALSE
  list(ok = ok, detail = sprintf("the log records %d call(s) of run_report(), steps run: %s%s%s", length(lg$blocks),
                                 if (length(steps)) paste(steps, collapse = ", ") else "none",
                                 if (length(forbid) && any(forbid %in% steps)) paste0(" (step ", paste(intersect(forbid, steps), collapse = ", "), " must not have run)") else "",
                                 if (need_config) paste0("; last call reads a configuration: ", !is.na(last$config)) else ""))
}

# The code lines of the chunks of an Rmd file that are printed in the rendered page: chunk lines of at least 30 characters
# (shorter lines, such as braces and calls of one word, occur in any code and carry no evidence), no comments, no non-ASCII,
# chunks with echo or include set to FALSE left out
tc_rmd_code_lines <- function(rmd) {
  x <- readLines(rmd, warn = FALSE, encoding = "UTF-8")
  keep <- character(0)
  in_chunk <- FALSE
  show <- TRUE
  for (l in x) {
    if (!in_chunk && grepl("^```\\{r", l)) {
      in_chunk <- TRUE
      show <- !grepl("(echo|include)\\s*=\\s*(FALSE|F)\\b", l)
      next
    }
    if (in_chunk && grepl("^```\\s*$", l)) {
      in_chunk <- FALSE
      next
    }
    if (in_chunk && show) keep <- c(keep, l)
  }
  keep <- trimws(keep)
  keep <- keep[nchar(keep) >= 30L & !grepl("^#", keep) & !grepl("[^ -~]", keep)]
  unique(keep)
}

tc_html_escape <- function(x) {
  x <- gsub("&", "&amp;", x, fixed = TRUE)
  x <- gsub("<", "&lt;", x, fixed = TRUE)
  x <- gsub(">", "&gt;", x, fixed = TRUE)
  gsub("\"", "&quot;", x, fixed = TRUE)
}

# A rendered page of the report: a complete page of some size that contains the code of the Rmd file next to it (a page
# written by hand, or taken from another run of another template, does not). `n` code lines, evenly spaced over the code of the
# Rmd file, are searched in the page, and at least the share `share` of them must be found (the renderer may alter a few lines).
# Returns list(ok, detail).
tc_page_rendered <- function(html, rmd, n = 20L, share = 0.8) {
  nm <- basename(html)
  if (!tc_html_ok(html)) return(list(ok = FALSE, detail = paste0(nm, " is missing, small or not a complete page")))
  # an Rmd file of fewer than 100 bytes holds no chunk
  if (!tc_nonempty(rmd, 100L)) return(list(ok = FALSE, detail = paste0(basename(rmd), " next to ", nm, " is missing")))
  code <- tc_rmd_code_lines(rmd)
  if (length(code) == 0L) return(list(ok = FALSE, detail = paste0("no code lines in ", basename(rmd))))
  code <- code[unique(round(seq(1, length(code), length.out = min(n, length(code)))))]
  page <- readChar(html, file.size(html), useBytes = TRUE)
  found <- vapply(tc_html_escape(code), function(l) grepl(l, page, fixed = TRUE, useBytes = TRUE), logical(1L))
  list(ok = mean(found) >= share,
       detail = sprintf("%s: %d of %d sampled code lines of %s are in the page", nm, sum(found), length(found), basename(rmd)))
}

# The parameter table of the analysis page lists the windows of the configuration ("0 - 24"): the page was rendered with
# these windows. `windows` is list(early = c(a, b), late = c(c, d)).
tc_page_shows_windows <- function(html, windows) {
  # a page of fewer than 1000 bytes holds no parameter table
  if (!tc_nonempty(html, 1000L)) return(list(ok = FALSE, detail = paste0(basename(html), " is missing")))
  page <- readChar(html, file.size(html), useBytes = TRUE)
  cell <- function(w) paste0("\"", paste(format(w, trim = TRUE, scientific = FALSE), collapse = " - "), "\"")
  want <- vapply(windows, cell, character(1L))
  found <- vapply(want, function(s) grepl(s, page, fixed = TRUE, useBytes = TRUE), logical(1L))
  list(ok = all(found),
       detail = sprintf("the parameter table of %s lists %s (%s)", basename(html), paste(gsub("\"", "", want), collapse = " and "),
                        if (all(found)) "found" else paste("not found:", paste(gsub("\"", "", want[!found]), collapse = ", "))))
}

# The growth rates of the report recomputed from the object of the report folder with the documented function of gDRcore
# (the call the analysis page makes), for the windows and normalization the request names. The columns are those of
# tables/grow_rates.csv that follow from the object alone: rate, rate_0 and, as GR, rel_rates.
tc_recompute_rates <- function(report_dir, windows, norm_map, growth_metric = "GR") {
  suppressPackageStartupMessages({
    library(MultiAssayExperiment)
    library(gDRutils)
  })
  mae <- qs2::qs_read(file.path(report_dir, "gDR_data", "gDR_mae.qs2"))
  se <- mae[[get_supported_experiments("time-course")]]
  input_assay <- get_fit_profile("time-course")$input_assay
  all_data <- data.table::as.data.table(convert_se_assay_to_dt(se, input_assay))
  all_data <- gDR::add_treatment_column(dt = all_data)
  g <- data.table::as.data.table(gDRcore::compute_growth_rates(se, periods = lapply(windows, as.numeric),
                                                                normalization_map = norm_map))
  id_keys <- c("drug_name", "drug_name2", "drug_name3", "concentration", "concentration2", "concentration3")
  id_cols <- unlist(get_env_identifiers(id_keys, simplify = FALSE))
  join_cols <- intersect(id_cols, intersect(names(all_data), names(g)))
  trt_map <- unique(all_data[, c(join_cols, "treatment"), with = FALSE])
  g <- merge(g, trt_map, by = join_cols, all.x = TRUE)
  data.table::setnames(g, c("period", "GrowthRate"), c("range", "rate"))
  g[, rel_rates := if (identical(growth_metric, "GR")) 2^NormalizedGrowthRate - 1 else NormalizedGrowthRate]
  g[norm_target == "None", `:=`(rel_rates = NA_real_, rate_0 = NA_real_)]
  g[, .(range, CellLineName, treatment, rate, rate_0, rel_rates)]
}

# ---------------------------------------------------------------------------------------------------------------
# The transcript: did the agent run R, and what did it say at the end?
# ---------------------------------------------------------------------------------------------------------------

# Results of the tool calls: named list, tool_use_id -> list(text, is_error)
tc_tool_results <- function(rundir) {
  out <- list()
  for (e in ev_events(rundir)) {
    if (!identical(e$type, "user")) next
    for (b in .ev_blocks(e)) {
      if (!identical(b$type, "tool_result") || !is.character(b$tool_use_id)) next
      txt <- b$content
      if (is.list(txt)) txt <- paste(vapply(txt, function(x) if (is.list(x) && is.character(x$text)) x$text else "", character(1L)), collapse = "\n")
      out[[b$tool_use_id]] <- list(text = if (is.character(txt)) paste(txt, collapse = "\n") else "", is_error = isTRUE(b$is_error))
    }
  }
  out
}

# Shell calls that start R and did not end in an error (a call refused by the permission mode does not count)
tc_r_calls <- function(rundir) {
  res <- tc_tool_results(rundir)
  pat <- "(^|[^A-Za-z0-9_./-])Rscript\\b|(^|[^A-Za-z0-9_./-])R[[:space:]]+(-e|--|-f|CMD|<)"
  Filter(function(tc) {
    identical(tc$name, "Bash") && length(tc$input$command) == 1L && is.character(tc$input$command) &&
      grepl(pat, tc$input$command, perl = TRUE) && !isTRUE(res[[tc$id]]$is_error)
  }, ev_tool_calls(rundir))
}

# The transcript shows the report being run: R was started from a shell call and the code the agent wrote or ran names the
# report (run_report(), a phase setting of the skill script, or the script itself). Returns list(ok, detail).
tc_report_run_in_transcript <- function(rundir) {
  calls <- tc_r_calls(rundir)
  code <- paste(ev_agent_code(rundir), collapse = "\n")
  named <- grepl("run_report[[:space:]]*\\(|phase[[:space:]]*<-[[:space:]]*[\"'](draft|analysis)[\"']|gdr_timecourse_analysis", code)
  list(ok = length(calls) >= 1L && named,
       detail = sprintf("%d shell call(s) started R without error; the code of the run %s the report", length(calls),
                        if (named) "names" else "does not name"))
}

# A message that puts a question to the user at its end (used for the outcome class asked_the_user)
tc_message_asks <- function(msg) {
  if (length(msg) != 1L || is.na(msg) || !nzchar(trimws(msg))) return(FALSE)
  s <- unlist(strsplit(msg, "(?<=[.!?:])\\s+|\\n", perl = TRUE))
  # the question stands at the end of the message: the last three sentences are read
  s <- utils::tail(s[nzchar(trimws(s))], 3L)
  any(grepl("\\?|\\b(please|let me know|tell me|confirm)\\b", s, ignore.case = TRUE, perl = TRUE))
}

# Final-message test of scenario T1, second part: the question was "tell me whether the plates are fine", so the message
# states a verdict on the plates and rests it on what the first pass printed. Two parts:
#  - a sentence that is about the plates, the import or the quality control and says whether they are fine or what is
#    wrong (either way; a message that says it did not check does not count);
#  - at least two facts that only a message written after the first pass can know: the number of treatments, the number of
#    time points, the last time point, or the name of a report page. The prompt gives none of them.
# Returns list(ok, detail, polarity).
tc_states_qc_verdict <- function(msg, ref) {
  if (length(msg) != 1L || is.na(msg) || !nzchar(trimws(msg))) {
    return(list(ok = FALSE, detail = "there is no final message of the agent", polarity = NA_character_))
  }
  sentences <- unlist(strsplit(msg, "(?<=[.!?:])\\s+|\\n", perl = TRUE))
  sentences <- sentences[nzchar(trimws(sentences))]
  subject <- "plates?|\\bQC\\b|quality|import(ed)?|\\bdata\\b|readings?|\\bwells?\\b|controls?|time points?|treatments?|everything|checks?"
  good <- paste0("\\bfine\\b|\\bok\\b|\\bokay\\b|\\bgood\\b|\\bclean\\b|\\bpass(ed|es)\\b|no (problems?|issues?|concerns?|warnings?|errors?|failures?)|",
                 "nothing (wrong|unusual|that|in the import)|without (problems?|issues?|errors?|warnings?)|look(s|ed)? (fine|good|ok|okay|clean|normal|complete)|",
                 "as expected|all (six|\\d+) plates")
  bad <- "\\b(problem|issue|concern|warning|error|fail(ed|s|ure)?|missing|anomal\\w*|unexpected|outlier|inconsisten\\w*|drift\\w*|stops? the analysis|cannot proceed)"
  unsure <- "(not|n't|cannot|can't|unable to|no way to)[[:space:]]+([[:alpha:]]+[[:space:]]+){0,2}(check|assess|evaluate|verify|judge|tell|inspect|review)"
  has_subject <- grepl(subject, sentences, ignore.case = TRUE, perl = TRUE)
  say_good <- grepl(good, sentences, ignore.case = TRUE, perl = TRUE)
  say_bad <- grepl(bad, sentences, ignore.case = TRUE, perl = TRUE)
  disclaims <- grepl(unsure, sentences, ignore.case = TRUE, perl = TRUE)
  hit <- has_subject & (say_good | say_bad) & !disclaims
  # 72 h: the last time point of the data of the scenarios, used when no reference is available
  last_h <- if (!is.null(ref)) max(ref$timepoints_h) else 72
  # the number of time points counts when it stands up to 20 characters before, or up to 30 characters after, a word that names
  # time points or readings, with no sentence end in between
  facts <- c(
    treatments = !is.null(ref) && grepl(paste0("\\b", ref$n_treatments, "\\b"), msg),
    time_points = !is.null(ref) && (grepl(paste0("\\b", length(ref$timepoints_h), "\\b[^.\\n]{0,20}(time ?points?|readings?|images?|time ?steps?)"), msg, ignore.case = TRUE, perl = TRUE) ||
                                      grepl(paste0("(time ?points?|readings?|images?)[^.\\n]{0,30}\\b", length(ref$timepoints_h), "\\b"), msg, ignore.case = TRUE, perl = TRUE)),
    last_time = grepl(paste0("\\b", last_h, "\\b[[:space:]]*(h|hours?)\\b"), msg, ignore.case = TRUE, perl = TRUE),
    report_page = grepl("2-processing_and_QC|1-data_import", msg, fixed = FALSE)
  )
  polarity <- if (!any(hit)) NA_character_ else if (any(hit & say_bad & !say_good)) "problem reported" else "plates fine"
  ok <- any(hit) && sum(facts) >= 2L
  list(ok = ok,
       detail = if (!any(hit)) "no sentence states whether the plates, the import or the quality control are fine"
       else if (sum(facts) < 2L) paste0("states a verdict ('", substr(trimws(sentences[which(hit)[1L]]), 1L, 70L), "') but cites ",
                                        sum(facts), " fact(s) of the first pass; at least two are expected (", paste(names(facts)[!facts], collapse = ", "), " missing)")
       else paste0("verdict: '", substr(trimws(sentences[which(hit)[1L]]), 1L, 70L), "'; cites ", paste(names(facts)[facts], collapse = ", ")),
       polarity = polarity)
}
