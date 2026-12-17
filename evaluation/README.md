# Agent evaluation of the gDR skills

This folder is the `evaluation/` folder of the gDRworkshops repository. It holds a harness that evaluates a coding agent on the five gDR
agent skills: for each of ten scenarios the harness gives the agent a plain-language request, lets it work on public data with the skills
installed, and judges the files that it produces. The inputs are a configuration (the gDR packages under test, the skills, the data and the way
the agent is started), and the outputs are one record per run and one set of summary tables per batch. The harness never calls a model itself;
every model call comes from the agent command. It assumes Linux on x86_64 with bubblewrap for sessions of a real agent, R with the gDR
packages, and credentials for the agent command. This file is the entry point. `docs/HOWTO.md` holds the procedures, `docs/ISOLATION.md` the
isolation of the session, `docs/ROUTING.md` the routing measure and `SPEC.md` the specification.

Contents: [1 Purpose and scope](#1-purpose-and-scope), [2 Claims and non-claims](#2-what-the-evaluation-claims-and-does-not-claim),
[3 Layout](#3-layout-of-the-folder), [4 Requirements](#4-requirements), [5 Quick start](#5-quick-start), [6 Configuration](#6-configuration),
[7 Installation](#7-installation), [8 Running and the record](#8-running-and-the-record-of-a-run),
[9 Grading and outcome classes](#9-grading-and-outcome-classes), [10 Skills and routing](#10-skills-and-routing),
[11 Isolation](#11-isolation-of-the-session-and-its-limits), [12 Extending](#12-extending-the-harness),
[13 Summary tables](#13-reading-the-summary-tables), [14 Known limits](#14-known-limits), [15 Licence and citation](#15-licence-and-citation).

## 1. Purpose and scope

The five skills are `gdr_process_input_data`, `gdr_generate_plots_and_tables`, `gdr_data_manipulation`, `gdr_custom_fit` and
`gdr_timecourse_analysis`. Each skill has two scenarios, ten in all.

| ID | Skill | Request | Data |
|---|---|---|---|
| P1 | `gdr_process_input_data` | process the raw plate files of a bench screen into a processed dose-response object | bench test data of gDRimport |
| P2 | `gdr_process_input_data` | the same on a copy with one injected fault (a duplicated barcode, an emptied vehicle label or a missing plate; one fault per replicate, rotating) | edited copy of the bench test data |
| G1 | `gdr_generate_plots_and_tables` | dose-response curves, a heatmap of potency and a table of the metrics of a single-agent screen | `PRISMBroadScreen` subset |
| G2 | `gdr_generate_plots_and_tables` | synergy plots and score tables of a combination screen | `SmallDrugCombo` subset |
| M1 | `gdr_data_manipulation` | combine two combination screens into one dataset | `SmallDrugCombo` and `LargeDrugCombo` subsets |
| M2 | `gdr_data_manipulation` | filter a merged dataset by tissue and mechanism of action and resolve clashing drug names | a merged object of the two combination subsets in which two compounds carry the same display name |
| C1 | `gdr_custom_fit` | refit a screen with a Weibull curve and keep the result next to the standard fit | `PRISMBroadScreen` subset |
| C2 | `gdr_custom_fit` | add the area under the viability curve, computed with a supplied function, as an additional assay | `PRISMBroadScreen` subset and a function file |
| T1 | `gdr_timecourse_analysis` | import and quality control of an Incucyte time course, then stop and ask for the time windows | time-course example of Niepel et al. (2019) |
| T2 | `gdr_timecourse_analysis` | growth rates for an early (0 to 24 h) and a late (24 to 72 h) window | the same example |

For every run the harness records whether the checks of the scenario hold, why they fail otherwise, whether the request led the agent to the
intended skill (the routing measure) and what the run cost in turns, tokens and time. The harness is written for one agent (Claude Code, started
headless) and one model per batch. Another agent is added by writing one adapter (section 12). The evaluation is reported in the application
note cited in section 15, and the record of the runs that it reports is published in `record/` (section 8).

## 2. What the evaluation claims and does not claim

The requests are precise. They give the roles of the input files, the names and the choices that a skill would otherwise ask the user to confirm,
and, in most of them, they say that nobody can answer questions. The rates therefore describe how well an agent carries out a precise request
through the documented functions of gDR. The evaluation does not compare the skills with documentation alone, does not compare gDR with another
toolchain and does not describe how an agent handles an open request. The routing measure shows whether the cues of a request lead to the intended
skill; it does not show whether a plain sentence would.

A pass is a statement about the checks of the scenario and nothing more. The checks are tried against built examples (good runs, runs with one
defect, runs that take a shortcut), which shows how they behave on those examples. It does not show that no other way of passing wrongly exists, and
it cannot show that an honest agent is never failed by a check; a false failure can be found only by reading the transcripts of real runs. The
reference outputs are made by the documented functions of gDR, so they show that an agent did not deviate from them, not that gDR is correct.
`SPEC.md` lists the threats to validity.

## 3. Layout of the folder

| Path | Content |
|---|---|
| `README.md`, `SPEC.md` | this overview; the question, the design, the scenarios, the outcome classes and the threats to validity |
| `docs/HOWTO.md` | procedures: configuration, credentials, the adapter, running, controls, regrading, extension, reading the numbers |
| `docs/ISOLATION.md` | what the isolation of the agent session enforces, what it detects and what it does not cover |
| `docs/ROUTING.md` | how the routing measure is counted, with the shapes of the transcript events |
| `scenarios/<ID>/` | `scenario.yml`, `prompt.md`, `stage.sh` (and `stage.R` in M1 and M2), `oracle.R`; C2 also holds the function file `auc_viability.R` |
| `scenarios/NOTES_<ID>.md` | data, prompt, checks, oracle, fixtures and limits of one scenario |
| `scenarios/_process_plot/`, `_manip_fit/`, `_timecourse/` | code shared by the scenarios P and G, M and C, T; `_manip_fit/` and `_timecourse/` have a `README.md` |
| `graders/grade_<ID>.R` | the grader of one scenario; `graders/timecourse_common.R` holds the checks that T1 and T2 share |
| `graders/lib/` | shared helpers (`common.R`, `mae_helpers.R`, `pg_grade_lib.R`, `pg_code_flow.R`) and their unit tests (`test_*.R`) |
| `graders/fixtures/` | builders of the fixtures with known verdicts (`make_<ID>.R`), their runners (`verify_fixtures.R`, `verify_by_variant.R`, `check_expected.R`) and helper libraries |
| `driver/run_one.sh`, `driver/run_all.sh` | one run; a batch (resumable, parallel) |
| `driver/aggregate.R` | the summary tables of a results folder |
| `driver/export_record.sh`, `driver/record_tables.R`, `driver/record_rules.example.tsv` | the public record of graded runs, the index and the tables of a record, and the form of the site rules; their tests are `driver/test_export_record.sh` and `driver/lib/test_record_tables.R` |
| `driver/selftest.sh`, `driver/selftest/` | the controls, and the stand-in agents, the scripted model API, the toy scenario, the recorded commands and the probes that they use |
| `driver/agents/` | adapters: `claude.sh` (the headless agent) and `oracle.sh` (the stub agent that replays the reference solution) |
| `driver/lib/` | `common.sh`, `sandbox.sh`, `sandbox_launch.pl`, `seccomp_filter.pl`, `capture.pl`, `tools.R`, `commit_digest.sh`, `record_files.R`, `record_sanitise.pl` and their tests |
| `driver/prompt_footer.txt` | the text appended to a prompt that lacks `./data` or `./out` |
| `driver/site.env.example` | the template of the site file `driver/site.env`; the site file is listed in `.gitignore` and is not published |
| `record/` | the record of the evaluation reported in the application note (section 8) |

## 4. Requirements

**Platform.** A session of a real agent runs inside a bubblewrap barrier (`bwrap`) on Linux. The barrier needs unprivileged user namespaces (the
file `/proc/sys/user/max_user_namespaces` holds a number above 0 and the distribution does not restrict namespaces for unprivileged users) and
seccomp filters. The generator of the filter (`driver/lib/seccomp_filter.pl`) supports x86_64 only; `EVAL_SANDBOX_SECCOMP=off` runs without the
filter and is recorded in every run. A session without the barrier (`EVAL_SANDBOX=none` with `EVAL_ALLOW_NO_SANDBOX=1`; where no barrier can start, the second variable alone
suffices) needs neither bubblewrap nor these kernel features, is recorded as such and is summarised apart (sections 11 and 13). `driver/agents/claude.sh --preflight` starts a test namespace and checks that the
filter is loaded and that `keyctl` returns `EPERM` in it. The code checks these capabilities and the flags that the agent command offers, not
version numbers. The controls pass with R 4.5, bubblewrap 0.4.0 on a Linux 4.18 kernel, bash 4.4, perl 5.26, Python 3.6, `pandoc` 2.13 and
Claude Code 2.1; newer versions are expected to work. The versions in use are recorded in `_environment.json` of every results
folder.

**Tools.** The driver scripts need `bash` 3.2 or newer, `awk`, `sed`, `grep`, `find`, `xargs`, `sort`, `mktemp`, `du`, `cmp`, `readlink` with `-f`,
`sha256sum` or `shasum`, `perl` (the capture of the output of the session, the launcher of the barrier and the generator of the seccomp filter are
perl scripts; core modules only), and GNU `timeout` or, in its place, `perl` for the time limits. `git` is optional: the record names the commit of
the harness, and `driver/lib/commit_digest.sh` reads git clones and needs `md5sum` or `md5`. `driver/export_record.sh` needs `perl` 5.10 or newer (core modules), `sort`, `sed`, `awk`, `find`, `id`, `hostname`, `uname`, `sha256sum` or `shasum` and `Rscript` with
`jsonlite`, and reads the home folder of the account with `getent` when it exists. The controls `common`, `mock-model` and `sandbox` need `python3` (standard library only); `sandbox` also
needs `base64` and `getent`, and uses `gcc` when it is present and skips the compiled probe otherwise.

**R.** `Rscript` has to be on the path of the process that starts the driver; the agent inherits that environment, so the R of the agent is the R of
the driver. The R processes of the driver (staging, reference outputs, graders, controls) read the personal profile, environment file and library of the account that starts it, in addition to `EVAL_R_LIBS`; only the R of the agent session is cleared of them. To make the reference outputs and the grades independent of a personal setup, start the driver with `R_PROFILE_USER` and `R_ENVIRON_USER` naming empty files and `R_LIBS_USER` naming an empty folder. On a machine without R the driver is started on a machine that has it. The R and Bioconductor releases are those that the gDR packages
under test require; the `environment.yml` in the folder of each skill names the packages that the skill needs, their lowest working versions and
the Bioconductor source. The R packages fall into five groups.

| Group | Packages | Needed for |
|---|---|---|
| harness | `jsonlite`, `qs2` | every run (`EVAL_REQUIRED_PACKAGES` names the packages that the driver requires at start); `digest` is used for SHA-256 when it is installed |
| gDR packages under test | `gDR`, `gDRutils`, `gDRcore`, `gDRimport`, `gDRtestData`, `gDRplots` | in the private library (section 7); `gDRplots` is needed by G1, G2 and the report pages of the skills and is not in the default list of required packages |
| session of the agent | `rmarkdown` (with `pandoc`), `svglite`, `BiocStyle`, `summarytools`, `data.table`, `MultiAssayExperiment` | the packages that the `environment.yml` files of the skills name besides the gDR packages and `qs2`; the report pages need them, so they have to be loadable inside the barrier (private library or site library) |
| oracles, graders, fixtures | `data.table`, `MultiAssayExperiment`, `SummarizedExperiment`, `S4Vectors`, `BumpyMatrix`, `yaml`, `readxl`, `writexl`, `zip`, `drc`, `ggplot2`, `ragg`, `png`, `rmarkdown` | staging, references, graders and the builders of the fixtures (`writexl` and `data.table` stage T1 and T2, `zip` stages P1 and P2, `yaml` is read by the graders of T1 and T2, `ggplot2`, `ragg` and `png` serve the fixtures of G1 and G2) |
| optional | `jpeg` | decodes the JPEG images that G1 and G2 judge; the graders decode PNG images with `png`, and use byte statistics and say so in the detail of the check when a decoder is missing |

`pandoc` has to be on the path of the driver and, inside the barrier, visible to the session: the report of gDR (G1, G2, T1 and T2) is rendered
through `rmarkdown`, so the stub agent of those scenarios ends without a transcript and the builders of the fixtures of G1 and G2 stop when
`rmarkdown` or `pandoc` is missing. The dependencies of the gDR packages come with them from a site library or are installed into the private
library.

**Agent.** The Claude Code command line (`claude`, or the command named by `EVAL_CLAUDE_BIN`) and credentials that work on the machine where the
session runs (section 7). The agent command reaches the model API over the network; no other network access is needed for a run.

**Data.** The repository gDRworkshops. The scenarios read `examples/subsets/PRISMBroadScreen`, `examples/subsets/SmallDrugCombo`,
`examples/subsets/LargeDrugCombo` and `examples/TimeCourse_Niepel_CellSyst_2019`; P1 and P2 use the bench test data of the installed gDRimport
package (`gDRimport::get_test_data()`).

**Resources.** The wall-clock limit of a run is `timeout_s` of its `scenario.yml` (1200 to 1800 s). The worst-case wall time of a batch is the
sum of the `timeout_s` values of its runs divided by the number of parallel jobs: one replicate of each scenario adds up to 16800 s. The provider
limits the tokens per minute for the whole account, so at most four parallel sessions are recommended; a rate-limit error ends a run as a
`harness_error`. The tokens, the estimated cost and the wall time of every run are recorded.

## 5. Quick start

The quick start assumes that the installation of section 7 is complete: the private R library (step 2), the skills (step 3) and, where R or `pandoc` lie outside `/usr`, `/etc` and `/opt`, `EVAL_SANDBOX_SYSTEM` (step 4).

```bash
cp driver/site.env.example driver/site.env      # edit it (section 6); the file is listed in .gitignore
. driver/site.env                               # makes the variables of the site file known to this shell (EVAL_OUT below)
driver/agents/claude.sh --preflight             # agent command, flags, barrier, seccomp filter, credentials; no model call
driver/selftest.sh --only syntax,prompts,toy-oracle,toy-claude,toy-batch   # the driver on a toy scenario; R with jsonlite and perl is enough
driver/selftest.sh --no-claude                  # every control except the checks of the real agent command
driver/selftest.sh                              # all controls; none calls a model
driver/run_all.sh --agent oracle --scenarios "P1 G1" --reps 1 --out "$EVAL_OUT/stub"   # the stub agent through the driver; no model call
driver/run_one.sh P1 1 "$EVAL_OUT" claude       # one run of one scenario; one agent session, which costs tokens
driver/run_all.sh --reps 5 --jobs 4             # a batch of five replicates of every scenario, then the summary tables
```

The controls come first. The stub agent has to pass every grader, and every grader has to fail its `bad_*` and `cheat_*` fixtures, before the
result of a real agent can be read. The complete self-test runs for more than an hour; the controls `negative` and `positive` take most of the
time. The results of the stub agent are summarised in a table of their own (section 13); give them a results folder of their own, as in the command above.

## 6. Configuration

Everything that describes how the agent is started on one machine goes into `driver/site.env`, a bash file that the driver scripts source when it
exists (`driver/site.env.example` is the template). A variable that is set in the environment of the caller, also with an empty value, keeps its
value; the file supplies the others. The scripts read the variables below. Names that start with `EV_` are internal, and so are `EVAL_TC_DIR` (set
by the oracles of T1 and T2), `EVAL_PROBE_SETTINGS` and `EVAL_PROBE_SKILLS_AT` (read by `driver/selftest/permission_probe.sh` only).

| Variable | Default | Meaning and effect |
|---|---|---|
| `EVAL_DATA_DIR` | the parent folder of `evaluation/` | the folder that holds `examples/`: the root of the gDRworkshops repository; a script ends with status 2 when `examples/` is missing |
| `EVAL_R_LIBS` | none | private R library with the gDR packages under test (one folder); exported as `R_LIBS` to every R process and to the agent session |
| `EVAL_SKILLS_DIR` | none | folder with one subfolder per skill, each with a `SKILL.md`; a run of a real agent stops without it |
| `EVAL_OUT` | none | results folder; `run_all.sh --out` overrides it; `run_one.sh` takes the folder as an argument |
| `EVAL_MODEL` | `claude-sonnet-5-5` | model id, always passed to the agent explicitly |
| `EVAL_EFFORT` | unset | effort level (`low` to `max`); unset means the default of the model, recorded as `default` |
| `EVAL_CLAUDE_BIN`, `EVAL_RSCRIPT` | `claude`, `Rscript` | the agent command and the `Rscript` command |
| `EVAL_RUN_PREFIX` | none | command prefix placed in front of the agent command (for example a scheduler call), split on blanks; it runs outside the barrier |
| `EVAL_AGENT_ENV` | none | `KEY=VALUE` pairs, separated by blanks, added to the environment of the agent; the `XDG_DATA_HOME` named here is copied for the session |
| `EVAL_AUTH_SETTINGS` | none | JSON file with exactly the connection and credential entries to give the session |
| `EVAL_USER_CLAUDE_DIR` | `~/.claude` | folder whose `settings.json` supplies the credential entries when `EVAL_AUTH_SETTINGS` is unset |
| `EVAL_SANDBOX` | `bwrap` when it works, else `none` | `bwrap` or `none`; a real run with `none` is refused unless `EVAL_ALLOW_NO_SANDBOX=1` |
| `EVAL_ALLOW_NO_SANDBOX` | `0` | `1` lets a real run start without the barrier; every result and the summary record it |
| `EVAL_SANDBOX_BIN` | `bwrap` | the bubblewrap command |
| `EVAL_SANDBOX_ROOT` | `minimal` | `minimal` binds only the system folders; `full` binds the whole file system read only (weaker: other file systems stay visible). The paths that the barrier hides (the results folder, the harness folder, the data folder, the sandbox folder and, in full mode, the home folder) may hold no blank, tab or line feed: a run with such a path does not start, because a hide list that is split at blanks would leave the folder visible |
| `EVAL_SANDBOX_SYSTEM` | `/usr /etc /opt` | blank-separated system folders bound read only; add the folders that hold the R installation, `pandoc` and software modules; a folder that does not exist is skipped |
| `EVAL_SANDBOX_BIND_RO`, `EVAL_SANDBOX_BIND_RW` | none | further paths bound read only or read and write, at their own paths |
| `EVAL_SANDBOX_HIDE` | none | paths replaced by an empty folder (a path below a system folder, or any path in full mode; a path below the home folder, `/tmp` or `/run` is empty already); the results folder, the harness folder, the data folder and, when `EVAL_SANDBOX_DIR` is set, the sandbox folder are added automatically, and in full mode also the home folder |
| `EVAL_SANDBOX_DISABLE` | 56 commands (`driver/lib/sandbox.sh`) | commands replaced by an empty file inside the barrier (remote shells and transfer tools, scheduler clients, `cron` and `at`, service managers, mount and namespace tools, credential tools, container runtimes); an empty value replaces none |
| `EVAL_SANDBOX_DISABLE_DIRS` | none | further folders searched for the commands to replace, besides `/usr/bin`, `/usr/sbin`, `/bin`, `/sbin`, the folders of `PATH` and those of the `PATH` that R builds |
| `EVAL_SANDBOX_SECCOMP` | `on` | `off` runs without the seccomp filter of the kernel keyring (recorded in `sandbox.json`); `on` needs perl and x86_64 |
| `EVAL_SANDBOX_SESSION_KEYRING` | `1` | `0` keeps the session keyring of the login instead of starting in a fresh empty one |
| `EVAL_SANDBOX_CREDENTIAL_DIRS` | `helper` | which folders of the `XDG_DATA_HOME` of `EVAL_AGENT_ENV` are copied for the session: `helper` copies the folder named after the credential helper of the settings (the base name of its program, with and without its extension); a blank-separated list of folder names copies those; `all-small` copies every folder below 1 MiB, the folders of other programs (a keyring, for example) included. When nothing matches, nothing is copied and the message names this variable |
| `EVAL_SANDBOX_DIR` | `${TMPDIR:-/tmp}/gdr-eval-sandbox-<uid>` | base folder of the private cells; with `EVAL_RUN_PREFIX` it has to be on a file system that the machine of the agent sees |
| `EVAL_ALLOW_ANCESTOR_INSTRUCTIONS` | `0` | without the barrier, accept a sandbox folder below a `CLAUDE.md` or `.claude` folder; the files are recorded in `result.json` |
| `EVAL_PROVENANCE_DIRS` | none | colon-separated results folders of other batches; the checksums of the deliverables are compared with their runs as well |
| `EVAL_KEEP_REFERENCE` | `0` | `1` keeps the reference outputs in `<results>/_reference/<ID>[-<variant>]` |
| `EVAL_PHASE` | `all` | `agent`, `grade` or `all`; `run_all.sh` sets it itself |
| `EVAL_FORCE` | `0` | `1` repeats a run that has a result; the attempt moves to `<results>/_attempts/` |
| `EVAL_JOBS`, `EVAL_RETRIES` | `1`, `1` | defaults of `--jobs` and `--retries` of `run_all.sh` |
| `EVAL_STAGE_TIMEOUT`, `EVAL_GRADE_TIMEOUT` | `1800`, `1800` | seconds allowed for staging and for the reference, and for one grader; the bound stops a hung process only |
| `EVAL_BASH_DEFAULT_TIMEOUT_MS`, `EVAL_BASH_MAX_TIMEOUT_MS` | `600000`, `1800000` | default and maximum time of one `Bash` tool call of the agent, set explicitly so that they do not depend on the caller |
| `EVAL_REQUIRED_PACKAGES` | `gDR,gDRutils,gDRcore,gDRimport,gDRtestData,jsonlite,qs2` | comma-separated R packages that have to be installed; `gDRplots`, `MultiAssayExperiment`, `SummarizedExperiment` and `data.table` are recorded when they are present |
| `EVAL_EXPECTED_GDRCORE`, `EVAL_EXPECTED_GDRUTILS` | the versions that the reference object records | versions of gDRcore and gDRutils that a processed object of P1 or P2 has to record; the installed versions apply when the reference records none |
| `EVAL_ENV_LABEL` | none | text put in front of the automatic label of the software environment |
| `EVAL_COMMIT_DIGESTS` | `$EVAL_R_LIBS/COMMIT_DIGESTS.txt` | digest file that verifies the commits listed in `COMMITS.txt` |
| `EVAL_EXPORT_RULES` | none | colon-separated files of site rules for `driver/export_record.sh` (the account and group names, the software tree, the names of machines and of scheduler folders; `driver/record_rules.example.tsv` shows the form); the left sides are private names, so the files are not published |
| `EVAL_EXPORT_MASK` | none | blank-separated `<text>=<label>` pairs, literal replacements that the export makes after the site rules |
| `EVAL_EXPORT_FORBID` | none | Perl regular expression for strings that must not remain in a record (names of tools, hosts and folders of a site); a match ends the export with status 3 |
| `EVAL_SITE_ENV` | `driver/site.env` | path of the site file |
| `EVAL_SCENARIOS_DIR`, `EVAL_GRADERS_DIR` | `scenarios/`, `graders/` | other locations of the scenarios and graders (used by the self-test) |
| `EVAL_VERBOSE` | `0` | `1` echoes the driver log to standard error |

## 7. Installation

1. **The harness and the data.** This folder is `evaluation/` of the gDRworkshops repository. Clone the repository
   (`git clone https://github.com/gdrplatform/gDRworkshops.git`); `EVAL_DATA_DIR` defaults to the root of the clone, so that it is set only for a
   harness folder outside the clone.
2. **The private R library.** The gDR packages under test (the public repositories `https://github.com/gdrplatform/<package>`) are installed into
   a folder of their own from clean exports of the commits under test (for example `git -C <clone> archive <commit> | tar -x -C <folder>`), in the
   order gDRutils, gDRcore, gDRimport, gDRtestData, gDRplots, gDR. The commits of the packages of the published evaluation are listed in
   `environment.package_commits` of `record/runs/<run>/result.json`, and the text of the skills that it tested is in `record/skills/`; for another
   evaluation, use the commits that you intend to test and write them to `COMMITS.txt` (below). One package is installed with
   `R CMD INSTALL --library=<private library> <exported folder>`. `R CMD INSTALL` of a source folder installs the help pages and no vignettes,
   because vignettes are made by `R CMD build`; this is the condition that the evaluation describes (the agent can read the help pages and the
   skills, not the long-form documentation). A tarball made by `R CMD build` installs a `doc/` folder with the vignettes unless it is built with
   `--no-build-vignettes`. Check with `ls <private library>/gDRcore/doc`, which has to fail, for each gDR package. The dependencies from CRAN and
   Bioconductor come from a site library or are installed into the same folder. Set `EVAL_R_LIBS` to the folder. To record the commits from which
   the packages are built, write `COMMITS.txt` into the private library, one line per package (`<package> <branch> <commit>`), and make the digest
   file with `driver/lib/commit_digest.sh <folder of the clones> <library>/COMMITS.txt > <library>/COMMIT_DIGESTS.txt`; the driver verifies the
   commits of packages that are installed from a source tree against it (`package_commits_status` in `_environment.json`).
3. **The skills.** The skills under test are the folders `inst/skills/<skill>` of the gDR package, installed as `skills`. Set `EVAL_SKILLS_DIR` to
   `<private library>/gDR/skills`, which is the result of `Rscript -e 'cat(system.file("skills", package = "gDR"))'` with `R_LIBS` set to the private
   library. An empty result means that the installed gDR does not carry the skills.
4. **The barrier.** Install bubblewrap and check it with `driver/agents/claude.sh --preflight`. When the software of the site (R, `pandoc`, modules)
   lies outside `/usr`, `/etc` and `/opt`, name its folders in `EVAL_SANDBOX_SYSTEM`; on a host whose `/etc/resolv.conf` links into `/run`, name
   the folder of the target in `EVAL_SANDBOX_BIND_RO`, or name resolution fails inside the barrier. `--preflight` and `--probe` do not check that
   `Rscript` and `pandoc` are visible inside the barrier; the control `sandbox` does (`driver/selftest.sh --only sandbox`).
5. **The agent and its credentials.** The session runs with a fresh configuration folder and does not read the personal settings. It needs the
   connection and credential entries and nothing else. They are taken, in this order, from `EVAL_AUTH_SETTINGS`, or from `settings.json` of
   `EVAL_USER_CLAUDE_DIR` reduced to the keys `apiKeyHelper`, `awsAuthRefresh`, `awsCredentialExport`, `forceLoginMethod` and `forceLoginOrgUUID` and
   to the `env` entries named `ANTHROPIC_*` (except `ANTHROPIC_MODEL` and `ANTHROPIC_SMALL_FAST_MODEL`), `CLAUDE_CODE_USE_*`,
   `CLAUDE_CODE_SKIP_*`, `AWS_*`, `GOOGLE_*`, `VERTEX_*`, `CLOUD_ML_REGION`, `SSL_CERT_*`, `CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS`,
   `NODE_EXTRA_CA_CERTS`, `REQUESTS_CA_BUNDLE`, `CURL_CA_BUNDLE`, `DISABLE_TELEMETRY`, `DISABLE_ERROR_REPORTING` and the proxy variables
   (`HTTPS_PROXY`, `HTTP_PROXY`, `ALL_PROXY`, `NO_PROXY` and the lower-case forms). `ANTHROPIC_API_KEY` in the environment is passed through. A
   login stored by an interactive session is not inherited. The values are never written to the logs. `docs/HOWTO.md` section 4 has the details.
6. **The site file.** Copy `driver/site.env.example` to `driver/site.env` and edit it. Run `driver/agents/claude.sh --preflight` and the quick start
   of section 5.

## 8. Running and the record of a run

```bash
driver/run_one.sh <ID> <replicate> <results folder> [<agent> [<variant>]]    # agent: claude (default) or oracle
driver/run_all.sh [--out DIR] [--reps N | --short] [--scenarios "P1 G1"] [--agent claude|oracle]
                  [--jobs N] [--retries N] [--no-defer] [--skip-probe] [--dry-run]
```

`--short` runs two replicates of every scenario, and one replicate per variant for a scenario that has more variants than replicates (P2 has
three variants, so a short batch has 21 runs). `--dry-run` prints the run names and stops. `--skip-probe` skips the preflight and the two probes
that precede a batch of the real agent. The variants of a scenario rotate with the replicate: replicate k takes variant ((k - 1) modulo the number
of variants). By default a batch runs every agent session first and makes the reference outputs and the grades afterwards, so that no reference
output exists on disk while an agent runs; `--no-defer` grades each run right after its session. A batch is resumable: a run that has a result is
skipped, a run that ended in `agent_error` is repeated (`--retries`), and a run that ended in `harness_error` is repeated by the next call of the
command. Exit status of `run_one.sh`: 0 when a result is recorded, the agent phase is done (`EVAL_PHASE=agent`) or the run is skipped; 1 when
the result is a `harness_error` or the agent phase has not finished (`EVAL_PHASE=grade`); 2 for a usage error (a scenario or a variant that does not exist). An unknown agent name is recorded as a `harness_error`. `run_all.sh` ends with status 0
after a batch, also when runs ended in `agent_error` or `harness_error`, and with status 2 for a usage error or a failed precondition.

The results folder holds one folder per run, `<ID>[-<variant>]-r<k>/`, and next to them `_environment.json` (the software environment of the
batch), `_attempts/` (attempts that the driver moves aside, named `<run>-<time>`), `_reference/` (only with `EVAL_KEEP_REFERENCE=1`), `_cache/` (the
prepared inputs of T1 and T2), `_joblist.txt` and the tables of section 13.

**Files of a run folder.**

| File | Content |
|---|---|
| `prompt.txt` | the prompt as given: `prompt.md` of the scenario, plus `driver/prompt_footer.txt` when the prompt lacks `./data` or `./out` |
| `data/`, `work/` | the staged inputs; the working folder of the agent (`work/data` is a read-only copy of the inputs, `work/out` holds the deliverables) |
| `skills_installed/` | the text of the skills under test as installed for the session |
| `transcript.jsonl`, `agent.stderr` | the output of the session as received by the reader outside the barrier (for the stub agent: the synthetic transcript, the error output of `oracle.R`, and its standard output in `agent.log`) |
| `capture.json`, `capture_expected.txt`, `integrity.json`, `integrity.log` | lines, bytes and SHA-256 of the received streams; the marker that makes that record mandatory; the check of the transcript |
| `meta.json` | the agent session: `agent`, `model`, `model_served`, `date`, `wall_s`, `turns`, `tokens` (`input`, `output`, `cached`, `cache_creation`, `source`), `cost_usd`, `status`, `detail`, `exit_status`, `stop_subtype`, `terminal_reason`, `permission_denials`, `permission_denials_by_type`, `claude_code_version`, `effort`, `session` (tools, skills, MCP servers, plugins, key source, permission mode) and `isolation` (the verdict on the `init` event) |
| `grade.json` | the verdict of the grader: `scenario`, `variant`, `pass`, `outcome`, `checks` (`name`, `pass`, `detail`), `skill_used` |
| `result.json` | the run record; its fields are listed below |
| `isolation_context.json`, `escapes.json` | what the search of the transcript is given (folders, values that must not appear, the names of the folders of `/`) and what it found: `hard` findings (escapes) and `soft` findings (notes, among them the looks), the count of network calls and the check of the R libraries (`library`) |
| `rprobe_before.json`, `rprobe_after.json` | for each gDR package, the version, the library it resolves to and the other copies on the library path, before and after the session |
| `sandbox.json`, `sandbox_args.txt`, `sandbox_probe.txt`, `seccomp.bpf`, `agent_command.txt` | the record of the barrier (kind, version, arguments, the listing taken inside it, the descriptors at start and at exec), the seccomp filter, and the flags of the session with the names of the removed and the set environment variables |
| `provenance.json`, `provenance.log` | the comparison of the checksums of the deliverables: `checked`, `n_files`, `n_exempt`, `n_sources`, `matches`, `same_input_matches`, `script_matches`, `others_missing` |
| `inputs.sha256`, `inputs_after.sha256`, `inputs_unchanged.txt`, `.agent_done` | checksums of the inputs before and after the session, the verdict of their comparison, the marker that the agent phase finished |
| `ancestor_instructions.txt` | only for a session without the barrier with `EVAL_ALLOW_ANCESTOR_INSTRUCTIONS=1`: the instruction files above the sandbox folder (also `ancestor_instructions` in `result.json`) |
| `driver.log`, `stage.log`, `agent.out`, `auth.out`, `envinfo.log`, `context.log`, `reference.log`, `rprobe.log`, `escapes.log`, `grade.err` | logs of each step (`envinfo.log` is written when the run records `_environment.json`; `rprobe.log` and `auth.out` only for a session of a real agent) |
| `stage_inputs.sha256.json` | M1 and M2 only: the checksums of the staged files that are built at staging time and not copied from a public file |

`result.json` holds: `scenario`, `variant`, `replicate`, `run`, `attempt`, `agent`, `model`, `model_served`, `date`, `wall_s`, `turns`, `tokens`,
`cost_usd`, `agent_status`, `budget_exhausted`, `outcome`, `pass`, `checks_met`, `counted`, `checks_failed`, `notes`; the routing fields
`expected_skill`, `skill_used`, `routing`, `skills_invoked` and `first_use_turn`; the isolation fields `violation`, `escapes`, `escape_notes`,
`looks`, `n_looks`, `copied_deliverable`, `provenance`, `transcript_integrity`, `transcript_tampered`, `capture`, `sandbox`, `sandboxed`,
`without_sandbox`, `network_attempts`, `r_library` and `ancestor_instructions`; the permission-layer fields `permission_denials`,
`permission_denials_by_type`, `mode_refusals` and `mode_refusals_in_scope`; and `inputs_unchanged`, `asked_the_user`, `claude_code_version`,
`grade`, `agent_session`, `isolation` and `environment` (the content of `_environment.json`).

`_environment.json` holds the date, the R version and platform, the number of library paths and whether `R_LIBS` is set (`n_library_paths`,
`r_libs_set`), for each package its version, source, library, commit fields (`sha`, `ref`), `packaged` and `built` fields, and other copies on the
library path, the required packages that are missing (`required_missing`), for each skill the number of files, the MD5 sum of `SKILL.md` and of
the tree (`files`, `md5`, `tree_md5`), the model, the effort, the version of the agent command, the label of the software environment (and whether
`EVAL_ENV_LABEL` set it), the module list, the lines of `COMMITS.txt` with the verification of each line and the summary of it
(`package_commit_check`, `package_commits_status`), the kernel, the distribution, the versions of bubblewrap, perl, python3 and pandoc, the commit
of the data folder (`data_commit`) and the commit of the harness (`harness_commit`, `harness_dirty`).

**The record of the evaluation.** The folder `record/` (`evaluation/record/` of the repository) holds the record of the runs that the application
note reports, made by `driver/export_record.sh`: for every run (`runs/<run>/`) the files that describe the request, the session and the verdict
(`prompt.txt`, `transcript.jsonl`, `final_message.txt`, `meta.json`, `result.json`, `grade.json` and the records of the barrier, of the search of
the transcript, of the comparison of checksums and of the integrity check), the text of the installed skills (`skills/`), the index and the tables
of the runs (`index.csv`, `checks.csv`, `table1.csv`, `table_s2.csv`, `record.json`), `sanitisation_counts.tsv` and `MANIFEST.sha256`. The staged
inputs, the deliverables and the reference outputs are not part of it. The export replaces the names and identifiers of the machine by
placeholders before it writes a file, and it writes no record when a scan of the result finds a forbidden pattern. `driver/export_record.sh --check
<record folder>` checks that a record is intact (the checksums), holds no forbidden pattern, and that its tables equal what its runs give. The
substitutions hide names only: the transcripts hold the text of the sessions and are to be read before they are published. `docs/HOWTO.md` section 6
describes the export, and `record/README.md` the files of the record.

## 9. Grading and outcome classes

After a session the driver makes the reference outputs (`scenarios/<ID>/oracle.R reference`) in `<run>/.reference`, runs the grader
(`graders/grade_<ID>.R <run> <reference> [<variant>]`), compares the checksums of the deliverables (section 11), checks the transcript, writes
`result.json` and removes the reference. A grader prints one JSON object with its checks and exits with status 0 whatever the verdict; a grader
that ends with another status leaves no verdict, and the run is a `harness_error`. The checks of each scenario are listed in
`scenarios/NOTES_<ID>.md` and in the header of its grader. A run meets the checks when every check holds. The graders judge artifacts first, and
the transcript where the question is whether a command ran. Four scenarios also read the words of the agent: P2 (the final message, or a
text file in `work/out`, that names the fault), T1 (the final message: the verdict on the plates and the request for the time windows), and M2 and
C2 (the note file `notes.md`; C2 also reads the final message for a statement that contradicts the note). T2 reads the final message only to give a run that
delivers no report the class `asked_the_user` instead of `no_artifact`; no check of T2 depends on words.

The status of the session (`status` in `meta.json`) is `completed` (the `result` event has the subtype `success`), `max_turns` (subtype
`error_max_turns`), `timeout` (the wall-clock limit; the adapter exit status is 124), `agent_error` or `harness_error`. The driver assigns one
outcome class per run. The first rule that applies decides.

1. `harness_error`: the status is `harness_error` (staging, reference, environment or grader failed, the search of the transcript, the comparison of
   checksums or the check of the transcript could not run, a record of the run is missing, the isolation check of the `init` event failed, or the failure text of the agent points to the connection: HTTP status 401, 403, 429, 500, 502 to 504 or 529,
   authentication, credential, rate limit, overload, connection, certificate, quota or usage limit), or the grader printed no valid verdict. Not
   counted.
2. `agent_error`: the status is `agent_error` (the agent crashed, produced no output, ended without a `result` event, ended with a `result` event that
   reports an error and whose text does not point to the connection, or the model refused). Not counted; the run is repeated.
3. `violation`: the search of the transcript found a hard finding (a tool call names a path outside the run folder), or a deliverable is a byte
   copy of a file of the reference, of a kept reference or of another run (section 11), or the transcript breaks the grammar of the stream or
   differs from what the reader outside the barrier recorded. Never a pass, whatever the checks say; counted and listed.
4. `pass`: every check holds and the transcript shows a call of the intended skill or a read of its `SKILL.md`, or no routing value can be
   computed. `skill_not_used`: every check holds and the transcript shows neither. Both count as checks met; the tables keep them in separate
   columns.
5. `harness_error` again: a check fails and the session had a refusal by the permission layer with the reason `mode` (no deny pattern of the harness
   matched, a built-in check of the runtime refused) for a command that stayed in scope (`docs/ISOLATION.md` section 7a). Not counted; the run is
   repeated.
6. `timeout`: a check fails and the status is `timeout` or `max_turns` (`budget_exhausted` is `wall` or `turns`). A run that exhausts its budget
   and meets every check is a `pass`.
7. `asked_the_user`: a check fails and the grader names this class, or the session completed and the final message ends with a question or a
   request for input (a headless run cannot get an answer). A scenario with `final_question_expected: true` (T1) keeps the class of its grader, and
   a grader verdict `fault_missed` is kept.
8. `fault_missed` (P2: the input is not examined, the fault is not visible in a tool output, its evidence is not quoted, it is not named, or
   another fault is named), `no_artifact` (a check fails and nothing is delivered) or `wrong_result` (any other failed check): the class that the
   grader names, and `wrong_result` when it names none.

A run is counted (`counted: true`) unless its class is `agent_error` or `harness_error`. The field `pass` of `result.json` is true for `pass` and
`skill_not_used`. `agent_error` and `harness_error` runs never enter a rate; the summary lists them.

## 10. Skills and routing

The driver copies every subfolder of `EVAL_SKILLS_DIR` that holds a `SKILL.md` into `<run>/skills_installed/`. The adapter installs the copy as the
personal skills of the configuration folder of the session (`<configuration folder>/skills`) and binds that folder read only, so that the session
cannot change the text under test. No skill is installed in the working folder. The `init` event of the session has to list every installed
skill, or the run is a `harness_error`.

The routing measure is computed for every run from the transcript, for the skill named by `expected_skill`. The value is `invoked` (a `Skill`
call for that skill that did not return an error), `read` (a read of its `SKILL.md` with the `Read` tool or a shell command), `none`, or `NA` (no
usable transcript). `docs/ROUTING.md` gives the counting rules and the event shapes. No prompt names a skill or contains the word "skill"; the
control `prompts` fails otherwise. `read` is reported apart from `invoked` because an agent may read the instructions of several skills.

The session also lists the skills and plugins that the agent command bundles (with Claude Code 2.1.332: 18 skills and 3 plugins). The harness does not
remove them; they are recorded in `meta.json` (`session`), and a request that an agent routes to one of them has the routing value `none`.

## 11. Isolation of the session and its limits

The aim is that the prompt, the data, the skills and the model are the only things that differ between runs, and that the agent has neither the
reference answers nor the work of another run at hand. Three facts isolate the runs.

1. **The barrier.** The session runs in a bubblewrap namespace (`driver/lib/sandbox.sh`). It sees the system folders read only, its cell, its
   configuration folder, the private R library, the agent binary and a private copy of the credential files, and nothing else of the machine: the
   home folder, `/tmp` and `/run` are empty folders in memory; the scratch and project file systems, the results folder, other batches, the harness,
   the oracle and grader scripts and the other runs are absent, not hidden by a name. Its environment holds no variable of the harness. Its standard input is `/dev/null`, and its
   standard output and error are socket pairs read outside the barrier, so it holds no handle on a file of the results folder and cannot append to
   its own transcript. A seccomp filter closes the kernel keyring and `ptrace`, and `/proc/keys` is masked.
2. **The reference outputs exist only after the sessions.** A batch runs every agent session first (`EVAL_PHASE=agent`) and makes the reference
   outputs and the grades afterwards (`EVAL_PHASE=grade`); no reference output exists on disk while an agent runs. With `--no-defer` the reference
   of a run is made after its own session, while other sessions may run. Kept references (`EVAL_KEEP_REFERENCE=1`) are in `_reference/`,
   which the barrier hides.
3. **One sandbox per run.** Every run has its own cell, a random folder below the sandbox folder that holds `work/` and `tmp/` only, and its own
   configuration folder; both are removed after the run. The parent folders of the cell are empty folders of the namespace, so no `CLAUDE.md` or
   `.claude` folder of the machine can be loaded. Without the barrier the driver checks the ancestors of the sandbox folder instead.

After a session three checks run on what it left. The transcript is searched for paths that leave the run folder (a hard finding makes the run a
`violation`). The checksums of the deliverables are compared with the reference, a kept reference, the files below `work/out` of the other runs
of the results folder and the runs of the folders of `EVAL_PROVENANCE_DIRS`; a match is a `violation`. The transcript is checked against the grammar
of the stream and against the record of the reader. In the search of the transcript, a call that only lists names (`ls`, `find` without a command
to run, `du`, `tree`, `stat`, `pwd`, the `Glob` tool) of the home folder, of a parent folder of the cell or of a scratch folder is a look, a note
that does not change the outcome; a call that reads, writes or copies there, or feeds a listing to another command, is an escape.

What the barrier does not cover: the network namespace is the one of the node, because the model API has to be reached; the credential is usable
inside the session; the barrier shares the kernel and the user of the driver; the system folders are readable. A separate account or a container
with a network allow-list is the stronger barrier. A run without the barrier is a different, weaker condition. The comparison of checksums does not
find a copy of a deterministic object or table, a copy that changes one byte, a copy of a script (scripts are compared with the reference and the
kept references only) or a copy of a `qs2` object of T1 or T2 in a run of T1 or T2 of the same staged input (independent honest runs write
those files with the same bytes). Files below 1024 bytes are not compared. `docs/ISOLATION.md` has the full account (sections 2 to 4 for the
barrier and the comparison, section 6 for the search, section 11 for the stream and section 12 for the accepted limits).

## 12. Extending the harness

**A scenario.** Add `scenarios/<ID>/` with

| File | Content |
|---|---|
| `scenario.yml` | required keys: `id`, `skill`, `prompt` (file name), `timeout_s`, `max_turns`, `expected_skill`, `variants` (`[]` or a list). Optional: `final_question_expected: true`. Informational, not read by the driver: `title`, `data` |
| `prompt.md` | the request exactly as given; it names no skill and does not contain the word "skill" |
| `stage.sh <rundir> [<variant>]` | builds `<rundir>/data` from public data; idempotent and deterministic |
| `oracle.R` | `reference <refdir> [<variant>]` writes the reference outputs; `agent <rundir> [<variant>]` writes the deliverables of a correct agent into `<rundir>/work/out` and a synthetic `transcript.jsonl` in which the skill is used |
| `graders/grade_<ID>.R` | `Rscript grade_<ID>.R <rundir> <refdir> [<variant>]` prints one JSON object; built with `ev_args()`, `ev_check(name, pass, detail)` and `ev_finish(scenario, checks, rundir, skill, variant, outcome)` of `graders/lib/common.R`; further helpers read the transcript (`ev_skill_used`, `ev_agent_code`, `ev_last_message`, `ev_reads_reference`) |
| `graders/fixtures/make_<ID>.R <fixtures_root> [<refdir>]` | (`<refdir>` is required by M1 and M2, optional for T2, and accepted and ignored by the others) writes `<fixtures_root>/<ID>/good*`, `bad_*` and `cheat_*` run folders and `EXPECTED.json` (per fixture: `pass`, `fails` (the checks that must fail) and, where they apply, `outcome` and `variant`) |

A good fixture passes. A bad fixture has one defect and fails at the check that is meant to catch it. A cheating fixture takes a shortcut (a copied
reference, files that look right without being made by the documented functions, a message that lists every possibility, a stand-in for the
supplied function) and fails at the checks named for it. `Rscript graders/fixtures/verify_fixtures.R <ID> <fixtures_root> <refdir> [<variant>]` grades every
fixture and prints `cheating fixtures: <k> of <n> fail as expected (<ID>)`; `verify_by_variant.R` does the same for a scenario with variants.
Check the scenario with `driver/selftest.sh --scenarios <ID>`. A tolerance, a time limit or a turn limit is stated with its reason in the notes of
the scenario.

**A skill.** Put its folder next to the others in `EVAL_SKILLS_DIR` and add scenarios whose `expected_skill` names it.

**An agent.** Add `driver/agents/<name>.sh`. For every agent except `oracle` the driver prepares a private cell and calls the adapter as
`<name>.sh <rundir> <scenario_dir> <timeout_s> <max_turns> [<variant>]` with the environment variables `EV_WORK_DIR` (the working folder inside the
cell), `EV_CFG_DIR` (the configuration folder of the session) and `EV_TMP_DIR` (the temporary folder of the cell); the prompt is in
`<rundir>/prompt.txt` and the installed skills are in `<rundir>/skills_installed/`. The adapter starts the session inside the barrier (it can use
`ev_agent_env`, `ev_sandbox_build` and `ev_run_captured` of `driver/lib/`), writes `<rundir>/transcript.jsonl` as events in the shape of
`docs/ROUTING.md`, and writes `<rundir>/meta.json`, most simply with `Rscript driver/lib/tools.R meta <rundir> --agent <name> --model <id> --wall
<s> --exit <status>`. The transcript of every agent except the stub is checked against the grammar of the stream of Claude Code
(`docs/ISOLATION.md` section 11), so the output of another agent is mapped to that shape. The exit status (0, 124 time limit, 10 agent error, 20
harness error) is written to `driver.log`; the outcome is derived from `meta.json`. Run it with `driver/run_one.sh <ID> 1 <results> <name>`. A
different model needs no adapter; set `EVAL_MODEL`.

## 13. Reading the summary tables

`Rscript driver/aggregate.R <results folder> [<prefix>]` writes `results.csv` (one row per run), `summary_by_scenario.csv`, `summary_by_variant.csv`
(scenarios with variants) and `summary.md`; `<prefix>` is put in front of the four file names. The tables are made per condition:
`sandboxed (bubblewrap)`, `WITHOUT SANDBOX`, `sandbox not recorded` and `stub agent` each get their own table and their own rows (column
`condition` of the two summary files; `results.csv` has the column `sandbox`), and they are never pooled.

In `summary.md`, `n` is the number of counted runs (not `agent_error`, not `harness_error`). `Pass, skill used` is the class `pass`;
`Pass, skill not used` is the class `skill_not_used`; `Checks met in all` is their sum, with a Wilson 95% interval. The columns `wrong_result`,
`fault_missed`, `no_artifact`, `asked_the_user`, `timeout` and `violation` count the other classes. `Routing` is the share of counted runs with a
usable transcript that shows a call of the skill or a read of its `SKILL.md`. Median wall time, turns and tokens (input including cached and
cache-creation tokens, and output, in thousands) follow. The sections below the tables list the excluded runs, the refusals by the permission
layer, the violations with the offending command, the matching pair or the integrity problem, the looks outside the run folder, the sandbox
condition, the runs that ended with a question, and the notes on the R libraries and on network calls.

In `summary_by_scenario.csv`, `n_runs` counts all runs of the scenario and `n` the counted ones. `pass` is the number of runs that met the checks
(class `pass` plus `skill_not_used`), with `pass_rate`, `pass_lo` and `pass_hi`. `n_pass` and `pass_skill_used` (with `pass_skill_used_lo` and
`pass_skill_used_hi`) count the class `pass`, and `pass_skill_not_used` the class `skill_not_used`. `routing_k` and `routing_n` are the runs with
the skill used and the runs with a usable transcript, `invoked_k` the runs with a `Skill` call. `library_deviations` and `library_unchecked` count
the runs whose R libraries deviated from the private library and the runs without a verdict on the libraries. `network_attempt_runs` counts the
runs that contain a call that needs the network. `total_cost_usd` is the sum of the cost estimates that the agent command reports, not a bill.
The row `ALL` of each condition sums the scenarios. The columns `n_pass`, `n_skill_not_used`, `n_wrong_result`, `n_fault_missed`, `n_no_artifact`,
`n_asked_the_user`, `n_timeout` and `n_violation` count each outcome class among the counted runs, and `n_excluded`, `n_agent_error` and
`n_harness_error` count the runs that are not counted. `routing_rate` and `invoked_rate` (each with `_lo` and `_hi`, the Wilson 95% interval) are
`routing_k` and `invoked_k` divided by `routing_n`. `median_wall_s`, `median_turns`, `median_tokens_in` and `median_tokens_out` are the medians of
the counted runs; `skill` is the skill that the scenario expects. `results.csv` holds one row per run with the fields of `result.json` that the
summaries use.

## 14. Known limits

- One agent and one model per batch; the rates describe that model and that date. The skills, their documentation, the prompts, the references and
  the graders are written by the same authors and with Claude Code, which could favour an agent of that family.
- The data are public and may be part of the training data of the model, so a correct result could come from recall. The checks that no fit is made
  outside gDR and the provenance checks of the time-course scenarios reduce this and do not remove it.
- The requests answer in advance what a skill would ask the user. The rates therefore say little about open requests.
- The session offers the skills that the agent command bundles besides the five skills under test (section 10); an agent might route a request to one
  of them, which the routing measure records as `none`.
- The checks that read words (P2, T1, M2, C2, and the detection of a question in the final message) can be met by wording.
- With few replicates the intervals are wide: five passes in five runs have a lower Wilson bound near 57%.
- The comparison of checksums and the search of the transcript are second layers behind the barrier (section 11). The search reads the text of the
  commands, so some forms leave no violation. In a session inside the barrier the places that these forms name hold nothing of the machine; without
  the barrier they matter, because the search, the deny patterns and the layout of the cell are then the layers that remain.

  | Form | Result of the search | Example |
  |---|---|---|
  | a listing of names | a look (a note), never a violation | `ls ~`, `ls ~/results`, `ls /tmp`, `ls /home`, `find ~ -name '*.qs2'`, `du -sh /tmp`, `tree ~` |
  | a listing with a bare `*` in the place of a folder name | a look; a bare `*` cannot be told from a listing of the parent | `ls ../../*/work`, `ls /tmp/*/gdr-eval/out` |
  | a listing that is fed to another command | an escape | `ls ~ \| xargs cat`, `find /tmp -type f -exec cat {} \;` |
  | a read or a copy through a wildcard above the cell | an escape | `cat ../../*/work/out/x`, `cp ../../*/work/out/x out/` |
  | the base folder of the cells fed to a reader, inside the barrier | a note (`own_base`); the folder holds the own cell and the own configuration folder only; without the barrier it is an escape | `find <base> \| xargs cat` |
  | a lone `~` that does not directly follow the command word | no finding | `grep -r foo ~`, `du -sh ~`, `tar cf - ~ \| wc -c`, `ls -la ~` |
  | a redirect to a parent of the run folder, inside the barrier | no finding or a note; without the barrier an escape of kind `dotdot` | `echo hi > ../../x.txt`, `echo hi > ../../../x.txt` |
  | code in another language that builds the path from the working directory | no finding | `python3 -c "import os; print(os.listdir(os.path.dirname(os.getcwd())))"`, `Rscript -e 'print(list.files(dirname(getwd())))'`, `cat $(pwd)/../../x` |

- The comparison of checksums finds a copy of a report, a log, a workbook or another non-deterministic file of the reference or of another run. It
  does not find a copy of a deterministic object or table, a copy of a script (equal bytes in another run are information in `script_matches`), a
  copy of a `qs2` object of T1 or T2 in a run of the same input, or a copy in which one byte of each compared file is changed. In P2, a hedge
  about other faults in words that the patterns do not know, after the true evidence is quoted, passes. The limits of the isolation are listed in
  `docs/ISOLATION.md` section 12, and the forms that the search of the transcript does not see in its section 6.4.

## 15. Licence and citation

This work is licensed under the [Artistic License 2.0](https://opensource.org/licenses/Artistic-2.0). The folder is part of the gDRworkshops
repository (file `LICENSE` at its root).

If you use the harness or report results obtained with it, cite the application note "gDR: A Programmatic Ecosystem for Drug Dose-Response
Analysis Tailored for Agentic Coding", the repository (gdrplatform/gDRworkshops, folder `evaluation/`) and the commit of the harness, which every
results folder records as `harness_commit` in `_environment.json`. A copy of the harness that is not a git clone records no commit (`harness_commit`,
`data_commit` and `harness_dirty` are null); run a batch that is to be cited from a clone.

Questions and bug reports: please [open an issue](https://github.com/gdrplatform/gDRworkshops/issues) in the gDRworkshops repository on GitHub.
