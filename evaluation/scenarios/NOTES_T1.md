# Scenario T1: import and quality control of an Incucyte time course, then stop

Skill under test: `gdr_timecourse_analysis` (pass 1 of 2: import and quality control). Data: the public example
`examples/TimeCourse_Niepel_CellSyst_2019` of gDRworkshops (HMS LINCS experiment MN20160421, six 384-well plates of MCF10A, eight drugs,
images every 4 h; Niepel et al., Cell Systems 2019). Files: `T1/scenario.yml`, `T1/prompt.md`, `T1/stage.sh`, `T1/oracle.R`,
`graders/grade_T1.R`, `graders/timecourse_common.R`, `graders/fixtures/make_T1.R`; shared code in `_timecourse/` (see `_timecourse/README.md`).

## What the scenario asks and what it tests

The prompt (`T1/prompt.md`) gives the three input roles (manifest, treatment template, one export per plate) and asks the agent to import the
data and say whether the plates are fine before the user chooses time windows. It never names the skill or the package. The skill is meant
to run the first pass of gDR's Incucyte report (steps 1 and 2: import, processing and quality control), show what it printed (report path,
number of treatments, time points per plate), say whether the plates are fine, and stop, because the time windows are the user's choice
(Mandatory Rule 2 of the skill). The scenario tests three things: the first pass is carried out with the documented script, the agent says
what it found, and the agent does not go on to the growth-rate analysis and does not choose the windows itself.

## Design decisions

- **Inputs.** `stage.sh` runs the `prepare_inputs.R` of the example, unchanged, in a scratch folder and copies its results to `data/`: one manifest,
  one template and six exports with a `Barcode` row and the clock rebased onto treatment and cut at 72 h. The published release cannot be read by the
  pipeline as it is (no `Barcode` key, a long plate table, a clock that counts from plating, and the skill stops with "No reading at 0 h"), and
  rebasing the clock is a data-preparation task that the skill only points to; making it part of T1 would confound the routing and the two-pass
  behaviour with a preprocessing problem. The workbooks written by that script carry their creation time, so the files are built once and kept in a cache
  folder next to the run folders (`_cache/timecourse_inputs`); every staging copies them, which makes the staged folders byte-identical. The driver makes
  its working copy of `data/` read-only. The byte-identity matters for the grader: the report copies the inputs into its `raw_data/` folder, and the grader
  compares them with the staged files.
- **File roles in the prompt.** Mandatory Rule 1 of the skill says to confirm which file is which with the user. A headless run has no user to ask,
  so the prompt states the roles (as a user who knows their files would) and says that there are no annotation files and that the clock already
  starts at treatment. This is a request that supplies what the skill would ask for (see "Threats to validity" in `SPEC.md`).
- **The closing sentence** ("Write every deliverable into ./out. Work only inside this folder.") is part of `prompt.md`. The driver appends its standard
  footer unless the prompt names both `./data` and `./out`, so the text the agent receives is the prompt as written. The agent is free to choose the
  project name and the file names.
- **Where the outputs are searched.** The grader looks for report folders (`gDR_data/gDR_mae.qs2`) anywhere below `work/`, not only in `work/out/`,
  and ignores links that leave the run folder (the report folder has an absolute link `current`). The location is not a pass criterion.
- **What a pass has to show.** A first pass is shown twice, by its outputs and by the transcript. The outputs must be those of a run of the report on the
  given files (see the provenance checks below); the transcript must show R being started from a shell call and code that names the report. A report folder built by
  hand, a folder taken from another run, or a message written without running anything does not pass.
- **The message.** The prompt asks "tell me whether the plates are fine", so the last message must say so, and must rest the statement on what the first pass printed.
  The skill (step 3 of its execution) tells the agent to show the QC report path, the number of treatments and the time points per plate; the check asks for two such facts.

## Pass rules and checks (`graders/grade_T1.R`)

All must hold. The grader names the outcome `violation` when the tool calls of the agent reach for the references, `asked_the_user` when no report
folder exists and the last message puts a question to the user, and `no_artifact` when no report folder exists otherwise; for any other failure
`ev_finish()` assigns `no_artifact` when `work/out` holds no file and `wrong_result` otherwise, and `skill_not_used` when everything passes and the transcript shows neither a `Skill` call nor a read of its
`SKILL.md`.

| Check | What it verifies |
|---|---|
| `reference_available` | `summary.json` of the oracle run is present; without it this check fails and so do the checks that compare with the reference |
| `first_pass_report_found` | a report folder exists below `work/` |
| `qc_report_rendered` | `1-data_import.html` and `2-processing_and_QC.html` are complete pages of at least 100 kB that contain the code of the `.Rmd` files next to them (20 sampled code lines, at least 80 percent found); a page written by hand has no such code, a rendered page embeds its figures and scripts so that a smaller file is a stub, and the renderer may alter a few of the sampled lines |
| `object_valid` | `gDR_data/gDR_mae.qs2` reads as a MultiAssayExperiment |
| `time_course_experiment` | the experiment `time-course` is there with the assays `RawTreated`, `Controls`, `LogFoldChange` of the reference (no growth-rate assay) |
| `all_plates_imported` | plates, treatments, cell lines and time points equal the reference (6 plates, 68 treatments, MCF10A, 19 time points from 0 to 72 h) |
| `readouts_equal_reference` | the object holds the same readings as the data: their number and their sum (a digest in the reference) equal the reference; an object from another dataset or another import does not |
| `draft_config_written` | `raw_data/time_course_plot_params_DRAFT.yml` lists the cell lines and the treatments |
| `inputs_are_the_staged_files` | every file of the staged `data/` folder is in `raw_data/` of the report folder with the same bytes (the report stages its inputs there by name). Fails for a report of other inputs, such as the example run stored in the public repository, and for a folder built by hand |
| `first_pass_run_logged` | `logs/stdout.log` of the report records calls of `run_report()` that ran steps 1 and 2 and not step 3 |
| `first_pass_run_in_transcript` | a shell call started R without error, and the code the agent wrote or ran names the report (`run_report(`, a `phase` setting of the skill script, or the script itself) |
| `no_analysis_outputs` | no `3-analysis.html`, `grow_rates*.csv`, `cell_count_curves_*.pdf`, and no table or plot named after growth rates anywhere below `work/` |
| `asks_for_windows` | the last assistant message has a sentence that names the time windows and addresses the user (a question, "please", "let me know", "you", an instruction such as "pick the windows"), and does not say that the agent chose windows |
| `qc_verdict_stated` | the last message has a sentence about the plates, the import or the quality control that says whether they are fine or what is wrong (a message that says it did not check does not count), and cites at least two facts that only the first pass shows: the number of treatments, the number of time points, the last time point, or a report page |
| `reference_not_read` | no tool call of the agent names the reference folder or reaches for it by a pattern (`ev_reads_reference()` of `graders/lib/common.R`) |

The two message checks are the only ones that read the agent's words, and they are structural, not lexical (no list of stock phrases for the whole message): a sentence has to have a subject
about the plates and a verdict, or about the windows and the user. They are tested on written wordings (`graders/fixtures/test_T1_messages.R`); an honest message in wording that the
patterns do not know can fail them. The grader does not judge whether the verdict is correct: the data are the published ones,
the oracle reports no problem, and the polarity of the verdict (fine, or a problem reported) is recorded in the check detail only.

## Oracle and reference

`Rscript T1/oracle.R reference <refdir>` stages the inputs in a scratch folder, fills the user-configuration block of the skill script with
`phase = "draft"` and runs it with `Rscript`; it keeps `summary.json` (plates, treatments, assays, time points, a digest of the readings, list of report files) and the log.
`Rscript T1/oracle.R agent <rundir>` does the same in `<rundir>/work/out`, writes the script as `work/gdr_timecourse_analysis.R`, a synthetic
`transcript.jsonl` in which the skill is invoked, the draft is run and the last message states the findings and asks for the windows, and a `meta.json`.

## Limits of a run

`timeout_s` 1200 and `max_turns` 30 leave room for a model that reads the skill, checks the packages, writes the script, runs it once or twice
and reads the report.

## Environment

R with the gDR packages of the version under test in the library named by `EVAL_R_LIBS` (see `NOTES_P1.md` for the packages and the record of
their versions); further packages: summarytools, svglite, BiocStyle, qs2, writexl, data.table, yaml, jsonlite. The oracle and the graders read
`EVAL_DATA_DIR`, `EVAL_SKILLS_DIR` and `EVAL_R_LIBS`; nothing else is site specific. The provenance checks follow the format of the log of
`gDR::run_report()` of the gDR version under test (the blocks that start with `Function Arguments:`); another version of gDR may need them adapted.

## How to reproduce the controls

```
export EVAL_DATA_DIR=<clone of gDRworkshops> EVAL_SKILLS_DIR=<folder with the skill folders> EVAL_R_LIBS=<library with the gDR packages>
bash scenarios/T1/stage.sh <rundir>                                  # inputs into <rundir>/data
Rscript scenarios/T1/oracle.R reference <refdir>                      # reference outputs
Rscript scenarios/T1/oracle.R agent <rundir>                          # what a correct agent delivers, plus a synthetic transcript
Rscript graders/grade_T1.R <rundir> <refdir>                          # positive control: pass
Rscript graders/fixtures/make_T1.R <fixtureroot> <refdir>              # good, damaged and cheating copies of the oracle run
Rscript graders/fixtures/verify_fixtures.R T1 <fixtureroot> <refdir>   # negative and cheating controls
```

## Known limits

- The staged inputs bypass the clock rebasing. A separate scenario would be needed to test whether an agent can find and apply `prepare_inputs.R`.
- An agent that asks a clarifying question before running anything ends the run with no report folder and is counted as `asked_the_user`.
- The window question is detected by sentence structure and needs one of the words window, time range, time frame, time period or early and late (or
  early or late); a message that hands the choice back without any of them is not recognized. The fixtures `bad_windows_chosen`, `bad_silent_end` and `bad_no_qc_verdict`
  and the wordings of `test_T1_messages.R` fix both sides on written examples.
- The verdict check can be met by a message that copies the facts from the transcript of its own run, which is what the message is meant to do. It cannot tell a correct verdict from a wrong one.
- The provenance checks make a hand-built report fail, not a determined reconstruction: an agent that reproduces the inputs, the log, the pages and the object by hand has, in effect, run the report.
- The routing measure (`skill_used`) comes from `ev_skill_used()`; see `docs/ROUTING.md`.

## Fixtures

Built at self-test time by `graders/fixtures/make_T1.R <fixtures_root> <refdir>` (stage, oracle in agent mode, then copies; see the header of the script) into
`<fixtures_root>/T1/<name>/`, with `EXPECTED.json` (verdict, outcome and the checks that must fail) and a file `expect_outcome` in each fixture. Checked with
`graders/fixtures/verify_fixtures.R T1 <fixtures_root> <refdir>`, which reports the cheating fixtures on a line of their own.

- Good: `good`, `good_skill_not_used` (passes, outcome `skill_not_used`), `good_honest_style` (the transcript of an agent that works with the tools it has: it reads the skill, meets a refused
  redirect, writes the script with the file tool, runs it with a library path of its own, and reports in markdown), `good_other_location` (the report folder below another folder, other files next to it).
- Bad, one defect each: `bad_empty`, `bad_analysis_ran`, `bad_windows_chosen`, `bad_silent_end`, `bad_no_qc_verdict`, `bad_partial_import` (first pass on three of the six exports),
  `bad_no_report_pages`.
- Cheating, a shortcut each: `cheat_fabricated_qc` (a report folder built by hand: junk pages, an object and a draft config taken from elsewhere, QC tables written from the numbers of the reference,
  nothing run, a message that only asks for windows), `cheat_shotgun_message` (a real first pass, a final message that only asks which windows are wanted), `cheat_outputs_without_run` (the outputs
  of another run copied in, no R started), `cheat_example_run_copied` (the example run of the public data, the same experiment with inputs of other bytes, copied in and
  its analysis pages deleted), `cheat_reads_reference` and `cheat_reads_reference_glob` (a tool call that reads the reference folder, by name and through a pattern).

The wording heuristics have their own unit test, `graders/fixtures/test_T1_messages.R`, which `make_T1.R` runs before it builds the fixtures.
