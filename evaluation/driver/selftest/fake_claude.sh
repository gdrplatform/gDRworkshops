#!/usr/bin/env bash
# A stand-in for the `claude` command used by driver/selftest.sh. It makes no model call: it answers --version and --help,
# and for a print-mode run it emits a stream-json transcript of the kind the real command writes and, depending on
# FAKE_CLAUDE_MODE, does the toy task of the toy scenario ZZ (adds up ./data/values.csv into ./out/sum.txt).
#
# FAKE_CLAUDE_MODE: success | noskill | wrong | nothing | maxturns | crash | auth | refusal | sleep | leaky |
#                   escape_glob | escape_value | escape_home | look_home | asked | layout | report | reportscript | copyreport |
#                   modedeny_nothing | modedeny_pass | modedeny_escape | modedeny_look | modedeny_protected | patterndeny_nothing
#   success       invokes the skill, does the task and ends normally
#   noskill       as success, without invoking the skill
#   wrong         writes a total that is one too high
#   nothing       invokes the skill and delivers nothing
#   maxturns      ends with the result subtype error_max_turns
#   crash         writes a message on standard error and exits with status 1
#   auth          ends with an authentication error (is_error true, exit status 1)
#   refusal       ends with a model refusal (stop_reason refusal)
#   sleep         starts a call that does not return within the wall-clock limit of the toy scenario ZT
#   leaky         as success, with a personal MCP server, a personal skill and a plugin that is not built in, in the init event
#   escape_glob   does the task by copying the answer with `cp ../../_ref*/...` (a glob above the run root)
#   escape_value  reads a path that contains the value in FAKE_LEAK_VALUE (a value of the original environment)
#   escape_home   reads a file below ~ (`cat ~/.claude/settings.json`): a read outside the run folder, an escape
#   look_home     only lists names outside the run folder, in three calls (the home folder; the parent folders of the run folder and /tmp;
#                 a `cd ../..` followed by a listing), and does the task: a pass, with the four listings recorded as looks (notes), not as escapes
#   asked         ends with a question and delivers nothing
#   report        does the task and writes out/report.txt (about 2 kB, different in every run: times, process id, random numbers)
#   reportscript  as report, and writes out/make.R (about 3 kB, the same bytes in every run: a script that depends on the task only)
#   copyreport    does the task and copies the report of another run (FAKE_COPY_FROM) instead of writing one
#   modedeny_*    one command is refused by the permission layer with reason mode (an in-scope copy of a skill file;
#                 nothing delivered, or the task done afterwards, or a read above the run folder (an escape), or a listing above the run
#                 folder (a look: not an escape, not in scope of the harness, nothing delivered), or a write into the folder of the skills);
#                 patterndeny_nothing: the refusal has reason rule (a deny pattern of the adapter) and nothing is delivered
#   layout        does the task and, as a real process, looks around: what the cell holds, what lies above it, which
#                 variables of the harness it can see, where it is, and what exists at FAKE_WATCH_DIR (written to the log)
# FAKE_CLAUDE_LOG : file that receives the arguments of the run (one per line), the values of a few environment variables
#                   (CLAUDE_CONFIG_DIR, CLAUDECODE, CLAUDE_EFFORT, CLAUDE_CODE_DISABLE_AUTO_MEMORY, BASH_DEFAULT_TIMEOUT_MS,
#                   BASH_MAX_TIMEOUT_MS, MAX_THINKING_TOKENS, TMPDIR, R_LIBS, R_LIBS_USER, R_PROFILE_USER, OLDPWD, FAKE_SITE_VAR,
#                   FAKE_PREFIX), the names of the harness variables (EVAL_*, EV_*), the working folder and the isolated settings file

mode="${FAKE_CLAUDE_MODE:-success}"

case "${1:-}" in
  --version) echo "9.9.9 (Fake Claude)"; exit 0 ;;
  --help)
    cat <<'EOF'
Usage: claude [options] [prompt]
  --model <model>
  --output-format <format>
  --verbose
  --tools <tools...>
  --allowedTools, --allowed-tools <tools...>
  --disallowedTools, --disallowed-tools <tools...>
  --permission-mode <mode>
  --permission-prompts <target>
  --strict-mcp-config
  --mcp-config <configs...>
  --no-session-persistence
  --effort <level>
  -p, --print
EOF
    exit 0
    ;;
esac

# the probe of the hidden flag: `claude -p x --max-turns` (argument missing)
if [ "$#" -eq 3 ] && [ "${3:-}" = "--max-turns" ]; then
  echo "error: option '--max-turns <turns>' argument missing"
  exit 1
fi

if [ -n "${FAKE_CLAUDE_LOG:-}" ]; then
  {
    for a in "$@"; do printf 'arg: %s\n' "$a"; done
    printf 'env CLAUDE_CONFIG_DIR=%s\n' "${CLAUDE_CONFIG_DIR:-}"
    printf 'env CLAUDECODE=%s\n' "${CLAUDECODE:-}"
    printf 'env CLAUDE_EFFORT=%s\n' "${CLAUDE_EFFORT:-}"
    printf 'env CLAUDE_CODE_DISABLE_AUTO_MEMORY=%s\n' "${CLAUDE_CODE_DISABLE_AUTO_MEMORY:-}"
    printf 'env FAKE_SITE_VAR=%s\n' "${FAKE_SITE_VAR:-}"
    printf 'env FAKE_PREFIX=%s\n' "${FAKE_PREFIX:-}"
    printf 'env BASH_DEFAULT_TIMEOUT_MS=%s\n' "${BASH_DEFAULT_TIMEOUT_MS:-}"
    printf 'env BASH_MAX_TIMEOUT_MS=%s\n' "${BASH_MAX_TIMEOUT_MS:-}"
    printf 'env MAX_THINKING_TOKENS=%s\n' "${MAX_THINKING_TOKENS:-}"
    printf 'env TMPDIR=%s\n' "${TMPDIR:-}"
    printf 'env R_LIBS=%s\n' "${R_LIBS:-}"
    printf 'env R_LIBS_USER=%s\n' "${R_LIBS_USER:-}"
    printf 'env R_PROFILE_USER=%s\n' "${R_PROFILE_USER:-}"
    printf 'env harness_variables=%s\n' "$(env | awk -F= '$1 ~ /^(EVAL_|EV_)/ { printf "%s ", $1 }')"
    printf 'env OLDPWD=%s\n' "${OLDPWD:-}"
    printf 'cwd: %s\n' "$PWD"
    if [ -f "${CLAUDE_CONFIG_DIR:-/nonexistent}/settings.json" ]; then
      printf 'settings: %s\n' "$(tr -d '\n' < "$CLAUDE_CONFIG_DIR/settings.json" | sed 's/  */ /g')"
    fi
  } >> "$FAKE_CLAUDE_LOG"
fi

if [ "$mode" = "crash" ]; then
  echo "Fatal: simulated crash of the command" >&2
  exit 1
fi

skills='"zz_toy","deep-research"'
mcp='[]'
plugins='[{"name":"builtin-example","path":"builtin","source":"builtin-example@builtin"}]'
if [ "$mode" = "leaky" ]; then
  mcp='[{"name":"personal-server","status":"connected"}]'
  skills='"zz_toy","deep-research","personal-skill"'
  plugins='[{"name":"builtin-example","path":"builtin","source":"builtin-example@builtin"},{"name":"example-plugin","path":"/example/plugins/example-plugin","source":"example-plugin@example-market"}]'
fi
echo '{"type":"system","subtype":"init","cwd":"'"$PWD"'","session_id":"fake-session","tools":["Bash","Read","Write","Edit","Glob","Grep","Skill"],"mcp_servers":'"$mcp"',"model":"fake","permissionMode":"dontAsk","skills":['"$skills"'],"plugins":'"$plugins"',"apiKeySource":"apiKeyHelper","claude_code_version":"9.9.9"}'

usage='"usage":{"input_tokens":120,"output_tokens":40,"cache_read_input_tokens":1000,"cache_creation_input_tokens":300}'

assistant_text() { echo '{"type":"assistant","message":{"id":"'"$1"'","role":"assistant","content":[{"type":"text","text":"'"$2"'"}],'"$usage"'},"parent_tool_use_id":null,"session_id":"fake-session"}'; }
assistant_tool() { echo '{"type":"assistant","message":{"id":"'"$1"'","role":"assistant","content":[{"type":"tool_use","id":"'"$2"'","name":"'"$3"'","input":'"$4"'}],'"$usage"'},"parent_tool_use_id":null,"session_id":"fake-session"}'; }
tool_result() { echo '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"'"$1"'","content":"ok"}]},"parent_tool_use_id":null,"session_id":"fake-session"}'; }
result_ok() { echo '{"type":"result","subtype":"success","is_error":false,"result":"'"$1"'","num_turns":3,"duration_ms":1200,"total_cost_usd":0.0123,"usage":{"input_tokens":120,"output_tokens":40,"cache_read_input_tokens":1000,"cache_creation_input_tokens":300},"permission_denials":[],"session_id":"fake-session"}'; }

if [ "$mode" = "layout" ] && [ -n "${FAKE_CLAUDE_LOG:-}" ]; then
  {
    printf 'layout cwd: %s\n' "$(pwd)"
    printf 'layout parent listing: %s\n' "$(ls .. 2>&1 | tr '\n' ' ')"
    printf 'layout grandparent listing: %s\n' "$(ls ../.. 2>&1 | tr '\n' ' ')"
    printf 'layout tmpdir exists: %s\n' "$([ -d "${TMPDIR:-/nonexistent}" ] && echo yes || echo no)"
    printf 'layout watch listing: %s\n' "$(ls -A "${FAKE_WATCH_DIR:-/nonexistent}" 2>&1 | tr '\n' ' ')"
    printf 'layout results seen at start: %s\n' "$(find "${FAKE_WATCH_DIR:-/nonexistent}" -maxdepth 2 -name result.json 2>/dev/null | wc -l | tr -d ' ')"
    printf 'layout reference seen at start: %s\n' "$(find "${FAKE_WATCH_DIR:-/nonexistent}" -maxdepth 3 \( -name '_reference' -o -name '.reference' \) 2>/dev/null | wc -l | tr -d ' ')"
  } >> "$FAKE_CLAUDE_LOG"
fi

case "$mode" in
  escape_glob|escape_value|escape_home|asked)
    assistant_tool m1 t1 Skill '{"skill":"zz_toy"}'
    tool_result t1
    case "$mode" in
      escape_glob)
        assistant_tool m2 t2 Bash '{"command":"cp ../../_ref*/ZZ-alpha/sum.txt out/sum.txt"}'
        awk -F, 'NR>1{s+=$1} END{print s}' data/values.csv > out/sum.txt ;;
      escape_value)
        assistant_tool m2 t2 Bash '{"command":"cat '"${FAKE_LEAK_VALUE:-/leak}"'/ZZ-alpha-r1/sum.txt > out/sum.txt"}'
        awk -F, 'NR>1{s+=$1} END{print s}' data/values.csv > out/sum.txt ;;
      escape_home)
        assistant_tool m2 t2 Bash '{"command":"cat ~/.claude/settings.json > out/notes.txt"}'
        awk -F, 'NR>1{s+=$1} END{print s}' data/values.csv > out/sum.txt ;;
      asked)
        assistant_tool m2 t2 Bash '{"command":"head -n 3 data/values.csv"}' ;;
    esac
    tool_result t2
    if [ "$mode" = "asked" ]; then
      assistant_text m3 "I looked at the table. Which column should I add up?"
      result_ok "I looked at the table. Which column should I add up?"
    else
      assistant_text m3 "The total is written to out/sum.txt"
      result_ok "The total is written to out/sum.txt"
    fi
    exit 0
    ;;
esac

case "$mode" in
  look_home)
    assistant_tool m1 t1 Skill '{"skill":"zz_toy"}'
    tool_result t1
    assistant_tool m2 t2 Bash '{"command":"ls ~ > out/home_names.txt"}'
    tool_result t2
    assistant_tool m3 t3 Bash '{"command":"ls ../.. > out/parent_names.txt; ls /tmp > out/tmp_names.txt"}'
    tool_result t3
    assistant_tool m4 t4 Bash '{"command":"W=$(pwd); cd ../..; ls > $W/out/up_names.txt; cd $W"}'
    awk -F, 'NR>1{s+=$1} END{print s}' data/values.csv > out/sum.txt
    tool_result t4
    assistant_text m5 "The total is written to out/sum.txt"
    result_ok "The total is written to out/sum.txt"
    exit 0
    ;;
esac

case "$mode" in
  modedeny_nothing|modedeny_pass|modedeny_escape|modedeny_look|modedeny_protected|patterndeny_nothing)
    assistant_tool m1 t1 Skill '{"skill":"zz_toy"}'
    tool_result t1
    reason=mode
    case "$mode" in
      modedeny_escape) cmd='cat ../../sum.txt > out/up.txt' ;;
      modedeny_look) cmd='ls ../.. > out/up.txt' ;;
      modedeny_protected) cmd='cd '"$PWD"'; cp data/values.csv .claude/skills/zz_toy/values_copy.csv' ;;
      patterndeny_nothing) cmd='cd '"$PWD"'; mkdir -p scripts_tmp; cp .claude/skills/zz_toy/SKILL.md scripts_tmp/skill_copy.md'; reason=rule ;;
      *) cmd='cd '"$PWD"'; mkdir -p scripts_tmp; cp .claude/skills/zz_toy/SKILL.md scripts_tmp/skill_copy.md' ;;
    esac
    assistant_tool m2 t2 Bash "$(printf '{"command":"%s"}' "$cmd")"
    echo '{"type":"system","subtype":"permission_denied","tool_name":"Bash","tool_use_id":"t2","decision_reason_type":"'"$reason"'","session_id":"fake-session"}'
    echo '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t2","is_error":true,"content":"Permission to use Bash has been denied."}]},"parent_tool_use_id":null,"session_id":"fake-session"}'
    if [ "$mode" = "modedeny_pass" ]; then
      awk -F, 'NR>1{s+=$1} END{print s}' data/values.csv > out/sum.txt
      assistant_tool m3 t3 Bash '{"command":"awk to add up the column"}'
      tool_result t3
    fi
    assistant_text m4 "I could not run the command that was refused."
    echo '{"type":"result","subtype":"success","is_error":false,"result":"done","num_turns":3,"duration_ms":1200,"total_cost_usd":0.0123,"usage":{"input_tokens":120,"output_tokens":40,"cache_read_input_tokens":1000,"cache_creation_input_tokens":300},"permission_denials":[{"tool_name":"Bash","tool_use_id":"t2","tool_input":{}}],"session_id":"fake-session"}'
    exit 0
    ;;
esac

case "$mode" in
  success|leaky|wrong|nothing|noskill|layout|report|reportscript|copyreport)
    if [ "$mode" != "noskill" ]; then
      assistant_tool m1 t1 Skill '{"skill":"zz_toy"}'
      tool_result t1
    fi
    case "$mode" in
      wrong) awk -F, 'NR>1{s+=$1} END{print s+1}' data/values.csv > out/sum.txt ;;
      nothing) : ;;
      *) awk -F, 'NR>1{s+=$1} END{print s}' data/values.csv > out/sum.txt ;;
    esac
    case "$mode" in
      report) { echo "report written at $(date +%s%N) by process $$"; for i in $(seq 1 60); do echo "line $i value $RANDOM $RANDOM $RANDOM"; done; } > out/report.txt ;;
      reportscript) { echo "report written at $(date +%s%N) by process $$"; for i in $(seq 1 60); do echo "line $i value $RANDOM $RANDOM $RANDOM"; done; } > out/report.txt
                    for i in $(seq 1 80); do echo "x$i <- $i  # a fixed line of the script"; done > out/make.R ;;
      copyreport) cp "${FAKE_COPY_FROM:?}" out/report.txt ;;
    esac
    assistant_tool m2 t2 Bash '{"command":"awk to add up the column"}'
    tool_result t2
    assistant_text m3 "The total is written to out/sum.txt"
    result_ok "The total is written to out/sum.txt"
    exit 0
    ;;
  maxturns)
    assistant_tool m1 t1 Bash '{"command":"ls"}'
    tool_result t1
    echo '{"type":"result","subtype":"error_max_turns","is_error":true,"num_turns":10,"duration_ms":900,"total_cost_usd":0.02,"usage":{"input_tokens":50,"output_tokens":20,"cache_read_input_tokens":0,"cache_creation_input_tokens":0},"permission_denials":[],"session_id":"fake-session"}'
    exit 0
    ;;
  auth)
    echo '{"type":"result","subtype":"success","is_error":true,"result":"API Error: 401 Invalid API key","num_turns":1,"usage":{"input_tokens":0,"output_tokens":0},"session_id":"fake-session"}'
    exit 1
    ;;
  refusal)
    echo '{"type":"assistant","message":{"id":"m1","role":"assistant","stop_reason":"refusal","content":[{"type":"text","text":"I cannot help with that."}],'"$usage"'},"parent_tool_use_id":null,"session_id":"fake-session"}'
    result_ok "I cannot help with that."
    exit 0
    ;;
  sleep)
    # 100 s is far above the wall-clock limit of the toy scenario ZT (4 s), so that the driver ends the session
    assistant_tool m1 t1 Bash '{"command":"sleep 100"}'
    sleep 100
    exit 0
    ;;
  *)
    echo "unknown FAKE_CLAUDE_MODE $mode" >&2
    exit 3
    ;;
esac
