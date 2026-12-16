#!/usr/bin/env bash
# Shell functions shared by the scripts of driver/. Source this file; it defines functions and variables only.
#
# The caller sets nothing in advance: EV_DRIVER_DIR and EV_ROOT are derived from the location of this file. The EVAL_* variables that the
# functions read are described in README.md section 6 and, for the sandbox, in lib/sandbox.sh.
# Written for bash 3.2 (macOS) and bash 4.2 (older Linux): no associative arrays, no `wait -n`, no `mapfile`.

EV_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EV_DRIVER_DIR="$(cd "$EV_LIB_DIR/.." && pwd)"
EV_ROOT="$(cd "$EV_DRIVER_DIR/.." && pwd)"
export EV_LIB_DIR EV_DRIVER_DIR EV_ROOT

ev_ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# ev_log <message>: append to $EV_LOGFILE when set; echo to stderr when EVAL_VERBOSE=1
ev_log() {
  local line
  line="[$(ev_ts)] $*"
  if [ -n "${EV_LOGFILE:-}" ]; then printf '%s\n' "$line" >> "$EV_LOGFILE"; fi
  if [ "${EVAL_VERBOSE:-0}" = "1" ]; then printf '%s\n' "$line" >&2; fi
  return 0
}

ev_err() { printf '%s\n' "$*" >&2; }

ev_die() {
  ev_err "error: $*"
  exit 2
}

# ev_abspath <path>: absolute path of an existing directory, or of a file whose directory exists (symbolic links are not resolved)
ev_abspath() {
  local p="$1"
  if [ -d "$p" ]; then (cd "$p" && pwd); else (cd "$(dirname "$p")" && printf '%s/%s\n' "$(pwd)" "$(basename "$p")"); fi
}

# ev_default_data_dir: EVAL_DATA_DIR is the folder that holds examples/, the root of the gDRworkshops repository, of which this harness folder
# (evaluation/) is a folder. A value set by the caller or by the site file wins; the default is the parent folder of the harness folder.
# Exported, so that the stage scripts, the oracles and the fixture builders started by the driver read the same folder.
ev_default_data_dir() {
  : "${EVAL_DATA_DIR:=$(dirname "$EV_ROOT")}"
  export EVAL_DATA_DIR
}

# ev_require_examples: ends the script with status 2 and a message that names the folder expected when $EVAL_DATA_DIR has no examples/ folder
ev_require_examples() {
  ev_default_data_dir
  [ -d "$EVAL_DATA_DIR/examples" ] || ev_die "the folder $EVAL_DATA_DIR/examples does not exist. EVAL_DATA_DIR names the folder that holds examples/ (default: the parent folder of the harness folder, the root of the gDRworkshops repository)"
}

# ev_load_site_env: source driver/site.env (or $EVAL_SITE_ENV) when it exists, without overriding the EVAL_*
# variables that the caller has already set in the environment; then set the default of EVAL_DATA_DIR (ev_default_data_dir).
ev_load_site_env() {
  local f="${EVAL_SITE_ENV:-$EV_DRIVER_DIR/site.env}" k keep=""
  [ -f "$f" ] || { ev_default_data_dir; return 0; }
  for k in $(compgen -v | grep '^EVAL_'); do
    keep="$keep $k"
    eval "__ev_keep_$k=\"\${$k}\""
  done
  set -a
  # shellcheck disable=SC1090
  . "$f"
  set +a
  for k in $keep; do
    eval "$k=\"\${__ev_keep_$k}\""
  done
  for k in $(compgen -v | grep '^EVAL_'); do export "$k"; done
  ev_default_data_dir
  return 0
}

# ev_yml_get <file> <key>: value of a top-level scalar `key: value` (quotes and trailing comments removed)
ev_yml_get() {
  awk -v key="$2" '
    $0 ~ "^"key":" {
      v = $0
      sub("^"key":[ \t]*", "", v)
      sub("[ \t]+#.*$", "", v)
      sub("[ \t]+$", "", v)
      print v
      exit
    }' "$1" | sed -e "s/^[\"']//" -e "s/[\"']\$//"
}

# ev_yml_list <file> <key>: items of a top-level list, one per line; flow style `[a, b]` and block style `- a`
ev_yml_list() {
  awk -v key="$2" '
    function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    state == 0 && $0 ~ "^"key":" {
      v = $0
      sub("^"key":[ \t]*", "", v)
      sub("[ \t]+#.*$", "", v)
      if (v ~ /^\[/) {
        sub(/^\[/, "", v); sub(/\].*$/, "", v)
        n = split(v, parts, ",")
        for (i = 1; i <= n; i++) { p = trim(parts[i]); if (p != "") print p }
        exit
      }
      if (v == "" || v == "~") { state = 1; next }
      exit
    }
    state == 1 {
      if ($0 ~ /^[ \t]*-[ \t]+/) { s = $0; sub(/^[ \t]*-[ \t]+/, "", s); sub("[ \t]+#.*$", "", s); print trim(s); next }
      if ($0 ~ /^[ \t]*$/ || $0 ~ /^[ \t]*#/) next
      exit
    }' "$1" | sed -e "s/^[\"']//" -e "s/[\"']\$//"
}

# ev_with_timeout <seconds> <command...>: run a command in its own process group with a wall-clock limit.
# Exit status 124 on timeout (as GNU timeout). The process group receives TERM and, 20 seconds later, KILL (5 seconds later in the fallback
# that is used when the timeout command is not installed); the interval lets the command end by itself.
ev_with_timeout() {
  local secs="$1"
  shift
  if command -v timeout >/dev/null 2>&1; then
    timeout -k 20 "$secs" "$@"
    return $?
  fi
  perl -e '
    my $t = shift @ARGV;
    my $pid = fork();
    die "fork failed" unless defined $pid;
    if ($pid == 0) { setpgrp(0, 0); exec @ARGV or exit 127; }
    $SIG{ALRM} = sub { kill "TERM", -$pid; sleep 5; kill "KILL", -$pid; waitpid($pid, 0); exit 124; };
    $SIG{TERM} = $SIG{INT} = sub { kill "TERM", -$pid; waitpid($pid, 0); exit 143; };
    alarm $t;
    waitpid($pid, 0);
    my $st = $?;
    if ($st & 127) { exit 128 + ($st & 127); }
    exit($st >> 8);
  ' "$secs" "$@"
}

# ev_sha_manifest <dir>: sorted "hash  relative/path" lines of the regular files below dir (relative paths)
ev_sha_manifest() {
  local d="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    (cd "$d" && find . -type f -print | LC_ALL=C sort | while IFS= read -r f; do sha256sum "$f"; done)
  else
    (cd "$d" && find . -type f -print | LC_ALL=C sort | while IFS= read -r f; do shasum -a 256 "$f"; done)
  fi
}

# ev_json_str <file> <key>: value of the first line "<key>": <value> of a pretty-printed JSON file, at any depth; the value is a string, number
# or boolean without comma or double quote
ev_json_str() {
  sed -n 's/^[[:space:]]*"'"$2"'":[[:space:]]*"\{0,1\}\([^",]*\)"\{0,1\},\{0,1\}[[:space:]]*$/\1/p' "$1" 2>/dev/null | head -n 1
}

# ev_rscript <args...>: runs $EVAL_RSCRIPT (default: Rscript) with the arguments given
ev_rscript() {
  "${EVAL_RSCRIPT:-Rscript}" "$@"
}

# ev_tools <subcommand> <args...>: the R helper of the driver
ev_tools() {
  ev_rscript "$EV_LIB_DIR/tools.R" "$@"
}

# ev_scenario_dir <id>: folder of a scenario
ev_scenario_dir() {
  printf '%s/%s\n' "${EVAL_SCENARIOS_DIR:-$EV_ROOT/scenarios}" "$1"
}

# ev_graders_dir: folder of the graders
ev_graders_dir() {
  printf '%s\n' "${EVAL_GRADERS_DIR:-$EV_ROOT/graders}"
}

# ev_scenario_ids: ids of all scenarios, one per line, sorted
ev_scenario_ids() {
  local d
  for d in "${EVAL_SCENARIOS_DIR:-$EV_ROOT/scenarios}"/*/; do
    [ -f "${d}scenario.yml" ] && basename "$d"
  done | LC_ALL=C sort
}

# ev_variant_for <id> <replicate> <explicit variant>: the variant to use. An explicit value wins ("-" means none); without one the
# variants of the scenario rotate with the replicate number (replicate 1 takes the first). Prints nothing when the
# scenario has no variants.
ev_variant_for() {
  local id="$1" rep="$2" explicit="${3:-}" yml items n idx i=0 v
  yml="$(ev_scenario_dir "$id")/scenario.yml"
  if [ -n "$explicit" ] && [ "$explicit" != "-" ]; then printf '%s\n' "$explicit"; return 0; fi
  items="$(ev_yml_list "$yml" variants)"
  [ -z "$items" ] && return 0
  n=$(printf '%s\n' "$items" | wc -l | tr -d ' ')
  idx=$(( (rep - 1) % n ))
  while IFS= read -r v; do
    if [ "$i" -eq "$idx" ]; then printf '%s\n' "$v"; return 0; fi
    i=$((i + 1))
  done <<EOF
$items
EOF
}

# ev_run_name <id> <variant> <replicate>
ev_run_name() {
  if [ -n "${2:-}" ]; then printf '%s-%s-r%s\n' "$1" "$2" "$3"; else printf '%s-r%s\n' "$1" "$3"; fi
}

# ev_ref_name <id> <variant>
ev_ref_name() {
  if [ -n "${2:-}" ]; then printf '%s-%s\n' "$1" "$2"; else printf '%s\n' "$1"; fi
}

# ev_export_r_env: R library path of the run (EVAL_R_LIBS replaces R_LIBS). Only the R of the agent is cleared of the personal R configuration
# (ev_agent_env below); the R processes of the driver itself read the personal profile, environment file and library of the account that starts it.
ev_export_r_env() {
  if [ -n "${EVAL_R_LIBS:-}" ]; then export R_LIBS="$EVAL_R_LIBS"; fi
}

# ev_ancestor_instructions <dir>: paths in <dir> and in its parent folders (up to the root) that the headless agent would load as
# project instructions or project configuration: CLAUDE.md, CLAUDE.local.md and a .claude folder. The agent reads them
# although its working folder is below them, so a results folder inside a home directory with a .claude folder is not clean.
ev_ancestor_instructions() {
  local d p
  d="$(cd "$1" && pwd -P)" || return 0
  while :; do
    for p in CLAUDE.md CLAUDE.local.md .claude; do
      if [ -e "$d/$p" ]; then printf '%s/%s\n' "$d" "$p"; fi
    done
    [ "$d" = "/" ] && break
    d="$(dirname "$d")"
  done
}

# ---- sandbox: the private root of one agent session ---------------------------------------------------------------
# The agent works in <cell>/work. The cell holds nothing but work/ and tmp/; it lies below a base folder that the agent can enter
# but not list (mode 0300), under a random name, outside the results folder. docs/ISOLATION.md explains what this does and does
# not protect.

# ev_sandbox_base: the base folder of all cells ($EVAL_SANDBOX_DIR, default: a folder of the user in the temporary folder)
ev_sandbox_base() {
  printf '%s\n' "${EVAL_SANDBOX_DIR:-${TMPDIR:-/tmp}/gdr-eval-sandbox-$(id -u)}"
}

# ev_sandbox_prepare: create the base folder with mode 0300 (write and search for the owner, no listing); prints its absolute path
ev_sandbox_prepare() {
  local base
  base="$(ev_sandbox_base)"
  mkdir -p "$base" || return 1
  chmod 0300 "$base" || return 1
  ev_abspath "$base"
}

# ev_sandbox_new <prefix>: a new random folder below the base (mode 0700); prints its path
ev_sandbox_new() {
  local base d
  base="$(ev_sandbox_base)"
  d="$(mktemp -d "$base/$1.XXXXXXXXXXXX")" || return 1
  chmod 0700 "$d" || return 1
  printf '%s\n' "$d"
}

# ev_rm_rf <path>...: remove folders that may hold read-only parts
ev_rm_rf() {
  local p
  for p in "$@"; do
    [ -e "$p" ] || continue
    chmod -R u+rwX "$p" 2>/dev/null
    rm -rf "$p"
  done
}

# ---- the environment of the agent -------------------------------------------------------------------------------
# ev_agent_env <config dir> <tmp dir>: fills the array AGENT_ENV with the arguments of `env` that give the agent its
# environment: removed are the variables of the harness (EVAL_*, EV_*), of other agent sessions (CLAUDE*, except CLAUDE_CODE_USE_* and
# CLAUDE_CODE_SKIP_*; the model names; the tuning variables of the tools), of the scheduler, of SSH and of the buses and agents of the user, the
# tokens of other services, and the personal R variables. The connection and credential variables of the provider (ANTHROPIC_* except the model
# names, AWS_*, GOOGLE_*) stay as the driver has them, and the settings file of the session carries the entries written by tools.R auth. The
# temporary folder is the one of the cell, and R sees the private library, the site libraries and nothing of the personal R configuration.
ev_agent_env() {
  local cfg="$1" tmp="${2:-}" v
  AGENT_ENV=()
  for v in $(compgen -e); do
    case "$v" in
      CLAUDE_CODE_USE_*|CLAUDE_CODE_SKIP_*) ;;
      CLAUDE*|AI_AGENT|ANTHROPIC_MODEL|ANTHROPIC_SMALL_FAST_MODEL) AGENT_ENV+=( -u "$v" ) ;;
      # the connection and credential variables of the provider stay, whatever their names end in
      ANTHROPIC_*|AWS_*|GOOGLE_*) ;;
      MAX_THINKING_TOKENS|MAX_MCP_OUTPUT_TOKENS|MCP_TIMEOUT|MCP_TOOL_TIMEOUT|API_TIMEOUT_MS|BASH_DEFAULT_TIMEOUT_MS|BASH_MAX_TIMEOUT_MS|BASH_MAX_OUTPUT_LENGTH|DISABLE_PROMPT_CACHING*|ENABLE_TOOL_SEARCH) AGENT_ENV+=( -u "$v" ) ;;
      EVAL_*|EV_*|OLDPWD|R_LIBS|R_LIBS_USER|R_PROFILE_USER|R_ENVIRON_USER) AGENT_ENV+=( -u "$v" ) ;;
      # the scheduler, the user's agents and buses, and tokens of other services: nothing the session needs, and the means to
      # start a process outside the barrier or to speak for the user elsewhere
      SLURM*|SBATCH_*|SALLOC_*|SRUN_*|SSH_*|DBUS_*|XDG_RUNTIME_DIR|KRB5CCNAME|GPG_AGENT_INFO|GNOME_KEYRING_*|DISPLAY|WAYLAND_DISPLAY) AGENT_ENV+=( -u "$v" ) ;;
      GH_TOKEN|GITHUB_TOKEN|GITLAB_TOKEN|DOCKER_*|*_TOKEN|*_PAT|*_API_KEY|*_APIKEY|*_SECRET|*_SECRET_KEY|*_PASSWORD|*_PASSWD|*_CREDENTIALS) AGENT_ENV+=( -u "$v" ) ;;
    esac
  done
  mkdir -p "$cfg"
  : > "$cfg/empty-profile"
  : > "$cfg/empty-environ"
  # the session keeps no automatic memory, no automatic update, no telemetry and no feedback survey; one Bash call of the agent may run 10 minutes by
  # default and 30 minutes at most (milliseconds; EVAL_BASH_DEFAULT_TIMEOUT_MS and EVAL_BASH_MAX_TIMEOUT_MS replace them)
  AGENT_ENV+=(
    "CLAUDE_CONFIG_DIR=$cfg"
    "CLAUDE_CODE_DISABLE_AUTO_MEMORY=1"
    "DISABLE_AUTOUPDATER=1"
    "DISABLE_TELEMETRY=1"
    "CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY=1"
    "BASH_DEFAULT_TIMEOUT_MS=${EVAL_BASH_DEFAULT_TIMEOUT_MS:-600000}"
    "BASH_MAX_TIMEOUT_MS=${EVAL_BASH_MAX_TIMEOUT_MS:-1800000}"
    "R_LIBS_USER=$cfg/no-user-library"
    "R_PROFILE_USER=$cfg/empty-profile"
    "R_ENVIRON_USER=$cfg/empty-environ"
  )
  if [ -n "$tmp" ]; then AGENT_ENV+=( "TMPDIR=$tmp" ); fi
  if [ -n "${EVAL_R_LIBS:-}" ]; then AGENT_ENV+=( "R_LIBS=$EVAL_R_LIBS" ); fi
}

# ---- capture of the output of the agent session ----------------------------------------------------------------------
# The standard output and the standard error of a session are UNIX socket pairs whose readers run outside the sandbox (lib/capture.pl).
# A file opened by the driver and inherited by the session would name its real path (/proc/<pid>/fd/1) and could be written in place; a
# pipe names nothing and cannot rewrite what the reader has stored, but any process that sees the pid can still open it for writing
# through /proc and append a forged line; a socket cannot be opened through /proc at all (docs/ISOLATION.md section 11).

# ev_run_captured <stdout file> <stderr file> <record file> <timeout seconds> <command...>
# Runs the command with standard input from /dev/null, standard output and standard error as socket pairs read by capture.pl, and no
# other open descriptor. The two streams are stored as received; the record file (capture.json) holds the number of lines, the number of
# bytes and the SHA-256 of each. Returns the exit status of the command (124 on the time limit).
ev_run_captured() {
  local of="$1" ef="$2" rec="$3" t="$4"
  shift 4
  command -v perl >/dev/null 2>&1 || { ev_err "perl is needed to capture the output of the session (lib/capture.pl)"; return 125; }
  rm -f "$of" "$ef" "$rec"
  perl "$EV_LIB_DIR/capture.pl" --out "$of" --err "$ef" --record "$rec" --timeout "$t" -- "$@"
}

# the filesystem barrier of the agent session (bubblewrap)
# shellcheck disable=SC1091
. "$EV_LIB_DIR/sandbox.sh"
