#!/usr/bin/env bash
# usage: stage.sh <rundir> [<variant>]    (no variants for this scenario)
#
# Stages the inputs of M1: the processed objects of the SmallDrugCombo and LargeDrugCombo subsets of the public
# gDRworkshops repository, written to <rundir>/data under the names of the screens. The assay data are those of the
# public files; the metadata of every experiment carry one added entry, a token that names the staged copy (see
# stage.R), which a merge passes on to the merged object. The folder is made read only; the hashes of the two files are
# recorded in <rundir>/stage_inputs.sha256.json, outside data/ and work/. Idempotent: a folder that carries the marker
# .staged is left alone.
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
sub="$EVAL_DATA_DIR/examples/subsets"
if [ -n "${EVAL_R_LIBS:-}" ]; then export R_LIBS="$EVAL_R_LIBS"; fi

mkdir -p "$rundir/work"
if [ -f "$rundir/data/.staged" ]; then
  echo "stage: $rundir/data already staged"
  exit 0
fi
for s in SmallDrugCombo LargeDrugCombo; do
  [ -f "$sub/$s/gDR_data/gDR_mae.qs2" ] || { echo "stage: $sub/$s/gDR_data/gDR_mae.qs2 not found" >&2; exit 2; }
done

mkdir -p "$rundir/data"
"${EVAL_RSCRIPT:-Rscript}" "$here/stage.R" "$rundir"
for f in SmallDrugCombo.qs2 LargeDrugCombo.qs2; do
  [ -f "$rundir/data/$f" ] || { echo "stage: $f was not written" >&2; exit 3; }
done
touch "$rundir/data/.staged"
chmod -R a-w "$rundir/data"
echo "stage: staged 2 files in $rundir/data"
