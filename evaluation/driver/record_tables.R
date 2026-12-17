#!/usr/bin/env Rscript
# The index and the tables of a public record, made from the files of its runs; also the check that a record holds the tables its runs give.
#
#   Rscript record_tables.R <record folder> [--strict FILE] [--adjudications FILE] --write
#   Rscript record_tables.R <record folder> --check
#
# <record folder> holds runs/<RUN>/ (the published files of each run, as driver/export_record.sh writes them) and skills/INDEX.tsv.
# --write  writes into the record folder:
#            index.csv          one row per run (columns below)
#            checks.csv         one row per check of every run: run, scenario, check_no, check, pass, detail (from grade.json)
#            table1.csv         the runs passed and the runs with the skill invoked, per skill and in all, with the Wilson 95 percent interval
#            table_s2.csv       the same per scenario, with the count under the strict rules, the runs without the skill, the excluded runs
#                               and the runs whose outcome differs between the two rules
#            table_s3.csv       the runs whose outcome differs between the two rules, with the flag of the strict grading and what the
#                               transcript shows (the rows of the adjudications file, in its order)
#            strict_results.csv the rows of the strict grading for these runs, as recorded (columns below)
#            record.json        the versions, settings and digests of the record
#          --strict FILE        results.csv of a grading of the same runs under the strict rules (the format of driver/aggregate.R: a column
#                               run and a column outcome at least); every run of the record has exactly one row, other rows are ignored.
#                               The strict rules are described in the application note and are not part of this code: the outcome is data
#                               that was recorded, and without this option the strict columns and tables are left out
#          --adjudications FILE columns run, strict_grading, transcript_shows: one row for each run whose outcome differs between the two rules
# --check  first checks the digests that the record holds against the files they describe (the SHA-256, the lines and the bytes of every transcript
#          against capture.json, integrity.json and the copies in result.json; the digest of the text of every folder below skills/ against the digest
#          that the runs of its set record, and the identifier of each set against those digests), then recomputes all of these from the runs and compares them with the files of the record (the text columns of table_s3.csv and the
#          file strict_results.csv are recorded data: the run set of table_s3.csv is compared, the text is not). Exit status 1 when a digest does
#          not match (the line names the run or the set) or a file differs (with the names of the files); a difference of record.json in the digest of the grading code is only a warning.
#
# Columns of index.csv: run, scenario, variant, replicate, skill (the skill that the scenario expects), skills_set (folder below skills/),
# started_utc, outcome_final (the outcome class of the run record), outcome_strict, adjudicated (the two differ), skill_invoked (the skill was
# called or its SKILL.md read), routing (invoked, read or none), first_use_turn, checks_passed, checks_total, checks_failed (names, ";"
# separated), model_requested, model_served (";" separated when several), claude_code_version, agent_status, counted (the run enters the rates; a run that ended in an error of the agent or of the harness does not), turns, wall_s, cost_usd (the
# estimate of the agent command, not a bill), tokens_input, tokens_cached, tokens_cache_creation, tokens_output, n_looks (listings of names
# outside the run folder), n_escapes (reads or writes outside it), copied_deliverable, inputs_unchanged, sandbox, n_transcript_lines,
# transcript_sha256 (of the published stream), transcript_sha256_as_recorded (of the stream before the substitutions).
# Columns of strict_results.csv: run, outcome, checks_failed, n_escapes, escape_kinds, copied_deliverable (the flags that explain a difference).
#
# Requirements: base R, jsonlite and graders/lib/common.R (ev_wilson). LC_ALL=C makes the order of the rows and of the digests independent
# of the locale. Nothing here reads a deliverable of a run. Exit status: 0 done or equal; 1 --check found a difference; 2 an input is missing
# or malformed (the run is named); 4 the adjudications do not match the runs whose outcomes differ.

script_path <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])
root <- normalizePath(file.path(dirname(normalizePath(script_path)), ".."))
source(file.path(root, "graders", "lib", "common.R"))
invisible(Sys.setlocale("LC_COLLATE", "C"))

# the order and the names that the application note uses for the skills; a skill that is not listed follows, with its own name
SKILL_LABELS <- c(gdr_process_input_data = "Process input", gdr_generate_plots_and_tables = "Plots and tables",
                  gdr_data_manipulation = "Merge and filter", gdr_custom_fit = "Custom fit", gdr_timecourse_analysis = "Time-course")
# files of the harness that decide a verdict: the graders, the helper that writes the run record, the driver of a run and the aggregation
GRADING_CODE <- c("graders", "driver/lib/tools.R", "driver/run_one.sh", "driver/aggregate.R")
RECORD_FORMAT <- 1L
SANITISATION_VERSION <- 2L

die <- function(status, ...) {
  message("export_record: ", ...)
  quit(status = status)
}
val <- function(x, default = NA) if (is.null(x) || length(x) == 0L) default else x
chr <- function(x) as.character(val(x, NA_character_))
num <- function(x) suppressWarnings(as.numeric(val(x, NA_real_)))

parse_args <- function(argv) {
  o <- list(record = NULL, strict = NULL, adjudications = NULL, mode = NULL)
  i <- 1L
  while (i <= length(argv)) {
    a <- argv[i]
    if (a %in% c("--strict", "--adjudications")) {
      if (i == length(argv)) die(2L, a, " needs a file")
      o[[sub("^--", "", a)]] <- argv[i + 1L]
      i <- i + 2L
    } else if (a %in% c("--write", "--check")) {
      o$mode <- sub("^--", "", a)
      i <- i + 1L
    } else if (is.null(o$record) && !startsWith(a, "--")) {
      o$record <- a
      i <- i + 1L
    } else {
      die(2L, "unknown argument ", a)
    }
  }
  if (is.null(o$record) || is.null(o$mode)) die(2L, "usage: record_tables.R <record folder> [--strict FILE] [--adjudications FILE] --write | --check")
  o
}

read_json <- function(path, run) {
  if (!file.exists(path) || is.na(file.size(path)) || file.size(path) == 0L) die(2L, "run ", run, ": missing or empty ", basename(path))
  tryCatch(jsonlite::fromJSON(path, simplifyVector = FALSE), error = function(e) die(2L, "run ", run, ": ", basename(path), " is not valid JSON"))
}

read_runs <- function(record) {
  dirs <- list.dirs(file.path(record, "runs"), recursive = FALSE, full.names = TRUE)
  dirs <- dirs[order(basename(dirs), method = "radix")]
  if (length(dirs) == 0L) die(2L, "no run folder below ", file.path(record, "runs"))
  idx_file <- file.path(record, "skills", "INDEX.tsv")
  sets <- if (file.exists(idx_file)) utils::read.delim(idx_file, header = TRUE, colClasses = "character", quote = "") else data.frame(set = character(0), runs = character(0))
  set_of <- character(0)
  for (i in seq_len(nrow(sets))) for (r in strsplit(sets$runs[i], ",", fixed = TRUE)[[1L]]) set_of[[r]] <- sets$set[i]
  lapply(dirs, function(d) {
    run <- basename(d)
    list(run = run, dir = d, result = read_json(file.path(d, "result.json"), run), grade = read_json(file.path(d, "grade.json"), run),
         meta = read_json(file.path(d, "meta.json"), run), capture = read_json(file.path(d, "capture.json"), run),
         set = if (run %in% names(set_of)) set_of[[run]] else NA_character_)
  })
}

read_strict <- function(path, runs) {
  if (!file.exists(path)) die(2L, "the file of the strict grading ", path, " does not exist")
  s <- read_csv_text(path)
  for (col in c("run", "outcome")) if (!col %in% names(s)) die(2L, "the file of the strict grading ", path, " has no column ", col)
  keep <- c("run", "outcome", "checks_failed", "n_escapes", "escape_kinds", "copied_deliverable")
  for (col in setdiff(keep, names(s))) s[[col]] <- ""
  out <- lapply(runs, function(r) {
    row <- s[s$run == r$run, keep, drop = FALSE]
    if (nrow(row) == 0L) die(2L, "run ", r$run, ": no row in ", path)
    if (nrow(row) > 1L) die(2L, "run ", r$run, ": more than one row in ", path)
    row
  })
  do.call(rbind, out)
}

index_rows <- function(runs, strict) {
  rows <- lapply(runs, function(r) {
    x <- r$result
    checks <- val(r$grade$checks, list())
    passed <- vapply(checks, function(ch) isTRUE(ch$pass), logical(1L))
    failed <- vapply(checks[!passed], function(ch) as.character(val(ch$name, "")), "")
    tk <- val(x$tokens, list())
    tr <- r$capture$transcript
    data.frame(
      run = r$run, scenario = chr(x$scenario), variant = chr(x$variant), replicate = as.integer(num(x$replicate)),
      skill = chr(x$expected_skill), skills_set = r$set, started_utc = chr(x$date),
      outcome_final = chr(x$outcome), outcome_strict = NA_character_, adjudicated = NA,
      skill_invoked = as.logical(val(x$skill_used, NA)), routing = chr(x$routing), first_use_turn = num(x$first_use_turn),
      checks_passed = sum(passed), checks_total = length(checks), checks_failed = paste(failed, collapse = ";"),
      model_requested = chr(x$model), model_served = paste(unlist(val(x$model_served, list())), collapse = ";"),
      claude_code_version = chr(x$claude_code_version), agent_status = chr(x$agent_status), counted = isTRUE(x$counted), turns = num(x$turns), wall_s = num(x$wall_s),
      cost_usd = num(x$cost_usd), tokens_input = num(tk$input), tokens_cached = num(tk$cached), tokens_cache_creation = num(tk$cache_creation),
      tokens_output = num(tk$output),
      n_looks = as.integer(num(val(x$n_looks, 0L))), n_escapes = length(val(x$escapes, list())),
      copied_deliverable = isTRUE(x$copied_deliverable), inputs_unchanged = as.logical(val(x$inputs_unchanged, NA)),
      sandbox = chr(x$sandbox$kind), n_transcript_lines = as.integer(num(tr$lines)), transcript_sha256 = chr(tr$sha256),
      transcript_sha256_as_recorded = chr(tr$as_recorded$sha256),
      stringsAsFactors = FALSE)
  })
  idx <- do.call(rbind, rows)
  skill_rank <- match(idx$skill, names(SKILL_LABELS))
  skill_rank[is.na(skill_rank)] <- length(SKILL_LABELS) + 1L
  idx <- idx[order(skill_rank, idx$scenario, idx$variant, idx$replicate, method = "radix"), , drop = FALSE]
  if (!is.null(strict)) {
    idx$outcome_strict <- strict$outcome[match(idx$run, strict$run)]
    idx$adjudicated <- idx$outcome_final != idx$outcome_strict
  }
  rownames(idx) <- NULL
  idx
}

checks_rows <- function(runs, idx) {
  rows <- list()
  for (run in idx$run) {
    r <- runs[[match(run, vapply(runs, function(z) z$run, ""))]]
    for (i in seq_along(val(r$grade$checks, list()))) {
      ch <- r$grade$checks[[i]]
      rows[[length(rows) + 1L]] <- data.frame(run = run, scenario = chr(r$result$scenario), check_no = i, check = chr(ch$name), pass = isTRUE(ch$pass),
                                              detail = chr(ch$detail), stringsAsFactors = FALSE)
    }
  }
  do.call(rbind, rows)
}

pct <- function(k, n) {
  w <- ev_wilson(k, n)
  round(100 * c(low = w[["lower"]], high = w[["upper"]]))
}

table1 <- function(idx) {
  one <- function(d, label, tasks) {
    k <- sum(d$outcome_final == "pass")
    ci <- pct(k, nrow(d))
    data.frame(skill = label, tasks = tasks, runs = nrow(d), passed = k, skill_invoked = sum(d$skill_invoked %in% TRUE), ci95_low = ci[["low"]], ci95_high = ci[["high"]],
               passed_strict = if (all(is.na(d$outcome_strict))) NA_integer_ else sum(d$outcome_strict == "pass"), stringsAsFactors = FALSE)
  }
  skills <- unique(idx$skill)
  skills <- skills[order(match(skills, names(SKILL_LABELS)), skills, method = "radix")]
  rows <- lapply(skills, function(s) {
    d <- idx[idx$skill %in% s, , drop = FALSE]
    one(d, if (s %in% names(SKILL_LABELS)) SKILL_LABELS[[s]] else s, length(unique(d$scenario)))
  })
  do.call(rbind, c(rows, list(one(idx, "All", length(unique(idx$scenario))))))
}

table_s2 <- function(idx) {
  one <- function(d, label) {
    k <- sum(d$outcome_final == "pass")
    ci <- pct(k, nrow(d))
    data.frame(scenario = label, runs = nrow(d), passed_final = k, ci95_low = ci[["low"]], ci95_high = ci[["high"]],
               passed_strict = if (all(is.na(d$outcome_strict))) NA_integer_ else sum(d$outcome_strict == "pass"), skill_used = sum(d$skill_invoked %in% TRUE),
               no_skill = sum(d$outcome_final == "skill_not_used"), excluded = sum(!d$counted), adjudicated = if (all(is.na(d$adjudicated))) NA_integer_ else sum(d$adjudicated),
               stringsAsFactors = FALSE)
  }
  scen <- unique(idx$scenario)
  rows <- lapply(scen, function(s) one(idx[idx$scenario == s, , drop = FALSE], s))
  do.call(rbind, c(rows, list(one(idx, "All"))))
}

table_s3 <- function(idx, adj) {
  if (is.null(adj)) return(NULL)
  diff_runs <- idx$run[idx$adjudicated %in% TRUE]
  if (!setequal(diff_runs, adj$run) || anyDuplicated(adj$run) > 0L) {
    die(4L, "the runs whose outcome differs between the two rules (", paste(diff_runs, collapse = ", "), ") are not the runs of the adjudications (", paste(adj$run, collapse = ", "), ")")
  }
  adj[, c("run", "strict_grading", "transcript_shows"), drop = FALSE]
}

# digest of the files that decide a verdict: the lines "<relative path> <SHA-256>" in byte order, joined by line feeds
grading_code_digest <- function() {
  files <- unlist(lapply(GRADING_CODE, function(p) {
    f <- file.path(root, p)
    if (dir.exists(f)) file.path(p, list.files(f, recursive = TRUE, full.names = FALSE, all.files = TRUE)) else p
  }))
  files <- files[!grepl("(^|/)(__pycache__|\\.DS_Store)(/|$)|\\.pyc$", files)]
  files <- files[order(files, method = "radix")]
  lines <- vapply(files, function(p) paste(p, .ev_sha256(file.path(root, p))), "")
  tmp <- tempfile()
  writeLines(lines, tmp, sep = "\n")
  .ev_sha256(tmp)
}

# The digests that a record holds, checked against the files that they describe. For each run: lines, bytes and SHA-256 of transcript.jsonl as
# capture.json, integrity.json and the two copies in result.json state them. For each set of skills: the digest of the text of every skill folder
# (the digest that the runs of the set record in result.json, environment.skills) and the identifier of the set (the first 12 characters of the
# SHA-256 of the lines "<skill> <tab> <digest>" in byte order, as driver/lib/record_files.R makes it). Returns the problems, one line each.
# tree_digest equals digest_tree() of driver/lib/tools.R (driver/lib/test_record_tables.R compares the two).
tree_digest <- function(files) {
  files <- files[order(tolower(files), files, method = "radix")]
  tmp <- tempfile()
  writeLines(unname(tools::md5sum(files)), tmp)
  unname(tools::md5sum(tmp))
}
check_digests <- function(record, runs) {
  prob <- character(0)
  add <- function(who, ...) prob <<- c(prob, paste0(who, ": ", ...))
  short <- function(x) substr(as.character(x), 1L, 12L)
  for (r in runs) {
    who <- paste("run", r$run)
    tf <- file.path(r$dir, "transcript.jsonl")
    if (!file.exists(tf) || is.na(file.size(tf))) { add(who, "transcript.jsonl is missing"); next }
    raw <- readBin(tf, "raw", file.size(tf))
    got <- list(lines = sum(raw == as.raw(0x0a)), bytes = length(raw), sha256 = .ev_sha256(tf))
    same_stream <- function(rec, label) {
      if (!is.list(rec) || is.null(rec$sha256) || !nzchar(as.character(rec$sha256))) return(invisible())
      if (!identical(tolower(as.character(rec$sha256)), got$sha256)) {
        add(who, "transcript.jsonl has the SHA-256 ", short(got$sha256), "... and ", label, " states ", short(rec$sha256), "...")
      } else if (!is.null(rec$bytes) && !isTRUE(as.numeric(rec$bytes) == got$bytes)) {
        add(who, "transcript.jsonl has ", got$bytes, " bytes and ", label, " states ", rec$bytes)
      } else if (!is.null(rec$lines) && !isTRUE(as.numeric(rec$lines) == got$lines)) {
        add(who, "transcript.jsonl has ", got$lines, " lines and ", label, " states ", rec$lines)
      }
    }
    same_stream(r$capture$transcript, "capture.json")
    same_stream(r$result$capture$transcript, "the copy of capture.json in result.json")
    ip <- file.path(r$dir, "integrity.json")
    integ <- if (file.exists(ip) && !is.na(file.size(ip)) && file.size(ip) > 0L) tryCatch(jsonlite::fromJSON(ip, simplifyVector = FALSE), error = function(e) NULL) else NULL
    if (is.null(integ)) add(who, "integrity.json is missing or not valid JSON") else {
      same_stream(list(sha256 = integ$sha256, lines = integ$n_lines), "integrity.json")
      same_stream(list(sha256 = r$result$transcript_integrity$sha256, lines = r$result$transcript_integrity$n_lines), "the copy of integrity.json in result.json")
    }
  }
  idx_file <- file.path(record, "skills", "INDEX.tsv")
  if (!file.exists(idx_file)) return(prob)
  sets <- utils::read.delim(idx_file, header = TRUE, colClasses = "character", quote = "")
  by_run <- stats::setNames(runs, vapply(runs, function(r) r$run, ""))
  lines_of <- function(r) {
    sk <- val(r$result$environment$skills, list())
    nm <- sort(names(sk), method = "radix")
    stats::setNames(vapply(nm, function(k) paste0(k, "\t", chr(sk[[k]]$tree_md5)), ""), nm)
  }
  for (i in seq_len(nrow(sets))) {
    set <- sets$set[i]
    who <- paste("skill set", set)
    members <- strsplit(sets$runs[i], ",", fixed = TRUE)[[1L]]
    unknown <- setdiff(members, names(by_run))
    if (length(unknown) > 0L) { add(who, "listed in skills/INDEX.tsv for the run(s) ", paste(unknown, collapse = ", "), ", which have no folder"); next }
    ref <- lines_of(by_run[[members[1L]]])
    for (m in members[-1L]) if (!identical(unname(lines_of(by_run[[m]])), unname(ref))) add(who, "run ", m, " records other digests of the skills than run ", members[1L])
    if (identical(set, "none")) next
    set_dir <- file.path(record, "skills", set)
    folders <- sort(list.dirs(set_dir, recursive = FALSE, full.names = FALSE), method = "radix")
    if (!identical(folders, names(ref))) add(who, "the folders of skills/", set, " (", paste(folders, collapse = ", "), ") are not the skills that the runs record (", paste(names(ref), collapse = ", "), ")")
    for (k in intersect(folders, names(ref))) {
      want <- sub("^[^\t]*\t", "", ref[[k]])
      have <- tree_digest(list.files(file.path(set_dir, k), recursive = TRUE, full.names = TRUE))
      if (!identical(have, want)) add(who, "the text of the skill ", k, " has the digest ", short(have), "... and the runs record ", short(want), "...")
    }
    tmp <- tempfile()
    writeLines(unname(ref), tmp)
    id <- substr(.ev_sha256(tmp), 1L, 12L)
    if (!identical(id, set)) add(who, "the identifier of the set is ", id, " by the digests that the runs record")
  }
  prob
}

record_json <- function(runs, idx) {
  envs <- lapply(runs, function(r) {
    e <- r$result$environment
    pk <- val(e$packages, list())
    list(r_version = chr(e$r_version), platform = chr(e$platform), bubblewrap = chr(r$result$sandbox$bubblewrap_version),
         packages = lapply(pk[order(names(pk), method = "radix")], function(p) list(version = chr(p$version), installed = isTRUE(p$installed), source = chr(p$source))),
         package_commits = lapply(val(e$package_commit_check, list()), function(p) list(commit = chr(p$commit), status = chr(p$status))))
  })
  keys <- vapply(envs, function(e) jsonlite::toJSON(e, auto_unbox = TRUE, null = "null"), "")
  uniq <- unique(keys)
  environments <- lapply(uniq, function(k) {
    e <- envs[[match(k, keys)]]
    e$n_runs <- sum(keys == k)
    e
  })
  sets <- sort(unique(stats::na.omit(idx$skills_set)), method = "radix")
  skill_sets <- lapply(sets, function(s) {
    first <- runs[[match(s, vapply(runs, function(z) as.character(z$set), ""))]]
    sk <- val(first$result$environment$skills, list())
    list(set = s, runs = idx$run[idx$skills_set %in% s],
         skills = lapply(sk[order(names(sk), method = "radix")], function(z) list(files = num(z$files), tree_md5 = chr(z$tree_md5))))
  })
  # the turn limit of a task, from the command line of its sessions
  turns_of <- vapply(runs, function(r) {
    cmd <- file.path(r$dir, "agent_command.txt")
    ln <- if (file.exists(cmd)) grep("^args: ", readLines(cmd, warn = FALSE), value = TRUE) else character(0)
    m <- regmatches(ln, regexpr("--max-turns [0-9]+", ln))
    if (length(m) == 1L) sub("--max-turns ", "", m) else NA_character_
  }, "")
  scen_of <- vapply(runs, function(r) chr(r$result$scenario), "")
  max_turns <- lapply(split(turns_of, factor(scen_of, levels = unique(idx$scenario))), function(v) {
    v <- sort(unique(v[!is.na(v)]), method = "radix")
    if (length(v) == 1L) as.integer(v) else as.list(as.integer(v))
  })
  list(record_format = RECORD_FORMAT, n_runs = nrow(idx), agent = "Claude Code", claude_code_version = sort(unique(idx$claude_code_version), method = "radix"),
       model_requested = sort(unique(idx$model_requested), method = "radix"), model_served = sort(unique(unlist(strsplit(idx$model_served, ";", fixed = TRUE))), method = "radix"),
       effort = sort(unique(vapply(runs, function(r) chr(r$meta$effort), "")), method = "radix"), max_turns = max_turns,
       sandbox = sort(unique(idx$sandbox), method = "radix"), environments = environments, skill_sets = skill_sets,
       grading_code_files = as.list(GRADING_CODE), grading_code_sha256 = grading_code_digest(),
       date_range = list(first = min(idx$started_utc), last = max(idx$started_utc)), sanitisation_version = SANITISATION_VERSION)
}

# CSV with a quoted header, quoted text, unquoted numbers and logicals, an empty field for NA, UTF-8 bytes and line feeds whatever the locale
# (write.csv writes <U+2013> for a character that the locale cannot show)
write_csv <- function(x, path) {
  q <- function(v) paste0('"', gsub('"', '""', enc2utf8(v), fixed = TRUE), '"')
  cols <- lapply(x, function(v) {
    out <- if (is.character(v)) q(v) else if (is.factor(v)) q(as.character(v)) else as.character(v)
    out[is.na(v)] <- ""
    out
  })
  lines <- c(paste(q(names(x)), collapse = ","), if (nrow(x) > 0L) do.call(paste, c(unname(cols), sep = ",")))
  con <- file(path, open = "wb")
  writeBin(charToRaw(paste0(paste(lines, collapse = "\n"), "\n")), con)
  close(con)
}
read_csv_text <- function(path) utils::read.csv(path, stringsAsFactors = FALSE, colClasses = "character", na.strings = character(0), encoding = "UTF-8")

make_all <- function(out, runs, strict, adj) {
  idx <- index_rows(runs, strict)
  files <- list(index.csv = idx, checks.csv = checks_rows(runs, idx), table1.csv = table1(idx), table_s2.csv = table_s2(idx))
  s3 <- table_s3(idx, adj)
  if (!is.null(s3)) files$table_s3.csv <- s3
  if (!is.null(strict)) files$strict_results.csv <- strict[order(match(strict$run, idx$run)), , drop = FALSE]
  for (n in names(files)) write_csv(files[[n]], file.path(out, n))
  jsonlite::write_json(record_json(runs, idx), file.path(out, "record.json"), auto_unbox = TRUE, pretty = TRUE, null = "null", na = "null", digits = NA)
  invisible(idx)
}

main <- function() {
  o <- parse_args(commandArgs(trailingOnly = TRUE))
  runs <- read_runs(o$record)
  if (identical(o$mode, "write")) {
    strict <- if (!is.null(o$strict)) read_strict(o$strict, runs) else NULL
    adj <- NULL
    if (!is.null(o$adjudications)) {
      if (is.null(strict)) die(2L, "--adjudications needs --strict")
      adj <- read_csv_text(o$adjudications)
      for (col in c("run", "strict_grading", "transcript_shows")) if (!col %in% names(adj)) die(2L, "the adjudications file has no column ", col)
    }
    make_all(o$record, runs, strict, adj)
    return(invisible())
  }
  # check: the recorded files against the tables the runs give; the strict data and the text of table_s3.csv are recorded data
  digest_problems <- check_digests(o$record, runs)
  for (z in digest_problems) message("record_tables: ", z)
  sfile <- file.path(o$record, "strict_results.csv")
  strict <- if (file.exists(sfile)) read_strict(sfile, runs) else NULL
  afile <- file.path(o$record, "table_s3.csv")
  adj <- if (file.exists(afile)) read_csv_text(afile) else NULL
  tmp <- tempfile("record_check")
  dir.create(tmp)
  make_all(tmp, runs, strict, adj)
  differ <- character(0)
  for (f in sort(list.files(tmp), method = "radix")) {
    rec <- file.path(o$record, f)
    if (!file.exists(rec)) { differ <- c(differ, paste0(f, " (missing)")); next }
    if (identical(f, "record.json")) {
      a <- jsonlite::fromJSON(rec, simplifyVector = FALSE)
      b <- jsonlite::fromJSON(file.path(tmp, f), simplifyVector = FALSE)
      code <- identical(a$grading_code_sha256, b$grading_code_sha256)
      a$grading_code_sha256 <- b$grading_code_sha256 <- NULL
      if (!identical(a, b)) differ <- c(differ, f)
      if (!code) message("warning: the digest of the grading code of this folder differs from the one in record.json (the files that decide a verdict are not those of the record)")
    } else if (!identical(readBin(rec, "raw", file.size(rec)), readBin(file.path(tmp, f), "raw", file.size(file.path(tmp, f))))) {
      differ <- c(differ, f)
    }
  }
  if (length(differ) > 0L) message("record_tables: differs from the runs: ", paste(differ, collapse = ", "))
  if (length(differ) > 0L || length(digest_problems) > 0L) quit(status = 1L)
  cat(sprintf("record_tables: %d runs; the digests of the streams and of the skills match their files; index.csv, checks.csv, table1.csv, table_s2.csv%s and record.json equal the tables of the runs\n", length(runs),
              if (is.null(adj)) "" else ", table_s3.csv"))
}

# run when called as a script; a test that sources this file defines the functions only
if (sys.nframe() == 0L) main()
