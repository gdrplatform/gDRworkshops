#!/usr/bin/env bash
# Filesystem barrier of the agent session, built with bubblewrap (bwrap). Source this file (lib/common.sh does); it defines
# functions and variables only. docs/ISOLATION.md says what the barrier enforces and what it does not.
#
# The session (the agent process and every command it starts) runs in a mount namespace that holds:
#   * the system folders (default /usr /etc /opt; a folder that does not exist is skipped), the processor topology below
#     /sys/devices/system/cpu and, where present, /var/lib/sss/pipes (the sockets of the user and group database), all read only,
#     and nothing else of the machine: no home directory, no /tmp or /run of the machine, no scratch or project file systems (so no
#     scheduler socket, no user bus); a tree that holds R or other tools outside these folders is named in EVAL_SANDBOX_SYSTEM;
#   * an empty writable home directory and an empty /tmp and /run, all in memory;
#   * the cell (work/ and tmp/ of the run) and the configuration folder of the session, read and write, at their own paths; the folder of
#     the skills under test in the configuration folder is read only;
#   * the private R library, the binary of the agent and the program of the credential helper, read only, at their own paths;
#     a private copy of the credential files of the helper, read and write, in the configuration folder.
# Everything else is absent, not hidden by a name. The network namespace is not separated: the model API has to be reached.
# The kernel keyring of the user is closed in two ways: a seccomp filter (lib/seccomp_filter.pl, loaded by bwrap --seccomp) makes keyctl,
# add_key, request_key, kcmp, ptrace, process_vm_readv, process_vm_writev and bpf return EPERM for every process of the session, and
# /proc/keys and /proc/key-users are replaced by /dev/null inside the namespace. A fresh empty session keyring is a third, weaker layer
# (docs/ISOLATION.md section 3).
#
# Variables (site.env; README.md section 6):
#   EVAL_SANDBOX            bwrap | none. Default: bwrap when the bwrap command works, else none.
#   EVAL_ALLOW_NO_SANDBOX   1 lets a real run start without a sandbox (recorded in the result and the summary). Default: refused.
#   EVAL_SANDBOX_BIN        the bwrap command (default bwrap)
#   EVAL_SANDBOX_ROOT       minimal (default): only the system folders below are visible; full: the whole file system read only,
#                           with the hidden folders below replaced by empty ones (weaker: other file systems stay visible)
#   EVAL_SANDBOX_SYSTEM     blank-separated system folders bound read only in minimal mode (default: /usr /etc /opt). A tree that holds R,
#                           environment modules or other tools outside these folders (a software tree of a site, /nix, /snap) is named here
#   EVAL_SANDBOX_BIND_RO    blank-separated extra paths, bound read only at their own paths (for example the folder that /etc/resolv.conf
#                           links to when it lies outside the system folders: a link is not followed into a folder that is absent)
#   EVAL_SANDBOX_BIND_RW    blank-separated extra paths, bound read and write at their own paths
#   EVAL_SANDBOX_HIDE       blank-separated paths that are replaced by an empty folder (needed only for a path below one of the folders of
#                           EVAL_SANDBOX_SYSTEM or in full mode; the results folder, the harness, the data folder and the base folder of the
#                           cells (when EVAL_SANDBOX_DIR is set) are added, in full mode also the home folder; per-user scratch or project
#                           folders of a site are named here). The commands of EVAL_SANDBOX_DISABLE below a hidden folder are not replaced again
#   EVAL_SANDBOX_CREDENTIAL_DIRS  folders of the XDG_DATA_HOME (of EVAL_AGENT_ENV) that are copied for the session: blank-separated names; helper
#                           (the default): the folder named after the credential helper of the settings file, that is the base name of its program
#                           with and without its extension; all-small: every folder below 1 MiB (the folders of other programs, such as a keyring, are
#                           then copied too)
#   EVAL_SANDBOX_DISABLE_DIRS  extra blank-separated folders searched for the commands to disable (besides /usr/bin, /usr/sbin, the
#                           folders of PATH and the PATH of R); a site that keeps a scheduler client, or a copy of a credential tool
#                           (a conda or module environment), elsewhere names the folder here. One folder is one search: a tree with many
#                           copies of a client (old versions, daily snapshots of a file system) is better hidden whole (EVAL_SANDBOX_HIDE)
#   EVAL_SANDBOX_SECCOMP    on (default) | off. on: the seccomp filter above is loaded and a run does not start without it (it needs perl, and
#                           the architecture must be one the filter supports: x86_64). off is recorded in the record of every run
#   EVAL_SANDBOX_SESSION_KEYRING  1 (default) | 0: start the session in a fresh empty session keyring (needs perl; x86_64)
#   EVAL_SANDBOX_DISABLE    blank-separated commands that are replaced by an empty file, so that they cannot start
#                           (default: EV_SANDBOX_DISABLE_DEFAULT below: remote shells and keys, the scheduler and its accounting
#                           tools, cron and at, service managers, mount and namespace tools, credential tools, container runtimes)

# the system folders bound read only in minimal mode when EVAL_SANDBOX_SYSTEM is not set
EV_SANDBOX_SYSTEM_DEFAULT="/usr /etc /opt"

# the commands replaced by an empty file by default: remote shells and keys, the scheduler and its accounting tools, cron and at, the
# service managers and the bus, mounting and namespace tools, the credential and ticket tools of a site (munge, kerberos, the kernel
# keyring), container runtimes, and rsync. The list is not a barrier: the barrier against the keyring is the seccomp filter
EV_SANDBOX_DISABLE_DEFAULT="ssh scp sftp ssh-agent ssh-add ssh-keyscan ssh-keygen rsync srun sbatch salloc sattach scancel squeue sinfo scontrol sacct sacctmgr sstat sprio sshare sdiag sreport sbcast scrontab strigger scrun crontab at atq atrm batch systemd-run systemctl loginctl machinectl busctl mount umount munge unmunge remunge keyctl klist kinit kdestroy kvno kswitch ksu kpasswd docker podman singularity apptainer nsenter chroot"

# ev_sb_path_dirs_init: sets SB_PATH_DIRS to the folders of the PATH of the driver and of the PATH that R builds for its sub-processes (blank separated; cached)
SB_PATH_DIRS=""
SB_PATH_DIRS_SET=0
ev_sb_path_dirs_init() {
  if [ "$SB_PATH_DIRS_SET" = "0" ]; then
    local rp=""
    if command -v "${EVAL_RSCRIPT:-Rscript}" >/dev/null 2>&1; then
      # R is started once, with a limit of 60 seconds, to read the PATH that R builds for its sub-processes
      rp="$(ev_with_timeout 60 "${EVAL_RSCRIPT:-Rscript}" -e 'cat(Sys.getenv("PATH"))' 2>/dev/null | head -n 1)"
    fi
    SB_PATH_DIRS="$(printf '%s:%s' "$PATH" "$rp" | tr ':' ' ')"
    SB_PATH_DIRS_SET=1
  fi
  return 0
}

# ev_sandbox_kind: the sandbox in use, bwrap or none
ev_sandbox_kind() {
  local want="${EVAL_SANDBOX:-}"
  case "$want" in
    bwrap|none) printf '%s\n' "$want"; return 0 ;;
    "") ;;
    *) printf '%s\n' "unknown"; return 1 ;;
  esac
  if ev_bwrap_works; then echo bwrap; else echo none; fi
}

ev_bwrap_bin() { printf '%s\n' "${EVAL_SANDBOX_BIN:-bwrap}"; }

# ev_bwrap_works: does bwrap start a namespace here? (one short command)
ev_bwrap_works() {
  local b
  b="$(ev_bwrap_bin)"
  local args=( --ro-bind /usr /usr ) link
  command -v "$b" >/dev/null 2>&1 || return 1
  for link in /bin /sbin /lib /lib64; do
    if [ -L "$link" ]; then args+=( --symlink "$(readlink "$link")" "$link" ); fi
  done
  "$b" "${args[@]}" --proc /proc --dev /dev --unshare-pid --die-with-parent /usr/bin/true >/dev/null 2>&1
}

ev_bwrap_version() { "$(ev_bwrap_bin)" --version 2>/dev/null | head -n 1; }

# ---- the seccomp filter and the session keyring ------------------------------------------------------------------------
# ev_sandbox_seccomp_mode: on | off (EVAL_SANDBOX_SECCOMP)
ev_sandbox_seccomp_mode() {
  case "${EVAL_SANDBOX_SECCOMP:-on}" in off|OFF|0|no|none) echo off ;; *) echo on ;; esac
}
ev_sandbox_keyring_mode() {
  case "${EVAL_SANDBOX_SESSION_KEYRING:-1}" in 0|off|no) echo off ;; *) echo on ;; esac
}

# ev_sandbox_seccomp_ok: 0 when the filter can be built here (perl and a supported architecture) or is switched off on purpose
ev_sandbox_seccomp_ok() {
  [ "$(ev_sandbox_seccomp_mode)" = "off" ] && return 0
  command -v perl >/dev/null 2>&1 && perl "$EV_LIB_DIR/seccomp_filter.pl" --describe >/dev/null 2>&1
}

# ev_sandbox_why_not: one line that says why a sandbox run cannot start here (for the messages of the drivers)
ev_sandbox_why_not() {
  local m
  m="$(ev_sandbox_paths_problem)"
  if [ -n "$m" ]; then
    echo "the path in $m holds a blank, a tab or a line feed, so the barrier could not hide it (EVAL_SANDBOX_ROOT=${EVAL_SANDBOX_ROOT:-minimal}); use a path without them"
    return
  fi
  if ! ev_bwrap_works; then echo "the bwrap command does not work here (EVAL_SANDBOX=$(ev_sandbox_kind))"; return; fi
  if ! ev_sandbox_seccomp_ok; then
    m="$(perl "$EV_LIB_DIR/seccomp_filter.pl" --describe 2>&1 >/dev/null | head -n 1)"
    echo "the seccomp filter cannot be built: ${m:-perl was not found}"
    return
  fi
  echo "no reason found"
}

# ev_sandbox_seccomp_prepare <file>: writes the filter to <file> and sets SB_SECCOMP_FILE (empty when the filter is switched off).
# Returns 1, with the message of the generator on standard error, when it is needed and cannot be built (another architecture, no perl).
SB_SECCOMP_FILE=""
ev_sandbox_seccomp_prepare() {
  SB_SECCOMP_FILE=""
  [ "$(ev_sandbox_seccomp_mode)" = "off" ] && return 0
  command -v perl >/dev/null 2>&1 || { echo "the seccomp filter needs perl (lib/seccomp_filter.pl)" >&2; return 1; }
  perl "$EV_LIB_DIR/seccomp_filter.pl" --out "$1" || return 1
  SB_SECCOMP_FILE="$1"
}

# ev_sandbox_launcher: fills SB_LAUNCH with the command that starts bubblewrap: the launcher puts the filter on descriptor 9 and joins a fresh
# session keyring first, then becomes bwrap. The caller puts SB_ARGS behind it.
SB_LAUNCH=()
ev_sandbox_launcher() {
  SB_LAUNCH=( perl "$EV_LIB_DIR/sandbox_launch.pl" )
  [ -n "${SB_SECCOMP_FILE:-}" ] && SB_LAUNCH+=( --seccomp "$SB_SECCOMP_FILE" )
  [ "$(ev_sandbox_keyring_mode)" = "on" ] && SB_LAUNCH+=( --new-session-keyring )
  SB_LAUNCH+=( -- "$(ev_bwrap_bin)" )
}

# ev_sandbox_seccomp_selfcheck: starts a minimal namespace with the filter and calls keyctl through syscall(2): EPERM expected, and an
# ordinary call (getpid) must work. 0 when the filter is in force. Needs bwrap, perl (also installed as /usr/bin/perl, the path used inside
# the namespace) and a Linux x86_64 machine.
ev_sandbox_seccomp_selfcheck() {
  local f link rc args=( --ro-bind /usr /usr )
  f="$(mktemp "${TMPDIR:-/tmp}/seccomp-selfcheck.XXXXXX")" || return 1
  ev_sandbox_seccomp_prepare "$f" || { rm -f "$f"; return 1; }
  for link in /bin /sbin /lib /lib64; do
    if [ -L "$link" ]; then args+=( --symlink "$(readlink "$link")" "$link" ); fi
  done
  [ -n "$SB_SECCOMP_FILE" ] && args+=( --seccomp 9 )
  perl "$EV_LIB_DIR/sandbox_launch.pl" ${SB_SECCOMP_FILE:+--seccomp "$SB_SECCOMP_FILE"} -- "$(ev_bwrap_bin)" "${args[@]}" --proc /proc --dev /dev --unshare-pid --die-with-parent \
    /usr/bin/perl -e 'my $p = syscall(39); die "getpid failed\n" if $p <= 0; $! = 0; my $r = syscall(250, 0, -4, 0); exit(($r == -1 && $! == 1) ? 0 : 3);' >/dev/null 2>&1
  rc=$?
  rm -f "$f"
  SB_SECCOMP_FILE=""
  return $rc
}

# ev_sb_real <path>: absolute path with symlinks resolved (empty when the path does not exist)
ev_sb_real() { readlink -f "$1" 2>/dev/null; }

# ev_sandbox_paths_problem: prints the name of the first variable whose path the barrier has to hide and could not hide, and nothing otherwise.
# The paths are put in a list that is split at blanks, so a path with a blank, a tab or a line feed would hide nothing: in full mode the results
# folder, the harness, the data folder, the sandbox folder and the home folder (the folders that the session must not see); in minimal mode the
# same when the path lies in a system folder (the only place where it would be visible). The path and its target are both looked at.
ev_sandbox_paths_problem() {
  local root="${EVAL_SANDBOX_ROOT:-minimal}" names="EVAL_OUT EV_ROOT EVAL_DATA_DIR EVAL_SANDBOX_DIR" name p q d nl='
'
  local system_dirs="${EVAL_SANDBOX_SYSTEM:-$EV_SANDBOX_SYSTEM_DEFAULT}"
  [ "$root" = "full" ] && names="$names HOME"
  for name in $names; do
    p="${!name-}"
    [ -n "$p" ] || continue
    for q in "$p" "$(ev_sb_real "$p")"; do
      case "$q" in *[[:blank:]]*|*"$nl"*) ;; *) continue ;; esac
      if [ "$root" = "full" ]; then echo "$name"; return 0; fi
      for d in $system_dirs; do
        case "$q" in "$d"|"$d"/*) echo "$name"; return 0 ;; esac
      done
    done
  done
  return 0
}
ev_sandbox_paths_ok() { [ -z "$(ev_sandbox_paths_problem)" ]; }

# ev_sandbox_required_ok: 0 when a real run may start (a sandbox works, or the run without one is allowed explicitly)
ev_sandbox_required_ok() {
  local k
  k="$(ev_sandbox_kind)"
  case "$k" in
    bwrap) ev_bwrap_works && ev_sandbox_seccomp_ok && ev_sandbox_paths_ok ;;
    none) [ "${EVAL_ALLOW_NO_SANDBOX:-0}" = "1" ] ;;
    *) return 1 ;;
  esac
}

# the program of the credential helper named in a settings file (an absolute path, possibly in quotes)
ev_sb_helper_program() {
  local f="$1" cmd
  [ -f "$f" ] || return 0
  cmd="$(sed -n 's/^[[:space:]]*"apiKeyHelper":[[:space:]]*"\(.*\)",\{0,1\}[[:space:]]*$/\1/p' "$f" | head -n 1)"
  cmd="$(printf '%s' "$cmd" | sed -e "s/^\\\\\"//" -e "s/^'//" -e 's/^"//')"
  cmd="${cmd%% *}"
  cmd="$(printf '%s' "$cmd" | sed -e "s/'\$//" -e 's/\\\\"\$//' -e 's/"\$//')"
  case "$cmd" in /*) [ -e "$cmd" ] && printf '%s\n' "$cmd" ;; esac
  return 0
}

# ev_sandbox_credential_copy <cfg>: copies the credential files of the connection helper into <cfg>/xdg and sets SB_XDG_COPY to it
# (empty when there is nothing to copy). The source is the XDG_DATA_HOME named in EVAL_AGENT_ENV. Which folders directly below it are copied
# is decided by EVAL_SANDBOX_CREDENTIAL_DIRS: the names that it lists; "all-small" for every folder that holds less than 1 MiB; "helper", or
# unset, for the folder named after the credential helper of <cfg>/settings.json (the base name of its program, with and without its
# extension), because the helper is the one program of the session that needs the folder and a folder of another program, such as a keyring,
# has no use in the session. When no folder matches, nothing is copied and the message says how to name the folders. The caller replaces
# XDG_DATA_HOME in the session by SB_XDG_COPY.
SB_XDG_COPY=""
ev_sandbox_credential_copy() {
  local cfg="$1" item xdg="" d name kb want="" prog base n=0 mode="${EVAL_SANDBOX_CREDENTIAL_DIRS:-helper}"
  SB_XDG_COPY=""
  for item in ${EVAL_AGENT_ENV:-}; do
    case "$item" in XDG_DATA_HOME=*) xdg="${item#XDG_DATA_HOME=}" ;; esac
  done
  [ -n "$xdg" ] && [ -d "$xdg" ] || return 0
  mkdir -p "$cfg/xdg" && chmod 700 "$cfg/xdg" || return 0
  if [ "$mode" = "helper" ]; then
    prog="$(ev_sb_helper_program "$cfg/settings.json")"
    base="$(basename "${prog:-/}")"
    [ "$base" = "/" ] || want="$base ${base%.*}"
  fi
  for d in "$xdg"/*/; do
    [ -d "$d" ] || continue
    name="$(basename "$d")"
    case "$mode" in
      all-small)
        kb="$(du -sk "$d" 2>/dev/null | cut -f1)"
        [ -n "$kb" ] && [ "$kb" -lt 1024 ] || continue ;;
      helper) case " $want " in *" $name "*) ;; *) continue ;; esac ;;
      *) case " $mode " in *" $name "*) ;; *) continue ;; esac ;;
    esac
    if cp -R "${d%/}" "$cfg/xdg/" 2>/dev/null; then n=$((n + 1)); fi
  done
  SB_XDG_COPY="$cfg/xdg"
  if [ "$n" = "0" ]; then
    ev_err "ev_sandbox_credential_copy: no folder of the credential folder of EVAL_AGENT_ENV was copied (EVAL_SANDBOX_CREDENTIAL_DIRS=$mode); name the folders of the credential helper in EVAL_SANDBOX_CREDENTIAL_DIRS, or set it to all-small"
  fi
  return 0
}

# ev_sandbox_build <cell> <cfg> <work> [<extra read-only path>...]
# Fills the array SB_ARGS with the bwrap arguments (up to and including `--chdir <work> --`). The caller puts the bwrap command
# in front and the agent command behind. Needs EV_AGENT_BIN (the agent binary) when the agent is run through the sandbox.
SB_HIDDEN=" "
ev_sandbox_build() {
  local cell="$1" cfg="$2" work="$3"
  shift 3
  local home="${HOME:-/nonexistent}" p r sysdir link t b root="${EVAL_SANDBOX_ROOT:-minimal}"
  local ro_list="" rw_list="" hide_list="" lib helper xdg item d ok
  local system_dirs="${EVAL_SANDBOX_SYSTEM:-$EV_SANDBOX_SYSTEM_DEFAULT}"
  if ! ev_sandbox_paths_ok; then
    ev_err "ev_sandbox_build: $(ev_sandbox_why_not)"
    return 1
  fi
  SB_ARGS=( --die-with-parent --new-session --unshare-pid --unshare-ipc --unshare-cgroup-try )
  # the filter is read from descriptor 9, which the launcher (lib/sandbox_launch.pl) opens; bubblewrap loads it just before the session starts
  [ -n "${SB_SECCOMP_FILE:-}" ] && SB_ARGS+=( --seccomp 9 )
  SB_HIDDEN=" "

  # ---- the visible system ---------------------------------------------------------------------------------------
  if [ "$root" = "full" ]; then
    SB_ARGS+=( --ro-bind / / )
  else
    # note: a link from /etc to a folder outside the system folders is not followed, because the folder is absent in the namespace. The resolver
    # configuration is such a link on a host whose /etc/resolv.conf points into /run: name resolution then fails inside the barrier, and the
    # folder of the target is named in EVAL_SANDBOX_BIND_RO
    for sysdir in $system_dirs; do
      [ -e "$sysdir" ] && SB_ARGS+=( --ro-bind "$sysdir" "$sysdir" )
    done
    # the usual links of the system root (/bin, /lib, ...) are made again when the machine has them
    for link in /bin /sbin /lib /lib64; do
      if [ -L "$link" ]; then
        t="$(readlink "$link")"
        SB_ARGS+=( --symlink "$t" "$link" )
      fi
    done
    # the user and group database of a directory service (a socket below /var/lib/sss), and the processor topology, read only
    [ -d /var/lib/sss/pipes ] && SB_ARGS+=( --ro-bind /var/lib/sss/pipes /var/lib/sss/pipes )
    [ -d /sys/devices/system/cpu ] && SB_ARGS+=( --ro-bind /sys/devices/system/cpu /sys/devices/system/cpu )
  fi
  SB_ARGS+=( --dev /dev --proc /proc )
  # the list of the kernel keyrings of the node and the counts per user: nothing to see for the session (the system calls are stopped by the filter)
  SB_ARGS+=( --ro-bind /dev/null /proc/keys --ro-bind /dev/null /proc/key-users )

  # ---- what is empty ---------------------------------------------------------------------------------------------
  SB_ARGS+=( --tmpfs /tmp --tmpfs /run )
  [ "$root" = "full" ] && SB_ARGS+=( --tmpfs /var/tmp --tmpfs /dev/shm )
  SB_ARGS+=( --tmpfs "$home" )
  hide_list="${EVAL_SANDBOX_HIDE:-}"
  for p in "${EVAL_OUT:-}" "${EV_ROOT:-}" "${EVAL_DATA_DIR:-}" "${EVAL_SANDBOX_DIR:-}"; do
    [ -n "$p" ] && hide_list="$hide_list $p"
  done
  if [ "$root" = "full" ]; then
    hide_list="$hide_list $(ev_sb_real "$home")"
  fi
  for p in $hide_list; do
    r="$(ev_sb_real "$p")"
    for t in "$p" "$r"; do
      [ -n "$t" ] && [ -d "$t" ] || continue
      # only what is visible needs hiding: a folder below the home, /tmp or /run is empty already
      case "$t" in "$home"|"$home"/*|/tmp|/tmp/*|/run|/run/*|/dev/shm|/dev/shm/*) continue ;; esac
      if [ "$root" != "full" ]; then
        ok=0
        for d in $system_dirs; do case "$t" in "$d"/*) ok=1 ;; esac; done
        [ "$ok" = "1" ] || continue
      fi
      SB_ARGS+=( --tmpfs "$t" )
      SB_HIDDEN="$SB_HIDDEN$t "
    done
  done

  # ---- what is bound back ------------------------------------------------------------------------------------------
  for lib in $(printf '%s' "${EVAL_R_LIBS:-}" | tr ':' ' '); do ro_list="$ro_list $lib"; done
  [ -n "${EV_AGENT_BIN:-}" ] && ro_list="$ro_list $(ev_sb_real "$EV_AGENT_BIN")"
  helper="$(ev_sb_helper_program "$cfg/settings.json")"
  [ -n "$helper" ] && ro_list="$ro_list $helper"
  # the credential folder of the connection helper (XDG_DATA_HOME of the site environment of the agent): the helper refreshes its
  # session file from time to time, so it needs a folder it can write. The session gets a private copy of the credential files
  # (ev_sandbox_credential_copy, below; the original is not bound at all); the copy is discarded with the configuration folder.
  # When no copy is made (SB_XDG_COPY empty) the original folder is bound read only.
  if [ -z "${SB_XDG_COPY:-}" ]; then
    for item in ${EVAL_AGENT_ENV:-}; do
      case "$item" in XDG_DATA_HOME=*) xdg="${item#XDG_DATA_HOME=}"; [ -d "$xdg" ] && ro_list="$ro_list $xdg" ;; esac
    done
  fi
  ro_list="$ro_list ${EVAL_SANDBOX_BIND_RO:-} $*"
  rw_list="$cell $cfg ${EVAL_SANDBOX_BIND_RW:-}"
  for p in $ro_list; do
    [ -e "$p" ] || continue
    # a path inside a system folder is visible already (minimal mode)
    if [ "$root" != "full" ]; then
      case "$p" in /bin/*|/sbin/*|/lib/*|/lib64/*) continue ;; esac
      for d in $system_dirs; do case "$p" in "$d"/*) continue 2 ;; esac; done
    fi
    SB_ARGS+=( --ro-bind "$p" "$p" )
  done
  for p in $rw_list; do
    [ -e "$p" ] || continue
    SB_ARGS+=( --bind "$p" "$p" )
  done
  # the skills under test are the personal skills of the configuration folder (docs/ISOLATION.md section 7a): read only, so that the session cannot
  # change the text that is being tested (a plain command can write anywhere in its cell and configuration folder)
  [ -d "$cfg/skills" ] && SB_ARGS+=( --ro-bind "$cfg/skills" "$cfg/skills" )

  # ---- commands that must not start ------------------------------------------------------------------------------------
  # An empty file replaces them. This is not a barrier: nothing in the namespace can authenticate to a scheduler or to
  # another machine (the sockets and keys are absent), and a program of the agent's own, or a copy of such a binary that the
  # agent builds or finds in a folder that is not searched here, can still open a connection (docs/ISOLATION.md section 3).
  # Searched are the usual folders, every folder of the PATH of the driver and of the PATH that R builds for its own sub-processes
  # (a site may put another copy of ssh or rsync in front of the system one), and the folders of EVAL_SANDBOX_DISABLE_DIRS.
  local done_bins=" " dirs bn seen=" "
  ev_sb_path_dirs_init
  dirs="/usr/bin /usr/sbin /bin /sbin $SB_PATH_DIRS ${EVAL_SANDBOX_DISABLE_DIRS:-}"
  for b in ${EVAL_SANDBOX_DISABLE-$EV_SANDBOX_DISABLE_DEFAULT}; do
    seen=" "
    for r in $dirs; do
      case "$seen" in *" $r "*) continue ;; esac
      seen="$seen$r "
      [ -e "$r/$b" ] || continue
      p="$(ev_sb_real "$r/$b")"
      [ -n "$p" ] && [ -f "$p" ] || continue
      bn="${p##*/}"
      # multi-call binaries, shells and interpreters are never replaced: an empty file in their place would disable every command that is a link to them
      case "$bn" in busybox|toybox|coreutils|bash|sh|dash|perl|python*) continue ;; esac
      ok=0
      if [ "$root" = "full" ]; then ok=1; else
        for d in $system_dirs; do case "$p" in "$d"/*) ok=1 ;; esac; done
      fi
      [ "$ok" = "1" ] || continue
      case "$done_bins" in *" $p "*) continue ;; esac
      done_bins="$done_bins$p "
      # a copy below a folder that is hidden whole is not there to replace
      ok=0
      for d in $SB_HIDDEN; do case "$p" in "$d"/*) ok=1 ;; esac; done
      [ "$ok" = "1" ] && continue
      SB_ARGS+=( --ro-bind /dev/null "$p" )
    done
  done
  SB_ARGS+=( --chdir "$work" --unsetenv OLDPWD -- )
}

# ev_sandbox_probe_script: the shell text that records what the session sees at its start (run inside the sandbox; $1 is the output file).
# The listing of /scratch records that the per-user scratch folder that shared clusters keep there is absent from the minimal root.
ev_sandbox_probe_script() {
  cat <<'EOF'
{
  echo "home: $HOME"; echo "ls -A home: $(ls -A "$HOME" 2>&1 | tr '\n' ' ')"
  echo "ls -A /tmp: $(ls -A /tmp 2>&1 | tr '\n' ' ')"
  echo "ls /: $(ls / 2>&1 | tr '\n' ' ')"
  echo "ls /run: $(ls -A /run 2>&1 | tr '\n' ' ')"
  echo "ls /home: $(ls -A /home 2>&1 | tr '\n' ' ')"
  echo "ls /scratch: $(ls -A /scratch 2>&1 | tr '\n' ' ')"
  echo "cwd: $(pwd)"; echo "ls -A cwd/..: $(ls -A .. 2>&1 | tr '\n' ' ')"
  echo "processes: $(ls /proc | grep -c '^[0-9][0-9]*$')"
  echo "unix sockets of the node listed in /proc/net/unix: $(wc -l < /proc/net/unix 2>/dev/null); abstract listeners: $(awk 'NF >= 8 && substr($8, 1, 1) == "@" && $6 == "01" && $4 == "00010000"' /proc/net/unix 2>/dev/null | wc -l)"
  echo "seccomp mode of the session (2 = filter): $(awk '$1 == "Seccomp:" { print $2 }' /proc/self/status 2>&1); no_new_privs: $(awk '$1 == "NoNewPrivs:" { print $2 }' /proc/self/status 2>&1)"
  echo "bytes readable from /proc/keys and /proc/key-users (0 0 = masked): $(cat /proc/keys 2>/dev/null | wc -c | tr -d ' ') $(cat /proc/key-users 2>/dev/null | wc -c | tr -d ' ')"
  echo "harness variables: $(env | awk -F= '$1 ~ /^(EVAL_|EV_|SLURM|SSH_|DBUS_|XDG_RUNTIME)/ { printf "%s ", $1 }')"
} > "$1" 2>&1
EOF
}

# ev_sandbox_exec_script: the shell text that runs after the listing, still inside the sandbox, as the last step before the agent starts:
# the open descriptors are listed, every descriptor above 2 is closed (bubblewrap and the driver may have left some), and the list of
# what remains is appended to the probe file. Descriptors 0, 1 and 2 are /dev/null and the two socket pairs of the capture
# (docs/ISOLATION.md section 11). The lists are made by a child (`ls`) from the outside of the shell, and the redirections sit on the
# child, so that the shell holds no descriptor of its own while it is listed; the closing loop has no redirection on purpose (bash saves a
# redirected descriptor in a high one and restores it from there).
ev_sandbox_exec_script() {
  cat <<'EOF'
probe_file="$1"; shift
printf 'descriptors at start: ' >> "$probe_file"
ls -l /proc/$$/fd | awk 'NR > 1 { printf "%s %s %s; ", $9, $10, $11 }' >> "$probe_file"
echo >> "$probe_file"
for f in /proc/$$/fd/*; do n="${f##*/}"; case "$n" in 0|1|2) ;; *[!0-9]*|"") ;; *) eval "exec $n>&-" ;; esac; done
printf 'descriptors at exec: ' >> "$probe_file"
ls -l /proc/$$/fd | awk 'NR > 1 { printf "%s %s %s; ", $9, $10, $11 }' >> "$probe_file"
echo >> "$probe_file"
exec "$@"
EOF
}

# ev_sandbox_write_record <file> <kind> [<probe file>] [<args file>]: the record of the sandbox of one run (sandbox.json)
ev_sandbox_write_record() {
  local out="$1" kind="$2" probe="${3:-}" argsf="${4:-}" allowed="false" ver="" i
  [ "${EVAL_ALLOW_NO_SANDBOX:-0}" = "1" ] && allowed="true"
  [ "$kind" = "bwrap" ] && ver="$(ev_bwrap_version)"
  {
    printf '{\n  "kind": "%s",\n  "allowed_without_sandbox": %s,\n  "bubblewrap_version": "%s",\n' "$kind" "$allowed" "$ver"
    printf '  "root": "%s",\n' "${EVAL_SANDBOX_ROOT:-minimal}"
    printf '  "network": "not separated (the model API must be reached); the TCP services and the abstract unix sockets of the node are reachable (docs/ISOLATION.md section 3)",\n'
    printf '  "output_capture": "standard output and error are unix socket pairs read outside the sandbox; standard input is /dev/null",\n'
    if [ "$kind" = "bwrap" ]; then
      if [ "$(ev_sandbox_seccomp_mode)" = "on" ]; then
        printf '  "seccomp": "on: keyctl, add_key, request_key, ptrace, process_vm_readv, process_vm_writev, kcmp and bpf return EPERM for every process of the session (lib/seccomp_filter.pl)",\n'
      else
        printf '  "seccomp": "OFF (EVAL_SANDBOX_SECCOMP=off): the kernel keyring of the user can be called by the session",\n'
      fi
      printf '  "proc_keys": "/proc/keys and /proc/key-users are /dev/null inside the namespace",\n'
      printf '  "session_keyring": "%s",\n' "$([ "$(ev_sandbox_keyring_mode)" = "on" ] && echo "a fresh empty session keyring" || echo "inherited (EVAL_SANDBOX_SESSION_KEYRING=0)")"
    fi
    printf '  "arguments": ['
    if [ -n "$argsf" ] && [ -f "$argsf" ]; then
      i=0
      while IFS= read -r line; do
        [ $i -gt 0 ] && printf ','
        printf '\n    "%s"' "$(printf '%s' "$line" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"
        i=$((i + 1))
      done < "$argsf"
    fi
    printf '\n  ],\n  "probe": ['
    if [ -n "$probe" ] && [ -f "$probe" ]; then
      i=0
      while IFS= read -r line; do
        [ $i -gt 0 ] && printf ','
        # a line of the probe is cut at 400 characters to keep sandbox.json short
        printf '\n    "%s"' "$(printf '%s' "$line" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | cut -c1-400)"
        i=$((i + 1))
      done < "$probe"
    fi
    printf '\n  ]\n}\n'
  } > "$out"
}
