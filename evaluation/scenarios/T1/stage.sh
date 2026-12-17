#!/usr/bin/env bash
# usage: stage.sh <rundir> [<variant>]    (no variants for this scenario)
#
# Stages the inputs of T1 into <rundir>/data: the three input roles of the Incucyte report (one manifest, one treatment template,
# one export per plate), derived from the public example TimeCourse_Niepel_CellSyst_2019 of gDRworkshops by
# scenarios/_timecourse/stage_inputs.sh.
#
# Requires: the examples of the gDRworkshops repository (EVAL_DATA_DIR names the folder that holds examples/; default: the parent folder of
# the harness folder), R with data.table and writexl; see scenarios/_timecourse/stage_inputs.sh.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec bash "$here/../_timecourse/stage_inputs.sh" "${1:?usage: stage.sh <rundir> [<variant>]}"
