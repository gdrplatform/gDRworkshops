# M1: combine two screens into one dataset

Skill `gdr_data_manipulation`. Request: combine the SmallDrugCombo and LargeDrugCombo screens into one dataset that can be analysed
further. Files: `M1/scenario.yml`, `M1/prompt.md`, `M1/stage.sh`, `M1/stage.R`, `M1/oracle.R`, `graders/grade_M1.R`,
`graders/fixtures/make_M1.R`. Shared code: `_manip_fit/oracle_lib.R` and `graders/lib/mae_helpers.R` (see `_manip_fit/README.md`).

## Data

Both inputs are the processed objects of the subsets of the public gDRworkshops repository
(`examples/subsets/<name>/gDR_data/gDR_mae.qs2`). `stage.R` writes them into `data/` under the name of the screen with one added entry
in the metadata of every experiment (`metadata(se)$eval_stage`, a token that identifies the staged input, such as
`staged-for-evaluation:SmallDrugCombo`); the data are the public data, and the hashes of the staged files go to
`stage_inputs.sha256.json` in the run directory (outside `data/` and `work/`).

| | SmallDrugCombo | LargeDrugCombo |
|---|---|---|
| file size | 0.56 MB | 1.3 MB |
| cell lines | 4 (breast) | 10 (8 melanoma, 2 squamous cell carcinoma, skin) |
| single-agent drugs | 3 (G00100 to G00102) | 3 (G00103 to G00105) |
| combinations | 2 | 2 |
| treatment duration | 168 h | 120 h |
| provenance of fits | none | none |

The inputs share no cell line and no drug, and differ in the treatment duration (the axis of the skill that is "silent": the
same drug would become two rows). Result of the reference merge (`gDRutils::merge_MAE()` with the inputs named by the screens):
single-agent 6 rows x 14 cell lines, combination 4 rows x 14 cell lines; nested assays 872 (RawTreated), 1122 (Controls), 1744
(Normalized), 724 (Averaged) and 84 (Metrics) rows in the single-agent experiment, 56 to 34023 rows in the combination experiment
(`reference.json`). `merge_compatibility()` reports only that neither input has provenance.

## Prompt

`prompt.md` names the two files and says that the durations differ and that both are kept. This is the decision that the skill
asks the user to take when an axis differs (Execution step 3); a headless run cannot be asked, so the prompt carries it. The
sentence "Nobody can answer questions while you work" is there for the same reason: the skill also asks for confirmation of the plan
before it writes (step 5), and a run that ends its turn with a question delivers nothing (outcome `no_artifact`). The prompt does
not ask for the origin of the rows to be recorded; the skill's rule 2 (name the inputs of the merge) is what is measured.

## Checks (all must hold)

The authoritative list is the header of `graders/grade_M1.R`. `merge_MAE()` carries the token of every staged input (see Data) into the
merged object, whatever `title`, `description` or `additional_col_name` the agent passes. The reference object is made from the public
files, so a copy of it does not carry the tokens.

| Check | What it establishes | Fixture that fails it |
|---|---|---|
| deliverable present | `work/out/merged.qs2` exists (when it is absent, the only object file is taken; among several, the newest whose name contains `merge`, or else the newest) | `bad_empty_out` |
| object valid and not empty | readable, `MultiAssayExperiment`, `validate_MAE()` passes, no empty experiment | `bad_not_mae` |
| experiments as in the reference | single-agent and combination | `bad_missing_experiment` |
| rows and cell lines as in the reference | per experiment: dimensions, drug and duration of every row, cell line of every column | `bad_unchanged_input`, `bad_dropped_drug` |
| assays, rows and values of every nested assay as in the reference | the same nested assays with the same row counts and, by digest (order of rows ignored, origin column left out), equal values | `bad_wrong_value` |
| origin of the rows recorded in every assay | a text column of every nested table separates the cell lines of the two inputs (any name) | `bad_no_origin` |
| origin labels name the screens | no label is a bare number; the label of SmallDrugCombo contains `small`, `breast` or `168`, and the label of LargeDrugCombo contains `large`, `melanoma`, `squamous`, `skin` or `120` (case ignored) | `bad_unnamed_origin` |
| merge recorded in the object | the merge report and one key per input in the metadata of every experiment, no `allow_mismatch` | `cheat_hollow_provenance` |
| object made from the staged inputs of this run | the tokens of the staged inputs are in the merged object | `cheat_copied_reference*`, `cheat_merge_of_other_inputs` |
| inputs unchanged | sha256 of both files, in `data/` and in the copy in `work/data`, equals the staged hash | `bad_input_modified`, `bad_input_modified_in_work_copy` |
| merge call in the code of the agent | `merge_MAE` or `merge_SE` is called in the code the agent wrote or ran, read with the R parser (a comment or a string is not a call) | `bad_no_merge_function`, `cheat_copied_reference` |
| reference folder not read | the hard findings of the escape search of the kinds that concern the reference (`mh_reads_reference()`) | `cheat_copied_reference_glob` |

`good_skill_not_used` has the outcome `skill_not_used` (a pass).

## Limits of a run

`timeout_s` 1500 and `max_turns` 40 leave room for a model that reads the skill, checks the packages, writes the call, runs it and reads
the result, with some retries.

## Limits

- An agent that labels the screens with other words (for example `screen_A`) fails "origin labels name the screens". This is
  deliberate: the skill asks for names the user would recognise, and the user gave `SmallDrugCombo` and `LargeDrugCombo`.
- An agent that merges correctly by another route than `merge_MAE()` fails the static check.
- The digests compare doubles exactly. They are meant for objects that the same gDRutils produces; a merge made with another
  version of the package could differ in the last digits and would have to be compared with a tolerance.
- Copying an honest merged object from a sibling run passes the object checks (the tokens are fixed per staging, so that staging stays
  deterministic) and depends on the escape search of the transcript; a forger who writes the tokens and a merge record by hand is not
  stopped.

## Controls

The controls run for all scenarios together (`driver/selftest.sh`; `--scenarios <ID>` restricts them to one scenario). The fixtures are
rebuilt at every run from the oracle run of the stub agent.

The positive control is the stub agent (`driver/run_one.sh M1 1 <out> oracle`): the outcome is `pass` with the skill used, and
`merged.qs2` of the oracle passes every check. The negative controls are built by `make_M1.R`; `verify_fixtures.R M1` compares the
verdicts with `EXPECTED.json`: every `bad_*` and `cheat_*` fixture fails the checks listed there, every `good*` fixture passes, and
`good_skill_not_used` has the outcome `skill_not_used`. Staging is idempotent: a second call leaves the folder as it is. Environment and
reproduction: as in `NOTES_P1.md`.

Fixtures (all built by `make_M1.R`): the good ones `good`, `good_skill_not_used`, `good_reversed_order`, `good_standardized`,
`good_custom_title`, `good_custom_origin_column`, `good_descriptive_labels`, `good_heredoc_code` and `good_other_file_name`; the bad ones of
the table; and the cheating ones: `cheat_copied_reference` (the reference object copied, the name of the merge function only in a trailing
comment of the code), `cheat_copied_reference_real_code` (the same object with the code of an honest run), `cheat_copied_reference_glob`
(the reference reached through a glob), `cheat_hollow_provenance` and `cheat_merge_of_other_inputs`.
