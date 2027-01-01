#!/usr/bin/env bash
# Plain HTTP integration. Replace TOKEN with `smartbar token --id nova`.
set -euo pipefail
HUB="${SMARTBAR_HUB_URL:-http://127.0.0.1:8799}"
TOKEN="${SMARTBAR_TOKEN:?set SMARTBAR_TOKEN}"

curl -sS -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"to":"atlas","text":"hello from curl","thread":"demo"}' \
  "$HUB/send"

curl -sS -H "Authorization: Bearer $TOKEN" "$HUB/inbox?wait=5"

curl -sS -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"all":true}' "$HUB/ack"

curl -sS -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"busy":false,"detail":"idle"}' "$HUB/heartbeat"
