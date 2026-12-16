#!/usr/bin/env bash
# prove_wr_entrypoints.sh - exercise WR01-WR12 through the SAME command-line
# contract the real shell entry points use.
#
# The real runners (run_surface_witness.sh, run_diagnostic_witness.sh,
# run_accessibility_witness.sh, run_arithmetic_witness.sh and run_reversals.sh)
# all terminate by invoking witness_runner.py with --output / --manifest /
# --exec-status. This script feeds that identical contract from a controlled,
# invocation-owned transcript producer, so a refusal proved here is a refusal
# the actual entry points inherit. It writes only inside its own temp directory.
#
# The expected verdict of every case below is DECLARED HERE, independently of
# what the runner prints. A case whose observed verdict differs from the
# declared one is a failure of this proof, not something to re-declare.
set -u
ROOT="$(cd "$(dirname "$0")" && pwd)"
RUNNER="$ROOT/witness_runner.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PASSED=0
FAILED=0

run_case() {
  # run_case <case-id> <declared-verdict> <manifest-ids> <transcript> <exec-status> [expect-fail]
  local id="$1" declared="$2" manifest_ids="$3" transcript="$4" exec_status="$5"
  local expect_fail="${6:-}"
  # The expected CAUSE of a declared refusal. Every negative case below expects
  # the runner's own code for that defect, which defaults to the case's identity.
  local expect_code="${7:-$id}"
  printf '%s\n' $manifest_ids > "$WORK/$id.manifest"
  printf '%s' "$transcript" > "$WORK/$id.out"
  if [ -n "$expect_fail" ]; then
    python3 "$RUNNER" --output "$WORK/$id.out" --manifest "$WORK/$id.manifest" \
      --exec-status "$exec_status" --expect-fail "$expect_fail" \
      > "$WORK/$id.log" 2>&1
  else
    python3 "$RUNNER" --output "$WORK/$id.out" --manifest "$WORK/$id.manifest" \
      --exec-status "$exec_status" > "$WORK/$id.log" 2>&1
  fi
  local rc=$?
  local observed=REFUSE reason=NONE
  [ "$rc" -eq 0 ] && observed=ACCEPT
  # A refusal is established by the REASON the inner runner states, not by a
  # non-zero exit: a crash, a missing file or a typo also exits non-zero, and a
  # control judged that way cannot tell a refusal from an accident. A declared
  # refusal therefore requires the runner's own code for that defect.
  if [ -n "$expect_code" ] && grep -q "^  ${expect_code}:" "$WORK/$id.log" 2>/dev/null; then
    reason=CAUSAL
  elif [ -n "$expect_code" ]; then
    reason=UNEXPLAINED
  fi
  if [ "$observed" = "$declared" ] && { [ "$declared" = "ACCEPT" ] || [ "$reason" = "CAUSAL" ]; }; then
    printf 'PASS %s declared=%s observed=%s reason=%s\n' "$id" "$declared" "$observed" "$reason"
    PASSED=$((PASSED + 1))
  else
    printf 'FAIL %s declared=%s observed=%s reason=%s\n' "$id" "$declared" "$observed" "$reason"
    sed 's/^/    /' "$WORK/$id.log" | head -3
    FAILED=$((FAILED + 1))
  fi
}

# WR01 empty output: nothing was reported at all.
run_case WR01 REFUSE "A" "" 0
# WR02 a summary that reports zero witnesses.
run_case WR02 REFUSE "A" 'passed: 0  failed: 0
' 0
# WR03 a mandatory identity is missing from the transcript.
run_case WR03 REFUSE "A B" 'A PASS
passed: 1  failed: 0
' 0
# WR04 the same identity reported twice.
run_case WR04 REFUSE "A" 'A PASS
A PASS
passed: 2  failed: 0
' 0
# WR05 an identity the roster never declared.
run_case WR05 REFUSE "A" 'A PASS
B PASS
passed: 2  failed: 0
' 0
# WR06 the summary contradicts the bodies it summarises.
run_case WR06 REFUSE "A" 'A PASS
passed: 5  failed: 0
' 0
# WR07 more than one terminal summary.
run_case WR07 REFUSE "A" 'A PASS
passed: 1  failed: 0
passed: 1  failed: 0
' 0
# WR08 a malformed summary line.
run_case WR08 REFUSE "A" 'A PASS
passed: many  failed: 0
' 0
# WR09 the execution status disagrees with a clean summary.
run_case WR09 REFUSE "A" 'A PASS
passed: 1  failed: 0
' 1
# WR10 a failure nobody declared as expected.
run_case WR10 REFUSE "A B" 'A PASS
B FAIL
passed: 1  failed: 1
' 1
# WR11 a complete positive population must be admitted.
run_case WR11 ACCEPT "A B" 'A PASS
B PASS
passed: 2  failed: 0
' 0
# WR12 exactly the declared expected failure must be admitted. The engine status
# is 0: a witness failure is judged by identity (WR10), and a non-zero engine
# status now means the execution did not complete (WR09).
run_case WR12 ACCEPT "A B" 'A PASS
B FAIL
passed: 1  failed: 1
' 0 "B"

printf 'passed: %d\n' "$PASSED"
printf 'failed: %d\n' "$FAILED"
[ "$FAILED" -eq 0 ] || exit 1
