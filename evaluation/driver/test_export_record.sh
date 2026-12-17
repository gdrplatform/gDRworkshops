#!/usr/bin/env bash
# Tests of the substitution and the scan of driver/lib/record_sanitise.pl and of the checks that driver/export_record.sh makes before it
# calls R: the arguments, the files that a run must have, the output folder and the site rules. The export of complete runs, with the tables,
# is tested in driver/lib/test_record_tables.R.
#
#   test_export_record.sh
#
# Inputs: none (every folder and file is made in a temporary folder; no site file is read). Output: one line "FAIL  <check>" for each failed
# check and a last line with the counts. Requirements: bash, perl 5.10, sed, grep, mktemp. No R and no model are needed.
# Exit status: 0 when every check passes, 1 otherwise.

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXPORT="$HERE/export_record.sh"
SAN="$HERE/lib/record_sanitise.pl"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/test_export_record.XXXXXX")" || exit 1
trap 'chmod -R u+rwX "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
export EVAL_SITE_ENV=/nonexistent
unset EVAL_EXPORT_MASK EVAL_EXPORT_RULES EVAL_EXPORT_FORBID EVAL_R_LIBS

n_ok=0
n_fail=0
check() { # <description> <condition result: 0 holds>
  if [ "$2" = "0" ]; then n_ok=$((n_ok + 1)); else n_fail=$((n_fail + 1)); echo "FAIL  $1"; fi
}
# san <run> [rules file]...: the text on the standard input, substituted, on the standard output
san() {
  local run="$1" a=() f
  shift
  for f in "$@"; do a+=( --rules "$f" ); done
  perl "$SAN" text --run "$run" ${a[@]+"${a[@]}"}
}
same() { [ "$1" = "$2" ]; echo $?; }

# ---- rules of a site -----------------------------------------------------------------------------------------------------
R1="$WORK/rules1.tsv"
printf '# a comment\n\nfirst\tliteral\t/home/acct/lib\t/opt/lib\nsecond\tliteral\t/home/acct\t/home/evaluser\nlogin\tword\tacct\tevaluser\ngroup\tliteral\tgrp1\tevalgrp\nnode\tregex\tnode[0-9]+\tnode0\njob\tregex\tjob([.-])[0-9]+\tjob\\1000\nversion\tregex\t(v)([0-9]+)-(x)\t\\3-\\2-\\1\n' > "$R1"
out="$(printf '/home/acct/lib/x and /home/acct/y\n' | san r1 "$R1")"
check "a rule for a longer folder acts before the rule for the folder it lies in" "$(same "$out" '/opt/lib/x and /home/evaluser/y')"
out="$(printf 'acct acctx xacct acct9 (acct) acct_two acct.\n' | san r1 "$R1")"
check "a word rule replaces the word, also next to a separator, and leaves a longer word alone" "$(same "$out" 'evaluser acctx xacct acct9 (evaluser) evaluser_two evaluser.')"
out="$(printf 'grp1 xgrp1x\n' | san r1 "$R1")"
check "a literal rule replaces the text wherever it occurs" "$(same "$out" 'evalgrp xevalgrpx')"
out="$(printf 'on node135 and node7\n' | san r1 "$R1")"
check "a regular expression rule replaces every match" "$(same "$out" 'on node0 and node0')"
out="$(printf '/tmp/job.8745203/x /tmp/job-77\n' | san r1 "$R1")"
check "a group reference in the replacement stands for the group (the separator stays)" "$(same "$out" '/tmp/job.000/x /tmp/job-000')"
out="$(printf 'v12-x\n' | san r1 "$R1")"
check "group references can be reordered" "$(same "$out" 'x-12-v')"
printf 'caf\xc3\xa9 \xe2\x80\x93 no match here\n' > "$WORK/utf8.txt"
san r1 "$R1" < "$WORK/utf8.txt" > "$WORK/utf8.out"
check "a line that no rule matches is unchanged byte for byte" "$(cmp -s "$WORK/utf8.txt" "$WORK/utf8.out"; echo $?)"
printf 'no final newline' | san r1 > "$WORK/nonl.out"
check "a text without a final newline keeps its end" "$(printf 'no final newline' | cmp -s - "$WORK/nonl.out"; echo $?)"
: | san r1 > "$WORK/empty.out"
check "an empty text stays empty" "$([ ! -s "$WORK/empty.out" ]; echo $?)"
perl "$SAN" text --run r1 --rules "$WORK/missing.tsv" < /dev/null > /dev/null 2>&1; rc=$?
check "a rules file that does not exist is a usage error (status 2)" "$([ "$rc" = "2" ]; echo $?)"
printf 'bad\tregex\t(unclosed\tx\n' > "$WORK/bad.tsv"
perl "$SAN" text --run r1 --rules "$WORK/bad.tsv" < /dev/null > /dev/null 2>&1; rc=$?
check "a pattern that is not a regular expression is a usage error (status 2)" "$([ "$rc" = "2" ]; echo $?)"
printf 'short\tliteral\tonly three fields\n' > "$WORK/short.tsv"
perl "$SAN" text --run r1 --rules "$WORK/short.tsv" < /dev/null > /dev/null 2>&1; rc=$?
check "a rule with fewer than four fields is a usage error (status 2)" "$([ "$rc" = "2" ]; echo $?)"
perl "$SAN" text < /dev/null > /dev/null 2>&1; rc=$?
check "the run name is required" "$([ "$rc" != "0" ]; echo $?)"

# ---- built-in rules ------------------------------------------------------------------------------------------------------
out="$(printf '/tmp/x/c.AbCdEfGhIjKl/work and k.MnOpQrStUvWx\n' | san runA)"
cell1="$(printf '%s' "$out" | sed -n 's|^/tmp/x/c\.\([A-Za-z0-9]\{12\}\)/work and k\.\([A-Za-z0-9]\{12\}\)$|\1|p')"
check "a cell name keeps its shape (c. or k. and 12 characters)" "$([ -n "$cell1" ]; echo $?)"
check "a cell name is replaced" "$([ "$cell1" != "AbCdEfGhIjKl" ]; echo $?)"
out2="$(printf '/tmp/x/c.AbCdEfGhIjKl/work and k.MnOpQrStUvWx\n' | san runA)"
check "the same original gives the same pseudonym in a run" "$(same "$out" "$out2")"
out3="$(printf '/tmp/x/c.AbCdEfGhIjKl/work and k.MnOpQrStUvWx\n' | san runB)"
check "the same original gives another pseudonym in another run" "$([ "$out" != "$out3" ]; echo $?)"
out4="$(printf 'c.AbCdEfGhIjKl k.AbCdEfGhIjKl\n' | san runA)"
check "a cell folder and a configuration folder with the same characters get different pseudonyms" "$([ "${out4%% *}" != "c.${out4#* k.}" ]; echo $?)"
out="$(printf 'c.AbCdEfGhIjK c.AbCdEfGhIjKla xc.AbCdEfGhIjKl\n' | san runA)"
check "a name of 11 or 13 characters, or one inside a longer word, is not a cell name" "$(same "$out" 'c.AbCdEfGhIjK c.AbCdEfGhIjKla xc.AbCdEfGhIjKl')"
out="$(printf '/tmp/jobtmp.7/gdr-eval-sandbox-9/c.AbCdEfGh and /tmp/jobtmp.7/gdr-eval-sandbox-9/k.AbCdEfGhIjK"\n' | san runA)"
check "a cell name that an excerpt cut short, directly below the sandbox base, is replaced by a name of the same length" "$(printf '%s' "$out" | grep -Eq '^/tmp/jobtmp\.7/gdr-eval-sandbox-0000000/c\.[A-Za-z0-9]{8} and /tmp/jobtmp\.7/gdr-eval-sandbox-0000000/k\.[A-Za-z0-9]{11}"$' && ! printf '%s' "$out" | grep -q 'AbCdEf'; echo $?)"
out="$(printf '/tmp/gdr-eval-sandbox-9/c.AbC /tmp/x/c.AbCdEfGh\n' | san runA)"
check "a cut name of 3 characters, and a name below another folder, are not changed" "$(same "$out" '/tmp/gdr-eval-sandbox-0000000/c.AbC /tmp/x/c.AbCdEfGh')"
out="$(printf -- '-tmp-gdr-eval-sandbox-2010742-c-AbCdEfGhIjKl-work /c.AbCdEfGhIjKl\n' | san runA)"
p1="$(printf '%s' "$out" | sed -n 's|^-tmp-gdr-eval-sandbox-0000000-c-\([A-Za-z0-9]\{12\}\)-work /c\.\([A-Za-z0-9]\{12\}\)$|\1|p')"
p2="$(printf '%s' "$out" | sed -n 's|^-tmp-gdr-eval-sandbox-0000000-c-\([A-Za-z0-9]\{12\}\)-work /c\.\([A-Za-z0-9]\{12\}\)$|\2|p')"
check "the name in the folder of a project of the agent and the name of the cell folder get one pseudonym" "$([ -n "$p1" ] && [ "$p1" = "$p2" ]; echo $?)"
out="$(printf '/tmp/gdr-eval-sandbox-4242/x gdr-eval-sandbox-17\n' | san runA)"
check "the number of the default sandbox folder is replaced by zeros" "$(same "$out" '/tmp/gdr-eval-sandbox-0000000/x gdr-eval-sandbox-0000000')"
out="$(printf 'id aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee and AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE\n' | san runA)"
u1="${out#id }"; u1="${u1%% *}"
check "a UUID is replaced by a UUID of version 4" "$(printf '%s' "$u1" | grep -Eq '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-8[0-9a-f]{3}-[0-9a-f]{12}$'; echo $?)"
check "a UUID in capitals and in lower case give one pseudonym" "$(same "${out#* and }" "$u1")"
out="$(printf '"id":"msg_vrtx_0123456789abcdefghijklmn","t":"toolu_vrtx_ABCDEFGHIJKLMNOPQRSTUVWX","r":"req_vrtx_0123456789abcdefghijklmn-abc"\n' | san runA)"
check "provider identifiers keep the prefix, the route, the length and the suffix" "$(printf '%s' "$out" | grep -Eq '"id":"msg_vrtx_[A-Za-z0-9]{24}","t":"toolu_vrtx_[A-Za-z0-9]{24}","r":"req_vrtx_[A-Za-z0-9]{24}-abc"'; echo $?)"
check "a provider identifier is replaced" "$(! printf '%s' "$out" | grep -q '0123456789abcdefghijklmn'; echo $?)"
out="$(printf 'msg_text req_ok toolu_short\n' | san runA)"
check "names that only start like an identifier are not changed" "$(same "$out" 'msg_text req_ok toolu_short')"
out="$(printf '"task_id":"AbCdEfGhI","run_id":"AbCdEfGhI-JkLmNoPq"\n' | san runA)"
check "task_id and run_id keep their shape (9 characters; 9, a hyphen, 8) and are replaced" "$(printf '%s' "$out" | grep -Eq '^"task_id":"[A-Za-z0-9]{9}","run_id":"[A-Za-z0-9]{9}-[A-Za-z0-9]{8}"$' && ! printf '%s' "$out" | grep -q 'AbCdEf'; echo $?)"
out="$(printf '{"type":"thinking","thinking":"","signature":"AbC123+/xyz=="}\n' | san runA)"
check "the signature of a thinking block is emptied and its key stays" "$(same "$out" '{"type":"thinking","thinking":"","signature":""}')"
out="$(printf '  "modules": [\n    "A/1",\n    "B/2"\n  ],\n  "environment_label": "R version 4.5.0; x86_64; 151 modules (first A/1, last B/2, digest ab12)"\n' | san runA)"
check "the list of environment modules is emptied" "$(printf '%s' "$out" | grep -q '"modules": \[\],' && ! printf '%s' "$out" | grep -q 'A/1'; echo $?)"
check "the summary of the modules in the environment label is replaced" "$(printf '%s' "$out" | grep -q 'x86_64; site modules not published"'; echo $?)"
: > "$WORK/counts.tsv"
printf 'node135 c.AbCdEfGhIjKl c.MnOpQrStUvWx\n' | perl "$SAN" text --run runA --rules "$R1" --counts "$WORK/counts.tsv" > /dev/null
check "--counts appends the rule and the number of its applications" "$(grep -q "^node	1$" "$WORK/counts.tsv" && grep -q "^cell	2$" "$WORK/counts.tsv"; echo $?)"

# addresses and host names. The marker <> splits a shape in the source, so that this file holds no address or host name; it is removed before use.
unmark() { printf '%s' "${1//<>/}"; }
out="$(printf '%s\n' "$(unmark 'ssh 10<>.20.30.40:22 to build-node.corp.inter<>nal and https://wiki.example-site.or<>g/x')" | san runA)"
check "an IPv4 address and a host name are replaced by placeholders" "$(same "$out" 'ssh 192.0.2.1:22 to host.invalid and https://host.invalid/x')"
out="$(printf '%s\n' "$(unmark 'github.com api.anthropic.com 127.0.0.1 0<>.0.0.0 192.0<>.2.7 Mono/6<>.12.0.199-GCC 999<>.1.1.1 1.2.3 build-1.2 file.csv obj.table')" | san runA)"
check "a public host, a loopback or documentation address, a version, an octet above 255 and ordinary names are not changed" "$(same "$out" "$(unmark 'github.com api.anthropic.com 127.0.0.1 0<>.0.0.0 192.0<>.2.7 Mono/6<>.12.0.199-GCC 999<>.1.1.1 1.2.3 build-1.2 file.csv obj.table')")"
: > "$WORK/counts.tsv"
printf '%s\n' "$(unmark 'a 10<>.1.1.1 b 10<>.2.2.2 x.corp.inter<>nal')" | perl "$SAN" text --run runA --counts "$WORK/counts.tsv" > /dev/null
check "--counts names the rules of the address and of the host name" "$(grep -q "^ip_address	2$" "$WORK/counts.tsv" && grep -q "^host_name	1$" "$WORK/counts.tsv"; echo $?)"

# ---- the scan ------------------------------------------------------------------------------------------------------------------
scan_tree() { # <folder> [scan options]: the output is in scan.out
  local d="$1"
  shift
  perl "$SAN" scan "$d" "$@" > "$WORK/scan.out" 2> "$WORK/scan.err"
}
scan_line() { # <text> [scan options]: a tree with one file that holds the text
  local text="$1"
  shift
  rm -rf "$WORK/scan1"
  mkdir -p "$WORK/scan1/sub"
  printf '%s\n' "$text" > "$WORK/scan1/sub/f.txt"
  scan_tree "$WORK/scan1" "$@"
}
scan_line "a clean line of text with /home/evaluser/x and /opt/site/y"; rc=$?
check "a clean tree passes the scan" "$rc"
scan_line "see /home/other/data"; rc=$?
check "a home folder other than /home/evaluser is refused (status 3)" "$([ "$rc" = "3" ]; echo $?)"
check "the finding names the pattern, the file and the line" "$(grep -qx 'export_record: forbidden pattern home_path in sub/f.txt:1' "$WORK/scan.out"; echo $?)"
check "the finding does not print the text that matched" "$(! grep -q 'other' "$WORK/scan.out"; echo $?)"
for line in "/Users/someone/x" "/root/.ssh" "/scratch/data/x" "mail someone@example.org please"; do
  scan_line "$line"; rc=$?
  check "the scan refuses: $line" "$([ "$rc" = "3" ]; echo $?)"
done
scan_line "$(unmark 'the node is 10<>.20.30.40 here')"; rc=$?
check "an IPv4 address is refused" "$([ "$rc" = "3" ] && grep -qx 'export_record: forbidden pattern ip_address in sub/f.txt:1' "$WORK/scan.out"; echo $?)"
scan_line "$(unmark 'the node is build.corp.inter<>nal here')"; rc=$?
check "a host name is refused" "$([ "$rc" = "3" ] && grep -qx 'export_record: forbidden pattern host_name in sub/f.txt:1' "$WORK/scan.out"; echo $?)"
scan_line "$(unmark 'see github.com and api.anthropic.com on 127.0.0.1 and 192.0<>.2.7, version Mono/6<>.12.0.199-GCC')"; rc=$?
check "a public host, a loopback or documentation address and a version pass the scan" "$rc"
i=0
# The lines hold the shapes of credentials. The marker <> splits each shape in the source so that this file holds no credential-like string;
# it is removed before the line is scanned.
while IFS= read -r line; do
  i=$((i + 1))
  line="${line//<>/}"
  scan_line "$line"; rc=$?
  check "a credential-like string is refused (case $i: ${line:0:28})" "$([ "$rc" = "3" ]; echo $?)"
done <<'EOF'
token gh<>p_abcdefghijklmnopqrstuvwxyz0123456789AB
GITHUB_TOKEN=github<>_pat_11ABCDEFG0123456789_abcdefghijklmnopqrstuvwxyz
use glp<>at-abcdefghij0123456789 for the project
key sk-<>ant-api03-abcdefghijklmnopqrstuvwxyz0123
aws key AK<>IAABCDEFGHIJKLMNOP
slack xo<>xb-1234567890-abcdefghij
-----BEGIN RSA PRIV<>ATE KEY-----
Authorization: Bear<>er abcdefghijklmnopqrstuvwxyz012345
curl -H "Authorization: token abcd1234efgh5678"
export SERVICE_API_KEY="abcd1234efgh5678"
DB_PASSWORD=hunter2hunter2
token ya<>29.a0AfH6SMBx1234567890abcdefghijk
key AI<>zaSyA1234567890abcdefghijklmnopqrstuv
password = hunter2hunter2
MY_SECRET=abcd1234efgh5678
{"client_secret": "abcd1234efgh5678"}
EOF
rm -rf "$WORK/scan2"; mkdir -p "$WORK/scan2"
cat > "$WORK/scan2/f.txt" <<'EOF'
GITHUB_TOKEN=
the token budget was 4096
{"input_tokens": 120, "output_tokens": 40}
{"kind": "outside_path", "token": "/tmp/jobtmp.7/gdr-eval-sandbox-9/c.abc", "tool": "Bash"}
risk-adjusted-return-model-for-drug-response
password: required
api_key = Sys.getenv("SERVICE")
secret = x
the Authorization header and bearer authentication
object@assays and se@elementMetadata$listData
EOF
scan_tree "$WORK/scan2"; rc=$?
check "lines that only resemble a credential or an address pass the scan" "$rc"
scan_line "the login is acct_probe" --forbid-words acct_probe; rc=$?
check "a forbidden word is refused" "$([ "$rc" = "3" ]; echo $?)"
scan_line "ran under acct_probe_two on acct_probes" --forbid-words acct_probe; rc=$?
check "a forbidden word that is part of a longer identifier passes" "$rc"
scan_line "ran under acct_probe-two" --forbid-words acct_probe; rc=$?
check "a forbidden word followed by a hyphen is a word" "$([ "$rc" = "3" ]; echo $?)"
scan_line "inside /opt/Private-Tree/x" --forbid-text /opt/Private-Tree; rc=$?
check "a forbidden text is refused wherever it occurs" "$([ "$rc" = "3" ]; echo $?)"
scan_line "mentions internal-tool-7 here" --forbid 'internal-tool-[0-9]+'; rc=$?
check "a forbidden expression is refused" "$([ "$rc" = "3" ]; echo $?)"
scan_line "nothing special" --forbid '(unclosed'; rc=$?
check "an expression that does not compile is a usage error (status 2)" "$([ "$rc" = "2" ]; echo $?)"
rm -rf "$WORK/scan3"; mkdir -p "$WORK/scan3/acct_probe"; printf 'x\n' > "$WORK/scan3/acct_probe/f.txt"
scan_tree "$WORK/scan3" --forbid-words acct_probe; rc=$?
check "a forbidden word in the name of a folder is refused" "$([ "$rc" = "3" ]; echo $?)"
rm -rf "$WORK/scan4"; mkdir -p "$WORK/scan4"; printf 'a\000b\n' > "$WORK/scan4/f.bin"
scan_tree "$WORK/scan4"; rc=$?
check "a NUL byte is refused" "$([ "$rc" = "3" ]; echo $?)"
rm -rf "$WORK/scan5"; mkdir -p "$WORK/scan5"; printf 'caf\351\n' > "$WORK/scan5/f.txt"
scan_tree "$WORK/scan5"; rc=$?
check "text that is not UTF-8 is refused" "$([ "$rc" = "3" ]; echo $?)"
rm -rf "$WORK/scan6"; mkdir -p "$WORK/scan6"; head -c 3000 /dev/zero | tr '\0' 'a' > "$WORK/scan6/f.txt"
scan_tree "$WORK/scan6" --max-bytes 2000; rc=$?
check "a file above the size limit is refused" "$([ "$rc" = "3" ]; echo $?)"
rm -rf "$WORK/scan7"; mkdir -p "$WORK/scan7"; printf 'x\n' > "$WORK/target.txt"; ln -s "$WORK/target.txt" "$WORK/scan7/link.txt"
scan_tree "$WORK/scan7"; rc=$?
check "a symbolic link is refused" "$([ "$rc" = "3" ]; echo $?)"
rm -rf "$WORK/scan8"; mkdir -p "$WORK/scan8"
for k in $(seq 1 30); do printf '/home/other/%s\n' "$k"; done > "$WORK/scan8/f.txt"
scan_tree "$WORK/scan8"; rc=$?
check "the scan prints at most 20 findings" "$([ "$rc" = "3" ] && [ "$(wc -l < "$WORK/scan.out" | tr -d ' ')" = "20" ]; echo $?)"

# ---- the checks of export_record.sh before R is called ---------------------------------------------------------------------------
RUN_FILES="prompt.txt agent_command.txt transcript.jsonl meta.json result.json grade.json escapes.json isolation_context.json sandbox.json provenance.json capture.json integrity.json rprobe_before.json rprobe_after.json inputs.sha256 inputs_after.sha256"
make_run() { # <results folder> <run name>: every file that the export needs, with placeholder content
  local d="$1/$2" f
  mkdir -p "$d/skills_installed/zz" "$d/work"
  for f in $RUN_FILES; do printf '{}\n' > "$d/$f"; done
  printf 'x\n' > "$d/skills_installed/zz/SKILL.md"
}
export_run() { # <arguments of export_record.sh>: the output is in export.out and export.err
  bash "$EXPORT" "$@" > "$WORK/export.out" 2> "$WORK/export.err" < /dev/null
}
bash "$EXPORT" > "$WORK/export.out" 2> "$WORK/export.err" < /dev/null; rc=$?
check "no arguments is a usage error (status 2)" "$([ "$rc" = "2" ]; echo $?)"
export_run --unknown a b; rc=$?
check "an unknown option is a usage error (status 2)" "$([ "$rc" = "2" ]; echo $?)"
RES="$WORK/res"
make_run "$RES" S1-r1
make_run "$RES" S1-r2
rm "$RES/S1-r2/escapes.json" "$RES/S1-r1/rprobe_after.json"
: > "$RES/S1-r1/transcript.jsonl"
rm -rf "$RES/S1-r2/skills_installed"
export_run "$RES" "$WORK/out_missing"; rc=$?
check "a run with missing files stops the export (status 2)" "$([ "$rc" = "2" ]; echo $?)"
check "the message names the run and the file" "$(grep -qx 'export_record: run S1-r2: missing escapes.json' "$WORK/export.err"; echo $?)"
check "the messages name every missing file of every run in one pass" "$(grep -qx 'export_record: run S1-r1: missing rprobe_after.json' "$WORK/export.err" && grep -qx 'export_record: run S1-r2: missing skills_installed/' "$WORK/export.err"; echo $?)"
check "an empty transcript is named as empty" "$(grep -qx 'export_record: run S1-r1: transcript.jsonl is empty' "$WORK/export.err"; echo $?)"
check "nothing is written when a run is incomplete" "$([ ! -e "$WORK/out_missing" ]; echo $?)"
RES2="$WORK/res2"
make_run "$RES2" S1-r1
export_run --adjudications "$WORK/none.csv" "$RES2" "$WORK/out_adj"; rc=$?
check "an adjudications file that does not exist is refused (status 2)" "$([ "$rc" = "2" ]; echo $?)"
: > "$WORK/adj.csv"
export_run --adjudications "$WORK/adj.csv" "$RES2" "$WORK/out_adj"; rc=$?
check "adjudications without a strict grading are refused (status 2)" "$([ "$rc" = "2" ]; echo $?)"
printf '%s\n# a comment\n\n%s\n' "$RES2/S1-r1" "$RES2/S1-r1" > "$WORK/list.txt"
export_run "$WORK/list.txt" "$WORK/out_dup"; rc=$?
check "a run listed twice is refused (status 2)" "$([ "$rc" = "2" ] && grep -qx 'export_record: run S1-r1 is listed twice' "$WORK/export.err"; echo $?)"
printf '%s\n' "$WORK/nowhere" > "$WORK/list2.txt"
export_run "$WORK/list2.txt" "$WORK/out_nowhere"; rc=$?
check "a list file that names a missing folder is refused (status 2)" "$([ "$rc" = "2" ]; echo $?)"
export_run "$WORK/nowhere" "$WORK/out_nowhere"; rc=$?
check "a source that does not exist is refused (status 2)" "$([ "$rc" = "2" ]; echo $?)"
mkdir -p "$WORK/out_full"; printf 'x\n' > "$WORK/out_full/f"
export_run "$RES2" "$WORK/out_full"; rc=$?
check "an output folder that is not empty is refused (status 2)" "$([ "$rc" = "2" ] && [ -f "$WORK/out_full/f" ]; echo $?)"
export_run "$RES2" "$RES2/S1-r1/inside"; rc=$?
check "an output folder inside a run folder is refused (status 2)" "$([ "$rc" = "2" ]; echo $?)"
mkdir -p "$WORK/only_underscore/_attempts" "$WORK/only_underscore/NOTRUN"
printf '{}\n' > "$WORK/only_underscore/_attempts/result.json"
export_run "$WORK/only_underscore" "$WORK/out_underscore"; rc=$?
check "a folder whose name starts with an underscore, and a folder without result.json, are not runs (status 2)" "$([ "$rc" = "2" ] && grep -q 'no run folder' "$WORK/export.err"; echo $?)"
EVAL_EXPORT_MASK="nolabel" export_run "$RES2" "$WORK/out_mask"; rc=$?
check "a mask entry without a label is a usage error (status 2)" "$([ "$rc" = "2" ]; echo $?)"
EVAL_EXPORT_RULES="$WORK/none.tsv" export_run "$RES2" "$WORK/out_rules"; rc=$?
check "a rules file named in EVAL_EXPORT_RULES that does not exist is refused (status 2)" "$([ "$rc" = "2" ]; echo $?)"
check "no output folder and no build folder is left after a refusal" "$([ ! -e "$WORK/out_mask" ] && [ ! -e "$WORK/out_rules" ] && ! ls "$WORK" | grep -q 'tmp\.'; echo $?)"

echo "test_export_record: $n_ok checks passed, $n_fail failed"
[ "$n_fail" = "0" ]
