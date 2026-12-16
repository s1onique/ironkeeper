#!/usr/bin/env bash
# W1 focused probe runner: extract the real dashboard asset, concatenate the
# shim, the asset and the probe, and execute on JavaScriptCore (the incumbent
# frontend witness engine). Exits non-zero when any case disagrees with its
# expected admission, so the probe can be used as a RED/GREEN oracle.
#
#   $1  output path for the probe transcript
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
JSC=${JSC:-/System/Library/Frameworks/JavaScriptCore.framework/Versions/A/Helpers/jsc}
OUT=${1:-/tmp/w1-receipt-probe.out}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
python3 "$ROOT/tests/operational/dashboard_witness/extract_dashboard_asset.py" "$ROOT" > "$WORK/dashboard.js"
{
  cat "$ROOT/tests/operational/dashboard_witness/frontend_shim.js"
  cat "$WORK/dashboard.js"
  cat "$ROOT/tests/operational/dashboard_witness/probe_w1_receipts.js"
} > "$WORK/run.js"
"$JSC" "$WORK/run.js" > "$OUT" 2>&1; status=$?
cat "$OUT"
if [ "$status" -ne 0 ]; then
  echo "W1-PROBE-EXEC-STATUS=$status (engine failure)"
  exit "$status"
fi
total=$(grep -c '^W1-CASE ' "$OUT" || true)
mismatches=$(grep -c 'MISMATCH' "$OUT" || true)
echo "W1-PROBE-CASES=$total MISMATCHES=$mismatches"
[ "$total" -eq 13 ] || { echo "W1-PROBE-INCOMPLETE: expected 13 cases, observed $total"; exit 2; }
[ "$mismatches" -eq 0 ] || { echo "W1-PROBE-FAIL"; exit 1; }
echo "W1-PROBE-PASS"
