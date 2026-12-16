#!/usr/bin/env bash
# usage: stage.sh <rundir> [<variant>]    (no variants for this scenario)
#
# Stages the inputs of C2: the processed object of the PRISMBroadScreen subset of the public gDRworkshops
# repository, copied byte for byte to <rundir>/data/PRISMBroadScreen.qs2, and the function file auc_viability.R
# of this folder. The folder is made read only. Idempotent: a folder that carries the marker .staged is left alone.
#
# Requires: the examples of the gDRworkshops repository: EVAL_DATA_DIR names the folder that holds examples/ (default: the parent folder of the
# harness folder, the root of that repository).
set -euo pipefail

rundir=${1:?usage: stage.sh <rundir> [<variant>]}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
. "$here/../../driver/lib/common.sh"
ev_require_examples
src="$EVAL_DATA_DIR/examples/subsets/PRISMBroadScreen/gDR_data/gDR_mae.qs2"

mkdir -p "$rundir/work"
if [ -f "$rundir/data/.staged" ]; then
  echo "stage: $rundir/data already staged"
  exit 0
fi
[ -f "$src" ] || { echo "stage: $src not found" >&2; exit 2; }
[ -f "$here/auc_viability.R" ] || { echo "stage: $here/auc_viability.R not found" >&2; exit 2; }

mkdir -p "$rundir/data"
cp "$src" "$rundir/data/PRISMBroadScreen.qs2"
cp "$here/auc_viability.R" "$rundir/data/auc_viability.R"
touch "$rundir/data/.staged"
chmod -R a-w "$rundir/data"
echo "stage: staged 2 files in $rundir/data"
