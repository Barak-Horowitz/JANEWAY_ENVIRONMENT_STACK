#!/usr/bin/env bash
# Stop and remove the stack's containers and network, whichever environment runs.
# Images and volumes (SAM 3's weights in hf_cache) are kept, so the next scripts/up.sh
# starts without rebuilding or downloading.
#
#   scripts/down.sh

set -euo pipefail
cd "$(dirname "$0")/.."

# The environment's container isn't in compose.yml: --remove-orphans removes it too.
docker compose -f compose.yml down --remove-orphans
