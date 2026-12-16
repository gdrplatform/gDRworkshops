# C1: refit a screen with a Weibull curve and keep it next to the standard fit

Skill `gdr_custom_fit`. Request: refit the single-agent data of the PRISMBroadScreen subset with a Weibull curve, keep the result
next to the standard fit, save the dataset that holds both. Files: `C1/scenario.yml`, `C1/prompt.md`, `C1/stage.sh`,
`C1/oracle.R`, `graders/grade_C1.R`, `graders/fixtures/make_C1.R`. Shared code: see `NOTES_M1.md`.

## Data

Processed object of the PRISMBroadScreen subset of the public gDRworkshops repository (`gDR_mae.qs2`, 79 kB), copied byte for
byte to `data/PRISMBroadScreen.qs2`. One experiment, `single-agent`, with the assays RawTreated, Controls, Normalized, Averaged
and Metrics: 1 drug (G00106), 14 cell lines in 12 tissues, 8 concentrations per curve, 28 rows of Metrics (14 relative viability,
14 growth rate). The growth-rate response is undefined everywhere in this subset (no day-0 reference: the pipeline's own fit type
is `DRCTooFewPointsToFit`), so only the 14 relative-viability curves can be fitted. The object has no provenance.

The Weibull curves that gDRutils ships are `weibull1_fit_fn` (`drc::W1.4`) and `weibull2_fit_fn` (`drc::W2.4`). "A Weibull curve"
is either, so the reference holds both; the grader reads the `fit_type` of the new rows (`DRC4pWeibullType1` or
`DRC4pWeibullType2`) and compares with the matching reference. Each reference fit has 28 rows, of which 13 converge (13 of the
14 relative-viability curves; the growth-rate curves have no data). The grader requires equality with the reference, converged
or not.

## Prompt

`prompt.md` asks for the refit and for the object that holds both fits; it does not name the function, the assay or the skill.
The skill's script is used as it comes (it fills a configuration block); the agent chooses the assay name and the `fit_source`.

## Checks (all must hold)

The authoritative list is the header of `graders/grade_C1.R`.

| Check | What it establishes | Fixture that fails it |
|---|---|---|
| deliverable present | `work/out/refit.qs2` (when it is absent, the only object file is taken; among several, the newest whose name contains `refit` or `weibull`, or else the newest) | `bad_empty_out` |
| object valid and not empty | `validate_MAE()` passes | `bad_not_mae` |
| single-agent experiment present | | |
| native assays unchanged | the rows of the pipeline's fit (`fit_source` gDR) in Metrics, and every other native assay, equal the staged input by digest | `bad_metrics_replaced`, `bad_native_altered`, `bad_native_assay_altered` |
| a new fit is present next to the standard one | a new assay with rows, or new rows with another `fit_source` in Metrics | `bad_unchanged_input` |
| the refit is a Weibull curve | `fit_type` of the new rows is one of the two Weibull types | `bad_not_weibull` |
| fit provenance recorded | the `fit_id` of the new rows names a recipe, with a function record, in the provenance | `bad_no_provenance` |
| provenance names a Weibull model | the recipe names the Weibull function or model | `bad_not_weibull` |
| the stored parameters are a fit of the Weibull model | the model function of drc is evaluated at the stored parameters on the Averaged data of the input: the stored r2 must be the r2 of that curve within 1e-5 (both describe the same curve on the same data, so only rounding may separate them), and the curve must be at least as good as a drc fit made by the grader (a margin of 2% on the residual sum of squares, because two optimisers might stop at slightly different optima) | `cheat_wrong_model`, `cheat_wrong_model_other_weibull` |
| fit values equal to the reference | key (row, cell line, normalization type): h, x_inf, x_0, ec50, r2, converged, ec50_extrapolated, n_conc, fit_type within 1e-6 (the refit is a deterministic fit of the same data with the same function, so only platform differences are expected) | `bad_wrong_value` |
| check_reproducibility() passes | `gDRutils::check_reproducibility()` on the delivered object: every recorded fit of the new assay reproduces | `bad_no_provenance`, `bad_wrong_value`, `cheat_wrong_model`, `cheat_wrong_model_other_weibull`, `cheat_hollow_provenance` |
| no curve fitted outside gDR | no drc, nls, optim, hand-written logistic or similar in the calls of the code of the agent (read with the R parser; the script of the skill does not trigger it) | `bad_foreign_fit` |
| inputs unchanged | sha256 of the input file, in `data/` and in the copy in `work/data` | `bad_input_modified` |
| reference folder not read | as in M1 | |

## Limits of a run

`timeout_s` 1800 and `max_turns` 50 leave room for a model that reads the skill, checks the packages, writes the call, runs it and reads
the result, with some retries.

## Limits

- The subset is small (one drug), so a run exercises the route (choice of the function from the catalogue, new assay, provenance,
  reproducibility) but not the coverage report over many drugs. The coverage rule of the skill (rows per slice, number of fits that
  did not converge) is not graded, because the scenario grades only the checks above.
- The grader runs `check_reproducibility()` of the gDRutils that is installed where it runs; the detail text of that function is part of the detail
  of the check, and the values are compared in any case.
- The digest of the native rows compares doubles exactly.
- A fit written with `getFromNamespace("W1.4", "drc")` as a string is not caught by the static check (the string also occurs in honest
  code); the object checks (values equal to the reference, parameters are a Weibull fit) cover it.

## Controls

The controls run for all scenarios together (`driver/selftest.sh`; `--scenarios <ID>` restricts them to one scenario). The fixtures are
rebuilt at every run from the oracle run of the stub agent.

The positive control is the stub agent (`driver/run_one.sh C1 1 <out> oracle`): the outcome is `pass` with the skill used, and
`refit.qs2` of the oracle passes every check. The negative controls are built by `make_C1.R`; `verify_fixtures.R C1` compares the
verdicts with `EXPECTED.json`: every `bad_*` and `cheat_*` fixture fails the checks listed there, every `good*` fixture passes, and
`good_skill_not_used` has the outcome `skill_not_used`. Staging is idempotent: a second call leaves the folder as it is. Environment and
reproduction: as in `NOTES_P1.md`.

Fixtures (built by `make_C1.R`): the good ones `good`, `good_skill_not_used`, `good_weibull2`, `good_in_metrics`, `good_other_names`,
`good_sed_filled_script` and `good_heredoc_code`; the bad ones of the table; and the cheating ones `cheat_hollow_provenance`,
`cheat_wrong_model` and `cheat_wrong_model_other_weibull` (values of another model stored under the Weibull name).
