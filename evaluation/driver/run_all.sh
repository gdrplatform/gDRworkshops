#!/usr/bin/env bash
# Run every scenario for several replicates. Resumable: a run with a result is skipped, except a run that ended in agent_error or
# harness_error, which is repeated, so the command can be repeated after an interruption.
#
#   run_all.sh [options]
#     -o, --out DIR          results root (default: $EVAL_OUT)
#     -r, --reps N           replicates per scenario (default 5)
#         --short            two replicates per scenario; a scenario with more variants than replicates gets one replicate per
#                            variant (P2: three)
#     -a, --agent NAME       claude (default) or oracle
#     -s, --scenarios LIST   blank-separated scenario ids, for example "P1 G1" (default: all)
#     -j, --jobs N           runs in parallel (default $EVAL_JOBS or 1). Every run is one agent session: the token-rate limit of the
#                            provider bounds the number of parallel sessions, and a rate-limit error ends a run as a harness_error;
#                            at most 4 is recommended
#         --retries N        extra attempts after an agent_error (default $EVAL_RETRIES or 1); a harness_error is not repeated within
#                            the batch, the next call of the command repeats it
#         --skip-probe       do not run the preflight, the isolation probe and the credential probe before a claude batch
#         --no-defer         grade every run right after its agent session (the default is to run all agent sessions first and
#                            to make the reference outputs and grade afterwards, so that no reference exists while an agent runs)
#         --dry-run          print the runs and stop
#
# Replicate k of a scenario with variants takes variant ((k - 1) modulo the number of variants).
# At the end driver/aggregate.R writes results.csv, summary_by_scenario.csv, summary_by_variant.csv (scenarios with variants) and
# summary.md into the results root.
#
# Exit status: 0 when the batch has run, also when runs ended in agent_error or harness_error or the aggregation failed (both are reported
# at the end); 2 for a usage error or a failed precondition.

set -uo pipefail
DRIVER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$DRIVER_DIR/lib/common.sh"
ev_load_site_env
ev_export_r_env

# ---- internal: one job (called through xargs) ---------------------------------------------------------------
# --job <out> <agent> <retries> <phase> <id> <replicate>; the phase is agent, grade or all (EVAL_PHASE, README.md section 6)
if [ "${1:-}" = "--job" ]; then
  out="$2"; agent="$3"; retries="$4"; phase="$5"; id="$6"; rep="$7"
  try=0
  while :; do
    EVAL_PHASE="$phase" bash "$DRIVER_DIR/run_one.sh" "$id" "$rep" "$out" "$agent"
    name="$(ev_run_name "$id" "$(ev_variant_for "$id" "$rep")" "$rep")"
    outcome="$(ev_json_str "$out/$name/result.json" outcome)"
    if [ "$phase" != "grade" ] && [ "$outcome" = "agent_error" ] && [ "$try" -lt "$retries" ]; then
      try=$((try + 1))
      echo "$name agent_error: repeating (extra attempt $try of $retries)"
      continue
    fi
    break
  done
  exit 0
fi

OUT="${EVAL_OUT:-}"
REPS=5
AGENT=claude
SCEN_LIST=""
JOBS="${EVAL_JOBS:-1}"
RETRIES="${EVAL_RETRIES:-1}"
SHORT=0
SKIP_PROBE=0
DRY=0
DEFER=1
while [ $# -gt 0 ]; do
  case "$1" in
    -o|--out) OUT="$2"; shift 2 ;;
    -r|--reps) REPS="$2"; shift 2 ;;
    --short) REPS=2; SHORT=1; shift ;;
    -a|--agent) AGENT="$2"; shift 2 ;;
    -s|--scenarios) SCEN_LIST="$2"; shift 2 ;;
    -j|--jobs) JOBS="$2"; shift 2 ;;
    --retries) RETRIES="$2"; shift 2 ;;
    --skip-probe) SKIP_PROBE=1; shift ;;
    --no-defer) DEFER=0; shift ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) ev_die "unknown option: $1" ;;
  esac
done
[ -n "$OUT" ] || ev_die "no results folder: use --out or set EVAL_OUT"
case "$REPS$JOBS$RETRIES" in *[!0-9]*) ev_die "--reps, --jobs and --retries must be non-negative integers" ;; esac
[ "$REPS" -ge 1 ] && [ "$JOBS" -ge 1 ] || ev_die "--reps and --jobs must be at least 1"
mkdir -p "$OUT"
OUT="$(ev_abspath "$OUT")"
export EVAL_OUT="$OUT"

if [ "$AGENT" != "oracle" ] && [ "${EVAL_ALLOW_ANCESTOR_INSTRUCTIONS:-0}" != "1" ] && [ "$(ev_sandbox_kind)" != "bwrap" ]; then
  SB_BASE="$(ev_sandbox_prepare)" || ev_die "cannot create the sandbox folder $(ev_sandbox_base)"
  ANC="$(ev_ancestor_instructions "$SB_BASE")"
  if [ -n "$ANC" ]; then
    ev_err "the sandbox folder lies below folders that the agent would load instructions from:"
    printf '  %s\n' $ANC >&2
    ev_die "set EVAL_SANDBOX_DIR to a folder whose parent folders hold no CLAUDE.md and no .claude folder (docs/ISOLATION.md), or set EVAL_ALLOW_ANCESTOR_INSTRUCTIONS=1 to accept the difference and record it"
  fi
fi

ALL_IDS="$(ev_scenario_ids)"
[ -n "$ALL_IDS" ] || ev_die "no scenario found in ${EVAL_SCENARIOS_DIR:-$EV_ROOT/scenarios}"
if [ -n "$SCEN_LIST" ]; then
  IDS=""
  for s in $SCEN_LIST; do
    printf '%s\n' "$ALL_IDS" | grep -qx -- "$s" || ev_die "unknown scenario '$s' (known: $(printf '%s' "$ALL_IDS" | tr '\n' ' '))"
    IDS="$IDS$s"$'\n'
  done
else
  IDS="$ALL_IDS"
fi

JOBLIST="$OUT/_joblist.txt"
: > "$JOBLIST"
for id in $IDS; do
  r=1
  # with --short a scenario with variants gets one replicate per variant, so that every variant is exercised
  nrep="$REPS"
  if [ "$SHORT" = "1" ]; then
    nvar="$(ev_yml_list "$(ev_scenario_dir "$id")/scenario.yml" variants | grep -c . || true)"
    if [ "${nvar:-0}" -gt "$nrep" ]; then nrep="$nvar"; fi
  fi
  while [ "$r" -le "$nrep" ]; do
    echo "$id $r" >> "$JOBLIST"
    r=$((r + 1))
  done
done
N_RUNS=$(wc -l < "$JOBLIST" | tr -d ' ')
echo "run_all: $N_RUNS runs (scenarios: $(printf '%s' "$IDS" | tr '\n' ' ' | sed 's/ *$//') | replicates: $REPS), agent $AGENT, $JOBS in parallel, results in $OUT"
if [ "$DRY" = "1" ]; then
  while read -r id r; do echo "  $(ev_run_name "$id" "$(ev_variant_for "$id" "$r")" "$r")"; done < "$JOBLIST"
  exit 0
fi

# a real batch needs the filesystem barrier, or the explicit decision to run without it
if [ "$AGENT" != "oracle" ] && ! ev_sandbox_required_ok; then
  ev_die "no sandbox: $(ev_sandbox_why_not); install bubblewrap or set EVAL_ALLOW_NO_SANDBOX=1 to run without a barrier, or EVAL_SANDBOX_SECCOMP=off to run without the seccomp filter (every result then records it; docs/ISOLATION.md)"
fi

# ---- preflight (no model call) ------------------------------------------------------------------------------
if [ "$AGENT" = "claude" ] && [ "$SKIP_PROBE" = "0" ]; then
  echo "run_all: preflight of the agent command"
  bash "$DRIVER_DIR/agents/claude.sh" --preflight || ev_die "the preflight failed; fix it or use --skip-probe"
  echo "run_all: isolation probe (dead endpoint, no model call)"
  bash "$DRIVER_DIR/agents/claude.sh" --probe || ev_die "the isolation probe failed; no run was started"
  echo "run_all: credential probe (real credential helper, dead endpoint, no model call)"
  bash "$DRIVER_DIR/agents/claude.sh" --probe --auth || ev_die "the credential probe failed; no run was started"
fi

if [ ! -f "$OUT/_environment.json" ]; then
  ENV_ARGS=()
  if [ "$AGENT" = "claude" ]; then
    cver="$("${EVAL_CLAUDE_BIN:-claude}" --version 2>/dev/null | head -n 1)"
    if [ -n "$cver" ]; then ENV_ARGS=( --claude-version "$cver" ); fi
  fi
  if ev_tools envinfo "$OUT/_environment.json.tmp" ${ENV_ARGS[@]+"${ENV_ARGS[@]}"}; then
    mv "$OUT/_environment.json.tmp" "$OUT/_environment.json"
  else
    rm -f "$OUT/_environment.json.tmp"
    ev_die "the R environment is incomplete (see above); no run was started"
  fi
fi

# ---- the batch ----------------------------------------------------------------------------------------------
# Deferred grading (default): every agent session first, then the reference outputs and the grading. No reference output
# exists on disk while an agent session of the batch runs.
if [ "$DEFER" = "1" ]; then
  echo "run_all: agent phase (the reference outputs are made afterwards)"
  xargs -P "$JOBS" -L 1 bash "$0" --job "$OUT" "$AGENT" "$RETRIES" agent < "$JOBLIST"
  echo "run_all: grading phase (one reference output per run is made in this phase and removed after the grading)"
  xargs -P "$JOBS" -L 1 bash "$0" --job "$OUT" "$AGENT" "$RETRIES" grade < "$JOBLIST"
else
  xargs -P "$JOBS" -L 1 bash "$0" --job "$OUT" "$AGENT" "$RETRIES" all < "$JOBLIST"
fi

echo "run_all: aggregation"
ev_rscript "$DRIVER_DIR/aggregate.R" "$OUT" || echo "run_all: the aggregation failed"
n_h=$(grep -l '"outcome": "harness_error"' "$OUT"/*/result.json 2>/dev/null | wc -l | tr -d ' ')
n_a=$(grep -l '"outcome": "agent_error"' "$OUT"/*/result.json 2>/dev/null | wc -l | tr -d ' ')
if [ "$n_h" -gt 0 ]; then echo "run_all: $n_h run(s) ended in harness_error (not counted); read their driver.log and repeat the command"; fi
if [ "$n_a" -gt 0 ]; then echo "run_all: $n_a run(s) ended in agent_error after the retries (excluded from the rates, reported)"; fi
exit 0
