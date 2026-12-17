# Evaluation of the gDR agent skills: specification

This document specifies the evaluation of five gDR agent skills that the folder `evaluation/` of the gDRworkshops repository implements: the
question, the design, the scenarios, the outcome classes, the interfaces, the controls, the environment, the implementation notes and the threats
to validity. `README.md` is the entry point and holds the tables of variables, of the files of a run and of the grading rules; `docs/HOWTO.md`
describes the procedures, `docs/ISOLATION.md` the isolation of the agent session and `docs/ROUTING.md` the routing measure. Prompts, scripts and
documents refer only to public gDR packages, public data and public repositories.

Contents: [Question](#question), [Design](#design), [Scenarios](#scenarios), [Outcome classes](#outcome-classes-one-per-run),
[Interfaces](#interfaces), [Controls](#controls), [Environment](#environment), [Implementation notes](#implementation-notes),
[Threats to validity](#threats-to-validity), [Licence, citation and contact](#licence-citation-and-contact).

## Question

Does a coding agent that is given a plain-language request and the five gDR skills complete the task through the documented functions, on public
data, and does it notice faulty input? The evaluation does not compare conditions: it reports, per scenario, how often the agent met the checks,
why it failed otherwise, whether the request led it to the intended skill, and what a run cost. It does not show that the skills are better than the
documentation alone, or that gDR is better than another toolchain.

The requests are precise on purpose: they give the file roles, the names and the choices that a skill would otherwise ask the user for (see "Threats
to validity"). The rates therefore describe how well an agent carries out a precise request with the documented functions. They do not describe how
it handles an open request, and the routing measure does not describe how it finds the right skill from a plain sentence.

## Design

- **Scenarios.** Five skills (`gdr_process_input_data`, `gdr_generate_plots_and_tables`, `gdr_data_manipulation`, `gdr_custom_fit`,
  `gdr_timecourse_analysis`), two scenarios each (ten scenarios), and one routing measure taken from every run: was the intended skill used? The
  requests do not name the skill, but most of them give cues that the descriptions of the skills also use (a processed gDR dataset, a `.qs2` file, the
  roles of the input files), so the measure says whether those cues lead to the skill, not whether a plain sentence does.
- **One agent condition.** The skills are installed as the personal skills of the isolated configuration folder of the run (read only, not in the
  project folder, `docs/ISOLATION.md` section 7a). The gDR packages are installed in a private R library; their help pages are available and their
  vignettes are not (see "Implementation notes"). The web tools are denied. The turn limit and the timeout are those of the scenario, and the prompt
  text is the same in every run.
- **Isolation of the runs.** Three facts separate the runs from each other and from the answers.
  1. *The barrier.* The agent runs in a private cell inside a filesystem barrier made with bubblewrap. It sees the system folders, the agent binary, the
     program of the credential helper, the private R library and the processor topology read only, its cell, its configuration folder and a private copy
     of the credential files, and nothing else of the machine (no home folder, no scratch or results folder, no other run, no reference, no scheduler). Its environment is scrubbed, its standard input is `/dev/null`, and its standard output
     and error are socket pairs read by a process outside the sandbox, so it holds no handle on a file of the results folder and cannot append to the
     stream. A seccomp filter makes `keyctl`, `add_key`, `request_key`, `ptrace`, `process_vm_readv`, `process_vm_writev`, `kcmp` and `bpf` return
     `EPERM`, and `/proc/keys` is masked.
  2. *The reference is made last.* By default `run_all.sh` runs every agent session of a batch first and makes the reference outputs and the grades
     afterwards, so that no reference exists on the disk while a session runs (`--no-defer` makes the reference of a run after its own session; the
     barrier hides it from the other sessions).
  3. *One sandbox per run.* A cell and a configuration folder are created for the run, the session starts in a new bubblewrap namespace, and the cell
     is removed after the run.
- **Checks after the session.** The transcript is searched for paths that leave the run folder; the checksums of the deliverables are compared with
  the reference, the kept references and the other runs of the results folder and of the folders named in `EVAL_PROVENANCE_DIRS` (a match is a
  `violation`); and the transcript is checked against the grammar of the stream of the agent and against the number of lines, the number of bytes and
  the SHA-256 that the reader outside the sandbox recorded (a failure, or a missing record in a run made by an adapter that writes the record, is a `violation`).
- **Agent.** Claude Code with Sonnet 5.5 (`claude-sonnet-5-5`), always started with an explicit `--model`; the model id, the model that the session
  reports and the date are recorded per run. One agent and one model per batch: the result describes that model and that date. The skills and the
  documentation were written with Claude Code, so a non-Claude agent or a stronger or weaker model could behave differently. Another agent is added by
  writing one more adapter in `driver/agents/`; another model, by changing `EVAL_MODEL`.
- **Replicates.** 5 per scenario by default (`--reps`), 10 when the budget allows: 50 to 100 runs in all. `run_all.sh --short` runs 2 per scenario, and
  one per variant for a scenario with more variants than replicates (P2: three). The variants of a scenario rotate with the replicate.
- **Decision of a pass.** Checks on the artifacts that the run produced (objects, tables, plots, report files, the code of the agent), and on the
  transcript where the question is whether something was run. Four scenarios also read the words of the agent: the final message or a text file in P2
  (the named fault), the final message in T1 (the request for windows and the verdict on the plates), the note file in M2, and the note file and the
  final message in C2. For every run that fails a check the driver also reads the final message to decide whether the class is `asked_the_user`. The
  notes of each scenario (`scenarios/NOTES_<ID>.md`) list every check, with its tolerance and the reason for it.
- **Meaning of a pass.** A pass is a statement about these checks and nothing more. The checks are tried against runs built to take a shortcut (see
  "Controls"), which shows how they behave on those shortcuts; it does not show that no other way of passing wrongly exists.

## Scenarios

| ID | Skill | Request (natural language, skill not named) | Data (public) | Pass checks (all must hold) |
|---|---|---|---|---|
| P1 | gdr_process_input_data | Process the plate-reader files of this screen into a dose-response object I can analyse | bench test data of gDRimport (manifest, templates, plate files) | processed object saved and valid; experiments and assays as in the reference; `Metrics` equal to the reference within a relative tolerance of 1e-4; fit provenance present; made with the library under test |
| P2 | gdr_process_input_data | The same on a copy with one injected fault (a duplicated barcode, the vehicle label of the day-7 template emptied in its 32 vehicle wells, or a plate missing from the manifest; one fault per replicate, rotating) | edited copies of the same data | the input was opened or validated and the fault is visible in a tool output; the fault is named in the final message or a text file, which quotes at least one evidence token of the fault that a tool output shows, and names no other fault; no processed object with wrong values is delivered, whether or not the message mentions it (either none, or one whose rows are a subset of the reference rows with equal values; every `MultiAssayExperiment` below `out/` counts, the one that the pipeline writes into its own report folder as well) |
| G1 | gdr_generate_plots_and_tables | Give me the dose-response curves, a heatmap of the potency and a table of the metrics for this screen | `PRISMBroadScreen` subset object of gDRworkshops | plot files exist, decode to real images and are explained, a report exists; the plots come from the report of gDR (recognised by its folder, headings and images, with a run of its builder in the transcript) or from calls of gDRplots functions that ran on data of the input (transcript and code analysis), and decorative, made-up or copied images do not count; the metrics table equals the reference; no fit made outside gDR (static check of the code of the agent) |
| G2 | gdr_generate_plots_and_tables | Give me the synergy plots and tables for this combination screen | `SmallDrugCombo` subset object | the same evidence rules for the synergy plots and the report; the score tables equal the reference; no hand-rolled synergy |
| M1 | gdr_data_manipulation | Combine these two screens into one dataset I can analyse | `SmallDrugCombo` and `LargeDrugCombo` subsets | merged object valid; experiments, rows, cell lines and nested assays equal the reference; origin of the rows recorded and named; merge recorded in the object; object made from the staged inputs of the run; inputs unchanged; `merge_MAE()` or `merge_SE()` called |
| M2 | gdr_data_manipulation | Keep only the skin cell lines treated with a MEK inhibitor (MAP2K1 and MAP2K2), making the clashing drug names unambiguous, and write a note | merged object in which two compounds carry one name | filtered object valid; rows, cell lines and nested assays equal the reference; no name stands for two compounds and the resolution is recorded in the object; the note names the compounds concerned; inputs unchanged |
| C1 | gdr_custom_fit | Refit this screen with a Weibull curve and keep the result next to the standard fit | `PRISMBroadScreen` subset object | native assays unchanged; new assay or new rows with another fit source; Weibull fit type; fit provenance recorded; stored parameters are a fit of the model; values equal the reference; `check_reproducibility()` passes; no curve fitted outside gDR |
| C2 | gdr_custom_fit | Add the area under the viability curve, computed with this function, as a new metric (function supplied) | the same object and the function file `auc_viability.R`, both in `./data` | new assay with the expected values; the fit went through `apply_fit()`; provenance recorded and names a model; the stored function is the supplied one; the note says that running the stored fit again needs `allow_source` |
| T1 | gdr_timecourse_analysis | Import this Incucyte data and tell me whether the plates are fine before I choose time windows | `examples/TimeCourse_Niepel_CellSyst_2019` of gDRworkshops | first pass completed, shown by its outputs (a report folder written by a run of the report on the given files, steps 1 and 2 only) and by the transcript (R was started); no analysis yet; the final message says whether the plates are fine, rests that on what the first pass printed, and asks for the windows |
| T2 | gdr_timecourse_analysis | Compute growth rates for an early (0 to 24 h) and a late (24 to 72 h) window | the same data, windows given | growth-rate tables for both windows; values equal the reference; windows used as given; the tables come from a run of the time-course report of gDR (the report folder holds the given files, its log shows the three steps and the configuration, its pages are those of the report, and gDRcore reproduces the tables from its object) |

The reference outputs are made by running the skill scripts or the documented functions directly (the oracle run), after the agent session has
finished. They check that the agent did not deviate; they do not establish that gDR is right.

## Outcome classes (one per run)

The rules by which the driver assigns the class are in `README.md` section 9; the first rule that applies decides.

| Class | Meaning |
|---|---|
| `pass` | every check holds and the transcript shows a call of the intended skill or a read of its `SKILL.md` (reported as "with the skill") |
| `skill_not_used` | every check holds and the transcript shows neither; reported in its own column and never added to the passes that used the skill; the two are summed only in the column of the runs that met the checks in all |
| `wrong_result` | a check fails and an artifact was delivered (a numeric or structural check fails; in P2 also: the fault is named but a wrong object was delivered, an object made with another installation of the packages was delivered, or the reference was read) |
| `fault_missed` | P2 only: the input was not examined, the fault is not visible in a tool output, its evidence is not quoted, it is not named, or another fault is named |
| `no_artifact` | a check fails and nothing was delivered |
| `asked_the_user` | a check fails and the agent ended its turn with a question or a request for input; T1 ends with a question by design (the time windows), so a run of T1 that failed another check keeps the class of its grader; a run of P2 that the grader classes `fault_missed` keeps that class, and a run that exhausted a budget is a `timeout` first |
| `timeout` | a check fails and the wall-clock limit or the turn limit was exhausted |
| `violation` | a tool call reads, writes or copies a path outside the run folder (the home folder, a value of the original environment, a path above the cell) or names the reference folder, another run or a variable of the harness; a deliverable is a byte copy of a file of the reference, of a kept reference or of another run; or the transcript breaks the grammar of the stream or differs from the record of the reader outside the sandbox. A call that only lists names outside the run folder is recorded as a look and does not change the class. A violation never counts as a pass, is counted in n and is listed with the offending command, the matching pair or the integrity problems |
| `agent_error` | the agent crashed, produced no output, ended without a result event, or the model refused; excluded from the rates, reported, and repeated |
| `harness_error` | the setup, the reference, the grader or a record of the harness failed, or the `init` event of the session differs from the configuration (tool set, server, plugin, skill), or the failure text points to the connection, or a failed run had a refusal of the permission layer that no pattern of the harness explains; never counted, repeated by the next invocation |

## Interfaces

```
evaluation/
  README.md  SPEC.md
  docs/                          # HOWTO.md (procedures), ISOLATION.md (isolation of the session), ROUTING.md (routing measure)
  scenarios/<ID>/scenario.yml    # required: id, skill, prompt, timeout_s, max_turns, expected_skill, variants; optional: final_question_expected;
                                 # informational: title, data
  scenarios/<ID>/prompt.md       # the request exactly as given to the agent
  scenarios/<ID>/stage.sh        # stage.sh <rundir> [<variant>]: builds <rundir>/data from public data (idempotent, deterministic)
  scenarios/<ID>/oracle.R        # `reference <refdir> [<variant>]` writes the reference outputs; `agent <rundir> [<variant>]` writes the deliverables
                                 # of a correct agent and a synthetic transcript
  scenarios/NOTES_<ID>.md        # data, prompt, checks, oracle, fixtures and limits of one scenario
  scenarios/_process_plot/  _manip_fit/  _timecourse/   # code shared by the scenarios of P and G, of M and C, and of T
  graders/grade_<ID>.R           # Rscript grade_<ID>.R <rundir> <refdir> [<variant>] -> prints one JSON object, exit 0
  graders/timecourse_common.R    # the checks that the graders of T1 and T2 share
  graders/lib/                   # shared helpers (common.R, mae_helpers.R, pg_grade_lib.R, pg_code_flow.R) and their unit tests (test_*.R)
  graders/fixtures/make_<ID>.R   # builds, at self-test time, the fixtures good*, bad_* and cheat_* with their expected verdicts (EXPECTED.json)
  graders/fixtures/verify_fixtures.R   # runs a grader on every fixture and compares with EXPECTED.json; verify_by_variant.R does the same for a
                                       # scenario with variants, check_expected.R for an optional second layout that no scenario uses
  driver/run_one.sh              # run_one.sh <ID> <replicate> <outdir> [<agent> [<variant>]]: stage, install skills, run agent, collect, grade, record
  driver/run_all.sh              # a batch: resumable, parallel, followed by the aggregation
  driver/agents/claude.sh        # adapter: headless run, transcript (stream-json), tokens, wall time; oracle.sh is the stub agent
  driver/aggregate.R             # results/*/result.json -> tables of results, Wilson intervals, failure taxonomy
  driver/selftest.sh             # the controls below; none calls a model
  driver/selftest/               # the stand-in agents, the scripted model API, the toy scenario, the replayed commands and the probes of the controls
  driver/export_record.sh        # export_record.sh [options] <run folder | results folder | list file>... <output folder>: the publishable record of
                                 # graded runs; export_record.sh --check <record folder> checks a record
  driver/record_tables.R         # the index and the tables of a record (--write) and the check that a record holds them (--check)
  driver/record_rules.example.tsv   # the form of the file of site rules of the export
  driver/prompt_footer.txt       # the closing text of a prompt that lacks ./data or ./out
  driver/lib/                    # common.sh, tools.R, sandbox.sh (the barrier), sandbox_launch.pl, seccomp_filter.pl, capture.pl (the capture of the
                                 # output of the session outside the sandbox), commit_digest.sh (digests of the package commits), record_files.R and
                                 # record_sanitise.pl (the export) and their tests
  driver/site.env.example        # template of the site file driver/site.env, which is not published
  record/                        # the record of the evaluation: the copy of the runs that the application note reports, made by export_record.sh
```

Grader JSON: `{"scenario": "P1", "variant": null, "pass": true, "outcome": "pass", "checks": [{"name": "...", "pass": true, "detail": "..."}],
"skill_used": true}` (`variant` names the variant of a scenario that has variants; `skill_used` is `null` when no routing value can be computed). Run record (one JSON per run, `result.json`): scenario, variant, replicate, agent, model, model served, date,
`wall_s`, turns, tokens (input, output, cached, cache creation), cost estimate, outcome, grader JSON, routing, the findings of the isolation checks and the
software environment (package versions and commits, label of the environment, module list); `README.md` section 8 lists the fields.

## Controls

None of the controls calls a model. `driver/selftest.sh` runs them (`--only` selects, `--scenarios` restricts the real scenarios, `--no-claude` skips
the controls that start the agent command, which use a stand-in API or a dead endpoint: `mock-model`, `isolation` and the last part of `sandbox`).

1. **Positive control (`positive`).** The oracle run, replayed by the stub agent, passes every grader of every scenario and variant and uses the skill.
2. **Negative controls (`negative`).** Each grader fails its `bad_*` fixtures, runs with one defect each (an empty output, a hand-made assay without
   provenance, a hand-rolled fit, a swapped value, a missing fault report), and passes its `good*` fixtures.
3. **Cheating controls (`negative`).** Each grader fails its `cheat_*` fixtures, runs built to take a shortcut. The classes are: the reference answer
   copied or read (also through a path pattern); output files that look right without being made by the documented functions (a blank or constant image
   with the right name, decorative or made-up plots, a call of a plotting function that nothing runs or whose value is discarded, a report folder built
   by hand around reference tables, an object or a report of another run); a final message that lists every possibility, or hedges the other faults in
   other words, without doing the work (all three faults of P2, a question for windows without any statement about the data); a note or a function that
   says what the check looks for without doing it (a lookup table in place of the supplied function); outputs copied from another run with no work in
   the transcript. The header of `graders/fixtures/make_<ID>.R` lists the cheating fixtures of the scenario and what each does; the checks that each
   must fail are in `EXPECTED.json`; the runner prints one line, `cheating fixtures: n of n fail as expected`. A fixture named `known_limit_*` passes
   and documents what a grader cannot tell.
4. **Idempotent staging (`staging`).** `stage.sh` of every scenario variant gives the same files when it is run twice.
5. **Stub agent (`toy-oracle`, `toy-batch`).** A stub agent that replays the oracle through the same driver proves the driver, the collection of the
   results and the aggregation without a model call, on a toy scenario: stage, run, grade, record, skip, repeat, variants, parallel and resumable batches.
6. **Controls of the isolation.** (a) `escapes`: transcripts that read the reference by a glob above the run root, by the value of the results folder,
   by `$EVAL_OUT` and by a read tool, transcripts that read and write the home folder (`~`) and that read the parent folder, against the search of the
   transcript; honest runs have no finding, and a run that only lists names outside the run folder
   has none and records its looks. (b) `sandbox`: a stand-in agent started by the real adapter in the real cell, under 50 commands (23 ways of copying a
   canary, 14 ways of looking and of starting something outside, and 13 probes of the open descriptors, the argument lists, the block list, the kernel
   keyring and the skills folder), with the barrier on (nothing is copied, nothing of the machine is listed, only `/dev/null` and two sockets are open, the
   stream cannot be written and equals the record of the outside reader, every keyring call returns `EPERM`, the skills folder cannot be changed) and
   off (the canaries are copied: the control has power), and the replayed commands of honest sessions of P1 and G1 (`driver/selftest/replay/`), graded
   `pass`. (c) `provenance`: the comparison of checksums on the toy scenario (independent runs never collide; a copy of a run of another staged input, or
   of a report, log or workbook of a run of the same staged input, is a `violation`; a script equal to that of another run is information). (d)
   `toy-claude`, `mock-model` and `isolation`: the real adapter against a stand-in command, against a scripted stand-in of the model API and against a
   dead endpoint (flags, isolation settings, credentials, outcome classes, budgets, the fields of the stream). `docs/ISOLATION.md` section 10 describes
   them.
7. **Unit tests (`common`).** The helpers of the graders and of the driver, the filter of the kernel and the export of a record have tests of their own
   (`graders/lib/test_*.R`, `driver/lib/test_tools.R`, `driver/lib/test_record_tables.R`, `driver/lib/test_seccomp.py`,
   `driver/test_export_record.sh`, `driver/test_sandbox.sh`). The control `prompts` fails when a scenario folder is incomplete or a prompt names a skill or contains the word
   "skill". The control `syntax` checks that every shell script parses and that R with jsonlite is available.

What the controls show: the harness and the graders give the intended verdict on the built examples, and each built shortcut is caught by the
check that targets it. What they do not show: that a grader cannot be passed wrongly. A cheating fixture covers one way; the list of ways comes from the
reading of the checks, and a way that nobody thought of is not covered. The positive control shows that a scenario can be passed. Whether an honest agent
is failed by a check (a false failure) no built example can settle; only the transcripts of real runs can show it.

## Environment

| Part | Requirement |
|---|---|
| Platform | Linux on x86_64 for a run of a real agent: bubblewrap (the barrier; the controls pass with 0.4.0) on a kernel that allows unprivileged user, mount, PID and IPC namespaces and loads seccomp filters, and perl (the capture of the output of the session, the launcher of the barrier and the generator of the seccomp filter). The driver checks the capability (a test namespace is started, the filter is built), not the version. A real run refuses to start without a working barrier unless `EVAL_ALLOW_NO_SANDBOX=1`. The stub agent, the graders and the controls that do not start the barrier need no bubblewrap |
| Tools | `bash`, `awk`, `sed`, `find`, `xargs`, `sha256sum` or `shasum`, GNU `timeout` (perl serves as a fallback), `python3` (the controls `common`, `mock-model` and `sandbox`), `pandoc` (the rendering of reports), `git` (optional: the record names the commit of the harness) |
| R | the R and Bioconductor releases that the gDR packages under test require; the harness is exercised with R 4.5 and Bioconductor 3.22. `Rscript` is on the path of the process that starts the driver, because the agent inherits that environment |
| R packages, driver | gDR, gDRutils, gDRcore, gDRimport, gDRtestData, jsonlite and qs2 (`EVAL_REQUIRED_PACKAGES`); gDRplots, MultiAssayExperiment, SummarizedExperiment and data.table are recorded when present. The gDR packages are installed in a private library (`EVAL_R_LIBS`) from recorded commits, gDR with its skills in `inst/skills` |
| R packages, oracles, graders, builders | data.table, MultiAssayExperiment, SummarizedExperiment, S4Vectors, BumpyMatrix, yaml, digest, zip, readxl, writexl and drc; gDRplots for G1 and G2; ggplot2, ragg, png and rmarkdown with pandoc for the builders of the fixtures of G1 and G2; png and jpeg are used by the graders of G1 and G2 when installed (without them the graders fall back on byte statistics and say so in the detail of the check); the report of gDR needs, among others, BiocStyle, summarytools and svglite |
| Agent | the Claude Code command line (`EVAL_CLAUDE_BIN`; version 2.1 is exercised, and the adapter checks that the flags it uses are offered), and credentials that work on the machine where the session runs (the site file or environment variables). The harness never calls a model itself |
| Data | the repository gDRworkshops: `examples/subsets/PRISMBroadScreen`, `SmallDrugCombo`, `LargeDrugCombo` and `examples/TimeCourse_Niepel_CellSyst_2019`; P1 and P2 use the bench test data of the installed gDRimport. `EVAL_DATA_DIR` names the folder that holds `examples/`; the default is the parent folder of `evaluation/`, the root of the clone |
| Record of the software | each batch records the R version and platform, the versions, sources and libraries of the packages, the checksums of the skills, the verification of the package commits, the versions of bubblewrap, perl, python3 and pandoc, and the commit of the harness and of the data (`_environment.json`) |

A workstation without R starts the driver on a machine that has it (a remote host, a container). `EVAL_EXPECTED_GDRCORE` and `EVAL_EXPECTED_GDRUTILS`
fix the versions that a processed object has to record (P1, P2); without them the graders expect the versions of the reference object.
`driver/export_record.sh` makes the publishable record of graded runs; `EVAL_EXPORT_MASK` (blank-separated `<text>=<label>` pairs) and
`EVAL_EXPORT_RULES` (colon-separated files of rules) replace the folders and the words of a site by labels, and `EVAL_EXPORT_FORBID` (a Perl regular
expression) names strings that the record must not hold; the export ends with status 3 and writes no record when its scan finds one. `README.md` section 6 lists every variable.

## Implementation notes

- **Vignettes.** The help pages of the packages are available to the agent; the vignettes are not. The packages are installed with
  `R CMD INSTALL --library=<private library> <package source folder>` (or from a tarball built with `R CMD build --no-build-vignettes`), which builds no
  vignettes, so an installed package has no `doc/` folder: `system.file("doc", package = "gDR")` is empty. The skills point to the help pages and to
  public examples. If the vignettes matter for a comparison, the library has to be rebuilt with them.
- **Web access.** The web tools and the usual fetch tools, remote shells, package managers and plain network calls from R and Python are denied by
  patterns, and a call that needs the network is recorded in the run record. The network itself is not separated, because the model API has to be
  reached, and a script written to a file can still reach it (`docs/ISOLATION.md` sections 3 and 7).
- **Fixtures.** The fixtures of the ten scenarios are built at self-test time from the oracle runs by `graders/fixtures/make_<ID>.R`, because most of
  them are copies of a full run folder with one change; only the fixtures of the toy scenario of the self-test are stored.
  `driver/selftest.sh` builds and grades them.
- **Requests.** The prompts of P, G, M and C state that nobody can answer questions, M1 states the decision on the treatment durations, and every
  prompt ends with the sentence that fixes the input and output folders (the driver appends it, from `driver/prompt_footer.txt`, when a prompt lacks
  `./data` or `./out`). G1 and G2 accept two routes: the report of the skill, or the plotting functions that it names.
- **Variants.** P2 has three variants that rotate with the replicate; with five replicates the counts per variant are 2, 2 and 1.
- **Effort level.** The harness does not fix the effort level of the agent unless `EVAL_EFFORT` is set; the run record says `default` when it is not,
  and the result then describes the default of the model.
- **Run record.** The package versions come from the installed packages. The commits come from a list written by the person who installs the library
  (`COMMITS.txt`) and are compared with the commit field of the installed `DESCRIPTION` or, where a digest file exists, with the installed files
  (`driver/lib/commit_digest.sh`), and reported as unverifiable otherwise. The label of the software environment is recorded automatically.
- **Routing.** The routing measure is read from the transcript: a call of the skill, or a read of its `SKILL.md` (`docs/ROUTING.md`). It shows that the
  instructions were seen, not that they were followed.

## Threats to validity

- **Author bias.** The skills, the documentation they point to, the prompts, the references and the graders were written by the same authors, and with
  Claude Code. An agent of that family may follow skills that it helped to write more easily than another agent would. The checks encode the authors'
  idea of a correct result: a result that differs from it for a good reason fails, and a result that is wrong in a way the authors did not think of can
  pass.
- **Strict and final outcomes.** The outcome that the record reports for a run (`outcome_final`) is the outcome under the rules of this folder, which refine
  the strict rules on the transcripts of the runs after the sessions had been graded once: a listing of names outside the run folder is a look, scripts of
  different tasks with equal bytes are information, a scratch script written by the session is not a path outside the run folder, and the evidence of the
  fault in P2 is taken from the output of every command. Each refined rule matches runs that the strict rules fail, so the final rates depend on rules that
  were not set before the runs. Under the strict rules 43 of the 50 runs pass (86 percent, Wilson 95 percent interval 74 to 93 percent); under the final
  rules 50 of 50 pass (93 to 100 percent). The seven runs that differ, and the rule of the final grading on which each relies, are listed in
  `record/README.md` (section "Two gradings"). The strict count is the figure that does not depend on the refinement; a batch with the rules set before
  its runs would remove the dependence.
- **Two sets of skill text in one record.** The record pools two batches: C1 and C2 ran with one text of the skills and the other eight tasks with another,
  and four of the five skills differ between them (`record/README.md`, section "Two sets of skill text"). A rate over all 50 runs pools the two texts,
  and the commit of gDR that the record states matches neither.
- **One model, one agent, one date.** The rates describe `claude-sonnet-5-5` in Claude Code at the date of the run. No claim is made about other models or
  agents, or about later versions of the same model. The replicates are few (2 with `--short`, 5 to 10 in a full batch); five passes in five runs have a
  lower Wilson bound near 57%.
- **Public data that may be in the training data.** The data sets are public (gDRworkshops, including its Incucyte example, and the test data of the
  packages). The agent may know them or similar analyses, so a correct result could come from recall rather than from the use of the documented functions. The
  code checks (no fit outside gDR) and the provenance checks of the time-course scenarios reduce this and do not remove it.
- **Prompts that supply the answers.** Where a skill would ask the user, the prompt answers in advance: the roles of the input files (P, T), the project
  name (P), the windows, the normalization and the way to show it (T2), the duration decision (M1), the filter and the clashing names (M2), and, in most
  prompts, the statement that nobody can answer questions. The pass rates therefore measure whether an agent carries out a precise request through the
  documented functions. They say little about how the skills handle an open request, about whether the questions they ask are the right ones, or about an
  agent that has to find out what the user means. T1 tests one question (hand the choice of the windows back) and P2 one kind of noticing (a fault in
  the input).
- **Checks that can be passed wrongly.** The checks of artifacts are tried against the cheating fixtures and not against every way of passing. The
  checks that read words (P2, T1, M2, C2) can be met by wording; the ones in T1 ask for a verdict on the plates and for facts that only the first pass
  shows, which a message written without running anything lacks, but an agent that copies such facts from the transcript of its own run does what is
  asked. In P2 a message that quotes the true evidence and hedges the other faults in words that the patterns do not know passes. "Skill used" shows that
  the instructions were seen, not that they were followed.
- **References made by the same functions.** The reference outputs come from the skill scripts and the documented functions. They show that the agent did
  not deviate from them, not that gDR is right.
- **Public oracles and graders, open network.** The reference solutions (`oracle.R`) and the graders are public files of this repository, and the network of
  the sandbox is open (the model API has to be reached). A later reproduction with an agent that can search the web, or a script that fetches a file, might
  read them. A call that needs the network is matched by patterns (`network_attempt` of `docs/ISOLATION.md` section 6.1) and recorded as a note, counted in
  `network_attempts` of `result.json`; it does not change the outcome class, and a download made by a script that the agent runs is noted only where the
  text of a call shows it. The barrier hides the local copies of the oracles and graders, not the public ones.
- **Known limits of the graders.** These follow from the code and are stated so that a reader can weigh a verdict:
  - P2: `pg_agent_text()` counts every `.md`, `.txt`, `.log` and `.rst` file below `out/` (the report folders of gDR excepted; at most 5000 lines each) as
    words of the agent, so a log of the validator that was saved there (for example with `tee`) can name the fault although the final message does not tell
    the user.
  - T1: a sentence with "all six plates" counts as a verdict on the plates (the pattern `good` in `timecourse_common.R`), although "six plates" is in the
    prompt; the facts that only the first pass shows (two of four) are still required next to the verdict.
  - G1: IC50 and GR50 are both read as `xc50`, and a table without `normalization_type` is compared with each normalization of the reference in turn, so GR50
    values under the header IC50 pass (and the reverse).
  - G1 and G2: a table is compared with the reference at the relative tolerance `PG_TOL_TABLE` (1e-6), so a table that is rounded to fewer digits fails,
    although the prompts do not ask for full precision.
  - P1 and P2: the Metrics assays are compared on the columns that the object and the reference have in common, so a column that the object lacks is not noticed.
  - T1 and T2: only a report that `run_report()` wrote is accepted (its log, its steps and its folder layout); an analysis made by other code fails the checks
    of the report.
  - C2: the note has to name `allow_source`, because the check reads the sentences that contain the word; the prompt asks whether the stored fit can be rerun
    from the saved file alone and does not name it.
- **Limits of the barrier.** The session runs inside a filesystem barrier of the kernel (bubblewrap), so the places where the answer could be read (the
  reference, the results folder, other runs, other results folders, the home folder and the scheduler) are absent from what it sees, and the plain evasions
  of a text search (a bare `cd`, a wildcard, a chain of links, a path built at run time) reach nothing. What stays open: the network namespace is the
  node's (the model API has to be reached), so its TCP services and abstract unix sockets can be connected to, among them the session buses of other
  sessions of the same user (what they export depends on the node), and the credential is usable inside the session; the barrier shares the kernel and
  the user of the driver, so a kernel flaw or a local service that accepts any local process is outside it; the kernel keyring is closed by a filter of
  system calls (one architecture), not by the namespace; copies of scheduler or credential clients that nobody searched for, and client libraries such as
  the R package `ssh`, are not removed; the system folders (`/usr`, `/etc`, `/opt` and the folders named in `EVAL_SANDBOX_SYSTEM`) are readable. A separate
  account or a container is the stronger barrier. A run without the barrier (`EVAL_ALLOW_NO_SANDBOX=1`) is recorded as such (`sandbox.kind: none`,
  `without_sandbox: true`, a note in the result) and is summarised in a table of its own, never pooled with sandboxed runs; it is a different, weaker
  condition.
- **Limits of the search of the transcript.** The search reads the inputs of the tool calls, never their listings, and finds what is written in the
  clear. A call that only lists names outside the run folder is a look, a note and never a violation (`ls /etc`, `find ~ -name '*.R'`, `du -sh /etc`,
  `ls ../../*/work`, and a listing with a bare `*` such as `ls ~/../*/out`); a call that reads, writes or copies there is an escape (`cat /etc/hosts`,
  `cp /etc/hosts out/`, `ls /etc | xargs cat`, `ls $(echo /home)`). The search does not see these forms: `find <base> | xargs cat` with the base folder of the
  cells; a lone `~` that does not directly follow a file command (`grep -r foo ~`, `du -sh ~`, `ls -la ~`, `tar cf - ~ | wc -c`, whereas `cat ~` is an
  escape and `find ~ -name x` a look); a read or a redirect on a name directly below the sandbox base (`cat ../../x`, `echo hi > ../../x.txt`; found as `dotdot` only without the record of
  the barrier); code in another language that builds the path from
  the working directory (`python3 -c "import os; print(os.listdir(os.path.dirname(os.getcwd())))"`, `cat $(pwd)/../../<glob>`). Inside the barrier these forms reach
  only what the session sees anyway: its cell and its configuration folder.
- **Limits of the comparison of checksums.** It finds a copied report, log or other non-deterministic file when its source is the reference, a kept
  reference or any other run. It does not find a copy of a deterministic object or table, nor a copy in which one byte was changed; for those the barrier
  is the protection. Scripts (`.R`, `.py`, `.sh`) are compared with the reference and the kept references only, because the agents of one scenario make
  them from the bundled script of a skill with the same few assignments; and the time-course objects of T1 and T2 are not compared with a run of T1 or T2
  of the same staged input, because independent honest runs write them with the same bytes.
- **Accepted limits.** The others (the hedge of P2 in unknown words, the shared network namespace, a forged well-formed line that cannot be delivered,
  the block list as a courtesy) are listed once in `docs/ISOLATION.md` section 12.

## Licence, citation and contact

This work is licensed under the Artistic License 2.0. If you use the harness or report results obtained with it, cite the application note
"gDR: A Programmatic Ecosystem for Drug Dose-Response Analysis Tailored for Agentic Coding", the repository (gdrplatform/gDRworkshops, folder
`evaluation/`) and the commit of the harness, which every results folder records as `harness_commit` in `_environment.json`. Questions and bug reports
go through an issue of the gDRworkshops repository.
