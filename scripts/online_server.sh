#!/usr/bin/env bash
# A match server for online matches on this machine (docs/online.md): the same Worker the deployed server runs,
# under `wrangler dev` (Node 20+; npx fetches wrangler the first time). Nothing is deployed and nothing costs money.
#   scripts/online_server.sh [port]            default 8799
#   then point the game at it: the Server field in Play Online, or NB_ONLINE_SERVER=ws://127.0.0.1:8799
# Env: HOST=0.0.0.0 to let other machines on the LAN in (they use ws://<this machine's address>:<port>);
#      GRACE_MS=10000 for a shorter reconnect window (tests; the server's default is 30000).
set -euo pipefail
cd "$(dirname "$0")/../web/online"
PORT="${1:-8799}"
ARGS=(dev --port "$PORT" --ip "${HOST:-127.0.0.1}")
if [ -n "${GRACE_MS:-}" ]; then
	ARGS+=(--var "NB_GRACE_MS:$GRACE_MS")
fi
exec npx --yes wrangler@4 "${ARGS[@]}"
