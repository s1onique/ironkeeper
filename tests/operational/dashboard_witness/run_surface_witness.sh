#!/usr/bin/env bash
# Execute the surface-evidence witnesses (S01-S12) against the real embedded
# dashboard asset.
#
# The script under test is extracted from `src/ironkeeper/service/dashboard.nim`
# at run time: the witness population therefore always exercises the current
# production document and cannot drift away from it.
#
#   $1  output path for the witness transcript
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
JSC=${JSC:-/System/Library/Frameworks/JavaScriptCore.framework/Versions/A/Helpers/jsc}
RECEIPT=${RECEIPT:-$ROOT/.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C1/surface-receipt-job-20261213T153619Z-0001.json}
OUT=${1:-/tmp/surface-witness.out}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
python3 "$ROOT/tests/operational/dashboard_witness/extract_dashboard_asset.py" "$ROOT" > "$WORK/dashboard.js"
{
  cat "$ROOT/tests/operational/dashboard_witness/frontend_shim.js"
  cat "$WORK/dashboard.js"
  printf 'var __surfaceReceipt = '
  cat "$RECEIPT"
  printf ';\n'
  cat "$ROOT/tests/operational/dashboard_witness/surface_witness.js"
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
  --manifest "$ROOT/tests/operational/dashboard_witness/expected-surface.txt" \
  --exec-status "$status" \
  --expect-fail "${IRK_EXPECT_FAIL:-}"
exit $?
