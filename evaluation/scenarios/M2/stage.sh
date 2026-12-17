#!/usr/bin/env bash
# usage: stage.sh <rundir> [<variant>]    (no variants for this scenario)
#
# Stages the input of M2: the merged object of the SmallDrugCombo and LargeDrugCombo subsets (public gDRworkshops
# repository), merged with gDRutils::merge_MAE(), in which the compound G00103 carries the display name of the
# compound G00104 ("Vemurafenib"), so that one name stands for two compounds. The two inputs of the merge carry a
# token in their metadata (see stage.R), which the merged object keeps. The object is written to
# <rundir>/data/merged.qs2 (read only); its hash is recorded in <rundir>/stage_inputs.sha256.json, outside data/ and
# work/. Idempotent: a folder that carries the marker .staged is left alone.
#
# Requires: the examples of the gDRworkshops repository (EVAL_DATA_DIR names the folder that holds examples/; default: the parent folder of the
# harness folder, the root of that repository), Rscript with gDRutils, EVAL_RSCRIPT (the Rscript executable; default Rscript) and EVAL_R_LIBS
# (used as R_LIBS when set).
set -euo pipefail

rundir=${1:?usage: stage.sh <rundir> [<variant>]}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
. "$here/../../driver/lib/common.sh"
ev_require_examples
if [ -n "${EVAL_R_LIBS:-}" ]; then export R_LIBS="$EVAL_R_LIBS"; fi

mkdir -p "$rundir/work"
if [ -f "$rundir/data/.staged" ]; then
  echo "stage: $rundir/data already staged"
  exit 0
fi

mkdir -p "$rundir/data"
"${EVAL_RSCRIPT:-Rscript}" "$here/stage.R" "$rundir"
[ -f "$rundir/data/merged.qs2" ] || { echo "stage: merged.qs2 was not written" >&2; exit 3; }
touch "$rundir/data/.staged"
chmod -R a-w "$rundir/data"
echo "stage: staged merged.qs2 in $rundir/data"
