#!/usr/bin/env bash
# Keep a CLI agent (Claude Code, Codex, Aider, ...) visible on the dock.
# Usage: SMARTBAR_TOKEN=... ./examples/heartbeat.sh nova
set -euo pipefail
ID="${1:?participant id}"
exec smartbar heartbeat --id "$ID" --interval 30
