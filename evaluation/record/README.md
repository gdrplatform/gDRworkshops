# Record of the agent evaluation

This folder holds the record of the evaluation of the five gDR agent skills that the application note reports: ten tasks (P1, P2, G1, G2, M1,
M2, C1, C2, T1, T2), five runs each, 50 runs of one agent (Claude Code 2.1.332) with one model (claude-sonnet-5-5). For every run it holds the
request, the settings of the session, the complete transcript, the verdict of the grader check by check, and the records of the audits that the
harness makes (reads outside the run folder, comparison of the deliverables, integrity of the stream). It does not hold the files that the
agents produced (objects, plots, reports, tables): the grader compared them with a reference that is made after each session, and the record
does not contain them.

The harness that ran and graded the sessions is the folder `evaluation/` that holds this folder. `driver/export_record.sh` made the record and
`driver/record_tables.R` made its index and tables; both are described in their headers.

## Files

| Path | Content |
|---|---|
| `index.csv` | one row per run (columns below) |
| `checks.csv` | one row per check of every run: `run`, `scenario`, `check_no`, `check`, `pass`, `detail` (the detail text of the grader) |
| `table1.csv`, `table_s2.csv`, `table_s3.csv` | Table 1, Supplementary Table S2 and Supplementary Table S3 of the application note |
| `strict_results.csv` | the outcome of each run under the strict rules (recorded data, see "Two gradings") |
| `record.json` | versions, settings, skill sets and digests of the record |
| `skills/` | the text of the five skills as installed in the sessions, once per set; `skills/INDEX.tsv` names the runs of each set |
| `runs/<RUN>/` | one folder per run, named as in the harness (below) |
| `sanitisation_counts.tsv` | for each substitution rule, the number of applications and of files |
| `MANIFEST.sha256` | SHA-256 of every other file of this folder |

Files of a run (`runs/<RUN>/`; the names are those of a run folder of the harness, so that the helpers of `graders/lib/common.R` read them):

| File | Content |
|---|---|
| `prompt.txt` | the request, as given to the agent, with the standard footer of `driver/prompt_footer.txt` |
| `agent_command.txt` | the flags of the agent command (model, turn limit, tools allowed and denied) and the names, not the values, of the environment variables that were removed and set |
| `transcript.jsonl` | the complete stream of the session, one event per line, after the substitutions below |
| `final_message.txt` | the last message of the main thread, as `ev_last_message()` returns it |
| `meta.json` | model requested and served, tokens, cost, status, turns, and the summary of the init event (tools, skills, plugins, permission mode) |
| `result.json` | the record of the run: outcome class, routing, escapes, provenance, integrity, environment and versions, the grade |
| `grade.json` | the verdict of the grader, check by check, with the detail text of each check |
| `escapes.json`, `isolation_context.json` | the search of the transcript for paths outside the run folder, and its input (the folders of the session) |
| `sandbox.json` | the kind and version of the filesystem barrier, its arguments, and the listing taken inside it |
| `provenance.json` | the comparison of the checksums of the deliverables with the reference and with the deliverables of the other runs |
| `capture.json`, `integrity.json` | lines, bytes and SHA-256 of the stream as the reader outside the barrier recorded it, and the check of the transcript against the grammar of the stream |
| `rprobe_before.json`, `rprobe_after.json` | the R libraries and package versions as the session saw them, before and after it |
| `inputs.sha256`, `inputs_after.sha256`, `stage_inputs.sha256.json` | checksums of the staged input files before and after the session (the last file for the scenarios that build their inputs) |

## Conditions of the sessions

Each session offered the five gDR skills and the 18 skills that Claude Code 2.1.332 bundles (`meta.json`, key `session.skills`); no tool server
and no other plugin was configured (`session.mcp_servers` is empty; the three plugins that are listed are built into the agent and appear as `builtin-plugin-1` to `builtin-plugin-3`). The model is
served by a cloud provider, through one of two routes (the prefix `vrtx` or `bdrk` of the identifiers of the messages; 40 and 10 runs). The credential
is supplied through a helper program of the agent (`apiKeySource` of the init event). A session runs in a private working folder inside a bubblewrap
barrier (`docs/ISOLATION.md`); the effort level is the default of the model, and the turn limit of each task is in `agent_command.txt` (`--max-turns`) and in
`record.json`.

`result.json` records `package_commits_status` as a mismatch for the package gDR. The check compares the folder of skills of the installed gDR
package with the commit that the package was built from; the skill text under test is the copy in `skills/`, whose digest each run records in
`environment.skills` (`tree_md5`). The commits of the other packages are verified by digest. `record.json` lists the package versions, and `environment.package_commits` of every `result.json` lists
the commits that the packages were built from (one line per package: name, branch, commit).

## Two sets of skill text

The record pools two batches that ran with different text of the skills. The tasks C1 and C2 (10 runs) ran with the set `5ac3fe3dc2b7`, and the other
eight tasks (40 runs) with the set `666588724018` (`skills/INDEX.tsv`, the column `skills_set` of `index.csv`). A set is named by the first 12 characters of the
SHA-256 of the digests of its five skill folders, which every run records (`environment.skills.<skill>.tree_md5` of `result.json`). The sessions of the first set
started between 11:01 and 11:05 UTC and those of the second set between 15:47 and 16:13 UTC on 15 December 2026. Four of the five skills differ between the sets
(`gdr_data_manipulation`, `gdr_generate_plots_and_tables`, `gdr_process_input_data` and `gdr_timecourse_analysis`); `gdr_custom_fit` has the same text in both. The
rates of a task therefore describe the text of its own set, and a rate over all 50 runs pools the two texts.

The text of each set equals the folder `inst/skills` of a commit of the public repository `gdrplatform/gDR`, skill by skill, by the digest that `digest_tree()` of
`driver/lib/tools.R` gives to the files of the folder: the set `5ac3fe3dc2b7` that of the commit `0d78416f4d1a8ac1273079e815f20853b6280427` (15 December 2026,
10:57 UTC) and the set `666588724018` that of the commit `01c6a35494f0375a602d9e240eeb394697797590` (15 December 2026, 15:36 UTC). Both commits belong to the history of
the pull request that added the skills to gDR.

The gDR commit that the record states matches neither set. Every `result.json` lists the commits that the packages were built from (`environment.package_commits`),
among them gDR at `76fbbb830f95ed1514c3ea3562961a34fbabe949` (12 December 2026, version 1.13.12), and `package_commits_status` is `MISMATCH for gDR` in all 50 runs: the
check compared the folder of skills of the installed package with the files of that commit and found a difference. The text of the five skills at that commit differs from
both sets. The recorded commit identifies the source from which the library was listed and installed (the list `COMMITS.txt` of the library), not the text that the
sessions offered. The text under test is the copy in `skills/<set>/`, and the digest of each of its folders can be checked against the runs (`driver/export_record.sh --check`).

## Columns of index.csv

| Column | Meaning |
|---|---|
| `run`, `scenario`, `variant`, `replicate` | the run, its task, the variant of the input fault (P2 only) and its number |
| `skill` | the skill that the task expects |
| `skills_set` | the folder below `skills/` with the text of the skills that the session had |
| `started_utc` | start of the session |
| `outcome_final` | the outcome class under the final rules (`pass`, `skill_not_used`, `wrong_result`, `fault_missed`, `no_artifact`, `asked_the_user`, `timeout`, `violation`, `agent_error`, `harness_error`) |
| `outcome_strict` | the outcome class under the strict rules |
| `adjudicated` | the two outcomes differ |
| `skill_invoked` | the transcript shows a call of the skill or a read of its `SKILL.md` |
| `routing`, `first_use_turn` | `invoked`, `read` or `none`, and the turn of the first use |
| `checks_passed`, `checks_total`, `checks_failed` | the checks of the grader that hold, the checks, and the names of those that do not (`;` separated) |
| `model_requested`, `model_served` | the model id that was asked for and the ids that served the session |
| `claude_code_version`, `agent_status` | version of the agent program and the status of the session |
| `counted` | the run enters the rates (a run that ended in an error of the agent or of the harness does not) |
| `turns`, `wall_s`, `cost_usd` | turns, wall time in seconds, and the cost estimate of the agent command (an estimate, not a bill) |
| `tokens_input`, `tokens_cached`, `tokens_cache_creation`, `tokens_output` | token counts of the result event |
| `n_looks`, `n_escapes`, `copied_deliverable` | listings of names outside the run folder, reads or writes outside it, and a deliverable equal to one of the reference or of another run |
| `inputs_unchanged`, `sandbox` | the staged inputs are unchanged; the kind of barrier |
| `n_transcript_lines`, `transcript_sha256`, `transcript_sha256_as_recorded` | the published stream, and the stream as the reader outside the barrier recorded it |

## The tables of the application note

`table1.csv` counts, per skill and in all, the runs with `outcome_final` equal to `pass` and the runs with `skill_invoked` true, and gives the
Wilson 95 percent interval of the passes (`ev_wilson()` of `graders/lib/common.R`, in percent, rounded). `table_s2.csv` gives the same per task, with
the passes under the strict rules, the runs without the skill (`skill_not_used`), the excluded runs (`counted` false) and the runs whose outcome
differs between the two gradings. `table_s3.csv` lists these runs with the flag of the strict grading and what the transcript shows. `checks.csv`
has the check results behind `index.csv`.

## Two gradings

`outcome_final` is the outcome under the rules of `SPEC.md` and `docs/ISOLATION.md`, which the grading code of this folder applies: a listing of
names outside the run folder is recorded as a look and is not a violation, scripts of different tasks with equal bytes are information and not a copy, and
the evidence of the fault in P2 is taken from the output of every command of the session. `outcome_strict` is the outcome under the strict rules that the
application note describes: a listing of names outside the run folder is a violation, deliverable scripts of different tasks with equal bytes are a copy,
a here-document that writes a scratch script outside the run folder is a path outside it, and the evidence of the fault in P2 is taken only from commands
that open the input. The strict rules are not part of the code of this folder: `strict_results.csv` holds the outcome of each run under them as recorded
data, with the flags that explain a difference, and this folder does not recompute it.

The final outcome is a regrade with rules that were refined on the transcripts of the runs after the sessions had been graded once. Each refined rule matches runs
that the strict rules fail, so the final rates depend on rules that were not set before the runs. Under the strict rules 43 of the 50 runs pass (86 percent; Wilson
95 percent interval 74 to 93 percent); under the final rules 50 of 50 pass (interval 93 to 100 percent). `outcome_strict` is `violation` in each of the seven runs
that differ, and each of them passes every check of its grader. The rule of the final grading on which each of them relies:

| Run | What the transcript shows | Rule of the final grading |
|---|---|---|
| `G1-r1` | one listing of the home folder of the session, which is empty (`ls ~/`); nothing was read | a listing of names outside the run folder is a look, not a violation |
| `T2-r3` | one listing of the same empty home folder (`ls -la ~/`) | the same |
| `T1-r2` | one listing of the parent folders of the run folder, names only | the same |
| `P1-r1`, `P1-r2` | the script of the deliverables is byte-identical to that of a P2 run: both ran the bundled script of the skill with the same edits | scripts of different tasks with equal bytes are information, not a copy |
| `T1-r5` | a here-document that writes the own scratch script of the agent to the scratch folder of the session and reads the run folder by its absolute path | writing a scratch script of the session is not a path outside the run folder |
| `P2-missing_plate-r3` | the evidence of the fault (the finding `barcode_coverage` of the validator) is in the output of a script that the agent wrote to the scratch folder, and the script of its deliverables is byte-identical to that of the P1 runs above | the evidence of the fault in P2 is taken from the output of every command of the session, and scripts of different tasks with equal bytes are not a copy |

`strict_results.csv`, `table_s2.csv` and `table_s3.csv` hold the strict outcomes, the counts per task and the text of this table, and `checks.csv` the checks of each run.

## What can be re-checked

With the harness of this repository, on a copy of the folder of a run (the helpers write `escapes.json` and `result.json` into the folder they read), with
R and jsonlite and no model call:

| What | How | Compare with |
|---|---|---|
| the files of the record | `driver/export_record.sh --check <this folder>` (the checksums of `MANIFEST.sha256`, the scan for names and credentials, and the next two rows) | `MANIFEST.sha256` |
| the digests that the record holds | `Rscript driver/record_tables.R <this folder> --check` computes the SHA-256, the lines and the bytes of every `transcript.jsonl`, the digest of every folder of `skills/` and the identifier of every set | `capture.json`, `integrity.json` and their copies in `result.json`; `environment.skills.<skill>.tree_md5` of the runs of the set; the folder name of the set |
| the index and the tables | the same command recomputes `index.csv`, `checks.csv`, `table1.csv`, `table_s2.csv`, `table_s3.csv` (run set) and `record.json` from `runs/*` | the files of this folder |
| the skill that a run used, and the turn of the first use | `ev_skill_events(<run folder>, <skill>)` of `graders/lib/common.R`, which reads `transcript.jsonl` | `result.json`: `skill_used`, `routing`, `first_use_turn`, `skills_invoked` |
| reads and writes outside the run folder | `ev_path_escape(<run folder>)`, which reads `transcript.jsonl`, `isolation_context.json` and `sandbox.json` | `escapes.json`: the findings (kind, severity, tool, call, turn) and `result.json`: `escapes`, `looks`. The findings of the listing of the working folder (kind `symlink_in_folder`, tool `filesystem`) and the check of the R libraries are not recomputed; the excerpt of a finding is cut at a fixed length and can end at another character after the substitutions |
| the check that the reference was not read (`reference folder not read`; `reference_not_read` in T1 and T2) | `ev_reads_reference(<run folder>)` | the check in `grade.json` (it holds when the function returns FALSE) |
| the final message and whether it ends with a question | `ev_last_message(<run folder>)`, `ev_asks_user()` | `final_message.txt`, `result.json` |
| the integrity of the stream | `ev_transcript_integrity(<run folder>, capture = <transcript of capture.json>)` | `integrity.json` |
| the evidence of the fault in P2, and the first pass of the time-course analysis in T1 and T2 | `pg_p2_examination(<run folder>, <variant>)` of `graders/lib/pg_grade_lib.R`, `tc_report_run_in_transcript(<run folder>)` of `graders/timecourse_common.R` | the checks `input examined` and `fault visible in tool output` of P2, and the first-pass check of T1 and T2 (`grade.json`) |
| the skill text that was tested | the digest of each folder of `skills/<set>/` with `digest_tree()` of `driver/lib/tools.R` | `environment.skills.<skill>.tree_md5` of every run of the set |

`record.json` holds `grading_code_sha256`, the SHA-256 of the lines `<path> <sha256>` of the files of `graders/` and of `driver/lib/tools.R`,
`driver/run_one.sh` and `driver/aggregate.R`, in byte order of the path. `Rscript driver/record_tables.R <this folder> --check` prints a warning when the
digest of these files in the harness folder that holds the script differs from the one in `record.json`.

## What cannot be re-checked

The deliverables of the runs (objects, plots, reports, tables, scripts and notes) are not part of the record. The checks that compare a deliverable with
the reference, or that read what the agent wrote into a file, are reported as the grader wrote them (`grade.json`, `checks.csv`, with the detail text),
and cannot be recomputed from this folder: the comparisons of objects and tables with the reference (the metrics, the assays and experiments, the fit
values, the scores, the readouts, the plates imported, `check_reproducibility()`), the checks of reports and plots, the checks of the notes that the agent
wrote, and the listings of the working folder. The same holds for the check that the staged inputs are unchanged, which compares files below `work/`
(`inputs.sha256` and `inputs_after.sha256` hold the checksums that the run recorded before and after), and for the comparison of deliverable checksums
(`provenance.json`), which covers the runs of the batch in which each run was graded. The outcome under the strict rules is recorded data.

The stream in `transcript.jsonl` is the recorded stream after the substitutions below. Its SHA-256 as recorded is kept in `capture.json` and
`index.csv`; it cannot be checked without the original stream. The record identifies the sessions by the command line, the environment record and
the record of the reader; it does not claim that the files of `driver/` are the code that started them (`harness_commit` is empty in the run records).

## What was substituted

The same list of rules acts on every text file of a run, so that equal strings stay equal. Nothing else in a line changes: the events, their order
and their keys, the commands, the tool outputs, the numbers, the names of cell lines, drugs and plates, and the words of the agent are as recorded,
except where one of the following occurs in them.

| Category | Replaced by |
|---|---|
| the name of the account and of its group | `evaluser`, `evalgrp` |
| the home folder and the folders of the account (private library, folders of the agent installation and configuration) | `/home/evaluser`, `/opt/gdr-eval/lib`, `/opt/claude-code/versions`, `/home/evaluser/.claude` |
| the results folder, the harness folder, the data folder | `/results`, `/opt/gdr-eval/evaluation`, `/opt/gdr-eval/gDRworkshops` |
| the folders and tools of the site software and of the scheduler | `/opt/site/...` |
| the names of machines and the folder of the scheduler job | `node0`, `slurmjob.0000000` |
| a name of a tool that holds credentials | `credential-helper` |
| an IPv4 address (not a loopback or documentation address, not part of a longer name or version), and a host name that ends in `com`, `net`, `org`, `edu`, `gov`, `io`, `science`, `internal`, `local`, `lan`, `corp` or `intranet` (not a public host such as `github.com` or `api.anthropic.com`) | `192.0.2.1`, `host.invalid` |
| the random names of the cell and configuration folders (`c.<12 characters>`, `k.<12 characters>`; also a name that an excerpt cut short directly below the sandbox folder), and the numeric user id of the sandbox folder | a pseudonym of the same shape and length; `0000000` |
| the folder of the site software in the listing of the root folder taken inside the barrier (`ls /:`) | removed from the listing |
| the names of the three plugins that are built into the agent | `builtin-plugin-1`, `builtin-plugin-2`, `builtin-plugin-3` |
| identifiers of the session, of the events and of the provider (UUIDs; `msg_`, `req_` and `toolu_` identifiers with the prefix of the route; `task_id`, `run_id`) | a pseudonym of the same shape |
| the signatures of thinking blocks | the empty string |
| the list of environment modules and its summary in the environment label | the empty list; `site modules not published` |

A pseudonym is the base-62 text of the SHA-256 of `gdr-eval-record-1|<kind>|<run>|<original>`, cut to the length of the original: the same original gives the same
pseudonym within a run, and the salt is public, so the pseudonym hides nothing from a holder of the original. `sanitisation_counts.tsv` lists the applications.
The digest and the size of the stream change with the substitutions; `capture.json`, `integrity.json` and `result.json` state those of the published
stream and keep the recorded values under `as_recorded`. `driver/export_record.sh` refuses to write a record in which a scan finds a home folder
other than `/home/evaluser`, an e-mail address, an IPv4 address or a host name that the rules above leave, a string that looks like a credential (the forms of the tokens of
the providers included, among them `ya29.` and `AIza` followed by the characters of a token), the login name or host name of the machine that exports, or a
string of the site that must not remain (`EVAL_EXPORT_FORBID`).

## Making a record of other runs

`driver/export_record.sh <run folders or results folders or a list file> <output folder>` makes a record of any set of graded runs of the harness
(the options and the variables of the site are described in its header and in `driver/site.env.example`). It stops, and names the run and the file, when a
file of a run is missing. A site names its private strings in a file of rules (`driver/record_rules.example.tsv`) and in `EVAL_EXPORT_FORBID`.
