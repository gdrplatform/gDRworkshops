#!/usr/bin/env bash
# Stage the inputs of the time-course scenarios (T1, T2) from the public gDRworkshops example
# TimeCourse_Niepel_CellSyst_2019 (HMS LINCS experiment MN20160421, Niepel et al., Cell Systems 2019).
#
# usage: stage_inputs.sh <rundir>
#
# The published release cannot be read by the pipeline as it is (the plate label has no "Barcode" key, the plate map is a long
# table, and the instrument clock counts from plating, not from treatment). The example ships prepare_inputs.R, which derives the
# three input roles of the skill (one manifest, one treatment template, one export per plate with the clock rebased onto
# treatment and cut at 72 h). This script runs that script, unchanged, in a scratch folder and copies its results to <rundir>/data.
#
# The workbooks written by prepare_inputs.R carry the time of their creation, so two runs of that script give files that differ in
# bytes. The files are therefore built once and kept in <parent of rundir>/_cache/timecourse_inputs; every staging copies them, which
# makes the staged folders identical and the staging idempotent. Delete that folder to rebuild the inputs.
#
# Requires: the examples of the gDRworkshops repository (EVAL_DATA_DIR names the folder that holds examples/; default: the parent folder of the
# harness folder, the root of that repository), Rscript with data.table and writexl, EVAL_RSCRIPT (the Rscript executable; default Rscript) and
# EVAL_R_LIBS (used as R_LIBS when set). Idempotent: a folder that carries the marker .staged is left alone.
set -euo pipefail

rundir=${1:?usage: stage_inputs.sh <rundir>}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
. "$here/../../driver/lib/common.sh"
ev_require_examples
example="$EVAL_DATA_DIR/examples/TimeCourse_Niepel_CellSyst_2019"
[ -f "$example/prepare_inputs.R" ] || { echo "stage: $example/prepare_inputs.R not found" >&2; exit 2; }
if [ -n "${EVAL_R_LIBS:-}" ]; then export R_LIBS="$EVAL_R_LIBS"; fi

mkdir -p "$rundir/work"
if [ -f "$rundir/data/.staged" ]; then
  echo "stage: $rundir/data already staged"
  exit 0
fi

cache="$(cd "$(dirname "$rundir")" && pwd)/_cache/timecourse_inputs"
mkdir -p "$(dirname "$cache")"

# the first stage builds the inputs, a concurrent one waits for it (mkdir is the lock)
if mkdir "$cache" 2>/dev/null; then
  scratch=$(mktemp -d "$cache/.build.XXXXXX")
  build_ok=0
  {
    cp -R "$example/raw_data" "$example/prepare_inputs.R" "$scratch/"
    ( cd "$scratch" && "${EVAL_RSCRIPT:-Rscript}" prepare_inputs.R )
    n_files=$(find "$scratch/prepared" -type f | wc -l | tr -d ' ')
    if [ "$n_files" != "8" ]; then
      echo "stage: expected 8 prepared files (manifest, template, 6 exports), found $n_files" >&2
      false
    fi
    mkdir "$cache/files"
    cp "$scratch"/prepared/* "$cache/files/"
    build_ok=1
  } || true
  rm -rf "$scratch"
  if [ "$build_ok" != "1" ]; then
    rm -rf "$cache"
    echo "stage: building the inputs failed" >&2
    exit 3
  fi
  touch "$cache/.complete"
else
  waited=0
  while [ ! -f "$cache/.complete" ]; do
    sleep 2
    waited=$((waited + 2))
    # wait at most 600 s (ten minutes) for the process that builds the cached inputs
    if [ "$waited" -gt 600 ]; then echo "stage: timed out waiting for $cache" >&2; exit 4; fi
  done
fi

rm -rf "$rundir/data"
mkdir -p "$rundir/data"
cp "$cache"/files/* "$rundir/data/"
touch "$rundir/data/.staged"
echo "stage: staged $(ls "$rundir/data" | wc -l | tr -d ' ') files in $rundir/data"
