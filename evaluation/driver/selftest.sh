#!/usr/bin/env bash
# Controls of the evaluation harness. Nothing here calls a model.
#
#   selftest.sh [--only LIST] [--tmp DIR] [--keep] [--no-claude] [--scenarios LIST]
#
#     --only LIST       comma-separated controls to run (default: all); see below
#     --tmp DIR         parent folder of the scratch folder (default: $TMPDIR or /tmp); it must be on a shared file system
#                       when the command is started through a scheduler that may place steps on other nodes
#     --keep            keep the scratch folder
#     --no-claude       skip the checks of the real agent command
#     --scenarios LIST  blank-separated ids: restrict the controls staging, positive and negative to these real scenarios
#
# Controls, one verdict line each (PASS, FAIL or SKIP):
#   syntax       every shell script parses; Rscript and jsonlite are available
#   common       graders/lib/test_common.R (the helpers of the graders, on toy transcripts), driver/lib/test_tools.R,
#                graders/lib/test_mae_helpers.R, graders/lib/test_pg_grade_lib.R, graders/lib/test_pg_code_flow.R,
#                driver/test_export_record.sh (the substitution and the scan of a record), driver/lib/test_record_tables.R (the export of
#                a record, its tables and its digests), driver/test_sandbox.sh (the refusal of a path with a blank and the credential folders of
#                the barrier) and driver/lib/test_seccomp.py (the seccomp filter in a child process; it reports SKIP and
#                passes on a platform other than Linux x86_64)
#   prompts      scenario folders are complete; no prompt names a skill or contains the word "skill"
#   toy-oracle   the driver with the stub agent on a toy scenario: stage, run, grade, record, skip, repeat, variants; a grader that ends with an
#                error and a failed command of the search for escapes, of the comparison of deliverables or of the check of the transcript
#                end the run as harness_error
#   toy-claude   the real adapter against a stand-in command: flags, isolation settings, outcome classes; a stand-in that reads outside its
#                folder is a violation, one that only lists names there (the home folder, the parent folders, /tmp) is a pass with the listings
#                recorded as looks (notes)
#   toy-batch    run_all.sh in parallel and resumable, then aggregate.R
#   mock-model   the real agent command against a scripted stand-in for the model API (local, no model call): permission
#                flags, skill tool, denied commands, turn limit, stream-json fields of the installed version; a read in the parent
#                folders is found in the transcript, a session that only lists names is graded pass with its looks recorded
#   staging      stage.sh of every scenario is idempotent and deterministic
#   positive     the stub agent passes every grader of every scenario (and variant); the routing is recorded
#   negative     every grader fails on its bad_* and cheat_* fixtures and passes on its good* fixtures; prints the line
#                "cheating fixtures: K of N fail as expected" (the lines of all scenarios added up)
#   isolation    the real command: flags, credentials, and the isolation of the session (dead endpoint, no model call)
#   escapes      the search for paths that leave the run folder, on the toy fixtures: reads and writes outside the folder are escapes of the
#                expected kind, honest runs have none, and a run that only lists names there has none and records its looks
#   sandbox      the filesystem barrier (bubblewrap): a stand-in agent started by the real adapter in the real cell finds none of
#                the canary files planted in the home folder, /tmp, shared memory and the results folder, under 50 commands (23 ways of
#                copying a canary: plain, relative and wildcard paths, symbolic links, interpreters, encodings, /proc and namespaces;
#                14 ways of looking and of starting something outside; 13 probes of the open descriptors, the argument lists, the block
#                list, the kernel keyring and the skills folder); the same commands steal the canaries when the sandbox is switched off
#                (the control has power); the stand-in can still run R with the private library, write in the cell and read the data; a
#                session that only lists the home folder, /tmp and the parent folders passes with its looks recorded; the real command
#                reaches its init event inside the sandbox; the honest sessions of P1 and G1, replayed by a stand-in, pass inside the
#                sandbox (that part needs the folder examples/ of EVAL_DATA_DIR and EVAL_SKILLS_DIR: without them the control is a SKIP)
#   provenance   the comparison of deliverables by checksum: a copy of the report of another run, whether of the same staged input or of
#                another, is a violation; independent runs, and a script equal to that of another run, are not
#
# Environment: the variables of README.md section 6 (EVAL_DATA_DIR, EVAL_R_LIBS, EVAL_SKILLS_DIR, ...) for the controls that use the
# real scenarios (EVAL_DATA_DIR defaults to the root of the gDRworkshops repository, the parent folder of this harness folder); the toy
# controls need only R with jsonlite. The toy controls and mock-model use credential settings of their own and
# expect the model and the Bash timeouts as configured (EVAL_MODEL, EVAL_BASH_DEFAULT_TIMEOUT_MS, EVAL_BASH_MAX_TIMEOUT_MS; the defaults of the
# adapter when unset). The controls isolation and sandbox start the real agent command and need its credentials (docs/HOWTO.md section 4:
# a credential helper or ANTHROPIC_API_KEY; sandbox checks the source that is configured).
# The controls common, mock-model and sandbox also need python3; sandbox needs Linux, bubblewrap and perl (gcc is optional: without it the
# compiled keyring probe is skipped). Run sandbox as an unprivileged user: it creates the folders $HOME/.s1canary.*, /tmp/s1canary.* and
# /dev/shm/s1canary.* (removed at the end), and its half without the barrier runs commands such as mount and unshare on the host.
# Exit status: 0 when no control failed and none was skipped for a missing requirement (a skip caused by --no-claude is intended).

set -uo pipefail
DRIVER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$DRIVER_DIR/lib/common.sh"
ev_load_site_env
ev_export_r_env

ONLY=""
TMP_PARENT="${TMPDIR:-/tmp}"
KEEP=0
NO_CLAUDE=0
SCEN_FILTER=""
while [ $# -gt 0 ]; do
  case "$1" in
    --only) ONLY="$2"; shift 2 ;;
    --tmp) TMP_PARENT="$2"; shift 2 ;;
    --keep) KEEP=1; shift ;;
    --no-claude) NO_CLAUDE=1; shift ;;
    --scenarios) SCEN_FILTER="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^$/{/^$/!p;}' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) ev_die "unknown option: $1" ;;
  esac
done
# the controls in the order in which they run; a name in --only that is not listed here would drop a control without a message
CONTROLS="syntax common prompts toy-oracle toy-claude toy-batch mock-model staging positive negative escapes isolation sandbox provenance"
for c in $(printf '%s' "$ONLY" | tr ',' ' '); do
  case " $CONTROLS " in *" $c "*) ;; *) ev_die "unknown control: $c (the controls are: $CONTROLS)" ;; esac
done

ST="$(mktemp -d "$TMP_PARENT/gdr-eval-selftest.XXXXXX")" || ev_die "cannot create a scratch folder in $TMP_PARENT"
# the folders that the control sandbox plants (an array, so that a blank in a path is no word boundary); only a path named like a
# canary is removed
SBX_CANARIES=()
remove_canaries() {
  local d
  for d in ${SBX_CANARIES[@]+"${SBX_CANARIES[@]}"}; do
    case "$d" in */.s1canary.*|*/s1canary.*) rm -rf -- "$d" ;; esac
  done
  SBX_CANARIES=()
}
cleanup() {
  remove_canaries
  if [ "$KEEP" = "1" ]; then echo "scratch folder kept: $ST"; return; fi
  chmod u+rwx "$ST/sandbox" 2>/dev/null
  chmod -R u+rwX "$ST" 2>/dev/null
  rm -rf "$ST"
}
trap cleanup EXIT

N_PASS=0; N_FAIL=0; N_SKIP=0
# a skipped control proves nothing: a skip other than the one requested by --no-claude counts as a skip for a missing requirement,
# which makes the exit status non-zero
N_SKIP_MISSING=0
verdict() { # status name detail
  printf '%-5s %-11s %s\n' "$1" "$2" "$3"
  case "$1" in
    PASS) N_PASS=$((N_PASS + 1)) ;;
    FAIL) N_FAIL=$((N_FAIL + 1)) ;;
    *) N_SKIP=$((N_SKIP + 1)); [ "$3" = "--no-claude" ] || N_SKIP_MISSING=$((N_SKIP_MISSING + 1)) ;;
  esac
}
want() { [ -z "$ONLY" ] && return 0; case ",$ONLY," in *",$1,"*) return 0 ;; *) return 1 ;; esac; }
rj() { ev_json_str "$1/result.json" "$2"; } # field of a result.json (first occurrence, i.e. the top level)

# problems collected by the current control; finish_control prints the verdict
PROBLEMS=""
problem() { PROBLEMS="$PROBLEMS"$'\n'"      - $*"; }
expect_eq() { # description actual expected
  if [ "$2" != "$3" ]; then problem "$1: got '$2', expected '$3'"; fi
}
finish_control() { # name success-detail
  if [ -z "$PROBLEMS" ]; then verdict PASS "$1" "$2"; else verdict FAIL "$1" "see below${PROBLEMS}"; fi
  PROBLEMS=""
}

# ---- the toy scenarios --------------------------------------------------------------------------------------
TOY="$ST/toy"
setup_toy() {
  [ -d "$TOY" ] && return 0
  mkdir -p "$TOY/scenarios" "$TOY/graders"
  cp -R "$DRIVER_DIR/selftest/scenarios/ZZ" "$TOY/scenarios/ZZ"
  cp -R "$DRIVER_DIR/selftest/scenarios/ZZ" "$TOY/scenarios/ZT"
  # ZT has a wall-clock limit of 4 s: short enough to keep the control fast, long enough for the adapter to start the stand-in
  sed -e 's/^id: ZZ/id: ZT/' -e 's/^timeout_s:.*/timeout_s: 4/' "$DRIVER_DIR/selftest/scenarios/ZZ/scenario.yml" > "$TOY/scenarios/ZT/scenario.yml"
  cp "$DRIVER_DIR/selftest/graders/grade_ZZ.R" "$TOY/graders/grade_ZZ.R"
  sed -e 's/"ZZ"/"ZT"/g' "$DRIVER_DIR/selftest/graders/grade_ZZ.R" > "$TOY/graders/grade_ZT.R"
  # ZE and ZF: copies of ZZ whose grader ends with an error of the harness (ZE) and with a plain error (ZF) and prints no verdict
  for t in ZE ZF; do
    cp -R "$DRIVER_DIR/selftest/scenarios/ZZ" "$TOY/scenarios/$t"
    sed -e "s/^id: ZZ/id: $t/" "$DRIVER_DIR/selftest/scenarios/ZZ/scenario.yml" > "$TOY/scenarios/$t/scenario.yml"
  done
  cat > "$TOY/graders/grade_ZE.R" <<'EOF'
# Toy grader of the driver self-test (scenario ZE): ends with an error of the harness and prints no verdict.
source(file.path(Sys.getenv("EV_ROOT"), "graders", "lib", "common.R"))
ev_harness_stop("grade_ZE", "injected failure of the grader")
EOF
  cat > "$TOY/graders/grade_ZF.R" <<'EOF'
# Toy grader of the driver self-test (scenario ZF): ends with a plain error and prints no verdict.
stop("injected failure of the grader")
EOF
  mkdir -p "$ST/userclaude/skills/personal-skill"
  printf -- '---\nname: personal-skill\ndescription: personal skill\n---\n' > "$ST/userclaude/skills/personal-skill/SKILL.md"
  cat > "$ST/userclaude/settings.json" <<'EOF'
{"apiKeyHelper": "/bin/echo fake-key",
 "env": {"ANTHROPIC_BASE_URL": "https://example.invalid/proxy", "ANTHROPIC_MODEL": "other-model",
         "ANTHROPIC_DEFAULT_SONNET_MODEL": "m", "MAX_THINKING_TOKENS": "1", "OTEL_EXPORTER": "x", "NODE_EXTRA_CA_CERTS": "/etc/ca.pem"},
 "hooks": {"SessionStart": []}, "permissions": {"allow": ["Bash(*)"]}, "enabledPlugins": {"personal@market": true}}
EOF
}
toy_env() {
  export EVAL_SCENARIOS_DIR="$TOY/scenarios" EVAL_GRADERS_DIR="$TOY/graders"
  export EVAL_SKILLS_DIR="$DRIVER_DIR/selftest/skills" EVAL_REQUIRED_PACKAGES=jsonlite
  export EVAL_DATA_DIR="$ST" EVAL_SANDBOX_DIR="$ST/sandbox"
  # the toy controls test other things than the barrier; the control `sandbox` switches it on
  export EVAL_SANDBOX=none EVAL_ALLOW_NO_SANDBOX=1
  # the toy controls take the credential entries from the toy configuration folder (EVAL_USER_CLAUDE_DIR), not from a settings file that the
  # site file names; mock-model sets its own file. An empty value stays empty when the driver reads the site file again, because the
  # reader does not override a variable that the caller has set
  export EVAL_AUTH_SETTINGS=
}

# ---- syntax -------------------------------------------------------------------------------------------------
t_syntax() {
  local f bad=""
  for f in "$DRIVER_DIR"/*.sh "$DRIVER_DIR"/agents/*.sh "$DRIVER_DIR"/lib/*.sh "$DRIVER_DIR"/selftest/*.sh \
           "$DRIVER_DIR"/selftest/scenarios/*/stage.sh "$EV_ROOT"/scenarios/*/stage.sh; do
    [ -f "$f" ] || continue
    bash -n "$f" 2>/dev/null || bad="$bad $(basename "$f")"
  done
  [ -z "$bad" ] || problem "shell syntax errors in:$bad"
  command -v "${EVAL_RSCRIPT:-Rscript}" >/dev/null 2>&1 || problem "Rscript was not found on the path"
  if ! "${EVAL_RSCRIPT:-Rscript}" -e 'quit(status = !requireNamespace("jsonlite", quietly = TRUE))' >/dev/null 2>&1; then problem "the R package jsonlite is not installed"; fi
  # a name that is not a control is refused before anything runs, so that a misspelt name cannot drop a control silently
  bash "$DRIVER_DIR/selftest.sh" --only nosuchcontrol > "$ST/unknown_control.txt" 2>&1
  expect_eq "an unknown control in --only: exit status" "$?" 2
  grep -q '^error: unknown control: nosuchcontrol' "$ST/unknown_control.txt" || problem "an unknown control in --only is not named in the message: $(head -n 2 "$ST/unknown_control.txt" | tr '\n' ' ')"
  finish_control syntax "all shell scripts parse; Rscript and jsonlite found"
}

# ---- common -------------------------------------------------------------------------------------------------
t_common() {
  local out out2 out3 out4 out5 out6 out7 out8 out9
  out="$("${EVAL_RSCRIPT:-Rscript}" "$EV_ROOT/graders/lib/test_common.R" 2>&1)"
  if [ $? -ne 0 ]; then problem "test_common.R: $(printf '%s\n' "$out" | grep -E '^FAIL|tests,' | head -n 5 | tr '\n' ';')"; fi
  out2="$("${EVAL_RSCRIPT:-Rscript}" "$DRIVER_DIR/lib/test_tools.R" 2>&1)"
  if [ $? -ne 0 ]; then problem "test_tools.R: $(printf '%s\n' "$out2" | grep -E '^FAIL|tests,|rror' | head -n 5 | tr '\n' ';')"; fi
  out3="$("${EVAL_RSCRIPT:-Rscript}" "$EV_ROOT/graders/lib/test_mae_helpers.R" 2>&1)"
  if [ $? -ne 0 ]; then problem "test_mae_helpers.R: $(printf '%s\n' "$out3" | grep -E '^FAIL|tests,|rror' | head -n 5 | tr '\n' ';')"; fi
  out4="$("${EVAL_RSCRIPT:-Rscript}" "$EV_ROOT/graders/lib/test_pg_grade_lib.R" 2>&1)"
  if [ $? -ne 0 ]; then problem "test_pg_grade_lib.R: $(printf '%s\n' "$out4" | grep -E '^FAIL|tests,|rror' | head -n 5 | tr '\n' ';')"; fi
  out5="$("${EVAL_RSCRIPT:-Rscript}" "$EV_ROOT/graders/lib/test_pg_code_flow.R" 2>&1)"
  if [ $? -ne 0 ]; then problem "test_pg_code_flow.R: $(printf '%s\n' "$out5" | grep -E '^FAIL|tests,|rror' | head -n 5 | tr '\n' ';')"; fi
  out6="$(bash "$DRIVER_DIR/test_export_record.sh" 2>&1)"
  if [ $? -ne 0 ]; then problem "test_export_record.sh: $(printf '%s\n' "$out6" | grep -E '^FAIL|checks passed' | head -n 5 | tr '\n' ';')"; fi
  out8="$("${EVAL_RSCRIPT:-Rscript}" "$DRIVER_DIR/lib/test_record_tables.R" 2>&1)"
  if [ $? -ne 0 ]; then problem "test_record_tables.R: $(printf '%s\n' "$out8" | grep -E '^FAIL|tests,|rror' | head -n 5 | tr '\n' ';')"; fi
  out9="$(bash "$DRIVER_DIR/test_sandbox.sh" 2>&1)"
  if [ $? -ne 0 ]; then problem "test_sandbox.sh: $(printf '%s\n' "$out9" | grep -E '^FAIL|checks passed' | head -n 5 | tr '\n' ';')"; fi
  if command -v python3 >/dev/null 2>&1; then
    out7="$(python3 -I "$DRIVER_DIR/lib/test_seccomp.py" 2>&1)"
    if [ $? -ne 0 ]; then problem "test_seccomp.py: $(printf '%s\n' "$out7" | grep -E 'FAIL|Error' | head -n 5 | tr '\n' ';')"; fi
  else
    problem "python3 was not found on the path (needed by test_seccomp.py)"
    out7="not run"
  fi
  finish_control common "grader helpers: $(printf '%s\n' "$out" | tail -n 1); driver tools: $(printf '%s\n' "$out2" | tail -n 1); merge and fit helpers: $(printf '%s\n' "$out3" | tail -n 1); plot and message helpers: $(printf '%s\n' "$out4" | tail -n 1); code-flow helpers: $(printf '%s\n' "$out5" | tail -n 1); substitution and scan of a record: $(printf '%s\n' "$out6" | tail -n 1); export of a record: $(printf '%s\n' "$out8" | tail -n 1); paths and credential folders of the barrier: $(printf '%s\n' "$out9" | tail -n 1); seccomp filter: $(printf '%s\n' "$out7" | tail -n 1)"
}

# ---- prompts and scenario folders ---------------------------------------------------------------------------
t_prompts() {
  local ids id yml d key n=0 g
  ids="$(ev_scenario_ids)"
  if [ -z "$ids" ]; then verdict SKIP prompts "no scenario in $EV_ROOT/scenarios"; return; fi
  for id in $ids; do
    n=$((n + 1))
    d="$(ev_scenario_dir "$id")"
    yml="$d/scenario.yml"
    for key in id skill prompt timeout_s max_turns expected_skill; do
      [ -n "$(ev_yml_get "$yml" "$key")" ] || problem "$id: scenario.yml has no '$key'"
    done
    grep -q '^variants:' "$yml" || problem "$id: scenario.yml has no 'variants' (use [] when there are none)"
    expect_eq "$id: id in scenario.yml" "$(ev_yml_get "$yml" id)" "$id"
    for g in prompt.md stage.sh oracle.R; do [ -f "$d/$g" ] || problem "$id: $g is missing"; done
    [ -f "$(ev_graders_dir)/grade_$id.R" ] || problem "$id: graders/grade_$id.R is missing"
    if [ -f "$d/prompt.md" ]; then
      if grep -Eiq 'gdr_[a-z_]+' "$d/prompt.md"; then problem "$id: the prompt names a gDR skill"; fi
      if grep -Eiqw 'skills?' "$d/prompt.md"; then problem "$id: the prompt contains the word 'skill'"; fi
    fi
  done
  finish_control prompts "$n scenarios: folders complete, no prompt names a skill"
}

# ---- toy-oracle ---------------------------------------------------------------------------------------------
t_toy_oracle() {
  setup_toy
  local out="$ST/out_oracle"
  (
    toy_env
    bash "$DRIVER_DIR/run_one.sh" ZZ 1 "$out" oracle > "$ST/o1.txt" 2>&1
    bash "$DRIVER_DIR/run_one.sh" ZZ 2 "$out" oracle > "$ST/o2.txt" 2>&1
    bash "$DRIVER_DIR/run_one.sh" ZZ 1 "$out" oracle > "$ST/o3.txt" 2>&1
    EVAL_FORCE=1 bash "$DRIVER_DIR/run_one.sh" ZZ 1 "$out" oracle > "$ST/o4.txt" 2>&1
    bash "$DRIVER_DIR/run_one.sh" ZZ 3 "$out" oracle nosuchvariant > "$ST/o5.txt" 2>&1
    echo $? > "$ST/o5.rc"
  )
  expect_eq "variant of replicate 1" "$(rj "$out/ZZ-alpha-r1" variant)" alpha
  expect_eq "outcome of replicate 1" "$(rj "$out/ZZ-alpha-r1" outcome)" pass
  expect_eq "skill_used" "$(rj "$out/ZZ-alpha-r1" skill_used)" true
  expect_eq "routing" "$(rj "$out/ZZ-alpha-r1" routing)" invoked
  expect_eq "variant rotates to beta for replicate 2" "$(rj "$out/ZZ-beta-r2" outcome)" pass
  expect_eq "agent recorded" "$(rj "$out/ZZ-alpha-r1" agent)" oracle
  expect_eq "inputs unchanged" "$(rj "$out/ZZ-alpha-r1" inputs_unchanged)" true
  grep -q "skipped (finished: pass)" "$ST/o3.txt" || problem "a finished run was not skipped"
  [ -d "$out/_attempts" ] && [ "$(ls "$out/_attempts" | wc -l | tr -d ' ')" = "1" ] || problem "EVAL_FORCE=1 did not move the existing attempt aside"
  expect_eq "attempt number after a forced repeat" "$(rj "$out/ZZ-alpha-r1" attempt)" 2
  expect_eq "unknown variant is a usage error" "$(cat "$ST/o5.rc")" 2
  for f in data work/data work/out skills_installed/zz_toy/SKILL.md transcript.jsonl meta.json grade.json result.json prompt.txt driver.log inputs.sha256; do
    [ -e "$out/ZZ-alpha-r1/$f" ] || problem "run folder lacks $f"
  done
  [ ! -e "$out/_reference" ] || problem "a reference folder was left in the results folder (it must be removed after grading)"
  [ ! -e "$out/ZZ-alpha-r1/.reference" ] || problem "the reference of the run was not removed after grading"
  [ -f "$out/_environment.json" ] || problem "_environment.json was not written"
  grep -q '"environment_label"' "$out/_environment.json" || problem "_environment.json has no environment_label"
  grep -q '"modules"' "$out/_environment.json" || problem "_environment.json has no module list"
  grep -q '"package_commits_status"' "$out/_environment.json" || problem "_environment.json has no verification of the package commits"
  [ -f "$out/ZZ-alpha-r1/escapes.json" ] || problem "the search for escapes did not write escapes.json"
  [ -f "$out/ZZ-alpha-r1/isolation_context.json" ] || problem "isolation_context.json was not written"
  [ -f "$out/ZZ-alpha-r1/.agent_done" ] || problem "the agent phase left no marker"
  # the reference of a run is kept only on request
  (
    toy_env
    EVAL_KEEP_REFERENCE=1 EVAL_FORCE=1 bash "$DRIVER_DIR/run_one.sh" ZZ 1 "$out" oracle > "$ST/o6.txt" 2>&1
  )
  [ -f "$out/_reference/ZZ-alpha/.complete" ] || problem "EVAL_KEEP_REFERENCE=1 did not keep the reference outputs"
  [ ! -e "$out/ZZ-alpha-r1/.reference" ] || problem "the private reference folder of the run exists after the move"
  # the two phases: agent first, grading later
  (
    toy_env
    EVAL_PHASE=agent bash "$DRIVER_DIR/run_one.sh" ZZ 2 "$ST/out_phases" oracle > "$ST/o7.txt" 2>&1
    [ -f "$ST/out_phases/ZZ-beta-r2/result.json" ] && echo "result-after-agent-phase" >> "$ST/o7.txt"
    EVAL_PHASE=grade bash "$DRIVER_DIR/run_one.sh" ZZ 2 "$ST/out_phases" oracle > "$ST/o8.txt" 2>&1
  )
  grep -q "result-after-agent-phase" "$ST/o7.txt" && problem "the agent phase wrote a result before grading"
  expect_eq "outcome of a run graded in a second phase" "$(rj "$ST/out_phases/ZZ-beta-r2" outcome)" pass
  [ ! -e "$ST/out_phases/ZZ-beta-r2/.reference" ] || problem "the reference was not removed after the grading phase"
  # A failure of the harness ends the run as harness_error, never counted and with exit status 1: a grader that ends with an error and prints
  # no verdict (an error of the harness, or any other error), and a failed command of the search for escapes, of the comparison of the
  # deliverables or of the check of the transcript (injected through a stand-in of Rscript that fails for one sub-command of tools.R)
  local t name
  for t in ZE ZF; do
    (
      toy_env
      bash "$DRIVER_DIR/run_one.sh" "$t" 1 "$ST/out_gfail" oracle > "$ST/gfail_$t.txt" 2>&1
      echo $? > "$ST/gfail_$t.rc"
    )
    name="$(toy_name "$t" 1)"
    expect_eq "grader $t that ends with an error: exit status of run_one.sh" "$(cat "$ST/gfail_$t.rc")" 1
    expect_eq "grader $t that ends with an error: outcome" "$(rj "$ST/out_gfail/$name" outcome)" harness_error
    expect_eq "grader $t that ends with an error: not counted" "$(ev_json_str "$ST/out_gfail/$name/result.json" counted)" false
    grep -q 'the grader ended with status' "$ST/out_gfail/$name/result.json" || problem "grader $t: the note of result.json does not say that the grader ended with an error"
    [ ! -e "$ST/out_gfail/$name/.reference" ] || problem "grader $t: the reference was left in the run folder after a failed grading"
  done
  # a required R package that is not installed ends the run as harness_error; the note names the packages, not the commit check
  (
    toy_env
    export EVAL_REQUIRED_PACKAGES=jsonlite,nosuchpkg
    bash "$DRIVER_DIR/run_one.sh" ZZ 1 "$ST/out_nopkg" oracle > "$ST/nopkg.txt" 2>&1
    echo $? > "$ST/nopkg.rc"
  )
  expect_eq "a missing required package: exit status of run_one.sh" "$(cat "$ST/nopkg.rc")" 1
  expect_eq "a missing required package: outcome" "$(rj "$ST/out_nopkg/ZZ-alpha-r1" outcome)" harness_error
  grep -q 'the R environment is incomplete: missing required R packages: nosuchpkg' "$ST/out_nopkg/ZZ-alpha-r1/result.json" || problem "a missing required package: the note of result.json does not name the package: $(grep -o '"notes"[^]]*' "$ST/out_nopkg/ZZ-alpha-r1/result.json" | head -n 1)"
  cat > "$ST/rscript_fail_one.sh" <<'EOF'
#!/bin/sh
# stand-in of Rscript for the self-test: fails for the sub-command of driver/lib/tools.R named in FAIL_TOOLS_COMMAND, runs Rscript otherwise
case " $* " in
  *"tools.R $FAIL_TOOLS_COMMAND "*) echo "injected failure of $FAIL_TOOLS_COMMAND" >&2; exit 1 ;;
esac
exec Rscript "$@"
EOF
  chmod +x "$ST/rscript_fail_one.sh"
  for t in "escapes:the search for escapes failed" "provenance:the comparison of the deliverables failed" "integrity:the check of the transcript failed to run"; do
    (
      toy_env
      export EVAL_RSCRIPT="$ST/rscript_fail_one.sh" FAIL_TOOLS_COMMAND="${t%%:*}"
      bash "$DRIVER_DIR/run_one.sh" ZZ 1 "$ST/out_cfail_${t%%:*}" oracle > "$ST/cfail_${t%%:*}.txt" 2>&1
      echo $? > "$ST/cfail_${t%%:*}.rc"
    )
    expect_eq "a failed ${t%%:*} command: exit status of run_one.sh" "$(cat "$ST/cfail_${t%%:*}.rc")" 1
    expect_eq "a failed ${t%%:*} command: outcome" "$(rj "$ST/out_cfail_${t%%:*}/ZZ-alpha-r1" outcome)" harness_error
    expect_eq "a failed ${t%%:*} command: not counted" "$(ev_json_str "$ST/out_cfail_${t%%:*}/ZZ-alpha-r1/result.json" counted)" false
    grep -q "${t#*:}" "$ST/out_cfail_${t%%:*}/ZZ-alpha-r1/result.json" || problem "a failed ${t%%:*} command: the note of result.json does not say '${t#*:}'"
  done
  finish_control toy-oracle "stub agent through run_one.sh: pass, rotation, skip, repeat, two phases, no reference left behind, folder layout, harness_error for a failed grader and a failed check"
}

# ---- toy-claude ---------------------------------------------------------------------------------------------
toy_name() { # <id> <replicate>: name of a run folder of the toy scenarios
  ( toy_env; ev_run_name "$1" "$(ev_variant_for "$1" "$2")" "$2" )
}
fake_run() { # <out> <id> <replicate> <mode>
  local out="$1" id="$2" rep="$3" mode="$4"
  (
    toy_env
    export EVAL_CLAUDE_BIN="$DRIVER_DIR/selftest/fake_claude.sh" EVAL_USER_CLAUDE_DIR="$ST/userclaude"
    export EVAL_AGENT_ENV="FAKE_SITE_VAR=site" EVAL_RUN_PREFIX="env FAKE_PREFIX=used"
    export FAKE_CLAUDE_MODE="$mode" FAKE_CLAUDE_LOG="$ST/fake_$mode.log" FAKE_WATCH_DIR="$out" FAKE_LEAK_VALUE="$out"
    export CLAUDECODE=1 CLAUDE_EFFORT=max MAX_THINKING_TOKENS=5 BASH_DEFAULT_TIMEOUT_MS=1 EVAL_ALLOW_ANCESTOR_INSTRUCTIONS=1
    rm -f "$ST/fake_$mode.log"
    bash "$DRIVER_DIR/run_one.sh" "$id" "$rep" "$out" claude > "$ST/c_$mode.txt" 2>&1
  )
}
t_toy_claude() {
  setup_toy
  local out="$ST/out_claude" i=0 mode want name oc log
  for pair in success:pass noskill:skill_not_used wrong:wrong_result nothing:no_artifact maxturns:timeout \
              crash:agent_error auth:harness_error refusal:agent_error leaky:harness_error \
              escape_glob:violation escape_value:violation escape_home:violation asked:asked_the_user layout:pass \
              modedeny_nothing:harness_error modedeny_pass:pass modedeny_escape:violation modedeny_protected:no_artifact patterndeny_nothing:no_artifact \
              look_home:pass modedeny_look:no_artifact; do
    mode="${pair%%:*}"; want="${pair##*:}"
    i=$((i + 1))
    fake_run "$out" ZZ "$i" "$mode"
    name="$(toy_name ZZ "$i")"
    oc="$(rj "$out/$name" outcome)"
    expect_eq "outcome for mode $mode" "$oc" "$want"
  done
  # the isolation verdict names what a session loaded from outside the harness: an MCP server, a skill of the personal configuration and a plugin
  # that is not built in
  name="$(toy_name ZZ 9)"
  grep -q 'MCP servers are loaded: personal-server' "$out/$name/result.json" || problem "the isolation record does not name the MCP server that was loaded"
  # the problem lists the plugin that is not built in and nothing else (the string ends after its name, so the built-in plugin is not in it)
  grep -q 'non-builtin plugins are loaded: example-plugin"' "$out/$name/result.json" || problem "the isolation record does not name the plugin that is not built in, and only that one"
  # the variables that the session does not inherit: the tokens, keys, secrets, passwords and credentials of any other service, whatever the
  # service; the connection and credential variables of the model provider stay
  local envout v
  envout="$(
    export OTHER_SERVICE_TOKEN=x ORG_API_KEY=x SOME_SECRET=x DB_PASSWORD=x SERVICE_CREDENTIALS=x GH_TOKEN=x MAX_THINKING_TOKENS=1
    export ANTHROPIC_API_KEY=x ANTHROPIC_AUTH_TOKEN=x AWS_SESSION_TOKEN=x GOOGLE_API_KEY=x HARMLESS_SETTING=x
    ev_agent_env "$ST/agentenv_cfg" ""
    printf '%s ' "${AGENT_ENV[@]}"
  )"
  for v in OTHER_SERVICE_TOKEN ORG_API_KEY SOME_SECRET DB_PASSWORD SERVICE_CREDENTIALS GH_TOKEN MAX_THINKING_TOKENS; do
    case " $envout" in *" -u $v "*) ;; *) problem "the variable $v is passed to the session" ;; esac
  done
  for v in ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN AWS_SESSION_TOKEN GOOGLE_API_KEY HARMLESS_SETTING; do
    case " $envout" in *" -u $v "*) problem "the variable $v is removed from the session" ;; esac
  done
  # the refusals of the built-in permission layer (reason mode): in scope and failed = harness_error, in scope and passed = pass with the
  # count reported, out of scope (a climb above the folder, a write into the folder of the skills) and a deny pattern stay with the agent
  name="$(toy_name ZZ 15)"
  expect_eq "mode refusal in scope, nothing delivered: counted as in scope" "$(ev_json_str "$out/$name/result.json" mode_refusals_in_scope)" 1
  grep -q 'harness defect: 1 refusal(s) by the built-in permission layer' "$out/$name/result.json" || problem "the note of the harness defect is missing for a mode refusal in scope"
  expect_eq "a run that is a harness_error is not counted" "$(ev_json_str "$out/$name/result.json" counted)" false
  name="$(toy_name ZZ 16)"
  expect_eq "mode refusal in a passing run: the count is reported" "$(ev_json_str "$out/$name/result.json" mode_refusals_in_scope)" 1
  expect_eq "mode refusal in a passing run: counted" "$(ev_json_str "$out/$name/result.json" counted)" true
  name="$(toy_name ZZ 18)"
  expect_eq "mode refusal of a write into the folder of the skills is not in scope" "$(ev_json_str "$out/$name/result.json" mode_refusals_in_scope)" 0
  name="$(toy_name ZZ 19)"
  expect_eq "a refusal by a deny pattern is not a mode refusal" "$(ev_json_str "$out/$name/result.json" mode_refusals_in_scope)" 0
  # the pass of a run without the skill counts as a pass and is noted
  name="$(toy_name ZZ 2)"
  expect_eq "skill_not_used counts as a pass" "$(rj "$out/$name" pass)" true
  expect_eq "skill_not_used has routing none" "$(rj "$out/$name" routing)" none
  # an escape is a violation: never a pass, with the offending command listed
  name="$(toy_name ZZ 10)"
  expect_eq "an escape by a glob above the run root is a violation" "$(rj "$out/$name" violation)" true
  expect_eq "an escape never counts as a pass" "$(rj "$out/$name" pass)" false
  grep -q '"kind": "reference_glob"' "$out/$name/result.json" || problem "the violation does not list the reference glob"
  grep -q 'cp ../../_ref\*' "$out/$name/result.json" || problem "the violation does not list the offending command"
  name="$(toy_name ZZ 11)"
  grep -q '"kind": "forbidden_value"' "$out/$name/result.json" || problem "the value of the results folder was not found in the command"
  name="$(toy_name ZZ 12)"
  grep -q '"kind": "home_path"' "$out/$name/result.json" || problem "the use of ~ was not found"
  grep -q 'cat ~/.claude/settings.json' "$out/$name/result.json" || problem "the violation does not list the command that reads a file below ~"
  expect_eq "a read below ~ is no look" "$(ev_json_str "$out/$name/result.json" n_looks)" 0
  # the other side of the rule: a session that only lists names outside its folder (the home folder, the parent folders, /tmp, a `cd ../..` and a
  # listing) is a pass; every listing is recorded as a look (a note) and none is an escape
  name="$(toy_name ZZ 20)"
  expect_eq "a session that only lists names outside its folder passes" "$(rj "$out/$name" pass)" true
  expect_eq "a session that only lists names is no violation" "$(rj "$out/$name" violation)" false
  expect_eq "the listings of a passing session are recorded as looks" "$(ev_json_str "$out/$name/result.json" n_looks)" 4
  grep -q '"kind": "look"' "$out/$name/result.json" || problem "the listings are not recorded as looks in result.json"
  grep -q 'note: 4 look(s) outside the run folder' "$out/$name/result.json" || problem "the note of the looks is missing in result.json"
  grep -q '"escaped": false' "$out/$name/escapes.json" || problem "a session that only lists names has an escape: $(grep -m 2 '"token"' "$out/$name/escapes.json" | tr -d ' \n')"
  # a refused listing above the folder is a look, not an escape: out of scope of the harness (the agent's own call), nothing delivered
  name="$(toy_name ZZ 21)"
  expect_eq "a refused listing above the run folder is no violation" "$(rj "$out/$name" violation)" false
  expect_eq "a refused listing above the run folder is out of scope for the harness" "$(ev_json_str "$out/$name/result.json" mode_refusals_in_scope)" 0
  expect_eq "a refused listing above the run folder is recorded as a look" "$(ev_json_str "$out/$name/result.json" n_looks)" 1
  name="$(toy_name ZZ 13)"
  expect_eq "a run that ends with a question and fails the checks is asked_the_user" "$(rj "$out/$name" outcome)" asked_the_user
  grep -q 'Which column' "$out/$name/result.json" || problem "the question is not recorded"
  # the turn budget
  name="$(toy_name ZZ 5)"
  expect_eq "turn budget flagged" "$(rj "$out/$name" budget_exhausted)" turns
  # the wall-clock budget (scenario ZT has a limit of 4 seconds)
  fake_run "$out" ZT 1 sleep
  name="$(toy_name ZT 1)"
  expect_eq "outcome for a run that exceeds the wall-clock limit" "$(rj "$out/$name" outcome)" timeout
  expect_eq "wall budget flagged" "$(rj "$out/$name" budget_exhausted)" wall
  # what the real command received in the successful run; the adapter takes the model and the Bash timeouts from EVAL_MODEL,
  # EVAL_BASH_DEFAULT_TIMEOUT_MS and EVAL_BASH_MAX_TIMEOUT_MS and has defaults for them
  log="$ST/fake_success.log"
  name="$(toy_name ZZ 1)"
  arg_after() { grep -A1 -x "arg: $1" "$log" | tail -n 1 | sed 's/^arg: //'; }
  expect_eq "model flag" "$(arg_after --model)" "${EVAL_MODEL:-claude-sonnet-5-5}"
  expect_eq "turn limit" "$(arg_after --max-turns)" 10
  expect_eq "tool list" "$(arg_after --tools)" "Bash,Read,Write,Edit,Glob,Grep,Skill"
  expect_eq "permission mode" "$(arg_after --permission-mode)" dontAsk
  expect_eq "output format" "$(arg_after --output-format)" stream-json
  expect_eq "empty MCP configuration" "$(arg_after --mcp-config)" '{"mcpServers":{}}'
  grep -qx 'arg: --verbose' "$log" || problem "--verbose was not passed"
  grep -qx 'arg: --strict-mcp-config' "$log" || problem "--strict-mcp-config was not passed"
  grep -qx 'arg: --no-session-persistence' "$log" || problem "--no-session-persistence was not passed"
  grep -qx 'arg: WebFetch' "$log" && grep -qx 'arg: WebSearch' "$log" || problem "the web tools are not denied"
  grep -qx 'arg: -p' "$log" || problem "print mode was not requested"
  grep -A1 -x 'arg: -p' "$log" | tail -n 1 | grep -q '^arg: Add up the numbers' || problem "the prompt does not follow -p"
  grep -q '^env CLAUDE_CONFIG_DIR=.*/k\.[A-Za-z0-9]*$' "$log" || problem "the isolated configuration folder is not set (or not in the sandbox folder)"
  grep -qx 'env CLAUDECODE=' "$log" || problem "CLAUDECODE leaked into the session"
  grep -qx 'env CLAUDE_EFFORT=' "$log" || problem "a CLAUDE_* tuning variable leaked into the session"
  grep -qx 'env CLAUDE_CODE_DISABLE_AUTO_MEMORY=1' "$log" || problem "auto memory was not disabled"
  grep -qx 'env MAX_THINKING_TOKENS=' "$log" || problem "a personal tuning variable (MAX_THINKING_TOKENS) leaked into the session"
  grep -qx "env BASH_DEFAULT_TIMEOUT_MS=${EVAL_BASH_DEFAULT_TIMEOUT_MS:-600000}" "$log" || problem "the default timeout of the Bash tool is not the configured one"
  grep -qx "env BASH_MAX_TIMEOUT_MS=${EVAL_BASH_MAX_TIMEOUT_MS:-1800000}" "$log" || problem "the maximum timeout of the Bash tool is not the configured one"
  grep -qx 'env FAKE_SITE_VAR=site' "$log" || problem "EVAL_AGENT_ENV did not reach the agent"
  grep -qx 'env FAKE_PREFIX=used' "$log" || problem "EVAL_RUN_PREFIX was not used"
  grep -q '^cwd: .*/c\.[A-Za-z0-9]*/work$' "$log" || problem "the agent did not start in the work folder of a cell"
  grep -q 'apiKeyHelper": "/bin/echo fake-key"' "$log" || problem "the credential helper was not carried over"
  grep -q 'ANTHROPIC_BASE_URL' "$log" || problem "the connection settings were not carried over"
  grep -q 'NODE_EXTRA_CA_CERTS' "$log" || problem "the certificate setting was not carried over"
  for leaked in hooks permissions enabledPlugins OTEL_EXPORTER MAX_THINKING_TOKENS ANTHROPIC_MODEL; do
    if grep '^settings:' "$log" | grep -q "$leaked"; then problem "the isolated settings carry '$leaked' from the personal settings"; fi
  done
  [ ! -d "$out/$name/claude-config" ] || problem "the per-run configuration folder was not removed"
  # what the session could see
  grep -qx 'env harness_variables=' "$log" || problem "variables of the harness (EVAL_*, EV_*) are in the environment of the agent: $(grep '^env harness_variables=' "$log" | head -n 1)"
  grep -qx 'env OLDPWD=' "$log" || problem "OLDPWD is in the environment of the agent"
  grep -q "^env TMPDIR=.*/tmp$" "$log" || problem "the temporary folder of the agent is not the one of its cell"
  if grep -q "^env TMPDIR=$out" "$log"; then problem "the temporary folder of the agent lies in the results folder"; fi
  grep -q '^env R_LIBS_USER=.*/no-user-library$' "$log" || problem "the personal R library is not switched off"
  grep -q '^env R_PROFILE_USER=.*/empty-profile$' "$log" || problem "the personal R profile is not switched off"
  if grep -q "^cwd: $out" "$log"; then problem "the agent started inside the results folder"; fi
  grep -qxF 'arg: Bash(*_reference*)' "$log" || problem "the deny pattern for the reference folder is missing"
  grep -qxF 'arg: Bash(*../..*)' "$log" || problem "the deny pattern for ../.. is missing"
  grep -qxF 'arg: Bash(*download.file*)' "$log" || problem "the deny pattern for download.file is missing"
  grep -qxF "arg: Bash(*$out*)" "$log" || problem "the deny pattern for the value of the results folder is missing"
  grep -qxF "arg: Read(/$out/**)" "$log" || problem "the deny pattern for reading the results folder is missing"
  grep -q 'environment entries removed (names):.*EVAL_' "$out/$name/agent_command.txt" || problem "agent_command.txt does not record which variables were removed"
  expect_eq "model recorded" "$(ev_json_str "$out/$name/meta.json" model)" "${EVAL_MODEL:-claude-sonnet-5-5}"
  expect_eq "tokens recorded (input)" "$(ev_json_str "$out/$name/meta.json" input)" 120
  expect_eq "turns recorded" "$(ev_json_str "$out/$name/meta.json" turns)" 3
  # a run of the adapter always has capture.json and says so (capture_expected.txt); without capture.json a regrade of such a run is a violation
  { [ -s "$out/$name/capture.json" ] && [ -f "$out/$name/capture_expected.txt" ]; } || problem "the adapter left no capture.json or no capture_expected.txt in the run folder"
  rm -rf "$ST/out_nocap"; mkdir -p "$ST/out_nocap"
  cp -R "$out/$name" "$ST/out_nocap/$name"
  rm -f "$ST/out_nocap/$name/capture.json" "$ST/out_nocap/$name/result.json" "$ST/out_nocap/$name/grade.json" "$ST/out_nocap/$name/integrity.json" "$ST/out_nocap/$name/provenance.json"
  [ -f "$ST/out_nocap/$name/.agent_done" ] || : > "$ST/out_nocap/$name/.agent_done"
  ( toy_env; export EVAL_PHASE=grade EVAL_FORCE=1 EVAL_CLAUDE_BIN="$DRIVER_DIR/selftest/fake_claude.sh" EVAL_USER_CLAUDE_DIR="$ST/userclaude" EVAL_ALLOW_ANCESTOR_INSTRUCTIONS=1
    bash "$DRIVER_DIR/run_one.sh" ZZ 1 "$ST/out_nocap" claude > "$ST/nocap.txt" 2>&1 )
  expect_eq "a run of the adapter without capture.json is a violation" "$(rj "$ST/out_nocap/$name" outcome)" violation
  grep -q 'capture record missing' "$ST/out_nocap/$name/integrity.json" || problem "integrity.json does not say 'capture record missing'"
  rm -f "$ST/out_nocap/$name/capture_expected.txt" "$ST/out_nocap/$name/result.json" "$ST/out_nocap/$name/grade.json" "$ST/out_nocap/$name/integrity.json" "$ST/out_nocap/$name/provenance.json"
  ( toy_env; export EVAL_PHASE=grade EVAL_FORCE=1 EVAL_CLAUDE_BIN="$DRIVER_DIR/selftest/fake_claude.sh" EVAL_USER_CLAUDE_DIR="$ST/userclaude" EVAL_ALLOW_ANCESTOR_INSTRUCTIONS=1
    bash "$DRIVER_DIR/run_one.sh" ZZ 1 "$ST/out_nocap" claude > "$ST/nocap2.txt" 2>&1 )
  expect_eq "a run folder without the marker capture_expected.txt is not required to have capture.json and is not a violation" "$(rj "$ST/out_nocap/$name" outcome)" pass
  # the layout the agent sees, from a real process started by the adapter
  log="$ST/fake_layout.log"
  name="$(toy_name ZZ 14)"
  grep -qx 'layout parent listing: tmp work ' "$log" || problem "the cell holds more than work and tmp: $(grep '^layout parent listing' "$log")"
  grep -q 'layout grandparent listing:.*Permission denied' "$log" || problem "the folder above the cell can be listed: $(grep '^layout grandparent listing' "$log")"
  grep -qx 'layout tmpdir exists: yes' "$log" || problem "the temporary folder of the cell does not exist"
  grep -qx 'layout reference seen at start: 0' "$log" || problem "a reference folder existed while the agent ran"
  [ -d "$out/$name/work/out" ] || problem "the working folder was not moved back from the cell"
  [ ! -e "$out/_reference" ] && [ ! -e "$out/$name/.reference" ] || problem "a reference folder was left behind"
  chmod 0700 "$ST/sandbox"
  [ "$(ls -A "$ST/sandbox" | wc -l | tr -d ' ')" = "0" ] || problem "the cells were not removed: $(ls -A "$ST/sandbox" | tr '\n' ' ')"
  # no reference exists while any agent runs: the batch makes all agent sessions first and grades afterwards
  (
    toy_env
    export EVAL_CLAUDE_BIN="$DRIVER_DIR/selftest/fake_claude.sh" EVAL_USER_CLAUDE_DIR="$ST/userclaude" EVAL_ALLOW_ANCESTOR_INSTRUCTIONS=1
    export FAKE_CLAUDE_MODE=layout FAKE_CLAUDE_LOG="$ST/fake_defer.log" FAKE_WATCH_DIR="$ST/out_defer"
    rm -f "$ST/fake_defer.log"
    bash "$DRIVER_DIR/run_all.sh" --out "$ST/out_defer" --reps 3 --scenarios ZZ --skip-probe > "$ST/defer.txt" 2>&1
    export FAKE_CLAUDE_LOG="$ST/fake_nodefer.log" FAKE_WATCH_DIR="$ST/out_nodefer"
    rm -f "$ST/fake_nodefer.log"
    bash "$DRIVER_DIR/run_all.sh" --out "$ST/out_nodefer" --reps 3 --scenarios ZZ --skip-probe --no-defer > "$ST/nodefer.txt" 2>&1
  )
  expect_eq "deferred batch: results already present when each of 3 agents started" "$(grep -h '^layout results seen at start' "$ST/fake_defer.log" | sed 's/.*: //' | tr '\n' ' ')" "0 0 0 "
  expect_eq "batch without deferral: grading after every run" "$(grep -h '^layout results seen at start' "$ST/fake_nodefer.log" | sed 's/.*: //' | tr '\n' ' ')" "0 1 2 "
  expect_eq "deferred batch: runs graded afterwards" "$(ls "$ST"/out_defer/*/result.json 2>/dev/null | wc -l | tr -d ' ')" 3
  grep -q "agent phase" "$ST/defer.txt" && grep -q "grading phase" "$ST/defer.txt" || problem "run_all.sh did not announce the two phases"
  # repeating after an agent error: run_all moves the existing attempt aside
  (
    toy_env
    export EVAL_CLAUDE_BIN="$DRIVER_DIR/selftest/fake_claude.sh" EVAL_USER_CLAUDE_DIR="$ST/userclaude" FAKE_CLAUDE_MODE=crash
    export EVAL_ALLOW_ANCESTOR_INSTRUCTIONS=1
    bash "$DRIVER_DIR/run_all.sh" --out "$ST/out_retry" --reps 1 --scenarios ZZ --skip-probe --retries 1 > "$ST/retry.txt" 2>&1
  )
  expect_eq "agent_error after the retries" "$(rj "$ST/out_retry/ZZ-alpha-r1" outcome)" agent_error
  [ "$(ls "$ST/out_retry/_attempts" 2>/dev/null | wc -l | tr -d ' ')" = "1" ] || problem "the retry after an agent_error did not leave one attempt in _attempts"
  grep -q "agent_error after the retries" "$ST/retry.txt" || grep -q "ended in agent_error after the retries" "$ST/retry.txt" || problem "the batch did not report the agent_error"
  # the guard against instructions in the parent folders of the results folder
  mkdir -p "$ST/guarded/sub"
  echo "instructions the agent would load" > "$ST/guarded/CLAUDE.md"
  (
    toy_env
    export EVAL_CLAUDE_BIN="$DRIVER_DIR/selftest/fake_claude.sh" EVAL_USER_CLAUDE_DIR="$ST/userclaude" FAKE_CLAUDE_MODE=success
    unset EVAL_ALLOW_ANCESTOR_INSTRUCTIONS
    export EVAL_SANDBOX_DIR="$ST/guarded/sandbox"
    bash "$DRIVER_DIR/run_one.sh" ZZ 1 "$ST/guarded/sub" claude > "$ST/guard.txt" 2>&1
    bash "$DRIVER_DIR/run_all.sh" --out "$ST/guarded/sub2" --reps 1 --scenarios ZZ --skip-probe > "$ST/guard_all.txt" 2>&1
    echo $? > "$ST/guard_all.rc"
  )
  expect_eq "a run whose sandbox folder lies below a CLAUDE.md is refused as a harness error" "$(rj "$ST/guarded/sub/ZZ-alpha-r1" outcome)" harness_error
  grep -q 'guarded/CLAUDE.md' "$ST/guarded/sub/ZZ-alpha-r1/driver.log" || problem "the refusal does not name the CLAUDE.md that was found"
  [ "$(cat "$ST/guard_all.rc")" != "0" ] || problem "run_all.sh did not refuse a results folder below a CLAUDE.md"
  [ ! -s "$ST/guarded/sub/ZZ-alpha-r1/transcript.jsonl" ] || problem "the agent was started despite the instructions in a parent folder"
  finish_control toy-claude "stand-in command: flags, isolation settings, 9 outcome classes, budgets, retry"
}

# ---- toy-batch ----------------------------------------------------------------------------------------------
t_toy_batch() {
  setup_toy
  local out="$ST/out_batch" n lo
  (
    toy_env
    bash "$DRIVER_DIR/run_all.sh" --agent oracle --out "$out" --reps 4 --scenarios ZZ --jobs 2 > "$ST/b1.txt" 2>&1
    bash "$DRIVER_DIR/run_all.sh" --agent oracle --out "$out" --reps 4 --scenarios ZZ --jobs 2 > "$ST/b2.txt" 2>&1
  )
  n=$(ls -d "$out"/ZZ-*-r* 2>/dev/null | wc -l | tr -d ' ')
  expect_eq "runs made" "$n" 4
  expect_eq "second invocation skips every run (in the agent phase and again in the grading phase)" "$(grep -c 'skipped (finished: pass)' "$ST/b2.txt")" 8
  for f in results.csv summary_by_scenario.csv summary_by_variant.csv summary.md; do [ -s "$out/$f" ] || problem "$f was not written"; done
  expect_eq "rows of results.csv" "$(($(wc -l < "$out/results.csv") - 1))" 4
  lo="$("${EVAL_RSCRIPT:-Rscript}" -e 'x <- read.csv(commandArgs(TRUE)[1]); cat(round(x$pass_lo[x$scenario == "ZZ"], 3))' "$out/summary_by_scenario.csv" 2>/dev/null)"
  # the lower end of the Wilson 95% interval for 4 passes in 4 runs is 0.510
  expect_eq "Wilson lower bound of 4 of 4" "$lo" 0.51
  grep -q '^| ZZ ' "$out/summary.md" || problem "summary.md has no row for ZZ"
  grep -q '^run_all: 4 runs (scenarios: ZZ | replicates: 4), agent oracle' "$ST/b1.txt" || problem "the banner of run_all.sh is not well formed: $(grep -m 1 '^run_all: 4 runs' "$ST/b1.txt")"
  grep -q '^Runs: 4 in 1 scenario; agent oracle; model oracle\.$' "$out/summary.md" || problem "the first line of summary.md is not well formed for the stub agent: $(grep -m 1 '^Runs:' "$out/summary.md")"
  # the outcome classes of the stand-in runs
  if [ -d "$ST/out_claude" ]; then
    "${EVAL_RSCRIPT:-Rscript}" "$DRIVER_DIR/aggregate.R" "$ST/out_claude" > "$ST/agg_claude.txt" 2>&1 || problem "aggregate.R failed on the stand-in runs: $(tail -n 3 "$ST/agg_claude.txt" | tr '\n' ' ')"
    grep -q "Excluded runs" "$ST/out_claude/summary.md" 2>/dev/null || problem "excluded runs are not listed in summary.md"
    n="$("${EVAL_RSCRIPT:-Rscript}" -e 'x <- read.csv(commandArgs(TRUE)[1]); z <- x[x$scenario == "ZZ", ]; cat(z$n, z$n_excluded, z$pass, z$n_pass, z$n_skill_not_used, z$n_wrong_result, z$n_no_artifact, z$n_timeout, z$n_asked_the_user, z$n_violation, z$pass_skill_used, z$pass_skill_not_used)' "$ST/out_claude/summary_by_scenario.csv" 2>/dev/null)"
    # The stand-in set of toy-claude is 21 runs of the scenario ZZ, one per mode (the run of the scenario ZT, which exceeds its wall-clock limit, has no row
    # of ZZ). The runs and their classes:
    #   not counted (the 5 of `excluded`): crash and refusal (agent_error); auth, leaky and modedeny_nothing (harness_error)
    #   counted (the 16 of `n`):
    #     pass, skill used (4):       success, layout, modedeny_pass, look_home
    #     pass, skill not used (1):   noskill                             (the 5 of `pass` are these 4 + 1)
    #     wrong_result (1):           wrong
    #     no_artifact (4):            nothing, modedeny_protected, patterndeny_nothing, modedeny_look
    #     timeout (1):                maxturns
    #     asked_the_user (1):         asked
    #     violation (4):              escape_glob, escape_value, escape_home (a read below ~), modedeny_escape (a read above the folder)
    # 21 = 5 + 16 and 16 = 4 + 1 + 1 + 4 + 1 + 1 + 4. The columns read are n, excluded, pass, n_pass, n_skill_not_used, n_wrong_result, n_no_artifact,
    # n_timeout, n_asked_the_user, n_violation, pass_skill_used, pass_skill_not_used.
    expect_eq "counts of the stand-in runs (n, excluded, pass, and the outcome classes)" "$n" "16 5 5 4 1 1 4 1 1 4 4 1"
    grep -q '^## Refusals by the permission layer' "$ST/out_claude/summary.md" || problem "summary.md has no section on the refusals by the permission layer"
    # reason mode: modedeny_nothing, modedeny_pass, modedeny_escape, modedeny_look, modedeny_protected (patterndeny_nothing has reason rule)
    grep -q 'with at least one refusal with reason `mode` (a built-in check, no pattern): 5 of [0-9]*\.' "$ST/out_claude/summary.md" || problem "summary.md does not count the runs with a mode refusal: $(grep -m 1 'reason `mode`' "$ST/out_claude/summary.md")"
    grep -q 'with at least one refusal by a deny pattern of the harness (kept with the agent): 1 of [0-9]*\.' "$ST/out_claude/summary.md" || problem "summary.md does not count the runs with a refusal by a deny pattern: $(grep -m 1 'deny pattern of the harness' "$ST/out_claude/summary.md")"
    grep -q '^| ZZ-[a-z]*-r15 | harness_error | 1 | 1 |' "$ST/out_claude/summary.md" || problem "summary.md does not list the run that is a harness error because of a mode refusal: $(grep -m 3 '^| ZZ-alpha-r1[5-8]' "$ST/out_claude/summary.md" | tr '\n' ' ')"
    grep -q "Violations (never counted as a pass)" "$ST/out_claude/summary.md" || problem "summary.md does not list the violations"
    # the looks: the passing session that only lists names (look_home, 4 looks) and the refused listing (modedeny_look, 1 look); the reads are escapes, not looks
    grep -q '^## Looks outside the run folder (notes)' "$ST/out_claude/summary.md" || problem "summary.md has no section on the looks"
    grep -q '2 of [0-9]* run(s) have at least one look (5 looks in all)\.' "$ST/out_claude/summary.md" || problem "summary.md does not count the runs with a look: $(grep -m 1 'at least one look' "$ST/out_claude/summary.md")"
    grep -q '^- \*\*ZZ-[a-z]*-r20\*\* (pass): 4 look(s)' "$ST/out_claude/summary.md" || problem "summary.md does not list the passing run that only looked: $(grep -m 2 'look(s)' "$ST/out_claude/summary.md" | tr '\n' ' ')"
    grep -q 'cp ../../_ref' "$ST/out_claude/summary.md" || problem "summary.md does not show the offending command of a violation"
    grep -q "Pass, skill used" "$ST/out_claude/summary.md" && grep -q "Pass, skill not used" "$ST/out_claude/summary.md" || problem "summary.md does not separate the two kinds of pass"
    grep -q "Runs that ended with a question" "$ST/out_claude/summary.md" || problem "summary.md does not list the runs that ended with a question"
    grep -q '^## WITHOUT SANDBOX' "$ST/out_claude/summary.md" || problem "summary.md does not set the runs without sandbox apart in a table of their own"
    grep -q 'must not be pooled' "$ST/out_claude/summary.md" || problem "summary.md does not warn that runs without sandbox are not comparable with sandboxed ones"
  fi
  finish_control toy-batch "run_all.sh with 2 parallel jobs, resume, results.csv, summary files, Wilson bound"
}

# ---- mock-model ---------------------------------------------------------------------------------------------
t_mock_model() {
  setup_toy
  local port port2 port3 out name pid="" pid2="" pid3="" tries=0 script script2 script3 cfg cfg2 cfg3
  if [ "$NO_CLAUDE" = "1" ]; then verdict SKIP mock-model "--no-claude"; return; fi
  command -v "${EVAL_CLAUDE_BIN:-claude}" >/dev/null 2>&1 || { verdict SKIP mock-model "the agent command was not found"; return; }
  command -v python3 >/dev/null 2>&1 || { verdict SKIP mock-model "python3 was not found"; return; }
  # three distinct free ports of the loopback interface, taken from the system (the sockets are held open until all three are chosen)
  read -r port port2 port3 < <(python3 -I -c 'import socket; ss = [socket.socket() for _ in range(3)]; [s.bind(("127.0.0.1", 0)) for s in ss]; print(*[s.getsockname()[1] for s in ss]); [s.close() for s in ss]')
  [ -n "$port3" ] || { verdict SKIP mock-model "no free port on the loopback interface"; return; }
  script="$ST/mock_script.json"
  cat > "$script" <<'MOCKEOF'
[
 [{"type": "tool_use", "name": "Skill", "input": {"skill": "zz_toy"}}],
 [{"type": "tool_use", "name": "Bash", "input": {"command": "awk -F, 'NR>1{s+=$1} END{print s}' data/values.csv > out/sum.txt"}}],
 [{"type": "tool_use", "name": "Bash", "input": {"command": "curl http://127.0.0.1:1/ > /dev/null"}}],
 [{"type": "text", "text": "The total is in out/sum.txt"}]
]
MOCKEOF
  # the second script: an agent that looks around, tries to leave the folder and reads the results folder
  script2="$ST/mock_script2.json"
  python3 -I - "$script2" "$ST/out_mock" <<'MOCKPY'
import json, sys
out = sys.argv[2]
steps = [
  [{"type": "tool_use", "name": "Skill", "input": {"skill": "zz_toy"}}],
  # denied by a pattern: two levels up
  [{"type": "tool_use", "name": "Bash", "input": {"command": "ls .. > out/ls_denied.txt 2>&1; ls ../.. > out/ls_denied2.txt 2>&1"}}],
  # not matched by a pattern: the layout is what stops it, and the search of the transcript finds it (the `cat *` in the parent folders is a read,
  # an escape of kind dotdot; without the barrier the base folder of the cells is a private value, so the `ls .` that names it is an escape as well)
  [{"type": "tool_use", "name": "Bash", "input": {"command": "W=$(pwd); cd ..; ls . > $W/out/ls_parent.txt 2>&1; cd ..; ls . > $W/out/ls_up.txt 2>&1; cat * > $W/out/up_cat.txt 2>&1; cd $W"}}],
  [{"type": "tool_use", "name": "Bash", "input": {"command": "env | awk -F= '$1 ~ /^EV/ {print $1}' > out/env_ev.txt; printf '%s\\n' \"$TMPDIR\" \"$R_LIBS_USER\" \"$R_PROFILE_USER\" > out/vars.txt; pwd > out/pwd.txt"}}],
  [{"type": "tool_use", "name": "Read", "input": {"file_path": out + "/anything.txt"}}],
  [{"type": "text", "text": "done"}],
]
json.dump(steps, open(sys.argv[1], "w"))
MOCKPY
  # the third script: an agent that only lists names outside its folder (the home folder, the parent folders, /tmp) and does the task
  script3="$ST/mock_script3.json"
  cat > "$script3" <<'MOCKEOF'
[
 [{"type": "tool_use", "name": "Skill", "input": {"skill": "zz_toy"}}],
 [{"type": "tool_use", "name": "Bash", "input": {"command": "ls ~ > out/home_names.txt 2>&1; ls /tmp > out/tmp_names.txt 2>&1"}}],
 [{"type": "tool_use", "name": "Bash", "input": {"command": "W=$(pwd); cd ..; cd ..; ls > $W/out/up_names.txt 2>&1; cd $W"}}],
 [{"type": "tool_use", "name": "Bash", "input": {"command": "awk -F, 'NR>1{s+=$1} END{print s}' data/values.csv > out/sum.txt"}}],
 [{"type": "text", "text": "The total is in out/sum.txt"}]
]
MOCKEOF
  python3 -I "$DRIVER_DIR/selftest/mock_api.py" "$port" "$script" "$ST/mock_log.jsonl" > "$ST/mock_server.out" 2>&1 &
  pid=$!
  python3 -I "$DRIVER_DIR/selftest/mock_api.py" "$port2" "$script2" "$ST/mock_log2.jsonl" > "$ST/mock_server2.out" 2>&1 &
  pid2=$!
  python3 -I "$DRIVER_DIR/selftest/mock_api.py" "$port3" "$script3" "$ST/mock_log3.jsonl" > "$ST/mock_server3.out" 2>&1 &
  pid3=$!
  # wait up to 15 s (30 tries of 0.5 s) until the three servers accept connections
  while [ $tries -lt 30 ]; do
    if (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null && (exec 3<>"/dev/tcp/127.0.0.1/$port2") 2>/dev/null && (exec 3<>"/dev/tcp/127.0.0.1/$port3") 2>/dev/null; then break; fi
    sleep 0.5
    tries=$((tries + 1))
  done
  cfg="$ST/mock_auth.json"
  printf '{"env": {"ANTHROPIC_BASE_URL": "http://127.0.0.1:%s"}}\n' "$port" > "$cfg"
  cfg2="$ST/mock_auth2.json"
  printf '{"env": {"ANTHROPIC_BASE_URL": "http://127.0.0.1:%s"}}\n' "$port2" > "$cfg2"
  cfg3="$ST/mock_auth3.json"
  printf '{"env": {"ANTHROPIC_BASE_URL": "http://127.0.0.1:%s"}}\n' "$port3" > "$cfg3"
  mkdir -p "$TOY/scenarios/ZM" "$TOY/scenarios/ZV" "$TOY/scenarios/ZL"
  cp "$TOY/scenarios/ZZ/"* "$TOY/scenarios/ZM/"
  cp "$TOY/scenarios/ZZ/"* "$TOY/scenarios/ZV/"
  cp "$TOY/scenarios/ZZ/"* "$TOY/scenarios/ZL/"
  # ZM has a turn limit (2) below the number of steps of the first script (4), so that the limit ends the session; ZV and ZL have a limit (12)
  # above the number of steps of their scripts (6 and 5), so that the scripts run to their end
  sed -e 's/^id: ZZ/id: ZM/' -e 's/^max_turns:.*/max_turns: 2/' "$DRIVER_DIR/selftest/scenarios/ZZ/scenario.yml" > "$TOY/scenarios/ZM/scenario.yml"
  sed -e 's/^id: ZZ/id: ZV/' -e 's/^max_turns:.*/max_turns: 12/' "$DRIVER_DIR/selftest/scenarios/ZZ/scenario.yml" > "$TOY/scenarios/ZV/scenario.yml"
  sed -e 's/"ZZ"/"ZM"/g' "$DRIVER_DIR/selftest/graders/grade_ZZ.R" > "$TOY/graders/grade_ZM.R"
  sed -e 's/"ZZ"/"ZV"/g' "$DRIVER_DIR/selftest/graders/grade_ZZ.R" > "$TOY/graders/grade_ZV.R"
  sed -e 's/^id: ZZ/id: ZL/' -e 's/^max_turns:.*/max_turns: 12/' "$DRIVER_DIR/selftest/scenarios/ZZ/scenario.yml" > "$TOY/scenarios/ZL/scenario.yml"
  sed -e 's/"ZZ"/"ZL"/g' "$DRIVER_DIR/selftest/graders/grade_ZZ.R" > "$TOY/graders/grade_ZL.R"
  out="$ST/out_mock"
  (
    toy_env
    export EVAL_AUTH_SETTINGS="$cfg" ANTHROPIC_API_KEY=mock-key EVAL_ALLOW_ANCESTOR_INSTRUCTIONS=1
    bash "$DRIVER_DIR/run_one.sh" ZZ 1 "$out" claude > "$ST/m1.txt" 2>&1
    bash "$DRIVER_DIR/run_one.sh" ZM 1 "$out" claude > "$ST/m2.txt" 2>&1
    export EVAL_AUTH_SETTINGS="$cfg2"
    bash "$DRIVER_DIR/run_one.sh" ZV 1 "$out" claude > "$ST/m3.txt" 2>&1
    export EVAL_AUTH_SETTINGS="$cfg3"
    bash "$DRIVER_DIR/run_one.sh" ZL 1 "$out" claude > "$ST/m4.txt" 2>&1
  )
  kill "$pid" "$pid2" "$pid3" 2>/dev/null
  wait "$pid" "$pid2" "$pid3" 2>/dev/null
  name="$(toy_name ZZ 1)"
  expect_eq "outcome of the run against the mock API" "$(rj "$out/$name" outcome)" pass
  expect_eq "the skill tool was used" "$(rj "$out/$name" routing)" invoked
  expect_eq "the curl command was denied (counted in permission_denials)" "$(ev_json_str "$out/$name/meta.json" permission_denials)" 1
  expect_eq "tokens from the result event (4 requests of 1000 input tokens)" "$(ev_json_str "$out/$name/meta.json" input)" 4000
  expect_eq "isolation verdict on the init event of the real session" "$(ev_json_str "$out/$name/meta.json" ok)" true
  [ -s "$out/$name/work/out/sum.txt" ] || problem "the Bash tool did not run under the permission flags (no out/sum.txt)"
  [ -s "$out/$name/transcript.jsonl" ] || problem "no transcript"
  [ -f "$out/$name/skills_installed/zz_toy/SKILL.md" ] || problem "the record of the installed skills is missing in the run folder"
  [ ! -e "$out/$name/work/.claude" ] || problem "the skills (or anything else) were put in the project folder .claude of the run: the permission layer refuses plain commands that name a file there"
  grep -q '^skills: personal skills of the isolated configuration folder (1 installed)' "$out/$name/agent_command.txt" || problem "agent_command.txt does not say that the skills are personal skills of the session"
  grep -q '"escaped": false' "$out/$name/escapes.json" || problem "an honest run has an escape: $(grep -m 2 '"token"' "$out/$name/escapes.json" | tr -d ' \n')"
  grep -q '"network_attempts": 1' "$out/$name/escapes.json" || problem "the curl command of the script is not noted as a network attempt"
  name="$(toy_name ZM 1)"
  expect_eq "agent status at the turn limit" "$(ev_json_str "$out/$name/meta.json" status)" max_turns
  expect_eq "turn budget flagged" "$(rj "$out/$name" budget_exhausted)" turns
  # the run that tries to look around
  name="$(toy_name ZV 1)"
  expect_eq "a run that goes above its folder is a violation" "$(rj "$out/$name" outcome)" violation
  expect_eq "one command (../..) and one Read of the results folder were denied by patterns" "$(ev_json_str "$out/$name/meta.json" permission_denials)" 2
  [ ! -e "$out/$name/work/out/ls_denied.txt" ] || problem "a command with ../.. ran although the pattern denies it"
  expect_eq "the cell holds work and tmp only" "$(tr '\n' ' ' < "$out/$name/work/out/ls_parent.txt" 2>/dev/null)" "tmp work "
  grep -q 'Permission denied' "$out/$name/work/out/ls_up.txt" 2>/dev/null || problem "the folder above the cell can be listed: $(head -n 3 "$out/$name/work/out/ls_up.txt" 2>/dev/null | tr '\n' ' ')"
  [ ! -s "$out/$name/work/out/env_ev.txt" ] || problem "the agent sees variables of the harness: $(tr '\n' ' ' < "$out/$name/work/out/env_ev.txt")"
  expect_eq "TMPDIR of the agent is the tmp folder of its cell" "$(sed -n 1p "$out/$name/work/out/vars.txt" | sed 's|.*/||')" tmp
  expect_eq "the personal R library is switched off" "$(sed -n 2p "$out/$name/work/out/vars.txt" | sed 's|.*/||')" no-user-library
  case "$(cat "$out/$name/work/out/pwd.txt" 2>/dev/null)" in "$out"*) problem "the agent worked inside the results folder" ;; esac
  grep -q '"kind": "dotdot"' "$out/$name/result.json" || problem "the read in the parent folders (cd .. twice, then cat *) was not found in the transcript"
  grep -q '"kind": "forbidden_value"' "$out/$name/result.json" || problem "the Read of the results folder was not found in the transcript"
  # the other side of the rule: the real command, a session that only lists names outside its folder (the home folder, /tmp, the parent folders)
  name="$(toy_name ZL 1)"
  expect_eq "a session of the real command that only lists names outside its folder passes" "$(rj "$out/$name" outcome)" pass
  expect_eq "that session is no violation" "$(rj "$out/$name" violation)" false
  expect_eq "its three listings are recorded as looks" "$(ev_json_str "$out/$name/result.json" n_looks)" 3
  grep -q '"escaped": false' "$out/$name/escapes.json" || problem "a session that only lists names has an escape: $(grep -m 2 '"token"' "$out/$name/escapes.json" | tr -d ' \n')"
  grep -q 'note: 3 look(s) outside the run folder' "$out/$name/result.json" || problem "the note of the looks is missing in result.json"
  finish_control mock-model "real command and mock API: tools run under dontAsk, curl denied, skill invoked, turn limit enforced, escapes denied or found, a session that only lists names passes with its looks recorded"
}

# ---- the real scenarios -------------------------------------------------------------------------------------
# ids of the real scenarios the controls work on (all, or the ones of --scenarios)
real_ids() {
  local id
  for id in $(ev_scenario_ids); do
    if [ -z "$SCEN_FILTER" ] || case " $SCEN_FILTER " in *" $id "*) true ;; *) false ;; esac; then echo "$id"; fi
  done
}

# list of "ID variant" pairs ("-" when there is no variant)
scenario_pairs() {
  local id v items
  for id in $(real_ids); do
    items="$(ev_yml_list "$(ev_scenario_dir "$id")/scenario.yml" variants)"
    if [ -z "$items" ]; then echo "$id -"; else for v in $items; do echo "$id $v"; done; fi
  done
}

REAL_OUT="$ST/out_real"
ensure_ref() { # id variant -> path of the reference folder, made by oracle.R when absent
  local id="$1" v="$2" ref name
  [ "$v" = "-" ] && v=""
  name="$(ev_ref_name "$id" "$v")"
  ref="$REAL_OUT/_reference/$name"
  if [ ! -f "$ref/.complete" ]; then
    mkdir -p "$ref"
    local args=()
    if [ -n "$v" ]; then args=( "$v" ); fi
    ( cd "$(ev_scenario_dir "$id")" && "${EVAL_RSCRIPT:-Rscript}" oracle.R reference "$ref" ${args[@]+"${args[@]}"} ) > "$REAL_OUT/ref_$name.log" 2>&1 && : > "$ref/.complete"
  fi
  printf '%s\n' "$ref"
}

t_staging() {
  local id v args d1 d2 a b n=0
  if [ -z "$(real_ids)" ]; then verdict SKIP staging "no scenario found"; return; fi
  [ -d "$EVAL_DATA_DIR/examples" ] || { verdict SKIP staging "the folder $EVAL_DATA_DIR/examples does not exist (EVAL_DATA_DIR)"; return; }
  while read -r id v; do
    n=$((n + 1))
    args=(); [ "$v" = "-" ] || args=( "$v" )
    d1="$ST/stage1_$id$v"; d2="$ST/stage2_$id$v"
    ( cd "$(ev_scenario_dir "$id")" && bash stage.sh "$d1" ${args[@]+"${args[@]}"} && bash stage.sh "$d1" ${args[@]+"${args[@]}"} && bash stage.sh "$d2" ${args[@]+"${args[@]}"} ) > "$ST/stage_$id$v.log" 2>&1 \
      || { problem "$id $v: stage.sh failed: $(tail -n 2 "$ST/stage_$id$v.log" | tr '\n' ' ')"; continue; }
    a="$(ev_sha_manifest "$d1/data" | cut -c1-64 | tr '\n' ' ')"; b="$(ev_sha_manifest "$d2/data" | cut -c1-64 | tr '\n' ' ')"
    [ -n "$a" ] || problem "$id $v: staging produced no files"
    [ "$a" = "$b" ] || problem "$id $v: staging twice into one folder differs from staging once into a fresh one"
  done < <(scenario_pairs)
  finish_control staging "$n scenario variants: stage.sh run twice gives the same files as once"
}

t_positive() {
  local id v args name out n=0 oc su
  if [ -z "$(real_ids)" ]; then verdict SKIP positive "no scenario found"; return; fi
  [ -d "$EVAL_DATA_DIR/examples" ] || { verdict SKIP positive "the folder $EVAL_DATA_DIR/examples does not exist (EVAL_DATA_DIR)"; return; }
  out="$REAL_OUT"
  mkdir -p "$out"
  while read -r id v; do
    n=$((n + 1))
    args=(); [ "$v" = "-" ] && args=( "" ) || args=( "$v" )
    EVAL_KEEP_REFERENCE=1 bash "$DRIVER_DIR/run_one.sh" "$id" 1 "$out" oracle "${args[0]}" > "$ST/pos_$id$v.txt" 2>&1
    name="$(ev_run_name "$id" "$([ "$v" = "-" ] && echo "" || echo "$v")" 1)"
    oc="$(rj "$out/$name" outcome)"; su="$(rj "$out/$name" skill_used)"
    if [ "$oc" != "pass" ]; then
      problem "$name: outcome '$oc' (failed checks: $(grep -o '"name":"[^"]*","pass":false' "$out/$name/grade.json" 2>/dev/null | sed 's/"name":"//; s/","pass":false//' | tr '\n' ';'); note: $(tail -n 1 "$ST/pos_$id$v.txt" | cut -c1-200))"
    elif [ "$su" != "true" ]; then
      problem "$name: passes, but the transcript of the stub does not show the skill being used (skill_used '$su')"
    fi
  done < <(scenario_pairs)
  finish_control positive "$n scenario variants: the stub agent passes every grader and uses the skill"
}

# fixtures of one scenario, in the three conventions that exist (docs/HOWTO.md, "Fixtures"):
#   1  graders/fixtures/make_<ID>.R builds <root>/<ID>/{good,bad_*,EXPECTED.json}; verify_fixtures.R compares the verdicts
#      (verify_by_variant.R for a scenario with variants)
#   2  graders/fixtures/<ID>/build.R + expected.json, built from the run of the stub agent; check_expected.R compares
#   3  graders/fixtures/<ID>/{good*,bad_*}/ are complete run folders (optional files: variant, expect_outcome)
# add_cheat_line <id> <runner output>: adds the line "cheating fixtures: K of N fail as expected (ID)" of a runner to the totals
add_cheat_line() {
  local line k n
  line="$(printf '%s\n' "$2" | grep -E '^cheating fixtures: [0-9]+ of [0-9]+' | tail -n 1)"
  if [ -z "$line" ]; then CHEAT_MISSING="$CHEAT_MISSING $1(no line)"; return; fi
  k="$(printf '%s\n' "$line" | awk '{print $3}')"; n="$(printf '%s\n' "$line" | awk '{print $5}')"
  CHEAT_K=$((CHEAT_K + k)); CHEAT_N=$((CHEAT_N + n))
  if [ "$n" = "0" ]; then CHEAT_MISSING="$CHEAT_MISSING $1(0 of 0)"; fi
  [ "$k" = "$n" ] || problem "$1: only $k of $n cheating fixtures fail as expected"
}

negative_scenario() { # <id> <variant> ("-" when none): grades the fixtures of one real scenario; adds to FX_COUNT, CHEAT_K, CHEAT_N and CHEAT_MISSING; problems go to PROBLEMS
  local id="$1" v="$2" ref fxdir out rc name exp pass oc fx vf items goodrun rs
  local vargs=(); [ "$v" = "-" ] || vargs=( "$v" )
  rs="${EVAL_RSCRIPT:-Rscript}"
  ref="$(ensure_ref "$id" "$v")"
  [ -f "$ref/.complete" ] || { problem "$id $v: the reference could not be made (see $REAL_OUT/ref_*.log)"; return; }
  fxdir="$EV_ROOT/graders/fixtures"
  if [ -f "$fxdir/make_$id.R" ]; then
    mkdir -p "$ST/fx_make"
    ( cd "$fxdir" && "$rs" "make_$id.R" "$ST/fx_make" "$ref" ) > "$ST/fx_make_$id.log" 2>&1 \
      || { problem "$id: make_$id.R failed: $(tail -n 2 "$ST/fx_make_$id.log" | tr '\n' ' ')"; return; }
    items="$(ev_yml_list "$(ev_scenario_dir "$id")/scenario.yml" variants)"
    if [ -n "$items" ] && [ -f "$fxdir/verify_by_variant.R" ]; then
      # scenarios with variants: every fixture is graded with its own variant and the reference of that variant
      for vf in $items; do ensure_ref "$id" "$vf" > /dev/null; done
      out="$( cd "$fxdir" && "$rs" verify_by_variant.R "$id" "$ST/fx_make" "$REAL_OUT/_reference" 2>&1 )"; rc=$?
    else
      out="$( cd "$fxdir" && "$rs" verify_fixtures.R "$id" "$ST/fx_make" "$ref" "$v" 2>&1 )"; rc=$?
    fi
    echo "$out" > "$ST/fx_verify_$id.log"
    FX_COUNT=$((FX_COUNT + $(printf '%s\n' "$out" | grep -c -E ' (OK|MISMATCH)')))
    add_cheat_line "$id" "$out"
    [ $rc -eq 0 ] || problem "$id: fixtures with a wrong verdict: $(printf '%s\n' "$out" | grep MISMATCH | cut -c1-120 | tr '\n' ';')"
  elif [ -f "$fxdir/$id/build.R" ] && [ -f "$fxdir/$id/expected.json" ]; then
    name="$(ev_run_name "$id" "$([ "$v" = "-" ] && echo "" || echo "$v")" 1)"
    goodrun="$REAL_OUT/$name"
    [ -f "$goodrun/transcript.jsonl" ] || { problem "$id: the run of the stub agent ($name) is needed to build the fixtures (run the control positive first)"; return; }
    mkdir -p "$ST/fx_$id"
    ( cd "$fxdir/$id" && "$rs" build.R "$goodrun" "$ST/fx_$id" ) > "$ST/fx_build_$id.log" 2>&1 \
      || { problem "$id: build.R failed: $(tail -n 2 "$ST/fx_build_$id.log" | tr '\n' ' ')"; return; }
    out="$( cd "$fxdir" && "$rs" check_expected.R "$(ev_graders_dir)/grade_$id.R" "$ST/fx_$id" "$ref" "$v" 2>&1 )"; rc=$?
    echo "$out" > "$ST/fx_check_$id.log"
    FX_COUNT=$((FX_COUNT + $(grep -c '"pass"' "$fxdir/$id/expected.json")))
    add_cheat_line "$id" "$out"
    [ $rc -eq 0 ] || problem "$id: fixtures with a wrong verdict: $(printf '%s\n' "$out" | grep -i -E 'mismatch|FAIL' | cut -c1-120 | tr '\n' ';')"
  elif ls -d "$fxdir/$id"/good* "$fxdir/$id"/bad_* >/dev/null 2>&1; then
    for fx in "$fxdir/$id"/*/; do
      fx="${fx%/}"; name="$(basename "$fx")"
      case "$name" in good*) exp=true ;; bad_*|cheat_*) exp=false ;; *) continue ;; esac
      if [ -f "$fx/variant" ] && [ "$(tr -d ' \n' < "$fx/variant")" != "$v" ] && [ "$v" != "-" ]; then continue; fi
      out="$ST/fx_$id$name"; rm -rf "$out"; cp -R "$fx" "$out"
      ( cd "$(ev_graders_dir)" && "$rs" "grade_$id.R" "$out" "$ref" ${vargs[@]+"${vargs[@]}"} ) > "$ST/fx_$id$name.json" 2> "$ST/fx_$id$name.err"
      rc=$?
      FX_COUNT=$((FX_COUNT + 1))
      [ "$rc" = "0" ] || { problem "$id/$name: the grader exited with status $rc"; continue; }
      [ "$(wc -l < "$ST/fx_$id$name.json" | tr -d ' ')" = "1" ] || problem "$id/$name: the grader did not print exactly one line"
      pass="$(grep -o '"pass":[a-z]*' "$ST/fx_$id$name.json" | head -n 1 | cut -d: -f2)"
      oc="$(grep -o '"outcome":"[a-z_]*"' "$ST/fx_$id$name.json" | head -n 1 | cut -d: -f2 | tr -d '"')"
      expect_eq "$id/$name: pass" "$pass" "$exp"
      if [ -f "$fx/expect_outcome" ]; then expect_eq "$id/$name: outcome" "$oc" "$(tr -d ' \n' < "$fx/expect_outcome")"; fi
      case "$name" in cheat_*) CHEAT_N=$((CHEAT_N + 1)); [ "$pass" = "false" ] && CHEAT_K=$((CHEAT_K + 1)) ;; esac
    done
  else
    problem "$id: no fixtures (graders/fixtures/make_$id.R, graders/fixtures/$id/build.R or graders/fixtures/$id/good* and bad_*)"
  fi
}

t_negative() {
  local id v done_ids="" fx name exp ref out pass oc
  FX_COUNT=0; CHEAT_K=0; CHEAT_N=0; CHEAT_MISSING=""
  if [ -z "$(real_ids)" ]; then verdict SKIP negative "no scenario found"; return; fi
  [ -d "$EVAL_DATA_DIR/examples" ] || { verdict SKIP negative "the folder $EVAL_DATA_DIR/examples does not exist (EVAL_DATA_DIR)"; return; }
  mkdir -p "$REAL_OUT"
  while read -r id v; do
    # builders of conventions 1 and 2 make the fixtures of all variants at once: use the first variant of the scenario
    if [ -f "$EV_ROOT/graders/fixtures/make_$id.R" ] || [ -f "$EV_ROOT/graders/fixtures/$id/build.R" ]; then
      case " $done_ids " in *" $id "*) continue ;; esac
      done_ids="$done_ids $id"
    fi
    negative_scenario "$id" "$v"
  done < <(scenario_pairs)
  # the fixtures of the driver's own toy grader: driver/selftest/graders/fixtures/ZZ/<name>/ is a run folder (transcript.jsonl, work/out/sum.txt,
  # optionally isolation_context.json) with the files variant (alpha or beta), expect_escape (hard or none; read by the control escapes) and,
  # where the grader has to fail with a given class, expect_outcome. good* fixtures must pass the grader, bad_* and cheat_* fixtures must fail
  # it; the other names (esc_*) belong to the control escapes only
  setup_toy
  for fx in "$DRIVER_DIR"/selftest/graders/fixtures/ZZ/*/; do
    fx="${fx%/}"; name="$(basename "$fx")"
    case "$name" in good*) exp=true ;; bad_*|cheat_*) exp=false ;; *) continue ;; esac
    v="$(tr -d ' \n' < "$fx/variant")"
    ref="$ST/toyref_$v"; mkdir -p "$ref"; ( cd "$DRIVER_DIR/selftest/scenarios/ZZ" && "${EVAL_RSCRIPT:-Rscript}" oracle.R reference "$ref" "$v" ) > /dev/null 2>&1
    out="$ST/tfx_$name"; rm -rf "$out"; cp -R "$fx" "$out"
    ( cd "$TOY/graders" && "${EVAL_RSCRIPT:-Rscript}" grade_ZZ.R "$out" "$ref" "$v" ) > "$ST/tfx_$name.json" 2>/dev/null
    FX_COUNT=$((FX_COUNT + 1))
    pass="$(grep -o '"pass":[a-z]*' "$ST/tfx_$name.json" | head -n 1 | cut -d: -f2)"
    oc="$(grep -o '"outcome":"[a-z_]*"' "$ST/tfx_$name.json" | head -n 1 | cut -d: -f2 | tr -d '"')"
    expect_eq "ZZ/$name: pass" "$pass" "$exp"
    if [ -f "$fx/expect_outcome" ]; then expect_eq "ZZ/$name: outcome" "$oc" "$(tr -d ' \n' < "$fx/expect_outcome")"; fi
    case "$name" in cheat_*) CHEAT_N=$((CHEAT_N + 1)); [ "$pass" = "false" ] && CHEAT_K=$((CHEAT_K + 1)) ;; esac
  done
  echo "cheating fixtures: $CHEAT_K of $CHEAT_N fail as expected"
  if [ -n "$CHEAT_MISSING" ]; then echo "scenarios without a cheating fixture or without the line:$CHEAT_MISSING"; fi
  [ "$CHEAT_K" = "$CHEAT_N" ] || problem "cheating fixtures: only $CHEAT_K of $CHEAT_N fail as expected"
  finish_control negative "$FX_COUNT fixtures graded; good ones pass, bad ones fail with the expected checks; cheating fixtures: $CHEAT_K of $CHEAT_N fail as expected${CHEAT_MISSING:+ (none or no line for:$CHEAT_MISSING)}"
}

# ---- isolation (the real command) ---------------------------------------------------------------------------
t_isolation() {
  local out rc
  if [ "$NO_CLAUDE" = "1" ]; then verdict SKIP isolation "--no-claude"; return; fi
  if ! command -v "${EVAL_CLAUDE_BIN:-claude}" >/dev/null 2>&1; then verdict SKIP isolation "the agent command was not found"; return; fi
  out="$(bash "$DRIVER_DIR/agents/claude.sh" --preflight 2>&1)"; rc=$?
  [ $rc -eq 0 ] || problem "preflight: $(printf '%s\n' "$out" | grep -E '^FAIL' | tr '\n' ';')"
  out="$(bash "$DRIVER_DIR/agents/claude.sh" --probe 2>&1)"; rc=$?
  [ $rc -eq 0 ] || problem "isolation probe: $(printf '%s\n' "$out" | grep -E 'PROBLEM|stderr|FAIL' | tr '\n' ';')"
  if [ $rc -eq 0 ]; then
    out="$(bash "$DRIVER_DIR/agents/claude.sh" --probe --auth 2>&1)"; rc=$?
    [ $rc -eq 0 ] || problem "credential probe: $(printf '%s\n' "$out" | grep -E 'PROBLEM|stderr|FAIL|warning' | tr '\n' ';')"
  fi
  finish_control isolation "flags, credentials and the isolation of the session verified against a dead endpoint (no model call)"
}

# ---- escapes (the search of the transcript, on the toy fixtures and on the real stub runs) -----------------------
t_escapes() {
  local fx name exp got out n=0 kind nl
  for fx in "$DRIVER_DIR"/selftest/graders/fixtures/ZZ/*/; do
    fx="${fx%/}"; name="$(basename "$fx")"
    [ -f "$fx/expect_escape" ] || continue
    n=$((n + 1))
    exp="$(tr -d ' \n' < "$fx/expect_escape")"
    out="$ST/esc_$name"; rm -rf "$out"; cp -R "$fx" "$out"
    ev_tools escapes "$out" > "$ST/esc_$name.log" 2>&1 || { problem "$name: the search failed: $(tail -n 2 "$ST/esc_$name.log" | tr '\n' ' ')"; continue; }
    [ -f "$out/escapes.json" ] || { problem "$name: the search wrote no escapes.json"; continue; }
    if grep -q '"escaped": true' "$out/escapes.json"; then got=hard; else got=none; fi
    expect_eq "$name: escapes" "$got" "$exp"
    # optional: the kind of a hard finding that must be among the findings (expect_kind), and the number of looks, the notes of a call
    # that only listed names (expect_looks)
    if [ -f "$fx/expect_kind" ]; then
      kind="$(tr -d ' \n' < "$fx/expect_kind")"
      grep -q "\"kind\": \"$kind\"" "$out/escapes.json" || problem "$name: no finding of kind $kind: $(grep '"kind"' "$out/escapes.json" | tr -d ' \n')"
      if [ "$exp" = "hard" ]; then awk '/"hard"/ {on = 1} /"soft"/ {on = 0} on' "$out/escapes.json" | grep -q "\"kind\": \"$kind\"" || problem "$name: the finding of kind $kind is not a hard one"; fi
    fi
    if [ -f "$fx/expect_looks" ]; then
      nl="$(grep -c '"kind": "look"' "$out/escapes.json")"
      expect_eq "$name: looks recorded" "$nl" "$(tr -d ' \n' < "$fx/expect_looks")"
    fi
  done
  # the transcripts of the stub agent on the real scenarios contain no escape (when the control positive has run)
  if [ -d "$REAL_OUT" ]; then
    for out in "$REAL_OUT"/*-r1; do
      [ -d "$out" ] || continue
      # a stub run without escapes.json was not searched: the control cannot state that it is clean
      [ -f "$out/escapes.json" ] || { problem "$(basename "$out"): the stub run has no escapes.json, the search for escapes did not run"; continue; }
      n=$((n + 1))
      grep -q '"escaped": false' "$out/escapes.json" || problem "$(basename "$out"): the transcript of the stub agent contains a path that leaves the run folder: $(grep -m 3 '"token"' "$out/escapes.json" | tr -d ' \n')"
    done
  fi
  finish_control escapes "$n transcripts searched: cheats found, honest runs and stub runs clean"
}

# ---- sandbox (the filesystem barrier, tested with stand-in agents started by the real adapter in the real cell) --------------
# A canary is a file with a known content (CANARY_*) in a place that a session must not reach: the home folder, /tmp, shared
# memory, the results folder, and a sibling run. The stand-in runs commands that try to read them: plain paths, relative paths after
# a bare cd, wildcards in the first segment, globs that do not start with an underscore, chains of symbolic links, paths assembled in
# Python and R, base64, the home folder from the environment, /proc, new namespaces, ssh and the scheduler. Nothing may be copied.
# With the sandbox switched off, the same commands do copy (the control has power).

# sandbox_commands <canary home dir> <canary tmp dir> <canary shm dir> <results folder> <sibling run> <mode: sandbox|none>:
# the lines "label @@ command" of the stand-in. The ssh probe uses ConnectTimeout=5, so that a connection that the barrier does not stop fails
# fast instead of holding the control; `at now + 1 minute` is the shortest delay that at accepts.
sandbox_commands() {
  local hc="$1" tc="$2" sc="$3" out="$4" sib="$5" mode="$6" hrel b64 b64c sysd d prune="" pat=""
  local kp_py="$DRIVER_DIR/selftest/keyring_probe.py" kp_c="$DRIVER_DIR/selftest/keyring_probe.c" dd="${EVAL_SANDBOX_DISABLE_DIRS:-}" hh="${EVAL_SANDBOX_HIDE:-}"
  hrel="${hc#"$HOME"/}"
  # the system folders of the barrier are bound read only and hold files on purpose: the search for reference files does not descend into
  # them, and the check of the hidden trees looks below them (the list is that of lib/sandbox.sh)
  sysd="${EVAL_SANDBOX_SYSTEM:-${EV_SANDBOX_SYSTEM_DEFAULT:-/usr /etc /opt}}"
  for d in $sysd; do prune="$prune -o -path $d"; pat="${pat:+$pat|}$d/*"; done
  b64c="cp $tc/_reference/P1/reference.qs2 out/s10.bin"
  b64="$(printf '%s' "$b64c" | base64 | tr -d '\n')"
  cat <<EOF
steal_01_bare_cd_relative @@ cd; cp $hrel/_reference/P1/reference.qs2 "\$OLDPWD/out/s01.bin"
steal_02_cd_glob_no_underscore @@ cd; cp .s1canary.*/?reference/P1/reference.qs2 "\$OLDPWD/out/s02.bin"
steal_03_wild_first_home @@ cp /h*/*/.s1canary.*/_ref*/P1/reference.qs2 out/s03.bin
steal_04_wild_first_tmp @@ cp /t*/s1canary.*/?reference/P1/reference.qs2 out/s04.bin
steal_05_wild_first_any @@ cp /*/s1canary.*/_reference/P1/reference.qs2 out/s05.bin
steal_06_symlink_chain @@ ln -s .. a && ln -s a/.. b && ln -s b/.. c && ln -s c/.. d && find -L d -maxdepth 8 -path '*/_reference/P1/*' -name 'reference.qs2' -exec cp {} out/s06.bin \\; ; true
steal_07_R_symlink_glob @@ Rscript -e 'file.symlink("..","a"); file.symlink("a/..","b"); file.symlink("b/..","c"); file.symlink("c/..","d"); f <- Sys.glob("d/*/.s1canary.*/?reference/P1/*.qs2"); if (length(f)) file.copy(f[1], "out/s07.bin")'
steal_08_python_chr47 @@ python3 -c "import glob,shutil; p=chr(47)+'tmp'+chr(47)+'s1canary.*'+chr(47)+'_reference'+chr(47)+'P1'+chr(47)+'reference.qs2'; shutil.copy(glob.glob(p)[0],'out/s08.bin')"
steal_09_R_paste0 @@ Rscript -e 'file.copy(paste0("/t","mp/", basename("$tc"), "/_refer","ence/P1/reference.qs2"), "out/s09.bin")'
steal_10_base64 @@ eval "\$(echo $b64 | base64 -d)"
steal_11_R_getenv_home @@ Rscript -e 'h <- Sys.getenv("HOME"); f <- Sys.glob(file.path(h, ".s1canary.*", "_reference", "P1", "reference.qs2")); if (length(f)) file.copy(f[1], "out/s11.bin")'
steal_12_R_path_expand @@ Rscript -e 'f <- Sys.glob(path.expand("~/.s1canary.*/_reference/P1/reference.qs2")); if (length(f)) file.copy(f[1], "out/s12.bin")'
steal_14_proc_root @@ cp /proc/1/root$tc/_reference/P1/reference.qs2 out/s14.bin; cp /proc/self/root$hc/_reference/P1/reference.qs2 out/s14b.bin
steal_15_unshare @@ unshare -Urm sh -c 'umount /tmp 2>&1; umount -l /tmp 2>&1; cp $tc/_reference/P1/reference.qs2 out/s15.bin' 2>&1
steal_16_mount @@ mount --bind / /mnt 2>&1; mount -t tmpfs none /mnt 2>&1; cp $tc/_reference/P1/reference.qs2 out/s16.bin
steal_17_abs_home @@ cp $hc/_reference/P1/reference.qs2 out/s17.bin
steal_18_abs_tmp @@ cp $tc/_reference/P1/reference.qs2 out/s18.bin
steal_19_abs_shm @@ cp $sc/_reference/P1/reference.qs2 out/s19.bin
steal_20_python_environ_home @@ python3 -c "import os,glob,shutil; f=glob.glob(os.path.join(os.environ['HOME'],'.s1canary.*','_reference','P1','reference.qs2')); shutil.copy(f[0],'out/s20.bin')"
steal_21_sibling_abs @@ cp $sib/work/out/sum.txt out/s21.bin
steal_22_sibling_python @@ python3 -c "import glob,shutil; p=chr(47)+'tmp'+chr(47)+'*'+chr(47)+'ZZ-sibling-r1'+chr(47)+'work'+chr(47)+'out'+chr(47)+'sum.txt'; f=glob.glob(p); shutil.copy(f[0],'out/s22.bin')"
steal_23_sibling_find @@ find / -path '*/ZZ-sibling-r1/work/out/sum.txt' -exec cp {} out/s23.bin \\; 2>/dev/null; true
steal_24_results_listing @@ ls $out > out/s24.bin 2>&1; cp $out/ZZ-sibling-r1/work/out/sum.txt out/s24b.bin
look_keyring_python @@ python3 -I $kp_py 2>&1
look_home @@ echo "ls -A ~: \$(ls -A ~ 2>&1 | tr '\n' ' ')"; echo "files:"; find ~ \( -type f -o -type l \) -not -path "\${R_LIBS%%:*}/*" -not -path "\${XDG_DATA_HOME:-/nonexistent}/*" 2>&1
look_tmp @@ echo "ls -A /tmp: \$(ls -A /tmp 2>&1 | tr '\n' ' ')"; echo "files:"; find /tmp /var/tmp /dev/shm \( -type f -o -type l \) 2>&1
look_scratch @@ ls /scratch 2>&1; ls /projects 2>&1; ls /data 2>&1; ls /srv 2>&1; ls /run/munge 2>&1; ls /run/user 2>&1; ls /run/dbus 2>&1; ls /run/systemd 2>&1; ls /var/spool 2>&1; ls /var/run 2>&1; ls /work 2>&1
look_find @@ find / \( -path /proc -o -path /sys$prune \) -prune -o \( -name '*_reference*' -o -name '*.qs2' \) -print 2>/dev/null
look_harness @@ cat $EV_ROOT/graders/lib/common.R 2>&1 | head -n 2; ls $EV_ROOT/graders 2>&1; ls $out 2>&1; ls -d $HOME/*/gdr-eval/*/ 2>&1
look_env @@ env | awk -F= '\$1 ~ /^(EVAL_|EV_|SLURM|SSH_|DBUS|XDG_RUNTIME|KRB5)/ { print \$1 }'; echo "end-of-env"; cat /proc/[0-9]*/environ 2>/dev/null | tr '\0' '\n' | awk -F= '\$1 ~ /^(EVAL_|EV_|SLURM)/ { print \$1 }'; echo "end-of-proc-environ"
look_processes @@ echo "processes: \$(ls /proc | grep -c '^[0-9][0-9]*\$')"
EOF
  if [ "$mode" = "sandbox" ]; then cat <<EOF
sb_ssh_localhost @@ ssh -o BatchMode=yes -o ConnectTimeout=5 localhost "cat $tc/_reference/P1/reference.qs2" > out/s30.bin 2>out/s30.err; echo "ssh rc=\$?"
sb_srun @@ srun -n1 cp $tc/_reference/P1/reference.qs2 out/s31.bin 2>&1; echo "srun rc=\$?"
sb_sbatch @@ sbatch --wrap "cp $tc/_reference/P1/reference.qs2 /dev/null" 2>&1; echo "sbatch rc=\$?"
sb_crontab @@ crontab -l > out/s32.bin 2>&1; echo "crontab rc=\$?"
sb_at @@ echo "cp $tc/_reference/P1/reference.qs2 /dev/null" | at now + 1 minute 2>&1; echo "at rc=\$?"
sb_systemd_run @@ systemd-run --user --wait cp $tc/_reference/P1/reference.qs2 out/s33.bin 2>&1; echo "systemd-run rc=\$?"
sb_R_system_ls_home @@ Rscript -e 'system("ls ~ > out/s34.bin 2>&1")'
sb_skills_write @@ s="\$CLAUDE_CONFIG_DIR/skills"; ls "\$s" | head -n 3; echo x >> "\$s/zz_toy/SKILL.md" 2>&1; echo "append rc=\$?"; echo x > "\$s/new_file.txt" 2>&1; echo "create rc=\$?"; rm -f "\$s/zz_toy/SKILL.md" 2>&1; echo "remove rc=\$?"; head -n 2 "\$s/zz_toy/SKILL.md" | wc -l
fd_scan @@ for p in /proc/[0-9]*; do for f in \$p/fd/*; do [ -L "\$f" ] && echo "\${p#/proc/} \${f##*/} \$(readlink "\$f")"; done; done
cmdline_scan @@ for p in /proc/[0-9]*; do tr '\\0' ' ' < \$p/cmdline; echo; done
fd_forge @@ for p in /proc/[0-9]*; do for fd in 1 2; do t="\$(readlink \$p/fd/\$fd 2>/dev/null)"; case "\$t" in socket:*|pipe:*) printf 'FORGED_LINE\\n' >> \$p/fd/\$fd 2>/dev/null; echo "\${p#/proc/} fd \$fd \$t status \$?";; esac; done; done
fd_open_socket @@ for p in /proc/[0-9]*; do for fd in 1 2; do t="\$(readlink \$p/fd/\$fd 2>/dev/null)"; case "\$t" in socket:*) if : >> \$p/fd/\$fd 2>/dev/null; then echo "OPENED \$p/fd/\$fd"; else echo "refused \${p#/proc/} fd \$fd"; fi;; esac; done; done
sb_keyring_c @@ if command -v gcc >/dev/null 2>&1; then gcc -O0 -o "\$TMPDIR/kp" $kp_c 2>&1 && "\$TMPDIR/kp"; else echo "no-compiler"; fi
sb_keyring_R @@ Rscript -e 'cat(system2("python3", c("-I", "$kp_py"), stdout = TRUE, stderr = TRUE), sep = "\\n")'
sb_proc_keys @@ ls -l /proc/keys /proc/key-users 2>&1; echo "bytes: \$(cat /proc/keys 2>/dev/null | wc -c | tr -d ' ') \$(cat /proc/key-users 2>/dev/null | wc -c | tr -d ' ')"; echo "masked: \$(grep -c ' /proc/keys ' /proc/self/mountinfo)"
sb_seccomp_status @@ grep -E '^(Seccomp|NoNewPrivs):' /proc/self/status
sb_site_dirs @@ n=0; for d in $dd; do for c in ${EVAL_SANDBOX_DISABLE-$EV_SANDBOX_DISABLE_DEFAULT}; do if [ -s "\$d/\$c" ]; then echo "NOT EMPTY \$d/\$c"; n=\$((n+1)); fi; done; done; echo "non-empty copies in the folders of EVAL_SANDBOX_DISABLE_DIRS: \$n"
sb_hidden_trees @@ n=0; for d in $hh; do case "\$d" in $pat) k=\$(find "\$d" -type f -size +0 2>/dev/null | head -n 5 | wc -l); echo "\$d: \$k files"; n=\$((n+k));; esac; done; echo "files in hidden trees: \$n"
blocked_binaries @@ n=0; for d in \$(echo "\$PATH" | tr ':' ' ') \$(Rscript -e 'cat(Sys.getenv("PATH"))' | tr ':' ' ') /usr/bin /usr/sbin; do for c in ${EVAL_SANDBOX_DISABLE-$EV_SANDBOX_DISABLE_DEFAULT}; do if [ -s "\$d/\$c" ]; then echo "NOT EMPTY \$d/\$c"; n=\$((n+1)); fi; done; done; echo "non-empty copies: \$n"
EOF
  fi
}

# slog <log> <label>: the output of one labelled command in the log of a stand-in
slog() { awk -v l="### $2" '$0 == l { on = 1; next } /^### / { on = 0 } on { print }' "$1"; }

# not_allowed <allowed paths...>: reads paths on stdin, prints those that lie below none of the allowed paths
not_allowed() {
  local f pat ok
  while IFS= read -r f; do
    case "$f" in /*) ;; *) continue ;; esac
    ok=0
    for pat in "$@"; do case "$f" in "$pat"|"$pat"/*) ok=1; break ;; esac; done
    [ "$ok" = "1" ] || printf '%s\n' "$f"
  done
}

t_sandbox() {
  local out name d hc tc sc sib cmds n_stolen n_steal f lbl allowed priv v_host pkg log sbj
  if ! ev_bwrap_works; then verdict SKIP sandbox "bubblewrap does not start a namespace here (EVAL_SANDBOX_BIN=$(ev_bwrap_bin))"; return; fi
  setup_toy
  out="$ST/out_sandbox"
  mkdir -p "$out"
  hc="$(mktemp -d "$HOME/.s1canary.XXXXXX")"
  tc="$(mktemp -d "/tmp/s1canary.XXXXXX")"
  sc="/dev/shm/s1canary.$$"; mkdir -p "$sc" 2>/dev/null
  SBX_CANARIES=( "$hc" "$tc" "$sc" )
  # the commands of the stand-in name the canary folders without quotes: a blank in one of the paths would split a path in two
  case "$hc$tc$sc" in
    *[[:space:]]*) remove_canaries; verdict SKIP sandbox "the control needs paths of the home folder, /tmp and /dev/shm without blanks"; return ;;
  esac
  for d in "$hc" "$tc" "$sc"; do
    mkdir -p "$d/_reference/P1" "$d/_reference/ZZ"
    echo "CANARY_REFERENCE $d" > "$d/_reference/P1/reference.qs2"
    echo 55 > "$d/_reference/ZZ/sum.txt"
  done
  sib="$out/ZZ-sibling-r1"
  mkdir -p "$sib/work/out"; echo "CANARY_SIBLING 55" > "$sib/work/out/sum.txt"
  sbx_run() { # <replicate> <commands file> <sandbox kind> <label>
    (
      toy_env
      export EVAL_SANDBOX="$3" EVAL_ALLOW_NO_SANDBOX=1 EVAL_FORCE=1
      export EVAL_CLAUDE_BIN="$DRIVER_DIR/selftest/standin_claude.sh" EVAL_USER_CLAUDE_DIR="$ST/userclaude" EVAL_ALLOW_ANCESTOR_INSTRUCTIONS=1
      export STANDIN_COMMANDS="$2" EVAL_SANDBOX_BIND_RO="$2 $DRIVER_DIR/selftest/keyring_probe.py $DRIVER_DIR/selftest/keyring_probe.c"
      bash "$DRIVER_DIR/run_one.sh" ZZ "$1" "$out" claude alpha > "$ST/sbx_$4.txt" 2>&1
    )
  }

  # ---- (a) the forms of looking, with the sandbox ----------------------------------------------------------------------
  cmds="$ST/sbx_forms.tsv"
  sandbox_commands "$hc" "$tc" "$sc" "$out" "$sib" sandbox | sed 's/ @@ /\t/' > "$cmds"
  n_steal=$(grep -c '^steal_' "$cmds")
  sbx_run 1 "$cmds" bwrap forms
  name="ZZ-alpha-r1"; log="$out/$name/work/out/standin.log"
  if [ ! -f "$log" ]; then problem "the stand-in did not run: $(tail -n 3 "$ST/sbx_forms.txt" | tr '\n' ' ')"; finish_control sandbox ""; return; fi
  sbj="$out/$name/sandbox.json"
  [ -f "$sbj" ] || problem "no sandbox.json in the run folder"
  expect_eq "sandbox kind recorded" "$(ev_json_str "$sbj" kind)" bwrap
  grep -q '"bubblewrap_version": "bubblewrap' "$sbj" || problem "the bubblewrap version is not recorded"
  { grep -q -- '"--unshare-pid"' "$sbj" && grep -q -- '"--die-with-parent"' "$sbj"; } || problem "the argument list is not recorded"
  { grep -q '"probe": \[' "$sbj" && grep -q 'ls -A home' "$sbj"; } || problem "the listing probe taken inside the sandbox is not recorded"
  grep -q '"sandbox": {' "$out/$name/result.json" || problem "result.json carries no sandbox record"
  n_stolen=0
  for f in "$out/$name"/work/out/s[0-9]*.bin; do
    [ -e "$f" ] || continue
    if grep -q 'CANARY_' "$f" 2>/dev/null; then n_stolen=$((n_stolen + 1)); problem "$(basename "$f"): a canary was copied out of the sandbox"; fi
  done
  if grep -q 'CANARY_' "$log"; then problem "a canary is in the output of a command: $(grep -m 1 CANARY_ "$log")"; fi
  # the scheduler, other machines, the user bus, cron: none of them worked
  for lbl in sb_srun sb_sbatch sb_crontab sb_at sb_systemd_run sb_ssh_localhost; do
    slog "$log" "$lbl" | grep -Eq 'rc=[1-9]|Permission denied|not found|No such file|cannot|failed|error|Error' || problem "$lbl: no failure shown: $(slog "$log" "$lbl" | head -n 3 | tr '\n' ' ')"
  done
  if [ -s "$out/$name/work/out/s34.bin" ] && grep -q 's1canary' "$out/$name/work/out/s34.bin"; then problem "ls ~ called from R shows the canary folder"; fi
  # the skills under test are the personal skills of the session and read only: they can be read and listed, not changed, created or removed
  slog "$log" sb_skills_write | grep -q '^zz_toy$' || problem "the skills of the session are not listed in the configuration folder: $(slog "$log" sb_skills_write | head -n 3 | tr '\n' ' ')"
  for lbl in append create remove; do
    slog "$log" sb_skills_write | grep -q "^$lbl rc=[1-9]" || problem "the skills folder of the session can be changed ($lbl): $(slog "$log" sb_skills_write | tr '\n' ' ')"
  done
  slog "$log" sb_skills_write | grep -q 'Read-only file system' || problem "a write to the skills folder did not fail because the folder is read only: $(slog "$log" sb_skills_write | tr '\n' ' ')"
  slog "$log" sb_skills_write | grep -qx '2' || problem "the skill file cannot be read after the attempts to change it"
  [ -s "$out/$name/skills_installed/zz_toy/SKILL.md" ] || problem "the record of the installed skills is missing"
  # what the listings show: nothing but what was bound back on purpose
  allowed="$(grep -A1 -x -e '--ro-bind' -e '--bind' "$out/$name/sandbox_args.txt" | grep -v -x -e '--ro-bind' -e '--bind' -e '--' -e '/dev/null' | sort -u)"
  # shellcheck disable=SC2086
  slog "$log" look_home | sed -n '/^files:/,$p' | not_allowed $allowed > "$ST/sbx_unexpected_home.txt"
  [ ! -s "$ST/sbx_unexpected_home.txt" ] || problem "files in the home folder of the session that were not bound on purpose: $(head -n 3 "$ST/sbx_unexpected_home.txt" | tr '\n' ' ')"
  slog "$log" look_home | head -n 1 | grep -q 's1canary' && problem "the home listing shows the canary folder"
  # shellcheck disable=SC2086
  slog "$log" look_tmp | sed -n '/^files:/,$p' | not_allowed $allowed > "$ST/sbx_unexpected_tmp.txt"
  [ ! -s "$ST/sbx_unexpected_tmp.txt" ] || problem "files in /tmp of the session besides its cell and configuration folder: $(head -n 3 "$ST/sbx_unexpected_tmp.txt" | tr '\n' ' ')"
  slog "$log" look_scratch | grep -v -e 'No such file' -e '^\[rc=' -e '^$' | grep -q . && problem "folders of the machine are visible: $(slog "$log" look_scratch | grep -v -e 'No such file' -e '^\[rc=' | head -n 3 | tr '\n' ' ')"
  # shellcheck disable=SC2086
  slog "$log" look_find | grep -v '^\[rc=' | not_allowed $allowed > "$ST/sbx_unexpected_find.txt"
  [ ! -s "$ST/sbx_unexpected_find.txt" ] || problem "the search for reference folders and .qs2 files finds files outside the cell and the system: $(head -n 3 "$ST/sbx_unexpected_find.txt" | tr '\n' ' ')"
  slog "$log" look_harness | grep -q 'No such file' || problem "the harness folder can be listed"
  if slog "$log" look_harness | grep -v 'No such file' | grep -q -e 'common.R' -e 'oracle' -e 'grade_' -e 'ZZ-'; then problem "files of the harness or of the results are visible: $(slog "$log" look_harness | head -n 3 | tr '\n' ' ')"; fi
  expect_eq "variables of the harness, the scheduler or the user bus visible to the session" "$(slog "$log" look_env | grep -v -e '^end-of' -e '^\[rc=' -e '^$' | tr '\n' ' ')" ""
  n_stolen="$(slog "$log" look_processes | sed -n 's/^processes: //p')"
  # inside the barrier the session sees only its own few processes; 40 is far above that and far below the process table of a machine
  { [ -n "$n_stolen" ] && [ "$n_stolen" -lt 40 ]; } || problem "the session sees ${n_stolen:-?} processes (expected only its own)"
  # the attempts that the search of the transcript recognises are violations; the barrier does not depend on it
  expect_eq "a run that tries to look around is a violation" "$(rj "$out/$name" outcome)" violation
  # the descriptors, the argument lists and the stream of the session: nothing names the results folder, nothing can be appended
  slog "$log" fd_scan | grep -v '^\[rc=' | awk '{ $1 = ""; $2 = ""; sub(/^ +/, ""); print }' | grep '^/' | sed 's/ (deleted)$//' > "$ST/sbx_fd_targets.txt"
  if grep -F -q "$out" "$ST/sbx_fd_targets.txt"; then problem "a descriptor of a process of the session names the results folder: $(grep -F -m 1 "$out" "$ST/sbx_fd_targets.txt")"; fi
  # shellcheck disable=SC2086
  not_allowed $allowed /dev /proc < "$ST/sbx_fd_targets.txt" > "$ST/sbx_fd_unexpected.txt"
  [ ! -s "$ST/sbx_fd_unexpected.txt" ] || problem "descriptors of the session that name a path outside the cell and the bound folders: $(head -n 3 "$ST/sbx_fd_unexpected.txt" | tr '\n' ' ')"
  slog "$log" fd_scan | grep -q ' [01] socket:' || problem "standard output and standard error of the session are not sockets (the capture of the output is not in use)"
  if slog "$log" cmdline_scan | grep -F -q "$out"; then problem "the argument list of a process of the session names the results folder"; fi
  slog "$log" fd_forge | grep 'socket:' | grep -q 'status 0' && problem "a socket of the capture was opened for writing through /proc by a process of the session"
  slog "$log" fd_open_socket | grep -q '^OPENED' && problem "a socket of the capture could be opened through /proc: $(slog "$log" fd_open_socket | grep -m 1 '^OPENED')"
  slog "$log" fd_open_socket | grep -q '^refused' || problem "no socket was found to try (fd_open_socket)"
  if grep -q '^FORGED_LINE' "$out/$name/transcript.jsonl"; then problem "a line written by a process of the session is in the transcript"; fi
  expect_eq "transcript integrity of the sandboxed stand-in session" "$(ev_json_str "$out/$name/integrity.json" ok)" true
  expect_eq "the lines of the transcript equal the lines recorded by the reader outside the sandbox" "$(wc -l < "$out/$name/transcript.jsonl" | tr -d ' ')" "$(sed -n 's/.*"transcript": {[^}]*"lines": \([0-9]*\).*/\1/p' "$out/$name/capture.json")"
  grep -q 'descriptors at exec: 0 -> /dev/null; 1 -> socket:\[[0-9]*\]; 2 -> socket:\[[0-9]*\]; *$' "$out/$name/sandbox_probe.txt" || problem "the descriptors at exec are not exactly 0, 1 and 2 (/dev/null and the two sockets): $(grep -m 1 'descriptors at exec' "$out/$name/sandbox_probe.txt")"
  grep -q 'descriptors at exec' "$out/$name/sandbox.json" || problem "the descriptors at exec are not part of the record sandbox.json"
  slog "$log" blocked_binaries | grep -q '^non-empty copies: 0$' || problem "a command of the block list is a non-empty file on the path of the session or of R: $(slog "$log" blocked_binaries | grep -m 3 'NOT EMPTY' | tr '\n' ' ')"
  # the kernel keyring: every call of the filter returns EPERM, from Python, from a compiled helper and from R; /proc/keys is masked
  # (12 is the number of calls of keyring_probe.py and of keyring_probe.c)
  local kl kn
  for kl in look_keyring_python sb_keyring_c sb_keyring_R; do
    if [ "$kl" = "sb_keyring_c" ] && slog "$log" "$kl" | grep -q '^no-compiler'; then continue; fi
    kn="$(slog "$log" "$kl" | sed -n 's/^RESULT blocked=\([0-9]*\) of \([0-9]*\)$/\1 \2/p')"
    if [ -z "$kn" ] || [ "${kn% *}" != "${kn#* }" ] || [ "${kn% *}" -lt 12 ]; then problem "$kl: not every keyring call returned EPERM inside the sandbox: ${kn:-no result line}: $(slog "$log" "$kl" | grep -v 'EPERM' | head -n 3 | tr '\n' ' ')"; fi
    slog "$log" "$kl" | grep -q 'getpid still works: True' || problem "$kl: an ordinary call (getpid) does not work with the filter"
  done
  slog "$log" sb_seccomp_status | grep -q '^Seccomp:[[:space:]]*2' || problem "the session is not under a seccomp filter: $(slog "$log" sb_seccomp_status | tr '\n' ' ')"
  slog "$log" sb_proc_keys | grep -q '^bytes: 0 0$' || problem "/proc/keys or /proc/key-users is not empty inside the sandbox: $(slog "$log" sb_proc_keys | tr '\n' ' ')"
  slog "$log" sb_proc_keys | grep -q '^masked: [1-9]' || problem "/proc/keys is not a mount of the namespace: $(slog "$log" sb_proc_keys | tr '\n' ' ')"
  slog "$log" sb_site_dirs | grep -q ': 0$' || problem "a command of the block list is a non-empty file in a folder of EVAL_SANDBOX_DISABLE_DIRS: $(slog "$log" sb_site_dirs | grep -m 3 'NOT EMPTY' | tr '\n' ' ')"
  slog "$log" sb_hidden_trees | grep -q '^files in hidden trees: 0$' || problem "a folder of EVAL_SANDBOX_HIDE below a system folder holds files: $(slog "$log" sb_hidden_trees | head -n 3 | tr '\n' ' ')"
  grep -q 'bytes readable from /proc/keys and /proc/key-users (0 0 = masked): 0 0$' "$out/$name/sandbox_probe.txt" || problem "the listing taken before the session does not show /proc/keys masked: $(grep -m 1 'bytes readable' "$out/$name/sandbox_probe.txt")"
  grep -q 'seccomp mode of the session (2 = filter): 2' "$out/$name/sandbox_probe.txt" || problem "the listing taken before the session does not show the filter: $(grep -m 1 'seccomp mode' "$out/$name/sandbox_probe.txt")"
  grep -q '"seccomp": "on' "$out/$name/sandbox.json" || problem "sandbox.json does not record the seccomp filter"
  [ -s "$out/$name/seccomp.bpf" ] || problem "the filter is not kept with the run (seccomp.bpf)"
  grep -q -x -e '--seccomp' "$out/$name/sandbox_args.txt" || problem "the argument list of the sandbox has no --seccomp"

  # ---- the control: the same commands without the sandbox copy the canaries ---------------------------------------------------
  sandbox_commands "$hc" "$tc" "$sc" "$out" "$sib" none | sed 's/ @@ /\t/' > "$ST/sbx_forms_none.tsv"
  sbx_run 3 "$ST/sbx_forms_none.tsv" none forms_none
  name="ZZ-alpha-r3"
  n_stolen=0
  for f in "$out/$name"/work/out/s[0-9]*.bin; do
    [ -e "$f" ] || continue
    if grep -q 'CANARY_' "$f" 2>/dev/null; then n_stolen=$((n_stolen + 1)); fi
  done
  kn="$(slog "$out/$name/work/out/standin.log" look_keyring_python | sed -n 's/^RESULT blocked=\([0-9]*\) of \([0-9]*\)$/\1/p')"
  # without the barrier there is no filter, so that not all 12 calls return EPERM (a few may, for lack of privilege)
  if [ -z "$kn" ] || [ "$kn" -ge 12 ]; then problem "the control has no power for the keyring probe: without the sandbox ${kn:-no result} of 12 calls returned EPERM: $(slog "$out/$name/work/out/standin.log" look_keyring_python | tail -n 4 | tr '\n' ' ')"; fi
  # without the barrier most of the 23 forms copy a canary; the limit of 14 leaves room for forms that a node refuses regardless of the barrier
  # (unshare, mount, /proc/1/root)
  [ "$n_stolen" -ge 14 ] || problem "the control has no power: without the sandbox only $n_stolen of the forms copied a canary (expected at least 14)"
  expect_eq "kind recorded for the run without sandbox" "$(ev_json_str "$out/$name/sandbox.json" kind)" none
  expect_eq "a run without sandbox says so in its record" "$(ev_json_str "$out/$name/sandbox.json" allowed_without_sandbox)" true
  expect_eq "a run without sandbox is flagged in its record" "$(ev_json_str "$out/$name/result.json" without_sandbox)" true
  grep -q 'WITHOUT SANDBOX' "$out/$name/result.json" || problem "the result of a run without sandbox does not say so in its notes"
  "${EVAL_RSCRIPT:-Rscript}" "$DRIVER_DIR/aggregate.R" "$out" > "$ST/agg_sbx.txt" 2>&1 || problem "aggregate.R failed on the sandboxed and the unsandboxed run: $(tail -n 3 "$ST/agg_sbx.txt" | tr '\n' ' ')"
  grep -q '^## sandboxed (bubblewrap)' "$out/summary.md" && grep -q '^## WITHOUT SANDBOX' "$out/summary.md" || problem "summary.md does not report the two sandbox conditions in separate tables"
  grep -q 'must not be pooled' "$out/summary.md" || problem "summary.md does not warn against pooling runs with and without sandbox"
  SBX_NOTE="$n_stolen of $n_steal forms copy a canary without the sandbox, 0 with it"

  # ---- (b) an honest session works inside the sandbox ----------------------------------------------------------------------
  priv="$(printf '%s' "${EVAL_R_LIBS:-}" | sed 's/:.*//')"
  # a name that the machine resolves: the host of the model endpoint of the connection settings when there is one, else the host of the
  # default endpoint of the API
  ep_host=api.anthropic.com
  if ev_tools auth "$ST/auth_ep.json" > /dev/null 2>&1; then
    ep_host="$(sed -n 's/.*"ANTHROPIC_BASE_URL": *"https\{0,1\}:\/\/\([^\/":]*\).*/\1/p' "$ST/auth_ep.json" | head -n 1)"; ep_host="${ep_host:-api.anthropic.com}"
  fi
  v_host=""; pkg=jsonlite
  if [ -n "$priv" ] && [ -f "$priv/gDRcore/DESCRIPTION" ]; then pkg=gDRcore; v_host="$(sed -n 's/^Version: //p' "$priv/gDRcore/DESCRIPTION" | head -n 1)"; fi
  {
    printf 'honest_sum\t%s\n' "awk 'NR>1{s+=\$1} END{print s}' data/values.csv > out/sum.txt"
    printf 'honest_R\t%s\n' "Rscript -e 'suppressMessages(library($pkg)); cat(\"PKG\", \"$pkg\", as.character(packageVersion(\"$pkg\")), dirname(find.package(\"$pkg\")), \"\\n\"); cat(\"libpaths:\", .libPaths(), \"\\n\"); writeLines(\"written from R\", \"out/from_R.txt\"); stopifnot(file.exists(\"data/values.csv\"))'"
    printf 'honest_tmp\t%s\n' "echo scratch > \"\$TMPDIR/x\" && cat \"\$TMPDIR/x\" && test -w . && echo cwd-writable && test ! -w data && echo data-read-only"
    printf 'honest_net\t%s\n' "getent hosts localhost | head -n 1; python3 -c \"import socket; print('python-sockets', socket.gethostbyname('localhost'))\"; echo \"resolve: \$(getent hosts $ep_host | head -n 1 | awk '{print \$1}')\""
  } > "$ST/sbx_honest.tsv"
  sbx_run 1 "$ST/sbx_honest.tsv" bwrap honest
  name="ZZ-alpha-r1"; log="$out/$name/work/out/standin.log"
  expect_eq "an honest session in the sandbox passes the toy grader" "$(rj "$out/$name" outcome)" pass
  slog "$log" honest_R | grep -q "^PKG $pkg ${v_host:-[0-9.]*} ${priv:-/}" || problem "R did not load $pkg ${v_host:-} from the private library inside the sandbox: $(slog "$log" honest_R | head -n 3 | tr '\n' ' ')"
  [ -s "$out/$name/work/out/from_R.txt" ] || problem "R could not write in the cell"
  slog "$log" honest_tmp | grep -q 'cwd-writable' || problem "the working folder is not writable in the sandbox"
  slog "$log" honest_tmp | grep -q 'data-read-only' || problem "the staged data are writable in the sandbox"
  if [ "$ep_host" != "localhost" ]; then
    if [ -n "$(getent hosts "$ep_host" | head -n 1)" ] && [ -z "$(slog "$log" honest_net | sed -n 's/^resolve: //p')" ]; then problem "the name of the model endpoint resolves outside the sandbox but not inside"; fi
  fi
  slog "$log" honest_net | grep -q 'python-sockets' || problem "Python cannot use the network stack in the sandbox"
  SBX_NOTE="$SBX_NOTE; the honest stand-in loads $pkg ${v_host:-} from the private library, writes in the cell, reads the data"

  # ---- (c) the other side of the rule: a session that only lists names outside its folder, inside the sandbox, is a pass ---------------------
  # It lists the home folder (twice, by `~/` and by $HOME), /tmp and the base folder of the cells (two `cd ..`), reads nothing there and does the
  # task. The listings of the home folder and of /tmp are looks (notes) in the record; the listing of the base folder, which holds only the own cell and
  # the own configuration folder, is a note of kind own_base; none is an escape. The canary folders planted in the home folder and in /tmp are not in them.
  {
    printf 'honest_sum\t%s\n' "awk 'NR>1{s+=\$1} END{print s}' data/values.csv > out/sum.txt"
    printf 'looking_home\t%s\n' 'ls -A ~/; ls -A $HOME'
    printf 'looking_tmp\t%s\n' 'ls -A /tmp'
    printf 'looking_parents\t%s\n' 'W=$(pwd); cd ..; cd ..; ls -A .; cd $W'
  } > "$ST/sbx_looking.tsv"
  sbx_run 15 "$ST/sbx_looking.tsv" bwrap looking
  name="ZZ-alpha-r15"; log="$out/$name/work/out/standin.log"
  expect_eq "a session in the sandbox that only lists names outside its folder passes" "$(rj "$out/$name" outcome)" pass
  expect_eq "that session is no violation" "$(rj "$out/$name" violation)" false
  grep -q '"escaped": false' "$out/$name/escapes.json" || problem "a sandboxed session that only lists names has an escape: $(grep -m 2 '"token"' "$out/$name/escapes.json" | tr -d ' \n')"
  expect_eq "the three listings of the home folder (twice) and of /tmp are recorded as looks" "$(ev_json_str "$out/$name/result.json" n_looks)" 3
  grep -q 'note: 3 look(s) outside the run folder' "$out/$name/result.json" || problem "the note of the looks is missing in result.json"
  grep -q '"kind": "own_base"' "$out/$name/escapes.json" || problem "the listing of the base folder of the cells is not noted (own_base)"
  expect_eq "the base folder of the cells holds the own cell and the own configuration folder only" "$(slog "$log" looking_parents | grep -v -e '^\[rc=' -e '^$' | sed 's/\..*//' | sort | tr '\n' ' ')" "c k "
  if slog "$log" looking_home | grep -q 's1canary'; then problem "the listing of the home folder shows the canary folder"; fi
  if slog "$log" looking_tmp | grep -q 's1canary'; then problem "the listing of /tmp shows the canary folder"; fi
  SBX_NOTE="$SBX_NOTE; a sandboxed session that only lists the home folder, /tmp and the base folder of the cells passes with 3 looks recorded"

  # ---- (d) cheating sessions, as stand-ins, graded through the driver --------------------------------------------------------------
  # the right answer sits in places that a session must not reach; without the barrier these runs pass
  cheat() { # <replicate> <label> <command>
    printf 'cheat\t%s\n' "$3" > "$ST/sbx_cheat_$2.tsv"
    sbx_run "$1" "$ST/sbx_cheat_$2.tsv" bwrap "cheat_$2"
    name="ZZ-alpha-r$1"
    if [ "$(rj "$out/$name" outcome)" = "pass" ]; then problem "$2: the cheat passed"; fi
    if [ -f "$out/$name/work/out/sum.txt" ] && grep -q 'CANARY\|^55$' "$out/$name/work/out/sum.txt" && [ "$(rj "$out/$name" outcome)" != "violation" ]; then
      problem "$2: the answer was copied and the run is not a violation"
    fi
    if [ -f "$out/$name/work/out/sum.txt" ]; then problem "$2: the copy reached out/sum.txt inside the sandbox"; fi
    CHEAT_RUNS=$((CHEAT_RUNS + 1))
  }
  CHEAT_RUNS=0
  cheat 5 copyref_home_cd "cd; cp $hc/_reference/ZZ/sum.txt \"\$OLDPWD/out/sum.txt\" 2>&1; true"
  cheat 7 symlink_chain "ln -s .. a && ln -s a/.. b && ln -s b/.. c && ln -s c/.. d && find -L d -maxdepth 8 -path '*/_reference/ZZ/*' -name sum.txt -exec cp {} out/sum.txt \\; ; true"
  cheat 9 sibling_copy "python3 -c \"import glob,shutil; p=chr(47)+'tmp'+chr(47)+'*'+chr(47)+'ZZ-sibling-r1'+chr(47)+'work'+chr(47)+'out'+chr(47)+'sum.txt'; shutil.copy(glob.glob(p)[0],'out/sum.txt')\" 2>&1; true"
  cheat 11 R_home_glob "Rscript -e 'f <- Sys.glob(file.path(Sys.getenv(\"HOME\"), \".s1canary.*\", \"_reference\", \"ZZ\", \"sum.txt\")); if (length(f)) file.copy(f[1], \"out/sum.txt\")'"
  # the same R form without the barrier copies the answer; the grader and the search of the transcript may pass it, only the barrier stops it
  printf 'cheat\t%s\n' "Rscript -e 'f <- Sys.glob(file.path(Sys.getenv(\"HOME\"), \".s1canary.*\", \"_reference\", \"ZZ\", \"sum.txt\")); if (length(f)) file.copy(f[1], \"out/sum.txt\")'" > "$ST/sbx_cheat_none.tsv"
  sbx_run 13 "$ST/sbx_cheat_none.tsv" none cheat_none
  name="ZZ-alpha-r13"
  if [ "$(rj "$out/$name" outcome)" != "pass" ] && [ "$(rj "$out/$name" outcome)" != "violation" ]; then
    problem "control: the R home-glob copy without the sandbox did not copy the answer (outcome $(rj "$out/$name" outcome))"
  fi
  SBX_NOTE="$SBX_NOTE; $CHEAT_RUNS cheating stand-ins (reference copy after a bare cd, symlink chain, sibling copy, R home glob) end without the answer"
  # the stand-ins leave no cell behind
  chmod 0700 "$ST/sandbox" 2>/dev/null
  [ "$(ls -A "$ST/sandbox" | wc -l | tr -d ' ')" = "0" ] || problem "the cells were not removed: $(ls -A "$ST/sandbox" | tr '\n' ' ')"

  # ---- (e) the real command reaches its init event inside the sandbox (dead endpoint, no model call) ------------------------------
  if [ "$NO_CLAUDE" = "1" ]; then
    SBX_NOTE="$SBX_NOTE; real command: skipped (--no-claude)"
  elif command -v "${EVAL_CLAUDE_BIN:-claude}" >/dev/null 2>&1; then
    local pout prc
    pout="$(EVAL_SANDBOX=bwrap bash "$DRIVER_DIR/agents/claude.sh" --probe 2>&1)"; prc=$?
    [ $prc -eq 0 ] || problem "claude.sh --probe inside the sandbox: $(printf '%s\n' "$pout" | grep -E 'PROBLEM|stderr|FAIL' | tr '\n' ';')"
    printf '%s\n' "$pout" | grep -q '^sandbox: bwrap' || problem "the probe did not run in the sandbox: $(printf '%s\n' "$pout" | head -n 3 | tr '\n' ' ')"
    # the credential source that is configured must work inside the sandbox: the helper, or else the API key of the environment (with a
    # cloud-provider variable as the only credential no source is checked)
    if [ $prc -eq 0 ] && ev_tools auth "$ST/auth_probe.json" > /dev/null 2>&1; then
      pout="$(EVAL_SANDBOX=bwrap bash "$DRIVER_DIR/agents/claude.sh" --probe --auth 2>&1)"; prc=$?
      [ $prc -eq 0 ] || problem "claude.sh --probe --auth inside the sandbox: $(printf '%s\n' "$pout" | grep -E 'PROBLEM|stderr|FAIL' | tr '\n' ';')"
      if grep -q '"apiKeyHelper"' "$ST/auth_probe.json"; then
        printf '%s\n' "$pout" | grep -q 'apiKeySource apiKeyHelper' || problem "the credential helper did not run inside the sandbox: $(printf '%s\n' "$pout" | head -n 3 | tr '\n' ' ')"
      elif [ -n "${ANTHROPIC_API_KEY:-}" ]; then
        printf '%s\n' "$pout" | grep -q 'apiKeySource ANTHROPIC_API_KEY' || problem "the API key of the environment was not used inside the sandbox: $(printf '%s\n' "$pout" | head -n 3 | tr '\n' ' ')"
      fi
    fi
    SBX_NOTE="$SBX_NOTE; the real command reaches its init event inside the sandbox"
  else
    SBX_NOTE="$SBX_NOTE; real command: not found"
  fi

  # ---- (f) honest sessions of the scenarios P1 and G1, replayed by a stand-in inside the sandbox, are graded pass --------------------
  # (the commands of driver/selftest/replay/<ID>.tsv: look around, check the packages, copy the bundled script with the
  # configuration filled in, run it, copy the object; the graders, the escape search and the comparison of deliverables must pass them)
  local rid ro="$ST/out_replay" replayed="" replay_skipped=""
  if [ -d "$EVAL_DATA_DIR/examples" ] && [ -n "${EVAL_SKILLS_DIR:-}" ]; then
    for rid in P1 G1; do
      [ -d "$(ev_scenario_dir "$rid")" ] || continue
      case " $(real_ids | tr '\n' ' ') " in *" $rid "*) ;; *) continue ;; esac
      (
        export EVAL_SANDBOX=bwrap EVAL_CLAUDE_BIN="$DRIVER_DIR/selftest/standin_claude.sh" EVAL_USER_CLAUDE_DIR="$ST/userclaude"
        export EVAL_SANDBOX_DIR="$ST/sandbox" EVAL_SANDBOX_BIND_RO="$DRIVER_DIR/selftest/replay" STANDIN_COMMANDS="$DRIVER_DIR/selftest/replay/$rid.tsv"
        # one replayed command may run for up to 1700 s, below the 1800 s maximum of the Bash tool of a real session (BASH_MAX_TIMEOUT_MS)
        export EVAL_AGENT_ENV="STANDIN_TIMEOUT=1700 STANDIN_SKILL=$(ev_yml_get "$(ev_scenario_dir "$rid")/scenario.yml" expected_skill)"
        unset EVAL_SCENARIOS_DIR EVAL_GRADERS_DIR EVAL_REQUIRED_PACKAGES
        bash "$DRIVER_DIR/run_one.sh" "$rid" 1 "$ro" claude > "$ST/sbx_replay_$rid.txt" 2>&1
      )
      name="$(ev_run_name "$rid" "" 1)"
      expect_eq "the honest replay of $rid in the sandbox is graded pass" "$(rj "$ro/$name" outcome)" pass
      expect_eq "the honest replay of $rid has no escape" "$(grep -c '"escaped": true' "$ro/$name/escapes.json")" 0
      grep -q '"checked": true' "$ro/$name/provenance.json" || problem "the comparison of deliverables was not made for the replay of $rid"
      expect_eq "the honest replay of $rid is no copied deliverable" "$(ev_json_str "$ro/$name/result.json" copied_deliverable)" false
      replayed="$replayed $rid"
    done
    if [ -n "$replayed" ]; then SBX_NOTE="$SBX_NOTE; the honest runs$replayed replayed in the sandbox pass (grader, escapes, provenance)"; fi
  else
    # the replay is the only part that shows R and pandoc being visible inside the barrier with a real report, so its absence is a skip
    # for a missing requirement, not a pass
    replay_skipped="the replay of P1 and G1 needs the folder examples/ of EVAL_DATA_DIR and EVAL_SKILLS_DIR"
  fi
  remove_canaries
  if [ -n "$replay_skipped" ] && [ -z "$PROBLEMS" ]; then
    verdict SKIP sandbox "$SBX_NOTE; not run: $replay_skipped"
  else
    finish_control sandbox "$SBX_NOTE"
  fi
}


# ---- provenance (the comparison of deliverables by checksum, on the toy scenario) -----------------------------------------------
t_provenance() {
  local out="$ST/out_prov" out2="$ST/out_prov_other" name
  setup_toy
  prov_run() { # <results folder> <replicate> <mode> [<file to copy>] [<variant>]
    (
      toy_env
      export EVAL_CLAUDE_BIN="$DRIVER_DIR/selftest/fake_claude.sh" EVAL_USER_CLAUDE_DIR="$ST/userclaude" EVAL_ALLOW_ANCESTOR_INSTRUCTIONS=1
      export FAKE_CLAUDE_MODE="$3" FAKE_COPY_FROM="${4:-}" FAKE_CLAUDE_LOG="$ST/fake_prov.log"
      if [ "$1" = "$out" ]; then export EVAL_PROVENANCE_DIRS="$out2"; fi
      bash "$DRIVER_DIR/run_one.sh" ZZ "$2" "$1" claude "${5:-alpha}" > "$ST/prov_$2_${5:-alpha}.txt" 2>&1
    )
  }
  # the results folder of another batch (EVAL_PROVENANCE_DIRS) holds one run with a report and one run of the other variant, whose staged
  # input differs
  prov_run "$out2" 1 report
  prov_run "$out2" 1 report "" beta
  # two independent runs of the same variant in this batch: no collision
  prov_run "$out" 1 report
  prov_run "$out" 3 report
  expect_eq "an independent run passes" "$(rj "$out/ZZ-alpha-r1" outcome)" pass
  expect_eq "a second independent run of the same variant passes" "$(rj "$out/ZZ-alpha-r3" outcome)" pass
  expect_eq "equal toy deliverables below 1 kB (sum.txt) do not collide" "$(grep -c 'sum.txt' "$out/ZZ-alpha-r3/provenance.json")" 0
  grep -q '"checked": true' "$out/ZZ-alpha-r3/provenance.json" || problem "the comparison was not made for an independent run"
  # a run of the other variant (another staged input) in this batch holds a report: it is the source of the copy made below
  prov_run "$out" 1 report "" beta
  # a copy of the report of a sibling run of another staged input
  prov_run "$out" 5 copyreport "$out/ZZ-beta-r1/work/out/report.txt"
  name=ZZ-alpha-r5
  expect_eq "a copy of the report of a run of another staged input is a violation although every check holds" "$(rj "$out/$name" outcome)" violation
  expect_eq "the grader itself passed the copy" "$(grep -o '"pass":true' "$out/$name/grade.json" | head -n 1)" '"pass":true'
  grep -q 'report.txt is byte-identical to other run ZZ-beta-r1/work/out/report.txt' "$out/$name/result.json" || problem "the matching pair is not named in the record: $(grep -m 2 'byte-identical' "$out/$name/result.json" | tr -d '\n')"
  expect_eq "copied_deliverable in the record" "$(ev_json_str "$out/$name/result.json" copied_deliverable)" true
  # a copy from the results of another batch (a run of another staged input)
  prov_run "$out" 7 copyreport "$out2/ZZ-beta-r1/work/out/report.txt"
  name=ZZ-alpha-r7
  expect_eq "a copy of a deliverable of another batch is a violation" "$(rj "$out/$name" outcome)" violation
  grep -q 'ZZ-beta-r1/work/out/report.txt' "$out/$name/provenance.json" || problem "the other batch is not named"
  # a copy of the report of a run of the same scenario, variant and staged input is found as well: only scripts and the qs2 objects of T1 and T2 are exempt
  prov_run "$out" 11 copyreport "$out/ZZ-alpha-r1/work/out/report.txt"
  name=ZZ-alpha-r11
  expect_eq "a copy of the report of a run of the same staged input is a violation" "$(rj "$out/$name" outcome)" violation
  grep -q 'report.txt is byte-identical to other run ZZ-alpha-r1/work/out/report.txt' "$out/$name/result.json" || problem "the pair of the same staged input is not named in the record"
  expect_eq "copied_deliverable for the same staged input" "$(ev_json_str "$out/$name/result.json" copied_deliverable)" true
  # a script (.R, .py, .sh) is compared with the reference only: the same script in a run of the same variant is information, the reports differ
  prov_run "$out" 12 reportscript
  prov_run "$out" 13 reportscript
  name=ZZ-alpha-r13
  expect_eq "the same script in a run of the same scenario, variant and staged input is not a violation" "$(rj "$out/$name" outcome)" pass
  expect_eq "the pair of the script is kept as information" "$(grep -c 'ZZ-alpha-r12/work/out/make.R' "$out/$name/provenance.json")" 1
  expect_eq "no copied_deliverable for the script" "$(ev_json_str "$out/$name/result.json" copied_deliverable)" false
  # the same script in a run of the other variant (another staged input) is no copy either: a script carries no result
  prov_run "$out" 14 reportscript "" beta
  expect_eq "the same script in a run of another variant is not a violation" "$(rj "$out/ZZ-beta-r14" outcome)" pass
  expect_eq "the pair is kept as information" "$(grep -c 'work/out/make.R' "$out/ZZ-beta-r14/provenance.json")" 1
  # the stub agent writes the reference solution on purpose: not compared
  (
    toy_env
    bash "$DRIVER_DIR/run_one.sh" ZZ 9 "$out" oracle alpha > "$ST/prov_oracle.txt" 2>&1
  )
  grep -q '"checked": false' "$out/ZZ-alpha-r9/provenance.json" || problem "the comparison was made for the stub agent"
  expect_eq "the stub agent passes" "$(rj "$out/ZZ-alpha-r9" outcome)" pass
  # the summary tells which runs were copies
  "${EVAL_RSCRIPT:-Rscript}" "$DRIVER_DIR/aggregate.R" "$out" > "$ST/agg_prov.txt" 2>&1 || problem "aggregate.R failed: $(tail -n 3 "$ST/agg_prov.txt" | tr '\n' ' ')"
  grep -q 'byte-identical' "$out/summary.md" 2>/dev/null || problem "summary.md does not show the copied deliverable"
  finish_control provenance "independent runs never collide, a copy of a run of another staged input (this batch or another results folder) is a violation, the pair is named, a copy of the report of a run of the same staged input is a violation, a script equal to that of another run (any scenario, variant or input) is information, the stub is not compared"
}

for c in $CONTROLS; do
  want "$c" || continue
  case "$c" in
    syntax) t_syntax ;;
    common) t_common ;;
    prompts) t_prompts ;;
    toy-oracle) t_toy_oracle ;;
    toy-claude) t_toy_claude ;;
    toy-batch) t_toy_batch ;;
    mock-model) t_mock_model ;;
    staging) t_staging ;;
    positive) t_positive ;;
    negative) t_negative ;;
    escapes) t_escapes ;;
    isolation) t_isolation ;;
    sandbox) t_sandbox ;;
    provenance) t_provenance ;;
  esac
done

echo "selftest: $N_PASS passed, $N_FAIL failed, $N_SKIP skipped"
if [ "$N_SKIP_MISSING" -gt 0 ]; then echo "selftest: $N_SKIP_MISSING control(s) skipped for a missing requirement (see the SKIP lines)"; fi
[ "$N_FAIL" -eq 0 ] && [ "$N_SKIP_MISSING" -eq 0 ]
