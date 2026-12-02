#!/usr/bin/env bash
# UI control registry check, non-blocking: scans the Swift files this change touches (git diff against the base) and prints
# any rule violation, splitting the ones on lines the change adds from those already in the touched files.
# Always exits 0 until the registry has proved itself; add --strict to scan.mjs to make "on added lines" fail.
#
#   scripts/ci/ui-registry-check.sh [base-ref]      # default: $GITHUB_BASE_REF as origin/<it>, else origin/main
#
# To run it as its own PR job (an ubuntu runner, free), a workflow needs this step after a checkout with fetch-depth: 0;
# the agent token could not push .github/workflows, so it is not wired there yet:
#   - name: UI control registry (non-blocking)
#     run: scripts/ci/ui-registry-check.sh
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BASE="${1:-}"
if [ -z "$BASE" ]; then BASE="origin/${GITHUB_BASE_REF:-main}"; fi
if ! git -C "$ROOT" rev-parse --verify --quiet "$BASE" >/dev/null; then
  echo "ui-registry: base $BASE not found (fetch it); skipped"; exit 0
fi
node "$ROOT/scripts/ui-registry/scan.mjs" --changed --base "$BASE" --root "$ROOT" || echo "ui-registry: scanner error (non-blocking)"
exit 0
