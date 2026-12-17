#!/usr/bin/env bash
# usage: stage.sh <rundir> [<variant>]    (variant: $2, or the environment variable VARIANT)
#
# Stages the inputs of P2 into <rundir>/data: the five files of the bench test data of the gDRimport package
# (manifest.xlsx, Template_7daytreated.xlsx, Template_Untreated.xlsx, RawData_day0.xlsx, RawData_day7.xlsx),
# with one injected fault (variants: dup_barcode, vehicle_label, missing_plate).
# The folder is made read only. Idempotent: a folder that carries the marker .staged of the same scenario and variant
# is left alone, any other is rebuilt. The edited files are written byte for byte the same on every run.
#
# Requires: R with the packages gDRimport and zip; EVAL_RSCRIPT (the Rscript executable; default Rscript); EVAL_R_LIBS (used as
# R_LIBS when set).
set -euo pipefail

rundir=${1:?usage: stage.sh <rundir> [<variant>]}
variant=${2:-${VARIANT:?a variant is required: dup_barcode, vehicle_label or missing_plate}}
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -n "${EVAL_R_LIBS:-}" ]; then export R_LIBS="$EVAL_R_LIBS"; fi

marker="P2 ${variant:-none}"
mkdir -p "$rundir/work"
if [ -f "$rundir/data/.staged" ] && [ "$(cat "$rundir/data/.staged")" = "$marker" ]; then
  echo "stage: $rundir/data already staged ($marker)"
  exit 0
fi
if [ -d "$rundir/data" ]; then chmod -R u+w "$rundir/data"; rm -rf "$rundir/data"; fi
"${EVAL_RSCRIPT:-Rscript}" "$here/../_process_plot/stage_bench.R" "$rundir/data" "$variant"
printf '%s\n' "$marker" > "$rundir/data/.staged"
chmod -R a-w "$rundir/data"
echo "stage: staged $marker in $rundir/data"
