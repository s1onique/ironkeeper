#!/usr/bin/env bash
# Run one native compilation step so that its **diagnostic** survives it.
#
# ## The gap this closes
#
# The workflow steps used to run the compiler like this:
#
#     set -euo pipefail
#     nim c ... > compile-with-blkid.log 2>&1
#     grep -qE 'Error:' compile-with-blkid.log && exit 1
#
# Under `set -e` the failing `nim c` ends the step at once, so the log is
# written and never read: the job fails with "Process completed with exit code
# 1" and nothing else. That is how a real compiler diagnostic - the
# `undeclared identifier` that a native conditional branch produced - became an
# unexplained exit code in the only place it mattered. Job logs also require a
# credential to read, while annotations do not.
#
# ## What this script guarantees
#
#   * the compiler's own exit status is captured, never lost to a pipeline;
#   * stdout and stderr are preserved verbatim in the log file the workflow
#     already uploads as qualification evidence;
#   * a bounded slice of the diagnostic is printed, annotated and written to
#     the step summary, so it is readable without a credential;
#   * a compile that exits zero but printed `Error:` still fails: the log is
#     the record, and the record decides;
#   * the exit status is the compile's, so the step fails exactly when the
#     compilation failed.
#
# This script never mutates the source tree and never weakens a check: it only
# decides how a failure is *reported*.
#
# Usage:
#   tools/native_compile_step.sh <log-file> <label> -- <command> [args...]
#
# Environment:
#   IRK_COMPILE_DIAGNOSTIC_LINES   how many trailing log lines to print and
#                                  annotate (default 25, hard-bounded to 40)
#   GITHUB_STEP_SUMMARY            honoured when the runner sets it

set -uo pipefail

if [ "$#" -lt 4 ]; then
  echo "usage: $0 <log-file> <label> -- <command> [args...]" >&2
  exit 2
fi

LOG="$1"
LABEL="$2"
shift 2
if [ "$1" != "--" ]; then
  echo "usage: $0 <log-file> <label> -- <command> [args...]" >&2
  exit 2
fi
shift

BOUND="${IRK_COMPILE_DIAGNOSTIC_LINES:-25}"
case "$BOUND" in
  ''|*[!0-9]*) BOUND=25 ;;
esac
if [ "$BOUND" -gt 40 ]; then BOUND=40; fi
if [ "$BOUND" -lt 1 ]; then BOUND=1; fi

mkdir -p "$(dirname "$LOG")"
: > "$LOG"

status=0
"$@" >> "$LOG" 2>&1 || status=$?

log_lines=$(wc -l < "$LOG" | tr -d ' ')
error_lines=$(grep -cE 'Error:' "$LOG" || true)
if [ "$error_lines" -gt 0 ]; then
  # A compiler that reported an error did not succeed, whatever it exited with.
  if [ "$status" -eq 0 ]; then status=1; fi
fi

echo "native-compile ${LABEL}: exit_status=${status} log=${LOG} log_lines=${log_lines} error_lines=${error_lines}"
echo "native-compile ${LABEL}: compiler_argv: $*"

if [ "$status" -eq 0 ]; then
  tail -3 "$LOG" || true
  # The marker is the assertion the workflow steps and the witnesses read: a
  # successful compilation is stated, never inferred from the absence of a
  # failure.
  echo "native-compile ${LABEL}: OK"
  exit 0
fi

{
  echo "native-compile ${LABEL}: FAILED"
  echo "native-compile ${LABEL}: compiler_argv: $*"
  echo "native-compile ${LABEL}: exit_status: ${status}"
  echo "native-compile ${LABEL}: log: ${LOG} (${log_lines} lines, ${error_lines} error lines)"
  echo "native-compile ${LABEL}: first error lines:"
  grep -nE 'Error:' "$LOG" | head -10 | cut -c1-240 || true
  echo "native-compile ${LABEL}: last ${BOUND} log lines:"
  tail -"${BOUND}" "$LOG" | cut -c1-240 || true
} | tee "${LOG}.failure.txt" >&2

prefix="native-compile ${LABEL}"
# Annotations are the credential-free channel: the check-run annotations
# endpoint of a public repository answers without authentication, while job
# logs answer 403.
printf '::error title=native-compile %s::%s exit_status=%s error_lines=%s log=%s\n' \
  "$prefix" "the native compilation failed:" "$status" "$error_lines" "$LOG"
grep -nE 'Error:' "$LOG" | head -8 | while IFS= read -r line; do
  printf '::error title=native-compile %s::%s\n' \
    "$prefix" "$(printf '%s' "${line}" | cut -c1-200)"
done || true
tail -5 "$LOG" | while IFS= read -r line; do
  printf '::error title=native-compile %s::%s\n' \
    "$prefix" "$(printf '%s' "${line}" | cut -c1-200)"
done || true

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### native-compile ${LABEL}: FAILED"
    echo ''
    echo '```'
    cat "${LOG}.failure.txt"
    echo '```'
  } >> "$GITHUB_STEP_SUMMARY"
fi

# The step fails, and it fails with the compiler's own status: the failure is
# never reported as a qualification and never reported as a pass.
exit "$status"
