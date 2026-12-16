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
  # The historical fixture is injected as `null` when it is absent. An absent
  # fixture must be judged by the witness that is supposed to exercise it, so
  # RC20 fails *explicitly* ("compatibility not exercised") instead of the
  # runner aborting on an unrelated `cat` error before any witness ran. The
  # absence control therefore discriminates RC20 rather than the file system.
  if [ -f "$RECEIPT" ]; then
    printf 'var __surfaceReceipt = '
    cat "$RECEIPT"
    printf ';\n'
  else
    printf 'var __surfaceReceipt = null;\n'
  fi
  cat "$ROOT/tests/operational/dashboard_witness/surface_witness.js"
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
  --manifest "$ROOT/tests/operational/dashboard_witness/expected-surface.txt" \
  --exec-status "$status" \
  --expect-fail "${IRK_EXPECT_FAIL:-}"
exit $?
