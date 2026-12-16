#!/usr/bin/env Rscript
# Per-run steps of driver/export_record.sh that need R: the digests of the published stream, the final message and the check of the skill text.
#
#   record_files.R <run folder> <published run folder> <staging folder>
#
# Inputs:  the graded run folder as the driver leaves it (capture.json, integrity.json, result.json, transcript.jsonl, meta.json,
#          skills_installed/) and the published run folder, in which transcript.jsonl is already the substituted text.
# Outputs: <staging folder>/capture.json, integrity.json and result.json (made from the originals, not yet substituted: the shell script
#          passes them through record_sanitise.pl), and <published run folder>/final_message.txt (the text of the last message of the
#          main thread, as ev_last_message() returns it; empty when the session has none). Standard output: one line
#          "skills_set <id>", where the id is the first 12 hexadecimal digits of the SHA-256 of the lines "<skill> <tab> <tree_md5>" (skills
#          in byte order), taken from the environment record of the run, or "none" when the record names no skill.
# Assumptions: the substituted transcript has the lines of the original, one to one (the substitutions change no newline).
#
# The stream. After the substitutions the published transcript has other bytes than the stream that the reader outside the barrier
# recorded. capture.json and the two copies of it in result.json (capture and transcript_integrity) state the lines, the bytes and the SHA-256 of the
# published file, and keep the recorded values under "as_recorded". The integrity check is made again on the published file, with the
# grammar and the comparison with those values. Before anything is written, the recorded values are compared with the original file.
#
# Exit status: 0 done; 2 a file of the run is missing or unreadable; 4 a comparison failed (the record of the stream does not match the
# original transcript, the check of the published stream fails where that of the original held, or a skill folder does not match its recorded digest).

script_path <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])
source(file.path(dirname(normalizePath(script_path)), "tools.R"))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 3L) {
  message("usage: record_files.R <run folder> <published run folder> <staging folder>")
  quit(status = 2L)
}
rundir <- args[1L]
pubdir <- args[2L]
staging <- args[3L]
run <- basename(normalizePath(rundir))
fail <- function(status, ...) {
  message("export_record: run ", run, ": ", ...)
  quit(status = status)
}

need_json <- function(name) {
  x <- read_json_file(file.path(rundir, name))
  if (is.null(x)) fail(2L, name, " is missing, empty or not valid JSON")
  x
}
cap <- need_json("capture.json")
integ <- need_json("integrity.json")
res <- need_json("result.json")
meta <- need_json("meta.json")
dir.create(staging, recursive = TRUE, showWarnings = FALSE)

stream_stats <- function(f) {
  raw <- readBin(f, "raw", n = file.size(f))
  list(lines = sum(raw == as.raw(0x0a)), bytes = length(raw), sha256 = .ev_sha256(f))
}
orig <- stream_stats(file.path(rundir, "transcript.jsonl"))
pub <- stream_stats(file.path(pubdir, "transcript.jsonl"))
if (orig$lines != pub$lines) fail(4L, "the published transcript has ", pub$lines, " lines, the original ", orig$lines)

# the record of the reader outside the barrier (absent for a run made without one) must describe the original file
recorded <- if (is.list(cap$transcript) && !is.null(cap$transcript$sha256) && nzchar(cap$transcript$sha256)) cap$transcript else NULL
if (!is.null(recorded)) {
  if (!identical(as.numeric(recorded$lines), as.numeric(orig$lines)) || !identical(as.numeric(recorded$bytes), as.numeric(orig$bytes)) ||
      !identical(tolower(as.character(recorded$sha256)), orig$sha256)) {
    fail(4L, "capture.json does not describe transcript.jsonl (lines, bytes or SHA-256 differ)")
  }
  cap$transcript <- list(file = recorded$file, lines = pub$lines, bytes = pub$bytes, sha256 = pub$sha256,
                         as_recorded = list(lines = orig$lines, bytes = orig$bytes, sha256 = orig$sha256))
}

# the integrity check on the published file
reader <- if (is.null(recorded)) NULL else list(lines = pub$lines, bytes = pub$bytes, sha256 = pub$sha256)
chk <- ev_transcript_integrity(pubdir, capture = reader, status = if (is.character(meta$status)) meta$status else NA_character_,
                               capture_expected = isTRUE(integ$capture_expected))
if (isTRUE(integ$ok) && !isTRUE(chk$ok)) fail(4L, "the integrity check holds for the original transcript and fails for the published one: ", paste(utils::head(chk$problems, 3L), collapse = "; "))
as_rec <- list(sha256 = integ$sha256, n_lines = integ$n_lines)
integ$n_lines <- chk$n_lines
integ$n_events <- chk$n_events
integ$sha256 <- chk$sha256
integ$ok <- chk$ok
integ$problems <- as.list(chk$problems)
integ$notes <- as.list(chk$notes)
integ$as_recorded <- as_rec

# result.json repeats both records
if (!is.null(res$capture)) res$capture <- cap
if (!is.null(res$transcript_integrity)) res$transcript_integrity <- integ
write_json_file(cap, file.path(staging, "capture.json"))
write_json_file(integ, file.path(staging, "integrity.json"))
write_json_file(res, file.path(staging, "result.json"))

# the final message
msg <- ev_last_message(pubdir)
con <- file(file.path(pubdir, "final_message.txt"), open = "wb")
if (!is.na(msg)) writeBin(c(charToRaw(enc2utf8(msg)), as.raw(0x0a)), con)
close(con)

# the text of the skills: every installed folder equals its recorded digest
sk <- res$environment$skills
set_lines <- character(0)
if (is.list(sk) && length(sk) > 0L) {
  for (s in sort(names(sk), method = "radix")) {
    sd <- file.path(rundir, "skills_installed", s)
    if (!dir.exists(sd)) fail(2L, "skills_installed/", s, " is missing")
    files <- list.files(sd, recursive = TRUE, full.names = TRUE)
    if (!identical(digest_tree(files), as.character(sk[[s]]$tree_md5))) fail(4L, "skills_installed/", s, " does not match the digest recorded in result.json")
    set_lines <- c(set_lines, paste0(s, "\t", sk[[s]]$tree_md5))
  }
}
tmp <- tempfile()
writeLines(set_lines, tmp)
cat("skills_set\t", if (length(set_lines) > 0L) substr(.ev_sha256(tmp), 1L, 12L) else "none", "\n", sep = "")
