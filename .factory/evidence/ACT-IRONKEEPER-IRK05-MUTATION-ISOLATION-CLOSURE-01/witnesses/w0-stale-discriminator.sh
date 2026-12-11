#!/usr/bin/env bash
# W0 RED witness (a): the obsolete installation-path assertion terminates the
# discriminator with an unexplained exit status.
#
# Part 1 reproduces the *mechanism* in isolation: the exact command
# substitution the discriminator uses, evaluated under the same shell options
# that are in force at that point of the script (`set -euo pipefail`).
#
# Part 2 reproduces the *end-to-end* consequence: the real discriminator is
# run over the real production runner and its exit status and last line are
# recorded.
#
# Exit status: 0 when the defect was reproduced (RED as expected), 1 otherwise.

set -uo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
cd "$ROOT"

echo "=== part 1: the obsolete search under errexit ==="
set +e
bash -c 'set -euo pipefail
INSTALL_LINE="$(grep -n '"'"'cp "\$WORK/ironkeeper"'"'"' tools/gate_storage_non_vacuity.sh |
  cut -d: -f1 | tail -1)"
echo "PROBE-REACHED install line: [$INSTALL_LINE]"'
PROBE_STATUS=$?
set -e
echo "probe exit status: ${PROBE_STATUS}"
if [ "$PROBE_STATUS" -eq 1 ]; then
  echo "REPRODUCED: the unsuccessful search terminates the shell without a diagnostic"
else
  echo "NOT REPRODUCED: expected status 1, got ${PROBE_STATUS}"
  exit 1
fi

echo
echo "=== part 2: the real discriminator over the real production runner ==="
set +e
(bash tools/gate_mutation_isolation.sh) > /tmp/w0-stale-discriminator.out 2>&1
STATUS=$?
set -e
echo "discriminator exit status: ${STATUS}"
echo "--- last twelve lines of the discriminator output ---"
tail -12 /tmp/w0-stale-discriminator.out
echo "--- end ---"
if grep -q 'FAIL artefact-installation' /tmp/w0-stale-discriminator.out; then
  echo "NOTE: the discriminator emitted its intended diagnostic"
else
  echo "REPRODUCED: the discriminator emitted no artefact-installation diagnostic"
fi
if grep -q 'RESULT:' /tmp/w0-stale-discriminator.out; then
  echo "NOTE: the discriminator reached its own summary"
else
  echo "REPRODUCED: the discriminator never reached its own summary"
fi
[ "$STATUS" -eq 1 ] || { echo "NOT REPRODUCED: expected status 1, got ${STATUS}"; exit 1; }
exit 0
