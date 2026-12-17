#!/usr/bin/env bash
# Make the public record of graded runs: the files of every run that describe the request, the session and the verdict, with the names and
# identifiers of the machine substituted, the skills that were installed, and the index and the tables of the runs.
#
#   export_record.sh [options] <run folder | results folder | list file>... <output folder>
#   export_record.sh --check <record folder>
#
# Options:
#   --strict FILE         results.csv of a grading of the same runs under other rules (the format of aggregate.R), kept as recorded data:
#                         the column outcome_strict of index.csv, table_s2.csv, strict_results.csv (see record_tables.R)
#   --adjudications FILE  columns run, strict_grading, transcript_shows: one row for each run whose outcome differs between the two gradings
#                         (table_s3.csv); needs --strict
#   --rules FILE          a file of site rules (below); repeatable
#   --readme FILE         a text copied to README.md of the record; the scan covers it
#
# Sources. A run folder is a folder with result.json (a graded run as run_one.sh leaves it); a results folder is a folder whose subfolders are
# run folders (names that start with "_" are not runs); a list file has one run folder or results folder per line (blank lines and lines
# that start with # are ignored; a relative path is read from the folder of the list file). The name of a run is the name of its folder and
# must be unique. The graded runs of the record can lie in several results folders.
#
# Output. The output folder must not exist or must be empty. It is built next to its final place and moved there when every step and
# the scan have passed; on any error nothing is left. The folder holds
#   runs/<RUN>/       prompt.txt agent_command.txt transcript.jsonl final_message.txt meta.json result.json grade.json escapes.json
#                     isolation_context.json sandbox.json provenance.json capture.json integrity.json rprobe_before.json rprobe_after.json
#                     inputs.sha256 inputs_after.sha256 and stage_inputs.sha256.json when the run has it
#   skills/           INDEX.tsv (the sets of installed skill text and their runs) and <set>/<skill>/... (the text, byte for byte)
#   index.csv checks.csv table1.csv table_s2.csv record.json   (driver/record_tables.R); with --strict also strict_results.csv, and with
#                     --adjudications also table_s3.csv
#   sanitisation_counts.tsv   rule, applications, files
#   README.md         when --readme is given
#   MANIFEST.sha256   "<sha256>  <path>" for every other file, in byte order of the path
# The export reads no deliverable of a run (nothing below work/ or data/). A file that a run must have and lacks is named with the run and
# stops the export, after all runs have been looked at (there is no option to skip a run).
#
# Substitutions (driver/lib/record_sanitise.pl). Every text file is passed through the same rules, so that equal strings stay equal:
#   1. paths that the run records itself (isolation_context.json: the results folder, the harness folder, the data folder, the folder of the
#      agent configuration) and the library folders of EVAL_R_LIBS, replaced by /results, /opt/gdr-eval/evaluation, /opt/gdr-eval/gDRworkshops,
#      /home/evaluser/.claude and /opt/gdr-eval/lib; the results folders of the sources, by /results
#   2. the site rules: the files named by --rules and by EVAL_EXPORT_RULES (colon separated), then the pairs <text>=<label> of EVAL_EXPORT_MASK
#      (blank separated; literal texts). A site rule names a private string on its left side, so the file is not published
#      (driver/record_rules.example.tsv shows the form). The rules cover what only the site knows: the account, the group, the software tree,
#      the names of the machines, the names of scheduler folders
#   3. the home folder and the login name of the account that makes the export, replaced by /home/evaluser and evaluser
#   4. the built-in rules: random names of the cell and configuration folders, identifiers of the session and of the provider, signatures
#      of thinking blocks, the list of environment modules, IPv4 addresses and host names of the shapes that driver/lib/record_sanitise.pl
#      describes (public hosts, loopback and documentation addresses stay)
# The digest and the size of the transcript change with the substitutions: capture.json, integrity.json and result.json state those of the
# published file and keep the recorded values under as_recorded (lib/record_files.R).
#
# The scan. Before the folder is moved into place every file and every path is searched for what must not be published (lib/record_sanitise.pl
# scan): a home folder other than /home/evaluser, /Users/, /root/, /scratch/, an e-mail address, an IPv4 address or a host name that is not of an allowed shape, a credential-like string (the forms ya29.<characters> and AIza<characters> included), a NUL byte, text that is
# not UTF-8, a file above 1 MB, the login name and the host name of this machine as words, the home folder of this account, and the Perl regular
# expression EVAL_EXPORT_FORBID. A finding prints "export_record: forbidden pattern <id> in <file>:<line>" (never the text) and ends the
# export with status 3. The scan finds the names it is told; EVAL_EXPORT_RULES and EVAL_EXPORT_FORBID name the strings of a site.
#
# --check <record folder> checks a record that exists: the checksums of MANIFEST.sha256, the scan (the generic patterns and EVAL_EXPORT_FORBID;
# the names of the account and the machine that made the record are not known to the reader), and driver/record_tables.R --check, which
# compares the digests that the record holds with the files they describe (the SHA-256, the lines and the bytes of each transcript against
# capture.json, integrity.json and their copies in result.json; the digest of each folder of skills/ against the digest that the runs record;
# the identifier of each set of skills against those digests; a line names the run or the set) and then the tables (they equal what the runs
# give). A transcript or a skill text that is changed together with MANIFEST.sha256 is found by the digests. Status 0 when all hold.
#
# Determinism. The output holds no time, no host name and no process identifier; paths are visited in byte order; the pseudonyms depend on
# the text and the run name only. Two exports of the same runs with the same rules give the same files.
#
# Requirements: bash, perl 5.10 with core modules, sort, sed, awk, find, sha256sum or shasum, Rscript with jsonlite (as the rest of driver/).
# Exit status: 0 done; 1 other error; 2 usage error, a missing input, or a run that cannot be read (the run is named); 3 the scan found a
# forbidden pattern; 4 a comparison failed (the stream or the skill text does not match its record, the adjudications do not match the runs).

set -uo pipefail
DRIVER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$DRIVER_DIR/lib/common.sh"
ev_load_site_env
export LC_ALL=C

usage() { sed -n '2,/^$/{/^$/!p;}' "$0" | sed 's/^# \{0,1\}//' >&2; }
fail() { ev_err "export_record: $*"; }

RUN_FILES="prompt.txt agent_command.txt transcript.jsonl meta.json result.json grade.json escapes.json isolation_context.json sandbox.json provenance.json capture.json integrity.json rprobe_before.json rprobe_after.json inputs.sha256 inputs_after.sha256"
SANITISED_COPY="prompt.txt agent_command.txt transcript.jsonl meta.json grade.json escapes.json isolation_context.json sandbox.json provenance.json rprobe_before.json rprobe_after.json inputs.sha256 inputs_after.sha256 stage_inputs.sha256.json"
STAGED_JSON="capture.json integrity.json result.json"
SANITISE="$DRIVER_DIR/lib/record_sanitise.pl"
TAB="$(printf '\t')"

sha256_of() { # <file>: "<sha256>  <file>"
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi
}

# account_home <login>: the home folder of the account from the user database; empty when it is not known
account_home() {
  local h=""
  if command -v getent >/dev/null 2>&1; then h="$(getent passwd "$1" 2>/dev/null | cut -d: -f6)"; fi
  printf '%s' "$h"
}

# scan_args <names>: fills SCAN_ARGS with the expression of the site and, when <names> is yes, the names of this machine and this account
scan_args() {
  SCAN_ARGS=()
  local w t seen=" "
  if [ -n "${EVAL_EXPORT_FORBID:-}" ]; then SCAN_ARGS+=( --forbid "$EVAL_EXPORT_FORBID" ); fi
  [ "$1" = "yes" ] || return 0
  for w in "$(id -un 2>/dev/null)" "$(whoami 2>/dev/null)" "${USER:-}" "${LOGNAME:-}" "$(hostname -s 2>/dev/null)" "$(hostname 2>/dev/null)" "$(uname -n 2>/dev/null)"; do
    [ -n "$w" ] || continue
    case "$seen" in *" $w "*) continue ;; esac
    seen="$seen$w "
    SCAN_ARGS+=( --forbid-words "$w" )
  done
  for t in "${HOME:-}" "$(account_home "$(id -un 2>/dev/null)")"; do
    case "$t" in ''|/) continue ;; esac
    SCAN_ARGS+=( --forbid-text "$t" )
  done
}

# ---- --check ---------------------------------------------------------------------------------------------------------
if [ "${1:-}" = "--check" ]; then
  [ $# -eq 2 ] || { usage; exit 2; }
  REC="$2"
  [ -f "$REC/MANIFEST.sha256" ] || { fail "$REC has no MANIFEST.sha256"; exit 2; }
  bad=0
  listed="$(sed 's/^[0-9a-f]*  //' "$REC/MANIFEST.sha256" | LC_ALL=C sort)"
  present="$(cd "$REC" && find . -type f ! -name MANIFEST.sha256 | sed 's|^\./||' | LC_ALL=C sort)"
  if [ "$listed" != "$present" ]; then fail "the files of $REC and the lines of MANIFEST.sha256 differ"; bad=1; fi
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    want="${line%%  *}"
    f="${line#*  }"
    [ -f "$REC/$f" ] || continue
    got="$(cd "$REC" && sha256_of "$f" | cut -d' ' -f1)"
    if [ "$got" != "$want" ]; then fail "$f differs from MANIFEST.sha256"; bad=1; fi
  done < "$REC/MANIFEST.sha256"
  scan_args no
  perl "$SANITISE" scan "$REC" ${SCAN_ARGS[@]+"${SCAN_ARGS[@]}"} || bad=1
  ev_rscript "$DRIVER_DIR/record_tables.R" "$REC" --check || bad=1
  [ "$bad" = "0" ] || exit 1
  echo "export_record: $REC is intact, holds no forbidden pattern and its tables equal those of its runs"
  exit 0
fi

# ---- arguments ------------------------------------------------------------------------------------------------------
STRICT=""; ADJ=""; README=""; RULE_FILES=()
while [ $# -gt 0 ]; do
  case "$1" in
    --strict) [ $# -ge 2 ] || { usage; exit 2; }; STRICT="$2"; shift 2 ;;
    --adjudications) [ $# -ge 2 ] || { usage; exit 2; }; ADJ="$2"; shift 2 ;;
    --rules) [ $# -ge 2 ] || { usage; exit 2; }; RULE_FILES+=( "$2" ); shift 2 ;;
    --readme) [ $# -ge 2 ] || { usage; exit 2; }; README="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    --) shift; break ;;
    -*) fail "unknown option $1"; usage; exit 2 ;;
    *) break ;;
  esac
done
[ $# -ge 2 ] || { usage; exit 2; }
SOURCES=()
while [ $# -gt 1 ]; do SOURCES+=( "$1" ); shift; done
OUT_ARG="$1"
[ -z "$ADJ" ] || [ -n "$STRICT" ] || { fail "--adjudications needs --strict"; exit 2; }
for f in "$STRICT" "$ADJ" "$README" ${RULE_FILES[@]+"${RULE_FILES[@]}"}; do
  [ -z "$f" ] || [ -f "$f" ] || { fail "$f does not exist"; exit 2; }
done
OLD_IFS="$IFS"; IFS=':'
for f in ${EVAL_EXPORT_RULES:-}; do
  [ -f "$f" ] || { IFS="$OLD_IFS"; fail "EVAL_EXPORT_RULES names $f, which does not exist"; exit 2; }
  RULE_FILES+=( "$f" )
done
IFS="$OLD_IFS"

# ---- the runs -------------------------------------------------------------------------------------------------------
RUN_LIST_RAW=""
add_run() { # <run folder>
  local d
  d="$(cd "$1" && pwd)"
  RUN_LIST_RAW="$RUN_LIST_RAW$(basename "$d")$TAB$d
"
}
collect() { # <path> <base folder for a relative path>
  local p="$1" base="$2" d b n=0 line
  case "$p" in /*) ;; *) p="$base/$p" ;; esac
  if [ -d "$p" ]; then
    if [ -f "$p/result.json" ]; then add_run "$p"; return 0; fi
    for d in "$p"/*/; do
      [ -d "$d" ] || continue
      b="$(basename "$d")"
      case "$b" in _*) continue ;; esac
      [ -f "$d/result.json" ] || continue
      add_run "$d"
      n=$((n + 1))
    done
    [ "$n" -gt 0 ] || { fail "no run folder (a folder with result.json) below $p"; exit 2; }
  elif [ -f "$p" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in ''|'#'*) continue ;; esac
      collect "$line" "$(dirname "$p")"
    done < "$p"
  else
    fail "$p does not exist"; exit 2
  fi
}
for s in "${SOURCES[@]}"; do collect "$s" "$PWD"; done
RUN_LIST="$(printf '%s' "$RUN_LIST_RAW" | LC_ALL=C sort -t "$TAB" -k1,1)"
[ -n "$RUN_LIST" ] || { fail "no run"; exit 2; }
dup="$(printf '%s\n' "$RUN_LIST" | cut -f1 | uniq -d | head -n 1)"
[ -z "$dup" ] || { fail "run $dup is listed twice"; exit 2; }

# every file of every run, in one pass: the problems of all runs are printed before the export stops
problems=0
while IFS="$TAB" read -r name dir; do
  for f in $RUN_FILES; do
    if [ ! -f "$dir/$f" ]; then fail "run $name: missing $f"; problems=$((problems + 1)); fi
  done
  for f in transcript.jsonl result.json grade.json; do
    if [ -f "$dir/$f" ] && [ ! -s "$dir/$f" ]; then fail "run $name: $f is empty"; problems=$((problems + 1)); fi
  done
  if [ ! -d "$dir/skills_installed" ]; then fail "run $name: missing skills_installed/"; problems=$((problems + 1)); fi
done <<EOF
$RUN_LIST
EOF
[ "$problems" = "0" ] || exit 2

# ---- the output folder ------------------------------------------------------------------------------------------------
if [ -e "$OUT_ARG" ]; then
  [ -d "$OUT_ARG" ] || { fail "$OUT_ARG exists and is not a folder"; exit 2; }
  [ -z "$(ls -A "$OUT_ARG" 2>/dev/null)" ] || { fail "the output folder $OUT_ARG is not empty"; exit 2; }
fi
mkdir -p "$(dirname "$OUT_ARG")" || exit 1
OUT="$(cd "$(dirname "$OUT_ARG")" && pwd)/$(basename "$OUT_ARG")"
while IFS="$TAB" read -r name dir; do
  case "$OUT/" in "$dir"/*) fail "the output folder lies inside the run folder of $name"; exit 2 ;; esac
done <<EOF
$RUN_LIST
EOF
BUILD="$OUT.tmp.$$"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/export_record.XXXXXX")" || { fail "cannot create a scratch folder"; exit 1; }
cleanup() { ev_rm_rf "$WORK" "$BUILD"; }
trap cleanup EXIT
mkdir -p "$BUILD/runs" "$BUILD/skills" "$WORK/stage" "$WORK/rules" || exit 1
COUNTS="$WORK/counts.tsv"
: > "$COUNTS"

# ---- the rules ------------------------------------------------------------------------------------------------------------
rules_line() { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4"; }   # <id> <literal|regex> <pattern> <replacement>
# longest pattern first, so that a folder inside another one is replaced as a whole
longest_first() { LC_ALL=C awk -F'\t' '{ print length($3) "\t" $0 }' | LC_ALL=C sort -t "$TAB" -k1,1nr -k2 -u | cut -f2-; }
auto_rules() { # <run folder>: the paths that a run records about itself
  local d="$1" pair key label v n=0
  for pair in EVAL_OUT:/results HARNESS_ROOT:/opt/gdr-eval/evaluation EVAL_DATA_DIR:/opt/gdr-eval/gDRworkshops \
              EVAL_USER_CLAUDE_DIR:/home/evaluser/.claude PERSONAL_CLAUDE_FOLDER:/home/evaluser/.claude; do
    key="${pair%%:*}"; label="${pair#*:}"
    v="$(ev_json_str "$d/isolation_context.json" "$key")"
    [ -n "$v" ] || continue
    n=$((n + 1))
    rules_line "run_path_$n" literal "$v" "$label"
  done
}
folder_rules() { # the results folders of the sources and the private library
  local i=0 lib OLD="$IFS" name dir
  while IFS="$TAB" read -r name dir; do rules_line "results_folder" literal "$(dirname "$dir")" "/results"; done <<EOF
$RUN_LIST
EOF
  IFS=':'
  for lib in ${EVAL_R_LIBS:-}; do
    i=$((i + 1))
    [ -n "$lib" ] || continue
    if [ "$i" = "1" ]; then rules_line "library_folder" literal "${lib%/}" "/opt/gdr-eval/lib"; else rules_line "library_folder" literal "${lib%/}" "/opt/gdr-eval/lib$i"; fi
  done
  IFS="$OLD"
}
account_rules() { # the home folder and the login name of the account that makes the export
  local login h
  login="$(id -un 2>/dev/null)"
  h="${HOME:-}"
  case "$h" in ''|/) ;; *) rules_line "account_home" literal "${h%/}" "/home/evaluser" ;; esac
  if [ -n "$login" ]; then rules_line "account_login" word "$login" "evaluser"; fi
}
folder_rules | longest_first > "$WORK/rules/folders.tsv"
account_rules > "$WORK/rules/account.tsv"
MASK_RULES="$WORK/rules/mask.tsv"
: > "$MASK_RULES"
n=0
for item in ${EVAL_EXPORT_MASK:-}; do
  case "$item" in
    ?*=?*) n=$((n + 1)); rules_line "mask_$n" literal "${item%%=*}" "${item#*=}" >> "$MASK_RULES" ;;
    *) fail "EVAL_EXPORT_MASK holds '$item'; each entry must be <text>=<label>"; exit 2 ;;
  esac
done

sanitise() { # <run> <source file> <target file>
  local run="$1" src="$2" dst="$3" a=() f
  for f in "$WORK/rules/auto_$run.tsv" "$WORK/rules/folders.tsv" ${RULE_FILES[@]+"${RULE_FILES[@]}"} "$MASK_RULES" "$WORK/rules/account.tsv"; do a+=( --rules "$f" ); done
  perl "$SANITISE" text --run "$run" "${a[@]}" --counts "$COUNTS" < "$src" > "$dst"
}

# ---- the runs --------------------------------------------------------------------------------------------------------------
SET_RUNS="$WORK/set_runs.tsv"   # set <tab> run
SET_FROM="$WORK/set_from.tsv"   # set <tab> the folder with the skill text of the first run of the set
: > "$SET_RUNS"; : > "$SET_FROM"
n_runs=0
while IFS="$TAB" read -r name dir; do
  n_runs=$((n_runs + 1))
  auto_rules "$dir" | longest_first > "$WORK/rules/auto_$name.tsv"
  pub="$BUILD/runs/$name"
  mkdir -p "$pub" "$WORK/stage/$name"
  for f in $SANITISED_COPY; do
    [ -f "$dir/$f" ] || continue
    sanitise "$name" "$dir/$f" "$pub/$f" || { fail "run $name: cannot write $f"; exit 1; }
  done
  out="$(ev_rscript "$EV_LIB_DIR/record_files.R" "$dir" "$pub" "$WORK/stage/$name" < /dev/null)"
  rc=$?
  if [ "$rc" != "0" ]; then
    case "$rc" in 2|4) exit "$rc" ;; *) fail "run $name: the R step failed (status $rc)"; exit 1 ;; esac
  fi
  set_id="$(printf '%s\n' "$out" | sed -n "s/^skills_set$TAB//p" | head -n 1)"
  [ -n "$set_id" ] || { fail "run $name: no skill set in the record"; exit 1; }
  for f in $STAGED_JSON; do
    sanitise "$name" "$WORK/stage/$name/$f" "$pub/$f" || { fail "run $name: cannot write $f"; exit 1; }
  done
  printf '%s\t%s\n' "$set_id" "$name" >> "$SET_RUNS"
  if ! grep -q "^$set_id$TAB" "$SET_FROM"; then printf '%s\t%s\n' "$set_id" "$dir/skills_installed" >> "$SET_FROM"; fi
done <<EOF
$RUN_LIST
EOF

# ---- the skills: the text of each set once, byte for byte -------------------------------------------------------------------
{
  printf 'set\truns\n'
  LC_ALL=C sort -t "$TAB" -k1,1 -k2,2 "$SET_RUNS" | awk -F'\t' '{ if ($1 != prev) { if (NR > 1) print prev "\t" list; prev = $1; list = $2 } else list = list "," $2 } END { if (NR > 0) print prev "\t" list }'
} > "$BUILD/skills/INDEX.tsv"
while IFS="$TAB" read -r set_id from; do
  [ "$set_id" != "none" ] || continue
  mkdir -p "$BUILD/skills/$set_id"
  cp -R "$from/." "$BUILD/skills/$set_id/" || { fail "cannot copy the skills of set $set_id"; exit 1; }
done < "$SET_FROM"

# ---- the index and the tables -----------------------------------------------------------------------------------------------
TABLE_ARGS=()
[ -z "$STRICT" ] || TABLE_ARGS+=( --strict "$STRICT" )
[ -z "$ADJ" ] || TABLE_ARGS+=( --adjudications "$ADJ" )
ev_rscript "$DRIVER_DIR/record_tables.R" "$BUILD" ${TABLE_ARGS[@]+"${TABLE_ARGS[@]}"} --write
rc=$?
if [ "$rc" != "0" ]; then
  case "$rc" in 2|4) exit "$rc" ;; *) fail "the tables could not be made (status $rc)"; exit 1 ;; esac
fi
ev_rscript "$DRIVER_DIR/record_tables.R" "$BUILD" --check >/dev/null || { fail "the tables do not equal what the runs give"; exit 4; }

# ---- counts, text, scan, manifest ----------------------------------------------------------------------------------------------
{
  printf 'rule\tapplications\tfiles\n'
  awk -F'\t' '{ a[$1] += $2; f[$1]++ } END { for (k in a) printf "%s\t%d\t%d\n", k, a[k], f[k] }' "$COUNTS" | LC_ALL=C sort
} > "$BUILD/sanitisation_counts.tsv"
if [ -n "$README" ]; then cp "$README" "$BUILD/README.md" || exit 1; fi
find "$BUILD" -type d -exec chmod 755 {} + 2>/dev/null
find "$BUILD" -type f -exec chmod 644 {} + 2>/dev/null
scan_args yes
perl "$SANITISE" scan "$BUILD" ${SCAN_ARGS[@]+"${SCAN_ARGS[@]}"}
rc=$?
if [ "$rc" != "0" ]; then fail "the scan of the record found what must not be published (status $rc); nothing was written to $OUT"; exit "$rc"; fi
(
  cd "$BUILD" || exit 1
  find . -type f ! -name MANIFEST.sha256 | sed 's|^\./||' | LC_ALL=C sort | while IFS= read -r f; do sha256_of "$f"; done > MANIFEST.sha256
) || { fail "cannot write the manifest"; exit 1; }
chmod 644 "$BUILD/MANIFEST.sha256"

# ---- into place ----------------------------------------------------------------------------------------------------------------
if [ -d "$OUT" ]; then rmdir "$OUT" || { fail "cannot replace the empty folder $OUT"; exit 1; }; fi
mv "$BUILD" "$OUT" || { fail "cannot move the record to $OUT"; exit 1; }
echo "export_record: $n_runs runs, $(find "$OUT" -type f | wc -l | tr -d ' ') files written to $OUT (substituted, scanned, checksums in MANIFEST.sha256)"
exit 0
