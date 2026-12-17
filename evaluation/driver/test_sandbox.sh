#!/usr/bin/env bash
# Tests of two functions of driver/lib/sandbox.sh that need no bubblewrap and no agent: the refusal of a path that the barrier could not hide
# (a blank, a tab or a line feed in the results folder, the harness folder, the data folder, the sandbox folder or the home folder), and the choice
# of the folders of the credential folder that are copied for a session (EVAL_SANDBOX_CREDENTIAL_DIRS).
#
#   test_sandbox.sh
#
# Inputs: none (every folder and file is made in a temporary folder; no site file is read). Output: one line "FAIL  <check>" for each failed
# check and a last line with the counts. Requirements: bash 3.2 or newer, readlink, du, cp, mktemp. No R and no model are needed.
# Exit status: 0 when every check passes, 1 otherwise.

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/test_sandbox.XXXXXX")" || exit 1
trap 'rm -rf "$WORK"' EXIT
export EVAL_SITE_ENV=/nonexistent
# shellcheck disable=SC1091
. "$HERE/lib/common.sh"
unset EVAL_OUT EVAL_DATA_DIR EVAL_SANDBOX_DIR EVAL_SANDBOX_ROOT EVAL_SANDBOX_SYSTEM EVAL_AGENT_ENV EVAL_SANDBOX_CREDENTIAL_DIRS

n_ok=0
n_fail=0
check() { # <description> <condition result: 0 holds>
  if [ "$2" = "0" ]; then n_ok=$((n_ok + 1)); else n_fail=$((n_fail + 1)); echo "FAIL  $1"; fi
}
nl='
'
REAL_ROOT="$EV_ROOT"
REAL_HOME="$HOME"

# ---- paths that the barrier could not hide ----------------------------------------------------------------------------------
mkdir -p "$WORK/plain" "$WORK/with blank" "$WORK/with${nl}newline"
tab="$(printf '\t')"
mkdir -p "$WORK/with${tab}tab"
check "no variable is named when the paths hold no blank" "$([ -z "$(EVAL_SANDBOX_ROOT=full EVAL_OUT="$WORK/plain" ev_sandbox_paths_problem)" ]; echo $?)"
for v in EVAL_OUT EVAL_DATA_DIR EVAL_SANDBOX_DIR; do
  for p in "$WORK/with blank" "$WORK/with${tab}tab" "$WORK/with${nl}newline"; do
    got="$(export EVAL_SANDBOX_ROOT=full; export "$v=$p"; ev_sandbox_paths_problem)"
    check "full mode: a blank, a tab or a line feed in $v is named" "$([ "$got" = "$v" ]; echo $?)"
  done
done
got="$(export EVAL_SANDBOX_ROOT=full; EV_ROOT="$WORK/with blank"; ev_sandbox_paths_problem)"
check "full mode: a blank in the harness folder is named" "$([ "$got" = "EV_ROOT" ]; echo $?)"
got="$(export EVAL_SANDBOX_ROOT=full; HOME="$WORK/with blank"; ev_sandbox_paths_problem)"
check "full mode: a blank in the home folder is named" "$([ "$got" = "HOME" ]; echo $?)"
ln -s "$WORK/with blank" "$WORK/link_to_blank"
got="$(export EVAL_SANDBOX_ROOT=full; export EVAL_OUT="$WORK/link_to_blank"; ev_sandbox_paths_problem)"
check "full mode: a link whose target holds a blank is named" "$([ "$got" = "EVAL_OUT" ]; echo $?)"
got="$(export EVAL_OUT="$WORK/with blank"; ev_sandbox_paths_problem)"
check "minimal mode: a blank in a path outside the system folders is no problem (the path is not visible)" "$([ -z "$got" ]; echo $?)"
got="$(export EVAL_OUT="$WORK/with blank"; export EVAL_SANDBOX_SYSTEM="$WORK"; ev_sandbox_paths_problem)"
check "minimal mode: a blank in a path below a system folder is named" "$([ "$got" = "EVAL_OUT" ]; echo $?)"
got="$(export EVAL_OUT="$WORK/with blank"; export EVAL_SANDBOX_SYSTEM="$WORK"; ev_sandbox_why_not)"
check "the message of the drivers names the variable" "$(printf '%s' "$got" | grep -q 'EVAL_OUT holds a blank' ; echo $?)"
(export EVAL_SANDBOX_ROOT=full; export EVAL_OUT="$WORK/with blank"; ev_sandbox_build "$WORK/plain" "$WORK/plain" "$WORK/plain") > "$WORK/build.out" 2> "$WORK/build.err"
rc=$?
check "the barrier is not built for such a path (status 1, a message, no arguments)" "$([ "$rc" = "1" ] && grep -q 'EVAL_OUT' "$WORK/build.err" && [ ! -s "$WORK/build.out" ]; echo $?)"
EV_ROOT="$REAL_ROOT"
HOME="$REAL_HOME"

# ---- the credential folder -----------------------------------------------------------------------------------------------------
XDG="$WORK/xdg"
mkdir -p "$XDG/helper-tool" "$XDG/keyring" "$XDG/program"
printf 'session\n' > "$XDG/helper-tool/session.json"
printf 'secret of another program\n' > "$XDG/keyring/store"
head -c 2000000 /dev/zero > "$XDG/program/binary"
mkdir -p "$WORK/bin"
printf '#!/bin/sh\necho key\n' > "$WORK/bin/helper-tool.sh"
chmod 755 "$WORK/bin/helper-tool.sh"
new_cfg() { # <name>: a configuration folder whose settings name the helper program
  mkdir -p "$WORK/$1"
  printf '{\n  "apiKeyHelper": "%s/bin/helper-tool.sh --flag",\n  "env": {}\n}\n' "$WORK" > "$WORK/$1/settings.json"
}
copied() { (cd "$WORK/$1/xdg" 2>/dev/null && ls | tr '\n' ' ' | sed 's/ $//'); }
export EVAL_AGENT_ENV="HOME_X=1 XDG_DATA_HOME=$XDG"
new_cfg cfg1
ev_sandbox_credential_copy "$WORK/cfg1" 2> "$WORK/copy.err"
check "by default the folder named after the helper is copied, and no other" "$([ "$(copied cfg1)" = "helper-tool" ]; echo $?)"
check "the session is pointed at the copy" "$([ "$SB_XDG_COPY" = "$WORK/cfg1/xdg" ]; echo $?)"
check "the copy holds the files of the folder" "$([ -f "$WORK/cfg1/xdg/helper-tool/session.json" ]; echo $?)"
check "nothing is said when the folder was found" "$([ ! -s "$WORK/copy.err" ]; echo $?)"
new_cfg cfg2
EVAL_SANDBOX_CREDENTIAL_DIRS="keyring" ev_sandbox_credential_copy "$WORK/cfg2" 2> /dev/null
check "named folders are copied, and only they" "$([ "$(copied cfg2)" = "keyring" ]; echo $?)"
new_cfg cfg3
EVAL_SANDBOX_CREDENTIAL_DIRS="all-small" ev_sandbox_credential_copy "$WORK/cfg3" 2> /dev/null
check "all-small copies the folders below 1 MiB and not the larger one" "$([ "$(copied cfg3)" = "helper-tool keyring" ]; echo $?)"
mkdir -p "$WORK/cfg4"
printf '{"apiKeyHelper": "/nonexistent/other-helper"}\n' > "$WORK/cfg4/settings.json"
ev_sandbox_credential_copy "$WORK/cfg4" 2> "$WORK/copy4.err"
check "when no folder is named after the helper nothing is copied" "$([ -z "$(copied cfg4)" ] && [ -d "$WORK/cfg4/xdg" ]; echo $?)"
check "the message says how to name the folders" "$(grep -q 'EVAL_SANDBOX_CREDENTIAL_DIRS' "$WORK/copy4.err"; echo $?)"
new_cfg cfg5
EVAL_AGENT_ENV="" ev_sandbox_credential_copy "$WORK/cfg5" 2> /dev/null
check "without a XDG_DATA_HOME in EVAL_AGENT_ENV nothing is copied and the copy is empty" "$([ -z "$SB_XDG_COPY" ] && [ ! -d "$WORK/cfg5/xdg" ]; echo $?)"

echo "test_sandbox: $n_ok checks passed, $n_fail failed"
[ "$n_fail" = "0" ]
