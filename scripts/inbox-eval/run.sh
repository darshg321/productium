#!/usr/bin/env bash
# Runs the box eval against the claude-server. Key: ../../.claude-server.key (git-ignored), URL: CS_URL or the preview
# server (CS_URL=https://productium.darsh.app for production). Swift comes from PATH (AGENTS.md has the toolchain).
# EVAL_AI=deepseek runs the evals on DeepSeek (Vercel AI Gateway through the same server) instead of Claude.
set -euo pipefail
cd "$(dirname "$0")"
command -v swift >/dev/null || { echo "swift isn't on PATH (see AGENTS.md)" >&2; exit 1; }
export CS_URL="${CS_URL:-https://preview.productium.darsh.app}"
export CS_KEY="${CS_KEY:-$(tr -d '[:space:]' < ../../.claude-server.key)}"
swift run -q InboxEval "$@" 2>&1 | grep -v -E '^(r[0-9]+ |0x|Images|Backtrace|\*\*\*|Platform|Thread|[0-9]+ \[ra\]|\s*$)'
