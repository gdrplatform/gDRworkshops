# Tests of the export of a record: driver/export_record.sh on toy runs (substitution of the files, the digests of the stream, the final message, the
# skills, the index and the tables, the checks that stop an export, determinism) and driver/record_tables.R (--write and --check).
# Usage: Rscript test_record_tables.R      (exit status 0 when every test passes)
# Inputs: driver/export_record.sh, driver/record_tables.R, driver/lib/record_files.R, driver/lib/record_sanitise.pl, driver/lib/tools.R and
# graders/lib/common.R; bash and perl. The runs are toy run folders made in a temporary folder (no model, no gDR package, no site file).

source(file.path(dirname(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])), "tools.R"))

driver <- file.path(root, "driver")
export_sh <- file.path(driver, "export_record.sh")
tables_r <- file.path(driver, "record_tables.R")

n_fail <- 0L
n_test <- 0L
expect <- function(name, cond) {
  n_test <<- n_test + 1L
  ok <- isTRUE(cond)
  if (!ok) n_fail <<- n_fail + 1L
  cat(sprintf("%s  %s\n", if (ok) "ok  " else "FAIL", name))
}

work <- tempfile("record_test_")
dir.create(work)
Sys.setenv(EVAL_SITE_ENV = "/nonexistent")
for (v in c("EVAL_EXPORT_MASK", "EVAL_EXPORT_RULES", "EVAL_EXPORT_FORBID", "EVAL_R_LIBS")) Sys.unsetenv(v)

# ---- toy runs ------------------------------------------------------------------------------------------------------------
wj <- function(x, path) write_json_file(x, path)
md5_of <- function(f) unname(tools::md5sum(f))
SKILL_TEXT <- c("# Toy skill", "", "Use it for toy tasks.")

# a run folder in the form that run_one.sh leaves it, for the files that the export reads; `acct` is the private account name of the toy site
make_run <- function(results, name, scenario, replicate, outcome = "pass", skill_used = TRUE, final_text = "Done: the table is in /home/acct/work/out/table.csv", checks_pass = c(TRUE, TRUE)) {
  d <- file.path(results, name)
  dir.create(file.path(d, "skills_installed", "zz_toy"), recursive = TRUE)
  dir.create(file.path(d, "work", "out"), recursive = TRUE)
  dir.create(file.path(d, "data"), recursive = TRUE)
  writeLines("secret deliverable text with /home/other/x", file.path(d, "work", "out", "table.csv"))
  writeLines(SKILL_TEXT, file.path(d, "skills_installed", "zz_toy", "SKILL.md"))
  tree <- digest_tree(file.path(d, "skills_installed", "zz_toy", "SKILL.md"))
  sid <- "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
  ev <- c(
    sprintf('{"type":"system","subtype":"init","cwd":"/tmp/job.17/gdr-eval-sandbox-17/c.AbCdEfGhIjKl/work","session_id":"%s","uuid":"ffffffff-0000-4111-8222-333333333333","model":"m"}', sid),
    sprintf('{"type":"assistant","message":{"id":"msg_vrtx_0123456789abcdefghijklmn","role":"assistant","content":[{"type":"thinking","thinking":"","signature":"AbC123xyz"},{"type":"tool_use","id":"toolu_vrtx_ABCDEFGHIJKLMNOPQRSTUVWX","name":"Skill","input":{"skill":"zz_toy"}}]},"parent_tool_use_id":null,"session_id":"%s","uuid":"b7b4cc3a-1111-4111-8111-aaaaaaaaaaaa"}', sid),
    sprintf('{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_vrtx_ABCDEFGHIJKLMNOPQRSTUVWX","content":"Launching skill: zz_toy; user acct, group grp1"}]},"parent_tool_use_id":null,"session_id":"%s","uuid":"b7b4cc3a-2222-4222-8222-bbbbbbbbbbbb"}', sid),
    sprintf('{"type":"assistant","message":{"id":"msg_vrtx_0123456789abcdefghijklmo","role":"assistant","content":[{"type":"text","text":"%s"}]},"parent_tool_use_id":null,"session_id":"%s","uuid":"b7b4cc3a-3333-4333-8333-cccccccccccc"}', final_text, sid),
    sprintf('{"type":"result","subtype":"success","is_error":false,"num_turns":2,"result":"%s","session_id":"%s","total_cost_usd":0.5,"uuid":"b7b4cc3a-4444-4444-8444-dddddddddddd"}', final_text, sid))
  tf <- file.path(d, "transcript.jsonl")
  writeLines(ev, tf)
  raw <- readBin(tf, "raw", file.size(tf))
  tr <- list(file = "transcript.jsonl", lines = sum(raw == as.raw(0x0a)), bytes = length(raw), sha256 = .ev_sha256(tf))
  cap <- list(mode = "socket pairs", stdin = "/dev/null", readers = "outside the sandbox", transcript = tr,
              stderr = list(file = "agent.stderr", lines = 0L, bytes = 0L, sha256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"))
  integ <- list(checked = TRUE, ok = TRUE, problems = list(), notes = list(), n_lines = tr$lines, n_events = tr$lines, capture_checked = TRUE, sha256 = tr$sha256,
                reader_recorded = TRUE, capture_expected = TRUE)
  wj(cap, file.path(d, "capture.json"))
  wj(integ, file.path(d, "integrity.json"))
  writeLines("the request of the toy run", file.path(d, "prompt.txt"))
  writeLines("args: --model m\nenvironment entries removed (names): EVAL_OUT", file.path(d, "agent_command.txt"))
  wj(list(status = "completed", effort = "default", model = "m", model_served = list("m")), file.path(d, "meta.json"))
  checks <- lapply(seq_along(checks_pass), function(i) list(name = paste("check", i), pass = checks_pass[i], detail = if (i == 1L) "see /home/acct/x? no: detail text, an en dash \u2013 and an ellipsis \u2026" else ""))
  wj(list(scenario = scenario, variant = NULL, pass = all(checks_pass), outcome = "pass", checks = checks, skill_used = skill_used), file.path(d, "grade.json"))
  wj(list(escaped = FALSE, hard = list(), soft = list(list(kind = "tmp_in_sandbox", token = "/tmp/job.17/gdr-eval-sandbox-17/c.AbCdEfGhIjKl/x"))), file.path(d, "escapes.json"))
  wj(list(work = "/tmp/job.17/gdr-eval-sandbox-17/c.AbCdEfGhIjKl/work", own_run = name,
          private_values = list(EVAL_OUT = "/scratch/acct/out", HARNESS_ROOT = "/home/acct/gdr/evaluation", EVAL_DATA_DIR = "/home/acct/gdrw",
                                EVAL_USER_CLAUDE_DIR = "/home/acct/.claude", RECORD_FOLDER = paste0("/scratch/acct/out/", name), SANDBOX_BASE = "/tmp/job.17/gdr-eval-sandbox-17")),
     file.path(d, "isolation_context.json"))
  wj(list(kind = "bwrap", bubblewrap_version = "bubblewrap 0.4.0", arguments = list("--ro-bind", "/home/acct/lib", "/home/acct/lib"), probe = list("home: /home/acct")), file.path(d, "sandbox.json"))
  wj(list(checked = TRUE, n_files = 1L, matches = list()), file.path(d, "provenance.json"))
  wj(list(path_dirs = list("/home/acct/lib"), packages = list()), file.path(d, "rprobe_before.json"))
  wj(list(path_dirs = list("/home/acct/lib"), packages = list()), file.path(d, "rprobe_after.json"))
  writeLines("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  ./.staged", file.path(d, "inputs.sha256"))
  writeLines("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  ./.staged", file.path(d, "inputs_after.sha256"))
  env <- list(r_version = "R version 4.5.0", platform = "x86_64-pc-linux-gnu",
              packages = list(gDR = list(installed = TRUE, version = "1.0.0", source = "bioconductor", lib = "/home/acct/lib")),
              skills = list(zz_toy = list(files = 1L, md5 = md5_of(file.path(d, "skills_installed", "zz_toy", "SKILL.md")), tree_md5 = tree)),
              package_commit_check = list(gDR = list(commit = "abc123", status = "verified")), modules = list("A/1", "B/2"),
              environment_label = "R version 4.5.0; x86_64-pc-linux-gnu; 2 modules (first A/1, last B/2, digest ab12)")
  wj(list(scenario = scenario, variant = NULL, replicate = replicate, run = name, agent = "claude", model = "m", model_served = list("m"), date = sprintf("2026-01-0%dT10:00:00Z", replicate),
          wall_s = 40L, turns = 2L, tokens = list(input = 10L, output = 20L, cached = 30L, cache_creation = 5L), cost_usd = 0.5, agent_status = "completed",
          outcome = outcome, pass = identical(outcome, "pass"), counted = TRUE, expected_skill = "gdr_toy", skill_used = skill_used,
          routing = if (skill_used) "invoked" else "none", first_use_turn = 1L, escapes = list(), n_looks = 0L, copied_deliverable = FALSE, inputs_unchanged = TRUE,
          capture = cap, transcript_integrity = integ, sandbox = list(kind = "bwrap", bubblewrap_version = "bubblewrap 0.4.0"), claude_code_version = "9.9.9", environment = env),
     file.path(d, "result.json"))
  invisible(d)
}

run_export <- function(args, env = character(0)) {
  out <- suppressWarnings(system2("bash", c(export_sh, args), stdout = TRUE, stderr = TRUE, env = c("LC_ALL=C", env)))
  list(status = if (is.null(attr(out, "status"))) 0L else attr(out, "status"), out = out)
}
file_lines <- function(f) readLines(f, warn = FALSE)
all_files <- function(d) sort(list.files(d, recursive = TRUE, all.files = TRUE), method = "radix")

res <- file.path(work, "results")
make_run(res, "S1-r1", "S1", 1L)
make_run(res, "S1-r2", "S1", 2L, outcome = "skill_not_used", skill_used = FALSE, checks_pass = c(TRUE, FALSE))
strict <- file.path(work, "strict.csv")
utils::write.csv(data.frame(run = c("S1-r1", "S1-r2", "OTHER-r1"), outcome = c("violation", "skill_not_used", "pass"), checks_failed = c("", "check 2", ""), n_escapes = c(1, 0, 0),
                            escape_kinds = c("home_path", "", ""), copied_deliverable = c(FALSE, FALSE, FALSE), note = c("/home/acct/x", "", "")), strict, row.names = FALSE)
adj <- file.path(work, "adj.csv")
utils::write.csv(data.frame(run = "S1-r1", strict_grading = "violation", transcript_shows = "One listing; nothing was read."), adj, row.names = FALSE)
rules <- file.path(work, "rules.tsv")
writeLines(c("# toy site", "home\tliteral\t/home/acct\t/home/evaluser", "scratch\tliteral\t/scratch/acct\t/results-x",
             "job\tregex\tjob\\.[0-9]+\tjob.0", "account\tword\tacct\tevaluser", "group\tliteral\tgrp1\tevalgrp"), rules)
forbid <- "acct|grp1|/scratch/"
# system2 puts the entries of env in front of the command line of a shell: the values are quoted
site_env <- c(paste0("EVAL_EXPORT_RULES=", shQuote(rules)), paste0("EVAL_EXPORT_FORBID=", shQuote(forbid)))

# ---- the export ----------------------------------------------------------------------------------------------------------------
out1 <- file.path(work, "out1")
r <- run_export(c("--strict", strict, "--adjudications", adj, res, out1), site_env)
expect("the export of two complete runs succeeds", r$status == 0L)
if (r$status != 0L) cat(paste(utils::head(r$out, 10L), collapse = "\n"), "\n")
files1 <- if (dir.exists(out1)) all_files(out1) else character(0)
expect("the record holds the files of every run", all(file.path("runs", rep(c("S1-r1", "S1-r2"), each = 17L),
  rep(c("prompt.txt", "agent_command.txt", "transcript.jsonl", "final_message.txt", "meta.json", "result.json", "grade.json", "escapes.json", "isolation_context.json", "sandbox.json",
        "provenance.json", "capture.json", "integrity.json", "rprobe_before.json", "rprobe_after.json", "inputs.sha256", "inputs_after.sha256"), 2L)) %in% files1))
expect("the record holds the index, the tables, the skills, the counts and the manifest",
       all(c("index.csv", "checks.csv", "table1.csv", "table_s2.csv", "table_s3.csv", "strict_results.csv", "record.json", "sanitisation_counts.tsv", "MANIFEST.sha256", "skills/INDEX.tsv") %in% files1))
expect("nothing of work/ or data/ is read or copied", !any(grepl("work|^data|table\\.csv$", files1)) && !any(grepl("secret deliverable", unlist(lapply(file.path(out1, files1), function(f) paste(readLines(f, warn = FALSE, encoding = "UTF-8"), collapse = "\n"))))))

tr_pub <- file_lines(file.path(out1, "runs", "S1-r1", "transcript.jsonl"))
tr_org <- file_lines(file.path(res, "S1-r1", "transcript.jsonl"))
expect("the published transcript has the lines of the original", length(tr_pub) == length(tr_org))
expect("the published transcript holds no private name, session identifier or provider identifier",
       !any(grepl("acct|grp1|aaaaaaaa|0123456789abcdefghijklmn|AbCdEfGhIjKl|AbC123xyz|job\\.17", tr_pub)))
expect("the published transcript keeps the shapes that the checks match (cell folder, sandbox folder, identifier prefixes)",
       grepl("/tmp/job\\.0/gdr-eval-sandbox-0000000/c\\.[A-Za-z0-9]{12}/work", tr_pub[1L]) && grepl("msg_vrtx_[A-Za-z0-9]{24}", tr_pub[2L]))
expect("a tool output keeps its text except the private names", grepl("Launching skill: zz_toy; user evaluser, group evalgrp", tr_pub[3L], fixed = TRUE))
cap <- jsonlite::fromJSON(file.path(out1, "runs", "S1-r1", "capture.json"), simplifyVector = FALSE)
pub_f <- file.path(out1, "runs", "S1-r1", "transcript.jsonl")
expect("capture.json states the lines, the bytes and the SHA-256 of the published stream",
       cap$transcript$sha256 == .ev_sha256(pub_f) && cap$transcript$bytes == file.size(pub_f) && cap$transcript$lines == length(tr_pub))
expect("capture.json keeps the values as recorded under as_recorded", cap$transcript$as_recorded$sha256 == .ev_sha256(file.path(res, "S1-r1", "transcript.jsonl")) &&
         cap$transcript$as_recorded$bytes == file.size(file.path(res, "S1-r1", "transcript.jsonl")))
expect("the published stream differs from the recorded one", cap$transcript$sha256 != cap$transcript$as_recorded$sha256)
integ <- jsonlite::fromJSON(file.path(out1, "runs", "S1-r1", "integrity.json"), simplifyVector = FALSE)
expect("integrity.json is the check of the published stream and it holds", isTRUE(integ$ok) && integ$sha256 == cap$transcript$sha256 && integ$as_recorded$sha256 == cap$transcript$as_recorded$sha256)
re <- jsonlite::fromJSON(file.path(out1, "runs", "S1-r1", "result.json"), simplifyVector = FALSE)
expect("result.json repeats the two records of the stream", identical(re$capture, cap) && identical(re$transcript_integrity, integ))
chk <- ev_transcript_integrity(file.path(out1, "runs", "S1-r1"), capture = list(lines = cap$transcript$lines, bytes = cap$transcript$bytes, sha256 = cap$transcript$sha256), capture_expected = TRUE)
expect("the harness check of the stream holds on the published run folder", isTRUE(chk$ok))
expect("the list of environment modules is not published", length(re$environment$modules) == 0L && !grepl("A/1", re$environment$environment_label, fixed = TRUE) && grepl("site modules not published", re$environment$environment_label, fixed = TRUE))
expect("the paths in result.json are substituted, the other values are kept", re$environment$packages$gDR$lib == "/home/evaluser/lib" && re$claude_code_version == "9.9.9" && re$cost_usd == 0.5)
fm <- readBin(file.path(out1, "runs", "S1-r1", "final_message.txt"), "raw", 1e5)
expect("final_message.txt is the last message with the substitutions, ended by a line feed", identical(rawToChar(fm), "Done: the table is in /home/evaluser/work/out/table.csv\n"))
ic <- jsonlite::fromJSON(file.path(out1, "runs", "S1-r1", "isolation_context.json"), simplifyVector = FALSE)
expect("the paths that a run records about itself become labels", ic$private_values$EVAL_OUT == "/results" && ic$private_values$RECORD_FOLDER == "/results/S1-r1" &&
         ic$private_values$HARNESS_ROOT == "/opt/gdr-eval/evaluation" && ic$private_values$EVAL_DATA_DIR == "/opt/gdr-eval/gDRworkshops" && ic$private_values$EVAL_USER_CLAUDE_DIR == "/home/evaluser/.claude")
expect("the text of the skills is copied byte for byte", identical(file_lines(file.path(out1, "skills", list.files(file.path(out1, "skills"), pattern = "^[0-9a-f]{12}$")[1L], "zz_toy", "SKILL.md")), SKILL_TEXT))
idx_sk <- utils::read.delim(file.path(out1, "skills", "INDEX.tsv"), colClasses = "character")
expect("skills/INDEX.tsv names the set and its runs", nrow(idx_sk) == 1L && idx_sk$runs == "S1-r1,S1-r2" && grepl("^[0-9a-f]{12}$", idx_sk$set))
cnt <- utils::read.delim(file.path(out1, "sanitisation_counts.tsv"), colClasses = "character")
expect("the counts name the rules that were applied", all(c("cell", "uuid", "provider_id", "signature", "modules", "home", "account") %in% cnt$rule))

# ---- the index and the tables --------------------------------------------------------------------------------------------------
idx <- utils::read.csv(file.path(out1, "index.csv"), stringsAsFactors = FALSE)
expect("index.csv has one row per run with the outcome under both rules", nrow(idx) == 2L && identical(idx$outcome_final, c("pass", "skill_not_used")) && identical(idx$outcome_strict, c("violation", "skill_not_used")))
expect("index.csv marks the runs whose outcome differs", identical(idx$adjudicated, c(TRUE, FALSE)))
expect("index.csv gives the checks passed of the total, the model, the version, the turns, the time and the cost", identical(idx$checks_passed, c(2L, 1L)) && all(idx$checks_total == 2L) &&
         all(idx$model_served == "m") && all(idx$claude_code_version == "9.9.9") && all(idx$turns == 2L) && all(idx$wall_s == 40L) && all(idx$cost_usd == 0.5))
expect("index.csv names the checks that failed", identical(idx$checks_failed, c("", "check 2")))
expect("index.csv gives the digests of the published and of the recorded stream", idx$transcript_sha256[1L] == cap$transcript$sha256 && idx$transcript_sha256_as_recorded[1L] == cap$transcript$as_recorded$sha256)
t1 <- utils::read.csv(file.path(out1, "table1.csv"), stringsAsFactors = FALSE)
expect("table1.csv counts the passes and the runs with the skill, per skill and in all", nrow(t1) == 2L && t1$skill[2L] == "All" && t1$runs[2L] == 2L && t1$passed[2L] == 1L && t1$skill_invoked[2L] == 1L && t1$passed_strict[2L] == 0L)
w <- ev_wilson(1L, 2L)
expect("table1.csv gives the Wilson 95 percent interval in percent, rounded", t1$ci95_low[2L] == round(100 * w[["lower"]]) && t1$ci95_high[2L] == round(100 * w[["upper"]]))
s2 <- utils::read.csv(file.path(out1, "table_s2.csv"), stringsAsFactors = FALSE)
expect("table_s2.csv has a row per scenario and a row for all", identical(s2$scenario, c("S1", "All")) && s2$runs[1L] == 2L && s2$no_skill[1L] == 1L && s2$excluded[1L] == 0L && s2$adjudicated[1L] == 1L && s2$passed_strict[1L] == 0L)
s3 <- utils::read.csv(file.path(out1, "table_s3.csv"), stringsAsFactors = FALSE)
expect("table_s3.csv holds the adjudicated run with the text of the adjudications file", nrow(s3) == 1L && s3$run == "S1-r1" && s3$transcript_shows == "One listing; nothing was read.")
st <- utils::read.csv(file.path(out1, "strict_results.csv"), stringsAsFactors = FALSE)
expect("strict_results.csv holds the recorded rows of the runs of the record and no other column of the source", identical(st$run, c("S1-r1", "S1-r2")) && !"note" %in% names(st))
ck <- utils::read.csv(file.path(out1, "checks.csv"), stringsAsFactors = FALSE)
expect("checks.csv has one row per check with its detail", nrow(ck) == 4L && identical(ck$pass, c(TRUE, TRUE, TRUE, FALSE)) && grepl("/home/evaluser/x", ck$detail[1L], fixed = TRUE))
ck_bytes <- readBin(file.path(out1, "checks.csv"), "raw", file.size(file.path(out1, "checks.csv")))
dash <- as.raw(c(0xe2, 0x80, 0x93))
expect("checks.csv holds the characters of a detail text as UTF-8 bytes, not as escapes of the locale",
       length(grep("<U+", rawToChar(ck_bytes), fixed = TRUE, useBytes = TRUE)) == 0L && any(vapply(seq_len(length(ck_bytes) - 2L), function(i) identical(ck_bytes[i:(i + 2L)], dash), logical(1L))))
rj <- jsonlite::fromJSON(file.path(out1, "record.json"), simplifyVector = FALSE)
expect("record.json names the agent, the versions, the skill sets and the digest of the grading code", rj$n_runs == 2L && rj$claude_code_version[[1L]] == "9.9.9" && length(rj$skill_sets) == 1L && grepl("^[0-9a-f]{64}$", rj$grading_code_sha256))

# ---- check and determinism -----------------------------------------------------------------------------------------------------
r <- run_export(c("--check", out1), site_env)
expect("--check passes on the record that was made", r$status == 0L)
tr <- suppressWarnings(system2("Rscript", c(tables_r, out1, "--check"), stdout = TRUE, stderr = TRUE))
expect("record_tables.R --check passes on the record that was made", is.null(attr(tr, "status")))
out2 <- file.path(work, "out2")
r <- run_export(c("--strict", strict, "--adjudications", adj, res, out2), site_env)
expect("a second export succeeds", r$status == 0L)
expect("two exports of the same runs give the same files", identical(all_files(out1), all_files(out2)) &&
         identical(file_lines(file.path(out1, "MANIFEST.sha256")), file_lines(file.path(out2, "MANIFEST.sha256"))))
list_file <- file.path(work, "runs.txt")
writeLines(c("# the runs", file.path(res, "S1-r2"), file.path(res, "S1-r1")), list_file)
out3 <- file.path(work, "out3")
r <- run_export(c("--strict", strict, "--adjudications", adj, list_file, out3), site_env)
expect("a list of run folders gives the same record as the results folder (the order of the list does not matter)", r$status == 0L &&
         identical(file_lines(file.path(out1, "MANIFEST.sha256")), file_lines(file.path(out3, "MANIFEST.sha256"))))
tampered <- file.path(work, "out_tampered")
system2("cp", c("-R", out1, tampered))
cat("more\n", file = file.path(tampered, "runs", "S1-r1", "prompt.txt"), append = TRUE)
r <- run_export(c("--check", tampered), site_env)
expect("--check fails when a file differs from the manifest", r$status == 1L)
system2("cp", c("-R", out1, file.path(work, "out_idx")))
idx_path <- file.path(work, "out_idx", "index.csv")
writeLines(sub("pass", "fail", file_lines(idx_path)), idx_path)
tr <- suppressWarnings(system2("Rscript", c(tables_r, file.path(work, "out_idx"), "--check"), stdout = TRUE, stderr = TRUE))
expect("record_tables.R --check fails when index.csv differs from the runs", identical(attr(tr, "status"), 1L) && any(grepl("index.csv", tr)))

# the digests that the record holds: a change that the manifest is made to follow is still found
remake_manifest <- function(rec) {
  fs <- all_files(rec)
  fs <- fs[fs != "MANIFEST.sha256"]
  writeLines(paste0(vapply(fs, function(f) .ev_sha256(file.path(rec, f)), ""), "  ", fs), file.path(rec, "MANIFEST.sha256"))
}
copy_record <- function(name) {
  d <- file.path(work, name)
  system2("cp", c("-R", out1, d))
  d
}
dg <- copy_record("out_digest_tr")
cat('{"type":"result"}\n', file = file.path(dg, "runs", "S1-r1", "transcript.jsonl"), append = TRUE)
remake_manifest(dg)
r <- run_export(c("--check", dg), site_env)
expect("--check fails when a transcript is changed and the manifest is updated, and names the run", r$status == 1L &&
         any(grepl("run S1-r1: transcript.jsonl has the SHA-256", r$out)) && !any(grepl("run S1-r2: transcript", r$out)))
expect("the checksums of the manifest alone hold in that case", {
  chk <- suppressWarnings(system2("bash", c("-c", shQuote(paste0("cd ", shQuote(dg), " && (sha256sum -c --quiet MANIFEST.sha256 2>/dev/null || shasum -a 256 -c MANIFEST.sha256 >/dev/null 2>&1)")))))
  identical(as.integer(chk), 0L)
})
dg <- copy_record("out_digest_cap")
cj <- file.path(dg, "runs", "S1-r2", "capture.json")
writeLines(sub("\"lines\": ([0-9]+)", "\"lines\": 99", file_lines(cj)), cj)
remake_manifest(dg)
r <- run_export(c("--check", dg), site_env)
expect("--check fails when capture.json states other lines than the transcript has", r$status == 1L && any(grepl("run S1-r2: transcript.jsonl has [0-9]+ lines and capture.json states 99", r$out)))
dg <- copy_record("out_digest_skill")
sk_file <- list.files(file.path(dg, "skills"), pattern = "SKILL.md", recursive = TRUE, full.names = TRUE)[1L]
cat("added line\n", file = sk_file, append = TRUE)
remake_manifest(dg)
r <- run_export(c("--check", dg), site_env)
expect("--check fails when the text of a skill is changed and the manifest is updated, and names the set", r$status == 1L &&
         any(grepl("skill set [0-9a-f]{12}: the text of the skill .* has the digest", r$out)))
dg <- copy_record("out_digest_set")
set_old <- list.dirs(file.path(dg, "skills"), recursive = FALSE, full.names = FALSE)[1L]
file.rename(file.path(dg, "skills", set_old), file.path(dg, "skills", "aaaaaaaaaaaa"))
iw <- file.path(dg, "skills", "INDEX.tsv")
writeLines(sub(set_old, "aaaaaaaaaaaa", file_lines(iw), fixed = TRUE), iw)
writeLines(sub(set_old, "aaaaaaaaaaaa", file_lines(file.path(dg, "index.csv")), fixed = TRUE), file.path(dg, "index.csv"))
remake_manifest(dg)
r <- run_export(c("--check", dg), site_env)
expect("--check fails when the identifier of a set is not the digest of its skills", r$status == 1L && any(grepl("skill set aaaaaaaaaaaa: the identifier of the set is", r$out)))

# ---- what stops an export ------------------------------------------------------------------------------------------------------
res_leak <- file.path(work, "results_leak")
make_run(res_leak, "S1-r1", "S1", 1L)
cat("read /home/other/data\n", file = file.path(res_leak, "S1-r1", "agent_command.txt"), append = TRUE)
r <- run_export(c(res_leak, file.path(work, "out_leak")), site_env)
expect("a home folder of another account ends the export with status 3", r$status == 3L)
expect("the message names the pattern, the file and the line, not the text", any(grepl("^export_record: forbidden pattern home_path in runs/S1-r1/agent_command.txt:3$", r$out)) && !any(grepl("other", r$out)))
expect("nothing is written after a scan finding, and no build folder is left", !file.exists(file.path(work, "out_leak")) && !any(grepl("^out_leak", list.files(work))))
res_word <- file.path(work, "results_word")
make_run(res_word, "S1-r1", "S1", 1L)
cat("a name of the site: internal-tool\n", file = file.path(res_word, "S1-r1", "prompt.txt"), append = TRUE)
r <- run_export(c(res_word, file.path(work, "out_word")), c(site_env[1L], "EVAL_EXPORT_FORBID=internal-tool"))
expect("a string of EVAL_EXPORT_FORBID ends the export with status 3", r$status == 3L && !file.exists(file.path(work, "out_word")))
res_cap <- file.path(work, "results_cap")
make_run(res_cap, "S1-r1", "S1", 1L)
cat("{}\n", file = file.path(res_cap, "S1-r1", "transcript.jsonl"), append = TRUE)
r <- run_export(c(res_cap, file.path(work, "out_cap")), site_env)
expect("a transcript that differs from the record of the reader ends the export with status 4", r$status == 4L && any(grepl("run S1-r1: capture.json does not describe transcript.jsonl", r$out)))
res_sk <- file.path(work, "results_sk")
make_run(res_sk, "S1-r1", "S1", 1L)
cat("an edit\n", file = file.path(res_sk, "S1-r1", "skills_installed", "zz_toy", "SKILL.md"), append = TRUE)
r <- run_export(c(res_sk, file.path(work, "out_sk")), site_env)
expect("a skill folder that differs from its recorded digest ends the export with status 4", r$status == 4L && any(grepl("run S1-r1: skills_installed/zz_toy does not match", r$out)))
res_one <- file.path(work, "results_one")
make_run(res_one, "S1-r1", "S1", 1L)
make_run(res_one, "S1-r3", "S1", 3L)
r <- run_export(c("--strict", strict, res_one, file.path(work, "out_nostrict")), site_env)
expect("a run without a row in the strict file is named and ends the export with status 2", r$status == 2L && any(grepl("run S1-r3: no row in", r$out)))
adj_wrong <- file.path(work, "adj_wrong.csv")
utils::write.csv(data.frame(run = "S1-r2", strict_grading = "violation", transcript_shows = "x"), adj_wrong, row.names = FALSE)
r <- run_export(c("--strict", strict, "--adjudications", adj_wrong, res, file.path(work, "out_adjwrong")), site_env)
expect("adjudications that name another run end the export with status 4", r$status == 4L && !file.exists(file.path(work, "out_adjwrong")))
r <- run_export(c(res, file.path(work, "out_nostrictfile")), site_env)
expect("without a strict grading the record is made and the strict columns are empty", r$status == 0L && all(is.na(utils::read.csv(file.path(work, "out_nostrictfile", "index.csv"))$outcome_strict)) &&
         !file.exists(file.path(work, "out_nostrictfile", "table_s3.csv")))

cat(sprintf("\n%d tests, %d failed\n", n_test, n_fail))
unlink(work, recursive = TRUE)
if (n_fail > 0L) quit(status = 1L)
