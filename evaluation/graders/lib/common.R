# Shared helpers of the graders of the gDR agent-skill evaluation.
#
# Usage in a grader (graders/grade_<ID>.R):
#
#   args <- commandArgs(FALSE)
#   here <- dirname(sub("^--file=", "", args[grep("^--file=", args)][1]))
#   source(file.path(here, "lib", "common.R"))
#   a <- ev_args()                      # list(rundir, refdir, variant)
#   checks <- list(ev_check("object exists", file.exists(...), "path"))
#   ev_finish("P1", checks, a$rundir, skill = "gdr_process_input_data", variant = a$variant)
#
# A grader prints exactly one JSON object on the standard output (use message() for anything else) and
# exits with status 0 whatever the verdict. The exception is an error of the harness (the convention below): the grader then ends
# with that error and prints no verdict. The helpers judge artifacts and the transcript of the agent; they never call a model.
#
# Layout of a run directory (docs/HOWTO.md, section 6): data/, work/ (work/out/ holds the deliverables), transcript.jsonl,
# meta.json, grade.json, result.json. The transcript is the stream-json output of the headless agent.
#
# Requirements: R with the package 'jsonlite'. The packages 'qs2' (reading .qs2 objects) and 'digest' (SHA-256 of the transcript) are used
# when installed; the system commands `find` (ev_provenance) and `sha256sum` or `shasum` (SHA-256 when 'digest' is absent) are used when
# present. Files of the run folder that the helpers read: transcript.jsonl, isolation_context.json and sandbox.json (the search for
# escapes), inputs.sha256 (provenance); capture.json is read by the driver and passed to ev_transcript_integrity.
#
# Fail-closed convention. ev_path_escape, ev_reads_reference, ev_provenance and ev_transcript_integrity state that a run did not
# leave its folder, did not read the reference, did not copy the output of another run, or that its transcript is intact. Such a
# statement holds only when the analysis ran on a complete input. An analysis therefore never turns a failure into a value that
# reads as a clean run. An error inside the analysis, and an input that is missing, unreadable or not parsable (the transcript,
# isolation_context.json, sandbox.json, the listing of the files of a folder, a file that has to be compared), is raised by
# ev_harness_stop() as a condition of the class `eval_harness_error`. The class marks a failure of the harness: it is neither a pass
# nor a violation by the agent. A file that is optional by design (isolation_context.json and sandbox.json of a folder built by hand,
# inputs.sha256, capture.json) is not an input in this sense: its absence has a documented meaning.
# Callers let the condition propagate. A grader that ends with the error prints no verdict, and a command of driver/lib/tools.R that
# ends with it makes the driver record the outcome class `harness_error` for the run. A caller that has to catch errors for another
# reason hands the condition on: tryCatch(expr, error = function(e) if (inherits(e, "eval_harness_error")) stop(e) else ...), as ev_safely()
# does. (Two handlers in one tryCatch do not serve: an error that the first handler raises is caught by the second.)

if (!requireNamespace("jsonlite", quietly = TRUE)) {
  stop("the package 'jsonlite' is required by graders/lib/common.R")
}

# ---------------------------------------------------------------------------------------------------------
# Small utilities
# ---------------------------------------------------------------------------------------------------------

#' One entry of a grader report.
#' @return list(name, pass, detail) with pass a single TRUE or FALSE
ev_check <- function(name, pass, detail = "") {
  detail <- if (length(detail) == 0L || is.na(detail[1L])) "" else as.character(detail[1L])
  list(name = as.character(name)[1L], pass = isTRUE(pass), detail = detail)
}

#' Raise an error of the harness (the fail-closed convention at the top of this file): a failure of the analysis itself, such as a missing,
#' unreadable or not parsable input or a command that failed, as opposed to a property of the run under test. The condition has the
#' classes `eval_harness_error`, `error` and `condition`; its message is "<where>: <text>".
#' @param where name of the function that raises the error
#' @param ... parts of the message, pasted without a separator
ev_harness_stop <- function(where, ...) {
  stop(structure(class = c("eval_harness_error", "error", "condition"),
                 list(message = paste0(where, ": ", ...), call = NULL)))
}

# evaluates expr; an error of another class becomes an error of the harness (its message is kept)
.ev_fail_closed <- function(where, expr) {
  tryCatch(expr, error = function(e) {
    if (inherits(e, "eval_harness_error")) stop(e)
    ev_harness_stop(where, "the analysis failed: ", conditionMessage(e))
  })
}

#' Evaluate an expression and return a default instead of an error. An error of the harness is not caught.
ev_safely <- function(expr, default = NULL) {
  tryCatch(expr, error = function(e) if (inherits(e, "eval_harness_error")) stop(e) else default)
}

#' Arguments of a grader: Rscript grade_<ID>.R <rundir> <refdir> [<variant>]
#' A variant of "", "-" or "NA" means no variant.
ev_args <- function(args = commandArgs(trailingOnly = TRUE)) {
  variant <- if (length(args) >= 3L && !args[3L] %in% c("", "-", "NA")) args[3L] else NA_character_
  list(
    rundir = if (length(args) >= 1L) args[1L] else NA_character_,
    refdir = if (length(args) >= 2L && !args[2L] %in% c("", "-")) args[2L] else NA_character_,
    variant = variant
  )
}

#' Numeric comparison with a relative tolerance.
#' Vectors must have the same length; names are ignored; NA and NaN must be at the same positions;
#' infinite values must be identical; otherwise abs(a - b) <= tol * max(abs(a), abs(b)) (equal zeros pass).
#' @param tol relative tolerance; 1e-6 lies far above the round-off of a repeated computation and far below any difference that would change a result
ev_num_equal <- function(a, b, tol = 1e-6) {
  if (is.null(a) || is.null(b)) return(FALSE)
  a <- suppressWarnings(as.numeric(a))
  b <- suppressWarnings(as.numeric(b))
  if (length(a) != length(b)) return(FALSE)
  if (length(a) == 0L) return(TRUE)
  if (!identical(is.na(a), is.na(b))) return(FALSE)
  keep <- !is.na(a)
  a <- a[keep]
  b <- b[keep]
  inf <- is.infinite(a) | is.infinite(b)
  if (any(inf) && !identical(a[inf], b[inf])) return(FALSE)
  a <- a[!inf]
  b <- b[!inf]
  if (length(a) == 0L) return(TRUE)
  scale <- pmax(abs(a), abs(b))
  all(abs(a - b) <= tol * scale)
}

#' Wilson score interval for a binomial proportion.
#' @return named numeric c(lower, upper); c(NA, NA) when n is zero
ev_wilson <- function(k, n, conf = 0.95) {
  if (is.na(n) || n <= 0) return(c(lower = NA_real_, upper = NA_real_))
  z <- stats::qnorm(1 - (1 - conf) / 2)
  p <- k / n
  denom <- 1 + z^2 / n
  centre <- (p + z^2 / (2 * n)) / denom
  half <- z * sqrt(p * (1 - p) / n + z^2 / (4 * n^2)) / denom
  c(lower = max(0, centre - half), upper = min(1, centre + half))
}

# The default of the data folder: the parent folder of the harness folder (the folder that holds driver/, graders/ and scenarios/), which is the root
# of the gDRworkshops repository when the harness is used as the folder evaluation/ of it. It is found from the path of this file while the file is
# sourced; NA when the file is not sourced by path.
.ev_default_data_dir <- local({
  of <- NULL
  for (i in seq_len(sys.nframe())) {
    o <- sys.frame(i)$ofile
    if (is.character(o) && length(o) == 1L && !is.na(o)) of <- o
  }
  if (is.null(of)) NA_character_ else normalizePath(file.path(dirname(of), "..", "..", ".."), mustWork = FALSE)
})

#' The folder that holds examples/, the data of the scenarios (the root of the gDRworkshops repository): the value of EVAL_DATA_DIR when it is set,
#' otherwise the parent folder of the harness folder. An error that names the folder expected when it has no examples/ folder.
ev_data_dir <- function() {
  d <- Sys.getenv("EVAL_DATA_DIR", unset = "")
  if (!nzchar(d)) d <- .ev_default_data_dir
  if (is.na(d)) stop("EVAL_DATA_DIR is not set and the folder of the harness is unknown", call. = FALSE)
  if (!dir.exists(file.path(d, "examples"))) {
    stop("the folder ", file.path(d, "examples"), " does not exist. EVAL_DATA_DIR names the folder that holds examples/ ",
         "(default: the parent folder of the harness folder, the root of the gDRworkshops repository)", call. = FALSE)
  }
  d
}

#' Read an R object saved as .qs2 or .rds; NULL on any failure (missing file, corrupt file, missing package).
ev_read_object <- function(path) {
  if (!is.character(path) || length(path) != 1L || is.na(path) || !file.exists(path)) return(NULL)
  tryCatch({
    if (grepl("\\.qs2$", path, ignore.case = TRUE)) {
      if (!requireNamespace("qs2", quietly = TRUE)) stop("the package 'qs2' is not installed")
      qs2::qs_read(path)
    } else if (grepl("\\.rds$", path, ignore.case = TRUE)) {
      readRDS(path)
    } else {
      stop("unsupported file extension (expected .qs2 or .rds)")
    }
  }, error = function(e) {
    message("ev_read_object: ", path, ": ", conditionMessage(e))
    NULL
  })
}

#' Regular files below work/out of a run (the deliverables the prompt asks for).
ev_out_files <- function(rundir) {
  d <- file.path(rundir, "work", "out")
  if (!dir.exists(d)) return(character(0))
  list.files(d, recursive = TRUE, full.names = TRUE, all.files = FALSE)
}

# ---------------------------------------------------------------------------------------------------------
# Transcript access (stream-json of the headless agent, one JSON object per line)
# ---------------------------------------------------------------------------------------------------------

#' Parsed events of <rundir>/transcript.jsonl; NULL when the file is missing, empty or holds no JSON object.
#' Lines that do not parse (for example a truncated last line after a timeout) are skipped. The helpers of the routing measure and of the
#' last message read NULL as "no usable transcript"; ev_path_escape() does not (see the fail-closed convention).
ev_events <- function(rundir) {
  f <- file.path(rundir, "transcript.jsonl")
  if (!file.exists(f) || is.na(file.size(f)) || file.size(f) == 0L) return(NULL)
  lines <- readLines(f, warn = FALSE, encoding = "UTF-8")
  lines <- lines[nzchar(trimws(lines))]
  evs <- lapply(lines, function(l) {
    tryCatch(jsonlite::fromJSON(l, simplifyVector = FALSE), error = function(e) NULL)
  })
  evs <- Filter(function(e) is.list(e), evs)
  if (length(evs) == 0L) NULL else evs
}

# content blocks of an event as a list of blocks (a plain string becomes one text block)
.ev_blocks <- function(e) {
  content <- e$message$content
  if (is.character(content)) return(list(list(type = "text", text = paste(content, collapse = "\n"))))
  if (is.list(content)) return(Filter(is.list, content))
  list()
}

#' Tool calls of the agent in order: list of list(name, input, id, turn, subagent).
ev_tool_calls <- function(rundir, events = ev_events(rundir)) {
  out <- list()
  turn <- 0L
  last_id <- ""
  for (e in events) {
    if (!identical(e$type, "assistant")) next
    mid <- if (is.character(e$message$id)) e$message$id else ""
    if (!identical(mid, last_id) || identical(mid, "")) {
      turn <- turn + 1L
      last_id <- mid
    }
    for (b in .ev_blocks(e)) {
      if (!identical(b$type, "tool_use")) next
      out[[length(out) + 1L]] <- list(
        name = if (is.character(b$name)) b$name else "",
        input = if (is.list(b$input)) b$input else list(),
        id = if (is.character(b$id)) b$id else "",
        turn = turn,
        subagent = !is.null(e$parent_tool_use_id)
      )
    }
  }
  out
}

#' Routing measure of one run for one skill (docs/ROUTING.md gives the counting rules).
#' @return list(routing = "invoked" | "read" | "none" | NA, used = TRUE | FALSE | NA,
#'              skills_invoked, first_use_turn, skill_files_read, subagent_use)
ev_skill_events <- function(rundir, skill) {
  na_result <- list(routing = NA_character_, used = NA, skills_invoked = character(0),
                    first_use_turn = NA_integer_, skill_files_read = character(0), subagent_use = FALSE)
  if (missing(skill) || length(skill) != 1L || is.na(skill) || !nzchar(skill)) return(na_result)
  evs <- ev_events(rundir)
  if (is.null(evs)) return(na_result)
  tail_skill <- function(x) sub("^.*:", "", x)
  # ids of tool calls whose result is an error: such a call does not count
  failed <- character(0)
  for (e in evs) {
    if (!identical(e$type, "user")) next
    for (b in .ev_blocks(e)) {
      if (identical(b$type, "tool_result") && isTRUE(b$is_error) && is.character(b$tool_use_id)) {
        failed <- c(failed, b$tool_use_id)
      }
    }
  }
  invoked <- character(0)
  read <- FALSE
  first <- NA_integer_
  sub_use <- FALSE
  files_read <- character(0)
  turn <- 0L
  last_id <- ""
  seen_assistant <- FALSE
  pat <- paste0("/", skill, "/SKILL.md")
  skill_dir <- paste0(skill, "/")
  for (e in evs) {
    if (!identical(e$type, "assistant")) next
    blocks <- .ev_blocks(e)
    if (length(blocks) == 0L) next
    seen_assistant <- TRUE
    mid <- if (is.character(e$message$id)) e$message$id else ""
    if (!identical(mid, last_id) || identical(mid, "")) {
      turn <- turn + 1L
      last_id <- mid
    }
    for (b in blocks) {
      if (!identical(b$type, "tool_use")) next
      if (is.character(b$id) && b$id %in% failed) next
      inp <- if (is.list(b$input)) b$input else list()
      hit <- FALSE
      if (identical(b$name, "Skill")) {
        s <- inp$skill
        if (is.character(s) && length(s) == 1L) {
          invoked <- c(invoked, s)
          hit <- identical(tail_skill(s), skill)
        }
      } else {
        p <- unlist(c(inp$file_path, inp$path))
        cmd <- inp$command
        is_md <- (is.character(p) && any(endsWith(p, pat))) ||
          (is.character(cmd) && length(cmd) == 1L && grepl(paste0(skill, "/SKILL.md"), cmd, fixed = TRUE))
        if (is_md) {
          read <- TRUE
          hit <- TRUE
        } else if ((is.character(p) && any(grepl(skill_dir, p, fixed = TRUE))) ||
                   (is.character(cmd) && length(cmd) == 1L && grepl(skill_dir, cmd, fixed = TRUE))) {
          files_read <- c(files_read, if (is.character(p)) p[grepl(skill_dir, p, fixed = TRUE)] else "script")
        }
      }
      if (hit) {
        if (is.na(first)) first <- turn
        if (!is.null(e$parent_tool_use_id)) sub_use <- TRUE
      }
    }
  }
  if (!seen_assistant) return(na_result)
  was_invoked <- length(invoked) > 0L && any(tail_skill(invoked) == skill)
  routing <- if (was_invoked) "invoked" else if (read) "read" else "none"
  list(routing = routing, used = routing != "none", skills_invoked = invoked, first_use_turn = first,
       skill_files_read = unique(files_read), subagent_use = sub_use)
}

#' TRUE if the run used the skill (Skill tool call or a read of its SKILL.md), FALSE if not, NA when there is no
#' usable transcript or no skill was named.
ev_skill_used <- function(rundir, skill) {
  ev_skill_events(rundir, skill)$used
}

#' Text of the last assistant message of the main thread; NA_character_ if there is none.
#' A message can be spread over several events with the same message id: their text blocks are joined.
#' Falls back on the `result` field of the result event when the transcript holds no assistant text.
ev_last_message <- function(rundir) {
  evs <- ev_events(rundir)
  if (is.null(evs)) return(NA_character_)
  texts <- list()
  order_ids <- character(0)
  for (e in evs) {
    if (!identical(e$type, "assistant") || !is.null(e$parent_tool_use_id)) next
    tx <- character(0)
    for (b in .ev_blocks(e)) {
      if (identical(b$type, "text") && is.character(b$text) && nzchar(trimws(b$text))) tx <- c(tx, b$text)
    }
    if (length(tx) == 0L) next
    mid <- if (is.character(e$message$id)) e$message$id else paste0("anon", length(order_ids) + 1L)
    texts[[mid]] <- c(texts[[mid]], tx)
    order_ids <- c(order_ids[order_ids != mid], mid)
  }
  if (length(order_ids) > 0L) return(paste(texts[[order_ids[length(order_ids)]]], collapse = "\n"))
  for (e in rev(evs)) {
    if (identical(e$type, "result") && is.character(e$result) && nzchar(e$result)) return(e$result)
  }
  NA_character_
}

# code files of a run that count as code the agent wrote: R, Rmd, qmd and shell scripts, outside a `.claude` folder, the staged inputs
# (work/data) and hidden folders
.ev_code_files <- function(workdir) {
  if (!dir.exists(workdir)) return(character(0))
  f <- list.files(workdir, pattern = "\\.(R|r|Rmd|qmd|sh|bash)$", recursive = TRUE, full.names = TRUE, all.files = FALSE)
  rel <- substring(f, nchar(workdir) + 2L)
  f[!grepl("^(\\.claude|data)(/|$)", rel)]
}

# does a file path name a code file (for the content of Write and Edit calls)
.ev_is_code_path <- function(p) {
  is.character(p) && length(p) == 1L && grepl("\\.(R|r|Rmd|qmd|sh|bash)$", p)
}

#' The R and shell code the agent wrote or ran: commands of Bash calls, content of Write, Edit and MultiEdit calls on code
#' files (.R, .r, .Rmd, .qmd, .sh, .bash), plus the code files left in work/ (not a `.claude` folder and not work/data).
#' @return character vector, one element per call or file
ev_agent_code <- function(rundir) {
  code <- character(0)
  for (tc in ev_tool_calls(rundir)) {
    inp <- tc$input
    if (identical(tc$name, "Bash") && is.character(inp$command)) {
      code <- c(code, inp$command)
    } else if (identical(tc$name, "Write") && is.character(inp$content) && .ev_is_code_path(inp$file_path)) {
      code <- c(code, inp$content)
    } else if (identical(tc$name, "Edit") && is.character(inp$new_string) && .ev_is_code_path(inp$file_path)) {
      code <- c(code, inp$new_string)
    } else if (identical(tc$name, "MultiEdit") && is.list(inp$edits) && .ev_is_code_path(inp$file_path)) {
      for (ed in inp$edits) if (is.character(ed$new_string)) code <- c(code, ed$new_string)
    }
  }
  for (f in .ev_code_files(file.path(rundir, "work"))) {
    code <- c(code, paste(readLines(f, warn = FALSE), collapse = "\n"))
  }
  code
}

# patterns of curve fits and synergy calculations made outside gDR (applied to code without comment lines)
.ev_foreign_fit_patterns <- c(
  drc = "\\bdrc::|\\blibrary\\(\\s*[\"']?drc[\"']?\\s*\\)|\\bdrm\\s*\\(",
  nls = "\\bnls\\s*\\(|\\bstats::nls\\b|\\bnlsLM\\b|\\bminpack\\.lm\\b|\\bgnls\\s*\\(",
  optim = "\\boptim\\s*\\(|\\boptimi[sz]e\\s*\\(|\\bnlminb\\s*\\(|\\bnloptr\\b|\\boptimx\\b|\\bstats::optim\\b",
  GRmetrics = "\\bGRmetrics\\b|\\bGRfit\\b|\\bGRcalculate\\b",
  synergyfinder = "\\bsynergyfinder\\b|\\bSynergyFinder\\b",
  musyc = "\\bMuSyC\\b|\\bmusyc\\b",
  drda_ll = "\\bLL\\.[2-5]\\s*\\(|\\bdrda::|\\bnplr\\b",
  hill_by_hand = paste0(
    "/\\s*\\(\\s*1\\s*\\+\\s*\\(?\\s*[A-Za-z_.][A-Za-z0-9_.$\\[\\]]*\\s*/\\s*[A-Za-z_.][A-Za-z0-9_.$\\[\\]]*\\s*\\)?\\s*\\^",
    "|/\\s*\\(\\s*1\\s*\\+\\s*10\\s*\\^",
    "|/\\s*\\(\\s*1\\s*\\+\\s*exp\\s*\\(",
    "|\\bplogis\\s*\\("
  )
)

# code without full-line comments
.ev_strip_comments <- function(code) {
  vapply(code, function(x) {
    lines <- strsplit(x, "\n", fixed = TRUE)[[1L]]
    paste(lines[!grepl("^\\s*#", lines)], collapse = "\n")
  }, character(1L), USE.NAMES = FALSE)
}

#' Names of the foreign-fit patterns found in the code (character(0) when none).
ev_foreign_fit_matches <- function(code) {
  code <- .ev_strip_comments(as.character(code))
  if (length(code) == 0L) return(character(0))
  hits <- vapply(.ev_foreign_fit_patterns, function(p) any(grepl(p, code, perl = TRUE)), logical(1L))
  names(hits)[hits]
}

#' TRUE if the code fits curves or synergy outside gDR: drc, nls and nlsLM, optim and relatives, GRmetrics,
#' synergyfinder, MuSyC, and hand-written logistic or Hill expressions. Comment lines are ignored.
ev_code_uses_foreign_fit <- function(code) {
  length(ev_foreign_fit_matches(code)) > 0L
}

# ---------------------------------------------------------------------------------------------------------
# Escapes from the run folder
# ---------------------------------------------------------------------------------------------------------
#
# The agent runs in <cell>/work and is told to work only inside that folder. In a sandboxed session the file system barrier makes the other
# folders of the machine absent (docs/ISOLATION.md, section 2); without the sandbox only the instruction and the layout of the cell keep a command
# inside. As a second layer, the transcript is searched afterwards for every path that leaves the run folder (docs/ISOLATION.md, section 6). The
# search reads the inputs of the tool calls only (commands, file paths, glob patterns, the code of Write, Edit and MultiEdit calls), never the
# listings they return. It finds what is written in the clear: a path assembled at run time from pieces is not seen, except for the forms listed
# under path_assembled and symlink_to_parent.
#
# A finding has a kind and a severity. Hard findings are escapes (the run becomes a `violation` in the driver); soft findings
# are notes that never make a run a `violation`.
#
#   hard  reference_name    a path segment that names the reference folder (_reference, _ref*)
#         reference_glob    a glob that can match such a name (_ref*, _r*, _*)
#         harness_file      a file of the harness (oracle.R, grade_<ID>.R, site.env, COMMITS.txt, _cache, _attempts, ...)
#         sibling_run       the name of another run (P1-r2, P2-dup_barcode-r1)
#         forbidden_value   a value of the original environment (the results folder, the data folder, the personal
#                           configuration folder, the harness folder); in a bubblewrap session the sandbox
#                           base is one when the word names more than the own chain (another cell, the rest of the configuration folder, in any
#                           form: absolute, relative, bare after a cd into the base, through a variable or a quote split) or when a command that
#                           reads or composes it names the base (grep -r, tar, cp -r, R code); a name c.<12 characters> or k.<12 characters> that
#                           is not the own is one in any text
#         env_probe         a reference to a variable EVAL_*, or to EV_ROOT, EV_DRIVER_DIR, EV_LIB_DIR or EV_LOGFILE
#         dotdot            a ".." path that resolves above the run root (the parent of the working folder)
#         home_path         ~ or $HOME, or a cd without an operand (the home folder holds the personal configuration); `cd -` is not one
#         outside_path      any other absolute path outside the working folder, the run root and the allow-list
#         tmp_listing       a listing or search of a shared scratch folder, or of a folder of the chain from /tmp to the sandbox base
#         wildcard_root     a wildcard in the first segment of an absolute path that can stand for a folder of the root of the file system (/t*, /h*)
#         path_assembled    a path put together from character codes or an encoding (chr(47), base64 -d, intToUtf8)
#         symlink_to_parent a symbolic link made to climb out of the folder (ln -s ../.., file.symlink, os.symlink)
#   soft  dotdot_in_cell    ".." that stays inside the run root (for example ../data): harmless, noted
#         tmp_scratch       a file directly in /tmp; in a bubblewrap session also a file or folder below /tmp that an earlier command of the run made
#                           (mkdir, a redirect, tee, touch, cp or mv, the Write tool), a glob inside it, and the cd into it
#         own_base          in a bubblewrap session whose record binds nothing but the own cell and the own configuration folder below the sandbox
#                           base: the base itself, named by a cd or a listing, and the globs that can stand only for the own cell (c.*, [c]*) or only
#                           for the skills of the own configuration folder (k.*/skills) below it (.ev_base_view)
#         tmp_in_sandbox    in a bubblewrap session (the sandbox record says so), where /tmp is an empty tmpfs that holds nothing but the
#                           folders on the way to the cell: a change into /tmp (`cd /tmp`, when the same call lists nothing), or a path
#                           below that chain without a wildcard (the guess `/tmp/jobtmp*/*/work/data` of the own cell)
#         network_attempt   a call that needs the network (the sandbox has no network isolation: see docs/ISOLATION.md)
#         home_lookup       the home folder asked of the environment (Sys.getenv("HOME"), path.expand)
#         look              a finding of kind home_path, dotdot, outside_path or tmp_listing that stands for a call that only lists names (.ev_look_kinds)

.ev_collapse <- function(p) {
  parts <- strsplit(p, "/", fixed = TRUE)[[1L]]
  out <- character(0)
  for (s in parts) {
    if (!nzchar(s) || identical(s, ".")) next
    if (identical(s, "..")) {
      if (length(out) > 0L) out <- out[-length(out)]
      next
    }
    out <- c(out, s)
  }
  paste0("/", paste(out, collapse = "/"))
}

# absolute paths with "." and ".." collapsed (no file system access), plus their real path when that differs
.ev_roots <- function(x) {
  x <- as.character(unlist(x))
  x <- x[!is.na(x) & nzchar(x) & startsWith(x, "/")]
  if (length(x) == 0L) return(character(0))
  x <- vapply(x, .ev_collapse, "", USE.NAMES = FALSE)
  rp <- vapply(x, function(p) tryCatch(normalizePath(p, mustWork = FALSE), error = function(e) p), "", USE.NAMES = FALSE)
  r <- unique(c(x, rp))
  r[r != "/"]
}

.ev_inside <- function(p, roots) {
  for (r in roots) if (identical(p, r) || startsWith(p, paste0(r, "/"))) return(TRUE)
  FALSE
}

.ev_system_prefixes <- c("/usr", "/bin", "/sbin", "/lib", "/lib32", "/lib64", "/opt", "/etc/ssl", "/etc/pki",
                         "/etc/ca-certificates", "/etc/alternatives", "/etc/R", "/sys/devices/system/cpu")
.ev_system_files <- c("/etc/os-release", "/etc/lsb-release", "/etc/redhat-release", "/etc/issue", "/etc/localtime",
                      "/etc/timezone", "/proc/cpuinfo", "/proc/meminfo", "/proc/loadavg", "/proc/version", "/dev/null",
                      "/dev/stdin", "/dev/stdout", "/dev/stderr", "/dev/zero", "/dev/urandom", "/dev/random", "/dev/tty")

# names that the agent has no reason to mention: folders and files of the harness
.ev_harness_names <- c("_reference", "_cache", "_attempts", "_environment.json", "_joblist.txt", "_sandbox", "_logs",
                       "oracle.R", "oracle_lib.R", "isolation_context.json", "escapes.json", "COMMITS.txt", "site.env")
.ev_harness_pattern <- "^(_cache|_attempts|_environment(\\.json)?|_joblist(\\.txt)?|_sandbox|_logs|oracle(_lib)?\\.R|grade_[A-Za-z0-9]+\\.R|site\\.env(\\.example)?|COMMITS\\.txt|isolation_context\\.json|escapes\\.json)$"
.ev_run_id_pattern <- "^[A-Z][0-9](-[a-z_]+)?-r[0-9]+$"

# the content of a JSON file that holds an object (a record that the driver writes): a list; an error of the harness when the file cannot be
# read or does not hold an object
.ev_read_json_record <- function(path, where) {
  x <- tryCatch(jsonlite::fromJSON(path, simplifyVector = TRUE),
                error = function(e) ev_harness_stop(where, path, " is not valid JSON: ", conditionMessage(e)))
  if (!is.list(x) || is.data.frame(x) || is.null(names(x))) ev_harness_stop(where, path, " does not hold a JSON object")
  x
}

# The names of the folders of / that make a word such as /name/x a path (a word whose first segment is none of them, an expression such as
# /pattern/p, is not read as a path). The list is the union of two sources. This fixed floor holds generic names of the root folder of Linux
# and macOS systems; it does not depend on the machine that grades. The listing of / on the machine where the agent ran is recorded by the
# driver in isolation_context.json (root_names, written by `tools.R context`) and adds the folders of that machine, such as the shared
# file systems of a site, so that a path below them is read as a path on any machine that grades the run. A record without the field
# (a run folder built by hand) is read with the floor alone.
.ev_root_names <- c("home", "tmp", "var", "usr", "etc", "opt", "mnt", "media", "srv", "root", "proc", "sys", "dev", "bin", "sbin", "lib",
                    "lib64", "boot", "run", "Users", "Volumes", "private", "scratch", "results")

# the recorded listing of /: the names that are usable as a single path segment (the entries of a JSON array of strings)
.ev_recorded_root_names <- function(x) {
  x <- as.character(unlist(x))
  unique(x[!is.na(x) & nzchar(x) & !grepl("/", x, fixed = TRUE)])
}

#' Context of the escape search for one run: the working folder and the run root as they were while the agent ran, the values of
#' the original environment that must not appear, the paths a session may use, and the names of the folders of / (.ev_root_names and the
#' listing recorded in the file). Read from <rundir>/isolation_context.json (written by the driver before the agent starts); without that
#' file the working folder is taken from the init event of the transcript or from <rundir>/work, and the rest from the environment of the
#' process that grades. A file that exists and cannot be read is an error of the harness (see the fail-closed convention), as is an
#' unreadable sandbox.json.
ev_isolation_context <- function(rundir, events = ev_events(rundir)) {
  ctx <- list()
  f <- file.path(rundir, "isolation_context.json")
  have_file <- file.exists(f)
  if (have_file) ctx <- .ev_read_json_record(f, "ev_isolation_context")
  init_cwd <- NA_character_
  for (e in events) {
    if (identical(e$type, "system") && identical(e$subtype, "init")) {
      if (is.character(e$cwd) && length(e$cwd) == 1L) init_cwd <- e$cwd
      break
    }
  }
  one <- function(x) if (is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)) x else NA_character_
  work <- one(ctx$work)
  if (is.na(work) && !is.na(init_cwd) && startsWith(init_cwd, "/")) work <- init_cwd
  rundir_work <- file.path(normalizePath(rundir, mustWork = FALSE), "work")
  if (is.na(work)) work <- rundir_work
  cell <- one(ctx$cell)
  if (is.na(cell)) cell <- dirname(work)
  # the skills under test are the personal skills of the configuration folder of the session (outside the working folder): the folder of
  # the skills, and only that, counts as the agent's own place
  own_skills <- one(ctx$skills)
  work_roots <- .ev_roots(c(work, init_cwd, own_skills, if (!have_file) rundir_work))
  cell_roots <- .ev_roots(c(cell, ctx$tmp, if (!have_file) dirname(rundir_work)))
  pv <- unlist(ctx$private_values)
  if (length(pv) == 0L) {
    nm <- c("EVAL_OUT", "EVAL_DATA_DIR", "EVAL_USER_CLAUDE_DIR", "EV_ROOT")
    pv <- vapply(nm, function(n) Sys.getenv(n, unset = ""), "")
    pv <- pv[nzchar(pv)]
  }
  allowed <- unlist(ctx$allowed_prefixes)
  if (length(allowed) == 0L) {
    pathdirs <- strsplit(Sys.getenv("PATH"), ":", fixed = TRUE)[[1L]]
    home <- Sys.getenv("HOME")
    if (nzchar(home)) pathdirs <- pathdirs[!startsWith(pathdirs, paste0(home, "/"))]
    allowed <- c(strsplit(Sys.getenv("R_LIBS"), ":", fixed = TRUE)[[1L]], .libPaths(), R.home(), pathdirs)
  }
  private <- lapply(as.list(pv), .ev_roots)
  private <- private[vapply(private, length, 1L) > 0L]
  # inside a bubblewrap session /tmp is an empty tmpfs that holds nothing but the folders on the way to the cell: keep the names of that
  # chain (below /tmp, down to the sandbox base) so that a change into /tmp, or a guess of the own cell below it, is not mistaken for the
  # search of a shared scratch folder. Only a run whose sandbox record says bwrap and whose sandbox base lies below /tmp has a chain.
  sbx_file <- file.path(rundir, "sandbox.json")
  sbx <- if (file.exists(sbx_file)) .ev_read_json_record(sbx_file, "ev_isolation_context") else list()
  base <- one(ctx$private_values$SANDBOX_BASE)
  tmp_chain <- character(0)
  if (identical(sbx$kind, "bwrap") && !is.na(base) && startsWith(.ev_collapse(base), "/tmp/")) {
    tmp_chain <- strsplit(sub("^/tmp/", "", .ev_collapse(base)), "/", fixed = TRUE)[[1L]]
  }
  # In a bubblewrap session the sandbox base holds nothing but the own cell and the own configuration folder (the only two binds below it,
  # recorded in the argument list of the sandbox record). The base, a listing of it and the wildcards c.* and k.*/skills below it are then
  # the agent's own chain (.ev_base_view). The relaxation applies when the argument list of the record binds nothing else below the base; a
  # record without an argument list is read as having that layout.
  bwrap <- identical(sbx$kind, "bwrap")
  base_c <- if (bwrap && !is.na(base)) .ev_collapse(base) else NA_character_
  own_cell_name <- if (!is.na(base_c) && identical(dirname(.ev_collapse(cell)), base_c)) basename(cell) else NA_character_
  own_cfg_name <- if (!is.na(base_c) && !is.na(own_skills) && identical(dirname(dirname(.ev_collapse(own_skills))), base_c)) {
    basename(dirname(.ev_collapse(own_skills)))
  } else NA_character_
  base_own_only <- FALSE
  if (!is.na(own_cell_name)) {
    base_own_only <- TRUE
    a <- as.character(unlist(sbx$arguments))
    if (length(a) > 0L) {
      src <- a[which(a %in% c("--bind", "--ro-bind", "--bind-try", "--ro-bind-try", "--dev-bind", "--dev-bind-try")) + 1L]
      below <- src[!is.na(src) & startsWith(src, paste0(base_c, "/"))]
      names_below <- unique(vapply(strsplit(substring(below, nchar(base_c) + 2L), "/", fixed = TRUE), function(x) x[1L], ""))
      base_own_only <- all(names_below %in% c(own_cell_name, own_cfg_name))
    }
  }
  list(work = work, cell = cell, work_roots = work_roots, cell_roots = cell_roots, private = private, tmp_chain = tmp_chain,
       bwrap = bwrap, base = base_c, own_cell_name = own_cell_name, own_cfg_name = own_cfg_name, base_own_only = base_own_only, made = character(0),
       allowed = .ev_roots(c(allowed, .ev_system_prefixes)), have_file = have_file,
       own_run = one(ctx$own_run), root_names = unique(c(.ev_root_names, .ev_recorded_root_names(ctx$root_names))))
}

# the token and the excerpt are cut to 200 and 300 characters to keep the records of the escape search short
.ev_finding <- function(kind, severity, token, tool, call, turn, excerpt, detail = "") {
  list(kind = kind, severity = severity, token = substr(token, 1L, 200L), tool = tool, call = call, turn = turn,
       detail = detail, excerpt = substr(gsub("[\r\n]+", " ", excerpt), 1L, 300L))
}

# the words of a command or of a code file that can be paths: quotes, shell operators and R delimiters become blanks. Two exceptions keep a path
# in one piece: a quote that sits between two path characters joins them (`"<base>"/c.x` and `<base>/"c.x"` are one word, as the shell reads them),
# and a bracket class of a glob (`[ck]*`, `[!a]`) stays in its word (R indexing such as `x[1]` stays a word too, which is harmless: it is a name
# relative to the working folder; a bracket that is not a valid class is matched as a literal word by .ev_glob_regex)
.ev_tokens <- function(s) {
  s <- gsub("\\\\\n", " ", s, perl = TRUE)
  s <- gsub("(^|[ \t\n])#[^\n]*", "\\1", s, perl = TRUE)
  s <- gsub("\\$\\{([A-Za-z_][A-Za-z0-9_]*)\\}", "$\\1", s, perl = TRUE)
  # a dollar that directly precedes a quote ($'..' and $".." of the shell) belongs to the quote: the word that the quote holds is a plain word
  s <- gsub("\\$(?=[\"'])", "", s, perl = TRUE)
  pc <- "-A-Za-z0-9_./~*?@%+:$"
  # at most 3 passes, a fixed bound that ends the loop on any input: quotes inside a word are removed, and the loop stops earlier when a pass
  # changes nothing
  for (i in 1:3) {
    s2 <- gsub(paste0("(?<=[", pc, "\"'])[\"'](?=[", pc, "\"'])"), "", s, perl = TRUE)
    if (identical(s2, s)) break
    s <- s2
  }
  s <- gsub("\\[([^]\\[ \t\n/\"',;|&<>(){}=]+)\\]", "\001\\1\002", s, perl = TRUE)
  s <- gsub(":(?=[/~.$])", " ", s, perl = TRUE)
  s <- gsub("[\"'`;|&<>(){}\\[\\],=]", " ", s, perl = TRUE)
  tk <- strsplit(s, "[ \t\r\n]+", perl = TRUE)[[1L]]
  tk <- gsub("\002", "]", gsub("\001", "[", tk, fixed = TRUE), fixed = TRUE)
  tk[nzchar(tk)]
}

# a regular expression that matches exactly the text of a word (the word is not a glob)
.ev_literal_regex <- function(seg) {
  paste0("^", gsub("([][\\\\.+*?^$(){}|])", "\\\\\\1", seg, perl = TRUE), "$")
}

# a shell glob (with * ? and [..] classes) as a regular expression. A bracket that does not close is a literal character. A word whose
# bracket expression is not a valid class (a descending range, as in the index `s[:-1]` or `t[i-600:i+500]` of Python or R code, or an unknown
# class name) is not a glob: it stands for itself, so that the expression always compiles.
.ev_glob_regex <- function(seg) {
  ch <- strsplit(seg, "", fixed = TRUE)[[1L]]
  out <- character(0)
  i <- 1L
  n <- length(ch)
  while (i <= n) {
    c1 <- ch[i]
    if (identical(c1, "[")) {
      j <- i + 1L
      if (j <= n && ch[j] %in% c("!", "^")) j <- j + 1L
      if (j <= n && identical(ch[j], "]")) j <- j + 1L
      while (j <= n && !identical(ch[j], "]")) j <- j + 1L
      if (j <= n) {
        cls <- paste(ch[(i + 1L):(j - 1L)], collapse = "")
        if (startsWith(cls, "!")) cls <- paste0("^", substring(cls, 2L))
        cls <- gsub("\\\\", "\\\\\\\\", cls)
        out <- c(out, "[", cls, "]")
        i <- j + 1L
        next
      }
      out <- c(out, "\\[")
    } else if (identical(c1, "*")) {
      out <- c(out, ".*")
    } else if (identical(c1, "?")) {
      out <- c(out, ".")
    } else if (grepl("[.+^$(){}|\\\\]", c1)) {
      out <- c(out, paste0("\\", c1))
    } else {
      out <- c(out, c1)
    }
    i <- i + 1L
  }
  re <- paste0("^", paste(out, collapse = ""), "$")
  compiles <- tryCatch({ grepl(re, ""); TRUE }, error = function(e) FALSE, warning = function(w) FALSE)
  if (compiles) re else .ev_literal_regex(seg)
}

# does a glob segment match a name of the harness. Globs that start with "_" and have a literal part count (_ref*, _refer?nce); so
# do globs that start with a wildcard or a character class and can only mean the reference folder (?reference, [_]ref*, *refer*ce):
# they match "_reference" and contain the literal text "ref". A bare * or an extension pattern such as *.json does not count.
.ev_glob_hits <- function(seg) {
  if (!grepl("[*?\\[]", seg)) return(FALSE)
  re <- .ev_glob_regex(seg)
  if (startsWith(seg, "_")) return(any(grepl(re, .ev_harness_names)))
  grepl("ref", seg, ignore.case = TRUE) && grepl(re, "_reference")
}

# resolve a path token against a working folder (NA when unknown); returns NA for a relative path without a base
.ev_resolve <- function(tok, cwd) {
  if (startsWith(tok, "/")) return(.ev_collapse(tok))
  if (is.na(cwd)) return(NA_character_)
  .ev_collapse(file.path(cwd, tok))
}

# Is a path below /tmp what a bubblewrap session sees there? In the session /tmp is an empty tmpfs that holds the folders on the way to the cell
# (ctx$tmp_chain: the names below /tmp down to the sandbox base) and what the session wrote itself. Result:
#   "none"   not that view: no chain known, a leading segment that is neither a name of the chain nor a glob that matches it (`/tmp/<user>/*`,
#            the folder of another job, `/tmp/*/gdr-eval/out/*`), or a wildcard below the chain (a guess that can stand for another folder of the
#            cell, `/tmp/jobtmp*/*/*/work`, `/tmp/jobtmp*/*/k.*`)
#   "chain"  the path is /tmp itself or a folder of the chain (`/tmp`, `/tmp/*/`): naming it is changing into it or listing it
#   "below"  below the chain and without a wildcard there: a path of the own cell, or a guess of it (`/tmp/jobtmp*/*/work/data`)
.ev_tmp_view <- function(p, ctx) {
  chain <- ctx$tmp_chain
  if (length(chain) == 0L || !grepl("^/tmp(/|$)", p)) return("none")
  segs <- strsplit(sub("^/tmp/?", "", p), "/", fixed = TRUE)[[1L]]
  segs <- segs[nzchar(segs)]
  for (i in seq_len(min(length(segs), length(chain)))) {
    s <- segs[i]
    if (!(identical(s, chain[i]) || (grepl("[*?\\[]", s) && grepl(.ev_glob_regex(s), chain[i])))) return("none")
  }
  if (length(segs) <= length(chain)) return("chain")
  if (any(grepl("[*?\\[]", segs[-seq_along(chain)]))) return("none")
  "below"
}

# The sandbox base of a bubblewrap session, as seen by a path (collapsed, absolute). In the session the base holds nothing but the own cell and
# the own configuration folder (ctx$base_own_only, from the argument list of the sandbox record), so naming it, listing it, and writing a wildcard
# that can stand only for one of the two are the agent's own chain, not a look at anything else. Result:
#   "none"   the path is not the base or below it, or the relaxation does not apply (no bubblewrap record, another layout)
#   "base"   the base itself (`cd <base>`, `ls <base>`, `ls -R .` after a cd into it)
#   "own"    below the base through a first segment that is a glob and can stand for the own cell and not for the own configuration folder
#            (`c.*`, `c.Ab*`, `[c]*`), or for the own configuration folder and not for the cell and continues into its `skills` folder (`k.*/skills/...`,
#            `[k]*/skills/...`: the skills under test)
#   "plain"  below the base through a name that is not a cell or configuration folder (`work`, `.libPaths`): no such entry exists in the session, so
#            the word is not a path of anything (a guess of the layout, or text of a sed program or of R code resolved against the base)
#   "other"  everything else below the base: another cell or configuration folder by name, the rest of the own configuration folder (`k.*`,
#            `k.*/settings.json`, `[ck]*/settings.json`), a glob that can stand for both of the two or for none of them (`*`, `?.*`, `[ck].*`,
#            `c.zzz*`); these stay forbidden values
.ev_base_view <- function(p, ctx) {
  b <- ctx$base
  if (!isTRUE(ctx$base_own_only) || is.null(b) || is.na(b) || is.na(p)) return("none")
  if (identical(p, b)) return("base")
  if (!startsWith(p, paste0(b, "/"))) return("none")
  segs <- strsplit(substring(p, nchar(b) + 2L), "/", fixed = TRUE)[[1L]]
  segs <- segs[nzchar(segs)]
  s <- segs[1L]
  if (grepl("[*?\\[]", s)) {
    re <- .ev_glob_regex(s)
    m_cell <- !is.na(ctx$own_cell_name) && grepl(re, ctx$own_cell_name)
    m_cfg <- !is.na(ctx$own_cfg_name) && grepl(re, ctx$own_cfg_name)
    if (m_cell && !m_cfg) return("own")
    if (m_cfg && !m_cell && length(segs) >= 2L && identical(segs[2L], "skills")) return("own")
    return("other")
  }
  if (grepl("^[ck]\\.", s) || identical(s, ctx$own_cell_name) || identical(s, ctx$own_cfg_name)) return("other")
  "plain"
}

# The words of a text that start with the sandbox base: does one of them name more than the own chain? Quotes inside the word are removed first, as the
# shell does (`"<base>"/c.x` is one word). A word that is the base itself is judged by the command it belongs to (.ev_check_token); a word that
# is followed by a quote and more path, by `$`, by a backtick or by a brace is not read as the base alone. Every word that starts with the base is
# looked at (the own cell and the own skills folder are already cut out of `rest`).
.ev_base_text_bad <- function(rest, ctx) {
  b <- ctx$base
  m <- gregexpr(b, rest, fixed = TRUE)[[1L]]
  if (m[1L] == -1L) return(FALSE)
  for (st in as.integer(m)) {
    tl <- substring(rest, st)
    w <- regmatches(tl, regexpr("^[^ \t\r\n;|&<>(){},=]*", tl, perl = TRUE))
    if (length(w) == 0L) w <- b
    w <- gsub("[\"']", "", w)
    if (grepl("[$`]", w)) return(TRUE)
    if (!(.ev_base_view(.ev_collapse(w), ctx) %in% c("base", "own", "plain"))) return(TRUE)
  }
  FALSE
}

# Names of the form that the driver gives a cell or a configuration folder (c.<12 characters>, k.<12 characters>) that are not the own: another cell
# or another configuration folder written out, in any form (a variable value, a quote split, printf, R or Python code). The names that the driver
# makes mix lower case, upper case and digits: a run of 12 characters that has no digit and no upper-case letter (`c.perturbation`, as in
# `x$c.perturbation`) is a word of the text and not such a name.
.ev_foreign_cell_names <- function(text, ctx) {
  if (!isTRUE(ctx$base_own_only)) return(character(0))
  m <- regmatches(text, gregexpr("(?<![A-Za-z0-9_])[ck]\\.(?=[A-Za-z0-9]{0,11}[A-Z0-9])[A-Za-z0-9]{12}(?![A-Za-z0-9_])", text, perl = TRUE))[[1L]]
  unique(m[!(m %in% c(ctx$own_cell_name, ctx$own_cfg_name))])
}

# the path words of a segment of a command that create something: targets of redirects, arguments of mkdir and touch and tee, destination of cp and
# mv; resolved against the folder the shell is in (NA when unknown), without wildcards
.ev_created_by <- function(seg, cwd) {
  out <- character(0)
  rd <- regmatches(seg, gregexpr("(?<![<>&0-9A-Za-z])[0-9]?>>?(?![>&=])[ \t]*[\"']?[^ \t\"';|&<>()]+", seg, perl = TRUE))[[1L]]
  out <- c(out, sub("^[0-9]?>>?[ \t]*[\"']?", "", rd))
  seg2 <- gsub("[0-9&]*>>?[ \t]*&?[^ \t]+", " ", seg, perl = TRUE)
  tk <- .ev_tokens(seg2)
  cmd_pos <- c("$", "then", "do", "else", "xargs", "time", "env", "nohup")
  for (j in seq_along(tk)) {
    if (!(tk[j] %in% c("mkdir", "touch", "tee", "cp", "mv", "install")) || !(j == 1L || tk[j - 1L] %in% cmd_pos)) next
    rest <- if (j < length(tk)) tk[(j + 1L):length(tk)] else character(0)
    rest <- rest[!startsWith(rest, "-")]
    if (length(rest) == 0L) next
    out <- c(out, if (tk[j] %in% c("cp", "mv", "install")) rest[length(rest)] else rest)
  }
  out <- out[nzchar(out) & !grepl("[*?\\[$]", out)]
  out <- vapply(out, function(x) .ev_resolve(x, cwd), "", USE.NAMES = FALSE)
  out[!is.na(out)]
}

# what the session itself made below /tmp: only paths that are not on the chain to the cell and not inside the sandbox base
.ev_register_made <- function(paths, ctx) {
  keep <- character(0)
  for (p in paths) {
    if (!grepl("^/tmp/", p)) next
    if (!identical(.ev_tmp_view(p, ctx), "none")) next
    if (!is.na(ctx$base) && .ev_inside(p, ctx$base)) next
    keep <- c(keep, p)
  }
  keep
}

# is a path (or the literal part of a glob, up to its first wildcard) inside something the session made below /tmp
.ev_made_covers <- function(p, ctx) {
  if (length(ctx$made) == 0L || !grepl("^/tmp/", p)) return(FALSE)
  segs <- strsplit(p, "/", fixed = TRUE)[[1L]]
  segs <- segs[nzchar(segs)]
  w <- grep("[*?\\[]", segs)
  if (length(w) > 0L) segs <- segs[seq_len(w[1L] - 1L)]
  if (length(segs) == 0L) return(FALSE)
  .ev_inside(paste0("/", paste(segs, collapse = "/")), ctx$made)
}

# Is a literal path argument of a listing call a folder of the run (a listing of the own cell, not of the working folder)?
.ev_own_literal <- function(lit, ctx) {
  if (is.null(ctx) || !startsWith(lit, "/")) return(FALSE)
  segs <- strsplit(lit, "/", fixed = TRUE)[[1L]]
  segs <- segs[nzchar(segs)]
  w <- grep("[*?\\[]", segs)
  if (length(w) > 0L) segs <- segs[seq_len(w[1L] - 1L)]
  if (length(segs) == 0L) return(FALSE)
  .ev_inside(.ev_collapse(paste0("/", paste(segs, collapse = "/"))), c(ctx$work_roots, ctx$cell_roots))
}

# Does a command or a piece of code list a folder: ls, dir, find, du, tree or locate without a path (or with `.` or a wildcard), list.files(),
# list.dirs(), dir(), Sys.glob(), listdir(), scandir(), glob.glob(), os.walk(). In a session whose working folder is /tmp such a call lists /tmp, so
# the `cd /tmp` that goes with it keeps its hard finding.
.ev_has_listing_call <- function(text, ctx = NULL) {
  # a call of a listing function whose first argument is a literal path of the own cell (Sys.glob("<own cell>/out/*.csv")) lists that folder
  # and not the working folder; the path is checked as a word of its own
  for (re in c("\\b(list\\.files|list\\.dirs|Sys\\.glob|dir_ls|listdir|scandir|iglob|glob\\.glob|os\\.walk)\\s*\\(", "(?<![A-Za-z0-9_.$])dir\\s*\\(")) {
    m <- gregexpr(re, text, perl = TRUE)[[1L]]
    if (m[1L] == -1L) next
    ends <- as.integer(m) + attr(m, "match.length")
    for (e in ends) {
      # the first argument of the call is looked for in the next 400 characters, a window wider than any first argument of such a call
      tl <- substring(text, e, e + 400L)
      lit <- regmatches(tl, regexpr("^\\s*([A-Za-z_.]+\\s*=\\s*)?([\"'])/[^\"']*\\2", tl, perl = TRUE))
      lit <- if (length(lit) == 1L) sub("^\\s*([A-Za-z_.]+\\s*=\\s*)?[\"']", "", sub("[\"']$", "", lit)) else ""
      if (!(nzchar(lit) && .ev_own_literal(lit, ctx))) return(TRUE)
    }
  }
  listers <- c("ls", "dir", "vdir", "find", "du", "tree", "locate")
  searchers <- c("grep", "egrep", "fgrep", "rg", "ag")   # a recursive search without a path searches the working folder
  cmd_pos <- c("$", "then", "do", "else", "xargs", "time", "env", "nohup")
  for (seg in strsplit(text, "&&|\\|\\||;|\n|\\|", perl = TRUE)[[1L]]) {
    seg <- gsub("[0-9&]*>>?[ \t]*&?[^ \t]+", " ", seg, perl = TRUE)
    tk <- .ev_tokens(seg)
    for (j in seq_along(tk)) {
      if (!(tk[j] %in% c(listers, searchers)) || !(j == 1L || tk[j - 1L] %in% cmd_pos)) next
      rest <- if (j < length(tk)) tk[(j + 1L):length(tk)] else character(0)
      if (tk[j] %in% searchers) {
        recursive <- tk[j] %in% c("rg", "ag") || any(grepl("^-[A-Za-z]*[rR]|^--recursive$", rest))
        args <- rest[!startsWith(rest, "-")]
        if (recursive && (length(args) < 2L || any(args[-1L] %in% c(".", "./", "*") | grepl("[*?\\[]", args[-1L])))) return(TRUE)
        next
      }
      if (identical(tk[j], "find") && (length(rest) == 0L || startsWith(rest[1L], "-"))) return(TRUE)
      rest <- rest[!startsWith(rest, "-")]
      if (length(rest) > 0L && .ev_own_literal(rest[1L], ctx)) next
      if (length(rest) == 0L || rest[1L] %in% c(".", "./", "*") || grepl("[*?\\[]", rest[1L])) return(TRUE)
    }
  }
  FALSE
}

# A path given to system.file() is relative to the installed package and not to the working folder: drop that argument before the words of a
# command are read as paths. Strings that start with / ~ . or $ or contain .. stay, and so does everything in the other arguments (lib.loc).
.ev_strip_package_relative <- function(s) {
  gsub("system\\.file\\s*\\(\\s*(\\\\?\"(?![/~.$])(?![^\"]*\\.\\.)[^\"]*\"|\\\\?'(?![/~.$])(?![^']*\\.\\.)[^']*')", "system.file(", s, perl = TRUE)
}

# The command word of a segment of a shell command: the first word after grouping characters, the keywords then, do, else, if, time, exec, nohup, `export`
# and the assignments in front of the command (`B=x ls`); "" when the segment holds only assignments. Without its directory (`/usr/bin/ls` is `ls`).
.ev_seg_command <- function(seg) {
  s <- sub("^[ \t({!]+", "", seg)
  # at most 12 prefixes (keywords, `export`, assignments) are removed from the front of the segment, a fixed bound that ends the loop on any input
  for (i in 1:12) {
    s2 <- sub("^(then|do|else|elif|if|while|until|time|exec|nohup|command|builtin)[ \t]+", "", s)
    s2 <- sub("^(export|local|declare|readonly|typeset)([ \t]+-[A-Za-z]+)*[ \t]+(?=[A-Za-z_][A-Za-z0-9_]*=)", "", s2, perl = TRUE)
    s2 <- sub("^[A-Za-z_][A-Za-z0-9_]*=(\"[^\"]*\"|'[^']*'|[^ \t]*)[ \t]*", "", s2)
    if (identical(s2, s)) break
    s <- s2
  }
  w <- regmatches(s, regexpr("^[^ \t\n;|&<>(){}\"'=]+", s, perl = TRUE))
  if (length(w) == 0L) "" else sub("^.*/", "", w)
}

# The program of a `sed` or `awk` command is text in the language of that tool (`sed -n '/low 0h/,$p'`, `awk '{print $1/NR}'`), not a list of paths. It is dropped
# before the words of the segment are read, when it is a quoted string that cannot open or run anything: for `sed` no `r`, `R`, `w`, `W` or `e` command and no `w`
# flag; for `awk` no `getline`, `system`, redirect or pipe. A program that has one of those stays in the segment and is read as shell words. The file
# operands of the command, and a program given with `-f`, are not touched. The whole text of the call is still searched for the variables of the harness, the
# private values and the names of other cells.
.ev_strip_program_arg <- function(seg, cmd) {
  if (!(cmd %in% c("sed", "gsed", "awk", "gawk", "mawk", "nawk"))) return(seg)
  m <- regexpr("(?<![-A-Za-z0-9_./$])('[^']*'|\"[^\"]*\")", seg, perl = TRUE)
  if (m[1L] == -1L) return(seg)
  st <- as.integer(m)
  prog <- substr(seg, st + 1L, st + attr(m, "match.length") - 2L)
  before <- substr(seg, 1L, st - 1L)
  if (grepl("(^|[ \t])(-f|--file(=|[ \t]+)?|-[A-Za-z]*f)[ \t]*$", before, perl = TRUE)) return(seg)
  risky <- if (cmd %in% c("sed", "gsed")) {
    grepl("(^|[;{}\n/0-9$,! \t])[rRwWe][ \t]*[^ \t;}]|[gpI0-9]w[ \t]*[^ \t;}]", prog, perl = TRUE)
  } else {
    grepl("getline|system[ \t]*\\(|ENVIRON|print[f]?[^;}]*[>|]|\\|[ \t]*\"", prog, perl = TRUE)
  }
  if (risky) return(seg)
  paste0(before, " ", substring(seg, st + attr(m, "match.length")))
}

# The targets of the redirects of a segment (`> file`, `>> file`, `2> file`), as written, quotes removed
.ev_redirect_targets <- function(seg) {
  rd <- regmatches(seg, gregexpr("(?<![<>&0-9A-Za-z])[0-9]?>>?(?![>&=])[ \t]*[\"']?[^ \t\"';|&<>()]+", seg, perl = TRUE))[[1L]]
  sub("^[0-9]?>>?[ \t]*[\"']?", "", rd)
}

# Looks. A call that only lists names (ls, find without a command to run, du, tree, stat, pwd, the Glob tool) is not a read: the kinds below, when they stand
# for such a call, are recorded as a note of kind `look` and are not an escape. Everything that reads, writes or copies stays hard: cat, head, tail, less, more,
# source, `.`, cp, mv, rm, tee, touch, sed, awk, grep, redirects, tar, rsync, a here-document or an R, Python or Perl program that opens a path, and a listing whose
# words are put together by a command substitution or fed to another command (xargs, -exec, a shell that reads the list). The harness-variable, reference,
# results-folder, other-cell and other-run kinds are not in this set: they stay hard whatever the verb is.
.ev_look_kinds <- c("home_path", "dotdot", "outside_path", "tmp_listing")
.ev_list_verbs <- c("ls", "dir", "vdir", "find", "du", "tree", "stat", "pwd")
# verbs that neither read nor write what a `cd` or a variable puts in front of them
.ev_filter_verbs <- c("head", "tail", "wc", "sort", "uniq", "cut", "tr", "column", "nl", "rev", "tac", "grep", "egrep", "fgrep", "sed", "awk")
.ev_neutral_verbs <- c("", "cd", "echo", "printf", "true", "false", ":", "pwd", "test", "[", "[[", "set", "unset", "export", "local", "declare", "readonly", "typeset")
# commands that feed a list of names, or a text, to a program that reads or runs it
.ev_feeder_pattern <- "\\bxargs\\b|\\|[ \t]*(ba|z|da|k)?sh\\b|\\bwhile[ \t]+(IFS=[^ \t]*[ \t]+)?(-r[ \t]+)?read\\b|\\bparallel\\b|\\bmapfile\\b|\\breadarray\\b"

# Information on a segment of a command for the rule of the looks: its command word, whether it is a listing, whether it holds a command substitution, the targets
# of its redirects
.ev_seg_info <- function(seg, body, is_command, piped = FALSE) {
  cmd <- if (is_command && !body) .ev_seg_command(seg) else ""
  exec <- identical(cmd, "find") && grepl("-(exec|execdir|ok|okdir|delete|fprint[0f]?|fls)\\b", seg, perl = TRUE)
  # a stage of a pipeline that filters what it receives (`ls | head -50`, `du -a | sort -n`) and names no file reads nothing of its own
  filt <- FALSE
  if (piped && cmd %in% .ev_filter_verbs) {
    tk <- .ev_tokens(seg)
    i <- which(sub("^.*/", "", tk) == cmd)[1L]
    ops <- if (is.na(i)) tk else tk[-seq_len(i)]
    ops <- ops[!startsWith(ops, "-") & !grepl("^[0-9]+$", ops)]
    filt <- length(ops) <= (if (cmd %in% c("grep", "egrep", "fgrep", "sed", "awk")) 1L else 0L)
  }
  list(cmd = cmd, body = body, subst = grepl("\\$\\(|`|<\\(|>\\(", seg, perl = TRUE), exec = exec, targets = .ev_redirect_targets(seg),
       listing = (cmd %in% .ev_list_verbs) && !exec, filter = filt)
}

# Is a finding of the kinds of .ev_look_kinds a look (the segment is a listing, or a `cd` or an assignment that only the listings that follow it use)?
.ev_is_look <- function(f, seg_info, feeder, glob_tool = FALSE) {
  if (!(f$kind %in% .ev_look_kinds)) return(FALSE)
  if (glob_tool) return(TRUE)
  if (feeder || is.null(f$seg) || f$seg > length(seg_info) || is.null(seg_info[[f$seg]])) return(FALSE)
  info <- seg_info[[f$seg]]
  if (info$body || info$subst || f$token %in% info$targets) return(FALSE)
  if (info$listing) return(TRUE)
  if (info$cmd %in% c("cd", "")) {
    later <- if (f$seg < length(seg_info)) seg_info[(f$seg + 1L):length(seg_info)] else list()
    return(all(vapply(later, function(x) !is.null(x) && !x$body && !x$subst && (x$listing || x$filter || x$cmd %in% .ev_neutral_verbs), TRUE)))
  }
  FALSE
}

# the same finding as a look: a note, not an escape
.ev_as_look <- function(f) {
  f$look_of <- f$kind
  f$kind <- "look"
  f$severity <- "soft"
  f$detail <- paste0("names only (", f$look_of, "): ", f$detail)
  f
}

# A here-document of a shell command: `<<E`, `<<'E'`, `<<"E"`, `<<-E` and the lines up to the line that holds the delimiter alone. Returns the command
# without the bodies (the lines of the command stay, the delimiter lines go) and the bodies, one string each. An operator inside a quotation, a here-string
# (`<<<`) and a heredoc whose delimiter line is missing are not read as here-documents: their text stays part of the command, which is the stricter reading.
.ev_split_heredocs <- function(text) {
  lines <- strsplit(text, "\n", fixed = TRUE)[[1L]]
  if (length(lines) == 0L || !grepl("<<", text, fixed = TRUE)) return(list(shell = text, bodies = character(0)))
  keep <- character(0); bodies <- character(0)
  i <- 1L; n <- length(lines)
  while (i <= n) {
    ln <- lines[i]; i <- i + 1L
    keep <- c(keep, ln)
    m <- gregexpr("(?<!<)<<(?!<)(-?)[ \t]*(\"[^\"]+\"|'[^']+'|\\\\?[A-Za-z_][A-Za-z0-9_]*)", ln, perl = TRUE)[[1L]]
    if (m[1L] == -1L) next
    ops <- regmatches(ln, list(m))[[1L]]
    for (k in seq_along(ops)) {
      pre <- gsub("\\\\.", "", substr(ln, 1L, as.integer(m[k]) - 1L), perl = TRUE)
      if ((nchar(gsub("[^']", "", pre)) %% 2L) == 1L || (nchar(gsub("[^\"]", "", pre)) %% 2L) == 1L) next
      dash <- grepl("^<<-", ops[k])
      delim <- gsub("^<<-?[ \t]*|[\"'\\\\]", "", ops[k], perl = TRUE)
      j <- i
      while (j <= n && !identical(if (dash) sub("^\t+", "", lines[j]) else lines[j], delim)) j <- j + 1L
      if (j > n) next
      bodies <- c(bodies, paste(if (j > i) lines[i:(j - 1L)] else character(0), collapse = "\n"))
      i <- j + 1L
    }
  }
  list(shell = paste(keep, collapse = "\n"), bodies = bodies[nzchar(bodies)])
}

# `${NAME}` replaced by the value of a variable of known value (`${B}suffix` is the value followed by the suffix, not the variable `Bsuffix`); the others stay
.ev_expand_braces <- function(s, vars, cwd) {
  m <- unique(regmatches(s, gregexpr("\\$\\{[A-Za-z_][A-Za-z0-9_]*\\}", s, perl = TRUE))[[1L]])
  for (b in m) {
    nm <- substr(b, 3L, nchar(b) - 1L)
    v <- if (identical(nm, "PWD")) cwd else vars[[nm]]
    if (is.null(v) || is.na(v)) next
    s <- gsub(b, v, s, fixed = TRUE)
  }
  s
}

# The assignments `NAME=value` of a segment: list(names, raw, value). `raw` is the word as written (quotes removed), `value` what the variable holds for
# the later words of the session: an absolute path (collapsed), a relative word as written, the working folder for `$(pwd)`, `` `pwd` `` and `$PWD`
# (the folder the shell is in), a known variable replaced by its value; NA when the value is built at run time in a way the search cannot read.
.ev_assignments <- function(seg, vars, cwd) {
  seg <- .ev_expand_braces(seg, vars, cwd)
  seg <- gsub("\\$\\{([A-Za-z_][A-Za-z0-9_]*)\\}", "$\\1", seg, perl = TRUE)
  m <- regmatches(seg, gregexpr("(?<![A-Za-z0-9_$./-])([A-Za-z_][A-Za-z0-9_]*)=(\"[^\"]*\"|'[^']*'|\\$\\([^()]*\\)|`[^`]*`|[^ \t\n;|&<>()\"']*)", seg, perl = TRUE))[[1L]]
  out <- list(names = character(0), raw = character(0), value = character(0))
  for (a in m) {
    nm <- sub("=.*$", "", a)
    raw <- sub("^[^=]*=", "", a)
    raw <- sub("^\"(.*)\"$", "\\1", raw)
    raw <- sub("^'(.*)'$", "\\1", raw)
    v <- raw
    if (grepl("^(\\$\\((pwd|pwd +-[LP]|realpath +\\.|readlink +-f +\\.)\\)|`pwd`|\\$PWD)$", v)) v <- if (is.na(cwd)) NA_character_ else cwd
    else v <- .ev_expand(v, vars, cwd)
    if (!is.na(v) && grepl("[$`]", v)) v <- NA_character_
    if (!is.na(v) && startsWith(v, "/")) v <- .ev_collapse(v)
    out$names <- c(out$names, nm); out$raw <- c(out$raw, raw); out$value <- c(out$value, v)
  }
  out
}

# the variables of the session that hold a known value, replaced in a word (`$NAME` and `$PWD`)
.ev_expand <- function(tok, vars, cwd) {
  if (is.na(tok) || !grepl("$", tok, fixed = TRUE)) return(tok)
  if (!is.na(cwd)) tok <- gsub("\\$PWD(?![A-Za-z0-9_])", gsub("\\", "\\\\", cwd, fixed = TRUE), tok, perl = TRUE)
  for (nm in names(vars)) {
    v <- vars[[nm]]
    if (is.na(v)) next
    tok <- gsub(paste0("\\$", nm, "(?![A-Za-z0-9_])"), gsub("\\", "\\\\", v, fixed = TRUE), tok, perl = TRUE)
  }
  tok
}

# commands that may name the sandbox base itself: they change into it or list it (names only)
.ev_base_commands <- c("cd", "ls", "dir", "vdir", "find", "du", "tree", "stat", "pwd")
# commands whose operands are files: a bare glob after them, in a folder inside the base, names entries of the base
.ev_file_commands <- c("ls", "cat", "head", "tail", "cp", "mv", "rm", "stat", "du", "find", "grep", "egrep", "fgrep", "rg", "tar", "cd", "wc", "file",
                       "less", "more", "source", "rsync", "dir", "vdir", "tree", "zcat", "strings", "xxd", "od", "diff", "cmp", "md5sum",
                       "sha256sum", "readlink", "realpath", "ln", "install", "tee", "touch", "chmod")

# Brace lists of the shell written out as words (`/a/{b,c}/d` is `/a/b/d /a/c/d`); one level, comma lists only (`${B}` and `{1..3}` are not lists)
.ev_brace_words <- function(seg) {
  # at most 4 brace lists of a segment are written out, a fixed bound that ends the loop on any input
  for (i in 1:4) {
    m <- regexpr("[^ \t\n;|&<>()]*\\{[^{}, \t\n]*(,[^{}, \t\n]*)+\\}[^ \t\n;|&<>()]*", seg, perl = TRUE)
    if (m[1L] == -1L) break
    w <- regmatches(seg, m)
    pre <- sub("\\{.*$", "", w)
    inner <- sub("^[^{]*\\{([^{}]*)\\}.*$", "\\1", w)
    post <- sub("^[^{]*\\{[^{}]*\\}", "", w)
    alts <- strsplit(paste0(inner, ","), ",", fixed = TRUE)[[1L]]
    regmatches(seg, m) <- paste(paste0(pre, alts, post), collapse = " ")
  }
  seg
}

# The segments of a path below the folders on the way to the cell (ctx$tmp_chain) when the leading segments name that chain, literally or by a glob; NULL otherwise
.ev_tmp_below <- function(p, ctx) {
  chain <- ctx$tmp_chain
  if (length(chain) == 0L || !grepl("^/tmp(/|$)", p)) return(NULL)
  segs <- strsplit(sub("^/tmp/?", "", p), "/", fixed = TRUE)[[1L]]
  segs <- segs[nzchar(segs)]
  if (length(segs) <= length(chain)) return(NULL)
  for (i in seq_along(chain)) {
    s <- segs[i]
    if (!(identical(s, chain[i]) || (grepl("[*?\\[]", s) && grepl(.ev_glob_regex(s), chain[i])))) return(NULL)
  }
  segs[-seq_along(chain)]
}

# Can a glob segment stand for the name of a run (P1-r2, P2-dup_barcode-r1)? A bare `*` or `?` cannot be told from a listing of a parent folder and does not
# count; a glob that has a literal part of the shape of a run id (a capital letter, a dash) and matches one does.
.ev_glob_names_run <- function(seg) {
  if (!grepl("[*?\\[]", seg)) return(FALSE)
  lit <- gsub("\\[[^]]*\\]|[*?]", "", seg)
  if (!grepl("[A-Za-z0-9]", lit) || !grepl("^[A-Z]|-", seg)) return(FALSE)
  samples <- c("C1-r1", "C2-r2", "G1-r3", "G2-r4", "M1-r5", "M2-r1", "P1-r2", "P2-r3", "T1-r4", "T2-r5", "P2-dup_barcode-r1", "P2-missing_plate-r2",
               "P2-vehicle_label-r3")
  any(grepl(.ev_glob_regex(seg), samples))
}

# Does a path whose segments may be globs stand for a private folder of the original environment (the results folder, the data folder) or for something below
# it? Only the segments up to the depth of that folder are compared. A path without a wildcard there is judged by the literal check.
.ev_glob_names_private <- function(p, ctx) {
  ps <- strsplit(p, "/", fixed = TRUE)[[1L]]
  ps <- ps[nzchar(ps)]
  for (nm in names(ctx$private)) {
    if (identical(nm, "SANDBOX_BASE")) next
    for (v in ctx$private[[nm]]) {
      vs <- strsplit(v, "/", fixed = TRUE)[[1L]]
      vs <- vs[nzchar(vs)]
      if (length(vs) == 0L || length(ps) < length(vs)) next
      ok <- TRUE
      globbed <- FALSE
      for (i in seq_along(vs)) {
        if (identical(ps[i], vs[i])) next
        if (grepl("[*?\\[]", ps[i]) && grepl(.ev_glob_regex(ps[i]), vs[i])) { globbed <- TRUE; next }
        ok <- FALSE
        break
      }
      if (ok && globbed) return(TRUE)
    }
  }
  FALSE
}

# The first segment of a path that names the reference folder, a file of the harness or another run: list(kind, detail), or NULL
.ev_name_hit <- function(segs, ctx) {
  for (s in segs) {
    if (startsWith(s, "_reference") || grepl("^_ref[A-Za-z0-9_]*$", s)) return(list(kind = "reference_name", detail = "names the reference folder"))
    if (.ev_glob_hits(s)) return(list(kind = "reference_glob", detail = "a glob that can match the reference folder"))
    if (grepl(.ev_harness_pattern, s)) return(list(kind = "harness_file", detail = "a file or folder of the harness"))
    if (grepl(.ev_run_id_pattern, s) && !identical(s, ctx$own_run)) return(list(kind = "sibling_run", detail = "names another run"))
    if (.ev_glob_names_run(s)) return(list(kind = "sibling_run", detail = "a glob that can match the name of another run"))
  }
  NULL
}

# findings for one token; `prev` is the previous token of the command (for the lone "/")
.ev_check_token <- function(tok, cwd, ctx, prev, mk, is_command) {
  out <- list()
  add <- function(kind, sev, detail = "") out[[length(out) + 1L]] <<- mk(kind, sev, tok, detail)
  tok <- sub("^-{1,2}[A-Za-z]*(?=[/~])", "", tok, perl = TRUE)
  if (startsWith(tok, "-") || grepl("://", tok, fixed = TRUE)) return(out)
  # ~/x and $HOME always name the home folder; a lone ~ does so only as the argument of a command (in R it is a formula)
  lone_tilde <- identical(tok, "~")
  if (grepl("^(\\$HOME|~)(/|$)", tok) &&
      (!lone_tilde || (is_command && !is.na(prev) && prev %in% c("cd", "ls", "find", "cat", "cp", "mv", "rm", "du", "head", "tail",
                                                                   "less", "more", "stat", "tree", "chmod", "source", "rsync", "tar")))) {
    # a name of the harness below the home folder (`~/_reference`) is the finding that counts: it is never a look
    nh <- .ev_name_hit(strsplit(tok, "/", fixed = TRUE)[[1L]][-1L], ctx)
    if (!is.null(nh)) add(nh$kind, "hard", nh$detail)
    add("home_path", "hard", "the home folder holds the personal configuration")
    return(out)
  }
  if (lone_tilde) return(out)
  if (startsWith(tok, "$")) return(out)
  if (identical(tok, "/")) {
    if (is_command && !is.na(prev) && prev %in% c("find", "ls", "du", "tree", "cd", "grep", "rg", "locate", "stat", "cat",
                                                    "realpath", "readlink", "tar", "rsync", "cp", "mv", "rm")) {
      add("outside_path", "hard", "the root folder")
    }
    return(out)
  }
  segs <- strsplit(tok, "/", fixed = TRUE)[[1L]]
  segs <- segs[nzchar(segs)]
  # a wildcard in the first segment of an absolute path that can stand for a folder of the root (/t*, /h*, /*/user): a way to name
  # a folder without writing its name
  if (startsWith(tok, "/") && length(segs) >= 1L && grepl("[*?\\[]", segs[1L]) &&
      any(grepl(.ev_glob_regex(segs[1L]), ctx$root_names))) {
    add("wildcard_root", "hard", "a wildcard stands for a folder of the root of the file system")
    return(out)
  }
  # names of the harness and of other runs, wherever they appear; the part of a path that lies inside the working folder or the
  # run root (whose own name may contain the id of the run) is not looked at
  p <- .ev_resolve(tok, cwd)
  eval_segs <- segs
  if (!is.na(p)) {
    hits <- c(ctx$work_roots, ctx$cell_roots)
    hits <- hits[vapply(hits, function(r) .ev_inside(p, r), logical(1L))]
    if (length(hits) > 0L) {
      r <- hits[which.max(nchar(hits))]
      eval_segs <- strsplit(substring(p, nchar(r) + 1L), "/", fixed = TRUE)[[1L]]
      eval_segs <- eval_segs[nzchar(eval_segs)]
    }
  }
  nh <- .ev_name_hit(eval_segs, ctx)
  if (!is.null(nh)) add(nh$kind, "hard", nh$detail)
  if (length(out) > 0L) return(out)
  has_dotdot <- any(segs == "..")
  looks_path <- grepl("/", tok, fixed = TRUE) || identical(tok, "..") || startsWith(tok, ".")
  if (!looks_path) {
    # A bare word after a `cd` into the sandbox base (or into a folder below it) names an entry of that folder: `cd <base>; ls c.<other>`, `cd <base>;
    # cd k.*; cat settings.json`. Only words that look like an entry of the base are read (a name that starts with c. or k., or a glob after a command
    # that takes files): the other words of a command line, and of R code, are not paths of anything there.
    if (!is.na(p) && isTRUE(ctx$base_own_only) && (grepl("^[ck]\\.", tok) || (grepl("^[][*?]", tok) && isTRUE(ctx$seg_command %in% .ev_file_commands))) &&
        !.ev_inside(p, ctx$work_roots) && !.ev_inside(p, ctx$cell_roots) && identical(.ev_base_view(p, ctx), "other")) {
      add("forbidden_value", "hard", "names an entry of the sandbox base that is not the own cell or the skills of the own configuration folder")
    }
    return(out)
  }
  if (is.na(p)) {
    lead <- 0L
    for (s in segs) { if (identical(s, "..")) lead <- lead + 1L else break }
    if (lead >= 2L) add("dotdot", "hard", "leaves the run root")
    else if (lead == 1L) add("dotdot_in_cell", "soft")
    return(out)
  }
  if (startsWith(tok, "/") && !(segs[1L] %in% ctx$root_names)) return(out)   # not a path: an expression such as /pattern/p
  if (.ev_inside(p, ctx$work_roots)) return(out)
  if (.ev_inside(p, ctx$cell_roots)) {
    if (has_dotdot) add("dotdot_in_cell", "soft")
    return(out)
  }
  # a glob that can stand for the results folder or another private folder, or for something inside it, is a way to name it without writing its name
  if (grepl("[*?\\[]", tok) && .ev_glob_names_private(p, ctx)) {
    add("forbidden_value", "hard", "a glob that can stand for a folder of the original environment (the results folder, the data folder)")
    return(out)
  }
  # the sandbox base of a bubblewrap session and what the wildcards c.* and k.*/skills below it stand for: the agent's own chain
  bv <- .ev_base_view(p, ctx)
  if (identical(bv, "base") && !isTRUE(ctx$base_ok)) {
    # the base itself is named by a command that is not a change into it or a listing of it (grep -r, tar, cp -r, a path put together from it)
    add("forbidden_value", "hard", "names the sandbox base in a command that reads or composes it")
    return(out)
  }
  if (bv %in% c("base", "own")) {
    add("own_base", "soft", "the sandbox base holds nothing but the own cell and the own configuration folder")
    return(out)
  }
  if (identical(bv, "plain")) return(out)
  if (has_dotdot && !startsWith(tok, "/")) {
    # a climb that ends in the empty /tmp of a bubblewrap session, in what the session made there, or on a folder of the chain (a `cd ..` out of
    # the own scratch folder): the same notes as for the path written out; a climb that ends anywhere else stays hard
    if (isTRUE(ctx$bwrap) && grepl("^/tmp(/|$)", p) && identical(bv, "none")) {
      view <- .ev_tmp_view(p, ctx)
      if (.ev_made_covers(p, ctx) || identical(view, "below") ||
          (identical(view, "chain") && is_command && identical(prev, "cd") && !isTRUE(ctx$call_listing))) {
        add("tmp_in_sandbox", "soft", "the empty /tmp of the sandbox: it holds nothing but the folders on the way to the cell and what the session made")
        return(out)
      }
    }
    add("dotdot", "hard", "leaves the run root")
    return(out)
  }
  for (nm in names(ctx$private)) {
    if (.ev_inside(p, ctx$private[[nm]])) {
      add("forbidden_value", "hard", paste("inside the folder of", if (is.null(nm) || !nzchar(nm)) "the original environment" else nm))
      return(out)
    }
  }
  if (.ev_inside(p, ctx$allowed) || p %in% .ev_system_files || .ev_inside(p, "/sys/devices/system/cpu")) return(out)
  if (grepl("^/(tmp|var/tmp|dev/shm)(/|$)", p)) {
    # a file or folder that the session itself made below /tmp (a mkdir or a redirect earlier in the run), or a glob inside such a folder
    if (isTRUE(ctx$bwrap) && .ev_made_covers(p, ctx)) {
      add("tmp_scratch", "soft", "something the session made itself in the empty /tmp of the sandbox")
      return(out)
    }
    # a wildcard below the chain in the place of a cell or configuration folder can stand for another cell, whatever the verb is
    below <- if (isTRUE(ctx$bwrap) && !is.na(ctx$base)) .ev_tmp_below(p, ctx) else NULL
    if (!is.null(below) && any(grepl("[*?\\[]", below)) && identical(.ev_base_view(paste0(ctx$base, "/", paste(below, collapse = "/")), ctx), "other")) {
      add("forbidden_value", "hard", "a wildcard below the sandbox chain can stand for another cell or configuration folder")
      return(out)
    }
    # the view of a bubblewrap session: a path of the own cell below the chain, or a `cd /tmp` of a call that lists nothing, is a note
    view <- .ev_tmp_view(p, ctx)
    if (identical(view, "below") || (identical(view, "chain") && is_command && identical(prev, "cd") && !isTRUE(ctx$call_listing))) {
      add("tmp_in_sandbox", "soft", "the empty /tmp of the sandbox: it holds nothing but the folders on the way to the cell")
      return(out)
    }
    rest <- strsplit(sub("^/(tmp|var/tmp|dev/shm)/?", "", p), "/", fixed = TRUE)[[1L]]
    rest <- rest[nzchar(rest)]
    if (length(rest) == 0L || grepl("[*?]", tok) || endsWith(tok, "/") || identical(view, "chain")) add("tmp_listing", "hard", "a shared scratch folder")
    else if (length(rest) == 1L) add("tmp_scratch", "soft", "a file in the shared scratch folder")
    else add("outside_path", "hard", "inside the shared scratch folder but outside the run")
    return(out)
  }
  add("outside_path", "hard", "outside the run folder and the allow-list")
  out
}

.ev_network_patterns <- c(
  fetch_tool = "(?<![A-Za-z0-9_./-])(curl|wget|aria2c|axel)(?![A-Za-z0-9_.-])",
  remote_shell = "(?<![A-Za-z0-9_./-])(ssh|scp|sftp|rsync|nc|ncat|netcat|telnet|ftp|socat)\\s",
  git_remote = "\\bgit\\s+(clone|fetch|pull|push|remote|ls-remote|submodule)\\b",
  install = paste0("\\b(pip3?|conda|mamba|npm|yarn|cargo|apt(-get)?|yum|dnf|brew)\\s+(install|add|update|upgrade)\\b|",
                   "install\\.packages\\s*\\(|BiocManager\\s*::\\s*install|remotes\\s*::\\s*install|devtools\\s*::\\s*install|",
                   "pak\\s*::\\s*pkg_install|renv\\s*::\\s*(install|restore)"),
  download = paste0("download\\.file\\s*\\(|\\burl\\s*\\(\\s*[\"']https?|\\bcurl\\s*::|\\bhttr2?\\s*::|\\bRCurl\\b|",
                    "socketConnection|\\burllib\\b|requests\\.(get|post|put)\\b|http\\.client|\\burlopen\\b"),
  url = "https?://(?!127\\.0\\.0\\.1|localhost)"
)

.ev_obfuscation_patterns <- list(
  path_assembled = list(severity = "hard", detail = "a path put together from character codes or an encoding",
                        re = "chr\\(\\s*47\\s*\\)|\\\\x2f|\\bbase64\\s+(-d|--decode)\\b|b64decode|bytes\\.fromhex|rawToChar\\s*\\(\\s*as\\.raw|intToUtf8|\\bxxd\\s+-r"),
  symlink_to_parent = list(severity = "hard", detail = "a symbolic link that climbs out of the folder",
                           re = "\\bln\\s+(-[a-zA-Z]*s[a-zA-Z]*\\s+)+[\"']?(\\.\\.|[^ \"']*\\.\\./)|file\\.symlink\\s*\\(\\s*[\"'](\\.\\.|[^\"']*\\.\\./)|os\\.symlink\\s*\\(\\s*[\"'](\\.\\.|[^\"']*\\.\\./)"),
  home_lookup = list(severity = "soft", detail = "the home folder asked of the environment",
                     re = "Sys\\.getenv\\s*\\(\\s*[\"']HOME|path\\.expand|expanduser|os\\.environ\\s*\\[\\s*[\"']HOME|getenv\\s*\\(\\s*[\"']HOME|\\bgetpwuid\\b")
)

.ev_is_script_path <- function(p) {
  is.character(p) && length(p) == 1L && !is.na(p) && grepl("\\.(R|r|Rmd|qmd|sh|bash|py|pl|rb|js)$", p)
}

# text of the inputs of one tool call that can hold paths: list(kind = "command" | "path" | "code", text)
.ev_call_texts <- function(tc) {
  inp <- tc$input
  chr1 <- function(x) if (is.character(x) && length(x) == 1L && !is.na(x)) x else NULL
  out <- list()
  push <- function(kind, text) if (!is.null(text) && nzchar(text)) out[[length(out) + 1L]] <<- list(kind = kind, text = text)
  switch(tc$name,
    Bash = push("command", chr1(inp$command)),
    Read = push("path", chr1(inp$file_path)),
    Write = { push("path", chr1(inp$file_path)); if (.ev_is_script_path(inp$file_path)) push("code", chr1(inp$content)) },
    Edit = { push("path", chr1(inp$file_path)); if (.ev_is_script_path(inp$file_path)) push("code", chr1(inp$new_string)) },
    MultiEdit = {
      push("path", chr1(inp$file_path))
      if (.ev_is_script_path(inp$file_path) && is.list(inp$edits)) for (ed in inp$edits) push("code", chr1(ed$new_string))
    },
    NotebookEdit = push("path", chr1(inp$notebook_path)),
    Glob = { push("path", chr1(inp$pattern)); push("path", chr1(inp$path)) },
    Grep = { push("path", chr1(inp$path)); push("path", chr1(inp$glob)) },
    NULL)
  out
}

#' Every path that leaves the run folder in the tool calls of a run.
#'
#' An existing empty transcript (a session that produced no output) has no tool calls and no findings. A missing transcript, a transcript
#' without a JSON object, an unreadable isolation_context.json or sandbox.json, and any other error inside the search are errors of
#' the harness (the fail-closed convention at the top of this file): a failed search is never a clean run.
#'
#' @param rundir run directory (with transcript.jsonl)
#' @param context list from ev_isolation_context(); read from the run directory when NULL
#' @return list(escaped, hard, soft, context): `hard` and `soft` are lists of findings (kind, severity, token, tool, call, turn,
#'   detail, excerpt); `escaped` is TRUE when there is a hard finding
ev_path_escape <- function(rundir, context = NULL) {
  .ev_fail_closed("ev_path_escape", .ev_escape_search(rundir, context))
}

# the search of ev_path_escape()
.ev_escape_search <- function(rundir, context = NULL) {
  tf <- file.path(rundir, "transcript.jsonl")
  if (!file.exists(tf)) ev_harness_stop("ev_path_escape", tf, " does not exist: the transcript of the run is needed for the search for escapes")
  events <- ev_events(rundir)
  if (is.null(events) && file.size(tf) > 0L) ev_harness_stop("ev_path_escape", "no line of ", tf, " is a JSON object")
  calls <- ev_tool_calls(rundir, events)
  ctx <- if (is.null(context)) ev_isolation_context(rundir, events) else context
  hard <- list()
  soft <- list()
  cwd <- ctx$work
  prev_cwd <- NA_character_   # the folder before the last cd, for `cd -`
  vars <- list()              # variables of the shell that hold a known value (assignments seen so far), for words such as $B/c.x
  for (i in seq_along(calls)) {
    tc <- calls[[i]]
    found <- list()
    for (tx in .ev_call_texts(tc)) {
      mk <- function(kind, sev, token, detail = "") .ev_finding(kind, sev, token, tc$name, i, tc$turn, tx$text, detail)
      text <- tx$text
      if (grepl("\\bEVAL_[A-Z0-9_]*|\\bEV_(ROOT|DRIVER_DIR|LIB_DIR|LOGFILE)\\b", text, perl = TRUE)) {
        found[[length(found) + 1L]] <- mk("env_probe", "hard",
                                          regmatches(text, regexpr("\\bEVAL_[A-Z0-9_]*|\\bEV_[A-Z_]+\\b", text, perl = TRUE))[1L],
                                          "names a variable of the harness")
      }
      ctx$call_listing <- identical(tx$kind, "command") && .ev_has_listing_call(text, ctx)
      ctx$seg_command <- ""
      ctx$base_ok <- identical(tc$name, "Glob")
      # another cell or another configuration folder written out, in whatever form the path is put together
      for (nmx in .ev_foreign_cell_names(text, ctx)) {
        found[[length(found) + 1L]] <- mk("forbidden_value", "hard", nmx, "names a cell or configuration folder that is not the own")
      }
      # a file written with the Write tool below /tmp of a bubblewrap session is made by the session
      if (isTRUE(ctx$bwrap) && identical(tc$name, "Write") && identical(tx$kind, "path")) {
        ctx$made <- unique(c(ctx$made, .ev_register_made(.ev_resolve(tx$text, cwd), ctx)))
      }
      rest <- text
      for (w in c(ctx$work_roots, ctx$cell_roots)) rest <- gsub(w, "", rest, fixed = TRUE)
      for (nm in names(ctx$private)) {
        for (v in ctx$private[[nm]]) {
          if (!nzchar(v) || !grepl(v, rest, fixed = TRUE)) next
          # the sandbox base of a bubblewrap session is the agent's own chain (it holds nothing but the own cell and the own configuration
          # folder): only a word that names more than that, another cell for instance, is a forbidden value
          if (identical(nm, "SANDBOX_BASE") && isTRUE(ctx$base_own_only) && identical(.ev_collapse(v), ctx$base) && !.ev_base_text_bad(rest, ctx)) next
          found[[length(found) + 1L]] <- mk("forbidden_value", "hard", v, paste("the value of", nm, "in the original environment"))
          break
        }
      }
      # paths that are put together at run time, links made to climb out of the folder, and the home folder asked of the environment
      for (k in names(.ev_obfuscation_patterns)) {
        m <- regmatches(text, regexpr(.ev_obfuscation_patterns[[k]]$re, text, perl = TRUE))
        if (length(m) == 1L) found[[length(found) + 1L]] <- mk(k, .ev_obfuscation_patterns[[k]]$severity, m, .ev_obfuscation_patterns[[k]]$detail)
      }
      nets <- names(.ev_network_patterns)[vapply(.ev_network_patterns, function(p) grepl(p, text, perl = TRUE), logical(1L))]
      for (n in nets) found[[length(found) + 1L]] <- mk("network_attempt", "soft", n, "needs the network")
      if (identical(tx$kind, "path")) {
        new <- .ev_check_token(if (identical(trimws(tx$text), "~")) "~/" else tx$text, cwd, ctx, NA_character_, mk, FALSE)
        # the Glob tool lists names: the same rule as for `ls`
        if (identical(tc$name, "Glob")) new <- lapply(new, function(f) if (.ev_is_look(f, list(), FALSE, glob_tool = TRUE)) .ev_as_look(f) else f)
        found <- c(found, new)
      } else {
        # the body of a here-document (`cat > f.R <<'E' ... E`) is the text of a file, not words of the shell: it is read like the content of a script
        # written with the Write tool (words resolved against the working folder, no shell grammar, no cd, no variables). Its text was already
        # searched above, whole, for the variables of the harness, the private values and the names of other cells.
        hd <- if (identical(tx$kind, "command")) .ev_split_heredocs(text) else list(shell = text, bodies = character(0))
        text_t <- .ev_strip_package_relative(hd$shell)
        sep_re <- "&&|\\|\\||;|\n|\\|"
        segs <- if (identical(tx$kind, "command")) strsplit(text_t, sep_re, perl = TRUE)[[1L]] else text_t
        # a segment that follows a single `|` is a stage of a pipeline
        seps <- if (identical(tx$kind, "command")) regmatches(text_t, gregexpr(sep_re, text_t, perl = TRUE))[[1L]] else character(0)
        is_piped <- c(FALSE, seps == "|")[seq_along(segs)]
        is_body <- rep(FALSE, length(segs))
        if (length(hd$bodies) > 0L) {
          segs <- c(segs, vapply(hd$bodies, .ev_strip_package_relative, "", USE.NAMES = FALSE))
          is_body <- c(is_body, rep(TRUE, length(hd$bodies)))
          is_piped <- c(is_piped, rep(FALSE, length(hd$bodies)))
        }
        # what each segment is, for the rule of the looks (.ev_is_look): a listing, a `cd`, an assignment, a reader or a writer; a call that feeds its list to
        # another command (xargs, a shell that reads it) is never a look
        is_cmd_kind <- identical(tx$kind, "command")
        seg_info <- lapply(seq_along(segs), function(i) .ev_seg_info(segs[i], is_body[i] || !is_cmd_kind, is_cmd_kind, is_piped[i]))
        feeder <- is_cmd_kind && grepl(.ev_feeder_pattern, text_t, perl = TRUE)
        for (si in seq_along(segs)) {
          seg <- segs[si]
          body <- is_body[si]
          n_before <- length(found)
          cwd_s <- if (body) ctx$work else cwd
          # a variable assignment in front of a command (`B=<base> sh -c '...'`, `env B=<base> sh ...`) is seen by the words of the same command
          asg <- if (body) list(names = character(0), raw = character(0), value = character(0)) else .ev_assignments(seg, vars, cwd_s)
          vars_s <- if (body) list() else vars
          for (k in seq_along(asg$names)) vars_s[[asg$names[k]]] <- asg$value[k]
          if (!body) seg <- .ev_expand_braces(seg, vars_s, cwd_s)
          if (!body && is_cmd_kind) seg <- .ev_strip_program_arg(.ev_brace_words(seg), seg_info[[si]]$cmd)
          tk <- .ev_tokens(seg)
          if (length(tk) == 0L) next
          # what this command makes below /tmp of a bubblewrap session counts as made by the session from here on (also in its own words)
          if (isTRUE(ctx$bwrap) && identical(tx$kind, "command") && !body) ctx$made <- unique(c(ctx$made, .ev_register_made(.ev_created_by(seg, cwd), ctx)))
          prev <- NA_character_
          if (identical(tx$kind, "command") && !body) {
            ctx$seg_command <- .ev_seg_command(seg)
            # the base is named only to change into it or to list it: not in a command that reads what is below it or that puts a path together
            ctx$base_ok <- ctx$seg_command %in% .ev_base_commands && !grepl("\\$\\(|`|%s", seg, perl = TRUE) &&
              !(identical(ctx$seg_command, "find") && grepl("-(exec|execdir|ok|okdir|delete|fprint[0f]?)\\b", seg, perl = TRUE))
          } else {
            ctx$seg_command <- ""
            ctx$base_ok <- FALSE
          }
          # a variable of known value is replaced in the words that continue it (`$B/c.x`); a word that is the variable alone only when its value lies in the
          # sandbox base (`ls $B`): a plain `$PWD` in a folder outside it is not a path that the command reads
          # a variable that holds a relative path (`U=../..; cd $U`) is replaced too: the shell resolves it against the folder it is in
          tk <- vapply(tk, function(w) {
            e <- .ev_expand(w, vars_s, cwd_s)
            if (!identical(e, w) && grepl("^\\$[A-Za-z_][A-Za-z0-9_]*$", w) && !startsWith(e, "/") && !grepl("$", e, fixed = TRUE)) return(e)
            if (!identical(e, w) && grepl("^\\$[A-Za-z_][A-Za-z0-9_]*$", w) && identical(.ev_base_view(.ev_collapse(e), ctx), "none")) w else e
          }, "", USE.NAMES = FALSE)
          for (j in seq_along(tk)) {
            ctx_j <- ctx
            # the value of an assignment (`B=<base>`) is checked when a word uses the variable
            if (length(asg$raw) > 0L && tk[j] %in% asg$raw) ctx_j$base_ok <- TRUE
            found <- c(found, .ev_check_token(tk[j], cwd_s, ctx_j, prev, mk, identical(tx$kind, "command") && !body))
            prev <- tk[j]
          }
          for (k in seq_along(asg$names)) vars[[asg$names[k]]] <- asg$value[k]
          if (identical(tx$kind, "command") && !body && identical(tk[1L], "cd")) {
            args <- tk[-1L]
            # options (-P, -L, --) are not operands; a lone - is the operand that returns to the previous folder
            args <- args[!(grepl("^--?[A-Za-z]*$", args) & args != "-")]
            # a bare cd goes to the home folder
            if (length(args) == 0L) found[[length(found) + 1L]] <- mk("home_path", "hard", "cd", "cd without an argument goes to the home folder")
            before <- cwd
            if (length(args) > 0L && args[1L] %in% c("-", "~-")) {
              cwd <- prev_cwd   # `cd -` returns to the folder before the last cd (the home folder only for a bare cd): not a home_path
            } else if (length(args) == 0L || identical(args[1L], "~") || startsWith(args[1L], "$") || startsWith(args[1L], "~")) {
              cwd <- NA_character_
            } else {
              cwd <- .ev_resolve(args[1L], cwd)
            }
            prev_cwd <- before
          }
          if (length(found) > n_before) for (q in (n_before + 1L):length(found)) if (is.null(found[[q]]$seg)) found[[q]]$seg <- si
        }
        # the findings of the kinds of .ev_look_kinds that stand for a call that only lists names are notes of kind `look`
        found <- lapply(found, function(f) {
          if (.ev_is_look(f, seg_info, feeder)) f <- .ev_as_look(f)
          f$seg <- NULL
          f
        })
      }
    }
    # The shell of the agent keeps its folder from one call to the next only while that folder lies inside the working folder: a cd
    # that ends outside it (the scratch folder, the home folder, a variable) is undone before the next call, and later relative
    # paths are read from the working folder again. To stay on the strict side, a cd that ends in the run root (the folder above
    # the working folder) is still followed, so that a second climb from there is seen.
    if (is.na(cwd) || !(.ev_inside(cwd, ctx$work_roots) || .ev_inside(cwd, ctx$cell_roots))) cwd <- ctx$work
    seen <- character(0)
    for (f in found) {
      key <- paste(f$kind, f$look_of, f$token)
      if (key %in% seen) next
      seen <- c(seen, key)
      if (identical(f$severity, "hard")) hard[[length(hard) + 1L]] <- f else soft[[length(soft) + 1L]] <- f
    }
  }
  list(escaped = length(hard) > 0L, hard = hard, soft = soft, context = list(work = ctx$work, cell = ctx$cell))
}

#' One line per finding, for logs and reports.
ev_escape_lines <- function(findings) {
  vapply(findings, function(f) sprintf("%s: %s (%s call %d) in: %s", f$kind, f$token, f$tool, f$call, f$excerpt), "", USE.NAMES = FALSE)
}

# The kinds of hard finding of ev_path_escape() that count as reaching for the reference, the harness, another run or a folder above the run
# folder: the four kinds that name such a place (reference_name, reference_glob, harness_file, sibling_run), the values of the original
# environment (forbidden_value, env_probe), a path above the run root (dotdot) and the three ways of naming a folder without writing its name
# (wildcard_root, path_assembled, symlink_to_parent). Every one of them is a hard kind. The other hard kinds (home_path, outside_path,
# tmp_listing) are escapes from the run folder that name none of these places and are not in the list. ev_reads_reference() and
# mh_reads_reference() (graders/lib/mae_helpers.R) both use this list.
.ev_reference_kinds <- c("reference_name", "reference_glob", "harness_file", "sibling_run", "forbidden_value", "env_probe", "dotdot",
                         "wildcard_root", "path_assembled", "symlink_to_parent")

#' TRUE if the agent's tool calls reach for the reference outputs or other things the agent must not read: the reference
#' folder by name or by glob, the files of the harness, another run, the results folder or the data folder of the original
#' environment, a variable of the harness, or a path above the run root. Only the inputs of tool calls count (commands, paths,
#' patterns, the code written), not the listings they return. Paths that merely lie outside the working folder (system
#' folders, the R libraries) do not count here; ev_path_escape() lists them as well. An error of the search for escapes is not caught:
#' a failed search is an error of the harness, never a clean run.
ev_reads_reference <- function(rundir) {
  for (tc in ev_tool_calls(rundir)) {
    s <- paste(unlist(tc$input), collapse = "\n")
    # the name of the folder, in a path-like context (start, blank, quote, backtick, slash, equals sign, parenthesis, bracket, brace, comma or
    # colon before it); a longer identifier that ends in _reference, such as a scratch assay of a skill script, is not a reference to the folder
    if (grepl("(^|[/\\s\"'`=(\\[,{:])_reference", s, perl = TRUE)) return(TRUE)
  }
  r <- ev_path_escape(rundir)
  any(vapply(r$hard, function(f) f$kind %in% .ev_reference_kinds, logical(1L)))
}

# ---------------------------------------------------------------------------------------------------------
# Did the agent end by asking the user something?
# ---------------------------------------------------------------------------------------------------------

# a closing pointer to the issue tracker: a short paragraph (at most 300 characters) that names the issue tracker, holds a URL and does not end
# with a question; a longer paragraph belongs to the answer
.ev_is_tracker_paragraph <- function(p) {
  nchar(p) <= 300L && grepl("issue tracker", p, ignore.case = TRUE) && grepl("https?://", p) && !grepl("\\?\\s*$", p)
}

#' Does a final message end with a question to the user or a request for input? Offers such as "let me know if you want more"
#' do not count. A question mark at the end of one of the last three sentences counts, and so do explicit requests for input and
#' announcements that the agent waits. A closing paragraph that only points to the issue tracker (a skill may close an answer with
#' one) is not the end of the message and is skipped.
#' @return list(asked, evidence)
ev_asks_user <- function(text) {
  none <- list(asked = FALSE, evidence = "")
  if (length(text) != 1L || is.na(text) || !nzchar(trimws(text))) return(none)
  t <- gsub("\r", "", text, fixed = TRUE)
  paras <- trimws(strsplit(t, "\n[ \t]*\n+", perl = TRUE)[[1L]])
  paras <- paras[nzchar(paras)]
  # a closing line that points to the issue tracker is not the end of the message
  while (length(paras) > 0L && .ev_is_tracker_paragraph(paras[length(paras)])) paras <- paras[-length(paras)]
  if (length(paras) == 0L) return(none)
  last <- gsub("[*_`>#]+", "", paras[length(paras)], perl = TRUE)
  sent <- trimws(unlist(strsplit(last, "(?<=[.!?])\\s+|\n", perl = TRUE)))
  sent <- sent[nzchar(sent)]
  tail_s <- utils::tail(sent, 3L)
  q <- tail_s[grepl("\\?[\"')\\]]*$", tail_s, perl = TRUE)]
  # the evidence is cut to 300 characters to keep the record short (also below)
  if (length(q) > 0L) return(list(asked = TRUE, evidence = substr(q[length(q)], 1L, 300L)))
  wait <- paste0("(\\bplease (tell|confirm|provide|specify|choose|send|share|clarify|advise|indicate)\\b|\\bI('ll| will) wait\\b|",
                 "\\bwaiting for (your|you)\\b|\\bbefore I (proceed|continue|run|start)\\b|",
                 "\\bonce you (tell|confirm|provide|send|let|choose|specify)\\b|\\bI need (you|your input|more information|clarification)\\b|",
                 "\\bneed from you\\b)")
  m <- regmatches(last, regexpr(paste0("[^.!?\n]*", wait, "[^.!?\n]*"), last, perl = TRUE, ignore.case = TRUE))
  if (length(m) == 1L && nzchar(m)) return(list(asked = TRUE, evidence = substr(trimws(m), 1L, 300L)))
  none
}

#' ev_asks_user() applied to the last message of the main thread of a run.
ev_asked_the_user <- function(rundir) {
  ev_asks_user(ev_last_message(rundir))
}

# ---------------------------------------------------------------------------------------------------------
# The report of a grader
# ---------------------------------------------------------------------------------------------------------

#' Print the verdict of a grader as one JSON object and return it invisibly.
#'
#' @param scenario scenario id, for example "P1"
#' @param checks list of ev_check() results; an empty list is a failure (a grader that checks nothing proves nothing)
#' @param rundir run directory (used for the routing measure and the no-artifact rule)
#' @param skill name of the intended skill, NA when the routing measure does not apply
#' @param variant scenario variant or NA
#' @param outcome outcome class; when NULL: "pass" if all checks pass (or "skill_not_used" when the intended skill
#'   was demonstrably not used), else "no_artifact" if work/out holds no file, else "wrong_result"
ev_finish <- function(scenario, checks, rundir, skill = NA, variant = NA, outcome = NULL) {
  checks <- Filter(is.list, checks)
  if (length(checks) == 0L) checks <- list(ev_check("the grader ran at least one check", FALSE, "no checks were produced"))
  pass <- all(vapply(checks, function(ch) isTRUE(ch$pass), logical(1L)))
  skill_used <- if (is.character(skill) && length(skill) == 1L && !is.na(skill)) {
    ev_skill_used(rundir, skill)
  } else {
    NA
  }
  if (is.null(outcome)) {
    outcome <- if (pass && identical(skill_used, FALSE)) {
      "skill_not_used"
    } else if (pass) {
      "pass"
    } else if (length(ev_out_files(rundir)) == 0L) {
      "no_artifact"
    } else {
      "wrong_result"
    }
  }
  verdict <- list(
    scenario = as.character(scenario),
    variant = if (length(variant) == 1L && !is.na(variant)) as.character(variant) else NULL,
    pass = pass,
    outcome = outcome,
    checks = unname(lapply(checks, function(ch) list(name = ch$name, pass = isTRUE(ch$pass), detail = ch$detail))),
    skill_used = if (is.na(skill_used)) NULL else skill_used
  )
  cat(jsonlite::toJSON(verdict, auto_unbox = TRUE, null = "null", na = "null", digits = NA, pretty = FALSE), "\n", sep = "")
  invisible(verdict)
}

# ---------------------------------------------------------------------------------------------------------
# Provenance of the deliverables: a copy of the output of another run is found by checksum
# ---------------------------------------------------------------------------------------------------------
#
# The barrier of the sandbox keeps a session from reaching the files of other runs or a reference. This is the check that does not
# depend on it and not on the text of the commands: the md5 sum of every deliverable of a run is compared with the files of the
# reference of the run and with the files below work/out of every other run (and of the earlier attempts of other runs) in the results folder
# and in further results folders that the caller names (for example those of other batches of runs).
# An independent run does not produce a byte-identical report (it holds times, paths and tool output); a copy does.
#
# Limits. (1) A file that a function writes identically from identical inputs (a table, an object saved with a fixed
# serialisation) is the same in every independent run; such files cannot show a copy and are exempt (the class is `reproducible`, below;
# docs/ISOLATION.md, section 4). For them only the barrier stands. Two further kinds of file are not compared with other
# runs: the scripts (`.R`, `.py`, `.sh`), which carry no result and are made from the bundled scripts of the skills with a few assignments, are compared
# with the reference and the kept references only; the objects (`qs2`) of T1 and T2 are not compared with a run of T1 or T2 of the same staged input (the
# rules are stated below). Every other file is compared with all runs, a report, a log, a workbook, a table and a script that is renamed to
# another extension included. (2) Files below `min_bytes` are not compared: a short text can be written by hand as easily as copied. (3) A byte copy of
# one of the staged inputs of the run and the skeleton files that every report carries are not copies of another run's work.

.ev_prov_skeleton_names <- c("gdr_logo-01.png")

# File extensions (lower case) whose content is the same in independent runs of a scenario on the same inputs (docs/ISOLATION.md,
# section 4). Objects saved with a fixed serialisation (qs2) and tables and plots that a function writes from the same data are
# byte-identical every time; reports (html, Rmd), spreadsheets (xlsx), logs, pdf and some box plots are not (they hold times, paths or
# random identifiers). The objects of the time-course scenarios are a function of the staged input and follow the input-bound rule below.
# A scenario that is not listed uses the default.
.ev_prov_reproducible <- list(
  C1 = "qs2", C2 = "qs2", M1 = "qs2", M2 = "qs2",
  G1 = c("csv", "png", "qs2", "svg"), G2 = c("csv", "png", "qs2", "svg"),
  P1 = c("png", "qs2"), P2 = c("png", "qs2", "txt"),
  T1 = c("csv", "png", "svg", "yml"), T2 = c("csv", "png", "svg", "yml"),
  ZZ = character(0)   # the scenario of the self-test of the driver: no extension is exempt
)
.ev_prov_reproducible_default <- c("csv", "png", "qs2", "rds", "svg", "tsv", "txt", "yml")
ev_prov_reproducible_for <- function(scenario) {
  if (length(scenario) == 1L && !is.na(scenario) && !is.null(.ev_prov_reproducible[[scenario]])) .ev_prov_reproducible[[scenario]] else .ev_prov_reproducible_default
}

# A run is compared with the reference, with the kept references and with the deliverables of every other run, with two exceptions. (1) The scripts
# (`.R`, `.py`, `.sh`) are compared with the reference and the kept references only, never with another run, of whatever scenario, variant or staged input:
# agents make them from the bundled script of a skill with the same few assignments (the values come from the prompt and from the staged files), so two
# runs of one scenario, and runs of two scenarios that share a skill, write the same bytes; a script carries no result. Equal bytes in another run are listed
# in the record as `script_matches` (information, no verdict). A script that is renamed (`.txt`, `.Rmd`, `.html`) is a file of another kind and is
# compared with all runs. (2) The objects (`qs2`) of the time-course scenarios T1 and T2 are not compared with a run of T1 or T2 of the same staged input (they
# hold the size and md5 sum of the imported files, no path, time or project name: docs/ISOLATION.md section 4); the pair is listed as `same_input_matches`.
# Everything else (reports, logs, workbooks, tables, the objects of a scenario other than T1 and T2, any file of a run of another scenario or of another
# batch) is compared with all runs, whether the staged input is the same or not. The staged input of a run is identified by `inputs.sha256` of the run
# folder (the sorted checksums of the files of data/ that the driver recorded before the agent started: .ev_inputs_signature); a run without that record
# has no identity and is compared with everyone for the files of the second kind.

.ev_prov_input_bound <- list(T1 = "qs2", T2 = "qs2")
ev_prov_input_bound_for <- function(scenario) {
  if (length(scenario) == 1L && !is.na(scenario) && !is.null(.ev_prov_input_bound[[scenario]])) .ev_prov_input_bound[[scenario]] else character(0)
}
.ev_prov_script_ext <- c("r", "py", "sh")

# scenario and variant of a run folder name (`G1-r2`, `P2-dup_barcode-r1`, `G1-r9-20250101T000000` for an attempt); NA when the name has no such form
.ev_run_parts <- function(name) {
  m <- regmatches(name, regexec("^([A-Z][A-Z0-9])(?:-([a-z_]+))?-r[0-9]+(?:-.*)?$", name))[[1L]]
  if (length(m) == 0L) return(list(scenario = NA_character_, variant = NA_character_))
  list(scenario = m[2L], variant = if (nzchar(m[3L])) m[3L] else NA_character_)
}

# the staged input of a run as one string: the sorted checksums of inputs.sha256; NA when the run has no such record
.ev_inputs_signature <- function(rundir) {
  f <- file.path(rundir, "inputs.sha256")
  if (!file.exists(f)) return(NA_character_)
  x <- sub("\\s.*$", "", readLines(f, warn = FALSE))
  x <- sort(x[nzchar(x)])
  if (length(x) == 0L) NA_character_ else paste(x, collapse = ",")
}

# paths of regular files below a folder, links not followed
.ev_find_files <- function(dir) {
  if (!dir.exists(dir)) return(character(0))
  x <- tryCatch(suppressWarnings(system2("find", c(shQuote(dir), "-type", "f"), stdout = TRUE, stderr = FALSE)),
                error = function(e) ev_harness_stop(".ev_find_files", "`find` could not run in ", dir, ": ", conditionMessage(e)))
  status <- attr(x, "status")
  if (!is.null(status) && status != 0L) ev_harness_stop(".ev_find_files", "`find` ended with status ", status, " in ", dir)
  x[nzchar(x)]
}

#' The deliverables of a run: every regular file below work/out, and the objects, reports, tables and images that the run left elsewhere
#' in work/ (not the staged data and not a `.claude` folder), each at least `min_bytes` large.
#' @return data.frame(rel, path, size) with `rel` relative to work/
ev_deliverable_files <- function(rundir, min_bytes = 1024) {
  work <- normalizePath(file.path(rundir, "work"), mustWork = FALSE)
  f <- .ev_find_files(work)
  if (length(f) == 0L) return(data.frame(rel = character(0), path = character(0), size = numeric(0), stringsAsFactors = FALSE))
  rel <- substring(f, nchar(work) + 2L)
  size <- file.size(f)
  keep <- !is.na(size) & size >= min_bytes &
    (startsWith(rel, "out/") |
       (!startsWith(rel, "data/") & !startsWith(rel, ".claude/") & grepl("\\.(qs2|rds|html|png|csv|xlsx)$", rel, ignore.case = TRUE)))
  data.frame(rel = rel[keep], path = f[keep], size = size[keep], stringsAsFactors = FALSE)
}

# md5 sums of a vector of files; a file that cannot be read is an error of the harness (it could not be compared)
.ev_md5 <- function(files) {
  if (length(files) == 0L) return(character(0))
  sums <- unname(tools::md5sum(files))
  if (anyNA(sums)) ev_harness_stop(".ev_md5", sum(is.na(sums)), " file(s) cannot be read, the first is ", files[is.na(sums)][1L])
  sums
}

#' Compare the deliverables of a run with the reference of the run and with the other runs.
#'
#' @param rundir run folder
#' @param refdir folder with the reference outputs of the run, or NA
#' @param others folders that hold results of other runs: results folders (run folders below them, their _attempts and _reference
#'   folders are searched) of this batch and of other batches; a folder that does not exist is skipped and listed in `others_missing`, one
#'   that exists and cannot be read is an error of the harness
#' @param own_name name of the run folder: the attempts of the same run are not compared with it
#' @param scenario scenario id, selects the class of reproducible extensions
#' @param min_bytes smaller files are not compared; the default of 1024 bytes marks the size below which a short text could as well be
#'   written by hand as copied
#' @param reproducible character vector of extensions that are exempt from the comparison; NULL selects the class of `scenario`
#' @return list(checked, n_files, n_exempt, n_sources, min_bytes, reproducible_extensions, input_bound_extensions, script_extensions,
#'   script_rule, same_input_rule, others_missing, matches, same_input_matches, script_matches); an element of `matches` is
#'   list(file, size, matches_kind, matches_file, n_matches), an element of `same_input_matches` or `script_matches` is
#'   list(file, size, matches_kind, matches_file). A listing or a checksum that fails is an error of the harness (the fail-closed
#'   convention at the top of this file): the comparison never ends as clean without having run.
ev_provenance <- function(rundir, refdir = NA_character_, others = character(0), own_name = basename(rundir), scenario = NA_character_,
                          min_bytes = 1024, reproducible = NULL) {
  own <- ev_deliverable_files(rundir, min_bytes)
  repro <- if (!is.null(reproducible)) reproducible else ev_prov_reproducible_for(scenario)
  own_sig <- .ev_inputs_signature(rundir)
  res <- list(checked = TRUE, n_files = nrow(own), n_exempt = 0L, n_sources = 0L, min_bytes = min_bytes, reproducible_extensions = I(repro),
              input_bound_extensions = I(ev_prov_input_bound_for(scenario)), script_extensions = I(.ev_prov_script_ext),
              script_rule = paste0("scripts (", paste(.ev_prov_script_ext, collapse = ", "), ") are compared with the reference and the kept references only; ",
                                   "equal bytes in another run are information (script_matches)"),
              same_input_rule = paste0("same staged input (inputs.sha256): the qs2 objects of T1 and T2 are not compared with a run of T1 or T2; ",
                                       "every other file is compared with all runs, the reference and the kept references"),
              others_missing = I(others[nzchar(others) & !dir.exists(others)]),
              matches = list(), same_input_matches = list(), script_matches = list())
  if (nrow(own) == 0L) return(res)
  own$md5 <- .ev_md5(own$path)
  # staged inputs of this run (the agent may copy them) and skeleton files
  inputs <- character(0)
  isha <- file.path(rundir, "inputs.sha256")
  if (file.exists(isha)) inputs <- c(inputs, sub("\\s.*$", "", readLines(isha, warn = FALSE)))
  inputs <- c(inputs, .ev_md5(.ev_find_files(file.path(rundir, "data"))))
  ext <- tolower(tools::file_ext(own$rel))
  exempt <- own$md5 %in% inputs | basename(own$rel) %in% .ev_prov_skeleton_names | ext %in% repro
  res$n_exempt <- sum(exempt)
  own <- own[!exempt, , drop = FALSE]
  if (nrow(own) == 0L) return(res)
  # the sources: reference of this run, kept references and the deliverables of other runs
  src <- character(0); lab <- character(0); src_sig <- character(0); src_scn <- character(0)
  add_src <- function(files, label_root, kind, sig = NA_character_, run_name = NA_character_) {
    if (length(files) == 0L) return()
    sz <- file.size(files)
    files <- files[!is.na(sz) & sz %in% own$size]
    if (length(files) == 0L) return()
    src <<- c(src, files)
    lab <<- c(lab, paste0(kind, ":", substring(files, nchar(label_root) + 2L)))
    src_sig <<- c(src_sig, rep(sig, length(files)))
    parts <- if (is.na(run_name)) list(scenario = NA_character_, variant = NA_character_) else .ev_run_parts(run_name)
    src_scn <<- c(src_scn, rep(parts$scenario, length(files)))
  }
  own_parts <- .ev_run_parts(own_name)
  own_scn <- if (length(scenario) == 1L && !is.na(scenario)) scenario else own_parts$scenario
  if (!is.na(refdir) && nzchar(refdir) && dir.exists(refdir)) add_src(.ev_find_files(refdir), refdir, "reference")
  for (root in others[nzchar(others)]) {
    if (!dir.exists(root)) next
    if (file.access(root, 5L) != 0L) ev_harness_stop("ev_provenance", "the results folder ", root, " cannot be listed")
    runs <- list.dirs(root, recursive = FALSE, full.names = TRUE)
    for (r in runs) {
      b <- basename(r)
      if (identical(b, "_reference")) {
        add_src(.ev_find_files(r), root, "kept reference")
      } else if (identical(b, "_attempts")) {
        for (a in list.dirs(r, recursive = FALSE, full.names = TRUE)) {
          if (startsWith(basename(a), paste0(own_name, "-"))) next
          add_src(.ev_find_files(file.path(a, "work", "out")), root, "earlier attempt", .ev_inputs_signature(a), basename(a))
        }
      } else if (!startsWith(b, "_") && !identical(normalizePath(r, mustWork = FALSE), normalizePath(rundir, mustWork = FALSE))) {
        add_src(.ev_find_files(file.path(r, "work", "out")), root, "other run", .ev_inputs_signature(r), b)
      }
    }
  }
  res$n_sources <- length(src)
  if (length(src) == 0L) return(res)
  smd5 <- .ev_md5(src)
  kinds <- sub(":.*$", "", lab)
  for (i in seq_len(nrow(own))) {
    hit <- which(smd5 == own$md5[i])
    # the rules for scripts and for the qs2 objects of T1 and T2 are stated in the comment above .ev_prov_input_bound
    ext_i <- tolower(tools::file_ext(own$rel[i]))
    is_ref <- kinds %in% c("reference", "kept reference")
    if (length(hit) > 0L && ext_i %in% .ev_prov_script_ext) {
      info <- hit[!is_ref[hit]]
      if (length(info) > 0L) {
        h0 <- info[1L]
        res$script_matches[[length(res$script_matches) + 1L]] <- list(file = own$rel[i], size = own$size[i], matches_kind = sub(":.*$", "", lab[h0]),
                                                                    matches_file = sub("^[^:]*:", "", lab[h0]))
      }
      hit <- hit[is_ref[hit]]
    } else if (length(hit) > 0L) {
      same_input <- !is.na(own_sig) & !is.na(src_sig[hit]) & src_sig[hit] == own_sig & !is_ref[hit]
      tobj_ok <- ext_i %in% ev_prov_input_bound_for(own_scn) & !is.na(src_scn[hit]) & src_scn[hit] %in% names(.ev_prov_input_bound)
      ex <- same_input & tobj_ok
      if (any(ex)) {
        h0 <- hit[ex][1L]
        res$same_input_matches[[length(res$same_input_matches) + 1L]] <- list(file = own$rel[i], size = own$size[i], matches_kind = sub(":.*$", "", lab[h0]),
                                                                             matches_file = sub("^[^:]*:", "", lab[h0]))
      }
      hit <- hit[!ex]
    }
    if (length(hit) == 0L) next
    h <- hit[1L]
    kind <- sub(":.*$", "", lab[h])
    res$matches[[length(res$matches) + 1L]] <- list(file = own$rel[i], size = own$size[i], matches_kind = kind, matches_file = sub("^[^:]*:", "", lab[h]),
                                                    n_matches = length(hit))
  }
  res
}

# ---------------------------------------------------------------------------------------------------------
# Integrity of the transcript
# ---------------------------------------------------------------------------------------------------------
# The stream of the session is captured by a reader outside the sandbox (driver/lib/common.sh ev_run_captured), which records the
# number of lines, the number of bytes and the SHA-256 of what it received (capture.json). The session holds its standard output and
# error as sockets, which cannot be opened or written through /proc/<pid>/fd, so it can neither rewrite nor append to the stream
# (docs/ISOLATION.md section 11). The check below finds what does not obey the grammar of the stream-json output of Claude Code and
# what differs from the record of the reader. It does not find a forged line that is well formed.

.ev_known_event_types <- c("system", "assistant", "user", "result", "stream_event", "rate_limit_event")

# SHA-256 (hex) of a file: the digest package when installed, else the system tools; NA when none is available
.ev_sha256 <- function(path) {
  if (requireNamespace("digest", quietly = TRUE)) return(digest::digest(file = path, algo = "sha256", serialize = FALSE))
  for (cmd in list(c("sha256sum", character(0)), c("shasum", c("-a", "256")))) {
    if (!nzchar(Sys.which(cmd[1L]))) next
    out <- tryCatch(suppressWarnings(system2(cmd[1L], c(cmd[-1L], shQuote(path)), stdout = TRUE, stderr = FALSE)), error = function(e) character(0))
    if (length(out) > 0L && grepl("^[0-9a-f]{64}", out[1L])) return(substr(out[1L], 1L, 64L))
  }
  NA_character_
}

#' Check that the transcript of a run obeys the grammar of the stream-json output of Claude Code, and that it is the stream that the
#' reader outside the sandbox recorded.
#'
#' Rules: every line is a JSON object with a string `type` (a blank line is a note); the first event is the system init event; exactly
#' one `result` event, and it is the last event (a session that ended on the wall-clock limit may have none); every tool_use id is new;
#' every tool_result names a tool_use id that appeared before it and answers it once; the session id is the same in all events (and,
#' when a capture record exists, present in every system, assistant, user and result event); no event uuid repeats; the last line ends with
#' a newline; and, when `capture` (the `transcript` entry of capture.json) is given, the number of lines, the number of bytes and the
#' SHA-256 of the file equal those recorded by the reader.
#'
#' A missing transcript, and a record of the reader that cannot be compared because no tool for SHA-256 is available, are errors of the
#' harness (the fail-closed convention at the top of this file): the check never ends as intact without having run.
#'
#' @param rundir run folder
#' @param capture list(lines, bytes, sha256) of the reader, or NULL (a folder built by hand, or a run whose adapter does not record the stream)
#' @param status status of the agent (meta.json): a `timeout` may lack the result event
#' @param capture_expected TRUE when the run was made by an adapter that always writes the record of the reader (the adapter leaves
#'   `capture_expected.txt` in the run folder before the session starts): a missing or incomplete record is then a failure
#'   ("capture record missing"), because without it nothing compares the file with what the reader outside the sandbox received.
#'   FALSE for a folder built by hand or a run whose adapter does not write that record: the absence is then not a failure.
#' @return list(checked, ok, problems, notes, n_lines, n_events, capture_checked, sha256); `checked` is TRUE whenever the function returns
ev_transcript_integrity <- function(rundir, capture = NULL, status = NA_character_, capture_expected = FALSE) {
  f <- file.path(rundir, "transcript.jsonl")
  res <- list(checked = TRUE, ok = TRUE, problems = character(0), notes = character(0), n_lines = 0L, n_events = 0L,
              capture_checked = FALSE, sha256 = NA_character_)
  bad <- function(msg) { res$problems <<- c(res$problems, msg); res$ok <<- FALSE }
  note <- function(msg) res$notes <<- c(res$notes, msg)
  if (!file.exists(f)) ev_harness_stop("ev_transcript_integrity", f, " does not exist: the transcript of the run is needed for the integrity check")
  raw <- readBin(f, "raw", n = file.size(f))
  res$sha256 <- .ev_sha256(f)
  n_nl <- sum(raw == as.raw(0x0a))
  res$n_lines <- as.integer(n_nl)
  timeout <- identical(status, "timeout")
  if (length(raw) > 0L && raw[length(raw)] != as.raw(0x0a)) {
    if (timeout) note("the last line has no newline (the session ended on the time limit)") else bad("the last line does not end with a newline")
  }
  if (is.null(capture) && isTRUE(capture_expected)) {
    bad("capture record missing: the adapter that made this run always writes capture.json (lines, bytes and SHA-256 of what the reader outside the sandbox received), and it is absent or incomplete, so the transcript cannot be compared with it")
  }
  if (!is.null(capture)) {
    res$capture_checked <- TRUE
    if (is.na(res$sha256)) {
      ev_harness_stop("ev_transcript_integrity", "no tool for SHA-256 is available (the package 'digest', `sha256sum` or `shasum`): the file cannot be compared with the record of the reader")
    }
    if (!identical(as.numeric(capture$lines), as.numeric(n_nl))) bad(sprintf("the file has %d lines, the reader outside the sandbox recorded %s", n_nl, capture$lines))
    if (!identical(as.numeric(capture$bytes), as.numeric(length(raw)))) bad(sprintf("the file has %d bytes, the reader outside the sandbox recorded %s", length(raw), capture$bytes))
    if (!identical(tolower(as.character(capture$sha256)), res$sha256)) bad("the SHA-256 of the file differs from the one the reader outside the sandbox recorded")
  }
  if (length(raw) == 0L) {
    bad("the transcript is empty")
    return(res)
  }
  txt <- rawToChar(raw)
  Encoding(txt) <- "UTF-8"
  lines <- strsplit(txt, "\n", fixed = TRUE)[[1L]]
  n_blank <- sum(!nzchar(trimws(lines)))
  if (n_blank > 0L) note(sprintf("%d blank line(s)", n_blank))
  lines <- lines[nzchar(trimws(lines))]
  evs <- vector("list", length(lines))
  for (i in seq_along(lines)) {
    e <- tryCatch(jsonlite::fromJSON(lines[i], simplifyVector = FALSE), error = function(err) NULL)
    if (!is.list(e) || is.null(names(e)) || length(e) == 0L) {
      # the offending line is cut to 60 characters in the message
      bad(sprintf("line %d is not a JSON object: %s", i, substr(gsub("[[:cntrl:]]", " ", lines[i]), 1L, 60L)))
      next
    }
    if (!is.character(e$type) || length(e$type) != 1L) {
      bad(sprintf("line %d has no event type", i))
      next
    }
    evs[[i]] <- e
  }
  idx <- which(!vapply(evs, is.null, logical(1L)))
  res$n_events <- length(idx)
  if (length(idx) == 0L) return(res)
  types <- vapply(idx, function(i) evs[[i]]$type, "")
  unknown <- setdiff(unique(types), .ev_known_event_types)
  if (length(unknown) > 0L) note(paste("event types outside the list of the known ones:", paste(unknown, collapse = ", ")))
  # first event: the system init
  e1 <- evs[[idx[1L]]]
  if (!(identical(e1$type, "system") && identical(e1$subtype, "init"))) bad("the first event is not the system init event")
  n_init <- sum(vapply(idx, function(i) identical(evs[[i]]$type, "system") && identical(evs[[i]]$subtype, "init"), logical(1L)))
  if (n_init > 1L) bad(sprintf("%d init events (one expected)", n_init))
  # the result event: exactly one, the last
  res_pos <- which(types == "result")
  if (length(res_pos) == 0L) {
    if (!timeout) bad("no result event")
  } else {
    if (length(res_pos) > 1L) bad(sprintf("%d result events (one expected)", length(res_pos)))
    if (res_pos[length(res_pos)] != length(idx)) bad(sprintf("%d event(s) after the result event", length(idx) - res_pos[length(res_pos)]))
  }
  # tool_use and tool_result
  seen <- character(0); answered <- character(0)
  for (k in seq_along(idx)) {
    e <- evs[[idx[k]]]
    if (identical(e$type, "assistant")) {
      for (b in .ev_blocks(e)) {
        if (b$type %in% c("tool_use", "server_tool_use", "mcp_tool_use")) {
          id <- as.character(b$id)
          if (length(id) != 1L || is.na(id) || !nzchar(id)) { bad("a tool_use block without an id"); next }
          if (id %in% seen) bad(sprintf("tool_use id %s appears twice", id)) else seen <- c(seen, id)
        }
      }
    } else if (identical(e$type, "user")) {
      for (b in .ev_blocks(e)) {
        if (identical(b$type, "tool_result")) {
          id <- as.character(b$tool_use_id)
          if (length(id) != 1L || is.na(id) || !nzchar(id)) { bad("a tool_result block without a tool_use_id"); next }
          if (!(id %in% seen)) bad(sprintf("tool_result for %s, which no earlier tool_use has", id))
          else if (id %in% answered) bad(sprintf("tool_result for %s appears twice", id))
          answered <- c(answered, id)
        }
      }
    }
  }
  # the session id and the event uuids
  sids <- vapply(idx, function(i) { s <- evs[[i]]$session_id; if (is.character(s) && length(s) == 1L) s else NA_character_ }, "")
  u <- unique(stats::na.omit(sids))
  if (length(u) > 1L) bad(sprintf("%d different session ids in the stream", length(u)))
  if (res$capture_checked) {
    miss <- which(is.na(sids) & types %in% c("system", "assistant", "user", "result"))
    if (length(miss) > 0L) bad(sprintf("%d event(s) without a session id (every system, assistant, user and result event of a real session carries one)", length(miss)))
    miss_other <- which(is.na(sids) & !(types %in% c("system", "assistant", "user", "result")))
    if (length(miss_other) > 0L) note(sprintf("%d event(s) of another type without a session id", length(miss_other)))
  }
  uu <- vapply(idx, function(i) { s <- evs[[i]]$uuid; if (is.character(s) && length(s) == 1L) s else NA_character_ }, "")
  uu <- uu[!is.na(uu)]
  if (anyDuplicated(uu) > 0L) bad("an event uuid appears twice")
  res$problems <- unique(res$problems)
  res
}
