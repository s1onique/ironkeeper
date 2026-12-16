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
if [ "$status" -ne 0 ]; then exit "$status"; fi
# Fail closed on the inner report. The script's own `quit(1)` is not propagated
# by this shell, so the transcript is judged directly: the terminal summary must
# be present (a crash produces none) and must report zero failures.
if ! grep -q "^passed: " "$OUT"; then
  echo "witness report absent - treated as failure"; exit 1; fi
if ! grep -q "failed: 0$" "$OUT"; then
  echo "witness report states failures"; exit 1; fi
exit 0
