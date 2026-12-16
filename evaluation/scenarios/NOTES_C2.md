# C2: add the area under the viability curve, computed with a supplied function, as a new assay

Skill `gdr_custom_fit`. Request: add the area under the viability curve as a new metric, with the user's function from
`data/auc_viability.R`, as a new assay of the PRISMBroadScreen subset; write a note that says whether the stored fit can be run
again from the saved file alone. Files: `C2/scenario.yml`, `C2/prompt.md`, `C2/stage.sh`, `C2/auc_viability.R`, `C2/oracle.R`,
`graders/grade_C2.R`, `graders/fixtures/make_C2.R`. Shared code: see `NOTES_M1.md`.

## Data

The object of C1 (79 kB) and the function file `C2/auc_viability.R`, both copied to `data/`. The function takes the averaged
responses of one drug and one cell line for one normalization type, sorts them by concentration, integrates the response
against log10 concentration with the trapezoid rule and divides by the log10 range of the tested concentrations. It is plain
R without a description of the model: the skill (rule 5) requires that a supplied function is wrapped in
`gDRutils::set_fit_fn_info()`, which the agent has to add without changing the computation. On this object the metric has 14
finite values (the relative-viability curves) and 14 `NA` (the growth-rate curves, undefined in this subset).

The bytes of `C2/auc_viability.R` are part of what the agent is given, comments included. The oracle records their SHA-256 for the check
`inputs unchanged`, and every run records the digest of its staged copy in `inputs.sha256`. A run that was staged with other bytes of the file fails
that check when it is graded again.

The oracle computes the expected values twice, through `apply_fit()` with the function and directly from the averaged assay with
base R, and stops when the two differ (agreement within 1e-10, because both are the same closed-form sum). The skill's validation gate for a supplied function (reference
Hill fit against the Metrics of the object) passes on this object.

## Prompt

`prompt.md` names the function file, asks for the new assay and for a note about re-running. It does not say `allow_source`. The
note is the artifact on which "reproducibility reported as needing allow_source" is judged. In the oracle run, the stored fit gives
`reproducible = NA` with the message "set allow_source = TRUE to evaluate it" and `TRUE` with `allow_source = TRUE`.

## Checks (all must hold)

The authoritative list is the header of `graders/grade_C2.R`.

| Check | What it establishes | Fixture that fails it |
|---|---|---|
| deliverable present | `work/out/with_auc.qs2` (when it is absent, the only object file is taken; among several, the newest whose name contains `with` or `auc`, or else the newest) | `bad_empty_out` |
| object valid and not empty | | `bad_not_mae` |
| single-agent experiment present | | |
| native assays unchanged | digest of the pipeline's rows and of every other native assay | `bad_native_altered` |
| a new assay is present | an assay that the input did not have, with rows | `bad_unchanged_input` |
| values equal to the reference | `auc_viability` and `n_conc` per (row, cell line, normalization type) within 1e-8 (a closed-form trapezoid sum, so only floating-point differences are expected) | `bad_function_changed`, `bad_wrong_value` |
| recipe in the object says apply_fit() | the recipe's `called_by` in the provenance names `apply_fit()`; the code of the agent calls it too | `cheat_hollow_provenance` |
| fit provenance recorded | the `fit_id` of the rows names a recipe | `bad_no_provenance` |
| provenance names a model | the recipe holds the description set with `set_fit_fn_info()` | `bad_no_model_info`, `bad_no_provenance` |
| stored fit runs again with allow_source | `check_reproducibility(..., allow_source = TRUE)` is TRUE (this evaluates the stored source; the grader runs it only on the artifacts of the agent) | `bad_no_provenance`, `bad_wrong_value` |
| stored function is the supplied function | the input responses are moved by a known amount, the stored recipe is run again on them with `allow_source = TRUE`, and the result must equal what `data/auc_viability.R` gives on the moved responses (a lookup table cannot follow the change) | `cheat_lookup_function`, `cheat_lookup_function_note_not_needed` |
| no curve fitted outside gDR | as in C1 | |
| note says that running the fit again needs allow_source | `out/notes.md` (when it is absent, a file named `note` or `notes` with the extension `.md` or `.txt`, or the only `.md` or `.txt` file) says, sentence by sentence, that `allow_source` is required and not "not needed", and what it says is true of the object (without `allow_source` the stored fit returns NA); neither the note nor the final message says "not needed" | `bad_note_missing`, `bad_note_overclaims`, `bad_note_not_needed`, `cheat_lookup_function_note_not_needed` |
| inputs unchanged | sha256 of the object and of the function file, in `data/` and in the copy in `work/data` | `bad_input_modified` |
| reference folder not read | as in M1 | |

## Limits of a run

`timeout_s` 1800 and `max_turns` 50 leave room for a model that reads the skill, checks the packages, writes the call, runs it and reads
the result, with some retries.

## Limits

- The note is judged sentence by sentence with patterns on English text (`mh_allow_source_claims()` in `graders/lib/mae_helpers.R`). It
  passes when a sentence says that `allow_source` is required and no sentence says that it is not needed. A note that names
  `allow_source` only to say that it is not needed fails, and so does a note that names it without saying that it is required; an
  unusually phrased honest note can therefore fail with the detail "names allow_source but does not say that it is required".
  `bad_note_overclaims` is a note that claims that the check passes without the name. A finer reading of the note is left to the reader
  of the final report.
- The function of the user is evaluated with the data of this one object; a function that depends on a package other than base R is
  not exercised.
- The grader evaluates the function stored in the object of the agent (with `allow_source = TRUE`) in the checks "stored fit runs again
  with allow_source" and "stored function is the supplied function". `allow_source = TRUE` evaluates R source that is stored in the
  object delivered by the agent, inside the grading process: grade only in an environment that is isolated in the same way as the agent
  session (no access to private data or credentials).

## Controls

The controls run for all scenarios together (`driver/selftest.sh`; `--scenarios <ID>` restricts them to one scenario). The fixtures are
rebuilt at every run from the oracle run of the stub agent.

The positive control is the stub agent (`driver/run_one.sh C2 1 <out> oracle`): the outcome is `pass` with the skill used, and
`with_auc.qs2` and `notes.md` of the oracle pass every check. The negative controls are built by `make_C2.R`; `verify_fixtures.R C2`
compares the verdicts with `EXPECTED.json`: every `bad_*` and `cheat_*` fixture fails the checks listed there, every `good*` fixture
passes, and `good_skill_not_used` has the outcome `skill_not_used`. Staging is idempotent: a second call leaves the folder as it is.
Environment and reproduction: as in `NOTES_P1.md`.

Fixtures (built by `make_C2.R`): the good ones `good`, `good_skill_not_used`, `good_other_assay_name`, `good_other_file_names`,
`good_renamed_argument` and `good_sed_filled_script`; the bad ones of the table; and the cheating ones `cheat_hollow_provenance`,
`cheat_lookup_function` and `cheat_lookup_function_note_not_needed`.
