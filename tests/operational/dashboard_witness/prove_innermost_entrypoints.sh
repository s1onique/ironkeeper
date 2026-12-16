#!/usr/bin/env bash
# prove_innermost_entrypoints.sh - F29: qualify the FIVE actual shell entry
# points at the boundary where they consume witness decisions.
#
# The incumbent proof (prove_wr_entrypoints.sh) invokes witness_runner.py
# directly, which establishes the runner's behaviour and nothing about the
# scripts that call it. Here every case goes through a real entry point:
# extraction, asset concatenation, engine invocation and the runner verdict all
# execute; only the engine is replaced by a controlled transcript producer
# (through the JSC override the entry points already honour). The declared
# verdict of each case is written here, independently of what the script prints.
set -u
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
DIR="$ROOT/tests/operational/dashboard_witness"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PASSED=0
FAILED=0

cat > "$WORK/stub-engine.sh" <<'STUB'
#!/usr/bin/env bash
# Controlled engine: emit a prepared transcript and exit with a prepared status.
cat "$STUB_TRANSCRIPT"
exit "$STUB_EXIT"
STUB
chmod +x "$WORK/stub-engine.sh"

emit() { # emit <manifest> [omit-id] [fail-id]
  local manifest="$1" omit="${2:-}" fail="${3:-}" id p=0 f=0
  while IFS= read -r id; do
    case "$id" in ''|'#'*) continue ;; esac
    [ "$id" = "$omit" ] && continue
    if [ -n "$fail" ] && [ "$id" = "$fail" ]; then
      printf 'FAIL %s controlled\n' "$id"; f=$((f + 1))
    else
      printf 'ok   %s controlled\n' "$id"; p=$((p + 1))
    fi
  done < "$manifest"
  printf 'passed: %d  failed: %d\n' "$p" "$f"
}

judge() { # judge <case-id> <declared> <rc>
  local id="$1" declared="$2" rc="$3" observed=REFUSE
  [ "$rc" -eq 0 ] && observed=ACCEPT
  if [ "$observed" = "$declared" ]; then
    printf 'PASS %s declared=%s observed=%s\n' "$id" "$declared" "$observed"
    PASSED=$((PASSED + 1))
  else
    printf 'FAIL %s declared=%s observed=%s\n' "$id" "$declared" "$observed"
    sed 's/^/    /' "$WORK/$id.log" 2>/dev/null | tail -4
    FAILED=$((FAILED + 1))
  fi
}

entry_case() { # entry_case <id> <declared> <script> <manifest> <omit> <fail> <stub-exit>
  local id="$1" declared="$2" script="$3" manifest="$4" omit="$5" fail="$6"
  local stub_exit="$7"
  emit "$DIR/$manifest" "$omit" "$fail" > "$WORK/$id.transcript"
  STUB_TRANSCRIPT="$WORK/$id.transcript" STUB_EXIT="$stub_exit" JSC="$WORK/stub-engine.sh" \
    bash "$DIR/$script" "$WORK/$id.out" > "$WORK/$id.log" 2>&1
  judge "$id" "$declared" "$?"
}

# E01-E03 run_surface_witness.sh
entry_case E01 ACCEPT run_surface_witness.sh expected-surface.txt "" "" 0
entry_case E02 REFUSE run_surface_witness.sh expected-surface.txt RC35 "" 0
entry_case E03 REFUSE run_surface_witness.sh expected-surface.txt "" "" 3
# E04-E06 run_diagnostic_witness.sh
entry_case E04 ACCEPT run_diagnostic_witness.sh expected-diagnostic.txt "" "" 0
entry_case E05 REFUSE run_diagnostic_witness.sh expected-diagnostic.txt D07 "" 0
entry_case E06 REFUSE run_diagnostic_witness.sh expected-diagnostic.txt "" "" 3
# E07-E09 run_accessibility_witness.sh
entry_case E07 ACCEPT run_accessibility_witness.sh expected-accessibility.txt "" "" 0
entry_case E08 REFUSE run_accessibility_witness.sh expected-accessibility.txt K16 "" 0
entry_case E09 REFUSE run_accessibility_witness.sh expected-accessibility.txt "" "" 3
# E10-E12 run_arithmetic_witness.sh
entry_case E10 ACCEPT run_arithmetic_witness.sh expected-arithmetic.txt "" "" 0
entry_case E11 REFUSE run_arithmetic_witness.sh expected-arithmetic.txt N09 "" 0
entry_case E12 REFUSE run_arithmetic_witness.sh expected-arithmetic.txt "" "" 3

# E13 the fifth entry point: run_reversals.sh. A crashing engine must make every
# declared reversal NOT-DISCRIMINATED, so the campaign must not report that a
# reversal discriminated and must exit non-zero.
emit "$DIR/expected-surface.txt" "" "" > "$WORK/E13.transcript"
STUB_TRANSCRIPT="$WORK/E13.transcript" STUB_EXIT=3 JSC="$WORK/stub-engine.sh" \
  bash "$DIR/run_reversals.sh" > "$WORK/E13.log" 2>&1
rc=$?
if [ "$rc" -ne 0 ] && ! grep -q '^DISCRIMINATED ' "$WORK/E13.log"; then
  printf 'PASS E13 declared=REFUSE observed=REFUSE (no DISCRIMINATED line)\n'
  PASSED=$((PASSED + 1))
else
  printf 'FAIL E13 declared=REFUSE observed=ACCEPT (exit %s)\n' "$rc"
  grep -m3 'DISCRIMINATED' "$WORK/E13.log" | sed 's/^/    /'
  FAILED=$((FAILED + 1))
fi

printf 'passed: %d  failed: %d\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ] || exit 1
