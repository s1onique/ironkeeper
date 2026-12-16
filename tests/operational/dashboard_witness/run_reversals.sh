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
RESULTS="$WORK/reversal-results.txt"
: > "$RESULTS"
ACCOUNTING="${REVERSAL_ACCOUNTING:-/dev/null}"
[ "$ACCOUNTING" = "/dev/null" ] || : > "$ACCOUNTING"

# reverse <id> <runner> <old> <new>
reverse() {
  local id=$1 runner=$2 old=$3 new=$4 expected=${5:-}
  # An undeclared reversal is refused BEFORE it runs. Without a declaration the
  # equality check below cannot run at all, which let "something failed" pass as
  # evidence. A reversal whose expected failing set nobody stated is not a
  # causal control, so it is not executed and not reported as discriminated.
  if [ -z "$expected" ]; then
    echo "UNDECLARED $id (no independent expected-failure set declared)"
    FAILED=$((FAILED + 1))
    printf '%s FAIL\n' "$id" >> "$RESULTS"
    return
  fi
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
    printf '%s FAIL\n' "$id" >> "$RESULTS"
    rm -f "$copy"
    return
  fi
  IRK_DASHBOARD_SOURCE="$copy" IRK_EXPECT_FAIL="$expected" bash \
    "$ROOT/tests/operational/dashboard_witness/$runner" "$out" >/dev/null 2>&1
  local rc=$?
  # The INNER authority decides. The runner was handed the declared
  # expected-failure set, so rc == 0 means: the roster was complete, the failures
  # were exactly the declared ones, the positive witnesses were present, the
  # campaign ended at its single terminal summary and the engine completed
  # (WR03/WR09/WR10/WR13/WR14/WR16). Counting `^FAIL` labels here cannot establish
  # any of that, which is the defect this replaces.
  local broke
  broke=$(grep -c '^FAIL' "$out" 2>/dev/null)
  broke=${broke:-0}
  local observed expected_norm
  observed=$(grep '^FAIL' "$out" 2>/dev/null | awk '{print $2}' | sort -u | tr '\n' ',')
  if [ -n "$expected" ]; then
    # Discrimination must be the DECLARED property. A reversal that broke an
    # unrelated witness proves nothing about the authority it mutated, so the
    # observed failing set must EQUAL the declared one: a superset is as
    # unacceptable as an empty set, and "something failed" is not evidence.
    expected_norm=$(printf '%s' "$expected" | tr ',' '\n' | sort -u | tr '\n' ',')
    if [ "$observed" != "$expected_norm" ]; then
      echo "NOT-DISCRIMINATED $id (declared [$expected] observed [$observed])"
      FAILED=$((FAILED + 1))
      printf '%s FAIL\n' "$id" >> "$RESULTS"
      printf 'REVERSAL %s authority=%s expected=%s observed=%s exit=%s original=%s restored=%s\n' \
        "$id" "$runner" "$expected_norm" "$observed" "$rc" "$ACCEPTED" \
        "$(shasum -a 256 "$SRC" | cut -d' ' -f1)" >> "$ACCOUNTING"
      rm -f "$copy"
      return
    fi
  fi
  if [ "$rc" -ne 0 ]; then
    echo "NOT-DISCRIMINATED $id (inner authority refused the declared expected-failure campaign: exit $rc, witness failures $broke)"
    FAILED=$((FAILED + 1))
    printf '%s FAIL\n' "$id" >> "$RESULTS"
  else
    echo "DISCRIMINATED $id (inner authority admitted the declared expected-failure campaign) $(grep -m4 '^FAIL' "$out" | cut -c6-12 | tr '\n' ' ')"
    printf '%s PASS\n' "$id" >> "$RESULTS"
    printf 'REVERSAL %s authority=%s expected=%s observed=%s exit=%s original=%s restored=%s\n' \
      "$id" "$runner" "${expected_norm:-UNDECLARED}" "$observed" "$rc" "$ACCEPTED" \
      "$(shasum -a 256 "$SRC" | cut -d' ' -f1)" >> "$ACCOUNTING"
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
  local id=$1 runner=$2 pattern=$3 expect=$4 expected=${5:-}
  # The same refusal as `reverse`: a reversal without an independently declared
  # expected-failure set is not executed, because the equality check that gives
  # it meaning cannot run without one.
  if [ -z "$expected" ]; then
    echo "UNDECLARED $id (no independent expected-failure set declared)"
    FAILED=$((FAILED + 1))
    printf '%s FAIL\n' "$id" >> "$RESULTS"
    return
  fi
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
    printf '%s FAIL\n' "$id" >> "$RESULTS"
    rm -f "$copy"
    return
  fi
  IRK_DASHBOARD_SOURCE="$copy" IRK_EXPECT_FAIL="$expected" bash     "$ROOT/tests/operational/dashboard_witness/$runner" "$out" >/dev/null 2>&1
  local rc=$?
  local broke
  broke=$(grep -c '^FAIL' "$out" 2>/dev/null)
  broke=${broke:-0}
  local observed expected_norm
  observed=$(grep '^FAIL' "$out" 2>/dev/null | awk '{print $2}' | sort -u | tr '\n' ',')
  if [ -n "$expected" ]; then
    # Discrimination must be the DECLARED property. A reversal that broke an
    # unrelated witness proves nothing about the authority it mutated, so the
    # observed failing set must EQUAL the declared one: a superset is as
    # unacceptable as an empty set, and "something failed" is not evidence.
    expected_norm=$(printf '%s' "$expected" | tr ',' '\n' | sort -u | tr '\n' ',')
    if [ "$observed" != "$expected_norm" ]; then
      echo "NOT-DISCRIMINATED $id (declared [$expected] observed [$observed])"
      FAILED=$((FAILED + 1))
      printf '%s FAIL\n' "$id" >> "$RESULTS"
      printf 'REVERSAL %s authority=%s expected=%s observed=%s exit=%s original=%s restored=%s\n' \
        "$id" "$runner" "$expected_norm" "$observed" "$rc" "$ACCEPTED" \
        "$(shasum -a 256 "$SRC" | cut -d' ' -f1)" >> "$ACCOUNTING"
      rm -f "$copy"
      return
    fi
  fi
  if [ "$rc" -ne 0 ]; then
    echo "NOT-DISCRIMINATED $id (inner authority refused the declared expected-failure campaign: exit $rc, witness failures $broke)"
    FAILED=$((FAILED + 1))
    printf '%s FAIL\n' "$id" >> "$RESULTS"
  else
    echo "DISCRIMINATED $id (inner authority admitted the declared expected-failure campaign)"
    printf '%s PASS\n' "$id" >> "$RESULTS"
    printf 'REVERSAL %s authority=%s expected=%s observed=%s exit=%s original=%s restored=%s\n' \
      "$id" "$runner" "${expected_norm:-UNDECLARED}" "$observed" "$rc" "$ACCEPTED" \
      "$(shasum -a 256 "$SRC" | cut -d' ' -f1)" >> "$ACCOUNTING"
  fi
  grep '^FAIL' "$out" | head -4 | sed 's/^/  /'
  rm -f "$copy"
}

# NV01 - an established direct-I/O mode is reported as unavailable.
reverse NV01 run_surface_witness.sh \
  'if(value===true){return "direct I/O"}' \
  'if(value===true){return null}' 'S01,S11,S12'

# NV02 - the device capacity is substituted for the requested extent.
reverse NV02 run_surface_witness.sh \
  'var requested=receiptExact(coverage,"bytes_requested");' \
  'var requested=receiptExact(coverage,"capacity_bytes");' 'S03'

# NV03 - an absent reader-error count becomes a fabricated zero.
reverse NV03 run_surface_witness.sh \
  'if(value===undefined||value===null){return null}
 var text=String(value);' \
  'if(value===undefined||value===null){return "0"}
 var text=String(value);' 'S06'

# NV06 - the stale-surface-response guard is removed from every site that has it.
reverse_regex NV06 run_surface_witness.sh \
  '^ *if\(ui\.surfaceGen!==generation\)\{return\}
' 3 'S10'

# NV07 - focus is restored to a non-focusable container.
reverse NV07 run_accessibility_witness.sh \
  'if(!target&&document.querySelector){
  target=document.querySelector("#filters .chip")}' \
  'if(!target){target=document.getElementById("detail")}' 'K05'

# NV08 - a tab's aria-controls names a panel that does not exist.
reverse NV08 run_accessibility_witness.sh \
  'b.setAttribute("aria-controls",tabPanelId(name));' \
  'b.setAttribute("aria-controls",tabPanelId(name)+"x");' 'K10'

# NV09 - capacity is accumulated through unsafe floating-point addition.
reverse NV09 run_arithmetic_witness.sh \
  'if(!/^[0-9]+$/.test(a)||!/^[0-9]+$/.test(b)){return ""}' \
  'return String(Number(a)+Number(b))' 'N02,N03'

# NV-N01 (F21) - the exact-integer rule is replaced by the former unsafe
# stringification, so a Number that has already lost its low digits is rendered
# as an exact decimal string. The precision classes of RC14 must break; a
# witness that merely compared inequality against the literal `9007199254740993`
# would still pass here, which is precisely why it was replaced.
reverse NV-N01 run_surface_witness.sh \
  ' if(typeof value==="number"){
  return Number.isSafeInteger(value)&&value>=0?String(value):""}
 if(typeof value!=="string"){return ""}
 return /^[0-9]+$/.test(value)?value:""}' \
  ' var text=String(value);
 return /^[0-9]+$/.test(text)?text:""}' 'RC14,RC34'

# NV-N02 (F21) - the receipt boundary bypasses the shared rule and stringifies the
# member directly, so a boolean, an exponent or an array member becomes an
# apparently exact figure. The receipt half of RC14 must break on its own.
reverse NV-N02 run_surface_witness.sh \
  ' var text=exactIntegerText(obj[key]);' \
  ' var member=obj[key];
 if(member===undefined||member===null){return null}
 var text=String(member);' 'RC14'

# NV-R02 (F22) - identity-only admission is restored: all THREE admission gates
# are removed, so a document that merely names the job is cached again. The
# declared population is every witness whose property one of these gates
# provides, derived from what each witness asserts:
#   family gate           -> RC04 (a diagnostic receipt admitted as surface), RC19
#   positive-evidence gate -> RC05 (identity only), RC21 (known operation, no evidence)
#   coverage-consistency   -> RC22 (array shape), RC23 (complete beside 1 of 100),
#                            RC24 (complete=false beside 200 of 100 and 10001 bp)
#   vocabulary + ceiling   -> RC31 (invented operation family), RC32 (basis points
#                            above the maximum with no completion claim). These
#                            joined the population when they were added as the
#                            dedicated witnesses for NV-R03 and NV-R04: stripping
#                            every gate also strips the two rules that refuse
#                            them, so they must break here as well. They are not
#                            padding - before they existed, no document in this
#                            population was refused by those two rules alone.
# A SUBSET declaration must not pass: the equality check refuses a superset as
# firmly as an empty set, which is how the stale two-witness declaration was
# caught once F22 added RC21-RC24.
reverse NV-R02 run_surface_witness.sh \
  ' if(!surfaceOperationFamily(doc)){return false}
 if(!surfaceCoverageConsistent(doc)){return false}
 if(!surfaceEvidenceEstablished(doc)){return false}
' \
  '' 'RC04,RC05,RC19,RC21,RC22,RC23,RC24,RC31,RC32,RC33,RC34'

# NV-R03 (F22) - the family test falls back to refusing one known diagnostic name
# instead of requiring membership in the server's closed vocabulary, so an
# unknown or invented operation family is admitted as surface evidence.
reverse NV-R03 run_surface_witness.sh \
  '  return typeof op==="string"&&surfaceOperationNames.indexOf(op)>=0}' \
  '  return typeof op==="string"&&op!=="sas_diagnostics"}' 'RC31'

# NV-R04 (F22) - the basis-point ceiling is removed at BOTH authorities that
# enforce it: the bare range guard and the agreement between the published basis
# points and the exact covered-byte ratio. Removing only the first copy left the
# second refusing the receipt, so the reversal discriminated nothing - the same
# defect the ISO-style "guarded in more than one place" reversals exist to catch.
reverse_regex NV-R04 run_surface_witness.sh \
  'if\(basis!==""&&exactDecimalGreater\(basis,"10000"\)\)\{return false\}|if\(expected!==null&&!exactDecimalEqual\(basis,expected\)\)\{return false\}' \
  2 'RC32,RC33,RC34'

# NV04 - the derived presentation asserts that it *is* the original classification.
# (A first attempt reversed the renderDerivedPanel heading, which D06 does not
# assert on; that reversal is recorded in the evidence as mis-aimed, not as a
# weakness of the implementation. This one reverses the claim itself.)
reverse NV04 run_diagnostic_witness.sh \
  '. It is distinct "+' \
  '. It is not distinct "+' 'D06'

# NV-C01 - the checkpoint publication member is read from a name the producer
# never writes (the F14 defect: `publication_sha256` instead of the incumbent
# `publication_digest`). S08 still passes under this reversal, because a receipt
# without the wrong member also renders as unavailable; S13 is the witness that
# discriminates, since a valid digest stops being visible.
reverse_regex NV-C01 run_surface_witness.sh \
  'pub\.publication_digest' 2 'S13'

# NV-R01 - the receipt identity guard is made permissive, so a document that
# names another job is admitted and rendered against the selected device.
reverse NV-R01 run_surface_witness.sh \
  ' return named>0&&matched===named}' \
  ' return true}' 'RC03,S10b'

# NV-D01 (F29) - the ORIGINAL/DERIVED selection decision itself is mutated: every
# document is judged as a derived interpretation, so an original projection can no
# longer be admitted as original evidence. The first attempt mutated only the
# cached `derived` flag, which no consumer reads, so it discriminated nothing -
# mutating unobservable state is not evidence of a strong implementation.
reverse NV-D01 run_diagnostic_witness.sh \
  ' if(derived){' \
  ' if(true){' \
  'D14c,D20'

# NV-D01b (F29) - the selection is inverted: every document is judged as ORIGINAL
# evidence, so a derived interpretation is substituted for the evidence it
# interprets and its binding contract is never applied. D14b is the witness that
# makes this detectable: the positive derived-admission case.
reverse NV-D01b run_diagnostic_witness.sh \
  ' if(derived){' \
  ' if(false){' \
  'D14b'

# NV-D01d (F29) - the expiry is applied to EVERY cache class, so an original
# projection acquires a derived interpretation's lifetime and established
# original evidence is silently discarded. D14c is the witness that makes this
# detectable: an original survives far beyond the derived lifetime.
reverse NV-D01d run_diagnostic_witness.sh \
  'if(entry.derived&&(Date.now()-entry.at)>diagDerivedTtlMs){' \
  'if((Date.now()-entry.at)>diagDerivedTtlMs){' \
  'D14c'

# NV-D01c (F29) - the binding to the REQUESTED job is no longer checked, so an
# interpretation of another run's receipt is admitted under this job's key.
reverse NV-D01c run_diagnostic_witness.sh \
  'if(String(doc.binding.job_id===undefined?"":doc.binding.job_id)!==requested){
   return false}' \
  'if(false){return false}' \
  'D14'

# NV-D02 - the derived document's source-receipt binding is no longer checked,
# so an interpretation naming a non-digest is admitted to the positive cache.
reverse NV-D02 run_diagnostic_witness.sh \
  '  if(!diagDigestShape(doc.binding.source_receipt_sha256)){return false}}' \
  '  if(false){return false}}' 'D14'

# NV-D03 - partial completeness is promoted to positive completeness, so a
# capture that is only a prefix of what was declared reads as Established.
# RE-AIMED after F23: the original anchor was the literal 'return "Partial
# evidence"', which occurred twice before the correction. F23 replaced those
# returns with a computed label ("partial":"Partial evidence" plus a
# de-duplicating wrapper), so that literal now occurs zero times and the
# reversal was being refused as ANCHOR-REFUSED. The defect it must reproduce is
# unchanged, and the gate that now decides between partial and established is
# the explicit-completeness test itself: widening it to any known state makes
# every partial capture fall through to "Established".
reverse NV-D03 run_diagnostic_witness.sh \
  ' if(String(state)==="complete"){return "Established"}' \
  ' if(true){return "Established"}' 'D11,DS04'

# NV-F01 - the later-operator-decision guard is removed, so a signature captured
# before the rebuild is re-applied over a decision the operator made while the
# request was in flight. FO02 and FO04 are the witnesses that must break.
reverse NV-F01 run_diagnostic_witness.sh \
  ' if(currentKey!==signature){return}' \
  ' if(false){return}' 'FO02,FO04'

# NV10 - the raw original receipt control no longer reaches the receipt route.
reverse NV10 run_diagnostic_witness.sh \
  'open("/api/v1/diagnostics/"+encodeURIComponent(jobId)+"/receipt",' \
  'open("/api/v1/diagnostics/"+encodeURIComponent(jobId)+"/events/0",' 'D07'

AFTER=$(shasum -a 256 "$SRC" | cut -d' ' -f1)
echo "restored source sha256 $AFTER"
if [ "$AFTER" != "$ACCEPTED" ]; then
  echo "SOURCE-MUTATED revision=1"
  exit 2
fi
echo "restored_source_digest == accepted_source_digest"
echo "reversal_remnants $(find "$WORK" -name 'NV*.nim' | wc -l | tr -d ' ')"
# The reversal population is judged by the STRICT runner against an INDEPENDENT
# declared roster, not by this script's own counter: a counter cannot tell a
# complete reversal population from a truncated one, which is the whole point of
# F24. A reversal that failed to discriminate is recorded as FAIL, so a missing
# reversal is WR03 and an unnecessary one is WR05.
TOTAL=$(wc -l < "$RESULTS" | tr -d ' ')
printf 'passed: %d  failed: %d\n' "$((TOTAL - FAILED))" "$FAILED" >> "$RESULTS"
# The failure count is NOT an execution status. Passing it as --exec-status made
# the runner read a crash in one place and a witness failure in another through
# the same channel. The roster below decides which reversals discriminated
# (WR03/WR10); the engine status of this campaign is 0 because it completed.
python3 "$ROOT/tests/operational/dashboard_witness/witness_runner.py" \
  --output "$RESULTS" \
  --manifest "$ROOT/tests/operational/dashboard_witness/expected-reversals.txt" \
  --exec-status 0
RUNNER_STATUS=$?
# The closing line is DERIVED from the verdict, never asserted. A campaign that
# refused a reversal must not close with the claim that every one discriminated:
# anyone reading the tail would take the claim and not the verdict above it.
if [ "$RUNNER_STATUS" -eq 0 ]; then
  echo "all reversals discriminated"
else
  echo "reversal campaign REFUSED (see RUNNER_VERDICT above)"
fi
exit "$RUNNER_STATUS"
