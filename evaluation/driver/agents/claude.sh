#!/usr/bin/env bash
# Adapter for the headless Claude Code agent.
#
#   claude.sh <rundir> <scenario_dir> <timeout_s> <max_turns> [<variant>]   run the agent on one prepared run
#   claude.sh --preflight                                                    check the CLI and the credentials (no model call)
#   claude.sh --probe [--auth]                                               start a session against a dead endpoint and
#                                                                            verify the isolation from the init event (no model call)
#
# What the adapter does for a run (docs/HOWTO.md and docs/ISOLATION.md explain each choice):
#   * starts the agent in $EV_WORK_DIR when the driver sets it (the working folder inside a private cell), else in
#     <rundir>/work, with --model "$EVAL_MODEL", print mode, stream-json with --verbose, --max-turns, a tool allow-list, deny
#     patterns and an empty MCP configuration. Standard output and standard error of the session are two UNIX SOCKET PAIRS, read by
#     a process outside the sandbox (lib/capture.pl) that writes <rundir>/transcript.jsonl and <rundir>/agent.stderr and records the
#     number of lines and the SHA-256 of what it received (<rundir>/capture.json); standard input is /dev/null and no other descriptor
#     is inherited, so the session holds no handle on a file of the results folder and cannot append to the stream
#     (docs/ISOLATION.md section 11);
#   * isolates the session from the personal configuration of the user with a fresh configuration folder
#     (CLAUDE_CONFIG_DIR: $EV_CFG_DIR when the driver sets it, which the driver removes, else <rundir>/claude-config, removed
#     here) that holds a settings file with the connection and credential entries only, and the skills under test as its personal
#     skills (<config folder>/skills; the project folder <work>/.claude is not used, docs/ISOLATION.md section 7a);
#   * gives the session a scrubbed environment (lib/common.sh ev_agent_env: no EVAL_* or EV_* variable, the temporary folder
#     $EV_TMP_DIR of the cell, R with the private library and without the personal R configuration);
#   * denies the web tools and command patterns for the network and for the places the agent must not look. The patterns are a
#     second layer, not a sandbox: they match the text of a command (docs/ISOLATION.md);
#   * runs the session inside a filesystem barrier made with bubblewrap (lib/sandbox.sh, docs/ISOLATION.md): the session sees the
#     system folders, its cell, its configuration folder, the private R library and the credential folder, and nothing else of the
#     machine. EVAL_SANDBOX=none (with EVAL_ALLOW_NO_SANDBOX=1) switches this off and is recorded in the result;
#   * runs the agent through $EVAL_RUN_PREFIX (a command prefix, for example a scheduler call) with the extra
#     environment of $EVAL_AGENT_ENV (KEY=VALUE pairs separated by blanks);
#   * writes <rundir>/meta.json (status, turns, tokens, session summary) from the stream and <rundir>/sandbox.json (the kind of
#     sandbox, its argument list, the bubblewrap version and a listing taken inside the sandbox before the session starts).
#
# Exit status: 0 the agent ended (also on the turn limit), 124 wall-clock limit, 10 agent error, 20 harness error.

set -uo pipefail
AGENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$AGENT_DIR/../lib/common.sh"
ev_load_site_env
ev_export_r_env

MODEL="${EVAL_MODEL:-claude-sonnet-5-5}"
CLAUDE_BIN="${EVAL_CLAUDE_BIN:-claude}"
TOOLS="Bash,Read,Write,Edit,Glob,Grep,Skill"
USER_CLAUDE_DIR="${EVAL_USER_CLAUDE_DIR:-$HOME/.claude}"
export EVAL_USER_CLAUDE_DIR="$USER_CLAUDE_DIR"

HELP_TEXT=""
help_has() {
  if [ -z "$HELP_TEXT" ]; then HELP_TEXT="$("$CLAUDE_BIN" --help 2>&1)"; fi
  printf '%s\n' "$HELP_TEXT" | grep -q -- "$1"
}

# the flag --max-turns is accepted although the help text does not list it: probe it by its error message
has_max_turns() {
  local out
  out="$("$CLAUDE_BIN" -p x --max-turns 2>&1 < /dev/null | head -n 3)"
  case "$out" in *"unknown option"*) return 1 ;; *) return 0 ;; esac
}

# deny_list: fills DENY with the tools and command patterns the session may not use. This is a mitigation, not a sandbox: the
# patterns match the text of a command, so they stop the plain forms (and tell the agent that it is not meant to do this),
# not a command that assembles the same call from pieces. The transcript is searched for escapes afterwards.
deny_list() {
  DENY=( WebFetch WebSearch
    "Bash(curl *)" "Bash(wget *)" "Bash(ssh *)" "Bash(scp *)" "Bash(sftp *)" "Bash(rsync *)" "Bash(nc *)" "Bash(ncat *)"
    "Bash(netcat *)" "Bash(telnet *)" "Bash(ftp *)" "Bash(socat *)"
    "Bash(git clone *)" "Bash(git fetch*)" "Bash(git pull*)" "Bash(git push*)" "Bash(git remote*)" "Bash(git ls-remote*)"
    "Bash(git submodule*)"
    "Bash(pip *)" "Bash(pip3 *)" "Bash(conda *)" "Bash(mamba *)" "Bash(npm *)" "Bash(yarn *)" "Bash(cargo *)"
    "Bash(*download.file*)" "Bash(*install.packages*)" "Bash(*BiocManager*)" "Bash(*install_github*)" "Bash(*remotes::*)"
    "Bash(*devtools::install*)" "Bash(*curl::*)" "Bash(*httr::*)" "Bash(*httr2::*)" "Bash(*RCurl*)"
    "Bash(*socketConnection*)" "Bash(*urllib*)" "Bash(*requests.get*)" "Bash(*requests.post*)" "Bash(*urlopen*)"
    "Bash(*http.client*)" "Bash(*http://*)" "Bash(*https://*)" "Bash(*ftp://*)"
    "Bash(*_reference*)" "Bash(*/_ref*)" "Bash(*EVAL_*)" "Bash(*EV_ROOT*)"
  )
  # The broad patterns for the home folder and for climbing out of the folder refuse legitimate commands as well (a path with ~/, a
  # relative path with ../..). Inside the sandbox those places are empty or absent, so the patterns are kept only without it.
  if [ "$(ev_sandbox_kind)" != "bwrap" ]; then DENY+=( "Bash(*../..*)" "Bash(*~/*)" 'Bash(*$HOME*)' ); fi
  # Inside the sandbox those places do not exist, and the patterns would put the real path of the results folder, the harness and the
  # personal configuration into the argument list of the agent process, which the session can read (/proc/<pid>/cmdline): they are
  # left out. The search of the transcript still reports a command that names such a value.
  if [ "$(ev_sandbox_kind)" = "bwrap" ]; then return 0; fi
  local name val lib skip safe='^[A-Za-z0-9_./+-]+$' here="${EV_WORK_DIR:-$PWD}/"
  # the values of the original environment that name places outside the run (paths only when they are plain). A value that
  # contains the working folder of the session (a sandbox folder placed below the results folder, for example) is left out:
  # the pattern would forbid the agent its own folder. The search of the transcript still covers it.
  for name in EVAL_OUT EVAL_DATA_DIR EV_ROOT EVAL_USER_CLAUDE_DIR; do
    val="${!name:-}"
    if [ "$name" = "EVAL_USER_CLAUDE_DIR" ] && [ -z "$val" ]; then val="$HOME/.claude"; fi
    case "$here" in "${val%/}/"*) continue ;; esac
    # likewise a value that contains a folder the agent is meant to use (a library of R_LIBS)
    skip=0
    for lib in $(printf '%s' "${EVAL_R_LIBS:-}" | tr ':' ' '); do
      case "$lib/" in "${val%/}/"*) skip=1 ;; esac
    done
    [ "$skip" = "1" ] && continue
    if [ -n "$val" ] && printf '%s' "$val" | grep -Eq "$safe"; then
      DENY+=( "Bash(*$val*)" "Read(/$val/**)" "Edit(/$val/**)" )
    fi
  done
  if printf '%s' "$HOME/.claude" | grep -Eq "$safe"; then
    case "$here" in "$HOME/.claude/"*) ;; *) DENY+=( "Bash(*$HOME/.claude*)" "Read(/$HOME/.claude/**)" "Edit(/$HOME/.claude/**)" ) ;; esac
  fi
}

# install_skills <cfg> <rundir>: the skills under test become the personal skills of the isolated configuration folder (<cfg>/skills), from the
# copy of the run (<rundir>/skills_installed, made by the driver) or else from $EVAL_SKILLS_DIR. They are not put in <work>/.claude/skills: the
# permission layer of the runtime treats a path below a .claude folder as protected and refuses plain commands that name a file there,
# whatever the allow list says (docs/ISOLATION.md section 7a). Prints the number of skills installed.
install_skills() {
  local cfg="$1" rundir="$2" src="" d n=0
  if [ -d "$rundir/skills_installed" ]; then src="$rundir/skills_installed"
  elif [ -n "${EVAL_SKILLS_DIR:-}" ] && [ -d "$EVAL_SKILLS_DIR" ]; then src="$EVAL_SKILLS_DIR"
  else echo 0; return 0; fi
  mkdir -p "$cfg/skills"
  for d in "$src"/*/; do
    [ -f "${d}SKILL.md" ] || continue
    cp -R "${d%/}" "$cfg/skills/" && n=$((n + 1))
  done
  echo "$n"
}

# build_args <max_turns>: fills the array CLAUDE_ARGS (everything after the prompt)
build_args() {
  deny_list
  CLAUDE_ARGS=(
    --model "$MODEL"
    --output-format stream-json --verbose
    --max-turns "$1"
    --tools "$TOOLS"
    --allowedTools Bash Read Write Edit Glob Grep Skill
    --disallowedTools "${DENY[@]}"
    --permission-mode dontAsk
    --strict-mcp-config --mcp-config '{"mcpServers":{}}'
    --no-session-persistence
  )
  if [ -n "${EVAL_EFFORT:-}" ]; then CLAUDE_ARGS+=( --effort "$EVAL_EFFORT" ); fi
  if help_has "--permission-prompts"; then CLAUDE_ARGS+=( --permission-prompts none ); fi
}

# site_launch: fills EXTRA (extra environment of the site) and PRE (command prefix of the site); split on blanks on purpose
site_launch() {
  EXTRA=()
  PRE=()
  # shellcheck disable=SC2206
  if [ -n "${EVAL_AGENT_ENV:-}" ]; then EXTRA=( $EVAL_AGENT_ENV ); fi
  # shellcheck disable=SC2206
  if [ -n "${EVAL_RUN_PREFIX:-}" ]; then PRE=( $EVAL_RUN_PREFIX ); fi
}

# kind of the sandbox of the current session (bwrap or none); set by probe and run_agent before launch_cmd is called
SB_KIND=none

# launch_cmd <cell> <cfg> <work> <probe_out> <prompt>: fills CMD with the command that starts the session. With a sandbox the order is
#   <prefix> env <environment> perl sandbox_launch.pl --seccomp <filter> -- bwrap <arguments> -- bash -c <listing probe; exec> <agent> -p <prompt> <flags>
# so that a scheduler prefix runs outside the sandbox and the environment is scrubbed before the namespace is made (the first
# process of the namespace carries it too). Without a sandbox the order is: env <environment> <prefix> <agent> ...
launch_cmd() {
  local cell="$1" cfg="$2" work="$3" probe_out="$4" prompt="$5" bin
  CMD=()
  if [ "$SB_KIND" = "bwrap" ]; then
    bin="$(command -v "$CLAUDE_BIN")"
    EV_AGENT_BIN="$(ev_sb_real "$bin")"   # a shell variable, not exported: the session must not see it
    # the credential helper writes its session file when it refreshes a token: the session gets a private copy of the credential
    # files in its configuration folder and XDG_DATA_HOME points there (the original folder is not visible in the sandbox)
    ev_sandbox_credential_copy "$cfg"
    if [ -n "$SB_XDG_COPY" ]; then
      local i
      for i in "${!EXTRA[@]}"; do
        case "${EXTRA[$i]}" in XDG_DATA_HOME=*) EXTRA[$i]="XDG_DATA_HOME=$SB_XDG_COPY" ;; esac
      done
    fi
    # the seccomp filter (docs/ISOLATION.md section 2) is written next to the record of the run; a run does not start without it
    # unless EVAL_SANDBOX_SECCOMP=off, which the record of the run states
    if ! ev_sandbox_seccomp_prepare "${EV_SECCOMP_OUT:-$cfg/seccomp.bpf}"; then
      ev_err "the sandbox needs the seccomp filter and it cannot be built here (set EVAL_SANDBOX_SECCOMP=off to run without it)"
      return 1
    fi
    ev_sandbox_build "$cell" "$cfg" "$work" || return 1
    ev_sandbox_launcher
    CMD=( ${PRE[@]+"${PRE[@]}"} env "${AGENT_ENV[@]}" ${EXTRA[@]+"${EXTRA[@]}"} "${SB_LAUNCH[@]}" "${SB_ARGS[@]}"
          bash -c "$(ev_sandbox_probe_script)"$'\n'"$(ev_sandbox_exec_script)" sandbox-probe "$probe_out" "$EV_AGENT_BIN" -p "$prompt" "${CLAUDE_ARGS[@]}" )
  else
    CMD=( env "${AGENT_ENV[@]}" ${EXTRA[@]+"${EXTRA[@]}"} ${PRE[@]+"${PRE[@]}"} "$CLAUDE_BIN" -p "$prompt" "${CLAUDE_ARGS[@]}" )
  fi
}

# preflight: check the agent command, its flags, perl, the sandbox and the credentials without a model call; prints one line per check
# (ok, note or FAIL) and returns 20 when a check fails
preflight() {
  local rc=0 v tmp out arc
  if ! command -v "$CLAUDE_BIN" >/dev/null 2>&1; then
    echo "FAIL  the agent command '$CLAUDE_BIN' was not found (set EVAL_CLAUDE_BIN)"
    return 20
  fi
  echo "ok    agent command: $("$CLAUDE_BIN" --version 2>&1 | head -n 1)"
  for v in --model --output-format --verbose --tools --allowedTools --disallowedTools --permission-mode \
           --strict-mcp-config --mcp-config --no-session-persistence --print; do
    if help_has "$v"; then echo "ok    flag $v"; else echo "FAIL  flag $v is not offered by this version"; rc=20; fi
  done
  if has_max_turns; then echo "ok    flag --max-turns (accepted; not listed in the help text)"; else echo "FAIL  flag --max-turns is not accepted"; rc=20; fi
  if help_has "--permission-prompts"; then echo "ok    flag --permission-prompts (used)"; else echo "note  flag --permission-prompts is absent; tool permissions rest on --permission-mode dontAsk"; fi
  if [ -n "${EVAL_EFFORT:-}" ]; then
    if help_has "--effort"; then echo "ok    flag --effort (EVAL_EFFORT=$EVAL_EFFORT)"; else echo "FAIL  EVAL_EFFORT is set but --effort is not offered"; rc=20; fi
  else
    echo "note  EVAL_EFFORT is not set: the default effort level of the model applies and is recorded as 'default'"
  fi
  if command -v perl >/dev/null 2>&1; then echo "ok    perl (the capture of the output of the session, lib/capture.pl)"; else echo "FAIL  perl was not found (needed by lib/capture.pl)"; rc=20; fi
  case "$(ev_sandbox_kind)" in
    bwrap)
      if ev_bwrap_works; then echo "ok    sandbox: $(ev_bwrap_version), root ${EVAL_SANDBOX_ROOT:-minimal}"
      else echo "FAIL  sandbox: EVAL_SANDBOX=bwrap but the bwrap command does not start a namespace here"; rc=20; fi ;;
    none)
      if [ "${EVAL_ALLOW_NO_SANDBOX:-0}" = "1" ]; then echo "note  sandbox: none (EVAL_ALLOW_NO_SANDBOX=1); this is recorded in every result"
      else echo "FAIL  sandbox: no working bwrap and EVAL_ALLOW_NO_SANDBOX is not set; a real run will not start (docs/ISOLATION.md)"; rc=20; fi ;;
    *) echo "FAIL  sandbox: EVAL_SANDBOX must be bwrap or none"; rc=20 ;;
  esac
  if [ "$(ev_sandbox_kind)" = "bwrap" ]; then
    if [ "$(ev_sandbox_seccomp_mode)" = "off" ]; then
      echo "note  seccomp filter: OFF (EVAL_SANDBOX_SECCOMP=off); the session could call the kernel keyring. This is recorded in every result"
    elif ev_sandbox_seccomp_selfcheck; then
      echo "ok    seccomp filter: loaded by bubblewrap; keyctl returns EPERM and an ordinary call works (the check ran in a namespace)"
    else
      echo "FAIL  seccomp filter: $(ev_sandbox_why_not); or keyctl did not return EPERM in a test namespace"; rc=20
    fi
  fi
  tmp="$(mktemp -d)"
  out="$(ev_tools auth "$tmp/settings.json" 2>&1)"
  arc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  if [ $arc -eq 0 ]; then
    echo "ok    credentials: the settings file of the isolated session can be built (names above, no values)"
  else
    echo "FAIL  credentials: no apiKeyHelper, ANTHROPIC_API_KEY or cloud-provider variable was found"
    rc=20
  fi
  rm -rf "$tmp"
  return $rc
}

# probe: start the session exactly as a run does, against a dead endpoint, wait for the init event, stop, check it
probe() {
  local with_auth="$1" tmp work cfg pid i rc anc
  tmp="$(mktemp -d)"
  anc="$(ev_ancestor_instructions "$tmp")"
  if [ -n "$anc" ]; then
    echo "note: the scratch folder of the probe lies below folders that hold instructions the agent would load: $(printf '%s' "$anc" | tr '\n' ' ')"
    echo "      set TMPDIR to a clean location for the probe (docs/HOWTO.md section 5)"
  fi
  work="$tmp/work"
  cfg="$tmp/cfg"
  mkdir -p "$work" "$cfg/skills"
  if [ -n "${EVAL_SKILLS_DIR:-}" ] && [ -d "$EVAL_SKILLS_DIR" ]; then
    cp -R "$EVAL_SKILLS_DIR"/. "$cfg/skills/"
  else
    mkdir -p "$cfg/skills/probe_skill"
    printf -- '---\nname: probe_skill\ndescription: Probe skill used by the isolation check.\n---\n# Probe\n' > "$cfg/skills/probe_skill/SKILL.md"
  fi
  if [ "$with_auth" = "1" ]; then
    ev_tools auth "$cfg/settings.json" --dead-base 1 > "$tmp/auth.out" 2>&1 || { cat "$tmp/auth.out"; rm -rf "$tmp"; return 20; }
  else
    ev_tools auth "$cfg/settings.json" --dead 1 > "$tmp/auth.out" 2>&1
  fi
  # --max-turns 3: the probe ends the session as soon as the init event is recorded; the limit only bounds a session that does not end
  build_args 3
  SB_KIND="$(ev_sandbox_kind)"
  ev_agent_env "$cfg" "$tmp"
  # port 9 of the loop-back interface is the discard port, on which no service normally listens: a request fails at once and cannot
  # reach a provider
  local dead="http://127.0.0.1:9" pe=()
  # without --auth a dummy key stands in for the credential; with --auth the real credential helper is exercised
  if [ "$with_auth" != "1" ]; then pe=( "ANTHROPIC_API_KEY=probe-key-not-valid" ); fi
  site_launch
  EXTRA+=( ${pe[@]+"${pe[@]}"} HTTPS_PROXY="$dead" HTTP_PROXY="$dead" ALL_PROXY="$dead" https_proxy="$dead" http_proxy="$dead" all_proxy="$dead" NO_PROXY= no_proxy= )
  EV_SECCOMP_OUT="$tmp/seccomp.bpf"
  launch_cmd "$tmp" "$cfg" "$work" "$tmp/sandbox_probe.txt" "probe" || { echo "FAIL  the sandbox could not be prepared"; rm -rf "$tmp"; return 20; }
  echo "sandbox: $SB_KIND"
  # the same capture as a run (lib/capture.pl); the session is ended with TERM when the init event is in. capture.pl ends the session
  # after 150 s at the latest; the loop below waits at most 240 x 0.5 s = 120 s for the init event.
  (
    cd "$work" || exit 1
    exec perl "$EV_LIB_DIR/capture.pl" --out "$tmp/t.jsonl" --err "$tmp/err" --timeout 150 -- "${CMD[@]}"
  ) < /dev/null > /dev/null 2>&1 &
  pid=$!
  i=0
  while [ $i -lt 240 ]; do
    if grep -q 'subtype":"init"' "$tmp/t.jsonl" 2>/dev/null; then break; fi
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.5
    i=$((i + 1))
  done
  # stop the session and its children (capture.pl passes TERM to the group of the session and waits for the streams to close)
  kill -TERM "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  ev_tools isolation "$tmp/t.jsonl" --expected-tools "$TOOLS" --skills-dir "${EVAL_SKILLS_DIR:-$cfg/skills}" \
    --user-claude-dir "$USER_CLAUDE_DIR"
  rc=$?
  # at most 400 bytes of the error output are shown: the first lines identify the cause
  if [ $rc -ne 0 ] && [ -s "$tmp/err" ]; then echo "stderr: $(head -c 400 "$tmp/err")"; fi
  rm -rf "$tmp"
  return $rc
}

# write_meta <rundir> <wall> <exit> [extra args]: writes <rundir>/meta.json from the stream and prints the status of the session
write_meta() {
  local rundir="$1" wall="$2" rc="$3"
  shift 3
  ev_tools meta "$rundir" --agent claude --model "$MODEL" --wall "$wall" --exit "$rc" \
    --stderr-file "$rundir/agent.stderr" --expected-tools "$TOOLS" --skills-dir "${EVAL_SKILLS_DIR:-}" \
    --user-claude-dir "$USER_CLAUDE_DIR" --effort "${EVAL_EFFORT:-default}" "$@"
}

# run_agent <rundir> <scenario_dir> <timeout_s> <max_turns>: runs the session on a prepared run folder and records its output; returns the
# exit status listed in the header
run_agent() {
  local rundir="$1" timeout_s="$3" max_turns="$4"
  local work="${EV_WORK_DIR:-$rundir/work}" cfg="${EV_CFG_DIR:-$rundir/claude-config}" tmpd="${EV_TMP_DIR:-}"
  local own_cfg=1 prompt start end wall rc status n_skills
  if [ -n "${EV_CFG_DIR:-}" ]; then own_cfg=0; fi
  EV_LOGFILE="${EV_LOGFILE:-$rundir/driver.log}"
  [ -d "$work" ] || { ev_err "claude.sh: $work does not exist"; return 20; }
  prompt="$(cat "$rundir/prompt.txt")"
  mkdir -p "$cfg"
  chmod 700 "$cfg"
  n_skills="$(install_skills "$cfg" "$rundir")"
  if ! ev_tools auth "$cfg/settings.json" > "$rundir/auth.out" 2>&1; then
    ev_log "credentials: $(cat "$rundir/auth.out")"
    : > "$rundir/transcript.jsonl"
    cp "$rundir/auth.out" "$rundir/agent.stderr"
    write_meta "$rundir" 0 1 --claude-version "$("$CLAUDE_BIN" --version 2>/dev/null | head -n 1)" > /dev/null
    if [ "$own_cfg" = "1" ]; then rm -rf "$cfg"; fi
    return 20
  fi
  ev_log "credentials: $(cat "$rundir/auth.out")"
  ev_log "skills installed as personal skills of the session: $n_skills"
  build_args "$max_turns"
  ev_agent_env "$cfg" "$tmpd"
  site_launch
  SB_KIND="$(ev_sandbox_kind)"
  local cell="$work"
  if [ -n "${EV_WORK_DIR:-}" ]; then cell="$(dirname "$work")"; fi
  EV_SECCOMP_OUT="$rundir/seccomp.bpf"
  if ! launch_cmd "$cell" "$cfg" "$work" "$cfg/sandbox_probe.txt" "$prompt"; then
    : > "$rundir/transcript.jsonl"
    echo "the sandbox could not be prepared (see driver.log)" > "$rundir/agent.stderr"
    write_meta "$rundir" 0 1 --claude-version "$("$CLAUDE_BIN" --version 2>/dev/null | head -n 1)" > /dev/null
    if [ "$own_cfg" = "1" ]; then rm -rf "$cfg"; fi
    return 20
  fi
  if [ "$SB_KIND" = "bwrap" ]; then
    printf '%s\n' "${SB_ARGS[@]}" > "$rundir/sandbox_args.txt"
    ev_log "sandbox: bubblewrap, root ${EVAL_SANDBOX_ROOT:-minimal} ($(ev_bwrap_version))"
  else
    ev_log "WARNING: the session runs WITHOUT a sandbox (EVAL_SANDBOX=none, EVAL_ALLOW_NO_SANDBOX=${EVAL_ALLOW_NO_SANDBOX:-0}); the isolation rests on the layout and the search of the transcript only"
  fi
  {
    echo "sandbox: $SB_KIND"
    echo "capture: stdout and stderr are unix socket pairs read outside the sandbox (lib/capture.pl), stdin is /dev/null, no other descriptor is inherited"
    echo "model: $MODEL"
    echo "skills: personal skills of the isolated configuration folder ($n_skills installed), not the project folder"
    echo "args: ${CLAUDE_ARGS[*]}"
    echo "prefix: $([ "${#PRE[@]}" -gt 0 ] && echo set || echo none)"
    echo "extra env names: $(printf '%s ' ${EXTRA[@]+"${EXTRA[@]}"} | sed 's/=[^ ]*//g')"
    echo "environment entries removed (names): $(printf '%s\n' "${AGENT_ENV[@]}" | awk '$0 == "-u" { getline; printf "%s ", $0 }')"
    echo "environment entries set (names): $(printf '%s\n' "${AGENT_ENV[@]}" | grep '=' | sed 's/=.*//' | tr '\n' ' ')"
  } > "$rundir/agent_command.txt"
  # this adapter always leaves capture.json (lib/capture.pl); the marker makes its absence a failure of the integrity check, not a note
  printf '%s\n' "the stream of this session was captured by lib/capture.pl: capture.json must exist (docs/ISOLATION.md section 11)" > "$rundir/capture_expected.txt"
  start=$(date +%s)
  (
    cd "$work" || exit 1
    ev_run_captured "$rundir/transcript.jsonl" "$rundir/agent.stderr" "$rundir/capture.json" "$timeout_s" "${CMD[@]}"
  )
  rc=$?
  [ -f "$rundir/transcript.jsonl" ] || : > "$rundir/transcript.jsonl"
  [ -f "$rundir/agent.stderr" ] || : > "$rundir/agent.stderr"
  end=$(date +%s)
  wall=$((end - start))
  ev_log "agent finished: exit status $rc after ${wall}s"
  # the record of the sandbox: kind, arguments, version and the listing taken inside it before the session started
  if [ -f "$cfg/sandbox_probe.txt" ]; then cp "$cfg/sandbox_probe.txt" "$rundir/sandbox_probe.txt"; fi
  ev_sandbox_write_record "$rundir/sandbox.json" "$SB_KIND" "$rundir/sandbox_probe.txt" "$rundir/sandbox_args.txt"
  if [ "$own_cfg" = "1" ]; then rm -rf "$cfg"; fi
  status="$(write_meta "$rundir" "$wall" "$rc" --claude-version "$("$CLAUDE_BIN" --version 2>/dev/null | head -n 1)")"
  ev_log "agent status: $status"
  case "$status" in
    completed|max_turns) return 0 ;;
    timeout) return 124 ;;
    agent_error) return 10 ;;
    *) return 20 ;;
  esac
}

case "${1:-}" in
  --preflight) preflight; exit $? ;;
  --probe)
    if [ "${2:-}" = "--auth" ]; then probe 1; else probe 0; fi
    exit $?
    ;;
  -h|--help|"")
    sed -n '2,33p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
  *)
    if [ $# -lt 4 ]; then ev_err "usage: claude.sh <rundir> <scenario_dir> <timeout_s> <max_turns> [<variant>]"; exit 2; fi
    run_agent "$1" "$2" "$3" "$4"
    exit $?
    ;;
esac
