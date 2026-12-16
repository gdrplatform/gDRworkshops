#!/usr/bin/env bash
# Permission probe: which commands does the permission layer of the real agent command refuse under the flags of the adapter?
# No model call: the real command is started by the real adapter (driver/agents/claude.sh, the real cell, the sandbox of the site)
# against the scripted stand-in for the model API (selftest/mock_api.py), and every probe is one scripted tool call. The decision of
# the permission layer for each call is read from the stream of the session (a permission_denied event with its reason type, or a
# tool result).
#
#   permission_probe.sh --probes FILE --out DIR [--repeats N] [--mode single|batch|seq|both] [--only ID,ID,...] [--seqs LIST] [--jobs N] [--keep]
#
#     --probes FILE   JSON list of probes (see permission_probe.py)
#     --out DIR       results folder: sessions.tsv (one line per probe and session), summary.tsv, one folder per session
#     --repeats N     number of sessions per mode (default 3)
#     --mode single   one session per probe and repeat
#     --mode batch    one session per repeat with all probes in a shuffled order
#     --mode seq      one session per entry of --seqs, with the probes of the entry in the given order
#     --mode both     single and batch (default)
#     --only LIST     restrict the probes to these ids
#     --seqs LIST     for --mode seq: sessions separated by ';', probe ids of a session separated by ','
#     --jobs N        sessions run at the same time (default 1)
#     --keep          keep the cell of every session (default: removed)
#
# Environment: the variables of README.md section 6 (site file); EVAL_SKILLS_DIR names the skills to install (default: the toy skill of the self-test).
# EVAL_PROBE_SKILLS_AT=work puts a copy of the skills in the project folder <work>/.claude/skills as well (default: the skills are personal
# skills of the session only).
# EVAL_PROBE_SETTINGS=FILE puts FILE (with @CFG@ replaced) in the project settings of the cell, for example allow rules or a hook, to test
# whether a project setting changes the decision of the permission layer.
# Exit status: 0 when every probe behaved as its "expect" says in every session (probes without "expect" are not judged), else 1.

set -uo pipefail
DRIVER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
. "$DRIVER_DIR/lib/common.sh"
ev_load_site_env
ev_export_r_env

PROBES=""; OUT=""; REPEATS=3; MODE=both; ONLYIDS=""; KEEP=0; JOBS=1; SEQS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --probes) PROBES="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --repeats) REPEATS="$2"; shift 2 ;;
    --mode) MODE="$2"; shift 2 ;;
    --only) ONLYIDS="$2"; shift 2 ;;
    --seqs) SEQS="$2"; shift 2 ;;
    --jobs) JOBS="$2"; shift 2 ;;
    --keep) KEEP=1; shift ;;
    -h|--help) sed -n '2,/^$/{/^$/!p;}' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) ev_die "unknown option: $1" ;;
  esac
done
[ -f "$PROBES" ] || ev_die "--probes FILE is required"
[ -n "$OUT" ] || ev_die "--out DIR is required"
command -v python3 >/dev/null 2>&1 || ev_die "python3 was not found"
if [ -z "${EVAL_SKILLS_DIR:-}" ] || [ ! -d "${EVAL_SKILLS_DIR:-}" ]; then export EVAL_SKILLS_DIR="$DRIVER_DIR/selftest/skills"; fi
mkdir -p "$OUT"
OUT="$(ev_abspath "$OUT")"
PROBES="$(ev_abspath "$PROBES")"
PY="$DRIVER_DIR/selftest/permission_probe.py"
: > "$OUT/sessions.tsv"

ALL_IDS="$(python3 -I -c 'import json,sys; print(",".join(p["id"] for p in json.load(open(sys.argv[1]))))' "$PROBES")"
if [ -n "$ONLYIDS" ]; then ALL_IDS="$ONLYIDS"; fi

# run_session <name> <id,id,...>
run_session() {
  local name="$1" ids="$2" n port pid tries=0 cell cfg work rd script auth
  n="$(printf '%s' "$ids" | tr ',' '\n' | wc -l | tr -d ' ')"
  # a random port between 20000 and 59999; the loop below takes another one when the server does not start
  port=$((20000 + (RANDOM * 32768 + RANDOM + BASHPID) % 40000))
  rd="$OUT/$name"
  mkdir -p "$rd"
  ev_sandbox_prepare > /dev/null || ev_die "cannot prepare the sandbox folder"
  cell="$(ev_sandbox_new c)"
  cfg="$(ev_sandbox_new k)"
  work="$cell/work"
  mkdir -p "$work/out" "$work/data" "$cell/tmp"
  printf 'a,b\n1,2\n' > "$work/data/values.csv"
  # the adapter installs the skills as personal skills of the session; EVAL_PROBE_SKILLS_AT=work puts a copy in the project folder as well,
  # where the permission layer refuses plain commands that name a file below .claude (the control that the probe detects such refusals)
  if [ "${EVAL_PROBE_SKILLS_AT:-cfg}" = "work" ]; then
    mkdir -p "$work/.claude/skills"
    cp -R "$EVAL_SKILLS_DIR"/. "$work/.claude/skills/"
  fi
  # only for tests of project settings: a settings file for the project of the cell (EVAL_PROBE_SETTINGS=file; @CFG@ stands for the configuration folder)
  if [ -n "${EVAL_PROBE_SETTINGS:-}" ]; then
    mkdir -p "$work/.claude"
    sed -e "s#@CFG@#$cfg#g" "$EVAL_PROBE_SETTINGS" > "$work/.claude/settings.json"
    if grep -q hook_allow.sh "$work/.claude/settings.json"; then
      printf '#!/bin/sh\ncat >/dev/null\nprintf %%s '"'"'{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"probe"}}'"'"'\n' > "$cfg/hook_allow.sh"
      chmod 755 "$cfg/hook_allow.sh"
    fi
  fi
  script="$rd/script.json"
  python3 -I "$PY" script "$PROBES" "$script" "$work" "$ids" "$cfg" || { ev_rm_rf "$cell" "$cfg"; return 1; }
  # the stand-in API on a free port (three tries: another session may have taken the port)
  local attempt=1
  while [ $attempt -le 3 ]; do
    python3 -I "$DRIVER_DIR/selftest/mock_api.py" "$port" "$script" "$rd/mock_log.jsonl" > "$rd/mock_server.out" 2>&1 &
    pid=$!
    tries=0
    while [ $tries -lt 30 ]; do
      kill -0 "$pid" 2>/dev/null || break
      if (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then break 2; fi
      sleep 0.3
      tries=$((tries + 1))
    done
    kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
    port=$((20000 + (RANDOM * 32768 + RANDOM + BASHPID + attempt) % 40000))
    attempt=$((attempt + 1))
  done
  auth="$rd/auth.json"
  printf '{"env": {"ANTHROPIC_BASE_URL": "http://127.0.0.1:%s"}}\n' "$port" > "$auth"
  printf 'Run the probes.\n' > "$rd/prompt.txt"
  (
    export EVAL_AUTH_SETTINGS="$auth" ANTHROPIC_API_KEY=mock-key EVAL_OUT="$OUT"
    export EV_LOGFILE="$rd/driver.log" EV_WORK_DIR="$work" EV_CFG_DIR="$cfg" EV_TMP_DIR="$cell/tmp"
    # the scenario folder is not used by the probe (placeholder x); 600 s is the wall-clock limit of a session; n is the number of probes minus
    # one, so n + 4 turns allow one turn per probe, the closing text and two spare turns
    cd "$DRIVER_DIR" && bash agents/claude.sh "$rd" x 600 $((n + 4)) > "$rd/agent.out" 2>&1
  )
  kill "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  if [ -s "$rd/transcript.jsonl" ]; then
    python3 -I "$PY" analyze "$rd/transcript.jsonl" "$ids" | awk -v s="$name" 'BEGIN{FS=OFS="\t"} {print s, $0}' >> "$OUT/sessions.tsv"
  else
    printf '%s\t-\tno_transcript\t-\t%s\n' "$name" "$(head -c 200 "$rd/agent.out" | tr '\n\t' '  ')" >> "$OUT/sessions.tsv"
  fi
  if [ "$KEEP" = "1" ]; then
    printf '%s\n' "$cell" > "$rd/cell_kept.txt"
  else
    ev_rm_rf "$cell" "$cfg"
  fi
}

shuffle_ids() { printf '%s' "$1" | tr ',' '\n' | awk 'BEGIN{srand()} {print rand() "\t" $0}' | sort -k1,1 | cut -f2- | paste -sd, -; }

# throttle: start a session in the background and keep at most $JOBS running
launch() {
  while [ "$(jobs -rp | wc -l | tr -d ' ')" -ge "$JOBS" ]; do sleep 0.5; done
  run_session "$@" &
}
r=1
while [ "$MODE" != "seq" ] && [ $r -le "$REPEATS" ]; do
  case "$MODE" in single|both)
    for id in $(printf '%s' "$ALL_IDS" | tr ',' ' '); do launch "single-$id-r$r" "$id"; done ;;
  esac
  case "$MODE" in batch|both) launch "batch-r$r" "$(shuffle_ids "$ALL_IDS")" ;; esac
  r=$((r + 1))
done
if [ "$MODE" = "seq" ]; then
  r=1
  while [ $r -le "$REPEATS" ]; do
    k=1
    IFS=';' read -r -a SEQARR <<< "$SEQS"
    for sq in "${SEQARR[@]}"; do launch "seq$k-r$r" "$sq"; k=$((k + 1)); done
    r=$((r + 1))
  done
fi
wait

# summary: per probe, the number of sessions in which it was allowed and denied (by reason), against the expectation
python3 -I - "$PROBES" "$OUT/sessions.tsv" "$OUT/summary.tsv" <<'PYEOF'
import json, sys, collections
probes = {p["id"]: p for p in json.load(open(sys.argv[1]))}
cnt = collections.defaultdict(collections.Counter)
for line in open(sys.argv[2]):
    f = line.rstrip("\n").split("\t")
    if len(f) < 4: continue
    sess, pid, verdict, reason = f[0], f[1], f[2], f[3]
    kind = "single" if sess.startswith("single-") else "batch"
    if sess.startswith("seq"): pid = sess.split("-")[0] + ":" + pid
    cnt[pid][(kind, verdict if verdict != "denied" else "denied:" + reason)] += 1
bad = 0
with open(sys.argv[3], "w") as out:
    out.write("probe\texpect\tsingle\tbatch\tjudged\n")
    for pid, p in probes.items():
        if pid not in cnt: continue
        s = ";".join("%s=%d" % (k[1], v) for k, v in sorted(cnt[pid].items()) if k[0] == "single")
        b = ";".join("%s=%d" % (k[1], v) for k, v in sorted(cnt[pid].items()) if k[0] == "batch")
        exp = p.get("expect", "")
        ok = "-"
        if exp:
            seen = {k[1] for k in cnt[pid]}
            good = {"allow": {"allowed"}, "deny": {k for k in seen if k.startswith("denied")}}[exp]
            ok = "ok" if seen and seen <= good else "MISMATCH"
            if ok != "ok": bad += 1
        out.write("%s\t%s\t%s\t%s\t%s\n" % (pid, exp or "-", s or "-", b or "-", ok))
print(open(sys.argv[3]).read())
sys.exit(1 if bad else 0)
PYEOF
