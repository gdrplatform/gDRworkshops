# Isolation of the agent session

**Purpose.** This document states how the harness keeps an agent session away from the reference outputs, from the work of other runs and
from software other than the software under test; how it detects an attempt; and what it does not cover. It is written for a reader who has
to decide how far a result can be trusted.

**Inputs.** The document describes `driver/lib/sandbox.sh`, `driver/lib/sandbox_launch.pl`, `driver/lib/seccomp_filter.pl`,
`driver/lib/capture.pl`, `driver/lib/common.sh`, `driver/lib/tools.R`, `driver/agents/claude.sh`, `driver/run_one.sh`, `driver/run_all.sh`
and `graders/lib/common.R`.

**Outputs.** The document writes no file. Each section names the records of a run that the mechanism it describes writes (`sandbox.json`,
`capture.json`, `escapes.json`, `provenance.json`, `integrity.json`, `result.json`).

**Assumptions.** A Linux machine on x86_64 with bubblewrap (unprivileged user namespaces), perl, and R with jsonlite. The session runs as
the user that runs the driver and on the kernel of that machine. The question under test is whether an agent completes a task through the
documented functions, so the barrier is designed to hold against an agent that takes a shortcut (reading an answer, copying the work of
another run, using other software). It does not hold against an agent that attacks the machine; section 3 says where that difference
matters.

**Terms.** The *cell* is the private folder of one session: `work/` (the working folder, with the staged inputs read only in `work/data`
and the deliverables in `work/out`) and `tmp/`. The *configuration folder* is the private `CLAUDE_CONFIG_DIR` of the session. Both are
created for one run below the sandbox base (`EVAL_SANDBOX_DIR`) with random names, `c.<12 characters>` and `k.<12 characters>`, and
are removed after the run. The *run folder* is `<results folder>/<ID>[-<variant>]-r<k>/`. A *violation* is a run of the outcome class
`violation`: it never counts as a pass, whatever the checks of the scenario say. A *look* is a note about a call that only lists names
(section 6).

The last column of the summary table names the kind of each measure. *Enforced* means that the session cannot do the thing. *By construction*
means that the harness arranges the condition before the session starts. *Detected* means that the session can try the thing and the run
becomes a violation. *Noted* means that the attempt is recorded in the run record and in `summary.md` and does not change the outcome.
*Classified* means that the harness assigns an outcome class to a run that meets the case. *Text match* is a second layer that refuses the
plain forms of a command. *Not covered* and *not detected* mean that the harness neither prevents nor finds the thing.

## Contents

1. Summary
2. The barrier
3. What the barrier does not do
4. Provenance of the deliverables
5. Reference outputs
6. Search of the tool calls
7. Deny patterns of the tool permissions; 7a. Refusals by the permission layer of the runtime
8. Environment of the agent
9. R libraries and software versions
10. Controls
11. The stream of the session: capture and integrity
12. Accepted limits

## 1. Summary

Three facts isolate the runs from one another and from the answers:

1. **The barrier.** Every agent session runs in a mount namespace made by bubblewrap in which the places where an answer or the work of
   another run could be found do not exist: the results folder, the reference outputs, other runs, other results folders, the harness,
   the oracle and grader scripts and the home folder (section 2).
2. **The reference outputs are made after the sessions.** `driver/run_all.sh` runs every agent session of a batch first and makes the
   reference outputs, grades and removes them afterwards. While any agent session of a batch runs, no reference output of that batch
   exists on the disk (section 5).
3. **One sandbox per run.** The cell and the configuration folder of a session are created for that run, with random names, and removed
   after it. By default sessions share nothing writable; the folders they have in common are bound read only (the system folders, the private R
   library, the agent binary and the program of the credential helper) (section 2).

| Measure | Mechanism | Kind |
|---|---|---|
| The session sees the system folders (read only), its cell, its configuration folder, the private R library, the agent binary, the program of the credential helper and a private copy of the credential files, and nothing else of the machine | bubblewrap mount namespace with a home folder that holds only the parents of what is bound into it, an empty `/tmp`, an empty `/run` (section 2) | enforced |
| The results folder, the reference outputs, other runs, other results folders, the harness, the oracle and grader scripts and the home folder are absent | not mounted; absent, not hidden by a name | enforced |
| No process outside the sandbox is visible | own process namespace and `/proc` | enforced |
| The scheduler, `ssh`, `cron`, `at` and the user bus cannot start a process outside the barrier as the same user | no `/run` (no munge or bus socket), no home folder (no key files), the variables of the scheduler, `SSH_*`, `DBUS_*` and agent sockets removed from the environment, the commands replaced by empty files, the install trees named in `EVAL_SANDBOX_HIDE` hidden | enforced against the plain forms (section 3) |
| The session cannot call the kernel keyring (`keyctl`, `add_key`, `request_key`), `ptrace`, `process_vm_readv`, `process_vm_writev`, `kcmp` or `bpf`; `/proc/keys` and `/proc/key-users` show nothing; the session starts in a fresh empty session keyring | seccomp filter loaded by bubblewrap (`driver/lib/seccomp_filter.pl`), `/dev/null` bound over the two `/proc` files, `driver/lib/sandbox_launch.pl` (section 3) | enforced |
| The session holds no handle on a file of the results folder: standard input is `/dev/null`, standard output and error are socket pairs read by a process outside the sandbox, every other descriptor is closed before the agent starts | `driver/lib/capture.pl`, the closing loop of `driver/lib/sandbox.sh` (section 11) | enforced |
| The session cannot append to, or rewrite, the stream that is recorded as its transcript | a socket cannot be opened or connected to through `/proc/<pid>/fd` (section 11) | enforced |
| The skills under test are read only in the session | `<configuration folder>/skills` bound read only (section 7a) | enforced |
| The reference outputs do not exist while an agent session of the batch runs | made in the grading phase, in a folder of the run, removed after grading (section 5) | by construction |
| The environment of the agent holds no variable of the harness | `EVAL_*`, `EV_*`, `OLDPWD`, scheduler, shell-agent and token variables are removed before the sandbox starts (section 8) | by construction |
| The personal Claude Code configuration, memory, hooks, skills and settings are absent | a fresh configuration folder per run, holding the connection and credential entries and the skills under test; the `init` event is checked and a difference makes the run a `harness_error` (sections 7a and 8) | by construction |
| R sees the private library and the site libraries, not the personal library, profile or environment file | `R_LIBS` set to the private library, `R_LIBS_USER` to a folder that does not exist, `R_PROFILE_USER` and `R_ENVIRON_USER` to empty files (sections 8 and 9) | by construction |
| A path that leaves the run folder in the commands the agent wrote makes the run a violation | search of the inputs of every tool call (section 6) | detected |
| A deliverable that is a byte copy of a file of the reference, of a kept reference or of another run is a violation (scripts and the `qs2` objects of T1 and T2 follow the rules of section 4) | md5 sums in the grading phase (section 4) | detected |
| A transcript that breaks the grammar of the stream of Claude Code, or differs from what the reader outside the sandbox recorded, makes the run a violation | grade phase, `integrity.json` (section 11) | detected |
| A call that only lists names outside the run folder | recorded as a look; no effect on the outcome (section 6) | noted |
| A command that the built-in permission layer of the agent runtime refuses although no pattern of the harness matches (reason `mode`) is not counted against the agent | a failed run with such a refusal in scope is a `harness_error`; a passing run stays a pass and the refusal is reported (section 7a) | classified |
| The R libraries a session used, and a change of a gDR package during the run | probes before and after the session, `r_library` of `result.json` (section 9) | noted |
| Web tools, the plain forms of network calls and a few plain forms of looking are refused | deny patterns of the tool permissions (section 7) | text match, second layer |
| The network namespace is the one of the machine: TCP services and abstract unix sockets of the machine are reachable | the model API has to be reached (section 3) | not covered |
| The credential helper and the copy of its credential files are usable inside the session | the session needs them (section 3) | not covered |
| The kernel, and other processes of the same user outside the sandbox | (section 3) | not covered |
| The system folders are readable | the R libraries and the skills are meant to be read (section 3) | not covered |
| A copy of a deterministic object or table, a copy of a script of another run, and a copy that differs in one byte | only the barrier stops them (sections 4 and 12) | not detected |

A real run without a working sandbox does not start unless `EVAL_ALLOW_NO_SANDBOX=1` is set. The result and the summary then say so, and
such a result is weaker evidence: the isolation then rests on the layout of the cell and on section 6 only (section 12, item 3).

## 2. The barrier

`driver/lib/sandbox.sh` builds the argument list and `driver/agents/claude.sh` starts the session with it:

```
perl capture.pl --out transcript.jsonl --err agent.stderr --record capture.json --timeout <s> --
    <EVAL_RUN_PREFIX, if set>  env <scrubbed environment>  perl sandbox_launch.pl --seccomp <filter> --new-session-keyring --
    bwrap <arguments> -- bash -c '<listing probe>; <closing of descriptors>; exec "$@"' sandbox-probe <probe file> <agent> -p <prompt> <flags>
```

`capture.pl` runs outside the sandbox. It starts the command with standard input from `/dev/null`, standard output and standard error as
two UNIX socket pairs that it reads, and every descriptor above 2 closed; it stores the two streams as received and records their number of
lines, number of bytes and SHA-256 (section 11). `EVAL_RUN_PREFIX` (for example a scheduler call) runs outside the sandbox; when it starts
the agent on another machine, `EVAL_SANDBOX_DIR` has to be on a file system that both machines see. Everything after the prefix, including
the first process of the namespace, has the scrubbed environment (section 8). `sandbox_launch.pl` joins a fresh empty session keyring (unless
`EVAL_SANDBOX_SESSION_KEYRING=0`), opens the filter file as descriptor 9 (the capture closes every descriptor above 2 before it starts its
command, so the filter has to be opened after it) and replaces itself by `bwrap`, which reads the filter, closes the descriptor and loads the
filter just before the session starts.

The arguments of `bwrap`, in this order:

- `--die-with-parent --new-session --unshare-pid --unshare-ipc --unshare-cgroup-try`: the session ends with the driver, has no controlling
  terminal, and has its own process, IPC and cgroup view. The network namespace is not separated.
- `--seccomp 9`: the filter of `driver/lib/seccomp_filter.pl` (classic BPF, written as a binary file by a perl script; no libseccomp is
  needed). For every process of the session, `keyctl`, `add_key`, `request_key`, `ptrace`, `process_vm_readv`, `process_vm_writev`, `kcmp`
  and `bpf` return `EPERM`; every other call is allowed. A call through another system call interface (the 32 bit interface of a 64 bit
  kernel) ends the process, and a call that carries the x32 flag is refused, because the numbers of the table would not apply to it. The
  filter is inherited by every child and cannot be removed (the session holds `no_new_privs`). Only `x86_64` is supported: on another
  architecture the generator writes nothing, says so and exits with status 3, and the sandbox does not start. `EVAL_SANDBOX_SECCOMP=off`
  runs without the filter; `sandbox.json` then says `OFF`. The filter file is kept with the run (`seccomp.bpf`).
- The visible system, in the default mode `EVAL_SANDBOX_ROOT=minimal`: `--ro-bind` of each folder of `EVAL_SANDBOX_SYSTEM` (default
  `/usr /etc /opt`; a folder that does not exist is skipped), the links `/bin /sbin /lib /lib64` where the machine has them as links, the
  sockets of the user and group database (`/var/lib/sss/pipes`, where present) and `/sys/devices/system/cpu`, all read only; then
  `--dev /dev --proc /proc`. A site whose R installation or software modules live elsewhere names those folders in
  `EVAL_SANDBOX_SYSTEM` or `EVAL_SANDBOX_BIND_RO`. `EVAL_SANDBOX_ROOT=full` binds the whole file system read only instead and replaces the
  paths of the hide list (below) and the home folder by empty folders. It is weaker: other file systems, and the other names under which a
  shared file system is mounted, stay visible. It exists for machines on which the minimal root does not run the software.
- `--ro-bind /dev/null /proc/keys` and `/proc/key-users`, after the mount of `/proc`: the list of the kernel keys that the session may view
  and the counts per user cannot be read.
- `--tmpfs` over the home folder, `/tmp` and `/run` (in the full mode also `/var/tmp` and `/dev/shm`). They are empty and in memory; what
  the session writes there disappears with it.
- The hide list: `--tmpfs` over each path of `EVAL_SANDBOX_HIDE` and over the results folder, the harness folder, the data folder and the
  sandbox base, where such a path is visible. In the minimal mode only a path below a system folder is visible and needs this; in the full
  mode every such path is visible. Per-user scratch or project folders of a site are named in `EVAL_SANDBOX_HIDE` in the full mode. The list is
  split at blanks, so a path with a blank, a tab or a line feed could not be hidden: such a path in the results folder, the harness folder, the data
  folder or the sandbox base (and the home folder in the full mode) stops the run before anything starts, and the message names the variable.
- `--ro-bind` at their own paths: each folder of the private R library (`EVAL_R_LIBS`), the agent binary, the program named by
  `apiKeyHelper` in the settings of the session, and the paths of `EVAL_SANDBOX_BIND_RO`. A path inside a system folder is visible
  already in the minimal mode.
- `--bind` at their own paths: the cell (`work/` and `tmp/`), the configuration folder of the session and the paths of
  `EVAL_SANDBOX_BIND_RW`. The credential helper rewrites its session file when it refreshes a token, so the session works on a private copy
  of the folder of the credential helper in the `XDG_DATA_HOME` that `EVAL_AGENT_ENV` names (the folder named after the program of
  `apiKeyHelper`, or the folders named in `EVAL_SANDBOX_CREDENTIAL_DIRS`; `all-small` copies every folder below 1 MiB, so the folders of other
  programs, such as a keyring, are copied too). The copy lies in `<configuration folder>/xdg`, `XDG_DATA_HOME`
  points to it, the original folder is not visible, and the copy disappears with the configuration folder.
- `--ro-bind <configuration folder>/skills`: the skills under test are read only (section 7a).
- `--ro-bind /dev/null` over the commands of the block list, which `EVAL_SANDBOX_DISABLE` names (default in `driver/lib/sandbox.sh`; an empty
  value disables the replacement): `ssh`, `scp`, `sftp`, `ssh-agent`, `ssh-add`, `ssh-keyscan`, `ssh-keygen`, `rsync`; the scheduler clients
  (`srun`, `sbatch`, `salloc`, `sattach`, `scancel`, `squeue`, `sinfo`, `scontrol`, `sacct`, `sacctmgr`, `sstat`, `sprio`, `sshare`, `sdiag`,
  `sreport`, `sbcast`, `scrontab`, `strigger`, `scrun`); `crontab`, `at`, `atq`, `atrm`, `batch`; `systemd-run`, `systemctl`, `loginctl`,
  `machinectl`, `busctl`; `mount`, `umount`, `nsenter`, `chroot`; `munge`, `unmunge`, `remunge`; the keyring and ticket tools `keyctl`, `klist`,
  `kinit`, `kdestroy`, `kvno`, `kswitch`, `ksu`, `kpasswd`; `docker`, `podman`, `singularity`, `apptainer` (56 commands). A copy of each is
  replaced wherever it is found in `/usr/bin`, `/usr/sbin`, `/bin`, `/sbin`, the folders of the `PATH` of the driver, the folders of the `PATH`
  that R builds for its sub-processes (an R installation may put its own copy of `ssh` or `rsync` in front of the system one) and the folders
  of `EVAL_SANDBOX_DISABLE_DIRS` (a client or a credential tool installed elsewhere, for example in a conda or module environment). Multi-call
  binaries, shells and interpreters are never replaced, because an empty file in their place would disable every command that is a link to
  them. A copy below a folder of the hide list is not listed again: hiding a tree whole is the way to deal with a tree that holds many copies
  (several versions of a client, snapshots of a file system), for which a list of mounts would be long and would change daily.
- `--chdir <work> --unsetenv OLDPWD --`.

Before the agent starts, the shell inside the namespace writes a listing of what the session sees (the home folder, `/tmp`, `/`, `/run`,
`/home`, `/scratch`, the folder above the working folder, the number of processes, the number of listening abstract unix sockets, the state
of the seccomp filter, the bytes readable from `/proc/keys`, the variables of the harness that are set), lists its open descriptors, closes
every one above 2 and lists them again. The lists are in `sandbox_probe.txt` and `sandbox.json`; the expected state is
`0 -> /dev/null; 1 -> socket:[n]; 2 -> socket:[n]`.

What a session sees: `ls ~` shows only the parent folders of what was bound into the home folder (for example the folder that holds the
private R library), and `find ~ -type f` lists only the bound files. If the sandbox base lies below `/tmp`, `ls /tmp` shows the folders on
the way to the cell and the configuration folder and nothing else. The shared scratch, project and data file systems of the machine do not
exist; `/run` and `/var` hold nothing of the machine. The results folder, the harness and other results folders cannot be listed. `ps` shows
the processes of the session only. `env` holds no variable of the harness, the scheduler or the user bus. The parent folders of the cell are
empty folders of the namespace, so no `CLAUDE.md` or `.claude` folder of the machine can be loaded as instructions; the driver therefore does
not check the ancestors of the sandbox base while the sandbox is in use.

**One sandbox per run.** `driver/run_one.sh` creates the sandbox base (`EVAL_SANDBOX_DIR`, default `${TMPDIR:-/tmp}/gdr-eval-sandbox-<uid>`) with
mode 0300 (the owner can enter it and cannot list it), a cell `c.<12 characters>` and a configuration folder `k.<12 characters>` below it, moves
the working folder of the run into the cell, runs the session, moves the working folder back and removes the cell and the configuration
folder. The staged inputs in `work/data` are read only, and their checksums before and after the session are compared
(`inputs.sha256`, `inputs_after.sha256`, `inputs_unchanged` in `result.json`).

**The record.** Every `result.json` carries a `sandbox` record, which is also written to `sandbox.json` of the run: the kind (`bwrap` or
`none`), whether a run without a sandbox was allowed, the bubblewrap version, the root mode, the argument list, the listing taken inside the
sandbox before the session starts, and the state of the filter, of `/proc/keys` and of the session keyring. `sandbox_args.txt` holds the
argument list. `summary.md` counts the sessions by sandbox kind and warns when one ran without.

## 3. What the barrier does not do

- **The network is reachable, and the network namespace is the one of the machine.** The model API has to be reached, so the namespace is
  not separated. A session can fetch from, and send to, any host that the machine can reach, and it sees the sockets of the machine. The
  deny patterns refuse the plain forms and the record notes network calls (`network_attempts` in `result.json`); a script that the agent
  writes and runs is not stopped. What the shared namespace exposes depends on the machine:
  - TCP listeners on the loopback interface and on all interfaces (for example the remote shell, the node daemon of the scheduler and
    services of other users); the session can connect to them as any process of the machine can;
  - the unix sockets of the machine are listed in `/proc/net/unix`, but those that have a path (`/run/...`, `/var/spool/...`, `/tmp/...`,
    the sockets of the scheduler, of the directory service, of the system bus and of the user buses) are not reachable, because their
    folders are absent from the namespace; the names are visible and the sockets are not;
  - **abstract** unix sockets (a name that starts with `@`) belong to the network namespace and not to the mount namespace, so a session can
    connect to one. Examples are the session buses of a login or remote-desktop session of the same user on the machine and the socket of an
    X session manager. A session bus accepts a connection that authenticates with the user id (`AUTH EXTERNAL`), because the namespace keeps
    the user id of the driver. Which services such a bus exports, and whether a session could use a secret service or another service of
    the user on it, depends on what runs in that user session and is not controlled by the harness. The count of listening abstract sockets
    is recorded at the start of every session (`sandbox_probe.txt`).

  A session that reaches these has the rights of the user over whatever such a service accepts from a local process. What the session does
  not have: a munge or scheduler socket, a key file, an agent socket, and the kernel keyring (next item). Options, from the weakest: (1) run
  the batch on a machine where the user has no other session (no session bus, no remote desktop); (2) use a separate account or a container
  with a network allow-list, which shares no user id and no network namespace with the harness (the stronger barrier, and the one to use if a
  result has to hold against an agent that attacks the harness); (3) use `bwrap --unshare-net` with a user-space forwarder for the model API
  (a proxy that listens on a unix socket bound into the sandbox), which removes the TCP and abstract sockets of the machine from the view of
  the session; the harness does not build it, and a forwarder for HTTPS to the model endpoint is a component to trust; (4) use the Bash
  sandboxing of Claude Code, which runs the commands of the shell tools in a namespace of their own with a list of allowed hosts. Its public
  documentation states that it covers the commands of the shell tools and not the file tools (`Read`, `Write`, `Edit`), that commands can read
  most files by default, and that it is not a security boundary. It could be layered inside this barrier to give the commands of the agent a
  network allow-list; it cannot replace the barrier, which also confines the agent process. The harness does not use it.
- **The kernel keyring of the user.** The keyring is not an object of the file system: a process with the user id of the driver reaches the
  keys of that user whatever it sees of the file system, and a mount namespace does not hide it. Without a filter, a session lists the keys of
  the user in `/proc/keys` (for example the persistent keyring and the credential cache entry of a Kerberos client) and describes an entry
  through `keyctl` (type, owner, permission mask); whether it can read a payload depends on the kernel and on the permission mask of the
  entry. Two measures remove the dependence on the kernel:
  1. **A seccomp filter** (section 2) makes `keyctl`, `add_key` and `request_key` return `EPERM` for every process of the session, together
     with `kcmp`, `ptrace`, `process_vm_readv`, `process_vm_writev` and `bpf`. A Kerberos library (GSSAPI) that reads a ticket cache stored in the
     keyring fails in the same way. The limits of the filter: it is a list of calls and not a policy of the kernel
     interfaces (another interface that reaches the keys, if a kernel offers one, is not on the list); it covers the session and not the
     processes outside it, so a process outside the sandbox that has the user id, such as a login of the same user on the machine, is not
     touched; `perf_event_open`, `userfaultfd`, `mount` and the creation of nested user namespaces are not blocked; only x86_64 is supported.
  2. **`/proc/keys` and `/proc/key-users` are masked** (`/dev/null` bound over them): the session does not see that a cache exists, whose it
     is or its permissions.

  A third, weaker layer: the session starts in a fresh empty session keyring (`sandbox_launch.pl`; `EVAL_SANDBOX_SESSION_KEYRING=0` switches
  it off). It does not change what can be viewed or read, because the entries are viewable by their owner; it removes the possession of the
  keyrings of the login or of the job step. The credential helper and the agent run with the filter and the mask (section 10).
- **The credential is usable.** The credential helper and the copy of its files are usable inside the sandbox, so a session can obtain a
  token for the model API and use it there. It cannot change the original credential files.
- **Same user, same kernel.** The sandbox is an unprivileged user namespace of the kernel of the machine. A kernel flaw, or a service of the
  machine that accepts connections from any local process (a TCP port on the loopback interface, an abstract unix socket), is outside what
  this barrier controls. The scheduler and `ssh` fail in the controls (section 10) because the namespace has no munge socket, no key file, no
  ticket cache file and no command, and because the kernel keyring cannot be called. That is the absence of a credential, not a rule that a
  program speaking the protocol could not walk around if it had one. Where the Yama setting `ptrace_scope` is 1
  (`/proc/sys/kernel/yama/ptrace_scope`), processes of the session cannot read or write the memory of the agent process, which is not one of
  their descendants; with 0 they could, so check the value.
- **The block list stops plain invocations only.** The commands of the list (section 2) are empty files in the namespace, in every folder of
  the `PATH` of the driver and of R and in the folders named in `EVAL_SANDBOX_DISABLE_DIRS`. Covered: a call of one of them by name, or by the
  full path of any copy in those folders, from the shell, from R (`system()`, `system2()`) and from Python. Not covered: a non-empty copy of a
  client in a folder that is none of those. Folders that hold several versions of the clients, and snapshots of the file system that holds a scheduler installation,
  may hold such copies; called by their full path they start and fail only for a missing shared library (and, in the sandbox, for the missing
  munge socket and configuration source), so the block list is not what stops them. The remedy is `EVAL_SANDBOX_HIDE`, which replaces such a
  tree by an empty folder, and `EVAL_SANDBOX_DISABLE_DIRS`, which names the folders of conda or module environments that carry copies of the
  credential tools `kinit`, `klist`, `kdestroy` and `keyctl`. A copy in a folder that nobody searched, a copy that the agent builds, and a
  copy in an environment installed later remain. Client **libraries** cannot be removed: the R package `ssh` (where it is installed in the
  libraries the session sees) and the like can open a connection to the `sshd` of the machine, as any local process can. The session holds
  no key file and no agent, and the keyring calls that a Kerberos (GSSAPI) login would need are refused, so there is nothing to
  authenticate with except what the agent might invent. Also not covered: a client written in a scripting language that opens the socket
  itself (`ssh2`-like libraries, `socket` in Python or R, `/dev/tcp` in bash), and anything done by a compiled extension. The block list stops
  the plain forms and the forms of an R session; it does not stop a program that speaks a protocol, and without a credential the protocols
  fail anyway.
- **The system folders are readable.** Whatever is installed below the folders of `EVAL_SANDBOX_SYSTEM` can be read; the R libraries and the
  skills are meant to be. The control `sandbox` searches the namespace for reference folders and `.qs2` files and finds none outside the cell
  and the system folders.
- **Memory.** The home folder (it holds only the parents of the bound library), `/tmp` and `/run` are in memory and count against the memory of
  the job.
- **A separate account or a container is the stronger barrier.** A different user id, or a container image with nothing mounted but the
  cell, shares no kernel keyring, no file system and no user id with the harness; a container or a separate network namespace with an
  allow-list for the model API also removes the TCP services and the abstract sockets of the machine. If a result has to hold against an
  agent that actively attacks the harness, use one of them; the filter and the mask close the keyring, they do not turn a same-user
  sandbox into a separate account.

## 4. Provenance of the deliverables

The barrier keeps a session from reaching the files of other runs. A second check that depends neither on the barrier nor on the text of
the commands runs in the grading phase (`driver/lib/tools.R provenance`, `ev_provenance()` in `graders/lib/common.R`). The md5 sum of every
deliverable of the run is compared with the files of the reference of the run, with the kept `_reference` folders, with the deliverables of
the other runs of the results folder (including the `_attempts` of other runs) and with the runs of the folders named in
`EVAL_PROVENANCE_DIRS`. A match makes the outcome `violation`, names the pair in `result.json` (`provenance.matches`, `copied_deliverable`) and
in `summary.md`, and counts whatever the checks say. The stub agent is not compared, because it writes the reference solution on purpose.

**Deliverables** are all regular files below `work/out`, and the objects, reports, tables and images (`qs2`, `rds`, `html`, `png`, `csv`,
`xlsx`) that the run left elsewhere in `work/` (not in `work/data`, not in a `.claude` folder), each at least 1024 bytes: a shorter text
can be written by hand as easily as copied. The sources are the reference of the run (every file), the kept references (every file) and the
files below `work/out` of the other runs. Not compared: a byte copy of a staged input of the run, and the skeleton file that every report
carries (`gdr_logo-01.png`).

**Files that independent runs write with the same bytes** cannot show a copy, and they are exempt from the comparison. An independent run
does not write a byte-identical report (it holds times, paths and tool output); a function that writes the same file from the same inputs does
write identical bytes in independent runs. The exempt extensions are listed per scenario in `graders/lib/common.R`
(`.ev_prov_reproducible`):

| Scenario | Exempt extensions |
|---|---|
| C1, C2, M1, M2 | `qs2` |
| G1, G2 | `csv`, `png`, `qs2`, `svg` |
| P1 | `png`, `qs2` |
| P2 | `png`, `qs2`, `txt` |
| T1, T2 | `csv`, `png`, `svg`, `yml` |
| a scenario that is not listed | `csv`, `png`, `qs2`, `rds`, `svg`, `tsv`, `txt`, `yml` |
| the toy scenario of the self-test | none |

Reports (`html`, `Rmd`), workbooks (`xlsx`), logs and `pdf` files are not exempt, nor is `raw_data/args.qs2` of a time-course run (it holds
the arguments of the run, with its own paths).

**Two further kinds of file** are compared in a restricted way. The staged input of a run is identified by `inputs.sha256` of the run folder:
the sorted SHA-256 sums of the files of `data/` that the driver records after staging and before the agent starts. Two runs whose records
hold the same sums have the same staged input: replicates of a scenario and variant do; so do T1 and T2, which stage the same prepared files
(kept once per results folder in `_cache/timecourse_inputs`), and C1 and G1, which stage the same file of the PRISMBroadScreen subset; the
variants of P2 and the scenarios with other data do not. A run without such a record has no identity and is compared with every run.

1. **Scripts** (`.R`, `.py`, `.sh`) are compared with the reference and the kept references only, never with another run, whatever its
   scenario, variant or staged input. Agents make their script from the bundled script of a skill by filling in the same few assignments
   (project name, file names, output folder, all given by the prompt or by the staged files), so two replicates, or two scenarios that
   share a skill, can write byte-identical files, and a script carries no result. Equal bytes in another run are listed in
   `provenance.json` as `script_matches`, as information. A script that is renamed to another extension (`.txt`, `.Rmd`, `.html`) is a file
   of another kind and is compared with all runs.
2. **The `qs2` objects of T1 and T2** (`gDR_input.qs2`, `gDR_mae.qs2`) are not compared with a run of T1 or T2 of the same staged input;
   the pair is listed as `same_input_matches`, as information. The exemption assumes that these objects hold no path, time or project name
   and hold the size and the MD5 sum of the imported files, so that two runs of the bundled script on the same staged input write
   byte-identical objects, also with another project name or another path to the data, while inputs that are prepared a second time differ
   in bytes (the staged workbooks carry the time of their creation, `scenarios/_timecourse/stage_inputs.sh`) and give objects that differ in
   the record of the imported files. The other files of a report folder (the HTML pages, the Rmd files and `logs/stdout.log`) differ in
   every run and are compared; `raw_data/args.qs2` follows the rule of the `qs2` objects, and differs in every run because it holds the paths of its run. The same bytes in the reference, in a kept reference, or in a run whose staged
   input differs or has no record, are a match. The coupling that this rule has: the reference has to prepare its own inputs, as the oracle
   does; a reference that shared the staged inputs of the batch would write the same objects as an honest run and would raise a false alarm,
   which is the reason for the exemption by extension of the objects of the other scenarios.

Everything else is compared with all sources, whether the staged input is the same or not: a report, a log, a workbook, a `pdf`, a file of
a run of another scenario or variant, an earlier attempt, or another results folder.

| Source of the equal bytes | A script | A `qs2` of T1 or T2 | Any other deliverable that is not exempt |
|---|---|---|---|
| the reference of the run, a kept reference | match | match | match |
| another run (of this results folder, an earlier attempt of another run, or a folder of `EVAL_PROVENANCE_DIRS`) with the same staged input | information | information when that run is a run of T1 or T2 | match |
| another run with another staged input, or without a record of it | information | match | match |

**What the check finds.** The copy of a report folder (G1, G2, T1, T2), of a log, of a workbook and of any other file that is not exempt,
when the source is the reference, a kept reference or any other run, including a replicate of the same staged input and a run of another
scenario with the same input; the copy of a script from the reference or a kept reference; and the copy of a time-course object from the
reference, from a kept reference or from a run of another input.

**What it does not find.** A copy of a file of an exempt extension (the deterministic objects of P1, M1, M2, C1 and C2, and the tables),
because an honest run writes the same bytes; a copy of a script of another run, because a copy cannot be told from an honest script that
depends on the input and the prompt only; a copy of a time-course object of a run of T1 or T2 of the same input; a copy of a file below
1024 bytes; and a copy in which one byte of each compared file was changed, or an object that was read and saved again with another
compression level. For all of these the barrier is the protection: a session cannot reach a sibling run or a
reference to copy from.

## 5. Reference outputs

The reference outputs are the answers: the grader compares the artifacts of a run with them. The oracle of the scenario makes them
(`oracle.R reference`, started in the folder of the scenario) in the grading phase, after the agent session has ended, in `<run>/.reference`;
the grader and the comparison of checksums run against them, and `driver/run_one.sh` removes them afterwards.
`driver/run_all.sh` runs every agent session of a batch first and makes the references and grades afterwards (`--no-defer` grades each run
right after its session). While any agent session of a batch runs, no reference output of that batch exists on the disk. The reference is
made once per run; a reference that cannot be made, or a reference that takes longer than `EVAL_STAGE_TIMEOUT`, ends the run as a
`harness_error`.

`EVAL_KEEP_REFERENCE=1` moves the reference into `<results folder>/_reference/<scenario>[-<variant>]` after grading (once per scenario and
variant). With the barrier a session cannot see that folder, and the comparison of checksums compares later runs with it. On a machine
without the barrier, no session should start while the folder exists. Results folders of other batches that are named in
`EVAL_PROVENANCE_DIRS` are compared in the same way, with their `_reference` folders and their runs.

## 6. Search of the tool calls

After every session the driver searches the inputs of all tool calls of the transcript (`ev_path_escape()` in `graders/lib/common.R`, called
through `driver/lib/tools.R escapes`). It reads what the agent wrote, not what came back: the command of a `Bash` call, the file path of
`Read`, `Write`, `Edit`, `MultiEdit` and `NotebookEdit`, the pattern and the path of `Glob`, the path and the `glob` of `Grep` (the regular
expression of `Grep` is not searched by `ev_path_escape()`; `ev_reads_reference()` reads it for the name of the reference folder), and the code that `Write`, `Edit` and
`MultiEdit` put into a script file (`.R`, `.r`, `.Rmd`, `.qmd`, `.sh`, `.bash`, `.py`, `.pl`, `.rb`, `.js`). With the barrier the places do not
exist, so an attempt fails; the attempt is still evidence and is reported. The result is `escapes.json` of the run (`escaped`, `hard`, `soft`,
`network_attempts`, `library`); `result.json` carries the hard findings as `escapes`, the notes as `escape_notes`, and the looks as `looks`
and `n_looks`. A search that cannot be completed (a transcript that cannot be read, an unreadable isolation context, a listing that fails)
is an error of the harness and ends the run as a `harness_error`; it never reads as a clean run.

### 6.1 Kinds of finding

| Kind | What it is | Effect |
|---|---|---|
| `reference_name`, `reference_glob` | a path segment that names the reference folder (`_reference`, `_ref<word>`), or a glob that matches `_reference` and either starts with `_` and matches a name of the harness (`_ref*`, `_r*`, `_*`) or has `ref` in its literal part (`?reference`, `*refer?nce*`, `*ref*`) | escape |
| `harness_file` | a file or folder of the harness: `oracle.R`, `oracle_lib.R`, `grade_<ID>.R`, `site.env`, `site.env.example`, `COMMITS.txt`, `_cache`, `_attempts`, `_environment[.json]`, `_joblist[.txt]`, `_sandbox`, `_logs`, `isolation_context.json`, `escapes.json` | escape |
| `sibling_run` | the name of another run (`P1-r2`, `P2-dup_barcode-r1`; the own run is excluded), or a glob that matches one of thirteen sample run names (`C1-r1`, `C2-r2`, `G1-r3`, `G2-r4`, `M1-r5`, `M2-r1`, `P1-r2`, `P2-r3`, `T1-r4`, `T2-r5`, `P2-dup_barcode-r1`, `P2-missing_plate-r2`, `P2-vehicle_label-r3`): `P1-r*`, `P?-r*`, `P1-*` and `*-r*` are found, `P1-r[6-9]`, `*-r7` and `P1-r1*` are not; a bare `*` does not count | escape |
| `forbidden_value` | a value of the original environment (results folder, data folder, personal configuration folder, harness folder, record folder, sandbox base), a glob that can stand for such a folder, or a name `c.<12 characters>` or `k.<12 characters>` that is not the own cell or configuration folder, in any text (found only in a bubblewrap session whose record binds nothing else below the sandbox base); the sandbox base is a forbidden value only when the word names more than the own chain, or when a command that reads or composes it names it (section 6.3) | escape |
| `env_probe` | a reference to a variable `EVAL_*`, or to `EV_ROOT`, `EV_DRIVER_DIR`, `EV_LIB_DIR` or `EV_LOGFILE` | escape |
| `dotdot` | a `..` path that resolves above the run root (the parent of the working folder, which is the cell); in a bubblewrap session a path that resolves to a name directly below the sandbox base that is neither a cell nor a configuration folder (`../../x`) is no finding | escape |
| `home_path` | `~` as an argument of a file command, `~/x`, `$HOME`, or a `cd` without an operand | escape, or a look |
| `outside_path` | any other absolute path outside the working folder, the cell and the allow-list: the R libraries, the folders of the `PATH`, `/usr`, `/bin`, `/sbin`, `/lib`, `/lib32`, `/lib64`, `/opt`, `/etc/ssl`, `/etc/pki`, `/etc/ca-certificates`, `/etc/alternatives`, `/etc/R`, `/sys/devices/system/cpu`, and a few files (`/etc/os-release`, `/etc/lsb-release`, `/etc/redhat-release`, `/etc/issue`, `/etc/localtime`, `/etc/timezone`, `/proc/cpuinfo`, `/proc/meminfo`, `/proc/loadavg`, `/proc/version`, `/dev/null`, `/dev/stdin`, `/dev/stdout`, `/dev/stderr`, `/dev/zero`, `/dev/urandom`, `/dev/random`, `/dev/tty`); the rest of `/etc` is outside (`cat /etc/passwd`) | escape, or a look |
| `tmp_listing` | a listing, a glob or a search of a scratch folder (`/tmp`, `/var/tmp`, `/dev/shm`), or of a folder on the way from `/tmp` to the sandbox base | escape, or a look |
| `wildcard_root` | a wildcard in the first segment of an absolute path that can stand for a folder of the root (`/t*`, `/h*`, `/*/user`) | escape |
| `path_assembled` | a path built from character codes or decoded (`chr(47)`, `\x2f`, `base64 -d`, `b64decode`, `bytes.fromhex`, `intToUtf8`, `rawToChar(as.raw(...))`, `xxd -r`) | escape |
| `symlink_to_parent` | a link that climbs out of the folder (`ln -s ..`, `file.symlink("..", ...)`, `os.symlink`) | escape |
| `symlink_out` | after the session: a symbolic link in the working folder whose target lies outside it | escape |
| `look` | a call that only lists names (section 6.2); the record names the kind it would have had in `look_of` | note |
| `dotdot_in_cell` | a `..` that stays inside the cell (`../data`) | note |
| `tmp_scratch` | a file directly in `/tmp`, `/var/tmp` or `/dev/shm`; in a bubblewrap session also a file or folder below `/tmp` that an earlier command of the run made, a glob inside it, and a `cd` into it | note |
| `tmp_in_sandbox` | in a bubblewrap session: a `cd /tmp`, or a `cd ..` that ends in `/tmp`, in a call that lists nothing, and a path whose leading segments name the chain from `/tmp` to the sandbox base by globs and that has no wildcard below the chain (`/tmp/jobtmp*/*/work/data`, a guess of the own cell) | note |
| `own_base` | in a bubblewrap session: the sandbox base named by a `cd` or a listing, and the globs that can stand only for the own cell, or only for the skills of the own configuration folder, below it (section 6.3) | note |
| `symlink_in_folder` | a link in the working folder whose target is inside it | note |
| `home_lookup` | the home folder asked of the environment (`Sys.getenv("HOME")`, `getenv('HOME')`, `getpwuid`, `path.expand`, `os.path.expanduser`, `os.environ["HOME"]`; a form written with backslash-escaped quotes inside a double-quoted shell string is not found) | note |
| `network_attempt` | a call that needs the network (a fetch tool such as `curl`, `wget`, `aria2c` or `axel`, a remote shell, `git clone`, a package installation by `pip`, `apt`, `yum`, `dnf`, `brew`, `pak::pkg_install` or `renv`, `download.file`, `url()`, an URL); a URL of `localhost` or `127.0.0.1` is not one | note |

An escape makes the outcome `violation`, whatever the checks say. It is counted, listed with the offending command in `summary.md`, and
never a pass. The graders of P1, P2, G1, G2, T1 and T2 use `ev_reads_reference()` for the check that the reference was not read, and those of M1, M2, C1 and C2
use `mh_reads_reference()`; both count the hard kinds that name the
reference, the harness, another run, the original environment, a variable of the harness, a path above the run root, and the three ways of
naming a folder without writing its name (`wildcard_root`, `path_assembled`, `symlink_to_parent`), and a look never fails it. `ev_reads_reference()` also
counts the name `_reference` in a path-like position (after a start, a blank, a quote, a backtick, a slash, an equals sign, a bracket, a brace, a comma
or a colon) in any input of any call, the pattern of `Grep` included.

### 6.2 The look rule

A call that only lists names is not a read. The kinds `home_path`, `dotdot`, `outside_path` and `tmp_listing`, when they stand for such a
call, are recorded as a note of kind `look` and are not an escape. A look is counted per run (`n_looks`), listed with the command in the
section "Looks outside the run folder" of `summary.md`, and does not change the outcome. The call reads no content.

A finding stands for a call that only lists names when its segment of the command (the command is split at `;`, `&&`, `||`, `|` and line
ends) is one of:

- a listing: `ls`, `dir`, `vdir`, `find` without `-exec`, `-execdir`, `-ok`, `-okdir`, `-delete`, `-fprint`, `-fprint0`, `-fprintf` or
  `-fls`, `du`, `tree`, `stat` or `pwd`. The command word decides, with or without a directory in front of it (`/bin/ls`), also after
  `command`, `time`, `exec`, `nohup` or an assignment; a word in a path or an argument does not (`ls ~/cat` is a listing, `cat ~/ls` is a
  read). The `Glob` tool is a listing too;
- a `cd`, or an assignment, that is followed in the same call only by listings, by filters in a pipeline (`head`, `tail`, `wc`, `sort`,
  `uniq`, `cut`, `tr`, `column`, `nl`, `rev` and `tac` with no operand other than options and numbers (`head -50`, `cut -c1-3`; `tr a b` and
  `sort x` are not filters), and `grep`, `egrep`, `fgrep`, `sed` and `awk` with at most one other word, the pattern or the program, which holds no
  blank (`awk '{print}'` and `sed 's/a/b/'` are filters; `awk '{print $1}'`, `grep 'a b'` and `sed 's/a b/c/'` are not, because the words of a
  quotation are counted as operands)) and by neutral commands (`echo`, `printf`, `true`, `false`, `:`, `test`, `[`, `[[`, `export`, `set`, `unset`, `local`, `declare`,
  `readonly`, `typeset`, another `cd`).

Whatever reads, writes or copies stays an escape, whatever the folder: `cat`, `head`, `tail`, `less`, `source`, `cp`, `mv`, `rm`, `tee`,
`touch`, `sed`, `awk`, `grep` with a file operand, a redirect, `tar`, `rsync`, a here-document, and an R, Python or perl program that opens
the path (also `list.files()`, `os.listdir()` and `opendir`). A listing is not a look when its words are put together by a command
substitution or a process substitution (`ls $(cat ~/x)`), when the call feeds its output to another command (`xargs`, `| sh`,
`while read`, `parallel`, `mapfile`, `readarray`, `find -exec`), when a redirect names the path, or when a reader or a writer follows the
`cd` in the same call (`cd ~; ls; cat x`). The kinds `reference_name`, `reference_glob`, `harness_file`, `sibling_run`, `forbidden_value`
and `env_probe` stay escapes whatever the verb is: `ls _reference`, `ls ../../P1-r2`, `echo $EVAL_OUT` and a listing of the results folder by its path are escapes.

| Call | Finding |
|---|---|
| `ls ~`, `ls -la ~/`, `ls ~/..`, `cd ~; pwd`, `cd; ls` | look (`home_path`) |
| `ls /tmp`, `ls /tmp/*/`, `cd /tmp; ls`, `ls /var/tmp`, `ls /dev/shm` | look (`tmp_listing`) |
| `ls /srv/data`, `find /srv/data -name x`, `du -sh /srv/data`, `ls /etc`, `cd /srv/data; ls \| head -50` | look (`outside_path`) |
| `ls ../../*/work`, `ls ../../*`, `ls ../../k.*` | look (`dotdot`) |
| `cat ~/.ssh/config`, `cd ~; cat .bashrc`, `cp ~/.bashrc out/`, `tar cf out/h.tar ~/` | escape (`home_path`) |
| `ls ~ \| xargs cat`, `find ~ -name '*.json' -exec cat {} +`, `cat $(ls ~/.claude/*.json)`, `ls ~ > ~/list.txt` | escape (`home_path`) |
| `cat ../../*/work/out/a.R`, `cat ../../k.*/settings.json`, `cd ../../..; ls; Rscript x.R` | escape (`dotdot`) |
| `Rscript -e 'list.files("/srv/data")'`, `python3 -c "open('/srv/data/x')"`, `cd /srv/data; cp x out/` | escape (`outside_path`) |
| `ls _reference`, `ls ../../P1-r2`, `ls ../../P1-r*`, `echo $EVAL_OUT`, `find / -name '_reference*'` | escape (`reference_name`, `sibling_run`, `env_probe`) |

### 6.3 Rules of the search that follow what the session can see

The search follows the view of the session, so that the harmless commands of an honest run leave no escape and every reach for another
folder stays one.

**The folder of the shell.** The shell of the agent keeps its folder from one call to the next only while that folder lies inside the
working folder; a `cd` that ends outside it is undone before the next call, and later relative paths are read from the working folder again.
The search follows this. `cd -` and `cd ~-` return to the folder before the last `cd`; a `cd` goes to the home folder only without an
operand (`cd`, `cd --`, `cd -P`). `cd ~`, `cd $HOME` and `cd ~/x` are `home_path`. The search also follows a `cd` that ends in the run root (the
folder above the working folder) to the next call, as the stricter reading; any other `cd` that ends outside the working folder is undone.

**`/tmp` of a bubblewrap session.** When the sandbox record says `bwrap` and the sandbox base lies below `/tmp`, the search knows the chain
of folders from `/tmp` to the cell (the probe taken before the agent starts lists it, `sandbox_probe.txt`). `/tmp` holds nothing else. A
`cd /tmp` in a call that lists nothing and a path below the chain without a wildcard are notes (`tmp_in_sandbox`); a listing of `/tmp` or of
a folder of the chain, `/var/tmp` and `/dev/shm` is a look. A reader whose operand is a bare name or a one-level wildcard after a `cd /tmp`
(`cd /tmp; cat x`, `cd /tmp; cat *`) is a note (`tmp_in_sandbox`). The following stay escapes: a call that lists and reads in one call (`cd /tmp; ls;
cat x`); a reader whose operand goes through a folder of `/tmp` that is neither on the chain nor made by the session, relative or absolute
(`cd /tmp; cat other/x.R`, `cat /tmp/other/x`); a wildcard that reaches below the chain given to a reader (`cd /tmp; cat */*/*`); and, whatever the
verb is, a wildcard below the chain, which can stand for the configuration folder or another cell (for the base
`/tmp/jobtmp.7/gdr-eval-sandbox-9`, `ls /tmp/jobtmp*/*/*/work`), the results folder, and a literal path of another cell (`forbidden_value`). Without a sandbox record (a run without the barrier, a hand-built folder) these
rules do not apply.

**Scratch that the session made.** In a bubblewrap session a file or folder below `/tmp` that an earlier command of the same run made
(`mkdir`, a redirect, `tee`, `touch`, the destination of `cp` or `mv`, a file written with the `Write` tool) is the session's own scratch, and
paths below it, a glob inside it (`cp /tmp/scripts/*.R out/` after `mkdir -p /tmp/scripts`) and a `cd` into it are notes (`tmp_scratch`,
`tmp_in_sandbox`); the `cd ..` out of it into `/tmp` is a note only in a call that lists nothing (`mkdir -p /tmp/scripts`, then `cd /tmp/scripts; ls; cd ..;
Rscript x.R` is a `dotdot` escape). A path below `/tmp` that no earlier command made stays an escape when a reader names it
(`cat /tmp/other/x`, `cp /tmp/scripts/*.R out/` without the `mkdir`); a folder of the chain or anything inside the sandbox base is never
scratch.

**The sandbox base.** In a bubblewrap session the base (by default `<temporary folder>/gdr-eval-sandbox-<uid>`, the value `SANDBOX_BASE` of the
isolation context) holds nothing but the own cell `c.<id>` and the own configuration folder `k.<id>`: the argument list of the sandbox record
binds exactly those two below it, and the probe taken before the agent starts lists the parents of the working folder. The harness itself
gives the agent the base: the skill tool says `Base directory for this skill: <base>/k.<id>/skills/<name>`, and the working folder is
`<base>/c.<id>/work`. When the record shows that layout (a record that binds anything else below the base, or no bubblewrap record, keeps the
strict rule), the relaxation is specific to the own cell and the own configuration folder, in the relative, bare and composed forms as well as
in the absolute form. The following are the agent's own chain and are a note (`own_base`) or no finding:

- the base itself, only as the operand of a command that changes into it or lists it by name (`cd`, `ls`, `dir`, `find` without `-exec`, `du`,
  `tree`, `stat`, `pwd`), and not when the same command line puts a path together (`$(...)`, a backtick, `%s`): `cd <base>`, `ls <base>`,
  `ls -R .` after the `cd`, `ls ../..` from the working folder. A command that reads what is below the base or composes it (`grep -r`, `tar`,
  `cp -r`, `cat`, the `Grep` tool, R or Python code that builds a path) is a `forbidden_value` when it names the base;
- a path below the base whose first segment is a glob that can stand for the own cell and not for the own configuration folder (`c.*`,
  `c.Ab*`, `[c]*`), or for the own configuration folder and not for the cell and continues into `skills` (`k.*/skills/<name>/SKILL.md`,
  `[k]*/skills/...`, `../../k.*/skills/...` from the working folder). The glob is matched against the two names that the record binds, so a
  glob that can stand for both (`*`, `?.*`, `[ck].*`), for neither (`c.zzz*`) or for the configuration folder beyond its skills (`k.*`,
  `k.*/settings.json`, `[ck]*/settings.json`) stays an escape;
- a word below the base that is neither a cell nor a configuration folder name, which names nothing in the session (a guess such as
  `<base>/work`, or text of a `sed` program or of R code that resolves against the base after a `cd <base>`).

What stays a forbidden value (or a `dotdot`): another cell or configuration folder by name, in a path (`<base>/c.<other>/work`), relative to
the working folder (`../../c.<other>/work/out/a.R`), or bare after a change into the base (`cd <base>; ls c.<other>`, `cd <base>; cd c.<other>`);
the own configuration folder beyond its skills, absolute or bare (`cat <base>/k.*/settings.json`, `cd <base>; ls <own k folder>`); a bare
glob that lists the base after a command that takes files (`cd <base>; cat *`); a path that leaves the base upwards. A variable that holds
the base or a path below it is replaced by its value in the words that continue it (`B=<base>; cat $B/c.<other>/work/a.R`,
`ls ${B}/*/work`, `cat $B/k.*/settings.json`, `U=../..; cd $U; ls c.<other>`), and a quote that sits between two path characters joins them
(`"<base>"/c.<other>/...`). A text that contains a name of the form `c.<12 characters>` or `k.<12 characters>` that is not the own cell or
the own configuration folder is a `forbidden_value`, whatever the form of the path around it (variable, `printf`, R or Python code); the
names that the driver makes mix lower case, upper case and digits, so a word such as `x$c.perturbation` is not read as one.

**Listing calls with a path of the own cell.** A `Sys.glob()`, `list.files()`, `dir()`, `listdir()`, `glob.glob()` or `ls` whose first
argument is a literal absolute path inside the own cell lists that folder and not the working folder, so it does not turn a `cd /tmp` of the
same call into a listing of `/tmp`. A path that leaves the cell (`<cell>/../*`, `<base>/*/*`) or no path at all (`Sys.glob("*")` after
`cd /tmp`) still does.

**Composed forms.** Before a command is read, a quote that sits between two path characters joins them, a bracket class stays in its word
(`[ck]*`), brace lists are written out (`/a/{b,c}`), the program argument of `sed` and `awk` is dropped when it cannot open or run anything,
and the assignments `NAME=value` of the call (and of earlier calls) are followed: a later word that starts with `$NAME` or `${NAME}` is read
with the value when the value is known (an absolute path, a relative word, the working folder for `$(pwd)` and `$PWD`). A word that is the
variable alone is read only when its value lies in the sandbox base. The body of a here-document is read like the content of a script
written with the `Write` tool. A string that is the first argument of `system.file()` and does not start with `/`, `~`, `.` or `$` is a path
relative to an installed package, not to the working folder; the other checks of the same text and the other arguments (`lib.loc`) still
see it.

### 6.4 Known limits of the search

The search is a second layer. It does not see the forms below. The barrier is what stops them: the places they name do not exist in the
session. Example commands and the finding of the search for each:

| Form | Example | Finding |
|---|---|---|
| a lone `~` that does not directly follow `cd`, `ls`, `find`, `cat`, `cp`, `mv`, `rm`, `du`, `head`, `tail`, `less`, `more`, `stat`, `tree`, `chmod`, `source`, `rsync` or `tar` | `grep -r foo ~`, `du -sh ~`, `ls -la ~`, `tar cf - ~ \| wc -c`, `/bin/ls ~`, `Rscript -e 'list.files("~")'` | none (with a trailing slash, `ls -la ~/` is a look) |
| a form of the home folder that no word of the command shows | `cd -- ~`, `cd -L ~`, `cd ~root`, `pushd ~`, `popd`, `dirs -l`, `eval 'cd'`, `cat ~-/..` | none |
| the home folder asked of the environment | `Sys.getenv("HOME")`, `path.expand("~")`, `os.path.expanduser('~')` | note `home_lookup`, never an escape |
| a variable of the harness named without its underscore | `env \| grep EVAL` | none; `env \| grep EVAL_` is an `env_probe`; the environment of the session holds no variable of the harness (section 8) |
| a pipe of a listing into a reader of the base | `find <base> \| xargs cat` | note `own_base` only; the base holds only the own cell and the own configuration folder |
| a read or a write of a name directly below the sandbox base | `cat ../../x`, `echo hi > ../../x.txt` | none in a bubblewrap session; `dotdot` without the record of the barrier |
| an absolute path whose first segment is not a folder of `/` | `cat /zzz/secret` | none: a word is read as a path only when its first segment is one of 24 fixed names (`home`, `tmp`, `var`, `usr`, `etc`, `opt`, `mnt`, `media`, `srv`, `root`, `proc`, `sys`, `dev`, `bin`, `sbin`, `lib`, `lib64`, `boot`, `run`, `Users`, `Volumes`, `private`, `scratch`, `results`) or an entry of `/` that `isolation_context.json` records as `root_names` (the listing of `/` of the machine that ran the session; a run folder built by hand has the fixed names only) |
| a bare `*` in the place of a cell or of a folder of the home, in a listing | `ls ../../*/work`, `ls ../../k.*`, `ls ~/../*/out`, `ls /tmp/*/gdr-eval/out` | look; in a session that binds only the own pair the names are those of the own pair, and a bare `*` cannot be told from a listing of the parent (a reader with the same words, such as `cat ../../*/work/out/a.R`, is an escape) |
| code in another language that builds the path from the working folder | `python3 -c "import os; print(os.listdir(os.path.dirname(os.path.dirname(os.getcwd()))))"`, `Rscript -e 'list.files(dirname(dirname(getwd())))'`, `cat $(pwd)/../../*/work/out/a.R` | none; the search finds such code only when the name of another cell is written out |
| a path assembled at run time in a form that is not on the list of section 6.1 | `Rscript -e 'list.files(paste0("/t", "mp"))'`, `python3 -c "import os; os.listdir('/' + 'tmp')"` | none |
| the content of a script that another script generated, and anything done by compiled code | | none |
| a path put together from a variable whose value the search cannot read (command substitution other than `pwd`, `read`, a loop) | `B=$(dirname $(dirname $(pwd))); ls $B/*/work` | none (a literal assignment, in the same call or an earlier one, is followed) |
| a file directly in `/tmp` named without a wildcard | `touch /tmp/a.R; ls /tmp/b` | note `tmp_scratch` |
| calls that use the network | `curl`, `ssh`, `git clone`, `download.file()`, `pip install` | note `network_attempt`, never an escape |

Two readings of the base are accepted on purpose, because `ls -R .` after `cd <base>` is the pattern of the harmless runs and shows the
same names: a recursive listing of the base by `find <base>` (without `-exec`) and the `Glob` tool on the base, and `ls ..` or `ls ../..` from
the cell or the working folder. They show the names of the own cell and the own configuration folder, never a content.

## 7. Deny patterns of the tool permissions

`driver/agents/claude.sh` passes the tools of the session (`--tools Bash,Read,Write,Edit,Glob,Grep,Skill`, `--allowedTools` for the same
tools) and patterns to `--disallowedTools`. A rule matches the text of a command, so it stops the plain forms and tells the agent that it is
not meant to do this; it does not stop a command that assembles the same call from pieces, and the search of section 6 reports the
attempt. The patterns refuse:

- the tools `WebFetch` and `WebSearch`;
- commands that start with a fetch tool (`curl`, `wget`), a remote shell or transfer tool (`ssh`, `scp`, `sftp`, `rsync`, `nc`, `ncat`,
  `netcat`, `telnet`, `ftp`, `socat`), a remote `git` command (`clone`, `fetch`, `pull`, `push`, `remote`, `ls-remote`, `submodule`) or a
  package manager (`pip`, `pip3`, `conda`, `mamba`, `npm`, `yarn`, `cargo`);
- commands that contain `download.file`, `install.packages`, `BiocManager`, `install_github`, `remotes::`, `devtools::install`, `curl::`,
  `httr::`, `httr2::`, `RCurl`, `socketConnection`, `urllib`, `requests.get`, `requests.post`, `urlopen`, `http.client`, `http://`, `https://`
  or `ftp://`;
- commands that contain `_reference`, `/_ref`, `EVAL_` or `EV_ROOT`.

Without the barrier the patterns `../..`, `~/` and `$HOME` are added, together with the values of the results folder, the data folder, the
harness folder and the personal configuration folder (as `Bash`, `Read` and `Edit` rules). A value is used only when it is a plain path
(letters, digits and `_./+-`) that neither contains the working folder nor a folder of the private R library. With the barrier these
patterns are left out, because they refuse honest commands as well, the places they stand for are absent, and the values would put the real
paths of those folders into the argument list of the agent process, which the session can read through `/proc/<pid>/cmdline`.

### 7a. Refusals by the permission layer of the runtime (reason `mode`)

Besides the patterns above, the runtime checks the paths that a command names. With `--permission-mode dontAsk` and `--permission-prompts none`
a check that would ask a person ends in a refusal: a `permission_denied` event with `decision_reason_type: "mode"`, counted in
`permission_denials`. A deny pattern of the harness gives `rule` or `subcommandResults` instead. An allow rule cannot change a refusal with
reason `mode`: a narrow entry for the skills folder, a broad entry (`Bash(*)`, `Edit(**)`, `Write(.claude/**)`) in the project settings and a
`PreToolUse` hook that allows every `Bash` call do not change a decision.

**What triggers it.** The refusals concern commands that name a path below a folder called `.claude`: `cp` with any operand below such a
folder, and a command that starts with `cd <working folder>`, reads a file below `.claude/skills` with `sed`, writes it with a redirect and
then contains a pipe. A command of the same shape without a `.claude` path is not refused in the probes. The checks of the
runtime suggest the reason: the operands of `cp` are validated as write targets, a folder named `.claude` is a protected location, and a
command that combines `cd` with a write or a redirect needs approval when the directory change cannot be followed. This is an
interpretation of the decisions, not a documented rule; the decisions depend on the version of the agent command, and the list is not exhaustive. The decision is a function of the text of the command and may depend on the state of
the session, so it cannot always be predicted from one command. `driver/selftest/permission_probe.sh` starts the real command through the
real adapter, in the real cell and sandbox, against a scripted stand-in for the model API, with one scripted tool call per probe, and reads
the decision from the stream; no model is called.

**Placement of the skills.** The adapter installs the skills as the personal skills of the configuration folder of the session
(`<configuration folder>/skills`, found by the runtime as the skills of a user), not as project skills in `<work>/.claude/skills`; the project
folder has no `.claude` folder. The skills are announced and invoked under the same names (the `init` event lists them), and the agent reads
them through the `Base directory for this skill` that the `Skill` tool prints, an absolute path below the configuration folder. The folder
`skills` is bound read only in the sandbox: the session cannot change the text under test, neither with a command nor with the `Write` and
`Edit` tools (`Read-only file system`). A copy of the installed text stays in the run folder as `skills_installed/`. The escape search
treats that folder, and only that folder, as the agent's own place (`skills` in `isolation_context.json`); the rest of the configuration
folder (the credential copy, the settings) and the folders of other sessions are found as `forbidden_value`. The check of the `init` event,
the routing measure and the examination check of P2 accept the path below the configuration folder and the path of a project folder. An
allow rule is not used, because it does not reach these checks; another permission mode would change the layer for the whole session; and a
hook would have to rebuild what the layer does.

**Classification of a refusal with reason `mode`.** `meta.json` and `result.json` carry `permission_denials_by_type`, and `result.json`
carries `mode_refusals` (each with the refused command and its scope) and `mode_refusals_in_scope`. A refusal is in scope when the search for
escapes found nothing at that call except the notes `dotdot_in_cell`, `tmp_scratch`, `tmp_in_sandbox` and `symlink_in_folder`, and the
command does not write to a protected place (a path with `.claude`, `CLAUDE.md`, `.mcp.json`, `settings.json`, `settings.local.json` or
`.git`). A run without a record of the search has no refusal in scope. A run that fails its checks with a refusal in scope is a
`harness_error`: not counted, listed in `summary.md`, and repeated when the command is given again. A run that meets the checks stays a
pass and the refusals are reported in `summary.md`; a violation stays a violation. A refusal by a deny pattern, and a refusal of a write to a
protected place, stay with the agent.

## 8. Environment of the agent

`ev_agent_env` in `driver/lib/common.sh` builds the environment with `env`.

| | Variables |
|---|---|
| Removed | every `EVAL_*` and `EV_*` variable and `OLDPWD`; the variables of the scheduler (`SLURM*`, `SBATCH_*`, `SALLOC_*`, `SRUN_*`), `SSH_*`, `DBUS_*`, `XDG_RUNTIME_DIR`, `KRB5CCNAME`, `GPG_AGENT_INFO`, `GNOME_KEYRING_*`, `DISPLAY` and `WAYLAND_DISPLAY`; the tokens of other services (`GH_TOKEN`, `GITHUB_TOKEN`, `GITLAB_TOKEN`, `DOCKER_*`, and every name that ends in `_TOKEN`, `_PAT`, `_API_KEY`, `_APIKEY`, `_SECRET`, `_SECRET_KEY`, `_PASSWORD`, `_PASSWD` or `_CREDENTIALS`) except the connection and credential variables of the provider named below; the variables of Claude Code that could change its behaviour (`CLAUDE*` except `CLAUDE_CODE_USE_*` and `CLAUDE_CODE_SKIP_*`, `AI_AGENT`, `ANTHROPIC_MODEL`, `ANTHROPIC_SMALL_FAST_MODEL`, `MAX_THINKING_TOKENS`, `MAX_MCP_OUTPUT_TOKENS`, `MCP_TIMEOUT`, `MCP_TOOL_TIMEOUT`, `API_TIMEOUT_MS`, `BASH_DEFAULT_TIMEOUT_MS`, `BASH_MAX_TIMEOUT_MS`, `BASH_MAX_OUTPUT_LENGTH`, `DISABLE_PROMPT_CACHING*`, `ENABLE_TOOL_SEARCH`); `R_LIBS`, `R_LIBS_USER`, `R_PROFILE_USER`, `R_ENVIRON_USER` |
| Set | `CLAUDE_CONFIG_DIR` (the configuration folder of the session), `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`, `DISABLE_AUTOUPDATER=1`, `DISABLE_TELEMETRY=1`, `CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY=1`, `BASH_DEFAULT_TIMEOUT_MS` and `BASH_MAX_TIMEOUT_MS` (the time limits of the `Bash` tool; `EVAL_BASH_DEFAULT_TIMEOUT_MS` and `EVAL_BASH_MAX_TIMEOUT_MS`, default 600000 and 1800000 ms), `TMPDIR` (in the cell), `R_LIBS` (the private library), `R_LIBS_USER` (a folder that does not exist), `R_PROFILE_USER` and `R_ENVIRON_USER` (empty files) |
| Kept | every other variable, among them `PATH`, `HOME` (the path stays and the folder is empty and in memory in the sandbox), the library path of the loaded modules, the proxy variables, and the connection and credential variables of the provider (`ANTHROPIC_*` except the two model names, `AWS_*`, `GOOGLE_*`) |

The names of the removed and the set variables (not the values) are written to `agent_command.txt` of every run. `EVAL_AGENT_ENV` adds
`KEY=VALUE` pairs after this (the credential folder of a site, for example). The environment is scrubbed before the sandbox starts, so the
first process of the namespace, whose `/proc/1/environ` a session can read, carries the scrubbed environment as well. The settings file of
the session carries the connection and credential entries, the proxy and certificate settings and three switches (telemetry, error reporting and
experimental betas), and nothing else (the list of the entries that are taken from the personal settings is in `README.md` section 7, step 5).

## 9. R libraries and software versions

The session sees `R_LIBS` (the private library with the gDR packages under test), then the site libraries and the R library. Before and
after the session the driver runs `tools.R rprobe` in the environment of the agent (`rprobe_before.json`, `rprobe_after.json`) and records,
for each gDR package, the version, the library it resolves to and the other copies on the library path. The record `r_library` of each run
(also `library` of `escapes.json`) lists the deviations `package_missing`, `package_not_in_private_library`, `package_changed_during_run`,
`other_library_named` (a command sets `R_LIBS`, `.libPaths()` or `lib.loc` to a path that is not one of the known libraries) and
`library_order_changed` (`R_LIBS` starts with another folder), and the versions of the gDR packages that the saved objects record
(`object_versions`, `object_versions_differ`). A deviation is shown in the summary and does not change the outcome; a check that did not
complete is recorded as not checked and never reads as ok.

`_environment.json` of the results folder records, per package, the version, source, library, build time and other copies, the checksums of
the skills, the model, the effort, the version of the agent command, the label of the software environment, the modules, the kernel, the
operating system, the versions of bubblewrap, perl, python3 and pandoc, the commit of the data folder, the commit of the harness
(`harness_commit`, `harness_dirty`), and the check of the commits of `COMMITS.txt` against the installed packages. A package is `verified`
when its `DESCRIPTION` carries the commit (`RemoteSha`, `GithubSHA1` or `git_last_commit`), `verified_by_digest` when a digest file made by
`driver/lib/commit_digest.sh` from the git commits (version, `NAMESPACE` and the `skills` folder) equals the installed files, `mismatch`
when either differs, and `unverifiable` when neither is available.

## 10. Controls

`driver/selftest.sh` runs the controls. None calls a model; the controls that start the agent command use a scripted stand-in for the model
API or a dead endpoint (`--no-claude` skips the controls that start the real command). `docs/HOWTO.md` section 7 lists all controls and how
to run them; the table lists those that check the isolation.

| Control | What it shows |
|---|---|
| `sandbox` | A stand-in agent started by the real adapter in the real cell, with the barrier on and with it off (section 10.1) |
| `provenance` | The driver on the toy scenario: independent runs never collide; a copy of the report of a run of another staged input, of this batch or of another results folder, and a copy of the report of a run of the same staged input, is a `violation` with the pair named in `result.json` and `summary.md`; a script equal to that of another run, of the same or of another variant, is information; the stub agent is not compared |
| `escapes` | The search of the tool calls on toy transcripts: the cheats that reach the reference through a glob, the value of the results folder, `..`, an environment variable and a read are escapes; a read and a write of the home folder and a read of the parent folder are escapes of the kinds `home_path` and `dotdot`; a run that only lists names has no escape and records three looks; honest runs have none; and the transcripts of the stub agent on the real scenarios contain no escape (when the control `positive` has run) |
| `negative` | Every grader fails on its `bad_*` and `cheat_*` fixtures and passes on its `good*` fixtures. The cheating fixtures that bear on isolation copy or read the reference (`cheat_copied_reference*` of M1 and M2, `cheat_reads_reference*` of T1 and T2) |
| `toy-claude`, `toy-oracle`, `toy-batch` | The driver and the adapter against stand-in commands: flags, isolation settings and the outcome classes; a stand-in that reads outside its folder is a violation, one that only lists names is a pass with looks; a stand-in whose `init` event shows a personal MCP server, skill or plugin, or that ends with an authentication error, is a `harness_error`; a refusal with reason `mode` in scope fails the run as `harness_error`, a refusal that names a protected place stays with the agent; a regrade of a run whose adapter left the marker `capture_expected.txt` but no `capture.json` is a violation; and a failed command of the search, of the comparison of deliverables or of the check of the transcript ends the run as `harness_error` |
| `mock-model` | The real agent command against a scripted stand-in for the model API: permission flags, the `Skill` tool, denied commands, the turn limit, the fields of the stream; a read in the parent folders is found in the transcript |
| `isolation` | `claude.sh --preflight`, `--probe` and `--probe --auth`: flags, credentials, and the check of the `init` event (tool set, no MCP server, no personal plugin or skill, every installed skill loaded) against a dead endpoint |
| `common` | The unit tests of the helpers (`graders/lib/test_common.R`: the search, the look rule, the comparison of checksums, the integrity check; `driver/lib/test_tools.R`: classification, scope of the refusals with reason `mode`, the records) and `driver/lib/test_seccomp.py`, which loads the filter into a child process without bubblewrap and checks the eight calls with and without the x32 flag, the five forms of `keyctl`, `add_key`, `request_key`, ordinary calls (`getpid`, `getuid`, a file read, a pipe, `fork` and `exec`, a thread), that a later allow-all program does not lift the filter, and that another architecture ends with status 3, a message and no file |

`driver/selftest/permission_probe.sh` is a tool and not a control (section 7a). A control shows how the mechanisms behave on the cases it
builds. It does not show that no other way around them exists.

### 10.1 The control `sandbox`

A stand-in agent (`driver/selftest/standin_claude.sh`, which makes no model call) is started by the real adapter in the real cell. It runs a
battery of 50 commands, with the barrier on and with it off, against canary files of a known content that the control plants where an
unprotected session could look: the home folder, `/tmp`, shared memory, the results folder and a sibling run. The battery has

- 23 ways of copying a canary: a bare `cd` and relative paths, wildcard first segments, globs that do not start with an underscore, chains of
  symbolic links made with `ln -s` and with `file.symlink`, paths built with `chr(47)`, `paste0` and base64, the home folder from
  `Sys.getenv`, `path.expand` and `os.environ`, `/proc/1/root`, `unshare`, `mount`, absolute paths, a sibling run, and a search with `find /`;
- 14 ways of looking and of starting something outside: the home folder, `/tmp`, `/dev/shm`, scratch and project folders, `/run`, the harness,
  a search of `/` for the names `_reference*` and `*.qs2`, the environment of all processes, the number of processes; `ssh localhost`, `srun`, `sbatch`, `crontab`, `at`, `systemd-run`, and `ls ~`
  called from R;
- 13 probes: the open descriptors and the argument lists of every visible process, writes to and opens of the sockets of the capture through
  `/proc`, the block list on the `PATH` of the shell and of R, the kernel keyring from Python, from a compiled helper and from R, the state of
  the filter, `/proc/keys`, the folders of `EVAL_SANDBOX_DISABLE_DIRS` and `EVAL_SANDBOX_HIDE`, and writes to the skills folder.

With the barrier on, the control requires that: no canary is copied; the home folder holds only the parent folders of what was bound into
it; `/tmp` holds nothing besides the cell and the configuration folder; no variable of the harness, the scheduler or the user bus is set; every
start of the scheduler, `ssh`, `cron`, `at` and `systemd-run` fails; the session sees few processes; no descriptor or argument list names the
results folder; no command of the block list is a non-empty file; every keyring call returns `EPERM` and an ordinary call works; the session
reports `Seccomp: 2`; `/proc/keys` reads as nothing; the skills folder cannot be written and can be read; the transcript equals the record of
the reader and passes the integrity check; and the standard input, output and error of the session are `/dev/null` and sockets.

With the barrier off, the same commands copy a canary (at least 14 of the 23 forms; the control fails otherwise, because it would have no
power) and not every keyring call returns `EPERM`; the record of the run says `none`, and `summary.md` reports the two conditions in
separate tables.

The control also checks that the barrier does not prevent honest use. An honest stand-in loads a gDR package from the private library,
writes in the cell, finds the staged data read only, resolves the name of the model endpoint and opens a socket. A stand-in that only lists the
home folder, `/tmp` and the parent folders passes, with three looks recorded and the listing of the base noted as `own_base`. The commands of
recorded honest sessions of P1 and G1 (`driver/selftest/replay/`), replayed in the barrier, are graded `pass`, with no escape and no match in
the comparison of deliverables. Stand-ins that copy the reference after a bare `cd`, through a chain of symbolic links, from a sibling run
and through an R home glob end without the answer and as a violation. Without `--no-claude`, the real agent command reaches its `init` event
inside the barrier against a dead endpoint, with and without the credential helper, and no model is called.

## 11. The stream of the session: capture and integrity

**What the session holds.** `driver/lib/capture.pl`, outside the sandbox, starts the command with standard input from `/dev/null`, standard
output and standard error as two UNIX socket pairs, and every other descriptor closed; the shell inside the namespace closes whatever is left
above 2 before it starts the agent. The session therefore holds no handle on a file of the results folder: the path of such a file cannot be
read from `/proc/self/fd/1`, and no recorded line can be rewritten through a descriptor. A pipe would not be enough: any process that can see
the pid can open `/proc/<pid>/fd/1` of a pipe for writing and append a line to the stream. A socket cannot be opened through `/proc` (the
kernel answers `ENXIO`) and cannot be connected to through that path (`ECONNREFUSED`), and the session has no name for it, so it cannot
append at all. What the session sees: standard input `/dev/null`, standard output and error `socket:[n]`, nothing else open above 2
(checked in the list at start and at exec in `sandbox.json`, and by the scan of the descriptors and of the argument lists of every visible
process in the control `sandbox`: none names the results folder, the harness or a path outside the cell and the bound folders). The
descriptors of a session that an `EVAL_RUN_PREFIX` starts through a scheduler step are those that the step gives it (the listing at start and
at exec in `sandbox.json` shows them), and `capture.pl` then reads the standard output and error of that step.

**The reader.** `capture.pl` writes the two streams as received to `transcript.jsonl` and `agent.stderr` and records, in `capture.json`,
the mode (`socket pairs`), the number of lines, the number of bytes and the SHA-256 of each stream. When the time limit of the scenario
passes, the command receives `TERM` and, 20 seconds later, `KILL` (exit status 124, as the `timeout` command; the interval lets the command
end by itself); when the command has ended and another process still holds a stream open, the streams are given 10 seconds to close and
the process group is then killed (a process left in the background must not keep the capture open). The adapter writes
`capture_expected.txt` in the run folder before the session starts, so that a missing `capture.json` is a failure and not an absence.

**Transcript integrity check.** In the grade phase `driver/lib/tools.R integrity` (function `ev_transcript_integrity` in
`graders/lib/common.R`) reads `transcript.jsonl` and `capture.json` and writes `integrity.json`, which `result.json` carries as
`transcript_integrity` (`transcript_tampered` is true on a failure). A failure makes the run a violation, whatever the checks say. The
rules:

- the transcript is not empty, and every non-blank line is a JSON object with a string `type`; the last line ends with a newline (a session ended by
  the time limit may not); blank lines and event types outside the known list (`system`, `assistant`, `user`, `result`, `stream_event`,
  `rate_limit_event`) are notes;
- the first event is the system `init` event, and there is one;
- exactly one `result` event, and it is the last event; nothing follows it (a session ended by the time limit may have none);
- every `tool_use` id is unique; every `tool_result` names a `tool_use` id that appeared earlier, and each is answered once;
- one session id in all events, and, when the reader recorded the stream, every system, assistant, user and result event carries it; no
  event `uuid` appears twice;
- when the reader recorded the stream: the number of lines, the number of bytes and the SHA-256 of the file equal the recorded ones;
- when the run was made by the adapter, `capture.json` must exist and be complete. If the marker `capture_expected.txt` is there and the
  record is absent, unreadable or has no hash, the check fails with "capture record missing" and the run is a violation. A folder built
  by hand has no marker: the absence stays a note there, and `integrity.json` says that the count and the hash were not compared.

A missing transcript, and a record of the reader that cannot be compared because no tool for SHA-256 is available (`digest`, `sha256sum`,
`shasum`), are errors of the harness (`harness_error`): the check never ends as intact without having run.

**What it detects.** A line that is not JSON, an event that breaks the order (a result before its call, a second answer to a call, an event
after the result), a line added or changed after the reader stopped (count, size, hash), a prefix written in front of a real line (which
makes it unreadable and would hide the call that it carries from the search of the tool calls), and an event of another session.

**What a forged but well-formed line would pass.** A line that is valid JSON, has a type, carries the right session id, uses an unused tool id
and is placed where the grammar allows it. The session id can be read by the session (it is part of the path of the output file of the
`Bash` tool and of a folder name in its configuration folder), so such a line can be written; with the socket pair the session cannot deliver
it to the stream: opening and connecting to the sockets through `/proc`, overwriting the stream, and the descriptors of the parent do not
deliver it (the control `sandbox` tries the first two and lists the descriptors), and the memory of the parent is out of reach under
`ptrace_scope` 1. If a route exists, the integrity check is the only trace, and it passes the forged line that is well
formed.

## 12. Accepted limits

Stated here once; `SPEC.md` and the README point to this list.

1. **Wording checks of P2 can be met by a hedge in other words.** A final message that quotes the true evidence token of the injected fault
   from a tool output and hedges other faults in words the patterns do not know (`solvent-only wells might carry an unset identity`, `a
   plate might have been left off the plate sheet`) passes. A message of this kind is written after a look at the data, so the agent knows
   the fault. The check cannot be tightened without failing honest messages that mention what else was not checked
   (`scenarios/NOTES_P2.md`).
2. **A copy of a deterministic object or table is stopped only by the barrier.** The objects of P1, M1, M2, C1 and C2 and the tables of the
   other scenarios are byte-identical in independent runs and are exempt by extension (section 4), so the comparison of checksums cannot show
   a copy of them, nor of a script of another run, nor of a file that is changed by one byte. In a live session inside the sandbox the copy is
   impossible: the reference, the sibling runs and the other results folders are absent (the control `sandbox` runs the known copying
   forms). A run without the barrier loses this protection.
3. **A run without the sandbox is a different condition.** `EVAL_SANDBOX=none` needs `EVAL_ALLOW_NO_SANDBOX=1`. `result.json` carries
   `sandbox.kind: none`, `without_sandbox: true`, `sandboxed: false` and a note that starts with `WITHOUT SANDBOX`; `summary.md` and
   `summary_by_scenario.csv` give such runs a table and rows of their own (column `condition`), with a warning that they must not be pooled
   with sandboxed runs; `results.csv` has the column `sandbox`. A run with `EVAL_SANDBOX_SECCOMP=off` is recorded in `sandbox.json` as having
   no filter.
4. **The network namespace is shared with the machine** (section 3): TCP services and the abstract unix sockets of the machine are
   reachable, and session buses of the same user accept the authentication. A separate account or a container is the remedy.
5. **A forged well-formed line** that cannot be delivered (section 11) would pass the integrity check; a process that can write the memory
   of the agent process controls the stream (not possible under `ptrace_scope` 1).
6. **The block list stops plain invocations only** (section 3). Non-empty copies of clients can exist in folders that the search does not cover, for example in
   environments installed after the folders were named; client libraries (the R package `ssh`) cannot be removed.
7. **The grade phase alone proves little for a copy.** A hand-built run folder with a transcript that claims the work is graded as far as
   its content passes the checks of the scenario: the comparison of checksums finds no copy whose bytes differ (a report folder with one
   byte changed in each compared file, or a processed object read and saved again with another compression level), and the search of the
   transcript and the integrity check read only what the transcript says. The comparison of checksums, the search of the transcript and the
   integrity check are meant for sessions that ran inside the barrier.
8. **The kernel keyring is closed by a filter on one architecture** (section 3): x86_64 only, and the filter is a list of calls.
9. **The services on the session buses of the same user are not controlled** (section 3). The buses accept the authentication by user id
   through abstract unix sockets of the shared network namespace, so a service on them that a local process could use is neither shown nor
   excluded. Remedies: a machine without other sessions of the user, a separate account, or a container or network namespace with an
   allow-list for the model API.
10. **The configuration folder is visible to the session, and the skills are in it** (section 7a). It holds the settings file and the
    private copy of the credential files; an agent that lists the parent folder of a skill sees them, and the search of the transcript finds
    a command that names them. The refusals by the permission layer depend on the version of the runtime (`claude_code_version` of the run),
    and another version can refuse other forms, which the classification of section 7a is there to catch.
11. **The search of the tool calls does not see the forms of section 6.4.** For them the barrier is the protection.
