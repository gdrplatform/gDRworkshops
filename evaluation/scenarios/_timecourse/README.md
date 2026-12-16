# Shared files of the time-course scenarios (T1 and T2)

The two scenarios of the skill `gdr_timecourse_analysis` use the same inputs and run the same report of gDR, once for the first pass (T1) and once for
both passes (T2). The files of this folder hold what they share: the staging of the inputs from a public example, and the helpers of the oracles, of
the graders and of the fixture builders. Each scenario is described in `../NOTES_T1.md` and `../NOTES_T2.md`.

| File | Used by | Content |
|---|---|---|
| `stage_inputs.sh <rundir>` | `T1/stage.sh`, `T2/stage.sh` | stages the inputs of both scenarios into `<rundir>/data` by running the `prepare_inputs.R` of the public example `examples/TimeCourse_Niepel_CellSyst_2019` of gDRworkshops, unchanged, in a scratch folder |
| `tc_lib.R` | the oracles, `graders/grade_T1.R`, `graders/grade_T2.R`, `graders/fixtures/timecourse_fixture_lib.R` | fills the USER CONFIGURATION block of the skill script, runs it with `Rscript`, summarizes a report folder from its object (plates, treatments, time points and a digest of the readings), writes the configuration of the analysis pass and writes the synthetic transcript of the stub agent |

## Staging

`stage_inputs.sh` needs `EVAL_DATA_DIR` (the folder that holds `examples/`; the default is the root of the gDRworkshops repository, the parent folder of
the harness folder) and R with `data.table` and `writexl`; `EVAL_R_LIBS` is used as `R_LIBS` and `EVAL_RSCRIPT` names the `Rscript` executable. The
workbooks that `prepare_inputs.R` writes carry the time of their creation, so two runs of that script give files that differ in bytes. The prepared files
are therefore built once and kept in `<parent of rundir>/_cache/timecourse_inputs` (the folder `_cache` of the results folder in a batch); every staging
copies them, which makes the staged folders byte-identical. The staging is idempotent (the marker `data/.staged`), and the cache is rebuilt when its
folder is deleted. The result is one manifest, one treatment template and one Incucyte export per plate, with the clock rebased onto treatment and cut at
72 h.

## Helpers

`tc_lib.R` reads `EVAL_SKILLS_DIR` (the script of the skill is `$EVAL_SKILLS_DIR/gdr_timecourse_analysis/scripts/gdr_timecourse_analysis.R`; the default is
`system.file("skills", package = "gDR")`), puts `EVAL_R_LIBS` first on the library path of its process and of the child processes, and re-implements
nothing of the analysis: the oracle fills in and runs the script of the skill, once per phase.
