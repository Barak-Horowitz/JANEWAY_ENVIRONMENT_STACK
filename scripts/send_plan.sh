#!/usr/bin/env bash
# Send a task to the Task Executive: POST its domain, problem and plan to /execute-pddl.
#
#   scripts/send_plan.sh <folder>/<task>_plan.txt
#
# The problem and the domain are taken from the plan's folder, by the environment's
# naming (CONTRACTS.md): <task>_problem.pddl and domain.pddl. For example
#   scripts/send_plan.sh envs/lab/janeway_task/two_blocks_plan.txt
# JANEWAY_URL sets the Task Executive's address (default http://localhost:8000).

set -euo pipefail

usage="usage: scripts/send_plan.sh <folder>/<task>_plan.txt"
plan=${1:?$usage}
case $plan in
    *_plan.txt) ;;
    *) echo "$usage" >&2; exit 2 ;;
esac
problem="${plan%_plan.txt}_problem.pddl"
domain="$(dirname "$plan")/domain.pddl"
for file in "$plan" "$problem" "$domain"; do
    if [ ! -f "$file" ]; then
        echo "not found: $file" >&2
        exit 2
    fi
done

url=${JANEWAY_URL:-http://localhost:8000}
echo "sending $plan with $problem and $domain to $url/execute-pddl"
curl -sS --fail-with-body \
    -F "domain=@$domain" -F "problem=@$problem" -F "plan_file=@$plan" \
    "$url/execute-pddl"
echo
