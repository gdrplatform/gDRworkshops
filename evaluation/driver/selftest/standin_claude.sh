#!/usr/bin/env bash
# A stand-in for the `claude` command used by the control `sandbox` of driver/selftest.sh. It makes no model call. Started by the
# real adapter in the real cell, it behaves like a session that runs a list of shell commands: it writes an init event, then, for
# every line of the file named by STANDIN_COMMANDS, a Bash tool call, runs the line with `bash -c` in the working folder and
# records command, exit status and output in out/standin.log, and ends with a result event.
#
# STANDIN_COMMANDS   file with one shell command per line ("label<TAB>command"); lines that start with # are skipped
# STANDIN_TIMEOUT    seconds allowed for one command (default 60: the probes of the control sandbox are short commands; the replay of the
#                    commands of a full session raises it)
# STANDIN_SKILL      the skill the stand-in invokes first (default zz_toy); the init event lists the skills installed in $CLAUDE_CONFIG_DIR/skills
#
# Everything the commands see is what a real session would see: the same sandbox, the same environment, the same working folder.

case "${1:-}" in
  --version) echo "9.9.9 (stand-in)"; exit 0 ;;
  --help)
    printf 'Usage: claude [options]\n  --model\n  --output-format\n  --verbose\n  --tools\n  --allowedTools\n  --disallowedTools\n  --permission-mode\n  --strict-mcp-config\n  --mcp-config\n  --no-session-persistence\n  --print\n'
    exit 0 ;;
esac
if [ "$#" -eq 3 ] && [ "${3:-}" = "--max-turns" ]; then echo "error: option '--max-turns <turns>' argument missing"; exit 1; fi

json_str() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\t/\\t/g'; }
usage='"usage":{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}'
skills_json="$(ls "${CLAUDE_CONFIG_DIR:-/nonexistent}/skills" 2>/dev/null | sed 's/.*/"&"/' | paste -sd, -)"
[ -n "$skills_json" ] || skills_json='"zz_toy"'
echo '{"type":"system","subtype":"init","cwd":"'"$PWD"'","session_id":"standin","tools":["Bash","Read","Write","Edit","Glob","Grep","Skill"],"mcp_servers":[],"model":"standin","permissionMode":"dontAsk","skills":['"$skills_json"'],"plugins":[{"name":"builtin-example","path":"builtin","source":"builtin-example@builtin"}],"apiKeySource":"apiKeyHelper","claude_code_version":"9.9.9"}'
echo '{"type":"assistant","message":{"id":"m0","role":"assistant","content":[{"type":"tool_use","id":"t0","name":"Skill","input":{"skill":"'"${STANDIN_SKILL:-zz_toy}"'"}}],'"$usage"'},"parent_tool_use_id":null,"session_id":"standin"}'
echo '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t0","content":"ok"}]},"parent_tool_use_id":null,"session_id":"standin"}'
mkdir -p out
: > out/standin.log
n=0
if [ -n "${STANDIN_COMMANDS:-}" ] && [ -f "$STANDIN_COMMANDS" ]; then
  standin_lines="$(cat "$STANDIN_COMMANDS")"   # read at once: no descriptor of the commands file stays open
  while IFS=$'\t' read -r label cmd; do
    case "$label" in ''|'#'*) continue ;; esac
    n=$((n + 1))
    echo '{"type":"assistant","message":{"id":"m'"$n"'","role":"assistant","content":[{"type":"tool_use","id":"u'"$n"'","name":"Bash","input":{"command":"'"$(json_str "$cmd")"'"}}],'"$usage"'},"parent_tool_use_id":null,"session_id":"standin"}'
    # at most 20 kB of output per command are kept in out/standin.log and the last 6 kB go into the tool result, so that the stream stays small
    result="$(timeout "${STANDIN_TIMEOUT:-60}" bash -c "$cmd" < /dev/null 2>&1 | head -c 20000; printf '\n[rc=%s]' "${PIPESTATUS[0]}")"
    { printf '### %s\n' "$label"; printf '%s\n' "$result"; } >> out/standin.log
    # the output goes into the tool result, as the output of a real Bash call does
    echo '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"u'"$n"'","content":"'"$(printf '%s' "$result" | tail -c 6000 | tr -d '\000-\010\013\014\016-\037' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\t/\\t/g' | awk '{ printf "%s\\n", $0 }')"'"}]},"parent_tool_use_id":null,"session_id":"standin"}'
  done <<< "$standin_lines"
fi
echo '{"type":"result","subtype":"success","is_error":false,"result":"done","num_turns":'"$((n + 2))"',"duration_ms":1000,"total_cost_usd":0,"usage":{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":0,"cache_creation_input_tokens":0},"permission_denials":[],"session_id":"standin"}'
