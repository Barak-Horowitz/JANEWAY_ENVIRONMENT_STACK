#!/usr/bin/env bash
# Start the stack with one environment, then watch it in lazydocker.
#
#   scripts/up.sh <env> [--laptop] [--build] [--no-view]
#
#   <env>      the environment: envs/<env>.compose.yml (e.g. lab)
#   --laptop   also envs/<env>.laptop.compose.yml (a machine without an NVIDIA GPU)
#   --build    rebuild the images first
#   --no-view  only start the stack
#
# lazydocker (github.com/jesseduffield/lazydocker) shows the containers, their logs, CPU and
# memory; q quits it and leaves the stack running. To stop the stack:
#   docker compose -f compose.yml -f envs/<env>.compose.yml down

set -euo pipefail
cd "$(dirname "$0")/.."

usage="usage: scripts/up.sh <env> [--laptop] [--build] [--no-view]"
env=${1:?$usage}
shift
if [ ! -f "envs/$env.compose.yml" ]; then
    echo "no envs/$env.compose.yml" >&2
    exit 2
fi

files=(-f compose.yml -f "envs/$env.compose.yml")
up=(up -d)
view=true
for arg in "$@"; do
    case $arg in
        --laptop) files+=(-f "envs/$env.laptop.compose.yml") ;;
        --build) up+=(--build) ;;
        --no-view) view=false ;;
        *) echo "$usage" >&2; exit 2 ;;
    esac
done

docker compose "${files[@]}" "${up[@]}"

if ! $view; then
    exit 0
fi
if ! command -v lazydocker > /dev/null; then
    echo "lazydocker is not installed; the stack is running. Logs: docker compose ${files[*]} logs -f" >&2
    exit 0
fi
exec lazydocker "${files[@]}"
