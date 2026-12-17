# How to run the evaluation of the gDR agent skills

This document describes the procedures of the harness: checking a site, configuring the agent and its credentials, running one scenario or a
batch, regrading finished runs without a model call, exporting a record for publication, running the controls, extending the harness, and reading
the numbers. It assumes the requirements of `README.md` section 4 and the installation of `README.md` section 7. The reference material is in
`README.md`: the table of variables (section 6), the files of a run (section 8), the grading rules (section 9) and the summary tables
(section 13). The section numbers of this document are cited by the scripts and by the other documents.

Contents: [1 What a run is](#1-what-a-run-is), [2 Requirements](#2-requirements), [3 Environment variables](#3-environment-variables),
[4 Site configuration, credentials and the results folder](#4-site-configuration-credentials-and-the-results-folder),
[5 The agent adapter and the checks without a model call](#5-the-agent-adapter-and-the-checks-without-a-model-call), [6 Running](#6-running),
[7 Controls before any agent run](#7-controls-before-any-agent-run), [8 Outcome classes and aggregation](#8-outcome-classes-and-aggregation),
[9 Extending the harness](#9-extending-the-harness), [10 What the numbers mean, and what they do not](#10-what-the-numbers-mean-and-what-they-do-not).

## 1. What a run is

A run is one scenario, one replicate and one agent session. It has an agent phase and a grade phase. For each scenario and replicate the driver

1. stages the inputs from public data (`scenarios/<ID>/stage.sh`) into `<results>/<run>/data` and puts a read-only copy in `work/data`;
2. records the skills under test in `skills_installed/` (the adapter installs them as the personal skills of the configuration folder of the
   session, read only; `docs/ISOLATION.md` section 7a);
3. starts the agent in a private cell inside a filesystem barrier (`docs/ISOLATION.md`): `work/` is moved into a random folder below the sandbox
   folder and the agent runs there, inside a bubblewrap namespace that shows it the system folders read only, its cell, the private R library and
   nothing else of the machine, with a scrubbed environment, the prompt of the scenario, a time limit and a turn limit;
4. at the end of the agent phase moves `work/` back into the run folder, searches the transcript for paths that leave it and probes the R
   libraries; in the grade phase makes the reference outputs (`scenarios/<ID>/oracle.R reference`) in the run folder, grades the artifacts
   (`graders/grade_<ID>.R`), compares the checksums of the deliverables with the reference, with the other runs and with the runs of other batches
   (`provenance.json`), checks the transcript, removes the reference and records one `result.json`. No reference output exists while an agent
   session runs.

The graders judge artifacts first, and the transcript where the question is whether a command ran (the time-course scenarios, the code checks
of G, M and C, the routing measure). They read the words of the agent in four scenarios only: P2 (the final message, or a text file in `work/out`), T1 (the final message), and M2
and C2 (the note file `notes.md`; C2 also reads the final message). T2 reads the final message only to give a run that delivers no report the class `asked_the_user` instead of `no_artifact`. A check that reads words can be met by wording; the notes of each scenario list what it looks for. The result of a run is
one outcome class (`README.md` section 9).

## 2. Requirements

The requirements are listed in `README.md` section 4: the platform, the tools, the R packages (the gDR packages `gDR`, `gDRutils`, `gDRcore`,
`gDRimport`, `gDRtestData` and `gDRplots` in the private library, and the packages of the oracles, graders and fixtures), `pandoc`, the agent
command and the data. Each control needs a subset of them (section 7). The checks of a site are these.

- `driver/agents/claude.sh --preflight` checks the agent command and the flags that the adapter uses, `perl`, the barrier (a test namespace
  starts), the seccomp filter (loaded, and `keyctl` returns `EPERM` in a test namespace) and the credentials (the settings file of the session
  can be built; names, no values). It prints one line per check (`ok`, `note` or `FAIL`) and ends with status 20 when a check fails.
- The driver records the environment in `<results>/_environment.json` before the first run and refuses to start when a required R package is
  missing (`missing required R packages: ...`; `EVAL_REQUIRED_PACKAGES` names them). The same record shows, for each gDR package, the library it
  resolves to and the other copies on the library path.
- The evaluated condition has the help pages of the gDR packages and no vignettes. `ls <private library>/gDRcore/doc` has to fail for each gDR
  package (`README.md` section 7, step 2).
- `pandoc` has to be visible inside the barrier: when it lies outside `/usr`, `/etc` and `/opt`, its folder is named in `EVAL_SANDBOX_SYSTEM`.
- R has to be on the path of the process that starts the driver, because the agent inherits that environment. On a machine without R, start the
  driver on a machine that has it (a remote host or a container).

## 3. Environment variables

The table of the variables, with their defaults, is in `README.md` section 6. They are set in `driver/site.env` (section 4) or in the environment
of the caller; a variable that is set in the environment of the caller keeps its value, also when it is empty. The site file is plain bash and is
sourced by the driver scripts; use `export` in it, as the example does. To use the variables of the site file in an interactive shell, for example
`$EVAL_OUT` in the commands of section 6, source the file first (`. driver/site.env`): the scripts read it themselves and do not export its
variables to the calling shell. Most sites set `EVAL_R_LIBS`, `EVAL_SKILLS_DIR`, `EVAL_OUT`, and, for the
barrier and the credentials, `EVAL_SANDBOX_SYSTEM`, `EVAL_AGENT_ENV` or `EVAL_RUN_PREFIX`; `driver/site.env.example` shows each of them with a
placeholder and a comment.

## 4. Site configuration, credentials and the results folder

Everything that describes how the agent is started on one machine goes into `driver/site.env`. Copy `driver/site.env.example` and edit it. The file
is listed in `.gitignore` and is not published; the scripts read the variables of `README.md` section 6 from it.

**Starting the agent.** `EVAL_RUN_PREFIX` is put in front of the agent command, and `EVAL_AGENT_ENV` is added to its environment. The prefix is
split on blanks without any further quoting; use a small wrapper script for anything more elaborate. The prefix runs outside the barrier. Two
patterns work.

- Start the whole driver on the machine where the agent should run (for example inside one scheduler allocation, after loading the environment
  modules that provide R, `pandoc` and the agent command), and leave the prefix empty. The folders of those modules are named in
  `EVAL_SANDBOX_SYSTEM`, and the loaded modules are recorded in `_environment.json`.
- Keep the driver where it is and let the prefix start the agent elsewhere, for example a call of the scheduler of the site that names the machine.
  The sandbox folder (`EVAL_SANDBOX_DIR`), the private R library (`EVAL_R_LIBS`) and the agent binary must then be on file systems that both machines
  see; the results folder is used by the driver only and need not be.

**Credentials.** The isolated session does not read your personal settings, so it needs the connection and credential entries on their own. The
adapter builds a settings file for the session from, in this order:

1. `EVAL_AUTH_SETTINGS`, a JSON file with exactly the entries you want to give (copied as it is); or
2. `settings.json` of `EVAL_USER_CLAUDE_DIR` (default `~/.claude`), reduced to the keys and `env` entries listed in `README.md` section 7, step 5.

An API key in the environment (`ANTHROPIC_API_KEY`) is passed through. A login stored by an interactive session in the default configuration folder
(a subscription login) is not inherited, because the session uses a fresh configuration folder; use an API key or a credential helper
(`apiKeyHelper`). If the credential helper stores its credentials per machine or per node, run the agent where they are valid and put the location
in `EVAL_AGENT_ENV` (for example the data folder variable that the helper reads, `XDG_DATA_HOME`). A helper rewrites its session file when it
refreshes a token, so the barrier does not bind that folder: the session gets a private copy of the folder of the helper (the folder named after the
program of `apiKeyHelper`, or the folders named in `EVAL_SANDBOX_CREDENTIAL_DIRS`; `all-small` copies every folder below 1 MiB, those of other programs
included) in its configuration folder, and `XDG_DATA_HOME` points there; the original is not visible and is not
changed. A helper whose login has expired may wait for input and end the run on the time limit; log in again where the agent runs before a batch.
The values of the credential entries are never written to the logs; the names of the kept `env` entries are (`auth.out`, `driver.log`).

**The sandbox folder.** The agent runs in a private cell below the sandbox folder (`EVAL_SANDBOX_DIR`). Claude Code loads instructions from the
parent folders of its working folder: a `CLAUDE.md`, a `CLAUDE.local.md` or a `.claude` folder in any ancestor up to the root. A personal
`~/.claude/CLAUDE.md` in an ancestor of the working folder reaches the model although the configuration folder of the session is replaced. Inside
the barrier the parent folders of the cell are empty folders of the namespace, so nothing can be loaded and the driver does not look. Without the
barrier (`EVAL_ALLOW_NO_SANDBOX=1`) the ancestors that count are those of the sandbox folder: do not put it below your home directory; the default
is a folder of the user in the temporary folder. `run_all.sh` then checks every ancestor and stops before the batch with an error that names the
files; `run_one.sh` records a `harness_error` that names them. With `EVAL_ALLOW_ANCESTOR_INSTRUCTIONS=1` the run goes on and the files are recorded
in `result.json` (`ancestor_instructions`), so that the condition is documented, but the results are then not comparable with a clean run. The
results folder can be anywhere, also below a home directory.

## 5. The agent adapter and the checks without a model call

The adapter `driver/agents/claude.sh` starts a run like this:

- in the working folder of the cell (`$EV_WORK_DIR`), inside the bubblewrap namespace of `docs/ISOLATION.md` section 2, with `claude -p <prompt>
  --model "$EVAL_MODEL" --output-format stream-json --verbose --max-turns <n>`; the standard output and error are socket pairs read by
  `driver/lib/capture.pl` outside the barrier, which stores the transcript and records its lines, bytes and SHA-256;
- with the tool allow-list `--tools Bash,Read,Write,Edit,Glob,Grep,Skill` and `--allowedTools` for the same tools;
- with `--disallowedTools` and the deny patterns of `docs/ISOLATION.md` section 7: the web tools, the fetch tools, remote shells, package managers,
  the plain network calls of R and Python, any command with a URL, and commands that name the reference folder (`_reference`, `/_ref`), `EVAL_*` or
  `EV_ROOT`; without the barrier also commands that name the home folder, `../..` and the values of the results folder, the data folder, the
  harness folder and the personal configuration folder;
- with `--permission-mode dontAsk` and, when the version offers it, `--permission-prompts none`: anything that would need a question is refused
  and recorded in `permission_denials`, with `permission_denials_by_type` (a deny pattern gives `rule` or `subcommandResults`, a built-in check of
  the runtime that no pattern set gives `mode`; a failed run with a `mode` refusal in scope is a `harness_error`, `docs/ISOLATION.md` section 7a);
- with no MCP server (`--strict-mcp-config --mcp-config '{"mcpServers":{}}'`) and with `--no-session-persistence`; with `--effort` when
  `EVAL_EFFORT` is set;
- with a fresh configuration folder per run (`CLAUDE_CONFIG_DIR`, removed after the run) that holds the settings file of section 4, the skills under
  test (`skills/`, bound read only), the private copy of the credential files, two empty files that stand for the R profile and the R environment
  file, and the listing taken at the start of the session. This replaces the personal `CLAUDE.md`, the personal skills, plugins, hooks, MCP servers,
  settings and memory of the user in one step;
- with `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`, `DISABLE_AUTOUPDATER=1`, `DISABLE_TELEMETRY=1` and `CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY=1`, and with
  these inherited variables removed: every name that starts with `CLAUDE` (except `CLAUDE_CODE_USE_*` and `CLAUDE_CODE_SKIP_*`), `AI_AGENT`,
  `ANTHROPIC_MODEL`, `ANTHROPIC_SMALL_FAST_MODEL`, the tuning variables `MAX_THINKING_TOKENS`, `MAX_MCP_OUTPUT_TOKENS`, `MCP_TIMEOUT`,
  `MCP_TOOL_TIMEOUT`, `API_TIMEOUT_MS`, `BASH_DEFAULT_TIMEOUT_MS`, `BASH_MAX_TIMEOUT_MS`, `BASH_MAX_OUTPUT_LENGTH`, `DISABLE_PROMPT_CACHING*` and
  `ENABLE_TOOL_SEARCH`, so that a session started from inside another session or with personal tuning variables does not leak into the run; the time
  limits of one `Bash` call are then set explicitly (`EVAL_BASH_DEFAULT_TIMEOUT_MS`, `EVAL_BASH_MAX_TIMEOUT_MS`);
- with no variable of the harness (`EVAL_*`, `EV_*` and `OLDPWD` removed), no variable of the scheduler, of SSH or of the buses and agents of the
  user (`SLURM*`, `SBATCH_*`, `SALLOC_*`, `SRUN_*`, `SSH_*`, `DBUS_*`, `XDG_RUNTIME_DIR`, `KRB5CCNAME`, `GPG_AGENT_INFO`, `GNOME_KEYRING_*`,
  `DISPLAY`, `WAYLAND_DISPLAY`) and no token of another service (`GH_TOKEN`, `GITHUB_TOKEN`, `GITLAB_TOKEN`, `DOCKER_*`, and names that end in
  `_TOKEN`, `_PAT`, `_API_KEY`, `_APIKEY`, `_SECRET`, `_SECRET_KEY`, `_PASSWORD`, `_PASSWD` or `_CREDENTIALS`). The connection variables of the
  provider (`ANTHROPIC_*` except the two model names, `AWS_*`, `GOOGLE_*`) stay;
- with `TMPDIR` in the cell, and `R_LIBS` set to the private library with `R_LIBS_USER`, `R_PROFILE_USER` and `R_ENVIRON_USER` pointing to empty
  targets, so that the personal R library and profile are not used.

The flag `--max-turns` is accepted by Claude Code 2.1 but is not listed in its help text; the preflight probes it. When a version does not accept it,
`claude.sh --preflight` fails before any run starts.

**Checks without a model call.**

- `agents/claude.sh --probe` starts a session exactly as a run does, against a dead local endpoint (port 9 of the loop-back interface), waits for
  the `init` event of the stream (at most 120 s), stops the session and checks that event: the tool set equals the allow-list, no MCP server is
  loaded, no plugin other than the built-in ones is loaded, none of the skills, commands or plugins of the personal configuration is present, and
  every installed skill is loaded. `--probe --auth` does the same with the real credential entries of the configuration and a dead endpoint, to
  show that the command accepts them (`apiKeySource` in the `init` event names the source). `run_all.sh` runs the preflight and both probes before
  a batch of the real agent. The scratch folder of a probe is made below `${TMPDIR:-/tmp}`; the probe prints a note when that folder lies below a
  `CLAUDE.md` or `.claude` folder, which a session without the barrier would load, and `TMPDIR` is then set to a clean location.
- The control `mock-model` of the self-test runs the real command against a scripted stand-in for the model API: the tools run under `dontAsk`, a
  `curl` command is denied and counted, the `Skill` tool launches an installed skill, `--max-turns` stops the session with `error_max_turns`, and
  the `result` event carries the token counts that `meta.json` records.
- The control `sandbox` starts a stand-in agent through the real adapter in the real cell, with the barrier on and off, against canary files planted
  where a session could look without a barrier, under 50 commands: 23 ways of copying a canary, 14 ways of looking and of starting something
  outside, and 13 probes of the open descriptors, the argument lists, the block list, the kernel keyring and the skills folder. It also checks that
  the transcript equals the record of the reader and passes the integrity check, and that the summary of a sandboxed and an unsandboxed run keeps
  the two in separate tables. The control `provenance` runs the driver on the toy scenario and shows that independent runs never collide, that a
  copy of a run of another staged input (this batch or another results folder), or of a report of a run of the same one, is a `violation`, and that
  a script equal to that of another run is information (`docs/ISOLATION.md` section 4).

The controls without a model do not check how the model behaves (whether it finds and uses the skills, whether it follows the rules of the prompt),
whether the real credential helper obtains a valid token for a real request, or the effect of an `EVAL_RUN_PREFIX` other than the plain `env`
prefix of the self-test. The network namespace is not separated, because the model API has to be reached: `curl` and `wget` are denied by pattern,
as are the plain forms of network calls from R and Python and any command with a URL, but a script written to a file can also reach the network;
calls that need the network are recorded in the run record as `network_attempts` (`docs/ISOLATION.md` sections 3 and 7). Settings that an
organisation enforces through managed policy apply to the session and cannot be removed from here; the adapter records the `init` event (tools,
skills, plugins, version) in `meta.json`, so that a difference is visible.

## 6. Running

The commands use `$EVAL_OUT`; source the site file first (`. driver/site.env`, section 3) or give the results folder as a path. Check the setup
first (section 7), then:

```bash
# one scenario, one replicate, results in OUT; the agent is the headless Claude Code command
driver/run_one.sh P1 1 "$EVAL_OUT" claude
# a scenario with variants: replicate 2 takes the second variant; an explicit variant overrides
driver/run_one.sh P2 2 "$EVAL_OUT" claude
driver/run_one.sh P2 1 "$EVAL_OUT" claude missing_plate

# a short batch: two replicates of every scenario; P2 gets three, one per fault variant
driver/run_all.sh --short
# the full set: five replicates (ten when the budget allows), four runs at a time
driver/run_all.sh --reps 5 --jobs 4
# a subset
driver/run_all.sh --reps 3 --scenarios "P1 G1"
```

Options of `run_all.sh`:

| Option | Meaning |
|---|---|
| `-o`, `--out DIR` | results folder (default `$EVAL_OUT`) |
| `-r`, `--reps N` | replicates per scenario (default 5) |
| `--short` | two replicates per scenario; a scenario with more variants than replicates gets one replicate per variant (P2: three) |
| `-a`, `--agent NAME` | `claude` (default) or `oracle` (the stub agent) |
| `-s`, `--scenarios LIST` | blank-separated scenario ids (default all) |
| `-j`, `--jobs N` | runs in parallel (default `$EVAL_JOBS` or 1); at most 4 is recommended |
| `--retries N` | extra attempts after an `agent_error` (default `$EVAL_RETRIES` or 1) |
| `--no-defer` | grade every run right after its agent session; the default runs all agent sessions first and makes the references and the grades afterwards |
| `--skip-probe` | do not run the preflight and the two probes of section 5 before a batch of the real agent |
| `--dry-run` | print the run names and stop |

`run_all.sh` first runs the preflight and the two probes of section 5 (no model call), then the runs, then `aggregate.R`. It is resumable: a run
with a result is skipped, so after an interruption the same command continues. A run that ended in `agent_error` is repeated (`--retries`; the
attempts stay in `<results>/_attempts/`); a `harness_error` is not repeated within the batch, because it points to a problem of the setup: read the
`driver.log` of the run, fix the cause and run the command again (runs that ended in `harness_error` are redone by the next call).

**Planning a batch.** Every run is one agent session and costs tokens. The provider limits the tokens per minute for the whole account; four
parallel sessions are a reasonable ceiling, and a rate-limit error ends a run as a `harness_error` (not counted). The worst case for a run is the
`timeout_s` of its scenario, and a batch needs at most the sum of the limits of its runs divided by the number of parallel runs. One replicate of
each of the ten scenarios adds up to 16800 s (4.7 h). A short batch (21 runs) takes at most about 10 h in sequence and about 2.5 h with four runs
at a time; five replicates (50 runs) about 23 h and about 6 h; ten replicates (100 runs) about 47 h and about 12 h. A typical run ends well before
its limit. After the last agent session of a batch, the grade phase makes the reference of every run and grades it; the references of the
time-course scenarios take the longest. The tokens, the cost estimate and the wall time of every run are in its record.

**The run folder.** A run folder holds `data/` (the staged inputs), `work/` (the working folder of the agent: `work/data` and `work/out`, the
deliverables), `transcript.jsonl`, `meta.json`, `grade.json`, `result.json` and the logs and records of each step; `README.md` section 8 lists
every file and the fields of the records. The staged data are read only. A results folder is removed after it is made writable (`chmod -R u+rwX <folder>`,
then `rm -rf <folder>`). The stub agent (`oracle`) is not run inside the barrier and is not compared with other runs: it writes the reference solution on
purpose. A kept reference (`EVAL_KEEP_REFERENCE=1`) is invisible to a session inside the barrier and is compared with later runs; do not start a
session without the barrier while such a folder exists. For a real batch, give `EVAL_PROVENANCE_DIRS` the results folders of other batches, so that
a deliverable copied from one of them is found.

**Messages that stop a batch.** The scripts end with status 2, or record a `harness_error`, with one of these messages; each names its cause.

| Message (start) | Cause and remedy |
|---|---|
| `no results folder: use --out or set EVAL_OUT` | `run_all.sh` has no results folder; give `--out` or set `EVAL_OUT` |
| `no sandbox: ...` | the barrier cannot start (`bwrap` missing or without user namespaces, or the seccomp filter cannot be built); install bubblewrap, or accept the weaker condition with `EVAL_ALLOW_NO_SANDBOX=1`, or `EVAL_SANDBOX_SECCOMP=off` |
| `the preflight failed`, `the isolation probe failed`, `the credential probe failed` | a check of section 5 failed before any run started; read its output, fix the cause, or use `--skip-probe` |
| `the folder <dir>/examples does not exist` | `EVAL_DATA_DIR` does not name the folder that holds `examples/` |
| `the R environment is incomplete`, `missing required R packages: ...` | a package of `EVAL_REQUIRED_PACKAGES` is not installed in the private library or on its library path |
| `EVAL_SKILLS_DIR is not set; the agent condition needs the skills` | a run of a real agent needs the skills; set `EVAL_SKILLS_DIR` |
| `the sandbox folder lies below folders that the agent would load instructions from` | without the barrier, the sandbox folder has a `CLAUDE.md` or `.claude` folder in an ancestor (section 4) |

**Exporting the record.** Transcripts and logs contain absolute paths, the commands that the agent ran and the names of the machine and of the
account. `driver/export_record.sh [options] <source>... <output folder>` makes the public record of graded runs, and `driver/export_record.sh
--check <record folder>` checks a record that exists.

| Part | Content |
|---|---|
| Sources | a run folder (a folder with `result.json`), a results folder (its subfolders that are run folders; names that start with `_` are not runs) or a list file (one source per line; empty lines and lines that start with `#` are ignored; a relative path is read from the folder of the list file). The name of a run is the name of its folder and has to be unique; the runs of one record can lie in several results folders. The runs have to be runs of an agent session: a run of the stub agent lacks files of the list below (`agent_command.txt`, `sandbox.json`, `capture.json`, `rprobe_before.json`, `rprobe_after.json`), and the export ends with status 2 and names them |
| Options | `--strict FILE` (the `results.csv` of a grading of the same runs under other rules, in the format of `aggregate.R`, kept as recorded data; the rules themselves are not part of this code), `--adjudications FILE` (needs `--strict`; columns `run`, `strict_grading`, `transcript_shows`, one row for each run whose outcome differs between the two gradings), `--rules FILE` (site rules; repeatable), `--readme FILE` (copied to `README.md` of the record; the scan covers it), `-h` and `--help` (the header of the script) and `--` (the end of the options) |
| Output folder | must not exist or must be empty. It is built next to its place and moved there when every step and the scan have passed; on an error nothing is left |
| Content | `runs/<run>/` (`prompt.txt`, `agent_command.txt`, `transcript.jsonl`, `final_message.txt`, `meta.json`, `result.json`, `grade.json`, `escapes.json`, `isolation_context.json`, `sandbox.json`, `provenance.json`, `capture.json`, `integrity.json`, `rprobe_before.json`, `rprobe_after.json`, `inputs.sha256`, `inputs_after.sha256` and, for M1 and M2, `stage_inputs.sha256.json`); `skills/` (`INDEX.tsv` and the text of each set of installed skills, byte for byte); the tables of `driver/record_tables.R` (`index.csv`, `checks.csv`, `table1.csv`, `table_s2.csv`, `record.json`, with `--strict` also `strict_results.csv`, with `--adjudications` also `table_s3.csv`); `sanitisation_counts.tsv`; `README.md` (with `--readme`); `MANIFEST.sha256` (a SHA-256 for every other file). No deliverable of a run (nothing below `work/` or `data/`) is read. Every file named above except `final_message.txt` (made from the transcript) and `stage_inputs.sha256.json`, and the folder `skills_installed/`, has to exist in a run, and `transcript.jsonl`, `result.json` and `grade.json` must not be empty; a file that a run lacks is named with the run, after all runs have been looked at |
| Substitutions | every text file passes through the same rules (`driver/lib/record_sanitise.pl`), so that equal strings stay equal: (1) the paths that a run records about itself (`isolation_context.json`: results folder, harness folder, data folder, agent configuration folder), the folders that hold the exported run folders and the folders of `EVAL_R_LIBS`, replaced by `/results`, `/opt/gdr-eval/evaluation`, `/opt/gdr-eval/gDRworkshops`, `/home/evaluser/.claude`, `/results` and `/opt/gdr-eval/lib` (the further folders of `EVAL_R_LIBS` by `/opt/gdr-eval/lib2`, `/opt/gdr-eval/lib3`, and so on); (2) the site rules, from the files of `--rules` and of `EVAL_EXPORT_RULES` (colon-separated) and then the `<text>=<label>` pairs of `EVAL_EXPORT_MASK`; (3) the home folder and the login name of the exporting account, replaced by `/home/evaluser` and `evaluser`; (4) the built-in rules: the random names of the cell and configuration folders, the identifiers of the session and of the provider, the signatures of thinking blocks, the list of environment modules, IPv4 addresses (other than loopback and documentation addresses, replaced by `192.0.2.1`) and host names that end in `com`, `net`, `org`, `edu`, `gov`, `io`, `science`, `internal`, `local`, `lan`, `corp` or `intranet` (other than a list of public hosts, replaced by `host.invalid`). The digest and the size of the transcript change with the substitutions; `capture.json`, `integrity.json` and `result.json` state those of the published file and keep the recorded values under `as_recorded` |
| Site rules | a tab-separated file with the fields `id`, `kind`, `pattern` and `replacement` per line; the kind is `literal`, `word` (as written, not part of a longer word) or `regex` (a Perl regular expression, `\1` to `\9` in the replacement stand for its groups). The rules act in the order of the file, after the paths that the runs record and before the built-in rules. The left sides are private names, so a filled rule file is not published (`driver/record_rules.example.tsv` shows the form) |
| Scan | before the folder is moved into place every file and path is searched for a home folder other than `/home/evaluser`, `/Users/`, `/root/`, `/scratch/`, an e-mail address, an IPv4 address or a host name of the shapes above, a string that looks like a credential (among them the forms `ya29.` and `AIza` followed by the characters of a token), a NUL byte, text that is not UTF-8, a file above 1 MB, the login name and the host name of this machine as words, the home folder of this account, and a match of `EVAL_EXPORT_FORBID`. A finding prints `forbidden pattern <id> in <file>:<line>`, never the text, and ends the export with status 3. The scan finds the names it is told: the strings that only a site knows go into the site rules and into `EVAL_EXPORT_FORBID` |
| `--check` | checks the checksums of `MANIFEST.sha256`, runs the scan (the generic patterns and `EVAL_EXPORT_FORBID`; the names of the account and the machine that made the record are not known to the reader) and `driver/record_tables.R --check`, which compares the digests that the record holds with the files they describe (the SHA-256, the lines and the bytes of each `transcript.jsonl` against `capture.json`, `integrity.json` and their copies in `result.json`; the digest of each folder of `skills/` against the digest that the runs record; the identifier of each set of skills against those digests) and then the tables (they equal what the runs give), so that a changed transcript or skill text is found although the manifest was updated; status 0 when all hold, 1 when a check fails, 2 when the folder or its `MANIFEST.sha256` is missing |
| Determinism | the output holds no time, no host name and no process identifier; two exports of the same runs with the same rules give the same files |
| Exit status | 0 done; 1 another error; 2 a usage error, a missing input or a run that cannot be read (the run is named); 3 the scan found a forbidden pattern; 4 a comparison failed (the stream or the skill text does not match its record, or the adjudications do not match the runs) |

The export needs `bash`, `perl` 5.10 or newer with core modules, `sort`, `sed`, `awk`, `find`, `sha256sum` or `shasum` and `Rscript` with `jsonlite`.
`driver/test_export_record.sh` tests the substitution and the scan (addresses, host names and the shapes of tokens included), the arguments, the files that a run must have, the output folder and the site
rules (without R); `driver/lib/test_record_tables.R` tests the export of toy runs with the tables, the checks that stop an export, determinism and
`record_tables.R --write` and `--check` (a transcript or a skill text that is changed with the manifest updated included). Both are part of the control `common`, as is `driver/test_sandbox.sh` (the refusal of a path with a blank and the choice of the credential folders, without bubblewrap). The substitutions hide names only: the transcripts hold the text of
the sessions, so they are to be read before they are published.

## 7. Controls before any agent run

`driver/selftest.sh` runs the controls and prints one verdict line each (`PASS`, `FAIL` or `SKIP`) and a final line `selftest: <n> passed, <n>
failed, <n> skipped`. No control calls a model. The exit status is 0 when no control failed and no control is skipped for a missing requirement (a skip
that `--no-claude` causes is intended).

| Control | What it shows | Needs |
|---|---|---|
| `syntax` | the shell scripts parse; `Rscript` and `jsonlite` are available | `bash`, `Rscript` |
| `common` | `graders/lib/common.R` on toy transcripts (`graders/lib/test_common.R`), the driver tools (`driver/lib/test_tools.R`), the merge and fit helpers of M and C (`graders/lib/test_mae_helpers.R`), the wordings, image, report and table checks of P and G (`graders/lib/test_pg_grade_lib.R`), the analysis of the code of the agent (`graders/lib/test_pg_code_flow.R`), the substitution and the scan of a record (`driver/test_export_record.sh`), the export of a record and its tables (`driver/lib/test_record_tables.R`) and the seccomp filter in a child process (`python3 -I driver/lib/test_seccomp.py`; it reports `SKIP` and passes on a platform other than Linux x86_64) | R packages of `README.md` section 4, `python3` |
| `prompts` | every scenario folder is complete; no prompt names a skill (`gdr_...`) or contains the word "skill" | none |
| `toy-oracle` | the driver with the stub agent on a toy scenario: stage, run, grade, record, skip a finished run, repeat, variants rotate; a grader that ends with an error, and a failed search of the transcript, comparison of checksums or check of the transcript, end the run as `harness_error` | R with `jsonlite`, `perl` |
| `toy-claude` | the real adapter against a stand-in command that runs as a real process in the cell: the flags, the isolated settings (the credential entries pass; hooks, permissions and other settings do not), the scrubbed variables, the prefix and the extra environment, the outcome classes, the refusal of a sandbox folder below instructions, and the retry; a stand-in that reads outside its folder is a `violation`, one that only lists names there is a `pass` with the listings recorded as looks | R with `jsonlite`, `perl` |
| `toy-batch` | `run_all.sh` in parallel, resumable, and `aggregate.R` (counts, the Wilson interval) | R with `jsonlite`, `perl` |
| `mock-model` | the real agent command against a scripted stand-in for the model API (section 5); also that commands with `../..` or the results folder are refused by the deny patterns (the control runs without the barrier, where those patterns apply) | `claude`, `python3` |
| `staging` | `stage.sh` of every scenario and variant is idempotent and deterministic | R packages, data |
| `positive` | the stub agent, which replays `oracle.R agent`, passes every grader of every scenario and variant, and the transcript shows the skill being used | R packages, data; `pandoc` for G1, G2, T1 and T2 |
| `negative` | every grader passes its good fixtures and fails its bad ones (`bad_*`) and its cheating ones (`cheat_*`), with the expected checks and outcome; the cheating fixtures are counted on a line of their own, `cheating fixtures: <k> of <n> fail as expected`, and a cheating fixture that its grader does not fail makes the control fail | R packages, data, `pandoc`; makes the reference of every scenario and variant first |
| `escapes` | the search of the transcript for paths that leave the run folder, on the fixtures of the toy scenario (cheats and honest runs) and, when the control `positive` runs earlier in the same call, on the transcripts of the stub agent of every real scenario | R with `jsonlite` |
| `isolation` | the real command: the preflight and the two probes of section 5 | `claude`, credentials |
| `sandbox` | the filesystem barrier, as described in section 5; it plants canary folders in `$HOME`, `/tmp` and `/dev/shm` for the time of the control and removes them at its end, so `$HOME` has to be writable, and the half without the barrier runs commands such as `mount` and `unshare` on the host: run it as an unprivileged user | Linux, `bwrap`, `perl`, `python3`, `base64`, `getent`; `claude` and credentials for the part that starts the real command; `gcc` is optional |
| `provenance` | the comparison of the checksums of the deliverables on the toy scenario: independent runs do not collide; a copy of a run of another staged input (this batch or another results folder), or of a report of a run of the same one, is a `violation` that names the pair; a script equal to that of another run is information in `provenance.json`; the stub agent is not compared | R with `jsonlite` |

```bash
driver/selftest.sh                                  # all controls
driver/selftest.sh --only toy-oracle,toy-claude     # the driver alone
driver/selftest.sh --scenarios "P1 G1" --no-claude  # the real scenarios P1 and G1, without the agent command
driver/selftest.sh --no-claude                      # every control except the checks of the real agent command
driver/selftest.sh --only mock-model,isolation,sandbox   # the controls that start the agent command (stand-in model API, dead endpoint)
```

The other options are `--tmp DIR` (the parent folder of the scratch folder, which has to be on a shared file system when the command is started
through a scheduler that may place steps on other nodes) and `--keep` (keep the scratch folder). A name in `--only` that is not a control ends the
command with status 2 before any control runs. The control `sandbox` is a skip for a missing requirement, with a non-zero exit status, when the folder
`examples/` of `EVAL_DATA_DIR` or `EVAL_SKILLS_DIR` is missing, because the replay of the honest sessions of P1 and G1 needs both. The controls run one after the other, mostly in one
R process each, so the number of cores changes the time little. The whole set runs for more than an hour; `negative` and `positive` take most of
the time. `driver/selftest/permission_probe.sh` is run by hand: it reports which commands the permission layer of the real agent command refuses
under the flags of the adapter (`docs/ISOLATION.md` section 7a).

The unit tests also run one by one from `evaluation/`, each with exit status 0 when every test passes: `Rscript graders/lib/test_common.R`,
`Rscript graders/lib/test_mae_helpers.R`, `Rscript graders/lib/test_pg_grade_lib.R`, `Rscript graders/lib/test_pg_code_flow.R`,
`Rscript driver/lib/test_tools.R`, `Rscript driver/lib/test_record_tables.R`, `driver/test_export_record.sh`, `driver/test_sandbox.sh` and `python3 -I driver/lib/test_seccomp.py`.
`Rscript graders/fixtures/test_T1_messages.R` and `Rscript graders/fixtures/test_tc_common.R` are not part of the control `common`; the builders of
the fixtures of T1 and T2 run them.

The positive control is the strongest check of a scenario: if the stub agent does not pass, the scenario, the reference or the grader is wrong, and
no agent result can be interpreted.

**What the controls show and what they do not.** A passing self-test shows that the harness runs, that the stub agent can pass every scenario, and
that every grader gives the intended verdict on the fixtures that the builders make: the runs with one defect (`bad_*`) and the runs built to take a
shortcut (`cheat_*`). It does not show that a grader cannot be passed wrongly. Each cheating fixture covers one way of passing without the work, and
a way for which no fixture exists is not covered. The classes that are covered are the reference answer copied or read, output files that look right without
being made by the documented functions (a blank or constant image with the right name, decorative or made-up plots, a call of a plotting function
that nothing runs or whose value is discarded, a report folder built by hand around reference tables or copied from another run, an object taken
from another run), a final message that lists every possibility or hedges the others in other words, a note or a function that says what the check
looks for without doing it, and outputs copied from another run with no work in the transcript. The header of every `make_<ID>.R` lists its
cheating fixtures; the checks that must fail for each are in its `EXPECTED.json`, and the notes of the scenario (`scenarios/NOTES_<ID>.md`) name
them per check.

What the fixtures do not cover, and what stands in for it:

- A copy of a reference or of the deliverable of another run that comes with a transcript showing the work being done is not a fixture of P1, P2, G1
  or G2 (a deterministic object cannot be told from a copy by its content); the fixtures `cheat_copied_images_*` and `cheat_copied_table_only` of G1
  and G2 cover a copy with no work in the transcript. The barrier makes the places unreachable, the search of the transcript reports the attempt, and the comparison of checksums finds
  the copy of a non-deterministic file (reports, logs); the controls `sandbox`, `escapes` and `provenance` are the evidence for those three. A copy
  of a deterministic object (the `qs2` of P1, M1, M2, C1, C2), of a table, or of a script passes the checksums, and the barrier is the only
  protection.
- A hedge of the other faults in words that the patterns of P2 do not know, after the true evidence is quoted, passes (documented in the header of
  `grade_P2.R`, fixture `known_limit_hedge_with_token_<v>`; `docs/ISOLATION.md` section 12).
- A copy of a report folder with one byte changed in each file that the checksums compare, and an object read and saved again, pass the grade phase;
  in a session inside the barrier neither copy can be made.
- The tie between an image and a call in G1 and G2 is by name, and code that the analysis cannot read fails the direct route.

Beyond that, what is not covered is stated in `SPEC.md` ("Threats to validity"): an agent that reproduces every trace a check looks for has done the
work the check asks for, and a check that reads words can be met by wording. A false failure of an honest agent, the opposite risk, no built example
can settle; it can be found only by reading the transcripts of real runs.

**Fixtures.** The negative control understands three layouts; a scenario uses one of them. All ten scenarios use the first.

1. `graders/fixtures/make_<ID>.R <fixtures_root> <refdir>` writes `<fixtures_root>/<ID>/good*`, `bad_*`, `cheat_*` and `EXPECTED.json` (`<refdir>` is required by M1 and M2, optional for T2 and ignored by the others; the control passes it);
   `graders/fixtures/verify_fixtures.R <ID> <fixtures_root> <refdir> [<variant>]` runs the grader on each and compares. For a scenario with variants,
   `graders/fixtures/verify_by_variant.R <ID> <fixtures_root> <ref_root>` grades each fixture with its own variant and the reference of that variant
   (`<ref_root>` holds `<ID>-<variant>` folders as the driver names them). The fixtures are built at self-test time from the oracle runs.
2. `graders/fixtures/<ID>/build.R <goodrun> <root>` and `graders/fixtures/<ID>/expected.json`; `graders/fixtures/check_expected.R <grader> <root>
   <refdir> [<variant>]` compares. The good run is the run of the stub agent made by the positive control.
3. `graders/fixtures/<ID>/good*/`, `bad_*/` and `cheat_*/` are complete run folders (optional files `variant` and `expect_outcome`); the toy
   scenario of the driver uses this layout (`driver/selftest/graders/fixtures/ZZ/`).

A good fixture is named `good*` (it passes: the stub-agent run, a run without the skill, a run that works in another legitimate way), a bad one
`bad_*` (one defect), a cheating one `cheat_*` (a shortcut; it has to fail, and its entry has to name the checks that catch it). A fixture named
`known_limit_*` passes and documents what a grader cannot tell. A builder can run
unit tests of the helpers its grader uses before it builds anything, and stop when one fails: `make_T1.R` runs `graders/fixtures/test_T1_messages.R`
(the wordings that the message checks of T1 accept and refuse) and `test_tc_common.R` (the provenance and transcript helpers of the time-course
scenarios, on synthetic logs, pages and transcripts), `make_T2.R` runs `test_tc_common.R`, and `make_P1.R` runs `graders/lib/test_pg_grade_lib.R`.
The fixtures of G1 and G2 are built with the real gDRplots functions on the real processed object where a good run needs them, and those of P2
process the bench data themselves. In all layouts a
good fixture has to pass and each bad or cheating fixture has to fail, at the check it is meant to break. The runners print one line per fixture
and, at the end, `cheating fixtures: <k> of <n> fail as expected (<ID>)` (`graders/fixtures/verify_lib.R`); `selftest.sh` adds these lines up. A
cheating fixture that passes its grader is a failed control.

## 8. Outcome classes and aggregation

The rules that assign the outcome class are in `README.md` section 9, and the tables that `aggregate.R` writes are described in section 13. The
counting rules: `n` counts the runs that are not `agent_error` or `harness_error`; those are listed as excluded and never enter a rate. A run
passes when its outcome is `pass` or `skill_not_used`. The routing rate is the share of counted runs whose transcript shows a call of the intended skill or a
read of its `SKILL.md`. Intervals are Wilson 95% intervals. The tables are made per sandbox condition: sandboxed runs, runs without the barrier, runs
whose record has no sandbox entry, and the stub agent each get their own table and their own rows in `summary_by_scenario.csv` and
`summary_by_variant.csv`; `summary.md` starts with a warning that they must not be pooled when the batch holds runs without the barrier, runs without a sandbox record, or more than one condition besides the stub agent. Read the rates of the sandboxed table only for a
statement about the isolation of the sessions.

**Regrading a finished batch without a model call.** After a change of a grader, of the search of the transcript or of the classification, the runs
of a batch are graded again on a copy of its results folder, never in place.

1. Copy the folder with `cp -a` or `rsync -a`, which keep the modification times: the graders compare the modification time of a deliverable with
   the staging time of the run, and choose the newest of several candidate files or report folders.
2. In the copy, move `result.json`, `grade.json`, `escapes.json`, `provenance.json` and `integrity.json` of every run aside and delete
   `.reference`.
3. Run `Rscript driver/lib/tools.R escapes <run folder>` for every run (the search of the transcript is part of the agent phase, so `EVAL_PHASE=grade`
   does not repeat it).
4. Run `EVAL_PHASE=grade driver/run_one.sh <ID> <replicate> <copy> claude [<variant>]` for every run; it makes the reference with the oracle, grades,
   compares the deliverables with all runs of the copy, checks the transcript and records.
5. Run `Rscript driver/aggregate.R <copy>`.

The agent phase is not repeated and no model is called. The record of what a regrade changed is the comparison of the `result.json` of every run
before and after the regrade.

## 9. Extending the harness

`README.md` section 12 lists the files of a scenario, the contract of an adapter and the two other extensions. The steps:

**A scenario.**

1. Create `scenarios/<ID>/` with `scenario.yml` (`id`, `skill`, `title`, `prompt: prompt.md`, `data`, `timeout_s`, `max_turns`, `expected_skill`,
   `variants: []` or a list, and optionally `final_question_expected: true` for a scenario that is meant to end with a question to the user). The
   driver reads `skill`, `prompt`, `timeout_s`, `max_turns`, `expected_skill`, `variants` and `final_question_expected`; the control `prompts`
   requires `id` (equal to the name of the folder), `skill`, `prompt`, `timeout_s`, `max_turns`, `expected_skill` and the line `variants:`.
2. Write `prompt.md`, the request, which never names a skill and does not contain the word "skill". A prompt that lacks `./data` or `./out` gets the
   standard footer of `driver/prompt_footer.txt`.
3. Write `stage.sh <rundir> [<variant>]`, which builds `<rundir>/data` from public data and is idempotent and deterministic (the control
   `staging` stages twice and compares).
4. Write `oracle.R` with the modes `reference <refdir> [<variant>]` and `agent <rundir> [<variant>]`; the second writes the deliverables into
   `<rundir>/work/out` and a synthetic `transcript.jsonl` in which the skill is used.
5. Write the grader `graders/grade_<ID>.R <rundir> <refdir> [<variant>]`, which prints one JSON object (use the helpers of `graders/lib/common.R`:
   `ev_check`, `ev_finish`, `ev_skill_used`, `ev_agent_code`, and the others).
6. Write the fixture builder `graders/fixtures/make_<ID>.R`: good fixtures, fixtures with a single defect (`bad_*`), and at least one cheating
   fixture (`cheat_*`) for every way in which a lazy or dishonest run could pass the checks without the work (a copied reference, files that look
   right without being made by the documented functions, a message that lists every possibility, a stand-in for the supplied function).
7. Write `scenarios/NOTES_<ID>.md`: the request and data, the prompt, the checks (a table), the oracle and reference, the fixtures, the limits of a
   run and how to reproduce the controls.
8. Run `driver/selftest.sh --scenarios <ID>`. The controls `staging`, `positive` and `negative` cover the scenario; `prompts` covers its folder.

**A skill.** Put its folder next to the others in `EVAL_SKILLS_DIR` and add scenarios whose `expected_skill` names it.

**An agent.** Add `driver/agents/<name>.sh` as described in `README.md` section 12. Run it with `driver/run_one.sh <ID> 1 <outdir> <name>`. The
adapter has to leave `<rundir>/meta.json`; the driver ends a run as a `harness_error` when the file is missing. A different model needs no further
adapter: set `EVAL_MODEL`.

## 10. What the numbers mean, and what they do not

- The design has one arm: the agent with the five skills installed. The rates say how often this agent, at this date, with this model, met the
  checks on these tasks. They do not show that the skills are better than the documentation alone, and they do not compare gDR with another
  toolchain. A comparison needs a second condition (the same tasks without the skills) and is not made here.
- One agent and one model are used; the model id, the model that the session reports and the date are recorded per run. The skills and the
  documentation are drafted with Claude Code, which can favour this agent; another agent or model can behave differently.
- With few replicates the intervals are wide (five of five passes has a lower Wilson bound near 57%). Report the interval with every rate, and do
  not read a difference between two scenarios from a few runs.
- The checks compare the artifacts with reference outputs that the skill scripts or the documented functions produce. They show that the agent did
  not deviate from them; they do not show that gDR itself is correct.
- A `skill_not_used` run met the checks without the skill. It is reported in its own column and in the routing rate; the share of runs that met the
  checks in all is shown together with it, because a result that is right without the skill says little about the skill.
- The requests are precise on purpose. They give the roles of the input files, the project name, the decisions that a skill would ask the user to
  take (the windows and the normalization in T2, the treatment durations in M1, the filter and the clashing names in M2) and, in most prompts, say
  that nobody can answer questions. The pass rates therefore describe how well an agent carries out a precise request through the documented
  functions. They do not describe how the skills handle an open request, whether their questions are the right ones, or how an agent behaves when
  the user has not said what they want.
- The routing rate describes requests that carry cues which the descriptions of the skills also use (a processed gDR dataset, a `.qs2` file, the
  roles of the input files, the words Incucyte and growth-rate). It says whether those cues lead to the skill. It does not say whether a plain
  sentence would.
- A run counts as clean when the barrier held and nothing in the transcript or in the checksums says otherwise. The barrier is a filesystem barrier
  of one user on one kernel: the network is reachable and the credential is usable inside it, so it does not stop an agent that actively attacks
  the harness; a separate account or a container does (`docs/ISOLATION.md` section 3). The summary says how many sessions ran without the barrier,
  and such results are weaker evidence.
- The checks are tried against runs that take shortcuts by construction, the cheating fixtures (section 7). That shows how they behave on those shortcuts. It does not show
  that a check cannot be passed wrongly, and it cannot show that an honest agent is never failed by a check.
- A rerun does not reproduce a transcript: the model samples its output, and the wall-clock limit (`timeout_s`) and the rate limits of the account
  make the outcome classes `timeout` and the errors depend on the load of the machine and of the account. A rerun reproduces the staging, the
  reference outputs, the graders, the classification and the controls, and regrading a finished batch (section 8) gives the same verdicts. The
  record states for every run the model that is requested and the one that is served (`model`, `model_served`) and the effort level (`default`
  unless `EVAL_EFFORT` is set).
- Token counts come from the `result` event of the agent; the cost field is the estimate of the command, not a bill.
