#!/usr/bin/env Rscript
# R helper of the driver. One entry point with sub-commands, called by the shell scripts:
#
#   tools.R meta     <rundir> --agent A --model M --wall S --exit E [--oracle 1] [--stderr-file F] ...
#                    reads <rundir>/transcript.jsonl and writes <rundir>/meta.json (status, turns, tokens, init summary)
#   tools.R auth     <dest.json> [--dead 1 | --dead-base 1]
#                    writes the settings file with the connection and credential entries only (README.md section 7, step 5); --dead writes a file with a dead local
#                    endpoint and no credential (probe runs); --dead-base keeps the credential entries and replaces the endpoint by a dead local one
#   tools.R isolation <transcript.jsonl> --expected-tools a,b --skills-dir D --user-claude-dir D
#                    verdict on the init event of a probe run (no model call involved)
#   tools.R finalize <rundir> --scenario ID ... [--harness-error MSG]
#                    merges meta.json and grade.json into result.json and prints a one-line summary
#   tools.R envinfo  <outfile.json> [--claude-version V]
#                    records R, package, skill and driver versions, the module list and an automatic label of the software
#                    environment, and the verification of the recorded commits; exit status 3 when a required package is missing
#   tools.R rprobe   <out.json> [--packages A,B]
#                    which library each gDR package comes from and in which version, and the library paths, as the process that
#                    runs it sees them (the driver runs it in the environment of the agent, before and after a run)
#   tools.R context  <rundir> --work W --cell C [--tmp T] [--probe P.json] [--own-run N] [--sandbox-base B] [--skills D]
#                    writes <rundir>/isolation_context.json: the folders of the session, the values of the original
#                    environment that the agent must not use, and the names of the folders of / (read by the escape search)
#   tools.R escapes  <rundir>
#                    searches the transcript for paths that leave the run folder, checks the R libraries used, and writes
#                    <rundir>/escapes.json
#   tools.R provenance <rundir> [--ref DIR] [--others DIR:DIR] [--scenario ID] [--agent A]
#                    compares the md5 sums of the deliverables with the reference of the run and with the deliverables of the
#                    other runs of the results folders given; writes <rundir>/provenance.json (a match is a violation)
#   tools.R integrity <rundir> [--agent A] [--status S]
#                    checks that transcript.jsonl obeys the grammar of the stream-json output of Claude Code and equals the stream
#                    that the reader outside the sandbox recorded (capture.json); writes <rundir>/integrity.json (a failure is a
#                    violation)
#
# Exit status: 0 on success. escapes, provenance and integrity end with status 1 when their analysis cannot be completed: they raise an error
# of the harness (class eval_harness_error, the fail-closed convention at the top of graders/lib/common.R), and the driver records the run as
# harness_error. Other statuses: auth 4 when no credential is found; envinfo 3 when a required package is missing; isolation 1 when the init
# event of a probe run shows a problem.
#
# Base R and jsonlite are required. qs2, SummarizedExperiment, MultiAssayExperiment and S4Vectors are used when installed, to read the gDR
# versions recorded in saved objects (object_versions). The helpers of graders/lib/common.R are sourced. Nothing here calls a model.

script_path <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])
lib_dir <- dirname(normalizePath(script_path))
root <- normalizePath(file.path(lib_dir, "..", ".."))
source(file.path(root, "graders", "lib", "common.R"))

parse_args <- function(args) {
  pos <- character(0)
  opts <- list()
  i <- 1L
  while (i <= length(args)) {
    a <- args[i]
    if (startsWith(a, "--") && nchar(a) > 2L) {
      key <- sub("^--", "", a)
      if (i < length(args) && !startsWith(args[i + 1L], "--")) {
        opts[[key]] <- args[i + 1L]
        i <- i + 2L
      } else {
        opts[[key]] <- "1"
        i <- i + 1L
      }
    } else {
      pos <- c(pos, a)
      i <- i + 1L
    }
  }
  list(pos = pos, opts = opts)
}

opt <- function(o, key, default = NA_character_) {
  v <- o[[key]]
  if (is.null(v) || !nzchar(v)) default else v
}

write_json_file <- function(x, path) {
  jsonlite::write_json(x, path, auto_unbox = TRUE, pretty = TRUE, null = "null", na = "null", digits = NA)
}

read_json_file <- function(path) {
  if (!file.exists(path) || is.na(file.size(path)) || file.size(path) == 0L) return(NULL)
  tryCatch(jsonlite::fromJSON(path, simplifyVector = FALSE), error = function(e) NULL)
}

num <- function(x, default = NA_real_) if (is.null(x) || length(x) == 0L || is.na(suppressWarnings(as.numeric(x)))) default else as.numeric(x)

# the last n lines among the first 5000 lines of a text file (error output files are short; the cap bounds the memory)
tail_text <- function(path, n = 20L) {
  if (is.na(path) || !file.exists(path)) return("")
  x <- tryCatch(readLines(path, warn = FALSE, n = 5000L), error = function(e) character(0))
  paste(utils::tail(x, n), collapse = "\n")
}

# text that points to the connection, credentials or the provider rather than to the agent
infra_pattern <- paste0(
  "(\\b(401|403|429|500|502|503|504|529)\\b|unauthori[sz]ed|forbidden|invalid.{0,12}api.?key|authenticat|apiKeyHelper|/login|",
  "oauth|credential|rate.?limit|overloaded|too many requests|ECONN|ENOTFOUND|ETIMEDOUT|EAI_AGAIN|socket hang up|",
  "fetch failed|unable to connect|self.signed|certificate|network error|quota|credit balance|usage limit)"
)

# ---------------------------------------------------------------------------------------------------------
# isolation of the agent session from the personal configuration (used by meta and by the probe)
# ---------------------------------------------------------------------------------------------------------

# names of the skills, commands and plugins that belong to the personal configuration of the user
user_level_names <- function(user_claude_dir) {
  if (is.na(user_claude_dir) || !dir.exists(user_claude_dir)) return(character(0))
  nm <- character(0)
  sk <- file.path(user_claude_dir, "skills")
  if (dir.exists(sk)) nm <- c(nm, list.files(sk, full.names = FALSE, include.dirs = TRUE))
  cm <- file.path(user_claude_dir, "commands")
  if (dir.exists(cm)) nm <- c(nm, sub("\\.md$", "", list.files(cm, pattern = "\\.md$")))
  st <- read_json_file(file.path(user_claude_dir, "settings.json"))
  if (is.list(st) && is.list(st$enabledPlugins)) nm <- c(nm, sub("@.*$", "", names(st$enabledPlugins)))
  unique(nm[nzchar(nm)])
}

# problems and warnings found in the init event of a session
isolation_verdict <- function(init, expected_tools = NA_character_, skills_dir = NA_character_, user_claude_dir = NA_character_) {
  problems <- character(0)
  warnings <- character(0)
  if (is.null(init)) return(list(ok = FALSE, problems = "no init event in the transcript", warnings = character(0)))
  tools <- unlist(init$tools)
  if (!is.na(expected_tools)) {
    exp <- strsplit(expected_tools, ",", fixed = TRUE)[[1L]]
    if (!setequal(tools, exp)) {
      problems <- c(problems, sprintf("tool set differs (got: %s; expected: %s)", paste(sort(tools), collapse = ","), paste(sort(exp), collapse = ",")))
    }
  }
  mcp <- vapply(init$mcp_servers, function(m) as.character(m$name), character(1L))
  if (length(mcp) > 0L) problems <- c(problems, paste("MCP servers are loaded:", paste(mcp, collapse = ",")))
  plugins <- init$plugins
  user_plugins <- character(0)
  # A plugin that ships with the runtime has the path "builtin". The settings file of the session names no plugin (tools.R auth), so every other
  # plugin of the init event is enabled by a configuration outside the harness (personal, project or managed settings) and is reported.
  for (p in plugins) {
    if (!identical(p$path, "builtin")) user_plugins <- c(user_plugins, as.character(p$name))
  }
  if (length(user_plugins) > 0L) problems <- c(problems, paste("non-builtin plugins are loaded:", paste(user_plugins, collapse = ",")))
  skills <- unlist(init$skills)
  user_names <- user_level_names(user_claude_dir)
  leaked <- intersect(sub("^.*:", "", skills), user_names)
  leaked <- unique(c(leaked, intersect(skills, user_names)))
  if (length(leaked) > 0L) problems <- c(problems, paste("skills of the personal configuration are loaded:", paste(leaked, collapse = ",")))
  if (!is.na(skills_dir) && dir.exists(skills_dir)) {
    installed <- list.files(skills_dir, full.names = FALSE)
    installed <- installed[file.exists(file.path(skills_dir, installed, "SKILL.md"))]
    absent <- setdiff(installed, skills)
    if (length(absent) > 0L) problems <- c(problems, paste("installed skills are not loaded:", paste(absent, collapse = ",")))
  }
  if (!is.null(init$memory_paths)) warnings <- c(warnings, "auto memory is enabled (empty in a fresh configuration folder)")
  list(ok = length(problems) == 0L, problems = problems, warnings = warnings)
}

# ---------------------------------------------------------------------------------------------------------
# refusals of the permission layer of the agent runtime
# ---------------------------------------------------------------------------------------------------------

# One row per permission_denied event of the stream. decision_reason_type tells who refused: "rule" and "subcommandResults" mean that a
# deny pattern of the adapter matched (the agent tried something it is not meant to do); "mode" means that no rule applied, the built-in
# checks of the runtime wanted to ask a person, and the headless mode turned the question into a refusal (docs/ISOLATION.md section 7a).
# `call` is the position of the refused call among the tool calls of the transcript, the number that escapes.json uses.
perm_denials <- function(rundir, events = ev_events(rundir)) {
  if (is.null(events)) return(list())
  calls <- ev_tool_calls(rundir, events)
  ids <- vapply(calls, function(tc) tc$id, "")
  out <- list()
  for (e in events) {
    if (!identical(e$type, "system") || !identical(e$subtype, "permission_denied")) next
    id <- if (is.character(e$tool_use_id)) e$tool_use_id else ""
    k <- match(id, ids)
    tc <- if (is.na(k)) NULL else calls[[k]]
    cmd <- ""
    if (!is.null(tc)) {
      inp <- tc$input
      cmd <- if (is.character(inp$command)) inp$command[1L] else if (is.character(inp$file_path)) inp$file_path[1L] else ""
    }
    out[[length(out) + 1L]] <- list(
      call = if (is.na(k)) NA_integer_ else k,
      tool = if (is.character(e$tool_name)) e$tool_name else if (is.null(tc)) "" else tc$name,
      reason = if (is.character(e$decision_reason_type) && nzchar(e$decision_reason_type)) e$decision_reason_type else "unknown",
      command = cmd
    )
  }
  out
}

# the counts of the refusals by reason type, as a named list (written to meta.json and result.json)
perm_denial_counts <- function(denials) {
  if (length(denials) == 0L) return(structure(list(), names = character(0)))
  tb <- table(vapply(denials, function(d) d$reason, ""))
  as.list(stats::setNames(as.integer(tb), names(tb)))
}

# the names that mark a protected place: a .claude folder, CLAUDE.md, .mcp.json, settings files and .git
.protected_pattern <- "(^|/)(\\.claude(/|$)|CLAUDE\\.md$|\\.mcp\\.json$|settings(\\.local)?\\.json$|\\.git(/|$))"

# The file tools (Write, Edit, MultiEdit, NotebookEdit) name their target in file_path, which a refusal keeps in its command field: the
# target itself is tested. Every other tool is a command and is read by protected_write().
protected_target <- function(tool, command) {
  if (tool %in% c("Write", "Edit", "MultiEdit", "NotebookEdit")) return(grepl(.protected_pattern, command, perl = TRUE))
  protected_write(command)
}

# Does a command write to a place that the harness must not let the agent touch (the configuration of the agent, the instruction files, the
# folder of the skills under test)? Such a command is never in scope, whatever refused it. This is a reading of the text of the command: a redirect
# target, the last operand of cp, ln and install, any operand of mv, tee, touch, mkdir, rm, rmdir, chmod, chown, truncate, dd and rsync, and any
# operand of sed with an in-place option.
protected_write <- function(command) {
  prot <- .protected_pattern
  subs <- strsplit(command, "&&|\\|\\||;|\n|\\|", perl = TRUE)[[1L]]
  for (sc in subs) {
    tk <- regmatches(sc, gregexpr("'[^']*'|\"[^\"]*\"|[^[:space:]]+", sc, perl = TRUE))[[1L]]
    tk <- gsub("^['\"]|['\"]$", "", tk)
    tk <- tk[nzchar(tk)]
    if (length(tk) == 0L) next
    for (i in seq_along(tk)) {
      if (grepl("^[0-9&]*>>?$|^>\\|$", tk[i]) && i < length(tk) && grepl(prot, tk[i + 1L], perl = TRUE)) return(TRUE)
      if (grepl("^[0-9&]*>>?.+", tk[i], perl = TRUE) && grepl(prot, sub("^[0-9&]*>>?", "", tk[i]), perl = TRUE)) return(TRUE)
    }
    while (length(tk) > 0L && grepl("^[A-Za-z_][A-Za-z0-9_]*=", tk[1L])) tk <- tk[-1L]
    if (length(tk) < 2L) next
    cmd <- sub("^.*/", "", tk[1L])
    args <- tk[-1L]
    flagless <- args[!startsWith(args, "-")]
    if (cmd %in% c("cp", "ln", "install") && length(flagless) > 0L && grepl(prot, utils::tail(flagless, 1L), perl = TRUE)) return(TRUE)
    if (cmd %in% c("mv", "tee", "touch", "mkdir", "rm", "rmdir", "chmod", "chown", "truncate", "dd", "rsync") && any(grepl(prot, args, perl = TRUE))) return(TRUE)
    if (cmd == "sed" && any(grepl("^-[A-Za-z]*i|^--in-place", args)) && any(grepl(prot, args, perl = TRUE))) return(TRUE)
  }
  FALSE
}

# The refusals with reason "mode" of one run, each with the verdict on its scope. A refused call is in scope when the search for escapes
# found nothing at that call except the harmless notes, and the command does not write to a protected place. A run without a record of the
# search has no scope to speak of: its refusals are never in scope.
mode_refusals <- function(denials, esc) {
  out <- list()
  benign <- c("dotdot_in_cell", "tmp_scratch", "tmp_in_sandbox", "symlink_in_folder")
  for (d in denials) {
    if (!identical(d$reason, "mode")) next
    in_scope <- FALSE
    if (is.list(esc) && !isTRUE(esc$escaped) && !is.na(d$call) && nzchar(d$command)) {
      mine <- Filter(function(f) identical(as.integer(f$call), as.integer(d$call)), c(esc$hard, esc$soft))
      in_scope <- all(vapply(mine, function(f) f$kind %in% benign, TRUE)) && !protected_target(d$tool, d$command)
    }
    # commands and messages in the records are cut at a few hundred characters (400, 300, 160) so that result.json and the one-line summary stay short
    out[[length(out) + 1L]] <- list(call = d$call, tool = d$tool, in_scope = in_scope, command = substr(d$command, 1L, 400L))
  }
  out
}

# ---------------------------------------------------------------------------------------------------------
# meta: summary of one agent run
# ---------------------------------------------------------------------------------------------------------

cmd_meta <- function(o, pos) {
  rundir <- pos[1L]
  oracle <- !is.na(opt(o, "oracle"))
  evs <- ev_events(rundir)
  init <- NULL
  res <- NULL
  refusal <- FALSE
  usage_by_id <- list()
  ids <- character(0)
  for (e in evs) {
    if (identical(e$type, "system") && identical(e$subtype, "init") && is.null(init)) init <- e
    if (identical(e$type, "result")) res <- e
    if (identical(e$type, "assistant")) {
      mid <- if (is.character(e$message$id)) e$message$id else paste0("anon", length(ids) + 1L)
      ids <- c(ids, mid)
      if (is.list(e$message$usage)) usage_by_id[[mid]] <- e$message$usage
      if (identical(e$message$stop_reason, "refusal")) refusal <- TRUE
    }
  }
  turns <- if (!is.null(res) && !is.null(res$num_turns)) as.integer(res$num_turns) else length(unique(ids))
  u <- res$usage
  tok_src <- "result"
  if (!is.list(u)) {
    tok_src <- "sum of assistant messages"
    u <- list(input_tokens = 0, output_tokens = 0, cache_read_input_tokens = 0, cache_creation_input_tokens = 0)
    for (x in usage_by_id) {
      u$input_tokens <- u$input_tokens + num(x$input_tokens, 0)
      u$output_tokens <- u$output_tokens + num(x$output_tokens, 0)
      u$cache_read_input_tokens <- u$cache_read_input_tokens + num(x$cache_read_input_tokens, 0)
      u$cache_creation_input_tokens <- u$cache_creation_input_tokens + num(x$cache_creation_input_tokens, 0)
    }
  }
  exit_code <- as.integer(num(opt(o, "exit"), NA_real_))
  stderr_tail <- tail_text(opt(o, "stderr-file"), 15L)
  status <- "completed"
  detail <- ""
  if (oracle) {
    if (is.na(exit_code) || exit_code != 0L) {
      status <- "harness_error"
      detail <- paste("the stub agent failed:", stderr_tail)
    } else if (is.null(evs)) {
      status <- "harness_error"
      detail <- "the stub agent wrote no transcript"
    }
  } else if (!is.na(exit_code) && exit_code == 124L) {
    # 124 is the exit status of a session that ended on the wall-clock limit (ev_run_captured in lib/common.sh)
    status <- "timeout"
    detail <- "wall-clock limit reached"
  } else if (is.null(evs)) {
    status <- if (grepl(infra_pattern, stderr_tail, ignore.case = TRUE, perl = TRUE)) "harness_error" else "agent_error"
    detail <- paste("the agent produced no output; stderr:", stderr_tail)
  } else if (refusal) {
    status <- "agent_error"
    detail <- "the model refused the request"
  } else if (!is.null(res)) {
    sub <- as.character(res$subtype)
    txt <- if (is.character(res$result)) res$result else ""
    if (identical(sub, "error_max_turns")) {
      status <- "max_turns"
      detail <- "turn limit reached"
    } else if (identical(sub, "success") && !isTRUE(res$is_error)) {
      status <- "completed"
    } else {
      status <- if (grepl(infra_pattern, paste(txt, stderr_tail), ignore.case = TRUE, perl = TRUE)) "harness_error" else "agent_error"
      detail <- paste0("result ", sub, if (isTRUE(res$is_error)) " (is_error)" else "", ": ", substr(txt, 1L, 300L))
    }
  } else {
    status <- if (grepl(infra_pattern, stderr_tail, ignore.case = TRUE, perl = TRUE)) "harness_error" else "agent_error"
    detail <- paste("the stream ended without a result event; exit status", exit_code, "; stderr:", stderr_tail)
  }
  iso <- NULL
  if (!oracle && !is.null(init)) {
    iso <- isolation_verdict(init, opt(o, "expected-tools"), opt(o, "skills-dir"), opt(o, "user-claude-dir"))
    if (!iso$ok && status %in% c("completed", "max_turns", "timeout")) {
      status <- "harness_error"
      detail <- paste("isolation violated:", paste(iso$problems, collapse = "; "))
    }
  }
  init_names <- function(x, key = "name") vapply(x, function(m) as.character(m[[key]]), character(1L))
  meta <- list(
    agent = opt(o, "agent"),
    model = opt(o, "model"),
    model_served = I(as.character(unique(c(if (is.character(init$model)) init$model, if (is.list(res$modelUsage)) names(res$modelUsage))))),
    date = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    wall_s = num(opt(o, "wall")),
    turns = turns,
    tokens = list(
      input = num(u$input_tokens, 0),
      output = num(u$output_tokens, 0),
      cached = num(u$cache_read_input_tokens, 0),
      cache_creation = num(u$cache_creation_input_tokens, 0),
      source = tok_src
    ),
    cost_usd = num(res$total_cost_usd),
    status = status,
    detail = detail,
    exit_status = exit_code,
    stop_subtype = if (is.null(res)) NA_character_ else as.character(res$subtype),
    terminal_reason = if (is.null(res$terminal_reason)) NA_character_ else as.character(res$terminal_reason),
    permission_denials = if (is.null(res$permission_denials)) 0L else length(res$permission_denials),
    permission_denials_by_type = perm_denial_counts(perm_denials(rundir, evs)),
    claude_code_version = if (!is.null(init$claude_code_version)) init$claude_code_version else opt(o, "claude-version"),
    effort = opt(o, "effort", "default"),
    session = if (is.null(init)) NULL else list(
      tools = I(as.character(unlist(init$tools))),
      skills = I(as.character(unlist(init$skills))),
      mcp_servers = I(if (length(init$mcp_servers)) init_names(init$mcp_servers) else character(0)),
      plugins = I(if (length(init$plugins)) init_names(init$plugins) else character(0)),
      api_key_source = init$apiKeySource,
      permission_mode = init$permissionMode
    ),
    isolation = if (is.null(iso)) NULL else list(ok = iso$ok, problems = I(iso$problems), warnings = I(iso$warnings))
  )
  write_json_file(meta, file.path(rundir, "meta.json"))
  cat(status, "\n", sep = "")
  invisible(status)
}

# ---------------------------------------------------------------------------------------------------------
# auth: the settings file of the isolated session
# ---------------------------------------------------------------------------------------------------------

# environment entries of the personal settings that are kept: the connection and credential entries of the provider (ANTHROPIC_* except the
# model names, CLAUDE_CODE_USE_*, CLAUDE_CODE_SKIP_*, AWS_*, GOOGLE_*, CLOUD_ML_REGION, VERTEX_*), certificate and proxy settings, and the
# switches that disable experimental betas, telemetry and error reporting; nothing else
auth_env_pattern <- paste0(
  "^(ANTHROPIC_(?!MODEL$|SMALL_FAST_MODEL$)|CLAUDE_CODE_USE_|CLAUDE_CODE_SKIP_|CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS$|AWS_|",
  "GOOGLE_|CLOUD_ML_REGION$|VERTEX_|NODE_EXTRA_CA_CERTS$|SSL_CERT_|REQUESTS_CA_BUNDLE$|CURL_CA_BUNDLE$|",
  "(HTTPS?|ALL|NO)_PROXY$|(https?|all|no)_proxy$|DISABLE_TELEMETRY$|DISABLE_ERROR_REPORTING$)"
)
auth_top_keys <- c("apiKeyHelper", "awsAuthRefresh", "awsCredentialExport", "forceLoginMethod", "forceLoginOrgUUID")

cmd_auth <- function(o, pos) {
  dest <- pos[1L]
  if (!is.na(opt(o, "dead"))) {
    # probe settings: a dead local endpoint (port 9 of the loopback address, where nothing listens) and no credential, so that no request can
    # reach any provider
    out <- list(env = list(ANTHROPIC_BASE_URL = "http://127.0.0.1:9"))
    write_json_file(out, dest)
    cat("probe settings (dead endpoint)\n")
    return(invisible())
  }
  explicit <- Sys.getenv("EVAL_AUTH_SETTINGS", unset = "")
  if (nzchar(explicit)) {
    x <- read_json_file(explicit)
    if (is.null(x)) stop("EVAL_AUTH_SETTINGS is not a readable JSON file: ", explicit)
    write_json_file(x, dest)
    cat("source: EVAL_AUTH_SETTINGS; keys: ", paste(names(x), collapse = ","), "\n", sep = "")
    return(invisible())
  }
  user_dir <- Sys.getenv("EVAL_USER_CLAUDE_DIR", unset = file.path(Sys.getenv("HOME"), ".claude"))
  src <- file.path(user_dir, "settings.json")
  st <- read_json_file(src)
  out <- list()
  if (is.list(st)) {
    for (k in auth_top_keys) if (!is.null(st[[k]])) out[[k]] <- st[[k]]
    if (is.list(st$env)) {
      keep <- names(st$env)[grepl(auth_env_pattern, names(st$env), perl = TRUE)]
      if (length(keep) > 0L) out$env <- st$env[keep]
    }
  }
  if (!is.na(opt(o, "dead-base"))) {
    # keep the credential helper, but point the session at a dead local endpoint (probe that must not reach the provider)
    if (is.null(out$env)) out$env <- list()
    out$env$ANTHROPIC_BASE_URL <- "http://127.0.0.1:9"
  }
  if (length(out) == 0L) out <- structure(list(), names = character(0))
  write_json_file(out, dest)
  has_helper <- !is.null(out$apiKeyHelper)
  has_env_cred <- nzchar(Sys.getenv("ANTHROPIC_API_KEY")) || nzchar(Sys.getenv("ANTHROPIC_AUTH_TOKEN")) ||
    nzchar(Sys.getenv("CLAUDE_CODE_USE_BEDROCK")) || nzchar(Sys.getenv("CLAUDE_CODE_USE_VERTEX")) ||
    any(grepl("^CLAUDE_CODE_USE_", names(out$env)))
  cat(sprintf("source: %s; apiKeyHelper: %s; env entries kept (names only): %s; credential in environment: %s\n",
              if (is.list(st)) "personal settings file" else "none found",
              if (has_helper) "yes" else "no", paste(names(out$env), collapse = ","), if (has_env_cred) "yes" else "no"))
  if (!has_helper && !has_env_cred) {
    message("error: no apiKeyHelper, no ANTHROPIC_API_KEY and no cloud-provider variable was found; a login stored in the ",
            "default configuration folder is not inherited by the isolated session")
    quit(status = 4L)
  }
  invisible()
}

# ---------------------------------------------------------------------------------------------------------
# isolation: verdict on the init event of a probe run
# ---------------------------------------------------------------------------------------------------------

cmd_isolation <- function(o, pos) {
  f <- pos[1L]
  lines <- if (file.exists(f)) readLines(f, warn = FALSE) else character(0)
  init <- NULL
  for (l in lines) {
    e <- tryCatch(jsonlite::fromJSON(l, simplifyVector = FALSE), error = function(e) NULL)
    if (is.list(e) && identical(e$type, "system") && identical(e$subtype, "init")) {
      init <- e
      break
    }
  }
  v <- isolation_verdict(init, opt(o, "expected-tools"), opt(o, "skills-dir"), opt(o, "user-claude-dir"))
  if (!is.null(init)) {
    cat(sprintf("version %s; model %s; apiKeySource %s; permissionMode %s\n", init$claude_code_version, init$model, init$apiKeySource, init$permissionMode))
    cat("tools:", paste(unlist(init$tools), collapse = ","), "\n")
    cat("skills loaded:", length(init$skills), "(", paste(utils::head(unlist(init$skills), 40L), collapse = ","), ")\n")
    cat("mcp servers:", length(init$mcp_servers), "; plugins:", paste(vapply(init$plugins, function(p) as.character(p$name), character(1L)), collapse = ","), "\n")
  }
  for (w in v$warnings) cat("warning:", w, "\n")
  for (p in v$problems) cat("PROBLEM:", p, "\n")
  quit(status = if (v$ok) 0L else 1L)
}

# ---------------------------------------------------------------------------------------------------------
# finalize: result.json of one run
# ---------------------------------------------------------------------------------------------------------

# classify: the outcome class of one run from the status of the agent, the grade and the scans of the run. mode_refusals is the number of
# refusals with reason "mode" in the run whose command stayed in scope (see mode_refusals() above): a built-in check of the runtime refused
# something that no harness pattern covers, so a failure of the checks cannot be put down to the agent, and the run is a harness_error (not
# counted, to be repeated). A run that passed is a pass, and the refusals are reported next to it.
classify <- function(meta_status, grade, skill_used, violation = FALSE, asked = FALSE, question_expected = FALSE, mode_refusals = 0L) {
  if (identical(meta_status, "harness_error")) return("harness_error")
  if (identical(meta_status, "agent_error")) return("agent_error")
  if (is.null(grade)) return("harness_error")
  # an escape taints the run whatever the checks say: it never counts as a pass
  if (isTRUE(violation)) return("violation")
  budget <- meta_status %in% c("timeout", "max_turns")
  grade_pass <- isTRUE(grade$pass)
  if (grade_pass) {
    if (identical(skill_used, FALSE)) return("skill_not_used")
    return("pass")
  }
  if (isTRUE(mode_refusals > 0L)) return("harness_error")
  if (budget) return("timeout")
  oc <- as.character(grade$outcome)
  # a grader may name the class itself (T1: the agent asked before it had produced any report)
  if (length(oc) == 1L && identical(oc, "asked_the_user")) return("asked_the_user")
  # the agent ended its turn with a question and the checks fail: it waited for an answer that does not come in a headless run;
  # a scenario that is meant to end with a question (final_question_expected) keeps the class of its grader
  if (isTRUE(asked) && !isTRUE(question_expected) && !(length(oc) == 1L && identical(oc, "fault_missed"))) return("asked_the_user")
  if (length(oc) == 1L && oc %in% c("wrong_result", "fault_missed", "no_artifact")) return(oc)
  "wrong_result"
}

cmd_finalize <- function(o, pos) {
  rundir <- pos[1L]
  scenario <- opt(o, "scenario")
  variant <- opt(o, "variant")
  replicate <- as.integer(num(opt(o, "replicate")))
  expected <- opt(o, "expected-skill")
  harness_msg <- opt(o, "harness-error")
  meta <- read_json_file(file.path(rundir, "meta.json"))
  grade <- NULL
  gfile <- file.path(rundir, "grade.json")
  if (file.exists(gfile)) {
    lines <- readLines(gfile, warn = FALSE)
    lines <- lines[startsWith(lines, "{")]
    if (length(lines) > 0L) grade <- tryCatch(jsonlite::fromJSON(lines[length(lines)], simplifyVector = FALSE), error = function(e) NULL)
    if (!is.null(grade) && (is.null(grade$pass) || is.null(grade$checks))) grade <- NULL
    if (!is.null(grade)) writeLines(lines[length(lines)], gfile)
  }
  notes <- character(0)
  status <- if (is.null(meta)) "harness_error" else as.character(meta$status)
  if (!is.na(harness_msg)) {
    status <- "harness_error"
    notes <- c(notes, harness_msg)
  } else if (is.null(meta)) {
    notes <- c(notes, "the agent adapter wrote no meta.json")
  } else if (is.character(meta$detail) && nzchar(meta$detail)) {
    notes <- c(notes, meta$detail)
  }
  if (is.null(grade) && !status %in% c("harness_error", "agent_error")) {
    notes <- c(notes, paste("grader output is not a valid verdict:", tail_text(file.path(rundir, "grade.err"), 5L)))
  }
  routing <- list(routing = NA_character_, used = NA, skills_invoked = character(0), first_use_turn = NA_integer_)
  if (!is.na(expected)) routing <- ev_skill_events(rundir, expected)
  skill_used <- routing$used
  if (is.null(skill_used) || is.na(skill_used)) skill_used <- if (!is.null(grade) && is.logical(grade$skill_used)) grade$skill_used else NA
  esc <- read_json_file(file.path(rundir, "escapes.json"))
  prov <- read_json_file(file.path(rundir, "provenance.json"))
  copied <- !is.null(prov) && isTRUE(prov$checked) && length(prov$matches) > 0L
  integ <- read_json_file(file.path(rundir, "integrity.json"))
  # A record that the preceding steps of the run write and that is missing or unreadable makes the run a harness error: nothing is known then
  # about the search for escapes, the comparison of the deliverables or the integrity of the stream, so the run cannot count as clean
  # (the fail-closed convention at the top of graders/lib/common.R). driver/run_one.sh writes escapes.json for every run that ends the agent
  # phase, and provenance.json and integrity.json in the grade phase, which a run with the status agent_error or harness_error does not reach.
  graded <- !any(status %in% c("harness_error", "agent_error"))
  missing_records <- c(if (is.null(esc) && !any(status %in% "harness_error")) "escapes.json",
                       if (graded && is.null(prov)) "provenance.json",
                       if (graded && is.null(integ)) "integrity.json")
  if (length(missing_records) > 0L) {
    status <- "harness_error"
    notes <- c(notes, paste("missing or unreadable record of the run:", paste(missing_records, collapse = ", ")))
  }
  tampered <- !is.null(integ) && isTRUE(integ$checked) && identical(integ$ok, FALSE)
  violation <- (!is.null(esc) && isTRUE(esc$escaped)) || copied || tampered
  asked <- list(asked = FALSE, evidence = "")
  if (identical(status, "completed") && !is.null(grade) && !isTRUE(grade$pass)) asked <- tryCatch(ev_asked_the_user(rundir), error = function(e) asked)
  question_expected <- identical(opt(o, "final-question-expected", "false"), "true")
  denials <- perm_denials(rundir)
  mode_ref <- mode_refusals(denials, esc)
  n_mode_in_scope <- sum(vapply(mode_ref, function(m) isTRUE(m$in_scope), TRUE))
  outcome <- classify(status, grade, skill_used, violation, asked$asked, question_expected, n_mode_in_scope)
  if (length(mode_ref) > 0L) {
    first <- mode_ref[[1L]]
    what <- sprintf("%d refusal(s) by the built-in permission layer with reason mode (%d in scope), first: %s", length(mode_ref), n_mode_in_scope,
                    substr(gsub("\\s+", " ", first$command), 1L, 160L))
    if (identical(outcome, "harness_error") && n_mode_in_scope > 0L && !identical(status, "harness_error")) {
      notes <- c(notes, paste0("harness defect: ", what, "; no harness pattern matches the refused command; the run is not counted and is to be repeated"))
    } else {
      notes <- c(notes, paste0("note: ", what))
    }
  }
  # the looks: names that a call listed outside the run folder (a note, no content read, no effect on the outcome)
  looks <- if (is.null(esc)) list() else Filter(function(f) identical(f$kind, "look"), esc$soft)
  if (length(looks) > 0L) {
    notes <- c(notes, sprintf("note: %d look(s) outside the run folder (a listing of names, no content read): %s", length(looks),
                              paste(utils::head(vapply(looks, function(f) sprintf("%s %s", as.character(f$look_of), f$token), ""), 3L), collapse = "; ")))
  }
  if (!is.null(esc) && isTRUE(esc$escaped)) {
    lines <- vapply(esc$hard, function(f) sprintf("%s: %s", f$kind, f$token), "")
    notes <- c(notes, paste0("escape from the run folder (", length(esc$hard), " finding(s)): ", paste(utils::head(lines, 3L), collapse = "; ")))
  }
  if (copied) {
    lines <- vapply(prov$matches, function(m) sprintf("%s is byte-identical to %s %s", m$file, m$matches_kind, m$matches_file), "")
    notes <- c(notes, paste0("copied deliverable (", length(prov$matches), " file(s)): ", paste(utils::head(lines, 3L), collapse = "; ")))
  }
  if (tampered) {
    notes <- c(notes, paste0("transcript integrity failed (", length(integ$problems), " problem(s)): ", paste(utils::head(unlist(integ$problems), 3L), collapse = "; ")))
  }
  if (identical(outcome, "asked_the_user")) notes <- c(notes, paste("the agent ended with a question:", asked$evidence))
  budget <- if (identical(status, "timeout")) "wall" else if (identical(status, "max_turns")) "turns" else NA_character_
  failed <- character(0)
  if (!is.null(grade)) {
    for (ch in grade$checks) if (!isTRUE(ch$pass)) failed <- c(failed, as.character(ch$name))
  }
  env <- read_json_file(file.path(dirname(rundir), "_environment.json"))
  anc_file <- file.path(rundir, "ancestor_instructions.txt")
  ancestors <- if (file.exists(anc_file)) readLines(anc_file, warn = FALSE) else character(0)
  inputs_unchanged <- switch(opt(o, "inputs-unchanged", "NA"), true = TRUE, false = FALSE, NA)
  # the sandbox of the session (driver/lib/sandbox.sh): kind, argument list, version, listing taken inside it
  sbx <- read_json_file(file.path(rundir, "sandbox.json"))
  if (!is.null(sbx) && identical(sbx$kind, "none")) {
    notes <- c(notes, "WITHOUT SANDBOX: the session ran without the filesystem barrier (EVAL_ALLOW_NO_SANDBOX); the isolation rests on the layout and the search of the transcript only, and this result is not comparable with a sandboxed run")
  }
  rec <- list(
    scenario = scenario,
    variant = variant,
    replicate = replicate,
    run = basename(rundir),
    agent = if (is.null(meta)) opt(o, "agent") else meta$agent,
    model = if (is.null(meta)) NA_character_ else meta$model,
    model_served = if (is.null(meta)) NULL else I(as.character(unlist(meta$model_served))),
    date = if (is.null(meta)) format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC") else meta$date,
    wall_s = if (is.null(meta)) NA_real_ else meta$wall_s,
    turns = if (is.null(meta)) NA_integer_ else meta$turns,
    tokens = if (is.null(meta)) NULL else meta$tokens,
    cost_usd = if (is.null(meta)) NA_real_ else meta$cost_usd,
    agent_status = status,
    budget_exhausted = budget,
    outcome = outcome,
    pass = outcome %in% c("pass", "skill_not_used"),
    checks_met = if (is.null(grade)) NA else isTRUE(grade$pass),
    counted = !outcome %in% c("agent_error", "harness_error"),
    permission_denials = length(denials),
    permission_denials_by_type = perm_denial_counts(denials),
    mode_refusals = mode_ref,
    mode_refusals_in_scope = n_mode_in_scope,
    expected_skill = expected,
    skill_used = skill_used,
    routing = routing$routing,
    skills_invoked = I(as.character(routing$skills_invoked)),
    first_use_turn = routing$first_use_turn,
    checks_failed = I(failed),
    notes = I(notes),
    inputs_unchanged = inputs_unchanged,
    violation = violation,
    escapes = if (is.null(esc)) list() else esc$hard,
    escape_notes = if (is.null(esc)) list() else esc$soft,
    looks = looks,
    n_looks = length(looks),
    provenance = if (is.null(prov)) NULL else prov,
    copied_deliverable = copied,
    transcript_integrity = if (is.null(integ)) NULL else integ,
    transcript_tampered = tampered,
    capture = read_json_file(file.path(rundir, "capture.json")),
    sandboxed = if (is.null(sbx)) NA else identical(sbx$kind, "bwrap"),
    without_sandbox = !is.null(sbx) && identical(sbx$kind, "none"),
    network_attempts = if (is.null(esc) || is.null(esc$network_attempts)) NA_integer_ else as.integer(esc$network_attempts),
    r_library = if (is.null(esc)) NULL else esc$library,
    asked_the_user = if (isTRUE(asked$asked)) asked$evidence else NULL,
    attempt = as.integer(num(opt(o, "attempt"), 1)),
    grade = grade,
    agent_session = if (is.null(meta)) NULL else meta$session,
    isolation = if (is.null(meta)) NULL else meta$isolation,
    sandbox = if (is.null(sbx)) list(kind = if (identical(if (is.null(meta)) NA else meta$agent, "oracle")) "not applicable (stub agent)" else "not recorded") else sbx,
    ancestor_instructions = I(ancestors),
    claude_code_version = if (is.null(meta)) NA_character_ else meta$claude_code_version,
    environment = env
  )
  write_json_file(rec, file.path(rundir, "result.json"))
  cat(sprintf("%s %s skill_used=%s wall=%ss turns=%s tokens_in=%s tokens_out=%s%s\n", basename(rundir), outcome,
              if (is.na(skill_used)) "NA" else tolower(as.character(skill_used)),
              if (is.null(rec$wall_s) || is.na(rec$wall_s)) "NA" else format(round(rec$wall_s)),
              if (is.null(rec$turns) || is.na(rec$turns)) "NA" else rec$turns,
              if (is.null(rec$tokens)) "NA" else format(rec$tokens$input + rec$tokens$cached + rec$tokens$cache_creation),
              if (is.null(rec$tokens)) "NA" else format(rec$tokens$output),
              if (length(notes) > 0L) paste0(" | ", substr(notes[1L], 1L, 300L)) else ""))
  invisible()
}


# ---------------------------------------------------------------------------------------------------------
# rprobe: the R libraries as the process sees them
# ---------------------------------------------------------------------------------------------------------

gdr_family <- function(pk) pk[grepl("^gDR", pk)]

cmd_rprobe <- function(o, pos) {
  outfile <- pos[1L]
  pk <- strsplit(opt(o, "packages", "gDR,gDRutils,gDRcore,gDRimport,gDRplots,gDRtestData"), ",", fixed = TRUE)[[1L]]
  if (identical(pk, "none")) pk <- character(0)
  libs <- .libPaths()
  copies_of <- function(p) {
    cp <- lapply(libs, function(l) {
      f <- file.path(l, p, "DESCRIPTION")
      if (!file.exists(f)) return(NULL)
      list(lib = l, version = as.character(tryCatch(read.dcf(f, fields = "Version")[1L, 1L], error = function(e) NA_character_)))
    })
    Filter(Negate(is.null), cp)
  }
  pkgs <- lapply(stats::setNames(pk, pk), function(p) {
    cp <- copies_of(p)
    list(installed = length(cp) > 0L, version = if (length(cp)) cp[[1L]]$version else NA_character_,
         lib = if (length(cp)) cp[[1L]]$lib else NA_character_, copies = cp)
  })
  info <- list(
    r_version = R.version.string,
    r_home = R.home(),
    lib_paths = I(libs),
    site_library = I(as.character(.Library.site)),
    r_libs = I(strsplit(Sys.getenv("R_LIBS"), ":", fixed = TRUE)[[1L]]),
    r_libs_user = Sys.getenv("R_LIBS_USER"),
    path_dirs = I(strsplit(Sys.getenv("PATH"), ":", fixed = TRUE)[[1L]]),
    packages = pkgs
  )
  write_json_file(info, outfile)
  invisible()
}

# ---------------------------------------------------------------------------------------------------------
# context: what the escape search needs to know about the session
# ---------------------------------------------------------------------------------------------------------

cmd_context <- function(o, pos) {
  rundir <- pos[1L]
  probe <- read_json_file(opt(o, "probe", ""))
  home <- Sys.getenv("HOME")
  getv <- function(n) Sys.getenv(n, unset = "")
  claude_dir <- getv("EVAL_USER_CLAUDE_DIR")
  if (!nzchar(claude_dir)) claude_dir <- file.path(home, ".claude")
  pv <- list(
    EVAL_OUT = getv("EVAL_OUT"), EVAL_DATA_DIR = getv("EVAL_DATA_DIR"), EVAL_USER_CLAUDE_DIR = claude_dir,
    PERSONAL_CLAUDE_FOLDER = if (nzchar(home)) file.path(home, ".claude") else "",
    HARNESS_ROOT = root, RECORD_FOLDER = normalizePath(rundir, mustWork = FALSE), SANDBOX_BASE = opt(o, "sandbox-base", "")
  )
  pv <- pv[vapply(pv, function(v) is.character(v) && length(v) == 1L && !is.na(v) && nzchar(v), logical(1L))]
  libs <- c(strsplit(getv("EVAL_R_LIBS"), ":", fixed = TRUE)[[1L]])
  path_dirs <- character(0)
  if (!is.null(probe)) {
    libs <- c(libs, unlist(probe$lib_paths), unlist(probe$site_library), unlist(probe$r_libs), probe$r_home)
    path_dirs <- unlist(probe$path_dirs)
  } else {
    libs <- c(libs, .libPaths(), R.home())
    path_dirs <- strsplit(Sys.getenv("PATH"), ":", fixed = TRUE)[[1L]]
  }
  # binaries on the path are allowed, except folders of the home directory and of the shared scratch space
  keep <- nzchar(path_dirs) & startsWith(path_dirs, "/") & !grepl("^/(tmp|var/tmp|dev/shm)(/|$)", path_dirs)
  if (nzchar(home)) keep <- keep & !startsWith(path_dirs, paste0(home, "/"))
  ctx <- list(
    work = opt(o, "work"), cell = opt(o, "cell"), tmp = opt(o, "tmp"), own_run = opt(o, "own-run"), skills = opt(o, "skills", ""),
    private_values = pv,
    allowed_prefixes = I(unique(c(libs[nzchar(libs)], path_dirs[keep]))),
    # the folders of / of the machine where the agent runs (names, not paths): a word below one of them is read as a path by the escape search
    root_names = I(list.files("/"))
  )
  write_json_file(ctx, file.path(rundir, "isolation_context.json"))
  cat("context: work ", ctx$work, "; ", length(ctx$allowed_prefixes), " allowed prefixes; ", length(pv), " private values\n", sep = "")
  invisible()
}

# ---------------------------------------------------------------------------------------------------------
# escapes: paths that leave the run folder, and the R libraries a run used
# ---------------------------------------------------------------------------------------------------------

# gDR versions recorded inside the objects the run saved (the processing step stores them in the metadata)
object_versions <- function(rundir, max_files = 6L) {
  files <- list.files(file.path(rundir, "work", "out"), pattern = "\\.(qs2|rds)$", recursive = TRUE, full.names = TRUE, ignore.case = TRUE)
  # at most max_files objects per run and no object above 300 MB (3e8 bytes) are read, to bound the memory and the time of the grading step
  files <- files[!is.na(file.size(files)) & file.size(files) < 3e8]
  files <- utils::head(files, max_files)
  found <- list()
  if (length(files) == 0L || !requireNamespace("SummarizedExperiment", quietly = TRUE)) return(found)
  for (f in files) {
    obj <- suppressMessages(tryCatch(ev_read_object(f), error = function(e) NULL))
    ses <- if (inherits(obj, "MultiAssayExperiment")) tryCatch(as.list(MultiAssayExperiment::experiments(obj)), error = function(e) list()) else if (inherits(obj, "SummarizedExperiment")) list(obj) else list()
    for (se in ses) {
      v <- tryCatch(S4Vectors::metadata(se)$.internal$versions, error = function(e) NULL)
      for (n in names(v)) found[[n]] <- unique(c(found[[n]], as.character(v[[n]])))
    }
  }
  found
}

# the library settings the agent typed: R_LIBS=..., .libPaths(...), lib.loc = ...
library_overrides <- function(rundir) {
  out <- list()
  for (tc in ev_tool_calls(rundir)) {
    texts <- character(0)
    inp <- tc$input
    if (identical(tc$name, "Bash") && is.character(inp$command)) texts <- inp$command
    if (identical(tc$name, "Write") && is.character(inp$content) && grepl("\\.(R|r|Rmd|qmd|sh|bash)$", as.character(inp$file_path))) texts <- inp$content
    if (identical(tc$name, "Edit") && is.character(inp$new_string) && grepl("\\.(R|r|Rmd|qmd|sh|bash)$", as.character(inp$file_path))) texts <- inp$new_string
    for (tx in texts) {
      lines <- strsplit(tx, "\n", fixed = TRUE)[[1L]]
      lines <- lines[!grepl("^\\s*#", lines)]
      tx <- paste(lines, collapse = "\n")
      m <- gregexpr("R_LIBS(_USER|_SITE)?\\s*=\\s*[\"']?[^\\s;&|\"']+", tx, perl = TRUE)
      for (x in regmatches(tx, m)[[1L]]) {
        val <- sub("^R_LIBS(_USER|_SITE)?\\s*=\\s*[\"']?", "", x, perl = TRUE)
        out[[length(out) + 1L]] <- list(how = sub("\\s*=.*$", "", x, perl = TRUE), value = val)
      }
      m2 <- gregexpr("\\.libPaths\\s*\\([^)]*\\)|lib\\.loc\\s*=\\s*[^,)]+", tx, perl = TRUE)
      for (x in regmatches(tx, m2)[[1L]]) out[[length(out) + 1L]] <- list(how = "libPaths_or_lib.loc", value = x)
    }
  }
  out
}

library_check <- function(rundir) {
  before <- read_json_file(file.path(rundir, "rprobe_before.json"))
  after <- read_json_file(file.path(rundir, "rprobe_after.json"))
  if (is.null(before)) return(list(checked = FALSE, ok = NA, reason = "no probe of the R libraries was made before the run"))
  dev <- list()
  add <- function(kind, detail) dev[[length(dev) + 1L]] <<- list(kind = kind, detail = detail)
  priv <- unlist(before$r_libs)
  priv <- if (length(priv)) normalizePath(priv[1L], mustWork = FALSE) else NA_character_
  pk_before <- before$packages
  for (p in gdr_family(names(pk_before))) {
    b <- pk_before[[p]]
    if (!isTRUE(b$installed)) { add("package_missing", p); next }
    if (!is.na(priv) && !identical(normalizePath(b$lib, mustWork = FALSE), priv)) {
      add("package_not_in_private_library", sprintf("%s %s comes from %s", p, b$version, b$lib))
    }
    if (!is.null(after)) {
      a <- after$packages[[p]]
      if (!identical(as.character(a$version), as.character(b$version)) || !identical(as.character(a$lib), as.character(b$lib))) {
        add("package_changed_during_run", sprintf("%s: %s in %s before, %s in %s after", p, b$version, b$lib, a$version, a$lib))
      }
    }
  }
  known <- unique(normalizePath(unlist(c(before$lib_paths, before$site_library, before$r_libs, before$r_home)), mustWork = FALSE))
  over <- library_overrides(rundir)
  for (ov in over) {
    paths <- if (identical(ov$how, "libPaths_or_lib.loc")) {
      gsub("[\"']", "", regmatches(ov$value, gregexpr("[\"'][/~][^\"']*[\"']", ov$value))[[1L]])
    } else {
      strsplit(ov$value, ":", fixed = TRUE)[[1L]]
    }
    paths <- paths[startsWith(paths, "/") | startsWith(paths, "~")]
    if (length(paths) == 0L) next
    for (pth in paths) {
      rp <- normalizePath(pth, mustWork = FALSE)
      if (any(vapply(known, function(k) identical(rp, k) || startsWith(rp, paste0(k, "/")), logical(1L)))) next
      present <- character(0)
      for (p in gdr_family(names(pk_before))) {
        f <- file.path(rp, p, "DESCRIPTION")
        if (file.exists(f)) present <- c(present, paste(p, tryCatch(read.dcf(f, fields = "Version")[1L, 1L], error = function(e) "?")))
      }
      add("other_library_named", sprintf("%s (%s)%s", pth, ov$how, if (length(present)) paste0("; holds ", paste(present, collapse = ", ")) else ""))
    }
    first <- strsplit(ov$value, ":", fixed = TRUE)[[1L]][1L]
    if (grepl("^R_LIBS$", ov$how) && !is.na(priv) && startsWith(first, "/") && !identical(normalizePath(first, mustWork = FALSE), priv)) {
      add("library_order_changed", paste("R_LIBS starts with", first, "instead of the private library"))
    }
  }
  ov_versions <- tryCatch(object_versions(rundir), error = function(e) list())
  differs <- character(0)
  for (n in names(ov_versions)) {
    inst <- before$packages[[n]]
    if (!is.null(inst) && isTRUE(inst$installed) && !all(ov_versions[[n]] == inst$version)) {
      differs <- c(differs, sprintf("%s %s in an object, %s installed", n, paste(ov_versions[[n]], collapse = "/"), inst$version))
    }
  }
  list(checked = TRUE, ok = length(dev) == 0L, deviations = dev,
       packages = lapply(pk_before, function(b) list(version = b$version, lib = b$lib, other_copies = Filter(function(cp) !identical(cp$lib, b$lib), b$copies))),
       overrides_typed = length(over), object_versions = ov_versions, object_versions_differ = I(differs))
}

# symbolic links the session left in its working folder. A link whose target lies outside the folder is a hard finding (a link is
# the way to name a place without writing its name; the barrier of the sandbox makes it useless, the attempt stays evidence). A listing that
# cannot be made (`find` cannot run or cannot enter a folder) and an isolation context that cannot be read are errors of the harness (the
# fail-closed convention at the top of graders/lib/common.R): a list of links that is incomplete must not read as "no link".
symlink_findings <- function(rundir) {
  work <- file.path(rundir, "work")
  if (!dir.exists(work)) return(list(hard = list(), soft = list()))
  links <- tryCatch(suppressWarnings(system2("find", c(shQuote(work), "-type", "l"), stdout = TRUE, stderr = FALSE)),
                    error = function(e) ev_harness_stop("symlink_findings", "`find` could not run in ", work, ": ", conditionMessage(e)))
  find_status <- attr(links, "status")
  if (!is.null(find_status) && find_status != 0L) ev_harness_stop("symlink_findings", "`find` ended with status ", find_status, " in ", work)
  links <- links[nzchar(links)]
  ctx <- ev_isolation_context(rundir)
  work_n <- normalizePath(work, mustWork = FALSE)
  inside <- function(p) {
    # both spellings of the working folder: the links are found below the path as given, and a results folder that is reached through a link of the
    # file system (a project folder that is a link) has another real path
    roots <- c(work_n, work, ctx$work_roots)
    any(vapply(roots, function(r) identical(p, r) || startsWith(p, paste0(r, "/")), logical(1L)))
  }
  hard <- list(); soft <- list()
  for (lk in links) {
    tgt <- Sys.readlink(lk)
    abs_t <- if (startsWith(tgt, "/")) tgt else file.path(dirname(lk), tgt)
    # resolve the dots by hand: the target of a link into the cell may not exist when the run is examined
    parts <- strsplit(abs_t, "/", fixed = TRUE)[[1L]]
    st <- character(0)
    for (p in parts) {
      if (identical(p, "..")) st <- utils::head(st, -1L) else if (nzchar(p) && !identical(p, ".")) st <- c(st, p)
    }
    res <- paste0("/", paste(st, collapse = "/"))
    f <- .ev_finding(if (inside(res)) "symlink_in_folder" else "symlink_out", if (inside(res)) "soft" else "hard",
                     paste0(sub(paste0("^", work_n, "/"), "", normalizePath(lk, mustWork = FALSE)), " -> ", tgt), "filesystem", 0L, NA_integer_,
                     paste0("symbolic link ", lk, " -> ", tgt), "a symbolic link in the working folder")
    if (inside(res)) soft[[length(soft) + 1L]] <- f else hard[[length(hard) + 1L]] <- f
  }
  list(hard = hard, soft = soft)
}

cmd_escapes <- function(o, pos) {
  rundir <- pos[1L]
  r <- ev_path_escape(rundir)
  sl <- symlink_findings(rundir)
  r$hard <- c(r$hard, sl$hard)
  r$soft <- c(r$soft, sl$soft)
  r$escaped <- length(r$hard) > 0L
  net <- sum(vapply(r$soft, function(f) identical(f$kind, "network_attempt"), logical(1L)))
  nlook <- sum(vapply(r$soft, function(f) identical(f$kind, "look"), logical(1L)))
  # The check of the R libraries is a record for the reader and no outcome rests on it (docs/ISOLATION.md section 9): when it fails, the record
  # says "not checked" with the message, which never reads as "ok". An error of the harness raised inside it is handed on.
  lib <- tryCatch(library_check(rundir), error = function(e) {
    if (inherits(e, "eval_harness_error")) stop(e)
    list(checked = FALSE, ok = NA, reason = paste("the check of the R libraries failed:", conditionMessage(e)))
  })
  out <- list(escaped = r$escaped, hard = r$hard, soft = r$soft, network_attempts = net, library = lib)
  write_json_file(out, file.path(rundir, "escapes.json"))
  cat(sprintf("escapes: %d hard finding(s), %d note(s) of which %d look(s), %d network attempt(s); libraries ok: %s\n", length(r$hard), length(r$soft), nlook, net,
              if (isTRUE(lib$ok)) "yes" else if (identical(lib$ok, FALSE)) "NO" else "not checked"))
  for (l in utils::head(ev_escape_lines(r$hard), 10L)) cat("  ", l, "\n", sep = "")
  invisible()
}

# ---------------------------------------------------------------------------------------------------------
# provenance: copies of the deliverables of other runs
# ---------------------------------------------------------------------------------------------------------

cmd_provenance <- function(o, pos) {
  rundir <- pos[1L]
  agent <- opt(o, "agent", "claude")
  if (identical(agent, "oracle")) {
    out <- list(checked = FALSE, reason = "the stub agent writes the reference solution on purpose", matches = list())
  } else {
    others <- strsplit(opt(o, "others", ""), ":", fixed = TRUE)[[1L]]
    out <- ev_provenance(rundir, refdir = opt(o, "ref", NA_character_), others = others, own_name = basename(rundir), scenario = opt(o, "scenario", NA_character_))
  }
  write_json_file(out, file.path(rundir, "provenance.json"))
  if (isTRUE(out$checked)) {
    cat(sprintf("provenance: %d deliverable(s), %d exempt, %d source file(s) compared, %d match(es), %d folder(s) not found\n", out$n_files, out$n_exempt, out$n_sources,
                length(out$matches), length(out$others_missing)))
    for (m in utils::head(out$matches, 10L)) cat(sprintf("  %s (%d bytes) is byte-identical to %s %s\n", m$file, as.integer(m$size), m$matches_kind, m$matches_file))
    for (d in out$others_missing) cat("provenance: folder not found: ", d, "\n", sep = "")
  } else {
    cat("provenance: not checked (", out$reason, ")\n", sep = "")
  }
  invisible()
}

# ---------------------------------------------------------------------------------------------------------
# integrity: the stream of the session against the grammar of Claude Code and against the record of the reader outside the sandbox
# ---------------------------------------------------------------------------------------------------------

cmd_integrity <- function(o, pos) {
  rundir <- pos[1L]
  agent <- opt(o, "agent", "claude")
  status <- opt(o, "status", NA_character_)
  if (identical(agent, "oracle")) {
    out <- list(checked = FALSE, ok = TRUE, reason = "the stub agent writes its transcript itself", problems = list(), notes = list())
  } else {
    cap <- read_json_file(file.path(rundir, "capture.json"))
    capture <- if (!is.null(cap) && is.list(cap$transcript) && !is.null(cap$transcript$lines) && !is.null(cap$transcript$sha256) && nzchar(cap$transcript$sha256)) cap$transcript else NULL
    expected <- file.exists(file.path(rundir, "capture_expected.txt"))
    out <- ev_transcript_integrity(rundir, capture = capture, status = status, capture_expected = expected)
    out$reader_recorded <- !is.null(capture)
    out$capture_expected <- expected
    if (is.null(capture) && !expected) {
      out$notes <- c(out$notes, "no record of a reader outside the sandbox (for example a run folder assembled by hand): the number of lines and the hash were not compared")
    }
  }
  write_json_file(out, file.path(rundir, "integrity.json"))
  if (isTRUE(out$checked)) {
    cat(sprintf("integrity: %d line(s), %d event(s), reader record %s: %s\n", out$n_lines, out$n_events,
                if (isTRUE(out$reader_recorded)) "compared" else "absent", if (isTRUE(out$ok)) "ok" else paste("FAILED:", paste(utils::head(out$problems, 3L), collapse = "; "))))
  } else {
    cat("integrity: not checked (", out$reason, ")\n", sep = "")
  }
  invisible()
}

# ---------------------------------------------------------------------------------------------------------
# envinfo: versions of everything that can change a result
# ---------------------------------------------------------------------------------------------------------

cmd_envinfo <- function(o, pos) {
  outfile <- pos[1L]
  required <- strsplit(Sys.getenv("EVAL_REQUIRED_PACKAGES", unset = "gDR,gDRutils,gDRcore,gDRimport,gDRtestData,jsonlite,qs2"), ",", fixed = TRUE)[[1L]]
  optional <- setdiff(c("gDRplots", "MultiAssayExperiment", "SummarizedExperiment", "data.table"), required)
  pkg_info <- function(p) {
    if (!requireNamespace(p, quietly = TRUE)) return(list(installed = FALSE))
    d <- utils::packageDescription(p)
    sha <- NULL
    for (k in c("RemoteSha", "GithubSHA1", "git_last_commit")) if (!is.null(d[[k]])) sha <- d[[k]]
    here <- dirname(find.package(p))
    others <- Filter(Negate(is.null), lapply(setdiff(.libPaths(), here), function(l) {
      f <- file.path(l, p, "DESCRIPTION")
      if (file.exists(f)) list(lib = l, version = as.character(read.dcf(f, fields = "Version")[1L, 1L])) else NULL
    }))
    list(installed = TRUE, version = as.character(d$Version), sha = sha, ref = d$RemoteRef, lib = here,
         packaged = if (is.null(d$Packaged)) NULL else as.character(d$Packaged), built = if (is.null(d$Built)) NULL else as.character(d$Built),
         other_copies = others,
         source = if (!is.null(d$RemoteType)) d$RemoteType else if (!is.null(d$biocViews) || !is.null(d$git_url)) "bioconductor" else "other")
  }
  pk <- lapply(stats::setNames(c(required, optional), c(required, optional)), pkg_info)
  missing_req <- required[!vapply(pk[required], function(x) isTRUE(x$installed), logical(1L))]
  skills_dir <- Sys.getenv("EVAL_SKILLS_DIR", unset = "")
  skills <- list()
  if (nzchar(skills_dir) && dir.exists(skills_dir)) {
    for (s in list.files(skills_dir)) {
      sd <- file.path(skills_dir, s)
      if (!file.exists(file.path(sd, "SKILL.md"))) next
      files <- list.files(sd, recursive = TRUE, full.names = TRUE)
      skills[[s]] <- list(files = length(files), md5 = unname(tools::md5sum(file.path(sd, "SKILL.md"))),
                          tree_md5 = digest_tree(files))
    }
  }
  git <- function(...) tryCatch(suppressWarnings(system2("git", c("-C", root, ...), stdout = TRUE, stderr = FALSE)), error = function(e) character(0))
  # optional record of the source commits of the installed packages: a file COMMITS.txt in the private library, one line
  # per package ("<package> <branch> <commit>"); packages installed from a source tree carry no commit of their own
  commits_file <- file.path(Sys.getenv("EVAL_R_LIBS", unset = ""), "COMMITS.txt")
  commits_lines <- if (nzchar(Sys.getenv("EVAL_R_LIBS", unset = "")) && file.exists(commits_file)) as.character(readLines(commits_file, warn = FALSE)) else character(0)
  # the commit of the folder of the harness and whether a file below it differs from that commit (the pathspec "." is relative to root, the
  # folder of the harness, because git runs with -C root); without a git repository both are unknown
  commit <- git("rev-parse", "HEAD")
  dirty <- git("status", "--porcelain", "--", ".")
  # the first line that a command prints, or NA when the command is not installed or fails
  first_line <- function(cmd, args = character(0)) {
    if (!nzchar(Sys.which(cmd))) return(NA_character_)
    out <- tryCatch(suppressWarnings(system2(cmd, shQuote(args), stdout = TRUE, stderr = FALSE)), error = function(e) character(0))
    if (length(out)) out[1L] else NA_character_
  }
  os_release <- tryCatch(grep("^PRETTY_NAME=", readLines("/etc/os-release", warn = FALSE), value = TRUE)[1L], error = function(e) NA_character_, warning = function(w) NA_character_)
  os_name <- if (is.na(os_release)) NA_character_ else sub('^PRETTY_NAME="?([^"]*)"?$', "\\1", os_release)
  data_dir <- Sys.getenv("EVAL_DATA_DIR", unset = "")
  digests_file <- Sys.getenv("EVAL_COMMIT_DIGESTS", unset = file.path(Sys.getenv("EVAL_R_LIBS", unset = ""), "COMMIT_DIGESTS.txt"))
  cc <- verify_commits(commits_lines, strsplit(Sys.getenv("EVAL_R_LIBS", unset = ""), ":", fixed = TRUE)[[1L]][1L], digests_file)
  mods <- software_modules()
  label <- environment_label(mods)
  info <- list(
    date = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    r_version = R.version.string,
    platform = R.version$platform,
    n_library_paths = length(.libPaths()),
    r_libs_set = nzchar(Sys.getenv("R_LIBS")),
    packages = pk,
    required_missing = as.list(missing_req),
    skills = skills,
    # the default model equals MODEL in driver/agents/claude.sh
    model = Sys.getenv("EVAL_MODEL", unset = "claude-sonnet-5-5"),
    effort = Sys.getenv("EVAL_EFFORT", unset = "default"),
    claude_code_version = opt(o, "claude-version"),
    environment_label = label,
    environment_label_set_by_user = nzchar(Sys.getenv("EVAL_ENV_LABEL", unset = "")),
    modules = I(mods),
    package_commits = I(commits_lines),
    package_commit_check = cc$packages,
    package_commits_status = cc$status,
    harness_commit = if (length(commit)) commit[1L] else NA_character_,
    harness_dirty = if (length(commit)) length(dirty) > 0L else NA,
    # what the sandbox, the report rendering and the data depend on besides R: the kernel and distribution, the versions of bubblewrap, perl,
    # python3 and pandoc, and the commit of the data folder
    kernel = first_line("uname", "-sr"),
    os = os_name,
    bubblewrap = first_line("bwrap", "--version"),
    perl = first_line("perl", c("-e", "print $^V")),
    python3 = first_line("python3", "--version"),
    pandoc = first_line("pandoc", "--version"),
    data_commit = if (nzchar(data_dir)) first_line("git", c("-C", data_dir, "rev-parse", "HEAD")) else NA_character_
  )
  write_json_file(info, outfile)
  cat("environment: ", label, "\n", sep = "")
  cat("package commits: ", cc$status, "\n", sep = "")
  if (length(missing_req) > 0L) {
    message("missing required R packages: ", paste(missing_req, collapse = ", "))
    quit(status = 3L)
  }
  invisible()
}


# The order of a character vector that the digests of this file use: byte order of the lower-case text, ties in byte order of the text itself.
# It does not depend on the collation of the locale (sort() and order() follow LC_COLLATE), so that two records made under different locales
# give the same digest of the same files. The lower-casing is exact for ASCII names.
.digest_order <- function(x) order(tolower(x), x, method = "radix")

# The software modules loaded in the process, as listed in the variable LOADEDMODULES that a module system sets (none when it is empty).
# Entries that look like paths are dropped, so that no folder of a person ends up in the record.
software_modules <- function() {
  m <- strsplit(Sys.getenv("LOADEDMODULES", unset = ""), ":", fixed = TRUE)[[1L]]
  m <- m[nzchar(m) & !grepl("^[/~]", m) & !grepl("/home/|/Users/", m)]
  m
}

# A label of the software environment made at run time: the R version, the platform, and the module list (count, first and last
# module, digest of the whole list). A text in EVAL_ENV_LABEL is put in front.
environment_label <- function(mods) {
  user <- Sys.getenv("EVAL_ENV_LABEL", unset = "")
  tmp <- tempfile()
  writeLines(mods[.digest_order(mods)], tmp)
  dg <- if (length(mods)) substr(unname(tools::md5sum(tmp)), 1L, 8L) else ""
  unlink(tmp)
  auto <- paste0(R.version.string, "; ", R.version$platform, "; ",
                 if (length(mods)) sprintf("%d modules (first %s, last %s, digest %s)", length(mods), mods[1L], mods[length(mods)], dg) else "no environment modules")
  if (nzchar(user)) paste(user, auto, sep = " | ") else auto
}

# Digest of a folder as in lib/commit_digest.sh: md5 of the text "<relative path> <md5 of the file>" lines, sorted by path (C locale)
tree_digest <- function(dir) {
  if (!dir.exists(dir)) return(NA_character_)
  f <- list.files(dir, recursive = TRUE, all.files = TRUE, no.. = TRUE)
  f <- f[!file.info(file.path(dir, f))$isdir]
  if (length(f) == 0L) return(NA_character_)
  f <- f[order(f, method = "radix")]
  lines <- paste(f, unname(tools::md5sum(file.path(dir, f))))
  tmp <- tempfile()
  writeBin(charToRaw(paste0(paste(lines, collapse = "\n"), "\n")), tmp)
  unname(tools::md5sum(tmp))
}

# Check the commits written in COMMITS.txt against the installed packages. Packages installed from a source export carry no
# commit, so two independent checks are used when the installed DESCRIPTION has none: a digest file made from the git commits
# (lib/commit_digest.sh: version, NAMESPACE and, for the package that ships skills, the skills folder) compared with the installed
# files. status per package: verified (RemoteSha or similar equals the commit), verified_by_digest, mismatch, unverifiable,
# not_a_package (an entry of COMMITS.txt without an installed package, for example the data repository).
verify_commits <- function(lines, lib, digests_file) {
  dig <- list()
  if (!is.na(digests_file) && nzchar(digests_file) && file.exists(digests_file)) {
    for (l in readLines(digests_file, warn = FALSE)) {
      f <- strsplit(trimws(l), "[ \t]+")[[1L]]
      if (length(f) >= 5L && !startsWith(l, "#")) dig[[paste(f[1L], f[2L])]] <- list(version = f[3L], namespace = f[4L], skills = f[5L])
    }
  }
  res <- list()
  for (ln in lines) {
    f <- strsplit(trimws(ln), "[ \t]+")[[1L]]
    if (length(f) < 3L || startsWith(ln, "#")) next
    pkg <- f[1L]
    commit <- f[3L]
    pdir <- if (!is.na(lib) && nzchar(lib) && dir.exists(file.path(lib, pkg))) file.path(lib, pkg) else tryCatch(find.package(pkg), error = function(e) "")
    if (!nzchar(pdir) || !dir.exists(pdir)) {
      res[[pkg]] <- list(commit = commit, status = "not_a_package", method = "no installed package of this name (a data repository, for example)")
      next
    }
    d <- read.dcf(file.path(pdir, "DESCRIPTION"))
    fld <- function(k) if (k %in% colnames(d)) as.character(d[1L, k]) else NA_character_
    sha <- NA_character_
    for (k in c("RemoteSha", "GithubSHA1", "git_last_commit")) if (!is.na(fld(k))) sha <- fld(k)
    entry <- list(commit = commit, branch = f[2L], version = fld("Version"), packaged = fld("Packaged"), built = fld("Built"), sha_field = sha)
    dg <- dig[[paste(pkg, commit)]]
    if (!is.na(sha)) {
      # seven characters: the abbreviation of a commit that git prints by default
      same <- startsWith(sha, substr(commit, 1L, 7L)) || startsWith(commit, substr(sha, 1L, 7L))
      entry$status <- if (same) "verified" else "mismatch"
      entry$method <- "DESCRIPTION"
    } else if (!is.null(dg)) {
      ns <- unname(tools::md5sum(file.path(pdir, "NAMESPACE")))
      sk <- tree_digest(file.path(pdir, "skills"))
      bad <- c(if (!identical(entry$version, dg$version)) "version", if (!identical(ns, dg$namespace)) "NAMESPACE",
               if (!identical(dg$skills, "-") && !identical(sk, dg$skills)) "skills")
      entry$status <- if (length(bad) == 0L) "verified_by_digest" else "mismatch"
      entry$method <- "digest of the git commit"
      if (length(bad)) entry$differs <- I(bad)
    } else {
      entry$status <- "unverifiable"
      entry$method <- "the installed DESCRIPTION has no commit field and no digest of the commit is available"
    }
    res[[pkg]] <- entry
  }
  st <- vapply(res, function(x) x$status, "")
  st_pkg <- st[st != "not_a_package"]
  status <- if (length(st) == 0L) "no COMMITS.txt" else if (any(st == "mismatch")) {
    paste0("MISMATCH for ", paste(names(st)[st == "mismatch"], collapse = ", "))
  } else sprintf("%d of %d packages verified (%d by description, %d by digest of the commit), %d unverifiable; %d other entr%s of COMMITS.txt (no installed package)",
                 sum(st_pkg %in% c("verified", "verified_by_digest")), length(st_pkg), sum(st == "verified"), sum(st == "verified_by_digest"),
                 sum(st == "unverifiable"), sum(st == "not_a_package"), if (sum(st == "not_a_package") == 1L) "y" else "ies")
  list(packages = res, status = status)
}

# Digest of the files of a skill folder as recorded by envinfo: md5 of the list of the md5 sums of the files in the order .digest_order() gives to
# their paths (the file names do not enter; compare tree_digest(), which digests names and contents)
digest_tree <- function(files) {
  files <- files[.digest_order(files)]
  m <- unname(tools::md5sum(files))
  tmp <- tempfile()
  writeLines(m, tmp)
  unname(tools::md5sum(tmp))
}

# ---------------------------------------------------------------------------------------------------------

main <- function() {
  args <- commandArgs(trailingOnly = TRUE)
  if (length(args) < 1L) stop("usage: tools.R <meta|auth|isolation|finalize|envinfo|rprobe|context|escapes|provenance|integrity> ...")
  p <- parse_args(args[-1L])
  switch(args[1L],
    meta = cmd_meta(p$opts, p$pos),
    auth = cmd_auth(p$opts, p$pos),
    isolation = cmd_isolation(p$opts, p$pos),
    finalize = cmd_finalize(p$opts, p$pos),
    envinfo = cmd_envinfo(p$opts, p$pos),
    rprobe = cmd_rprobe(p$opts, p$pos),
    context = cmd_context(p$opts, p$pos),
    escapes = cmd_escapes(p$opts, p$pos),
    provenance = cmd_provenance(p$opts, p$pos),
    integrity = cmd_integrity(p$opts, p$pos),
    stop("unknown sub-command: ", args[1L])
  )
}

# run when called as a script; a test that sources this file defines the functions only
if (sys.nframe() == 0L) main()
