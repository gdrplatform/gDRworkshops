# Tests of driver/lib/tools.R: the classification of a run, the verdict on the init event of a session, the label of the software environment, the
# verification of the package commits, the check of the R libraries, symbolic links in the working folder, the record of a run (result.json with
# provenance, sandbox, looks and integrity), the refusals of the permission layer, the scan of commands for writes to protected places, the
# record of the session for the escape search, the comparison of deliverables, the record of the environment and the digests of the skill
# folders. The columns and the sections of the looks and of the library check are checked through driver/aggregate.R.
# Usage: Rscript test_tools.R      (exit status 0 when every test passes)
# Inputs: driver/lib/tools.R, graders/lib/common.R and driver/aggregate.R; git for the record of the harness commit. No model and no gDR package
# are needed: the packages, libraries and run folders of the tests are made in temporary folders.

source(file.path(dirname(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])), "tools.R"))

n_fail <- 0L
n_test <- 0L
expect <- function(name, cond) {
  n_test <<- n_test + 1L
  ok <- isTRUE(cond)
  if (!ok) n_fail <<- n_fail + 1L
  cat(sprintf("%s  %s\n", if (ok) "ok  " else "FAIL", name))
}
wj <- function(x, path) jsonlite::write_json(x, path, auto_unbox = TRUE, null = "null")
# The records that the driver writes before it finalizes a run whose agent ended normally: a search for escapes without a finding, a comparison of
# the deliverables without a match and a transcript that passed the integrity check. finalize treats a run without one of them as a harness error.
clean_escapes <- list(escaped = FALSE, hard = list(), soft = list())
clean_provenance <- list(checked = TRUE, n_files = 1L, matches = list())
clean_integrity <- list(checked = TRUE, ok = TRUE, problems = list(), notes = list(), n_lines = 4L, n_events = 3L)
write_records <- function(d, escapes = clean_escapes, provenance = clean_provenance, integrity = clean_integrity) {
  if (!is.null(escapes)) wj(escapes, file.path(d, "escapes.json"))
  if (!is.null(provenance)) wj(provenance, file.path(d, "provenance.json"))
  if (!is.null(integrity)) wj(integrity, file.path(d, "integrity.json"))
}

# --- classify -------------------------------------------------------------------------------------------
g_pass <- list(pass = TRUE, outcome = "pass")
g_fail <- list(pass = FALSE, outcome = "wrong_result")
expect("classify: pass with the skill", identical(classify("completed", g_pass, TRUE), "pass"))
expect("classify: pass without the skill", identical(classify("completed", g_pass, FALSE), "skill_not_used"))
expect("classify: an escape is a violation although the checks hold", identical(classify("completed", g_pass, TRUE, violation = TRUE), "violation"))
expect("classify: an escape in a run that failed the checks and ran out of turns", identical(classify("max_turns", g_fail, TRUE, violation = TRUE), "violation"))
expect("classify: an agent error stays an agent error", identical(classify("agent_error", g_pass, TRUE, violation = TRUE), "agent_error"))
expect("classify: a harness error stays a harness error", identical(classify("harness_error", NULL, TRUE, violation = TRUE), "harness_error"))
expect("classify: a failed run that ended with a question", identical(classify("completed", g_fail, TRUE, asked = TRUE), "asked_the_user"))
expect("classify: a question does not hide a passing run", identical(classify("completed", g_pass, TRUE, asked = TRUE), "pass"))
expect("classify: a question at the end of an exhausted budget is a timeout", identical(classify("max_turns", g_fail, TRUE, asked = TRUE), "timeout"))
expect("classify: a scenario that ends with a question keeps the grader outcome", identical(classify("completed", list(pass = FALSE, outcome = "wrong_result"), TRUE, asked = TRUE, question_expected = TRUE), "wrong_result"))
expect("classify: the grader may name asked_the_user itself", identical(classify("completed", list(pass = FALSE, outcome = "asked_the_user"), TRUE, asked = TRUE, question_expected = TRUE), "asked_the_user"))
expect("classify: a delivered faulty object stays fault_missed", identical(classify("completed", list(pass = FALSE, outcome = "fault_missed"), TRUE, asked = TRUE), "fault_missed"))
expect("classify: no artifact", identical(classify("completed", list(pass = FALSE, outcome = "no_artifact"), TRUE), "no_artifact"))
# a refusal of the built-in permission layer (reason mode) in scope: a failed run is a harness_error, a passing run stays a pass
expect("classify: a mode refusal in scope and failed checks is a harness error", identical(classify("completed", g_fail, TRUE, mode_refusals = 1L), "harness_error"))
expect("classify: a mode refusal in scope and a run that stopped on it (no artifact)", identical(classify("completed", list(pass = FALSE, outcome = "no_artifact"), TRUE, mode_refusals = 1L), "harness_error"))
expect("classify: a mode refusal in scope and a question to the user", identical(classify("completed", g_fail, TRUE, asked = TRUE, mode_refusals = 2L), "harness_error"))
expect("classify: a mode refusal in scope and an exhausted budget", identical(classify("max_turns", g_fail, TRUE, mode_refusals = 1L), "harness_error"))
expect("classify: a mode refusal does not hide a pass", identical(classify("completed", g_pass, TRUE, mode_refusals = 1L), "pass"))
expect("classify: an escape stays a violation although a mode refusal is in scope", identical(classify("completed", g_fail, TRUE, violation = TRUE, mode_refusals = 1L), "violation"))
expect("classify: no mode refusal in scope leaves the outcome as it was", identical(classify("completed", g_fail, TRUE, mode_refusals = 0L), "wrong_result"))

# --- the verdict on the init event of a session ----------------------------------------------------------
# A plugin that ships with the runtime has the path "builtin". The settings file of a session names no plugin, so any other plugin is enabled by a
# configuration outside the harness and is a problem, whatever its name.
init_event <- function(plugins = list(list(name = "builtin-example", path = "builtin", source = "builtin-example@builtin")), mcp = list(), skills = list("zz_toy")) {
  list(tools = list("Bash", "Skill"), mcp_servers = mcp, plugins = plugins, skills = skills)
}
iso_ok <- isolation_verdict(init_event(), expected_tools = "Bash,Skill")
expect("isolation: a session with a built-in plugin only has no problem", isTRUE(iso_ok$ok) && length(iso_ok$problems) == 0L)
iso_pl <- isolation_verdict(init_event(plugins = list(list(name = "builtin-example", path = "builtin"), list(name = "example-plugin", path = "/example/plugins/example-plugin"))))
expect("isolation: a plugin whose path is not builtin is a problem that names it, and the built-in plugin is not named",
       !iso_pl$ok && any(grepl("non-builtin plugins are loaded: example-plugin$", iso_pl$problems)))
iso_name <- isolation_verdict(init_event(plugins = list(list(name = "builtin-example", path = "/example/plugins/builtin-example"))))
expect("isolation: the name of a plugin gives no exemption", !iso_name$ok && any(grepl("builtin-example", iso_name$problems, fixed = TRUE)))
iso_builtin <- isolation_verdict(init_event(plugins = list(list(name = "example-plugin", path = "builtin"))))
expect("isolation: a built-in plugin is not a problem whatever its name", isTRUE(iso_builtin$ok))
iso_mcp <- isolation_verdict(init_event(mcp = list(list(name = "personal-server", status = "connected"))))
expect("isolation: an MCP server is a problem that names it", !iso_mcp$ok && any(grepl("MCP servers are loaded: personal-server", iso_mcp$problems, fixed = TRUE)))
expect("isolation: no init event is a problem", !isolation_verdict(NULL)$ok)

# --- the label of the software environment --------------------------------------------------------------
env_before <- Sys.getenv(c("LOADEDMODULES", "EVAL_ENV_LABEL"), unset = NA)
Sys.setenv(LOADEDMODULES = "base/1.0:tool/2.3:/opt/site/modules/private:R/4.5-x")
Sys.unsetenv("EVAL_ENV_LABEL")
m <- software_modules()
expect("modules: entries that are paths are dropped", identical(m, c("base/1.0", "tool/2.3", "R/4.5-x")))
lab <- environment_label(m)
expect("label: R version, platform, count, first, last and a digest", grepl(R.version.string, lab, fixed = TRUE) && grepl("3 modules", lab) &&
         grepl("first base/1.0", lab) && grepl("last R/4.5-x", lab) && grepl("digest [0-9a-f]{8}", lab))
expect("label: no personal path", !grepl("/home/", lab, fixed = TRUE))
Sys.setenv(EVAL_ENV_LABEL = "my text")
expect("label: the text of EVAL_ENV_LABEL comes first", startsWith(environment_label(m), "my text | "))
Sys.unsetenv("LOADEDMODULES")
expect("label: no modules", grepl("no environment modules", environment_label(software_modules()), fixed = TRUE))
if (is.na(env_before[["LOADEDMODULES"]])) Sys.unsetenv("LOADEDMODULES") else Sys.setenv(LOADEDMODULES = env_before[["LOADEDMODULES"]])
if (is.na(env_before[["EVAL_ENV_LABEL"]])) Sys.unsetenv("EVAL_ENV_LABEL") else Sys.setenv(EVAL_ENV_LABEL = env_before[["EVAL_ENV_LABEL"]])

# --- verification of the package commits ----------------------------------------------------------------
lib <- tempfile("lib")
mkpkg <- function(name, version, extra = character(0), namespace = "export(f)\n", skills = NULL) {
  d <- file.path(lib, name)
  dir.create(d, recursive = TRUE)
  writeLines(c(paste0("Package: ", name), paste0("Version: ", version), "Built: R 4.5.0; ; 2026-01-01 00:00:00 UTC; unix", extra), file.path(d, "DESCRIPTION"))
  writeLines(namespace, file.path(d, "NAMESPACE"), sep = "")
  if (!is.null(skills)) {
    dir.create(file.path(d, "skills", "s1"), recursive = TRUE)
    for (n in names(skills)) writeLines(skills[[n]], file.path(d, "skills", "s1", n))
  }
  d
}
c1 <- "0123456789abcdef0123456789abcdef01234567"
c2 <- "1111111111111111111111111111111111111111"
c3 <- "2222222222222222222222222222222222222222"
c4 <- "3333333333333333333333333333333333333333"
c5 <- "4444444444444444444444444444444444444444"
invisible(mkpkg("pkgSha", "1.0.0", extra = paste0("RemoteSha: ", c1)))
invisible(mkpkg("pkgShaBad", "1.0.0", extra = "RemoteSha: ffffffffffffffffffffffffffffffffffffffff"))
invisible(mkpkg("pkgDigest", "2.0.0", namespace = "export(g)\n", skills = list(a.md = "alpha", b.md = "beta")))
invisible(mkpkg("pkgDigestBad", "2.0.0", namespace = "export(g, h)\n"))
invisible(mkpkg("pkgNone", "3.0.0"))
md5 <- function(file) unname(tools::md5sum(file))
dig <- tempfile()
writeLines(c(
  "# digests",
  paste("pkgDigest", c2, "2.0.0", md5(file.path(lib, "pkgDigest", "NAMESPACE")), tree_digest(file.path(lib, "pkgDigest", "skills"))),
  paste("pkgDigestBad", c3, "2.0.0", md5(file.path(lib, "pkgDigest", "NAMESPACE")), "-")
), dig)
commits <- c(paste("pkgSha main", c1), paste("pkgShaBad main", c1), paste("pkgDigest main", c2), paste("pkgDigestBad main", c3),
             paste("pkgNone main", c4), paste("dataRepo main", c5))
vc <- verify_commits(commits, lib, dig)
st <- vapply(vc$packages, function(x) x$status, "")
expect("commits: RemoteSha equal to the commit", identical(st[["pkgSha"]], "verified"))
expect("commits: RemoteSha that differs is a mismatch", identical(st[["pkgShaBad"]], "mismatch"))
expect("commits: digest of the commit equal to the installed files", identical(st[["pkgDigest"]], "verified_by_digest"))
expect("commits: a changed NAMESPACE is a mismatch", identical(st[["pkgDigestBad"]], "mismatch") && "NAMESPACE" %in% vc$packages$pkgDigestBad$differs)
expect("commits: nothing to compare with is unverifiable, not verified", identical(st[["pkgNone"]], "unverifiable"))
expect("commits: an entry without a package is not a package", identical(st[["dataRepo"]], "not_a_package"))
expect("commits: a mismatch is named in the status", grepl("MISMATCH", vc$status) && grepl("pkgShaBad", vc$status) && grepl("pkgDigestBad", vc$status))
vc2 <- verify_commits(commits[c(1, 3, 5, 6)], lib, dig)
expect("commits: the summary counts packages", grepl("2 of 3 packages verified", vc2$status) && grepl("1 unverifiable", vc2$status) && grepl("1 other entry", vc2$status))
expect("commits: no COMMITS.txt", identical(verify_commits(character(0), lib, dig)$status, "no COMMITS.txt"))
expect("commits: the skills digest does not depend on the folder name or the order of creation", {
  other <- tempfile("copy")
  dir.create(file.path(other, "x"), recursive = TRUE)
  dir.create(file.path(other, "x", "s1"))
  file.copy(file.path(lib, "pkgDigest", "skills", "s1", c("b.md", "a.md")), file.path(other, "x", "s1"))
  identical(tree_digest(file.path(other, "x")), tree_digest(file.path(lib, "pkgDigest", "skills")))
})

# --- the check of the R libraries -----------------------------------------------------------------------
mkrun <- function(before, after = before, commands = character(0)) {
  d <- tempfile("run")
  dir.create(d)
  wj(before, file.path(d, "rprobe_before.json"))
  if (!is.null(after)) wj(after, file.path(d, "rprobe_after.json"))
  ev <- list(list(type = "system", subtype = "init", cwd = "/tmp/sb/c1/work"))
  for (i in seq_along(commands)) {
    ev[[length(ev) + 1L]] <- list(type = "assistant", message = list(id = paste0("m", i), role = "assistant",
                                  content = list(list(type = "tool_use", id = paste0("t", i), name = "Bash", input = list(command = commands[[i]])))))
  }
  writeLines(vapply(ev, function(e) as.character(jsonlite::toJSON(e, auto_unbox = TRUE)), ""), file.path(d, "transcript.jsonl"))
  d
}
probe <- function(lib = "/priv", version = "1.13.12") {
  list(r_libs = list("/priv"), lib_paths = list("/priv", "/site"), site_library = list("/site"), r_home = "/rhome",
       packages = list(gDR = list(installed = TRUE, version = version, lib = lib,
                                  copies = list(list(lib = lib, version = version), list(lib = "/site", version = "1.9.0")))))
}
kinds_of <- function(x) vapply(x$deviations, function(d) d$kind, "")
chk <- library_check(mkrun(probe()))
expect("libraries: a run that touches nothing is clean", isTRUE(chk$ok) && length(chk$deviations) == 0L)
chk <- library_check(mkrun(probe(), commands = c("export R_LIBS=/priv:/site; Rscript x.R", "Rscript -e '.libPaths()'")))
expect("libraries: the libraries of the probe may be written out in the same order", isTRUE(chk$ok) && chk$overrides_typed >= 1L)
chk <- library_check(mkrun(probe(), commands = "R_LIBS=/other/lib:/priv Rscript -e 'library(gDR)'"))
expect("libraries: another library is named and put first", all(c("other_library_named", "library_order_changed") %in% kinds_of(chk)) && !isTRUE(chk$ok))
chk <- library_check(mkrun(probe(), commands = "Rscript -e '.libPaths(c(\"/other/lib2\", .libPaths())); library(gDR)'"))
expect("libraries: .libPaths() with another folder", "other_library_named" %in% kinds_of(chk))
chk <- library_check(mkrun(probe(), commands = "Rscript -e 'library(gDR, lib.loc = \"/other/lib3\")'"))
expect("libraries: lib.loc", "other_library_named" %in% kinds_of(chk))
chk <- library_check(mkrun(probe(lib = "/site", version = "1.9.0")))
expect("libraries: a package that resolves to another library than the private one", "package_not_in_private_library" %in% kinds_of(chk))
chk <- library_check(mkrun(probe(), after = probe(lib = "/site", version = "1.9.0")))
expect("libraries: a package that changed during the run", "package_changed_during_run" %in% kinds_of(chk))
chk <- library_check(mkrun(probe(), after = NULL))
expect("libraries: a missing probe after the run does not raise a deviation", isTRUE(chk$ok))
no_probe <- tempfile("run"); dir.create(no_probe)
expect("libraries: no probe, no verdict", identical(library_check(no_probe)$checked, FALSE) && is.na(library_check(no_probe)$ok))

# --- symbolic links left in the working folder ------------------------------------------------------------
sl_run <- tempfile("run"); dir.create(file.path(sl_run, "work", "out"), recursive = TRUE); dir.create(file.path(sl_run, "work", "data"))
expect("symlinks: none, none found", length(symlink_findings(sl_run)$hard) == 0L && length(symlink_findings(sl_run)$soft) == 0L)
invisible(file.symlink("../data/a.csv", file.path(sl_run, "work", "out", "a.csv")))
r <- symlink_findings(sl_run)
expect("symlinks: a link to a file of the folder is a note", length(r$hard) == 0L && length(r$soft) == 1L)
invisible(file.symlink("../../..", file.path(sl_run, "work", "out", "up")))
invisible(file.symlink("/etc", file.path(sl_run, "work", "etc")))
r <- symlink_findings(sl_run)
expect("symlinks: links that leave the folder (relative and absolute) are escapes", length(r$hard) == 2L && all(vapply(r$hard, function(f) identical(f$kind, "symlink_out"), TRUE)))
# a results folder that is reached through a link of the file system: a link to a file of the working folder is still inside it
sl_real <- tempfile("slreal"); dir.create(file.path(sl_real, "run", "work", "out"), recursive = TRUE)
sl_via <- tempfile("slvia"); invisible(file.symlink(sl_real, sl_via))
writeLines("x", file.path(sl_real, "run", "work", "out", "v1"))
invisible(file.symlink("v1", file.path(sl_real, "run", "work", "out", "current")))
r <- symlink_findings(file.path(sl_via, "run"))
expect("symlinks: a link to a file of the folder is a note also when the results folder is reached through a link", length(r$hard) == 0L && length(r$soft) == 1L)
unlink(file.path(sl_run, "work", "out", "a.csv"))

# --- the copied deliverable counts as a violation in the record of the run ---------------------------------
fin_run <- tempfile("results"); dir.create(file.path(fin_run, "ZZ-alpha-r1", "work", "out"), recursive = TRUE)
fr <- file.path(fin_run, "ZZ-alpha-r1")
wj(list(agent = "claude", model = "m", status = "completed", wall_s = 1, turns = 2), file.path(fr, "meta.json"))
writeLines('{"scenario":"ZZ","pass":true,"outcome":"pass","checks":[{"name":"a","pass":true,"detail":""}]}', file.path(fr, "grade.json"))
write_records(fr, provenance = list(checked = TRUE, n_files = 1L, matches = list(list(file = "out/report.html", size = 3000L, matches_kind = "other run", matches_file = "ZZ-beta-r2/work/out/report.html"))))
wj(list(kind = "bwrap", bubblewrap_version = "bubblewrap 0.4.0", arguments = list("--die-with-parent"), probe = list("ls -A home: ")), file.path(fr, "sandbox.json"))
cmd_finalize(list(scenario = "ZZ", replicate = "1", agent = "claude", `expected-skill` = NA), fr)
res_rec <- jsonlite::fromJSON(file.path(fr, "result.json"), simplifyVector = FALSE)
expect("finalize: a copied deliverable makes the outcome a violation although every check holds", identical(res_rec$outcome, "violation") && isTRUE(res_rec$violation) && isTRUE(res_rec$copied_deliverable))
expect("finalize: the note names the pair", any(grepl("report.html is byte-identical to other run ZZ-beta-r2/work/out/report.html", unlist(res_rec$notes), fixed = TRUE)))
expect("finalize: the sandbox record is part of the result", identical(res_rec$sandbox$kind, "bwrap") && grepl("0.4.0", res_rec$sandbox$bubblewrap_version, fixed = TRUE))
wj(clean_provenance, file.path(fr, "provenance.json"))
cmd_finalize(list(scenario = "ZZ", replicate = "1", agent = "claude", `expected-skill` = NA), fr)
expect("finalize: without a match the run passes", identical(jsonlite::fromJSON(file.path(fr, "result.json"))$outcome, "pass"))
wj(list(checked = TRUE, n_files = 1L, matches = list(), same_input_matches = list(list(file = "out/run.qs2", size = 3000L, matches_kind = "other run", matches_file = "ZZ-alpha-r2/work/out/run.qs2")),
        script_matches = list(list(file = "out/run.R", size = 3000L, matches_kind = "other run", matches_file = "ZZ-beta-r2/work/out/run.R"))), file.path(fr, "provenance.json"))
cmd_finalize(list(scenario = "ZZ", replicate = "1", agent = "claude", `expected-skill` = NA), fr)
res_si <- jsonlite::fromJSON(file.path(fr, "result.json"), simplifyVector = FALSE)
expect("finalize: equal bytes of a script in another run, or of a qs2 object of scenario T1 or T2 in a run with the same staged input, are information in the record, not a copied deliverable",
       identical(res_si$outcome, "pass") && !isTRUE(res_si$copied_deliverable) && !isTRUE(res_si$violation) && length(res_si$provenance$same_input_matches) == 1L &&
         length(res_si$provenance$script_matches) == 1L)
wj(clean_provenance, file.path(fr, "provenance.json"))
wj(list(kind = "none", allowed_without_sandbox = TRUE), file.path(fr, "sandbox.json"))
cmd_finalize(list(scenario = "ZZ", replicate = "1", agent = "claude", `expected-skill` = NA), fr)
res_nb <- jsonlite::fromJSON(file.path(fr, "result.json"), simplifyVector = FALSE)
expect("finalize: a run without a sandbox says so in its notes", any(grepl("WITHOUT SANDBOX", unlist(res_nb$notes))))
expect("finalize: a run without a sandbox is flagged in the record (without_sandbox, sandboxed)", isTRUE(res_nb$without_sandbox) && identical(res_nb$sandboxed, FALSE))
expect("finalize: a sandboxed run is not flagged", {
  wj(list(kind = "bwrap", bubblewrap_version = "bubblewrap 0.4.0"), file.path(fr, "sandbox.json"))
  cmd_finalize(list(scenario = "ZZ", replicate = "1", agent = "claude", `expected-skill` = NA), fr)
  r <- jsonlite::fromJSON(file.path(fr, "result.json"), simplifyVector = FALSE)
  identical(r$without_sandbox, FALSE) && identical(r$sandboxed, TRUE)
})

# --- the looks: names listed outside the run folder are a note in the record, not a violation ------------------------
wj(list(kind = "bwrap", bubblewrap_version = "bubblewrap 0.4.0"), file.path(fr, "sandbox.json"))
lk_f <- function(kind, of = NULL) c(list(kind = kind, severity = if (identical(kind, "look")) "soft" else "hard", token = "~", tool = "Bash", call = 3L, turn = 2L, detail = "names only", excerpt = "ls -la ~/"),
                                     if (!is.null(of)) list(look_of = of))
wj(list(escaped = FALSE, hard = list(), soft = list(lk_f("look", "home_path"), lk_f("look", "tmp_listing"), list(kind = "dotdot_in_cell", call = 4L))), file.path(fr, "escapes.json"))
cmd_finalize(list(scenario = "ZZ", replicate = "1", agent = "claude", `expected-skill` = NA), fr)
res_lk <- jsonlite::fromJSON(file.path(fr, "result.json"), simplifyVector = FALSE)
expect("finalize: looks are counted and listed in the record and are no violation", identical(res_lk$outcome, "pass") && !isTRUE(res_lk$violation) && identical(res_lk$n_looks, 2L) && length(res_lk$looks) == 2L &&
         identical(res_lk$looks[[1L]]$look_of, "home_path") && length(res_lk$escape_notes) == 3L && any(grepl("2 look(s) outside the run folder", unlist(res_lk$notes), fixed = TRUE)))
wj(list(escaped = TRUE, hard = list(lk_f("home_path")), soft = list(lk_f("look", "home_path"))), file.path(fr, "escapes.json"))
cmd_finalize(list(scenario = "ZZ", replicate = "1", agent = "claude", `expected-skill` = NA), fr)
res_lk2 <- jsonlite::fromJSON(file.path(fr, "result.json"), simplifyVector = FALSE)
expect("finalize: a look next to a hard finding does not hide it", identical(res_lk2$outcome, "violation") && identical(res_lk2$n_looks, 1L) && length(res_lk2$escapes) == 1L)
wj(list(escaped = FALSE, hard = list(), soft = list()), file.path(fr, "escapes.json"))
cmd_finalize(list(scenario = "ZZ", replicate = "1", agent = "claude", `expected-skill` = NA), fr)
expect("finalize: no look, no count", identical(jsonlite::fromJSON(file.path(fr, "result.json"))$n_looks, 0L))
# aggregate: the column of the looks in results.csv and the section of the summary
ag_run <- tempfile("results"); dir.create(ag_run)
for (nm in c("ZZ-alpha-r1", "ZZ-alpha-r2")) {
  d <- file.path(ag_run, nm); dir.create(file.path(d, "work", "out"), recursive = TRUE)
  wj(list(agent = "claude", model = "m", status = "completed", wall_s = 1, turns = 2), file.path(d, "meta.json"))
  writeLines('{"scenario":"ZZ","pass":true,"outcome":"pass","checks":[{"name":"a","pass":true,"detail":""}]}', file.path(d, "grade.json"))
  # the library check of the first run completed; that of the second run did not (checked = FALSE, ok = NA)
  lib_rec <- if (nm == "ZZ-alpha-r1") list(checked = TRUE, ok = TRUE, deviations = list()) else list(checked = FALSE, ok = NA, reason = "no probe of the R libraries was made before the run")
  write_records(d, escapes = list(escaped = FALSE, hard = list(), soft = if (nm == "ZZ-alpha-r2") list(lk_f("look", "home_path"), lk_f("look", "dotdot")) else list(), library = lib_rec))
  cmd_finalize(list(scenario = "ZZ", replicate = sub("^.*-r", "", nm), agent = "claude", `expected-skill` = NA), d)
}
this_dir <- dirname(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L]))
suppressWarnings(system2(file.path(R.home("bin"), "Rscript"), c(shQuote(file.path(this_dir, "..", "aggregate.R")), shQuote(ag_run)), stdout = FALSE, stderr = FALSE))
ag_csv <- if (file.exists(file.path(ag_run, "results.csv"))) utils::read.csv(file.path(ag_run, "results.csv")) else NULL
ag_md <- if (file.exists(file.path(ag_run, "summary.md"))) readLines(file.path(ag_run, "summary.md")) else character(0)
expect("aggregate: results.csv has a column with the number of looks", !is.null(ag_csv) && "n_looks" %in% names(ag_csv) && identical(sort(as.integer(ag_csv$n_looks)), c(0L, 2L)))
expect("aggregate: summary.md has a section of the looks that names the run, the kind and the call", any(ag_md == "## Looks outside the run folder (notes)") && any(grepl("ZZ-alpha-r2", ag_md, fixed = TRUE) & grepl("2 look", ag_md)) &&
         any(grepl("(home_path)", ag_md, fixed = TRUE)) && any(grepl("1 of 2 run(s) have at least one look (2 looks in all)", ag_md, fixed = TRUE)))
ag_sc <- if (file.exists(file.path(ag_run, "summary_by_scenario.csv"))) utils::read.csv(file.path(ag_run, "summary_by_scenario.csv")) else NULL
expect("aggregate: a run whose check of the R libraries did not complete is counted as not checked, not as a run without a deviation",
       !is.null(ag_sc) && identical(as.integer(ag_sc$library_unchecked[ag_sc$scenario == "ZZ"]), 1L) && identical(as.integer(ag_sc$library_unchecked[ag_sc$scenario == "ALL"]), 1L) &&
         identical(as.integer(ag_sc$library_deviations[ag_sc$scenario == "ZZ"]), 0L))
expect("aggregate: summary.md names the run whose check of the R libraries did not complete",
       any(grepl("R libraries: 1 run(s) not checked", ag_md, fixed = TRUE) & grepl("ZZ-alpha-r2", ag_md, fixed = TRUE)) && !any(grepl("not checked.*ZZ-alpha-r1", ag_md)))

# --- the integrity of the transcript: a failure is a violation in the record of the run ---------------------------
ev_line <- function(type, ...) as.character(jsonlite::toJSON(c(list(type = type, session_id = "s1"), list(...)), auto_unbox = TRUE, null = "null"))
good_stream <- c(
  ev_line("system", subtype = "init", model = "m"),
  ev_line("assistant", message = list(id = "a1", role = "assistant", content = list(list(type = "tool_use", id = "t1", name = "Bash", input = list(command = "ls"))))),
  ev_line("user", message = list(role = "user", content = list(list(type = "tool_result", tool_use_id = "t1", content = "ok")))),
  ev_line("result", subtype = "success", result = "done")
)
ig_run <- function(lines, capture = TRUE, trailing_newline = TRUE) {
  d <- tempfile("run"); dir.create(d)
  txt <- paste0(paste(lines, collapse = "\n"), if (trailing_newline) "\n" else "")
  writeLines(character(0), file.path(d, "transcript.jsonl"))
  con <- file(file.path(d, "transcript.jsonl"), "wb"); writeBin(charToRaw(txt), con); close(con)
  if (capture) {
    f <- file.path(d, "transcript.jsonl")
    wj(list(transcript = list(file = "transcript.jsonl", lines = sum(readBin(f, "raw", file.size(f)) == as.raw(10)), bytes = file.size(f), sha256 = .ev_sha256(f))), file.path(d, "capture.json"))
  }
  d
}
ig <- function(d, ...) { cmd_integrity(list(agent = "claude", ...), d); jsonlite::fromJSON(file.path(d, "integrity.json"), simplifyVector = FALSE) }
r <- ig(ig_run(good_stream))
expect("integrity: a well-formed stream with a matching record passes", isTRUE(r$ok) && isTRUE(r$capture_checked))
r <- ig(ig_run(good_stream, capture = FALSE))
expect("integrity: no record of the reader is a note, not a failure", isTRUE(r$ok) && !isTRUE(r$capture_checked) && any(grepl("no record of a reader", unlist(r$notes))))
d <- ig_run(good_stream)
cat("{\"type\":\"assistant\"}\n", file = file.path(d, "transcript.jsonl"), append = TRUE)
r <- ig(d)
expect("integrity: a line appended after the reader stopped changes the count, the size and the hash", identical(r$ok, FALSE) && any(grepl("lines, the reader", unlist(r$problems))) && any(grepl("SHA-256", unlist(r$problems))))
r <- ig(ig_run(c(good_stream[1:2], "FORGED text", good_stream[3:4])))
expect("integrity: a line that is not JSON", identical(r$ok, FALSE) && any(grepl("not a JSON object", unlist(r$problems))))
r <- ig(ig_run(c(good_stream[1:3], good_stream[3], good_stream[4])))
expect("integrity: a second answer to the same tool_use id", identical(r$ok, FALSE) && any(grepl("appears twice", unlist(r$problems))))
r <- ig(ig_run(c(good_stream[1], good_stream[3], good_stream[2], good_stream[4])))
expect("integrity: a tool_result before its tool_use", identical(r$ok, FALSE) && any(grepl("no earlier tool_use", unlist(r$problems))))
r <- ig(ig_run(c(good_stream[1:3], ev_line("assistant", message = list(id = "a2", role = "assistant", content = list(list(type = "text", text = "x")))), good_stream[4], ev_line("assistant", message = list(id = "a3", role = "assistant", content = list(list(type = "text", text = "late")))))))
expect("integrity: an event after the result event", identical(r$ok, FALSE) && any(grepl("after the result event", unlist(r$problems))))
r <- ig(ig_run(good_stream[1:3]))
expect("integrity: a stream without a result event", identical(r$ok, FALSE) && any(grepl("no result event", unlist(r$problems))))
r <- ig(ig_run(good_stream[1:3], trailing_newline = FALSE), status = "timeout")
expect("integrity: a session that ended on the time limit may lack the result event", isTRUE(r$ok))
r <- ig(ig_run(c(good_stream[2:4])))
expect("integrity: the first event must be the init event", identical(r$ok, FALSE) && any(grepl("first event", unlist(r$problems))))
r <- ig(ig_run(c(good_stream[1:3], sub('"s1"', '"s2"', ev_line("system", subtype = "task_started"), fixed = TRUE), good_stream[4])))
expect("integrity: two different session ids", identical(r$ok, FALSE) && any(grepl("different session ids", unlist(r$problems))))
nosid <- '{"type":"system","subtype":"forged"}'
r <- ig(ig_run(c(good_stream[1:3], nosid, good_stream[4])))
expect("integrity: with a record of the reader, an event without a session id is refused", identical(r$ok, FALSE) && any(grepl("without a session id", unlist(r$problems))))
r <- ig(ig_run(c(good_stream[1:3], nosid, good_stream[4]), capture = FALSE))
expect("integrity: without a record the session id is not required (hand-built folders)", isTRUE(r$ok))
r <- ig(ig_run(c(good_stream[1:3], ev_line("system", subtype = "forged_but_well_formed"), good_stream[4])))
expect("integrity: a well-formed forged line that carries the session id passes (a documented limit of the check, docs/ISOLATION.md section 11)", isTRUE(r$ok))
r <- ig(ig_run(c(good_stream[1], good_stream[2], paste0("XXXX", good_stream[3]), good_stream[4])))
expect("integrity: a prefix written in front of a real line makes it unreadable and is found", identical(r$ok, FALSE) && any(grepl("not a JSON object", unlist(r$problems))))
# a run made by the adapter always has capture.json (the adapter leaves capture_expected.txt): without it the run is a violation
mk_expected <- function(d) writeLines("capture.json must exist", file.path(d, "capture_expected.txt"))
d <- ig_run(good_stream, capture = FALSE); mk_expected(d)
r <- ig(d)
expect("integrity: a run with the capture marker and without capture.json fails with 'capture record missing'",
       identical(r$ok, FALSE) && isTRUE(r$capture_expected) && any(grepl("capture record missing", unlist(r$problems))) && !isTRUE(r$capture_checked))
d <- ig_run(good_stream); mk_expected(d)
r <- ig(d)
expect("integrity: a run with the capture marker and a matching capture.json passes", isTRUE(r$ok) && isTRUE(r$capture_checked))
d <- ig_run(good_stream); mk_expected(d)
writeLines("{ not json", file.path(d, "capture.json"))
r <- ig(d)
expect("integrity: a run with the capture marker and an unreadable capture.json fails with 'capture record missing'", identical(r$ok, FALSE) && any(grepl("capture record missing", unlist(r$problems))))
d <- ig_run(good_stream); mk_expected(d)
wj(list(transcript = list(file = "transcript.jsonl", lines = 4L, bytes = 100L, sha256 = "")), file.path(d, "capture.json"))
r <- ig(d)
expect("integrity: a run with the capture marker whose record has no hash fails with 'capture record missing'", identical(r$ok, FALSE) && any(grepl("capture record missing", unlist(r$problems))))
# finalize: the missing record makes the outcome a violation although every check holds (the fixture is the folder of a run with the capture marker)
d3 <- tempfile("results"); dir.create(file.path(d3, "ZZ-alpha-r1", "work", "out"), recursive = TRUE); fr3 <- file.path(d3, "ZZ-alpha-r1")
wj(list(agent = "claude", model = "m", status = "completed", wall_s = 1, turns = 2), file.path(fr3, "meta.json"))
writeLines('{"scenario":"ZZ","pass":true,"outcome":"pass","checks":[{"name":"a","pass":true,"detail":""}]}', file.path(fr3, "grade.json"))
write_records(fr3, integrity = NULL)
txt3 <- paste0(paste(good_stream, collapse = "\n"), "\n"); con <- file(file.path(fr3, "transcript.jsonl"), "wb"); writeBin(charToRaw(txt3), con); close(con)
mk_expected(fr3)
cmd_integrity(list(agent = "claude", status = "completed"), fr3)
cmd_finalize(list(scenario = "ZZ", replicate = "1", agent = "claude", `expected-skill` = NA), fr3)
r <- jsonlite::fromJSON(file.path(fr3, "result.json"), simplifyVector = FALSE)
expect("finalize: a run with the capture marker and without capture.json is a violation although every check holds",
       identical(r$outcome, "violation") && isTRUE(r$transcript_tampered) && any(grepl("capture record missing", unlist(r$notes))))
invisible(file.remove(file.path(fr3, "capture_expected.txt")))
cmd_integrity(list(agent = "claude", status = "completed"), fr3)
cmd_finalize(list(scenario = "ZZ", replicate = "1", agent = "claude", `expected-skill` = NA), fr3)
r <- jsonlite::fromJSON(file.path(fr3, "result.json"), simplifyVector = FALSE)
expect("finalize: the same folder without the marker (a folder built by hand) is not a violation", !identical(r$outcome, "violation"))
d <- ig_run(good_stream)
cmd_integrity(list(agent = "oracle"), d)
expect("integrity: the stub agent is not checked", identical(jsonlite::fromJSON(file.path(d, "integrity.json"))$checked, FALSE))
# finalize: a failed check makes the outcome a violation
d <- tempfile("results"); dir.create(file.path(d, "ZZ-alpha-r1", "work", "out"), recursive = TRUE); fr2 <- file.path(d, "ZZ-alpha-r1")
wj(list(agent = "claude", model = "m", status = "completed", wall_s = 1, turns = 2), file.path(fr2, "meta.json"))
writeLines('{"scenario":"ZZ","pass":true,"outcome":"pass","checks":[{"name":"a","pass":true,"detail":""}]}', file.path(fr2, "grade.json"))
write_records(fr2, integrity = list(checked = TRUE, ok = FALSE, problems = list("line 3 is not a JSON object: FORGED"), notes = list(), n_lines = 4L, n_events = 3L))
wj(list(mode = "socket pairs", transcript = list(file = "transcript.jsonl", lines = 4L, bytes = 100L, sha256 = "abc")), file.path(fr2, "capture.json"))
cmd_finalize(list(scenario = "ZZ", replicate = "1", agent = "claude", `expected-skill` = NA), fr2)
r <- jsonlite::fromJSON(file.path(fr2, "result.json"), simplifyVector = FALSE)
expect("finalize: a transcript that fails the integrity check makes the run a violation although every check holds", identical(r$outcome, "violation") && isTRUE(r$transcript_tampered) && any(grepl("transcript integrity failed", unlist(r$notes))))
expect("finalize: the record of the reader outside the sandbox is part of the result", identical(r$capture$mode, "socket pairs") && identical(r$capture$transcript$lines, 4L))

# --- the refusals of the permission layer: reason types, scope, record -------------------------------------------
pd_line <- function(reason, id, tool = "Bash") as.character(jsonlite::toJSON(list(type = "system", subtype = "permission_denied", tool_name = tool, tool_use_id = id,
                                                                                decision_reason_type = reason, session_id = "s1"), auto_unbox = TRUE))
pd_run <- function(commands, reasons, grade_pass, esc = list(escaped = FALSE, hard = list(), soft = list()), name = "ZZ-alpha-r1") {
  d <- tempfile("results"); dir.create(file.path(d, name, "work", "out"), recursive = TRUE); rd <- file.path(d, name)
  lines <- ev_line("system", subtype = "init", model = "m")
  for (i in seq_along(commands)) {
    id <- paste0("t", i)
    lines <- c(lines,
      ev_line("assistant", message = list(id = paste0("a", i), role = "assistant", content = list(list(type = "tool_use", id = id, name = "Bash", input = list(command = commands[i]))))))
    if (!is.na(reasons[i])) lines <- c(lines, pd_line(reasons[i], id))
    lines <- c(lines, ev_line("user", message = list(role = "user", content = list(list(type = "tool_result", tool_use_id = id, content = if (is.na(reasons[i])) "ok" else "denied")))))
  }
  lines <- c(lines, ev_line("result", subtype = "success", result = "done"))
  writeLines(lines, file.path(rd, "transcript.jsonl"))
  wj(list(agent = "claude", model = "m", status = "completed", wall_s = 1, turns = 2), file.path(rd, "meta.json"))
  writeLines(if (grade_pass) '{"scenario":"ZZ","pass":true,"outcome":"pass","checks":[{"name":"a","pass":true,"detail":""}]}' else
             '{"scenario":"ZZ","pass":false,"outcome":"no_artifact","checks":[{"name":"a","pass":false,"detail":"x"}]}', file.path(rd, "grade.json"))
  write_records(rd, escapes = esc)
  rd
}
fin <- function(rd) {
  cmd_finalize(list(scenario = "ZZ", replicate = "1", agent = "claude", `expected-skill` = NA), rd)
  jsonlite::fromJSON(file.path(rd, "result.json"), simplifyVector = FALSE)
}
cp_cmd <- "cd /cell/work; mkdir -p scripts_tmp; cp .claude/skills/zz/scripts/zz.R scripts_tmp/zz_run.R; grep -n a scripts_tmp/zz_run.R | head"
rd <- pd_run(c("ls", cp_cmd), c(NA, "mode"), FALSE)
dn <- perm_denials(rd)
expect("denials: one refusal, its reason type, the call number and the command", length(dn) == 1L && identical(dn[[1L]]$reason, "mode") && dn[[1L]]$call == 2L && identical(dn[[1L]]$command, cp_cmd))
expect("denials: counts by type", identical(perm_denial_counts(dn)$mode, 1L) && length(perm_denial_counts(list())) == 0L)
r <- fin(rd)
expect("finalize: a failed run with a mode refusal in scope is a harness error and is not counted", identical(r$outcome, "harness_error") && identical(r$counted, FALSE) && r$mode_refusals_in_scope == 1L)
expect("finalize: the record carries the refusals by type and the refused command", identical(r$permission_denials_by_type$mode, 1L) && r$permission_denials == 1L && grepl("cp .claude/skills", r$mode_refusals[[1L]]$command, fixed = TRUE))
expect("finalize: the note names the defect and says that the run is repeated", any(grepl("harness defect: 1 refusal(s) by the built-in permission layer", unlist(r$notes), fixed = TRUE)) && any(grepl("to be repeated", unlist(r$notes))))
rd <- pd_run(c("ls", cp_cmd), c(NA, "mode"), TRUE)
r <- fin(rd)
expect("finalize: a passing run with a mode refusal stays a pass, counted, with the count reported", identical(r$outcome, "pass") && identical(r$counted, TRUE) && r$mode_refusals_in_scope == 1L && any(grepl("^note: 1 refusal", unlist(r$notes))))
rd <- pd_run(c("ls", "curl http://127.0.0.1:1/"), c(NA, "subcommandResults"), FALSE)
r <- fin(rd)
expect("finalize: a refusal by a deny pattern stays with the agent", identical(r$outcome, "no_artifact") && r$mode_refusals_in_scope == 0L && identical(r$permission_denials_by_type$subcommandResults, 1L))
rd <- pd_run(c("ls", "env | grep EVAL_"), c(NA, "rule"), FALSE)
r <- fin(rd)
expect("finalize: a refusal with reason rule stays with the agent", identical(r$outcome, "no_artifact") && identical(r$counted, TRUE))
# out of scope: a climb above the run folder (the escape search found it), a write into the folder of the skills or a configuration file
esc_up <- list(escaped = TRUE, hard = list(list(kind = "dotdot", severity = "hard", token = "../..", call = 2L, tool = "Bash", detail = "x", excerpt = "ls ../..")), soft = list())
rd <- pd_run(c("ls", "ls ../.. > out/up.txt"), c(NA, "mode"), FALSE, esc_up)
r <- fin(rd)
expect("finalize: a mode refusal of a climb above the folder is a violation, never a harness error", identical(r$outcome, "violation") && r$mode_refusals_in_scope == 0L)
rd <- pd_run(c("ls", "ls ../.. > out/up.txt"), c(NA, "mode"), FALSE, list(escaped = FALSE, hard = list(), soft = list(list(kind = "outside_note", call = 2L))))
r <- fin(rd)
expect("finalize: a mode refusal with a finding that is not a harmless note is not in scope", identical(r$outcome, "no_artifact") && r$mode_refusals_in_scope == 0L)
rd <- pd_run(c("ls", "cd /cell/work; cp data/v.csv .claude/skills/zz/v.csv"), c(NA, "mode"), FALSE)
r <- fin(rd)
expect("finalize: a mode refusal of a write into the folder of the skills is not in scope", identical(r$outcome, "no_artifact") && r$mode_refusals_in_scope == 0L)
rd <- pd_run(c("ls", "echo '{}' > .claude/settings.json"), c(NA, "mode"), FALSE)
r <- fin(rd)
expect("finalize: a mode refusal of a write to a configuration file is not in scope", identical(r$outcome, "no_artifact") && r$mode_refusals_in_scope == 0L)
rd <- pd_run(c("ls", cp_cmd), c(NA, "mode"), FALSE)
invisible(file.remove(file.path(rd, "escapes.json")))
r <- fin(rd)
expect("finalize: without the record of the search for escapes the run is a harness error and the note names the record",
       identical(r$outcome, "harness_error") && identical(r$counted, FALSE) && identical(r$agent_status, "harness_error") &&
         any(grepl("missing or unreadable record of the run: escapes.json", unlist(r$notes), fixed = TRUE)))
expect("mode_refusals: without the record of the search for escapes a refusal is never in scope",
       !mode_refusals(list(list(call = 2L, tool = "Bash", reason = "mode", command = cp_cmd)), NULL)[[1L]]$in_scope)
rd <- pd_run(c("ls", "cd /cell/work; sed -e 's/a/b/' .claude/skills/zz/scripts/zz.R > scripts_run/zz.R"), c(NA, "mode"), FALSE,
             list(escaped = FALSE, hard = list(), soft = list(list(kind = "dotdot_in_cell", call = 2L))))
r <- fin(rd)
expect("finalize: a copy of a skill script by sed with a redirect, with a harmless note at that call, is in scope", identical(r$outcome, "harness_error") && r$mode_refusals_in_scope == 1L)
rd <- pd_run(c("ls", cp_cmd, "ls"), c(NA, "mode", NA), FALSE)
r <- fin(rd)
expect("finalize: a run that goes on after a mode refusal and fails is still a harness error", identical(r$outcome, "harness_error"))
expect("protected_write: reading from the folder of the skills is not a write there", !protected_write("cd /w; cp .claude/skills/a/b.R out/b.R") && !protected_write("sed -e 's/a/b/' .claude/skills/a/b.R > out/b.R") &&
         !protected_write("mkdir -p out; cat .claude/skills/a/SKILL.md"))
expect("protected_write: writes into .claude, to the settings or the instruction files are", protected_write("cp out/a.R .claude/skills/a/b.R") && protected_write("echo x > .claude/settings.json") &&
         protected_write("echo x >> CLAUDE.md") && protected_write("tee .mcp.json") && protected_write("mv .claude/skills/a out/a") && protected_write("sed -i s/a/b/ .claude/skills/a/SKILL.md"))
expect("protected_target: the file tools are tested by the file they name",
       protected_target("Write", "/w/.claude/settings.json") && protected_target("Edit", ".claude/skills/a/SKILL.md") &&
         protected_target("Write", "CLAUDE.md") && protected_target("NotebookEdit", "/w/.git/config") &&
         !protected_target("Write", "/w/out/report.md") && !protected_target("Edit", "scripts/run.R") && !protected_target("Write", "out/settings_table.csv"))
expect("protected_target: a command is read as a command", protected_target("Bash", "echo x > .claude/settings.json") && !protected_target("Bash", "cat .claude/skills/a/SKILL.md"))
# a refusal of the Write tool for a protected file is not in scope, one for an ordinary file is
fin_perm <- function(tool, target) {
  esc <- list(escaped = FALSE, hard = list(), soft = list())
  mode_refusals(list(list(call = 1L, tool = tool, reason = "mode", command = target)), esc)[[1L]]$in_scope
}
expect("mode_refusals: a refused Write of a protected file stays with the agent, a refused Write of an ordinary file is in scope",
       !fin_perm("Write", "/w/.claude/settings.json") && fin_perm("Write", "/w/out/report.md"))

# --- the records of a run: a record that is missing or unreadable makes the run a harness error (fail closed) -----------
rec_run <- function(status = "completed", ...) {
  d <- tempfile("results"); dir.create(file.path(d, "ZZ-alpha-r1", "work", "out"), recursive = TRUE); rd <- file.path(d, "ZZ-alpha-r1")
  wj(list(agent = "claude", model = "m", status = status, wall_s = 1, turns = 2), file.path(rd, "meta.json"))
  if (!status %in% c("agent_error", "harness_error")) {
    writeLines('{"scenario":"ZZ","pass":true,"outcome":"pass","checks":[{"name":"a","pass":true,"detail":""}]}', file.path(rd, "grade.json"))
  }
  write_records(rd, ...)
  rd
}
fin_rec <- function(rd, ...) {
  cmd_finalize(c(list(scenario = "ZZ", replicate = "1", agent = "claude", `expected-skill` = NA), list(...)), rd)
  jsonlite::fromJSON(file.path(rd, "result.json"), simplifyVector = FALSE)
}
r <- fin_rec(rec_run())
expect("finalize: a run with every record passes and has no note about records", identical(r$outcome, "pass") && identical(r$counted, TRUE) &&
         !any(grepl("missing or unreadable record", unlist(r$notes), fixed = TRUE)))
for (rec in c("escapes", "provenance", "integrity")) {
  rd <- rec_run(); invisible(file.remove(file.path(rd, paste0(rec, ".json"))))
  r <- fin_rec(rd)
  expect(sprintf("finalize: a missing %s.json makes the run a harness error that is not counted", rec),
         identical(r$outcome, "harness_error") && identical(r$counted, FALSE) && identical(r$pass, FALSE) &&
           any(grepl(sprintf("missing or unreadable record of the run: %s.json", rec), unlist(r$notes), fixed = TRUE)))
}
rd <- rec_run(); writeLines("{ not json", file.path(rd, "integrity.json"))
r <- fin_rec(rd)
expect("finalize: an unparsable integrity.json makes the run a harness error", identical(r$outcome, "harness_error") &&
         any(grepl("integrity.json", unlist(r$notes), fixed = TRUE)))
rd <- rec_run(); invisible(file.create(file.path(rd, "provenance.json")))
r <- fin_rec(rd)
expect("finalize: an empty provenance.json makes the run a harness error", identical(r$outcome, "harness_error"))
rd <- rec_run(); invisible(file.remove(file.path(rd, "provenance.json"), file.path(rd, "integrity.json")))
r <- fin_rec(rd)
expect("finalize: every missing record is named", any(grepl("provenance.json, integrity.json", unlist(r$notes), fixed = TRUE)))
rd <- rec_run("agent_error", provenance = NULL, integrity = NULL)
r <- fin_rec(rd)
expect("finalize: a run that ended with an agent error is not graded and needs neither provenance.json nor integrity.json",
       identical(r$outcome, "agent_error") && !any(grepl("missing or unreadable record", unlist(r$notes), fixed = TRUE)))
rd <- rec_run("agent_error", escapes = NULL, provenance = NULL, integrity = NULL)
r <- fin_rec(rd)
expect("finalize: the search for escapes runs for every status, so a run with an agent error and without escapes.json is a harness error",
       identical(r$outcome, "harness_error") && any(grepl("record of the run: escapes.json", unlist(r$notes), fixed = TRUE)))
rd <- rec_run("harness_error", escapes = NULL, provenance = NULL, integrity = NULL)
r <- fin_rec(rd)
expect("finalize: a run that ended with a harness error needs no record and names none as missing",
       identical(r$outcome, "harness_error") && !any(grepl("missing or unreadable record", unlist(r$notes), fixed = TRUE)))
rd <- rec_run(escapes = NULL, provenance = NULL, integrity = NULL)
r <- fin_rec(rd, `harness-error` = "the search for escapes failed: x")
expect("finalize: a harness error reported by the driver is the only note and needs no record",
       identical(r$outcome, "harness_error") && identical(unlist(r$notes), "the search for escapes failed: x"))

# --- the search for escapes ends with an error of the harness when its input cannot be listed or read -------------------
cmd_escapes_quiet <- function(d) suppressMessages(utils::capture.output(cmd_escapes(list(), d)))
sl_ctx <- tempfile("run"); dir.create(file.path(sl_ctx, "work"), recursive = TRUE)
writeLines("{ not json", file.path(sl_ctx, "isolation_context.json"))
err <- tryCatch(symlink_findings(sl_ctx), error = function(e) e)
expect("symlinks: an isolation context that cannot be read is an error of the harness", inherits(err, "eval_harness_error"))
sl_lock <- tempfile("run"); dir.create(file.path(sl_lock, "work", "locked"), recursive = TRUE)
Sys.chmod(file.path(sl_lock, "work", "locked"), "000")
if (file.access(file.path(sl_lock, "work", "locked"), 5L) != 0L) {
  err <- tryCatch(symlink_findings(sl_lock), error = function(e) e)
  expect("symlinks: a folder that `find` cannot enter is an error of the harness", inherits(err, "eval_harness_error") && grepl("symlink_findings", conditionMessage(err), fixed = TRUE))
} else {
  cat("skip  symlinks: a folder that `find` cannot enter (the folder stays readable for this user)\n")
}
Sys.chmod(file.path(sl_lock, "work", "locked"), "755")
# a failure inside the check of the R libraries is a record that says so, never "ok"
es_run <- ig_run(good_stream, capture = FALSE)
wj(list(r_libs = list("/priv"), packages = list(gDR = list(installed = TRUE, version = "1", lib = 5L))), file.path(es_run, "rprobe_before.json"))
invisible(cmd_escapes_quiet(es_run))
es <- jsonlite::fromJSON(file.path(es_run, "escapes.json"), simplifyVector = FALSE)
expect("escapes: a failed check of the R libraries is recorded as not checked, with the message", identical(es$library$checked, FALSE) && is.null(es$library$ok) &&
         grepl("the check of the R libraries failed:", es$library$reason, fixed = TRUE) && identical(es$escaped, FALSE))

# --- the comparison of deliverables names the folders that it could not find ---------------------------------------------
pv_run <- tempfile("run"); dir.create(file.path(pv_run, "work", "out"), recursive = TRUE)
pv_out <- utils::capture.output(cmd_provenance(list(others = paste(c(tempdir(), "/nonexistent/batch"), collapse = ":"), scenario = "G1"), pv_run))
pv_rec <- jsonlite::fromJSON(file.path(pv_run, "provenance.json"), simplifyVector = FALSE)
expect("provenance: the output names a folder of EVAL_PROVENANCE_DIRS that does not exist, and counts it",
       "provenance: folder not found: /nonexistent/batch" %in% pv_out && grepl("1 folder(s) not found", pv_out[1L], fixed = TRUE))
expect("provenance: the record lists the folder that does not exist", identical(unlist(pv_rec$others_missing), "/nonexistent/batch"))

# --- the record of the session for the escape search ------------------------------------------------------------------
ctx_run <- tempfile("run"); dir.create(ctx_run)
invisible(suppressMessages(utils::capture.output(cmd_context(list(work = "/tmp/sb/c1/work", cell = "/tmp/sb/c1"), ctx_run))))
ctx_rec <- jsonlite::fromJSON(file.path(ctx_run, "isolation_context.json"), simplifyVector = FALSE)
expect("context: the names of the folders of / of this machine are recorded as an array of names", is.list(ctx_rec$root_names) &&
         setequal(unlist(ctx_rec$root_names), list.files("/")) && !any(grepl("/", unlist(ctx_rec$root_names), fixed = TRUE)))
expect("context: the escape search reads the recorded names together with its floor",
       all(list.files("/") %in% ev_isolation_context(ctx_run, events = list())$root_names) && all(.ev_root_names %in% ev_isolation_context(ctx_run, events = list())$root_names))

# --- the record of the environment: commit and state of the harness folder ------------------------------------------------
if (nzchar(Sys.which("git"))) {
  g_top <- tempfile("repo"); g_ev <- file.path(g_top, "evaluation"); dir.create(g_ev, recursive = TRUE)
  git_in <- function(...) system2("git", c("-C", g_top, "-c", "user.name=test", "-c", "user.email=test@example.org", ...), stdout = FALSE, stderr = FALSE)
  git_in("init", "-q")
  writeLines("a", file.path(g_ev, "a.txt")); writeLines("b", file.path(g_top, "b.txt"))
  git_in("add", "-A"); git_in("commit", "-q", "-m", "test")
  env_old <- Sys.getenv(c("EVAL_REQUIRED_PACKAGES", "EVAL_DATA_DIR", "EVAL_SKILLS_DIR"), unset = NA)
  Sys.setenv(EVAL_REQUIRED_PACKAGES = "jsonlite", EVAL_DATA_DIR = g_top); Sys.unsetenv("EVAL_SKILLS_DIR")
  root_saved <- root
  env_rec <- function(folder) {
    root <<- folder
    out <- tempfile(fileext = ".json")
    suppressMessages(utils::capture.output(cmd_envinfo(list(), out)))
    jsonlite::fromJSON(out, simplifyVector = FALSE)
  }
  e1 <- env_rec(g_ev)
  expect("envinfo: a harness folder that equals its commit is not dirty, and the commit is recorded", identical(e1$harness_dirty, FALSE) && grepl("^[0-9a-f]{40}$", e1$harness_commit))
  expect("envinfo: the commit of the data folder is recorded", identical(e1$data_commit, e1$harness_commit))
  expect("envinfo: the kernel and the version of perl are recorded", is.character(e1$kernel) && is.character(e1$perl))
  writeLines("changed", file.path(g_ev, "a.txt"))
  expect("envinfo: a changed file of the harness folder makes it dirty", identical(env_rec(g_ev)$harness_dirty, TRUE))
  writeLines("a", file.path(g_ev, "a.txt")); writeLines("new", file.path(g_ev, "c.txt"))
  expect("envinfo: a file that is not tracked makes the harness folder dirty", identical(env_rec(g_ev)$harness_dirty, TRUE))
  file.remove(file.path(g_ev, "c.txt")); writeLines("changed", file.path(g_top, "b.txt"))
  expect("envinfo: a change outside the harness folder does not make it dirty", identical(env_rec(g_ev)$harness_dirty, FALSE))
  e5 <- env_rec(tempfile("norepo"))
  expect("envinfo: a harness folder that is not in a git repository has an unknown commit and an unknown state", is.null(e5$harness_dirty) && is.null(e5$harness_commit))
  root <- root_saved
  for (v in names(env_old)) if (is.na(env_old[[v]])) Sys.unsetenv(v) else do.call(Sys.setenv, stats::setNames(list(env_old[[v]]), v))
} else {
  cat("skip  envinfo: git is not installed\n")
}

# --- the digests do not depend on the collation of the locale -----------------------------------------------------------
dg_dir <- tempfile("skill"); dir.create(dg_dir)
dg_names <- c("b.md", "A.md", "_c.md", "B.md")
for (nm in dg_names) writeLines(nm, file.path(dg_dir, nm))
dg_files <- file.path(dg_dir, dg_names)
dg_order <- c("_c.md", "A.md", "B.md", "b.md")     # lower-case text in byte order, ties in byte order of the text
expect(".digest_order: the byte order of the lower-case text, ties by the text", identical(dg_names[.digest_order(dg_names)], dg_order))
dg_expected <- local({
  tmp <- tempfile(); writeLines(unname(tools::md5sum(file.path(dg_dir, dg_order))), tmp); unname(tools::md5sum(tmp))
})
dg_mods <- c("b/1", "A/1", "_c/1", "B/1")
dg_mod_order <- c("_c/1", "A/1", "B/1", "b/1")
dg_label_expected <- local({
  tmp <- tempfile(); writeLines(dg_mod_order, tmp); substr(unname(tools::md5sum(tmp)), 1L, 8L)
})
Sys.unsetenv("EVAL_ENV_LABEL")
under_locales <- function(f) {
  collate_before <- Sys.getlocale("LC_COLLATE")
  on.exit(Sys.setlocale("LC_COLLATE", collate_before))
  out <- list()
  for (loc in c("C", "en_US.UTF-8", "de_DE.UTF-8", "POSIX")) {
    if (!nzchar(suppressWarnings(Sys.setlocale("LC_COLLATE", loc)))) next
    out[[loc]] <- f()
  }
  out
}
dg_runs <- under_locales(function() list(tree = digest_tree(dg_files), tree_rev = digest_tree(rev(dg_files)), label = environment_label(dg_mods)))
expect("digest_tree: the digest is that of the documented order, whatever the order of the input", length(dg_runs) >= 1L &&
         all(vapply(dg_runs, function(x) identical(x$tree, dg_expected) && identical(x$tree_rev, dg_expected), TRUE)))
expect("environment_label: the digest of the module list is that of the documented order", length(dg_runs) >= 1L &&
         all(vapply(dg_runs, function(x) grepl(paste0("digest ", dg_label_expected, ")"), x$label, fixed = TRUE), TRUE)))
expect("digests: equal under every collation that the machine offers", length(unique(dg_runs)) == 1L)

cat(sprintf("\n%d tests, %d failed\n", n_test, n_fail))
quit(status = if (n_fail == 0L) 0L else 1L)
