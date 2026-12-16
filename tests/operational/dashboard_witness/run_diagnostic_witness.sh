#!/usr/bin/env bash
# Execute the diagnostic presentation witnesses (D01-D20) against the real
# embedded dashboard asset, with the conserved projection, interpretation and
# event-page documents of job-20261214T122710Z-0001.
#
#   $1  output path for the witness transcript
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
JSC=${JSC:-/System/Library/Frameworks/JavaScriptCore.framework/Versions/A/Helpers/jsc}
EVIDENCE=${EVIDENCE:-$ROOT/.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C1}
OUT=${1:-/tmp/diagnostic-witness.out}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
python3 "$ROOT/tests/operational/dashboard_witness/extract_dashboard_asset.py" "$ROOT" > "$WORK/dashboard.js"
{
  cat "$ROOT/tests/operational/dashboard_witness/frontend_shim.js"
  cat "$WORK/dashboard.js"
  printf 'var __diagProjection = '
  cat "$EVIDENCE/diag-projection.json"
  printf ';\nvar __diagInterpretation = '
  cat "$EVIDENCE/diag-interpretation.json"
  printf ';\nvar __diagEvents1 = '
  cat "$EVIDENCE/diag-events1.json"
  printf ';\n'
  cat "$ROOT/tests/operational/dashboard_witness/diagnostic_witness.js"
} > "$WORK/run.js"
"$JSC" "$WORK/run.js" > "$OUT" 2>&1; status=$?; cat "$OUT"
# The transcript is judged by the strict runner against an INDEPENDENT declared
# roster, never by the permissive summary greps this script used to carry. Those
# greps admitted `passed: 0 failed: 0`, an incomplete population, duplicate
# identities, contradictory results and more than one terminal summary, so they
# could not tell "everything passed" from "nothing ran". The real jsc exit status
# is passed through so a failed execution carrying a clean-looking summary is
# refused (WR09) instead of being swallowed by the wrapper.
python3 "$ROOT/tests/operational/dashboard_witness/witness_runner.py" \
  --output "$OUT" \
  --manifest "$ROOT/tests/operational/dashboard_witness/expected-diagnostic.txt" \
  --exec-status "$status" \
  --expect-fail "${IRK_EXPECT_FAIL:-}"
exit $?
