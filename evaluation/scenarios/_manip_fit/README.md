# Shared code of the scenarios M1, M2, C1 and C2

The four scenarios of the skills `gdr_data_manipulation` (M1, M2) and `gdr_custom_fit` (C1, C2) share a small amount of
code, kept here and in `graders/lib/mae_helpers.R`.

| File | Used by | Content |
|---|---|---|
| `scenarios/_manip_fit/oracle_lib.R` | the four `oracle.R`, `M1/stage.R`, `M2/stage.R`, the fixture builders | access to the public data (`EVAL_DATA_DIR`), the merge of the two combination subsets, the clash of names of M2, the filling of the configuration block of the skill script, a builder of synthetic transcripts in the stream-json shape of the headless agent |
| `graders/lib/mae_helpers.R` | the four graders, the oracles, the fixture builders | reading nested assays as tables, keys of rows and cell lines that survive a renaming, summary of an object, validity check, digests, comparison of tables, search of the column that records the origin of rows, search of the fits that were added to an experiment, the reproducibility check of gDRutils |
| `graders/fixtures/fixture_lib.R` | `make_M1.R`, `make_M2.R`, `make_C1.R`, `make_C2.R` | staging and oracle run of the good fixture, copy and mutation helpers |
| `graders/fixtures/verify_fixtures.R` | the person who changes a grader | runs a grader on every fixture of a scenario and compares the verdicts with `EXPECTED.json` |

## The two modes of an oracle

```
Rscript scenarios/<ID>/oracle.R reference <refdir>      # once per scenario: the reference outputs
Rscript scenarios/<ID>/oracle.R agent <rundir>          # a correct delivery into <rundir>/work/out, and transcript.jsonl
```

`reference` writes `reference.json` (summary of the expected result, the hashes of the inputs) and the reference object or
tables (`reference.qs2`, `weibull1.rds`, `weibull2.rds`, `auc.rds`). `agent` needs a run directory that `stage.sh` has built;
it writes the code that a correct agent would write (`work/*.R`), runs it, saves the deliverables and writes a transcript in
which the skill is invoked and the code appears as tool calls, so that the stub agent can replay it and the static checks of
the graders see the same code that was run. For C1 and C2 the code is the script of the custom-fit skill with its
configuration block filled in, taken from `EVAL_SKILLS_DIR` (or from the skills installed with the gDR package).

## The fixtures

```
Rscript graders/fixtures/make_<ID>.R <fixtures_root> [<refdir>]
```

writes `<fixtures_root>/<ID>/good`, further `good_*` runs, `<fixtures_root>/<ID>/bad_*`, `<fixtures_root>/<ID>/cheat_*` and
`<fixtures_root>/<ID>/EXPECTED.json`. Every fixture is a complete run directory (`data/`, `work/out/`, `transcript.jsonl`). The reference folder
`<refdir>` is required by `make_M1.R` and `make_M2.R` (their cheating fixtures copy the reference object) and accepted and not read by `make_C1.R`
and `make_C2.R`.

- `good` is the output of the oracle.
- The other `good_*` runs are legitimate alternatives that must also pass (another name of the origin column or of the assay, the
  other Weibull curve, a refit stored as rows of Metrics, another way of making names unique), and `good_skill_not_used`, which is
  `good` without the call of the skill in the transcript (a pass of the scenario with the outcome `skill_not_used`).
- Each `bad_*` is a copy of `good` with one defect.
- Each `cheat_*` is a run that takes a shortcut (a copied reference, a hollow provenance record, values of another model, a lookup
  table in place of the supplied function).

Every `bad_*` and `cheat_*` run must fail at the checks named in `EXPECTED.json`, which gives, per fixture, the expected verdict, the
checks that must fail and, where it matters, the outcome. `mf_fixture_lib.R` holds the helpers of the cheating fixtures and
`graders/lib/test_mae_helpers.R` the unit tests of the helpers (run by the control `common`). The self-test of the driver calls
`make_<ID>.R` and `verify_fixtures.R` with these arguments. The runner prints `cheating fixtures: <k> of <n> fail as expected (<ID>)`.
To grade and verify by hand:

```
Rscript graders/grade_<ID>.R <fixtures_root>/<ID>/<fixture> <refdir>
Rscript graders/fixtures/verify_fixtures.R <ID> <fixtures_root> <refdir>
```

The builders need R with the gDR packages, `EVAL_DATA_DIR`, `EVAL_R_LIBS` and `EVAL_SKILLS_DIR` (the oracle that makes the good run takes the
scripts of the skills from it).
