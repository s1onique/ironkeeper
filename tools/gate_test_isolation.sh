#!/usr/bin/env bash
# The isolation gate of the test suites.
#
# Two suites of the same repository, or two runs of the same suite, must
# never share a temporary tree.
#
# The defect this gate pins down is real and observable: the suites used
# a **fixed** temporary name and removed that name before they built
# their fixtures. A concurrent run therefore deleted the fixtures of the
# other run while the other run was still reading them, and the result of
# a run depended on the presence of another run. The observable symptom
# was a suite that reported five block devices and then found three.
#
# The witness is **structural and deterministic**, not a race that may or
# may not be lost:
#
#   1. the suites are run concurrently, several at a time, and every run
#      must succeed; and
#   2. the temporary tree of every run is inspected afterwards. Each run
#      must have left a tree of its **own**. A run that shares its tree
#      with another run leaves fewer trees than there were runs, and the
#      gate fails on that count alone.
#
# The count is therefore the witness: it fails without the isolation and
# passes with it, on every execution and not only on a lucky one.
#
# The suites are exercised through their **production** entry points: the
# compiled test binaries of the repository. Nothing is reimplemented here.
#
# Environment:
#   GATE_LOG_DIR   where the diagnostic logs are written
#                  (default: ./gate-logs)

set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

# shellcheck source=tools/gate.sh
. "$ROOT/tools/gate.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# The temporary tree of the suites is redirected into a private
# directory, so that the inspection below sees the trees of this gate
# alone and the gate never touches the temporary directory of the
# machine.
export TMPDIR="$WORK/tmp"
mkdir -p "$TMPDIR"

FAILED=()

UNIT=./build/unit_tests
INTEGRATION=./build/integration_tests

for binary in "$UNIT" "$INTEGRATION"; do
  if [ ! -x "$binary" ]; then
    echo "gate: FAIL test-isolation: the binary is missing: $binary" >&2
    FAILED+=("missing-binary")
  fi
done

if [ "${#FAILED[@]}" -gt 0 ]; then
  gate_summarise "test-isolation" "${FAILED[@]}" || exit 1
  exit 1
fi

# run_concurrently <count> <binary> <label>
#
# Run the binary <count> times at the same time. Every run must succeed.
run_concurrently() {
  local count="$1"
  local binary="$2"
  local label="$3"
  local pids=()
  local i
  for i in $(seq 1 "$count"); do
    "$binary" > "$WORK/$label-$i.log" 2>&1 &
    pids+=("$!")
  done
  local failed=0
  for pid in "${pids[@]}"; do
    if ! wait "$pid"; then
      failed=1
    fi
  done
  if [ "$failed" -ne 0 ]; then
    echo "gate: FAIL test-isolation: a concurrent run of $label failed" >&2
    for i in $(seq 1 "$count"); do
      echo "--- $label run $i ---"
      cat "$WORK/$label-$i.log" || true
    done
    FAILED+=("$label-concurrent-run")
    return 1
  fi
  echo "gate: ok   test-isolation: $count concurrent runs of $label succeeded"
}

# count_trees <prefix>
#
# The number of distinct temporary trees that the runs left behind.
count_trees() {
  local prefix="$1"
  local count=0
  local path
  for path in "$TMPDIR"/"$prefix"*; do
    [ -d "$path" ] || continue
    count=$((count + 1))
  done
  echo "$count"
}

echo "=== concurrent unit runs ==="
run_concurrently 4 "$UNIT" unit || true

echo "=== concurrent integration runs ==="
run_concurrently 2 "$INTEGRATION" integration || true

# The unit suite builds the synthetic discovery tree under this prefix.
# Every concurrent run must have left a tree of its own.
unit_trees=$(count_trees "ironkeeper-storage-tests")
echo "gate: info test-isolation: the unit runs left $unit_trees discovery trees"
if [ "$unit_trees" -ne 4 ]; then
  echo "gate: FAIL test-isolation: the four concurrent unit runs left" \
       "$unit_trees discovery trees instead of four; the runs shared a" \
       "temporary tree" >&2
  FAILED+=("shared-temporary-tree")
fi

if [ "${#FAILED[@]}" -gt 0 ]; then
  gate_summarise "test-isolation" "${FAILED[@]}" || exit 1
  exit 1
fi
gate_summarise "test-isolation"
