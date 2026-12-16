#!/usr/bin/env bash
# Causal reversals for the presentation witnesses.
#
# Every reversal mutates a **disposable copy** of the embedded document and points
# the asset extractor at it through IRK_DASHBOARD_SOURCE. The accepted source is
# never written to; the script re-hashes it before and after and refuses to report
# a result if the digest moved.
#
#   usage: run_reversals.sh [output-dir]
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
SRC="$ROOT/src/ironkeeper/service/dashboard.nim"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
ACCEPTED=$(shasum -a 256 "$SRC" | cut -d' ' -f1)
echo "accepted source sha256 $ACCEPTED"
FAILED=0

# reverse <id> <runner> <old> <new>
reverse() {
  local id=$1 runner=$2 old=$3 new=$4
  local copy="$WORK/$id.nim" out="$WORK/$id.out"
  cp "$SRC" "$copy"
  python3 - "$copy" "$old" "$new" <<'PY'
import pathlib, sys
path, old, new = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3]
text = path.read_text()
count = text.count(old)
if count != 1:
    sys.exit("anchor matched %d times" % count)
path.write_text(text.replace(old, new))
PY
  if [ $? -ne 0 ]; then
    echo "ANCHOR-REFUSED $id"
    FAILED=$((FAILED + 1))
    rm -f "$copy"
    return
  fi
  IRK_DASHBOARD_SOURCE="$copy" bash \
    "$ROOT/tests/operational/dashboard_witness/$runner" "$out" >/dev/null 2>&1
  local rc=$?
  # A reversal discriminates only when the inner witnesses actually failed:
  # a non-zero wrapper status with no witness failure is not evidence.
  local broke
  broke=$(grep -c '^FAIL' "$out" 2>/dev/null)
  broke=${broke:-0}
  if [ "$rc" -eq 0 ] || [ "$broke" -eq 0 ]; then
    echo "NOT-DISCRIMINATED $id (exit $rc, witness failures $broke)"
    FAILED=$((FAILED + 1))
  else
    echo "DISCRIMINATED $id (exit $rc) $(grep -m4 '^FAIL' "$out" | cut -c6-12 | tr '\n' ' ')"
  fi
  echo "  witness failures: $(grep -c '^FAIL' "$out")"
  grep '^FAIL' "$out" | head -4 | sed 's/^/  /'
  rm -f "$copy"
}

# reverse_regex <id> <runner> <pattern> <expected-matches>
# Some properties are guarded in more than one place. Removing a single copy then
# changes nothing, and the reversal must show the property depends on the guard
# rather than on luck: every copy is removed and the match count must be exact.
reverse_regex() {
  local id=$1 runner=$2 pattern=$3 expect=$4
  local copy="$WORK/$id.nim" out="$WORK/$id.out"
  cp "$SRC" "$copy"
  python3 - "$copy" "$pattern" "$expect" <<'RGPY'
import pathlib, re, sys
path, pattern, expect = pathlib.Path(sys.argv[1]), sys.argv[2], int(sys.argv[3])
text = path.read_text()
mutated, count = re.subn(pattern, "", text, flags=re.M)
if count != expect:
    sys.exit("pattern matched %d times, expected %d" % (count, expect))
path.write_text(mutated)
RGPY
  if [ $? -ne 0 ]; then
    echo "ANCHOR-REFUSED $id"
    FAILED=$((FAILED + 1))
    rm -f "$copy"
    return
  fi
  IRK_DASHBOARD_SOURCE="$copy" bash     "$ROOT/tests/operational/dashboard_witness/$runner" "$out" >/dev/null 2>&1
  local rc=$?
  local broke
  broke=$(grep -c '^FAIL' "$out" 2>/dev/null)
  broke=${broke:-0}
  if [ "$rc" -eq 0 ] || [ "$broke" -eq 0 ]; then
    echo "NOT-DISCRIMINATED $id (exit $rc, witness failures $broke)"
    FAILED=$((FAILED + 1))
  else
    echo "DISCRIMINATED $id (exit $rc)"
  fi
  grep '^FAIL' "$out" | head -4 | sed 's/^/  /'
  rm -f "$copy"
}

# NV01 - an established direct-I/O mode is reported as unavailable.
reverse NV01 run_surface_witness.sh \
  'if(value===true){return "direct I/O"}' \
  'if(value===true){return null}'

# NV02 - the device capacity is substituted for the requested extent.
reverse NV02 run_surface_witness.sh \
  'var requested=receiptExact(coverage,"bytes_requested");' \
  'var requested=receiptExact(coverage,"capacity_bytes");'

# NV03 - an absent reader-error count becomes a fabricated zero.
reverse NV03 run_surface_witness.sh \
  'if(value===undefined||value===null){return null}
 var text=String(value);' \
  'if(value===undefined||value===null){return "0"}
 var text=String(value);'

# NV06 - the stale-surface-response guard is removed from every site that has it.
reverse_regex NV06 run_surface_witness.sh \
  '^ *if\(ui\.surfaceGen!==generation\)\{return\}
' 3

# NV07 - focus is restored to a non-focusable container.
reverse NV07 run_accessibility_witness.sh \
  'if(!target&&document.querySelector){
  target=document.querySelector("#filters .chip")}' \
  'if(!target){target=document.getElementById("detail")}'

# NV08 - a tab's aria-controls names a panel that does not exist.
reverse NV08 run_accessibility_witness.sh \
  'b.setAttribute("aria-controls",tabPanelId(name));' \
  'b.setAttribute("aria-controls",tabPanelId(name)+"x");'

# NV09 - capacity is accumulated through unsafe floating-point addition.
reverse NV09 run_arithmetic_witness.sh \
  'if(!/^[0-9]+$/.test(a)||!/^[0-9]+$/.test(b)){return ""}' \
  'return String(Number(a)+Number(b))'

# NV04 - the derived presentation asserts that it *is* the original classification.
# (A first attempt reversed the renderDerivedPanel heading, which D06 does not
# assert on; that reversal is recorded in the evidence as mis-aimed, not as a
# weakness of the implementation. This one reverses the claim itself.)
reverse NV04 run_diagnostic_witness.sh \
  '. It is distinct "+' \
  '. It is not distinct "+'

# NV-C01 - the checkpoint publication member is read from a name the producer
# never writes (the F14 defect: `publication_sha256` instead of the incumbent
# `publication_digest`). S08 still passes under this reversal, because a receipt
# without the wrong member also renders as unavailable; S13 is the witness that
# discriminates, since a valid digest stops being visible.
reverse_regex NV-C01 run_surface_witness.sh \
  'pub\.publication_digest' 2

# NV-R01 - the receipt identity guard is made permissive, so a document that
# names another job is admitted and rendered against the selected device.
reverse NV-R01 run_surface_witness.sh \
  ' return named>0&&matched===named}' \
  ' return true}'

# NV-D02 - the derived document's source-receipt binding is no longer checked,
# so an interpretation naming a non-digest is admitted to the positive cache.
reverse NV-D02 run_diagnostic_witness.sh \
  '  if(!diagDigestShape(doc.binding.source_receipt_sha256)){return false}}' \
  '  if(false){return false}}'

# NV-D03 - partial completeness is promoted to positive completeness: both
# "Partial evidence" verdicts are removed, so the function falls through to
# "Established" for a capture that is only a prefix of what was declared.
reverse_regex NV-D03 run_diagnostic_witness.sh \
  'return "Partial evidence"' 2

# NV-F01 - the later-operator-decision guard is removed, so a signature captured
# before the rebuild is re-applied over a decision the operator made while the
# request was in flight. FO02 and FO04 are the witnesses that must break.
reverse NV-F01 run_diagnostic_witness.sh \
  ' if(currentKey!==signature){return}' \
  ' if(false){return}'

# NV10 - the raw original receipt control no longer reaches the receipt route.
reverse NV10 run_diagnostic_witness.sh \
  'open("/api/v1/diagnostics/"+encodeURIComponent(jobId)+"/receipt",' \
  'open("/api/v1/diagnostics/"+encodeURIComponent(jobId)+"/events/0",'

AFTER=$(shasum -a 256 "$SRC" | cut -d' ' -f1)
echo "restored source sha256 $AFTER"
if [ "$AFTER" != "$ACCEPTED" ]; then
  echo "SOURCE-MUTATED revision=1"
  exit 2
fi
echo "restored_source_digest == accepted_source_digest"
echo "reversal_remnants $(find "$WORK" -name 'NV*.nim' | wc -l | tr -d ' ')"
if [ "$FAILED" -ne 0 ]; then
  echo "reversals without discrimination: $FAILED"
  exit 1
fi
echo "all reversals discriminated"
