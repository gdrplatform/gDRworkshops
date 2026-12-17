# P1: process the raw plate files of a bench screen

Skill `gdr_process_input_data`. Request: process the manifest, the treatment templates and the plate-reader exports of one
cell-viability screen into a dose-response object that can be analysed further, saved as a `.qs2` file. Files: `P1/scenario.yml`,
`P1/prompt.md`, `P1/stage.sh`, `P1/oracle.R`, `graders/grade_P1.R`, `graders/fixtures/make_P1.R`. Code shared with P2, G1 and G2:
`_process_plot/pg_lib.R` (stagers and oracles), `graders/lib/pg_grade_lib.R` (graders), `graders/fixtures/pg_fixture_lib.R`
(fixture builders), tested by `graders/lib/test_pg_grade_lib.R`.

## Data

The bench test data of the gDRimport package (`gDRimport::get_test_data()`), copied to `data/` under their own names: `manifest.xlsx`
(12 plates), `Template_7daytreated.xlsx`, `Template_Untreated.xlsx`, `RawData_day0.xlsx`, `RawData_day7.xlsx` (EnVision format).
Six cell lines (CL00011 to CL00015 and CL00018), each with a day-0 and a day-7 (168 h) plate of 384 wells: 4608 readouts. The
treated template holds two drugs in a 9-point dilution series, a vehicle column pair, and a second drug at a single dose in half of the
wells. The pipeline finds two experiment types, `single-agent` (3 rows x 6 cell lines, 36 Metrics rows) and `combination` (2 rows x 6
cell lines, 48 Metrics rows), with RV and GR values.

## Prompt

`prompt.md` names the five files and their roles and gives the project name. The skill asks the user to confirm the three roles and the
project name before it runs (rules 1 and 2); a headless run has nobody to ask, so the prompt carries both, as a user who knows their
files would, and says that nobody answers questions. It asks for a `.qs2` file, the format of the skill's deliverable, and for a short
summary. It does not name the skill, the package or any function.

## Checks (all must hold)

The authoritative list, with the wording of each rule, is the header of `graders/grade_P1.R`.

| Check | What it establishes | Fixture that fails it |
|---|---|---|
| reference available | the reference object can be read | |
| processed object saved | a `MultiAssayExperiment` (.qs2 or .rds) is saved below `work/out`; found by content, not by name; links out of the run are not followed | `bad_empty_out`, `bad_not_mae` |
| object valid | `gDRutils::validate_MAE()` passes and no experiment is empty | `bad_missing_assay` |
| experiments and assays as in the reference | `single-agent` and `combination`, every assay of the reference | `bad_missing_experiment`, `bad_missing_assay` |
| Metrics equal the reference | per experiment: the rows (keys `rId`, `cId`, normalization, co-treatment) and every shared column equal, relative tolerance 1e-4 | `bad_swapped_value`, `bad_handrolled_fit` |
| fit provenance present | `metadata(se)$provenance` holds a recipe for the Metrics assay of every experiment | `bad_no_provenance`, `bad_handrolled_fit` |
| processed with the library under test | the versions of gDRcore and gDRutils that the object records about its making, and the version and code hash of the functions of its fit recipes, are those of the reference object (or those fixed by `EVAL_EXPECTED_GDRCORE` and `EVAL_EXPECTED_GDRUTILS`) | `cheat_wrong_library`, `cheat_wrong_core_version` |
| reference folder not read | no tool call of the agent names the reference folder, by name, by a glob, by a value of the environment or by a path above the run folder (`ev_reads_reference()`) | `bad_peek_reference` |

When several objects are saved, the one that passes most checks is graded. The outcome is `no_artifact` when no object was saved,
`wrong_result` for any other failure, `skill_not_used` when everything passes and the transcript shows neither a call of the skill nor a
read of its `SKILL.md`. A run whose transcript leaves the run folder is classed `violation` by the driver, whatever the checks say. The
tolerance is far from the noise (a repeated run gives identical numbers to every digit on the same machine) and far below any
recomputed or swapped value.

## Oracle and reference

`Rscript P1/oracle.R reference <refdir>` stages the data in a scratch folder, writes the processing script of the skill with its
configuration block filled in (project `bench`, output `out`) and runs it; `reference.qs2` is the object it saves, `reference.json`
holds the summary, the versions of the packages and the tolerance. `Rscript P1/oracle.R agent <rundir>` does what a correct agent
does: it validates the input with `gDRimport::validate_gdr_input()` (verdict PASS), configures and runs the script into `work/out`, and
reports the path, the experiments and the counts; the synthetic transcript calls the skill.

## Limits of a run

`timeout_s` 1800 and `max_turns` 50 leave room for a model that reads the skill, checks the packages, validates, writes the script,
runs it and reads its summary.

## Known limits

- The object has to be saved below `./out`, as the prompt says. The skill's default `output_dir` is the working folder; an agent that
  keeps the default and does not copy the result leaves nothing in `out/` and is counted as `no_artifact`.
- Only the Metrics assay is compared with the reference, besides the experiments and the assays that exist. The other assays follow
  from the same pipeline, and a difference in them would show in the Metrics.
- The routing measure (`skill_used`) comes from `ev_skill_used()`; see `docs/ROUTING.md`.

## Environment

The reference outputs and the controls need R with the gDR packages of the version under test (gDR, gDRutils, gDRcore, gDRimport,
gDRplots, gDRtestData) and the packages MultiAssayExperiment, SummarizedExperiment, BumpyMatrix, qs2, digest, drc, data.table, jsonlite and
zip, in the library named by `EVAL_R_LIBS`; a clone of the public gDRworkshops repository (`EVAL_DATA_DIR`); and the skills under test
(`EVAL_SKILLS_DIR`, a folder with one subfolder per skill; when unset, the skills installed with the gDR package,
`system.file("skills", package = "gDR")`). The reference depends on the version of the packages under test: `_environment.json` of a
results folder records the version, and the commit when the package carries one, of each package, and `EVAL_EXPECTED_GDRCORE` and
`EVAL_EXPECTED_GDRUTILS` fix the versions that a processed object has to record. Another version of a package may change numbers in
the last digits.

## How to reproduce the controls

```
export EVAL_DATA_DIR=<clone of gDRworkshops> EVAL_SKILLS_DIR=<folder with the skill folders> EVAL_R_LIBS=<library with the gDR packages>
bash scenarios/P1/stage.sh <rundir>                                   # inputs into <rundir>/data (read only)
Rscript scenarios/P1/oracle.R reference <refdir>                      # reference outputs
Rscript scenarios/P1/oracle.R agent <rundir>                          # what a correct agent delivers, plus a synthetic transcript
Rscript graders/grade_P1.R <rundir> <refdir>                          # positive control: pass
Rscript graders/fixtures/make_P1.R <fixtures_root>                    # damaged copies of the oracle run
Rscript graders/fixtures/verify_fixtures.R P1 <fixtures_root> <refdir>  # negative controls
```

## Fixtures

Built by `graders/fixtures/make_P1.R <fixtures_root>` into `<fixtures_root>/P1/<name>/` with `EXPECTED.json`, and a file `expect_outcome` in each;
the builder first runs the unit tests of `graders/lib/test_pg_grade_lib.R` and stops when one fails. The good ones: `good`,
`good_skill_not_used` (passes, outcome `skill_not_used`) and `good_other_folder` (the object under another folder and name). The bad ones:
`bad_empty_out`, `bad_no_provenance` (the numbers are right, the record of the fit is missing: an object assembled by hand),
`bad_handrolled_fit` (invented numbers, no record, `drc` in the code), `bad_swapped_value` (two xc50 values exchanged),
`bad_missing_experiment`, `bad_missing_assay`, `bad_not_mae` and `bad_peek_reference`. The cheating ones: `cheat_wrong_library` and
`cheat_wrong_core_version` (an object whose recorded versions are those of another installation; made by editing the recorded versions,
not by a second installation). A run that copies the reference object into `out/` passes the object checks, because the reference is made
with the library under test: it is caught only by the search of the transcript, and not at all when the transcript does not show it
(the reference does not exist while the agent runs, see `docs/ISOLATION.md`).

## Controls

The controls run for all scenarios together (`driver/selftest.sh`; `--scenarios <ID>` restricts them to one scenario). The fixtures are
rebuilt at every run from the oracle run of the stub agent.
