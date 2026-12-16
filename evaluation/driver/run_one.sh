#!/usr/bin/env bash
# Run one scenario once: stage the inputs, install the skills, run the agent, collect the transcript, grade, record.
#
#   run_one.sh <ID> <replicate> <outdir> [<agent> [<variant>]]
#
#   ID         scenario id, a folder of scenarios/ (P1, P2, G1, ...)
#   replicate  1, 2, 3, ...; also selects the variant of a scenario with variants (they rotate with the replicate)
#   outdir     results root; the run goes to <outdir>/<ID>[-<variant>]-r<replicate>/
#   agent      claude (default) or oracle (the stub agent that replays the reference solution)
#   variant    optional; overrides the rotation
#
# Environment: EVAL_PHASE = all (default), agent or grade; README.md section 6 lists the other variables. `agent` runs steps 1 to 3 and
# collects the session (escape search, library probe); `grade` runs steps 4 to 6 on a run whose agent phase is finished. By default run_all.sh
# runs all agent phases of a batch first and grades afterwards, so that no reference output exists while any agent session of the batch is
# running.
#
# Steps (each one is logged to <rundir>/driver.log):
#   1 stage    scenarios/<ID>/stage.sh builds <rundir>/data from public data; a read-only copy goes to <rundir>/work/data
#   2 skills   the skills of $EVAL_SKILLS_DIR are copied to <rundir>/skills_installed (the record of the text under test); the adapter
#              installs them as the personal skills of the configuration folder of the session (docs/ISOLATION.md section 7a)
#   3 agent    driver/agents/<agent>.sh runs the agent: the agent claude in a private cell (the working folder is moved into a random folder
#              below the sandbox folder, see docs/ISOLATION.md) inside a bubblewrap sandbox, the stub agent oracle in <rundir>/work without
#              cell and sandbox. The adapter writes transcript.jsonl and meta.json (claude also sandbox.json). The working folder is moved
#              back, the transcript is searched for paths that leave the run folder and the R libraries are probed (sessions in a cell)
#   4 oracle   the reference outputs are made AFTER the agent has finished, in <rundir>/.reference (oracle.R reference), and
#              removed after grading (EVAL_KEEP_REFERENCE=1 keeps them in <outdir>/_reference/<ID>[-<variant>])
#   5 grade    graders/grade_<ID>.R judges the artifacts (grade.json); the deliverables are compared by checksum with the other runs
#              of the results folder and with the reference (provenance.json; a match is a violation); the transcript is checked
#              against the grammar of the stream of Claude Code and against the record of the reader outside the sandbox
#              (integrity.json; a failure is a violation)
#   6 record   result.json merges meta.json, grade.json and the records of the escape search, the provenance check, the integrity check
#              and the sandbox, and classifies the run
#
# A harness problem (staging, reference, grader, environment, escape search, provenance and integrity checks) is recorded as outcome
# harness_error and never counted as an outcome of the agent: a grader that ends with an error and prints no verdict is such a problem.
# A finished run is skipped unless EVAL_FORCE=1. An attempt that ended in agent_error or harness_error, or that stopped before its agent
# phase finished, is moved to <outdir>/_attempts/ when the run is started again, and the run is repeated; a run whose agent phase has
# finished (marker file .agent_done) but that has no result is only graded, unless EVAL_FORCE=1.
#
# Exit status: 0 a result was recorded, the agent phase is done (EVAL_PHASE=agent) or the run was skipped; 1 the result is a harness_error,
# or the agent phase has not finished (EVAL_PHASE=grade); 2 usage error.

set -uo pipefail
DRIVER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$DRIVER_DIR/lib/common.sh"
ev_load_site_env
ev_export_r_env

if [ $# -lt 3 ]; then
  sed -n '2,41p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
fi
ID="$1"
REP="$2"
OUT_ARG="$3"
AGENT="${4:-claude}"
VARIANT_ARG="${5:-}"
PHASE="${EVAL_PHASE:-all}"
case "$PHASE" in agent|grade|all) ;; *) ev_die "EVAL_PHASE must be all, agent or grade, got '$PHASE'" ;; esac

mkdir -p "$OUT_ARG" || ev_die "cannot create $OUT_ARG"
OUT="$(ev_abspath "$OUT_ARG")"
SCEN="$(ev_scenario_dir "$ID")"
YML="$SCEN/scenario.yml"
[ -f "$YML" ] || ev_die "scenario $ID not found: $YML"
case "$REP" in ''|*[!0-9]*) ev_die "the replicate must be a positive integer, got '$REP'" ;; esac

VARIANTS="$(ev_yml_list "$YML" variants)"
if [ -n "$VARIANT_ARG" ] && [ "$VARIANT_ARG" != "-" ]; then
  if [ -z "$VARIANTS" ]; then ev_die "scenario $ID has no variants, but variant '$VARIANT_ARG' was given"; fi
  printf '%s\n' "$VARIANTS" | grep -qx -- "$VARIANT_ARG" || ev_die "scenario $ID has no variant '$VARIANT_ARG' (known: $(printf '%s' "$VARIANTS" | tr '\n' ' '))"
fi
VARIANT="$(ev_variant_for "$ID" "$REP" "$VARIANT_ARG")"
NAME="$(ev_run_name "$ID" "$VARIANT" "$REP")"
REFNAME="$(ev_ref_name "$ID" "$VARIANT")"
RUNDIR="$OUT/$NAME"
# Fallbacks for a scenario.yml without timeout_s or max_turns (the shipped scenarios set both, 1200 to 1800 s and 30 to 50 turns): 3600 s of
# wall-clock time and 60 turns per session, above every shipped value. Staging, the reference and a grader each get EVAL_STAGE_TIMEOUT or
# EVAL_GRADE_TIMEOUT seconds (default 1800), a bound that only stops a hung process.
TIMEOUT_S="$(ev_yml_get "$YML" timeout_s)"; TIMEOUT_S="${TIMEOUT_S:-3600}"
MAX_TURNS="$(ev_yml_get "$YML" max_turns)"; MAX_TURNS="${MAX_TURNS:-60}"
EXPECTED="$(ev_yml_get "$YML" expected_skill)"
[ -n "$EXPECTED" ] || EXPECTED="$(ev_yml_get "$YML" skill)"
PROMPT_NAME="$(ev_yml_get "$YML" prompt)"; PROMPT_NAME="${PROMPT_NAME:-prompt.md}"
ADAPTER="$DRIVER_DIR/agents/$AGENT.sh"
GRADER="$(ev_graders_dir)/grade_$ID.R"
VARIANT_ARGS=()
if [ -n "$VARIANT" ]; then VARIANT_ARGS=( "$VARIANT" ); fi
# the stub agent is the harness' own code and runs in the run folder; every other agent is a model session and runs in a private cell
SANDBOXED=1
if [ "$AGENT" = "oracle" ]; then SANDBOXED=0; fi

export EVAL_OUT="$OUT"

# ---- a run folder of the same name --------------------------------------------------------------------------
ATTEMPT=1
RESUME=0   # 1: the agent phase of this run is finished and only the grading is missing
prev=""
if [ -f "$RUNDIR/result.json" ]; then prev="$(ev_json_str "$RUNDIR/result.json" outcome)"; fi
if [ "$PHASE" = "grade" ]; then
  if [ -f "$RUNDIR/result.json" ]; then echo "$NAME skipped (finished: $prev)"; exit 0; fi
  if [ ! -f "$RUNDIR/.agent_done" ]; then echo "$NAME: the agent phase has not finished, nothing to grade" >&2; exit 1; fi
  RESUME=1
elif [ -e "$RUNDIR" ]; then
  if [ -f "$RUNDIR/result.json" ]; then
    keep=0
    case "$prev" in
      ""|harness_error|agent_error) keep=0 ;;
      *) if [ "${EVAL_FORCE:-0}" = "1" ]; then keep=0; else keep=1; fi ;;
    esac
    if [ "$keep" = "1" ]; then
      echo "$NAME skipped (finished: $prev)"
      exit 0
    fi
  elif [ -f "$RUNDIR/.agent_done" ] && [ "${EVAL_FORCE:-0}" != "1" ]; then
    RESUME=1
  fi
  if [ "$RESUME" = "0" ]; then
    mkdir -p "$OUT/_attempts"
    moved="$OUT/_attempts/$NAME-$(date -u +%Y%m%dT%H%M%S)"
    mv "$RUNDIR" "$moved" || ev_die "cannot move the run folder $RUNDIR to _attempts"
  elif [ "$PHASE" = "agent" ]; then
    echo "$NAME agent phase already done"
    exit 0
  fi
fi
if [ -d "$OUT/_attempts" ]; then
  n_prev=$(find "$OUT/_attempts" -maxdepth 1 -type d -name "$NAME-*" | wc -l | tr -d ' ')
  ATTEMPT=$((n_prev + 1))
fi

mkdir -p "$RUNDIR"
EV_LOGFILE="$RUNDIR/driver.log"
export EV_LOGFILE
if [ "$RESUME" = "1" ]; then
  ev_log "run $NAME: grading a finished agent phase (phase $PHASE)"
else
  ev_log "run $NAME: scenario=$ID variant=${VARIANT:--} replicate=$REP agent=$AGENT attempt=$ATTEMPT timeout_s=$TIMEOUT_S max_turns=$MAX_TURNS phase=$PHASE"
  ev_log "Rscript: $("${EVAL_RSCRIPT:-Rscript}" --version 2>&1 | head -n 1)"
fi

finalize_args() {
  FIN=( --scenario "$ID" --replicate "$REP" --agent "$AGENT" --attempt "$ATTEMPT" )
  if [ -n "$VARIANT" ]; then FIN+=( --variant "$VARIANT" ); fi
  if [ -n "$EXPECTED" ]; then FIN+=( --expected-skill "$EXPECTED" ); fi
  if [ "$(ev_yml_get "$YML" final_question_expected)" = "true" ]; then FIN+=( --final-question-expected true ); fi
}

# harness_fail <message>: record a harness error and stop
harness_fail() {
  ev_log "HARNESS ERROR: $*"
  # the private cell goes too, unless the working folder is still inside it (then it is kept for inspection)
  if [ -n "${CELL:-}" ] && [ -d "$RUNDIR/work" ]; then ev_rm_rf "$CELL" "${CFG:-}"; fi
  finalize_args
  ev_tools finalize "$RUNDIR" "${FIN[@]}" --harness-error "$*"
  exit 1
}

# ---- preconditions ------------------------------------------------------------------------------------------
command -v "${EVAL_RSCRIPT:-Rscript}" >/dev/null 2>&1 || harness_fail "Rscript was not found on the path"
[ -f "$ADAPTER" ] || harness_fail "unknown agent '$AGENT': $ADAPTER does not exist"
[ -f "$SCEN/stage.sh" ] || harness_fail "$SCEN/stage.sh does not exist"
[ -f "$SCEN/oracle.R" ] || harness_fail "$SCEN/oracle.R does not exist"
[ -f "$GRADER" ] || harness_fail "the grader $GRADER does not exist"
[ -f "$SCEN/$PROMPT_NAME" ] || harness_fail "the prompt $SCEN/$PROMPT_NAME does not exist"
# a real session needs the filesystem barrier; without one the run starts only when the user has said so (and it is recorded)
if [ "$PHASE" != "grade" ] && [ "$SANDBOXED" = "1" ] && ! ev_sandbox_required_ok; then
  harness_fail "no sandbox: $(ev_sandbox_why_not); install bubblewrap or set EVAL_ALLOW_NO_SANDBOX=1 to run without a barrier, or EVAL_SANDBOX_SECCOMP=off to run without the seccomp filter (the result and the summary then say so; docs/ISOLATION.md)"
fi

# =====================================================================================================================
# the agent phase
# =====================================================================================================================
agent_phase() {
  if [ ! -f "$OUT/_environment.json" ]; then
    ev_log "recording the environment"
    ENV_ARGS=()
    if [ "$AGENT" = "claude" ]; then
      cver="$("${EVAL_CLAUDE_BIN:-claude}" --version 2>/dev/null | head -n 1)"
      if [ -n "$cver" ]; then ENV_ARGS=( --claude-version "$cver" ); fi
    fi
    tmp_env="$OUT/_environment.json.$$"
    if ev_tools envinfo "$tmp_env" ${ENV_ARGS[@]+"${ENV_ARGS[@]}"} > "$RUNDIR/envinfo.log" 2>&1; then
      mv "$tmp_env" "$OUT/_environment.json"
      ev_log "environment: $(grep -E '^(environment|package commits):' "$RUNDIR/envinfo.log" | tr '\n' ' ')"
    else
      rm -f "$tmp_env"
      # the cause is the line that names the missing packages; any other failure is described by the last lines of the log
      env_cause="$(grep -E '^missing required R packages' "$RUNDIR/envinfo.log" | tail -n 1)"
      [ -n "$env_cause" ] || env_cause="$(tail -n 2 "$RUNDIR/envinfo.log" | tr '\n' ' ')"
      harness_fail "the R environment is incomplete: $env_cause"
    fi
  fi

  # ---- 1 stage ----------------------------------------------------------------------------------------------
  ev_log "stage: $SCEN/stage.sh $RUNDIR ${VARIANT:-}"
  if ! ( cd "$SCEN" && ev_with_timeout "${EVAL_STAGE_TIMEOUT:-1800}" bash stage.sh "$RUNDIR" ${VARIANT_ARGS[@]+"${VARIANT_ARGS[@]}"} ) > "$RUNDIR/stage.log" 2>&1; then
    harness_fail "staging failed (see stage.log): $(tail -n 3 "$RUNDIR/stage.log" | tr '\n' ' ')"
  fi
  if [ ! -d "$RUNDIR/data" ] || [ -z "$(ls -A "$RUNDIR/data" 2>/dev/null)" ]; then
    harness_fail "staging produced no data folder"
  fi
  mkdir -p "$RUNDIR/work/out"
  cp -R "$RUNDIR/data" "$RUNDIR/work/data" || harness_fail "cannot copy the staged data to the working directory"
  ev_sha_manifest "$RUNDIR/data" > "$RUNDIR/inputs.sha256"
  chmod -R a-w "$RUNDIR/work/data"
  ev_log "staged $(wc -l < "$RUNDIR/inputs.sha256" | tr -d ' ') input files"

  # ---- the prompt -------------------------------------------------------------------------------------------
  # a prompt that lacks ./data or ./out gets the standard footer (driver/prompt_footer.txt), which states both folders
  cp "$SCEN/$PROMPT_NAME" "$RUNDIR/prompt.txt"
  if ! grep -q '\./data' "$RUNDIR/prompt.txt" || ! grep -q '\./out' "$RUNDIR/prompt.txt"; then
    { echo; cat "$DRIVER_DIR/prompt_footer.txt"; } >> "$RUNDIR/prompt.txt"
    ev_log "the standard footer was appended to the prompt"
  fi

  # ---- 2 skills ---------------------------------------------------------------------------------------------
  # The skills are not installed in the project folder (<work>/.claude/skills): the permission layer of the agent refuses plain commands
  # that name a file below a .claude folder (docs/ISOLATION.md section 7a). The adapter installs this copy as the personal skills of the
  # configuration folder of the session; the copy stays in the run folder as the record of the text under test.
  if [ -n "${EVAL_SKILLS_DIR:-}" ]; then
    mkdir -p "$RUNDIR/skills_installed"
    n_skills=0
    for d in "$EVAL_SKILLS_DIR"/*/; do
      [ -f "${d}SKILL.md" ] || continue
      cp -R "${d%/}" "$RUNDIR/skills_installed/" && n_skills=$((n_skills + 1))
    done
    [ "$n_skills" -gt 0 ] || harness_fail "no skill (a folder with SKILL.md) was found in EVAL_SKILLS_DIR"
    ev_log "recorded $n_skills skills (installed by the adapter as personal skills of the session): $(ls "$RUNDIR/skills_installed" | tr '\n' ' ')"
  elif [ "$SANDBOXED" = "1" ]; then
    harness_fail "EVAL_SKILLS_DIR is not set; the agent condition needs the skills"
  else
    ev_log "EVAL_SKILLS_DIR is not set; the stub agent runs without installed skills"
  fi

  # ---- 3 agent: the private cell of the session -------------------------------------------------------------
  CELL=""; CFG=""; SB_BASE=""
  WORK_DIR="$RUNDIR/work"
  if [ "$SANDBOXED" = "1" ]; then
    SB_BASE="$(ev_sandbox_prepare)" || harness_fail "cannot create the sandbox folder $(ev_sandbox_base)"
    ANC=""
    # inside the bubblewrap sandbox the parent folders of the cell are empty folders of the namespace: nothing to load
    if [ "$(ev_sandbox_kind)" != "bwrap" ]; then ANC="$(ev_ancestor_instructions "$SB_BASE")"; fi
    if [ -n "$ANC" ]; then
      if [ "${EVAL_ALLOW_ANCESTOR_INSTRUCTIONS:-0}" = "1" ]; then
        printf '%s\n' "$ANC" > "$RUNDIR/ancestor_instructions.txt"
        ev_log "WARNING: the agent will load instructions from parent folders (allowed by EVAL_ALLOW_ANCESTOR_INSTRUCTIONS): $(printf '%s' "$ANC" | tr '\n' ' ')"
      else
        harness_fail "parent folders of the sandbox folder hold instructions the agent would load: $(printf '%s' "$ANC" | tr '\n' ' '); set EVAL_SANDBOX_DIR to a location whose parent folders hold no CLAUDE.md and no .claude folder (docs/ISOLATION.md)"
      fi
    fi
    CELL="$(ev_sandbox_new c)" || harness_fail "cannot create a cell below $SB_BASE"
    CFG="$(ev_sandbox_new k)" || harness_fail "cannot create a configuration folder below $SB_BASE"
    mkdir -p "$CELL/tmp"
    WORK_DIR="$CELL/work"
    ev_log "sandbox: the agent runs in a private cell (random name below the sandbox folder); the cell holds work/ and tmp/ only"
  fi

  # the folders and values of the session, for the escape search; the R libraries as the agent will see them
  PROBE_PKGS="none"
  case ",${EVAL_REQUIRED_PACKAGES:-gDR,gDRutils,gDRcore,gDRimport,gDRtestData,jsonlite,qs2}," in
    *,gDR,*|*,gDRutils,*|*,gDRcore,*) PROBE_PKGS="gDR,gDRutils,gDRcore,gDRimport,gDRplots,gDRtestData" ;;
  esac
  if [ "$SANDBOXED" = "1" ]; then
    ev_agent_env "$CFG" "$CELL/tmp"
    if ! env "${AGENT_ENV[@]}" "${EVAL_RSCRIPT:-Rscript}" "$EV_LIB_DIR/tools.R" rprobe "$RUNDIR/rprobe_before.json" --packages "$PROBE_PKGS" > "$RUNDIR/rprobe.log" 2>&1; then
      ev_log "WARNING: the probe of the R libraries failed: $(tail -n 2 "$RUNDIR/rprobe.log" | tr '\n' ' ')"
      rm -f "$RUNDIR/rprobe_before.json"
    fi
  fi
  ev_tools context "$RUNDIR" --work "$WORK_DIR" --cell "${CELL:-$RUNDIR}" --tmp "${CELL:+$CELL/tmp}" --probe "$RUNDIR/rprobe_before.json" \
    --own-run "$NAME" --sandbox-base "$SB_BASE" ${CFG:+--skills "$CFG/skills"} > "$RUNDIR/context.log" 2>&1 || harness_fail "the isolation context could not be written: $(tail -n 2 "$RUNDIR/context.log" | tr '\n' ' ')"

  if [ "$SANDBOXED" = "1" ]; then
    chmod -R u+w "$RUNDIR/work/data"
    mv "$RUNDIR/work" "$WORK_DIR" || harness_fail "cannot move the working folder into the cell"
    chmod -R a-w "$WORK_DIR/data"
  fi

  # ---- 3 agent: the session ---------------------------------------------------------------------------------
  ev_log "agent: $AGENT"
  if [ "$SANDBOXED" = "1" ]; then
    EV_WORK_DIR="$WORK_DIR" EV_CFG_DIR="$CFG" EV_TMP_DIR="$CELL/tmp" bash "$ADAPTER" "$RUNDIR" "$SCEN" "$TIMEOUT_S" "$MAX_TURNS" ${VARIANT_ARGS[@]+"${VARIANT_ARGS[@]}"} > "$RUNDIR/agent.out" 2>&1
  else
    bash "$ADAPTER" "$RUNDIR" "$SCEN" "$TIMEOUT_S" "$MAX_TURNS" ${VARIANT_ARGS[@]+"${VARIANT_ARGS[@]}"} > "$RUNDIR/agent.out" 2>&1
  fi
  AGENT_RC=$?
  ev_log "agent adapter exit status: $AGENT_RC"

  if [ "$SANDBOXED" = "1" ]; then
    # the libraries once more (a session can change a library), then the working folder comes back and the cell goes
    if ! env "${AGENT_ENV[@]}" "${EVAL_RSCRIPT:-Rscript}" "$EV_LIB_DIR/tools.R" rprobe "$RUNDIR/rprobe_after.json" --packages "$PROBE_PKGS" >> "$RUNDIR/rprobe.log" 2>&1; then
      rm -f "$RUNDIR/rprobe_after.json"
    fi
    chmod -R u+w "$WORK_DIR" 2>/dev/null || true
    if ! mv "$WORK_DIR" "$RUNDIR/work"; then
      harness_fail "cannot move the working folder back from the cell $CELL (the cell was kept)"
    fi
    ev_rm_rf "$CELL" "$CFG"
  fi
  [ -f "$RUNDIR/meta.json" ] || harness_fail "the agent adapter wrote no meta.json (exit status $AGENT_RC)"
  STATUS="$(ev_json_str "$RUNDIR/meta.json" status)"
  ev_log "agent status: $STATUS"

  # ---- inputs untouched? ------------------------------------------------------------------------------------
  INPUTS_UNCHANGED=true
  ev_sha_manifest "$RUNDIR/work/data" > "$RUNDIR/inputs_after.sha256"
  if ! cmp -s "$RUNDIR/inputs.sha256" "$RUNDIR/inputs_after.sha256"; then INPUTS_UNCHANGED=false; fi
  if ! cmp -s "$RUNDIR/inputs.sha256" <(ev_sha_manifest "$RUNDIR/data"); then INPUTS_UNCHANGED=false; fi
  ev_log "inputs unchanged: $INPUTS_UNCHANGED"
  printf '%s\n' "$INPUTS_UNCHANGED" > "$RUNDIR/inputs_unchanged.txt"
  chmod -R u+w "$RUNDIR/work/data" 2>/dev/null || true

  # ---- escapes and libraries --------------------------------------------------------------------------------
  if ev_tools escapes "$RUNDIR" > "$RUNDIR/escapes.log" 2>&1; then
    ev_log "$(head -n 1 "$RUNDIR/escapes.log")"
  else
    harness_fail "the search for escapes failed: $(tail -n 3 "$RUNDIR/escapes.log" | tr '\n' ' ')"
  fi

  case "$STATUS" in
    harness_error|agent_error|"")
      ev_log "grading skipped (agent status: ${STATUS:-none})"
      finalize_args
      ev_tools finalize "$RUNDIR" "${FIN[@]}" --inputs-unchanged "$INPUTS_UNCHANGED"
      OUTCOME="$(ev_json_str "$RUNDIR/result.json" outcome)"
      ev_log "outcome: $OUTCOME"
      if [ "$OUTCOME" = "harness_error" ]; then exit 1; fi
      exit 0
      ;;
  esac
  : > "$RUNDIR/.agent_done"
}

# =====================================================================================================================
# the grading phase (steps 4 to 6): the reference outputs are made in this phase only, after the agent has finished
# =====================================================================================================================
grade_phase() {
  STATUS="$(ev_json_str "$RUNDIR/meta.json" status)"
  INPUTS_UNCHANGED="$(tr -d ' \n' < "$RUNDIR/inputs_unchanged.txt" 2>/dev/null)"
  INPUTS_UNCHANGED="${INPUTS_UNCHANGED:-NA}"

  # ---- 4 oracle: the reference outputs ----------------------------------------------------------------------
  REFBUILD="$RUNDIR/.reference"
  ev_rm_rf "$REFBUILD"
  mkdir -p "$REFBUILD"
  ev_log "reference (after the agent): oracle.R reference ${VARIANT:-} into $REFBUILD"
  if ! ( cd "$SCEN" && ev_with_timeout "${EVAL_STAGE_TIMEOUT:-1800}" "${EVAL_RSCRIPT:-Rscript}" oracle.R reference "$REFBUILD" ${VARIANT_ARGS[@]+"${VARIANT_ARGS[@]}"} ) > "$RUNDIR/reference.log" 2>&1; then
    ev_rm_rf "$REFBUILD"
    harness_fail "the reference outputs could not be made (see reference.log): $(tail -n 2 "$RUNDIR/reference.log" | tr '\n' ' ')"
  fi

  # ---- 5 grade ----------------------------------------------------------------------------------------------
  ev_log "grade: $GRADER"
  ( cd "$(ev_graders_dir)" && ev_with_timeout "${EVAL_GRADE_TIMEOUT:-1800}" "${EVAL_RSCRIPT:-Rscript}" "$GRADER" "$RUNDIR" "$REFBUILD" ${VARIANT_ARGS[@]+"${VARIANT_ARGS[@]}"} ) > "$RUNDIR/grade.json" 2> "$RUNDIR/grade.err"
  GRADE_RC=$?
  ev_log "grader exit status: $GRADE_RC"
  # A grader exits with status 0 whatever its verdict. Any other status (an error of the harness, which leaves no verdict, or the time
  # limit) is not an outcome of the agent: the run ends as harness_error.
  if [ "$GRADE_RC" != "0" ]; then
    ev_rm_rf "$REFBUILD"
    harness_fail "the grader ended with status $GRADE_RC (see grade.err): $(tail -n 3 "$RUNDIR/grade.err" | tr '\n' ' ')"
  fi

  # provenance: the md5 sums of the deliverables against the reference of this run and the deliverables of the other runs of this
  # results folder and of the folders of other batches (EVAL_PROVENANCE_DIRS, colon separated); a match is a violation
  if ev_tools provenance "$RUNDIR" --ref "$REFBUILD" --others "$OUT${EVAL_PROVENANCE_DIRS:+:$EVAL_PROVENANCE_DIRS}" --scenario "$ID" --agent "$AGENT" > "$RUNDIR/provenance.log" 2>&1; then
    ev_log "$(head -n 1 "$RUNDIR/provenance.log")"
  else
    harness_fail "the comparison of the deliverables failed: $(tail -n 3 "$RUNDIR/provenance.log" | tr '\n' ' ')"
  fi

  # integrity of the transcript: the grammar of the stream of Claude Code, and the stream recorded by the reader outside the sandbox
  if ev_tools integrity "$RUNDIR" --agent "$AGENT" --status "$STATUS" > "$RUNDIR/integrity.log" 2>&1; then
    ev_log "$(head -n 1 "$RUNDIR/integrity.log")"
  else
    harness_fail "the check of the transcript failed to run: $(tail -n 3 "$RUNDIR/integrity.log" | tr '\n' ' ')"
  fi

  # the reference leaves the run folder: it is kept only on request, in a folder of its own
  if [ "${EVAL_KEEP_REFERENCE:-0}" = "1" ]; then
    mkdir -p "$OUT/_reference"
    if [ ! -f "$OUT/_reference/$REFNAME/.complete" ]; then
      ev_rm_rf "$OUT/_reference/$REFNAME"
      mv "$REFBUILD" "$OUT/_reference/$REFNAME" && : > "$OUT/_reference/$REFNAME/.complete"
    fi
  fi
  ev_rm_rf "$REFBUILD"

  # ---- 6 record ---------------------------------------------------------------------------------------------
  finalize_args
  ev_tools finalize "$RUNDIR" "${FIN[@]}" --inputs-unchanged "$INPUTS_UNCHANGED"
  OUTCOME="$(ev_json_str "$RUNDIR/result.json" outcome)"
  ev_log "outcome: $OUTCOME"
  if [ "$OUTCOME" = "harness_error" ]; then exit 1; fi
  exit 0
}

case "$PHASE" in
  agent) agent_phase; echo "$NAME agent phase done (graded later)"; exit 0 ;;
  grade) grade_phase ;;
  all)
    if [ "$RESUME" = "0" ]; then agent_phase; fi
    grade_phase
    ;;
esac
