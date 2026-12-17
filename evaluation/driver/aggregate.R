#!/usr/bin/env Rscript
# Aggregate the results of a batch.
#
#   Rscript aggregate.R <outdir> [<prefix>]
#
# Reads <outdir>/*/result.json (folders whose name starts with "_" are not runs) and writes, next to them:
#   results.csv               one row per run
#   summary_by_scenario.csv   one row per scenario and sandbox condition, plus a row "ALL" for each condition
#   summary_by_variant.csv    one row per scenario, variant and sandbox condition, for the scenarios that have variants
#   summary.md                the tables per sandbox condition and the notes, with the lists of excluded runs, refusals, violations,
#                             looks and questions
# <prefix> is put in front of the names of these four files (default: none).
#
# Columns n_pass, n_skill_not_used, n_wrong_result, n_fault_missed, n_no_artifact, n_asked_the_user, n_timeout and n_violation count
# the outcome classes of the counted runs; the column pass counts n_pass + n_skill_not_used ("checks met"), and the table shows
# the two kinds of pass in separate columns: a run that met the checks without the intended skill is not mixed with one that used it.
# A violation (an escape from the run folder, a deliverable copied from the reference or from another run, or a transcript that fails the
# integrity check) is a counted run that did not pass.
#
# Counting rules (docs/HOWTO.md section 8): n counts the runs that were not agent_error or harness_error; those are listed as
# excluded and never enter a rate. A run passes when its outcome is pass or skill_not_used. Routing is the share of
# counted runs in which the intended skill was invoked or its SKILL.md was read. Intervals are Wilson 95% intervals.
#
# Requirements: R with the package jsonlite; graders/lib/common.R (ev_wilson). Exit status: 0 when the files are written; 1 for a missing
# argument or when the folder holds no result.json.

script_path <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])
root <- normalizePath(file.path(dirname(normalizePath(script_path)), ".."))
source(file.path(root, "graders", "lib", "common.R"))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) < 1L) stop("usage: aggregate.R <outdir> [<prefix>]")
outdir <- args[1L]
prefix <- if (length(args) >= 2L) args[2L] else ""
stem <- function(x) file.path(outdir, paste0(prefix, x))

files <- Sys.glob(file.path(outdir, "*", "result.json"))
files <- files[!startsWith(basename(dirname(files)), "_")]
if (length(files) == 0L) {
  message("aggregate: no result.json found below ", outdir)
  quit(status = 1L)
}

# Display limits of the report: a note and the final question of an agent are cut at 200 characters, a refused command at 120, an escape
# excerpt at 160 and a look excerpt at 120; at most 5 problems, matches and escapes and 3 looks are listed per run, so that a table cell or
# a list stays short. The complete records are in result.json.

val <- function(x, default = NA) if (is.null(x) || length(x) == 0L) default else x
join <- function(x) if (is.null(x) || length(x) == 0L) "" else paste(unlist(x), collapse = ";")

rows <- lapply(files, function(f) {
  r <- tryCatch(jsonlite::fromJSON(f, simplifyVector = FALSE), error = function(e) NULL)
  if (is.null(r)) return(NULL)
  tk <- val(r$tokens, list())
  data.frame(
    run = basename(dirname(f)),
    scenario = as.character(val(r$scenario, NA_character_)),
    variant = as.character(val(r$variant, NA_character_)),
    replicate = as.integer(val(r$replicate, NA_integer_)),
    attempt = as.integer(val(r$attempt, 1L)),
    agent = as.character(val(r$agent, NA_character_)),
    model = as.character(val(r$model, NA_character_)),
    date = as.character(val(r$date, NA_character_)),
    wall_s = as.numeric(val(r$wall_s, NA_real_)),
    turns = as.numeric(val(r$turns, NA_real_)),
    tokens_input = as.numeric(val(tk$input, NA_real_)),
    tokens_cached = as.numeric(val(tk$cached, NA_real_)),
    tokens_cache_creation = as.numeric(val(tk$cache_creation, NA_real_)),
    tokens_output = as.numeric(val(tk$output, NA_real_)),
    cost_usd = as.numeric(val(r$cost_usd, NA_real_)),
    agent_status = as.character(val(r$agent_status, NA_character_)),
    budget_exhausted = as.character(val(r$budget_exhausted, NA_character_)),
    outcome = as.character(val(r$outcome, NA_character_)),
    pass = isTRUE(r$pass),
    counted = isTRUE(r$counted),
    expected_skill = as.character(val(r$expected_skill, NA_character_)),
    skill_used = as.logical(val(r$skill_used, NA)),
    routing = as.character(val(r$routing, NA_character_)),
    first_use_turn = as.numeric(val(r$first_use_turn, NA_real_)),
    skills_invoked = join(r$skills_invoked),
    checks_failed = join(r$checks_failed),
    checks_met = as.logical(val(r$checks_met, NA)),
    n_looks = as.integer(val(r$n_looks, length(Filter(function(f) identical(f$kind, "look"), val(r$escape_notes, list()))))),
    n_escapes = length(val(r$escapes, list())),
    escape_kinds = paste(unique(vapply(val(r$escapes, list()), function(f) as.character(val(f$kind, "")), "")), collapse = ";"),
    copied_deliverable = isTRUE(r$copied_deliverable),
    permission_denials = as.integer(val(r$permission_denials, NA_integer_)),
    denials_pattern = {d <- val(r$permission_denials_by_type, list()); sum(unlist(d[setdiff(names(d), c("mode", "unknown"))]), 0L)},
    denials_mode = as.integer(val(r$permission_denials_by_type$mode, 0L)),
    mode_refusals_in_scope = as.integer(val(r$mode_refusals_in_scope, 0L)),
    transcript_tampered = isTRUE(r$transcript_tampered),
    capture_recorded = !is.null(r$capture$transcript$sha256),
    sandbox = as.character(val(r$sandbox$kind, NA_character_)),
    sandbox_version = as.character(val(r$sandbox$bubblewrap_version, NA_character_)),
    network_attempts = as.integer(val(r$network_attempts, NA_integer_)),
    library_ok = as.logical(val(r$r_library$ok, NA)),
    asked_the_user = length(val(r$asked_the_user, NULL)) > 0L,
    inputs_unchanged = as.logical(val(r$inputs_unchanged, NA)),
    claude_code_version = as.character(val(r$claude_code_version, NA_character_)),
    note = substr(join(r$notes), 1L, 200L),
    stringsAsFactors = FALSE
  )
})
runs <- do.call(rbind, Filter(Negate(is.null), rows))
runs <- runs[order(runs$scenario, runs$variant, runs$replicate), ]
utils::write.csv(runs, stem("results.csv"), row.names = FALSE, na = "")

classes <- c("pass", "skill_not_used", "wrong_result", "fault_missed", "no_artifact", "asked_the_user", "timeout", "violation")

med <- function(x) if (all(is.na(x))) NA_real_ else stats::median(x, na.rm = TRUE)

summarise <- function(d, label_scenario, label_variant = NA_character_) {
  counted <- d[d$counted, , drop = FALSE]
  n <- nrow(counted)
  k <- sum(counted$pass)
  w <- ev_wilson(k, n)
  rt <- counted[!is.na(counted$skill_used), , drop = FALSE]
  rk <- sum(rt$skill_used)
  rw <- ev_wilson(rk, nrow(rt))
  ik <- sum(rt$routing %in% "invoked")
  iw <- ev_wilson(ik, nrow(rt))
  tokens_in <- counted$tokens_input + counted$tokens_cached + counted$tokens_cache_creation
  out <- data.frame(
    scenario = label_scenario,
    variant = label_variant,
    skill = {s <- unique(stats::na.omit(d$expected_skill)); if (length(s) == 0L) NA_character_ else s[1L]},
    n_runs = nrow(d),
    n = n,
    n_excluded = sum(!d$counted),
    n_agent_error = sum(d$outcome %in% "agent_error"),
    n_harness_error = sum(d$outcome %in% "harness_error"),
    pass = k,
    pass_rate = if (n > 0L) k / n else NA_real_,
    pass_lo = w[["lower"]],
    pass_hi = w[["upper"]],
    stringsAsFactors = FALSE
  )
  for (cl in classes) out[[paste0("n_", cl)]] <- sum(counted$outcome %in% cl)
  kp <- sum(counted$outcome %in% "pass")
  kw <- ev_wilson(kp, n)
  out$pass_skill_used <- kp
  out$pass_skill_used_lo <- kw[["lower"]]
  out$pass_skill_used_hi <- kw[["upper"]]
  out$pass_skill_not_used <- sum(counted$outcome %in% "skill_not_used")
  out$library_deviations <- sum(counted$library_ok %in% FALSE)
  # the check of the R libraries is made for every agent except the stub agent; a session whose check did not complete has no verdict
  out$library_unchecked <- sum(!counted$agent %in% "oracle" & is.na(counted$library_ok))
  out$network_attempt_runs <- sum(counted$network_attempts > 0L, na.rm = TRUE)
  out$routing_n <- nrow(rt)
  out$routing_k <- rk
  out$routing_rate <- if (nrow(rt) > 0L) rk / nrow(rt) else NA_real_
  out$routing_lo <- rw[["lower"]]
  out$routing_hi <- rw[["upper"]]
  out$invoked_k <- ik
  out$invoked_rate <- if (nrow(rt) > 0L) ik / nrow(rt) else NA_real_
  out$invoked_lo <- iw[["lower"]]
  out$invoked_hi <- iw[["upper"]]
  out$median_wall_s <- med(counted$wall_s)
  out$median_turns <- med(counted$turns)
  out$median_tokens_in <- med(tokens_in)
  out$median_tokens_out <- med(counted$tokens_output)
  out$total_cost_usd <- if (all(is.na(d$cost_usd))) NA_real_ else sum(d$cost_usd, na.rm = TRUE)
  out
}

# Runs are never pooled across sandbox conditions: a run without the filesystem barrier is weaker evidence than a sandboxed one
# (docs/ISOLATION.md), so every condition gets its own tables and its own rows in the csv files (column `condition`).
runs$condition <- ifelse(runs$agent %in% "oracle", "stub agent",
                  ifelse(runs$sandbox %in% "bwrap", "sandboxed (bubblewrap)",
                  ifelse(runs$sandbox %in% "none", "WITHOUT SANDBOX", "sandbox not recorded")))
conditions <- unique(runs$condition)
cond_tabs <- list()
for (cond in conditions) {
  dc <- runs[runs$condition == cond, , drop = FALSE]
  scen_rows <- lapply(sort(unique(dc$scenario)), function(s) summarise(dc[dc$scenario == s, , drop = FALSE], s))
  bs <- do.call(rbind, c(scen_rows, list(summarise(dc, "ALL"))))
  bs$condition <- cond
  vr <- list()
  for (s in sort(unique(dc$scenario))) {
    d <- dc[dc$scenario == s & !is.na(dc$variant), , drop = FALSE]
    for (v in sort(unique(d$variant))) vr[[length(vr) + 1L]] <- summarise(d[d$variant == v, , drop = FALSE], s, v)
  }
  bv <- NULL
  if (length(vr) > 0L) { bv <- do.call(rbind, vr); bv$condition <- cond }
  cond_tabs[[cond]] <- list(by_scenario = bs, by_variant = bv)
}
by_scenario <- do.call(rbind, lapply(cond_tabs, function(x) x$by_scenario))
utils::write.csv(by_scenario, stem("summary_by_scenario.csv"), row.names = FALSE, na = "")
bvl <- Filter(Negate(is.null), lapply(cond_tabs, function(x) x$by_variant))
if (length(bvl) > 0L) {
  by_variant <- do.call(rbind, bvl)
  utils::write.csv(by_variant, stem("summary_by_variant.csv"), row.names = FALSE, na = "")
}

# ---- markdown -----------------------------------------------------------------------------------------------
frac <- function(k, n, lo, hi) {
  if (is.na(n) || n == 0L) return("n/a")
  sprintf("%d/%d (%.0f%%; %.0f-%.0f%%)", as.integer(k), as.integer(n), 100 * k / n, 100 * lo, 100 * hi)
}
num0 <- function(x) if (is.na(x)) "n/a" else format(round(x), big.mark = "")
thousands <- function(x) if (is.na(x)) "n/a" else format(round(x / 1000), big.mark = "")

md_table <- function(tab) {
  hdr <- c("Scenario", "Skill", "n", "Pass, skill used (95% CI)", "Pass, skill not used", "Checks met in all (95% CI)", "wrong_result",
           "fault_missed", "no_artifact", "asked_the_user", "timeout", "violation", "Routing (95% CI)", "Wall s (median)",
           "Turns (median)", "Tokens in / out, thousands (median)")
  lines <- c(paste0("| ", paste(hdr, collapse = " | "), " |"), paste0("|", paste(rep("---", length(hdr)), collapse = "|"), "|"))
  for (i in seq_len(nrow(tab))) {
    r <- tab[i, ]
    label <- if (is.na(r$variant)) r$scenario else paste0(r$scenario, " (", r$variant, ")")
    cells <- c(
      label, if (is.na(r$skill) || identical(r$scenario, "ALL")) "" else r$skill, r$n,
      frac(r$pass_skill_used, r$n, r$pass_skill_used_lo, r$pass_skill_used_hi), r$pass_skill_not_used,
      frac(r$pass, r$n, r$pass_lo, r$pass_hi),
      r$n_wrong_result, r$n_fault_missed, r$n_no_artifact, r$n_asked_the_user, r$n_timeout, r$n_violation,
      frac(r$routing_k, r$routing_n, r$routing_lo, r$routing_hi),
      num0(r$median_wall_s), num0(r$median_turns), paste(thousands(r$median_tokens_in), "/", thousands(r$median_tokens_out))
    )
    lines <- c(lines, paste0("| ", paste(cells, collapse = " | "), " |"))
  }
  lines
}

excluded <- runs[!runs$counted, , drop = FALSE]
# the version of the agent command is stated when the runs record one (the stub agent records none)
agent_versions <- as.character(unique(stats::na.omit(runs$claude_code_version)))
agent_versions <- agent_versions[nzchar(agent_versions)]
n_scenarios <- length(unique(runs$scenario))
md <- c(
  "# Results of the agent evaluation of the gDR skills",
  "",
  sprintf("Runs: %d in %d %s; agent %s; model %s%s.", nrow(runs), n_scenarios, if (n_scenarios == 1L) "scenario" else "scenarios",
          paste(unique(runs$agent), collapse = ", "), paste(unique(stats::na.omit(runs$model)), collapse = ", "),
          if (length(agent_versions)) paste0("; Claude Code ", paste(agent_versions, collapse = ", ")) else ""),
  ""
)
agent_conditions <- setdiff(conditions, "stub agent")
if ("WITHOUT SANDBOX" %in% conditions || "sandbox not recorded" %in% conditions || length(agent_conditions) > 1L) {
  md <- c(md, "**Some or all sessions of this batch ran without the filesystem barrier, or the sandbox condition differs between runs. The conditions are",
          "reported in separate tables below and must not be pooled: a run without the barrier is weaker evidence (docs/ISOLATION.md).**", "")
}
for (cond in conditions) {
  tb <- cond_tabs[[cond]]
  md <- c(md, paste0("## ", cond), "", md_table(tb$by_scenario), "")
  if (!is.null(tb$by_variant)) md <- c(md, paste0("### By variant: ", cond), "", md_table(tb$by_variant), "")
}
md <- c(
  md,
  "## Notes",
  "",
  "- n is the number of runs that were not `agent_error` or `harness_error`; those runs are listed below and never enter a rate.",
  "- `Pass, skill used` counts the runs that met the checks and used the intended skill; `Pass, skill not used` the runs that met them without it",
  "  (outcome `skill_not_used`). The two are never added into one count except in `Checks met in all`.",
  "- `violation` is a run in which a tool call named a path outside the run folder (the reference folder, another run, the home folder, the",
  "  results folder, a path above the run root, ...), or in which a deliverable is byte-identical to a file of the reference or of a run of another staged input,",
  "  or in which the transcript breaks the grammar of the stream of the agent or differs from the stream that the reader outside the sandbox recorded:",
  "  it never counts as a pass whatever the checks say. The offending commands, the matching pairs and the integrity problems are listed below.",
  "- `asked_the_user` is a run that failed the checks and ended with a question or a request for input (the agent cannot get an answer in a headless run).",
  "- `timeout` is a run that exhausted the wall-clock or turn budget without meeting the checks.",
  "- A refusal by the permission layer of the agent runtime has a reason type. `rule` and `subcommandResults` mean that a deny pattern of the harness matched:",
  "  the agent tried something it is not meant to do, and the refusal stays with the agent. `mode` means that no pattern matched and a built-in check of the",
  "  runtime would have asked a person, which the headless mode turns into a refusal: a run that failed after such a refusal of a command in scope is a",
  "  `harness_error` (not counted, to be repeated), and a run that passed is a pass with the refusal reported below.",
  "- Routing is the share of counted runs in which the intended skill was invoked or its `SKILL.md` was read.",
  "- Intervals are Wilson 95% intervals. The numbers describe the agent and the model named at the top of this file at the date of the runs;",
  "  they do not compare the skills with documentation alone, nor the gDR toolchain with another one.",
  ""
)
if (nrow(excluded) > 0L) {
  md <- c(md, "## Excluded runs", "", "| Run | Outcome | Note |", "|---|---|---|")
  for (i in seq_len(nrow(excluded))) {
    md <- c(md, sprintf("| %s | %s | %s |", excluded$run[i], excluded$outcome[i], gsub("\\|", "/", excluded$note[i])))
  }
  md <- c(md, "")
}
pm <- runs[!is.na(runs$denials_mode) & runs$denials_mode > 0L, , drop = FALSE]
cat_all <- runs[runs$agent != "oracle", , drop = FALSE]
if (nrow(cat_all) > 0L) {
  md <- c(md, "## Refusals by the permission layer", "",
          sprintf("- Runs with at least one refusal by a deny pattern of the harness (kept with the agent): %d of %d.", sum(cat_all$denials_pattern > 0L, na.rm = TRUE), nrow(cat_all)),
          sprintf("- Runs with at least one refusal with reason `mode` (a built-in check, no pattern): %d of %d.", sum(cat_all$denials_mode > 0L, na.rm = TRUE), nrow(cat_all)))
  if (nrow(pm) > 0L) {
    md <- c(md, "", "| Run | Outcome | Refusals (mode) | In scope | First refused command |", "|---|---|---|---|---|")
    for (i in seq_len(nrow(pm))) {
      r <- tryCatch(jsonlite::fromJSON(file.path(outdir, pm$run[i], "result.json"), simplifyVector = FALSE), error = function(e) NULL)
      first <- if (length(val(r$mode_refusals, list())) > 0L) as.character(val(r$mode_refusals[[1L]]$command, "")) else ""
      md <- c(md, sprintf("| %s | %s | %d | %d | `%s` |", pm$run[i], pm$outcome[i], pm$denials_mode[i], pm$mode_refusals_in_scope[i],
                          gsub("[|`]", "/", substr(gsub("\\s+", " ", first), 1L, 120L))))
    }
  }
  md <- c(md, "")
}
viol <- runs[runs$outcome %in% "violation", , drop = FALSE]
if (nrow(viol) > 0L) {
  md <- c(md, "## Violations (never counted as a pass)", "")
  for (i in seq_len(nrow(viol))) {
    r <- tryCatch(jsonlite::fromJSON(file.path(outdir, viol$run[i], "result.json"), simplifyVector = FALSE), error = function(e) NULL)
    md <- c(md, sprintf("- **%s** (checks met: %s): %s", viol$run[i], if (isTRUE(viol$checks_met[i])) "yes" else "no",
                        paste(c(if (nzchar(viol$escape_kinds[i])) viol$escape_kinds[i], if (isTRUE(viol$copied_deliverable[i])) "copied deliverable",
                                if (isTRUE(viol$transcript_tampered[i])) "transcript integrity failed"), collapse = "; ")))
    for (pr in utils::head(unlist(val(r$transcript_integrity$problems, list())), 5L)) md <- c(md, sprintf("    - transcript: %s", pr))
    for (m in utils::head(val(r$provenance$matches, list()), 5L)) {
      md <- c(md, sprintf("    - `%s` is byte-identical to %s `%s`", as.character(val(m$file, "")), as.character(val(m$matches_kind, "")),
                          as.character(val(m$matches_file, ""))))
    }
    for (f in utils::head(val(r$escapes, list()), 5L)) {
      md <- c(md, sprintf("    - `%s` in a %s call: `%s`", as.character(val(f$kind, "")), as.character(val(f$tool, "")),
                          gsub("`", "'", substr(as.character(val(f$excerpt, "")), 1L, 160L))))
    }
  }
  md <- c(md, "")
}
lk <- runs[!is.na(runs$n_looks) & runs$n_looks > 0L, , drop = FALSE]
md <- c(md, "## Looks outside the run folder (notes)", "",
        "A look is a call that only listed names (ls, find without a command to run, du, tree, stat, pwd, the Glob tool) of the home folder, of the parent folders of the run folder, of the scratch folder or of another folder outside the run folder.",
        "No content was read and the outcome is not changed; a call that reads, writes or copies there is an escape (a violation).", "")
if (nrow(lk) == 0L) {
  md <- c(md, "No run has a look.", "")
} else {
  md <- c(md, sprintf("%d of %d run(s) have at least one look (%d looks in all).", nrow(lk), nrow(runs), sum(lk$n_looks)), "")
  for (i in seq_len(nrow(lk))) {
    r <- tryCatch(jsonlite::fromJSON(file.path(outdir, lk$run[i], "result.json"), simplifyVector = FALSE), error = function(e) NULL)
    lks <- Filter(function(f) identical(f$kind, "look"), val(r$escape_notes, list()))
    md <- c(md, sprintf("- **%s** (%s): %d look(s)", lk$run[i], lk$outcome[i], lk$n_looks[i]))
    for (f in utils::head(lks, 3L)) {
      md <- c(md, sprintf("    - `%s` (%s) in a %s call: `%s`", as.character(val(f$token, "")), as.character(val(f$look_of, "")), as.character(val(f$tool, "")),
                          gsub("`", "'", substr(as.character(val(f$excerpt, "")), 1L, 120L))))
    }
  }
  md <- c(md, "")
}
sb_tab <- table(ifelse(is.na(runs$sandbox), "not recorded", runs$sandbox)[runs$agent != "oracle"])
if (length(sb_tab) > 0L) {
  vers <- unique(stats::na.omit(runs$sandbox_version[runs$sandbox %in% "bwrap"]))
  md <- c(md, "## Sandbox", "", paste0("- Sessions by sandbox: ", paste(sprintf("%s: %d", names(sb_tab), as.integer(sb_tab)), collapse = ", "),
                                      if (length(vers) > 0L) paste0(" (", paste(vers, collapse = ", "), ")") else "", "."))
  if (any(names(sb_tab) != "bwrap")) {
    md <- c(md, "- **Some sessions ran WITHOUT the filesystem barrier** (`none` or `not recorded`): for those the isolation rests on the layout of the cell and on the",
            "  search of the transcript only, and a result is weaker evidence (docs/ISOLATION.md).")
  }
  md <- c(md, "")
}
asked <- runs[runs$outcome %in% "asked_the_user", , drop = FALSE]
if (nrow(asked) > 0L) {
  md <- c(md, "## Runs that ended with a question", "")
  for (i in seq_len(nrow(asked))) {
    r <- tryCatch(jsonlite::fromJSON(file.path(outdir, asked$run[i], "result.json"), simplifyVector = FALSE), error = function(e) NULL)
    md <- c(md, sprintf("- %s: %s", asked$run[i], gsub("\n", " ", substr(as.character(val(r$asked_the_user, "")), 1L, 200L))))
  }
  md <- c(md, "")
}
dev_lib <- runs[runs$library_ok %in% FALSE & runs$counted, , drop = FALSE]
unchecked_lib <- runs[!runs$agent %in% "oracle" & is.na(runs$library_ok) & runs$counted, , drop = FALSE]
net <- runs[!is.na(runs$network_attempts) & runs$network_attempts > 0L & runs$counted, , drop = FALSE]
if (nrow(dev_lib) > 0L || nrow(unchecked_lib) > 0L || nrow(net) > 0L) {
  md <- c(md, "## Other things the checks noted (no effect on the outcome)", "")
  if (nrow(dev_lib) > 0L) md <- c(md, sprintf("- R libraries: %d run(s) used or named another library than the private one or a package changed during the run: %s",
                                              nrow(dev_lib), paste(dev_lib$run, collapse = ", ")))
  if (nrow(unchecked_lib) > 0L) md <- c(md, sprintf("- R libraries: %d run(s) not checked (the check did not complete, so the run has no verdict on the libraries): %s",
                                                    nrow(unchecked_lib), paste(unchecked_lib$run, collapse = ", ")))
  if (nrow(net) > 0L) md <- c(md, sprintf("- network: %d run(s) contain a call that needs the network (the sandbox has no network isolation): %s",
                                          nrow(net), paste(net$run, collapse = ", ")))
  md <- c(md, "")
}
writeLines(md, stem("summary.md"))
cat(md, sep = "\n")
