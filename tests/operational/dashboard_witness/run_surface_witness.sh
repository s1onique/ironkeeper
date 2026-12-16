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
if [ "$status" -ne 0 ]; then exit "$status"; fi
# Fail closed on the inner report. The script's own `quit(1)` is not propagated
# by this shell, so the transcript is judged directly: the terminal summary must
# be present (a crash produces none) and must report zero failures.
if ! grep -q "^passed: " "$OUT"; then
  echo "witness report absent - treated as failure"; exit 1; fi
if ! grep -q "failed: 0$" "$OUT"; then
  echo "witness report states failures"; exit 1; fi
exit 0
