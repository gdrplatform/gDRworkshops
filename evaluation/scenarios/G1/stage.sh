#!/usr/bin/env bash
# usage: stage.sh <rundir> [<variant>]    (no variants for this scenario)
#
# Stages the input of G1: the processed object of the PRISMBroadScreen subset of the public gDRworkshops repository, copied byte
# for byte to <rundir>/data/PRISMBroadScreen_mae.qs2. The folder is made read only. Idempotent: a folder that carries the marker
# .staged is left alone.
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
mkdir -p "$rundir/data"
cp "$src" "$rundir/data/PRISMBroadScreen_mae.qs2"
touch "$rundir/data/.staged"
chmod -R a-w "$rundir/data"
echo "stage: staged 1 file in $rundir/data"
