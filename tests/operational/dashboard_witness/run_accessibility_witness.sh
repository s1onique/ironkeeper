#!/usr/bin/env bash
# Execute the accessibility and focus-lifecycle witnesses (K01-K16) against the
# real embedded dashboard asset.
#
#   $1  output path for the witness transcript
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
JSC=${JSC:-/System/Library/Frameworks/JavaScriptCore.framework/Versions/A/Helpers/jsc}
OUT=${1:-/tmp/accessibility-witness.out}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
python3 "$ROOT/tests/operational/dashboard_witness/extract_dashboard_asset.py" "$ROOT" > "$WORK/dashboard.js"
{
  cat "$ROOT/tests/operational/dashboard_witness/frontend_shim.js"
  cat "$WORK/dashboard.js"
  cat "$ROOT/tests/operational/dashboard_witness/accessibility_witness.js"
} > "$WORK/run.js"
# The engine status is CAPTURED, not propagated. Under `set -e` a bare
# failing invocation aborted the entry point here, so a crashed engine was
# refused by an unexplained exit instead of by the runner verdict that
# judges it (WR09). The status is handed to the runner, which decides.
if "$JSC" "$WORK/run.js" > "$OUT" 2>&1; then status=0; else status=$?; fi
cat "$OUT"
# The transcript is judged by the strict runner against an INDEPENDENT declared
# roster, never by the permissive summary greps this script used to carry. Those
# greps admitted `passed: 0 failed: 0`, an incomplete population, duplicate
# identities, contradictory results and more than one terminal summary, so they
# could not tell "everything passed" from "nothing ran". The real jsc exit status
# is passed through so a failed execution carrying a clean-looking summary is
# refused (WR09) instead of being swallowed by the wrapper.
python3 "$ROOT/tests/operational/dashboard_witness/witness_runner.py" \
  --output "$OUT" \
  --manifest "$ROOT/tests/operational/dashboard_witness/expected-accessibility.txt" \
  --exec-status "$status" \
  --expect-fail "${IRK_EXPECT_FAIL:-}"
exit $?
