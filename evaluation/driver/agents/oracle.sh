#!/usr/bin/env bash
# Stub agent: replays the reference solution of a scenario through the same driver, without any model call.
#
#   oracle.sh <rundir> <scenario_dir> <timeout_s> <max_turns> [<variant>]
#
# It runs `Rscript <scenario_dir>/oracle.R agent <rundir> [<variant>]`, which writes the deliverables a correct agent
# would produce into <rundir>/work/out and a synthetic <rundir>/transcript.jsonl in which the skill is used. The adapter
# then writes <rundir>/meta.json with the model "oracle". The stub exercises the driver, the collection of results, the
# graders and the aggregation; it says nothing about any model. <max_turns> is accepted for the common interface of the adapters and is
# not used.
#
# Exit status: 0 completed, 124 wall-clock limit, 20 the stub failed (a harness error, never an agent outcome).

set -uo pipefail
AGENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$AGENT_DIR/../lib/common.sh"
ev_load_site_env
ev_export_r_env

if [ $# -lt 4 ]; then ev_err "usage: oracle.sh <rundir> <scenario_dir> <timeout_s> <max_turns> [<variant>]"; exit 2; fi
rundir="$1"
scen="$2"
timeout_s="$3"
variant="${5:-}"

[ -f "$scen/oracle.R" ] || { ev_err "oracle.sh: $scen/oracle.R not found"; exit 20; }

args=( agent "$rundir" )
if [ -n "$variant" ]; then args+=( "$variant" ); fi

start=$(date +%s)
( cd "$scen" && ev_with_timeout "$timeout_s" "${EVAL_RSCRIPT:-Rscript}" oracle.R "${args[@]}" ) > "$rundir/agent.log" 2> "$rundir/agent.stderr"
rc=$?
end=$(date +%s)

# meta.json is derived from the transcript that oracle.R has written; the output of the stub stays in agent.log and agent.stderr
status="$(ev_tools meta "$rundir" --agent oracle --model oracle --wall "$((end - start))" --exit "$rc" --stderr-file "$rundir/agent.stderr" --oracle 1)"
case "$status" in
  completed) exit 0 ;;
  timeout) exit 124 ;;
  *) exit 20 ;;
esac
