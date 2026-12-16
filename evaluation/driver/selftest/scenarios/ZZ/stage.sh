#!/usr/bin/env bash
# Toy stage script of the driver self-test (scenario ZZ): usage stage.sh <rundir> [<variant>]. Idempotent.
# Writes <rundir>/data/values.csv: the header line x, then the numbers 1 to 10 (variant alpha, the default) or 1 to 4 (variant beta).
set -euo pipefail
rundir="$1"
variant="${2:-alpha}"
mkdir -p "$rundir/data"
case "$variant" in
  alpha) seq 1 10 ;;
  beta) seq 1 4 ;;
  *) echo "unknown variant $variant" >&2; exit 1 ;;
esac | { echo "x"; cat; } > "$rundir/data/values.csv"
