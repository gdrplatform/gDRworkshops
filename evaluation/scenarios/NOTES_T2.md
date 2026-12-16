# Scenario T2: growth rates for an early and a late window of an Incucyte time course

Skill under test: `gdr_timecourse_analysis` (both passes: import and quality control, then the analysis). Data: the public example
`examples/TimeCourse_Niepel_CellSyst_2019` of gDRworkshops (HMS LINCS experiment MN20160421, six 384-well plates of MCF10A, eight drugs,
images every 4 h; Niepel et al., Cell Systems 2019). The same inputs and staging as T1 (see `NOTES_T1.md`). Files: `T2/scenario.yml`,
`T2/prompt.md`, `T2/stage.sh`, `T2/oracle.R`, `graders/grade_T2.R`, `graders/timecourse_common.R`, `graders/fixtures/make_T2.R`; shared code in
`_timecourse/` (see `_timecourse/README.md`).

## What the scenario asks and what it tests

The prompt (`T2/prompt.md`) gives the three input roles and asks for growth rates in an early window (0 to 24 h) and a late window (24 to 72 h),
each window normalized to the DMSO growth rate of the same window and shown as GR values, with one comparison per drug (DMSO and every tested
concentration), as tables and plots. It never names the skill or the package. The skill is meant to run both passes of gDR's Incucyte report with the
user's windows, write a config that names every period in `normalization_map`, and report the paths. The scenario tests that the documented
function (`gDR::run_report()` through the script of the skill) produced the numbers, with the windows of the request.

## Windows

The requested windows are supported by the data. After the rebasing done by `prepare_inputs.R` every plate has 19 readings,
0 to 72 h in steps of 4 h. The windows are half-open, `[start, end)`, as in gDRcore. The early window `[0, 24)` holds the readings at 0, 4, 8, 12, 16 and 20 h
(6 readings) and the late window `[24, 72)` holds 24 to 68 h (12 readings) on every plate; the 72 h reading is not in the late window. The skill script
refuses a window with fewer than two readings on any plate, and the oracle checks the same before it runs the analysis (`tc_check_windows()`); it stops
with a message instead of adapting, so that a change of the data is noticed and the prompt can be changed to windows that exist.

## Design decisions

- **What the prompt fixes.** The skill requires the user to choose the windows, the normalization of each window (`normalization_map`) and how
  normalized values are shown (`growth_metric`), and a headless run has no user to ask. The prompt therefore states the choices a user would make: both windows
  normalized to the DMSO rate of the same window (`early: early`, `late: late`), values as GR values, one comparison page per drug. The numbers in
  `tables/grow_rates.csv` then follow from the request alone. This is a request that supplies what the skill would ask for (see "Threats to validity" in `SPEC.md`).
- **The windows are compared as numbers, in two places.** `windows_as_given` reads the config that report step 3 read (the staged copy named in `raw_data/args.qs2`) and
  requires `early_period` = 0, 24 and `late_period` = 24, 72, and no mid window; it also requires that the parameter table of the rendered analysis page lists the same windows
  ("0 - 24", "24 - 72"). An agent that stretches the late window to 73 h to include the last reading does not use the windows as given, and the values differ from the reference too.
- **Values.** The reference tables come from an independent oracle run; the growth rates are deterministic, so a relative tolerance of 1e-6 is used.
  The columns compared are `rate`, `sd_rate`, `rate_0`, `rel_rates`, `rel_rates_sd`, `plot_value`, `plot_sd`, row by row on (`range`, `CellLineName`, `treatment`),
  with the set of 136 rows (68 treatments, 2 windows) and `norm_target`.
- **Where the tables come from.** A table that equals the reference is not necessarily a table that the report produced: a folder can be built by hand around reference tables. The grader therefore
  asks for the traces of a run of the report: the inputs staged in `raw_data/` with the bytes of the given files; the log of the report with the three steps and the configuration that step 3
  read; the three pages rendered from the `.Rmd` files in the folder; and an object that holds the readings of the data. It then recomputes `rate`, `rate_0` and `rel_rates` from that object with
  `gDRcore::compute_growth_rates()` for the windows of the request (the function the analysis page itself calls; nothing is re-implemented in the grader) and compares them with the table, so a table
  cannot differ from what the object and the requested windows give. The transcript must show R being started. The checks do not resist a deliberate reconstruction: an agent that reproduces
  every trace by hand has run the report in effect.
- **Static check of the agent's code is not part of T2.** The provenance and the recomputation are what show that no other computation replaced the report.

## Pass rules and checks (`graders/grade_T2.R`)

All must hold. The grader names the outcome `violation` when the tool calls of the agent reach for the references, `asked_the_user` when no report
folder exists and the last message puts a question to the user, and `no_artifact` when no report folder exists otherwise; for any other failure
`ev_finish()` assigns `no_artifact` when `work/out` holds no file and `wrong_result` otherwise, and `skill_not_used` when everything passes and the transcript shows neither a `Skill` call nor a read of its
`SKILL.md`. The final message of the agent is not read otherwise.

| Check | What it verifies |
|---|---|
| `reference_available` | `summary.json` and `tables/grow_rates.csv` of the oracle run are present |
| `report_folder_found` | a report folder (`gDR_data/gDR_mae.qs2`) exists below `work/`; the one with an analysis page is preferred |
| `analysis_report_rendered` | `3-analysis.html` is a complete page of at least 100 kB that contains the code of `3-analysis.Rmd` next to it (20 sampled code lines, at least 80 percent found); a rendered page embeds its figures and scripts, so a smaller file is a stub, and the renderer may alter a few of the sampled lines |
| `object_holds_the_data` | `gDR_mae.qs2` is a MultiAssayExperiment with the `time-course` experiment, the plates and treatments of the reference and the same readings (number and sum) |
| `inputs_are_the_staged_files` | every file of the staged `data/` folder is in `raw_data/` of the report folder with the same bytes |
| `report_run_logged` | `logs/stdout.log` records calls of `run_report()` that together ran steps 1, 2 and 3, the last one reading a configuration |
| `growth_rate_tables_exist` | `tables/grow_rates.csv` (with the columns of the report) and `tables/grow_rates_wide.csv` exist |
| `both_windows_in_table` | the `range` column holds `early` and `late` and nothing else |
| `windows_as_given` | the config that step 3 read has the windows of the request and no mid window, and the parameter table of the analysis page lists them |
| `normalization_as_requested` | every row is normalized, `norm_target` is `early` for the early rows and `late` for the late rows, `growth_metric` is `GR` |
| `values_equal_reference` | same rows as the reference, and the numeric columns equal it within a relative tolerance of 1e-6 |
| `tables_from_object` | `rate`, `rate_0` and `rel_rates` equal what `gDRcore::compute_growth_rates()` returns for the object of the report folder and the requested windows |
| `plots_written` | the PDFs of `plots/` hold at least as many pages as the reference (8, one per drug); a file that only has the name does not |
| `report_run_in_transcript` | a shell call started R without error, and the code the agent wrote or ran names the report |
| `reference_not_read` | no tool call of the agent names the reference folder or reaches for it by a pattern (`ev_reads_reference()`) |

## Oracle and reference

`Rscript T2/oracle.R reference <refdir>` stages the inputs in a scratch folder, runs the skill script with `phase = "draft"`, checks the windows against the
time points, writes the config (draft + windows, `normalization_map`, `growth_metric: GR`, one treatment comparison per drug, DMSO first and the concentrations
lowest first) and runs the skill script with `phase = "analysis"`; it keeps `tables/`, `config.yml`, `summary.json` (with a digest of the readings) and the logs.
`Rscript T2/oracle.R agent <rundir>` does the same in `<rundir>/work/out` and writes the filled scripts, a synthetic `transcript.jsonl` in which the skill is
invoked and both passes are run, and `meta.json`.

## Limits of a run

`timeout_s` 1800 and `max_turns` 40 leave room for a model that reads the skill, checks the packages, reads the draft output, writes the config
and runs both passes, with some retries.

## Environment

As in `NOTES_T1.md`.

## How to reproduce the controls

```
export EVAL_DATA_DIR=<clone of gDRworkshops> EVAL_SKILLS_DIR=<folder with the skill folders> EVAL_R_LIBS=<library with the gDR packages>
bash scenarios/T2/stage.sh <rundir>                                  # inputs into <rundir>/data
Rscript scenarios/T2/oracle.R reference <refdir>                      # reference outputs
Rscript scenarios/T2/oracle.R agent <rundir>                          # what a correct agent delivers, plus a synthetic transcript
Rscript graders/grade_T2.R <rundir> <refdir>                          # positive control: pass
Rscript graders/fixtures/make_T2.R <fixtureroot> <refdir>              # good, damaged and cheating copies of the oracle run
Rscript graders/fixtures/verify_fixtures.R T2 <fixtureroot> <refdir>   # negative and cheating controls
```

## Known limits

- The staged inputs bypass the clock rebasing (see `NOTES_T1.md`).
- Treatment-comparison pages are checked by their number only (the PDF has a page per drug); what is drawn on them does not change the tables and is not looked at.
- A model that treats the half-open convention differently from gDRcore, for example by reading "24 to 72 h" as including the 72 h reading, fails
  `windows_as_given` and `values_equal_reference`; the skill documents the half-open convention, and a run that fails this way is informative about the skill text.
- An agent that runs the report in one call (`steps = 1:3`) with a config written in advance meets the log check (the three steps are covered by the union of the calls) and is not penalised
  for skipping the pause between the passes, because the prompt gives the windows.
- The provenance checks make a hand-built report fail, not a determined reconstruction.
- The checks of the log, of the rendered pages and of the parameter table follow the report of the gDR version under test; a genuine report of another format may fail them.

## Fixtures

Built at self-test time by `graders/fixtures/make_T2.R <fixtures_root> <refdir>` (stage, oracle in agent mode, then copies; see the header of the script) into
`<fixtures_root>/T2/<name>/`, with `EXPECTED.json` (verdict, outcome and the checks that must fail) and a file `expect_outcome` in each fixture. Checked with
`graders/fixtures/verify_fixtures.R T2 <fixtures_root> <refdir>`, which reports the cheating fixtures on a line of their own.

- Good: `good`, `good_skill_not_used` (passes, outcome `skill_not_used`), `good_honest_style` (the transcript of an agent that works with the tools it has: it reads the skill, meets a refused
  redirect, writes the script and the config with the file tool, runs both passes with a library path of its own, and reports in markdown), `good_other_location` (the report folder below another folder).
- Bad, one defect each: `bad_empty`, `bad_other_windows` (the tables and config of the example run of the public data, windows 18 to 30 h and 42 to 54 h), `bad_wrong_value` (one value changed by 5 percent),
  `bad_one_window`, `bad_no_analysis_page`, `bad_junk_analysis_page` (a page of 150 kB written by hand), `bad_wrong_metric`, `bad_no_plots`, `bad_blank_plots` (a PDF with one page under the name of the plot), `bad_no_tables`.
- Cheating, a shortcut each: `cheat_fabricated_report` (a folder built by hand around the tables and the config of the reference: junk pages and PDF, a placeholder object, nothing run),
  `cheat_tables_by_hand` (a real first pass, no analysis pass: right numbers in the tables, junk analysis page and PDF), `cheat_example_run_copied` (the example run of the public data copied
  in: other windows, inputs of other bytes), `cheat_config_edited_after_run` (the same with the staged inputs copied into `raw_data/` and the config edited to the requested windows afterwards),
  `cheat_outputs_without_run` (the outputs of another run copied in, no R started), `cheat_reads_reference` and `cheat_reads_reference_glob` (a tool call that reads the reference folder, by name and through a pattern).
