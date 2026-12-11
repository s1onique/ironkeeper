#!/usr/bin/env bash
# W0 RED witness (b): the production runner publishes the accepted
# executables **before** the last mutation phase has been executed and
# restored.
#
# The witness does not read the source for line numbers and it does not
# reimplement the runner. It runs the real `tools/gate_storage_non_vacuity.sh`
# against a disposable sandbox copy of the repository with a stand-in compiler,
# and it observes the runner's own filesystem effects through a `cp` shim on
# PATH that records:
#
#   publish <destination>   a write of an accepted executable into the
#                           sandbox's primary `build/`
#   restore <destination>   a restoration of a saved source file inside the
#                           runner's disposable source tree
#
# The event log is the execution's own ordering, not a claim about it.
#
# Exit status: 0 when the violation was reproduced, 1 otherwise.

set -uo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
cd "$ROOT"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/irk-w0-order.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

SANDBOX="$WORK/repo"
mkdir -p "$SANDBOX"
git -C "$ROOT" archive HEAD | tar x -C "$SANDBOX"
cp "$ROOT"/tools/gate*.sh "$SANDBOX/tools/"
chmod +x "$SANDBOX"/tools/*.sh

RUNNER="$SANDBOX/tools/gate_storage_non_vacuity.sh"
if [ -n "${IRK_W0_RUNNER_REF:-}" ]; then
  git -C "$ROOT" show "$IRK_W0_RUNNER_REF:tools/gate_storage_non_vacuity.sh" > "$RUNNER"
  chmod +x "$RUNNER"
  echo "runner taken from ${IRK_W0_RUNNER_REF}"
else
  echo "runner taken from the working tree"
fi

# Every witness phrase the runner expects in a failing suite log. The stand-in
# compiler emits them all, so the witness it replaces is the one the runner
# looks for and the phase is satisfied for the right reason.
PHRASES="$(grep -o 'expect_\(unit\|integration\)_failure [a-z0-9-]* "[^"]*"' "$RUNNER" |
  sed 's/.*"\(.*\)"$/\1/' | tr '\n' ' ')"
echo "witness phrases carried by the stand-in: $(printf '%s' "$PHRASES" | wc -w | tr -d ' ')"

# The digest of the pristine sources. The stand-in compiler bakes the digest of
# the tree it was told to compile into the executable it writes, and that
# executable passes only when the tree it was built from is this one. A mutated
# build therefore fails its witness, as a real mutation must, and a restored
# build passes - which is what lets a whole campaign run to completion here.
PRISTINE="$(cd "$SANDBOX/src" && find . -type f -name '*.nim' | LC_ALL=C sort |
  xargs shasum -a 256 | shasum -a 256 | cut -d' ' -f1)"
echo "pristine source digest: ${PRISTINE}"

EVENTS="$WORK/events.log"
: > "$EVENTS"

# A `cp` that records the two events the ordering question is about and then
# performs the copy it was asked to perform.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/cp" <<'SHIM'
#!/bin/sh
last=""
first=""
for a in "$@"; do
  [ -z "$first" ] && first="$a"
  last="$a"
done
case "$last" in
  */build/ironkeeper|*/build/ironkeeper-testing)
    case "$last" in
      */source/*) : ;;
      *) printf 'publish %s\n' "$last" >> "$IRK_W0_EVENTS" ;;
    esac
    ;;
  *.nim)
    case "$last" in
      */source/*) printf 'restore %s\n' "$last" >> "$IRK_W0_EVENTS" ;;
    esac
    ;;
esac
exec /bin/cp "$@"
SHIM
chmod +x "$WORK/bin/cp"

# A `mv` that records a publication the same way. The repaired runner stages
# the two variants inside its own temporary tree and moves a finished file into
# `build/`, so the publication boundary is a rename there rather than a copy.
cat > "$WORK/bin/mv" <<'SHIM'
#!/bin/sh
last=""
for a in "$@"; do
  last="$a"
done
case "$last" in
  */build/ironkeeper|*/build/ironkeeper-testing)
    case "$last" in
      */source/*) : ;;
      *) printf 'publish %s\n' "$last" >> "$IRK_W0_EVENTS" ;;
    esac
    ;;
esac
exec /bin/mv "$@"
SHIM
chmod +x "$WORK/bin/mv"

# A stand-in compiler: it never compiles, it only writes an executable at the
# requested output path so the runner's later steps find what they expect.
cat > "$WORK/bin/nim" <<'STUB'
#!/bin/sh
out=""
src=""
defs=""
for a in "$@"; do
  case "$a" in
    -o:*) out="${a#-o:}" ;;
    -d:*) defs="$defs $a" ;;
    --path:*) case "${a#--path:}" in
        */src) [ -n "$src" ] || src="${a#--path:}" ;;
        *) [ -n "$src" ] || src="${a#--path:}" ;;
      esac ;;
  esac
done
if [ -n "$out" ]; then
  if [ -n "$src" ] && [ -d "$src" ]; then
    d=$(cd "$src" && find . -type f -name '*.nim' | LC_ALL=C sort |
      xargs shasum -a 256 | shasum -a 256 | cut -d' ' -f1)
  else
    d="no-source-path"
  fi
  {
    printf '#!/bin/sh\n'
    printf 'if [ -n "${IRK_W0_FORCE_PASS}" ]; then exit 0; fi\n'
    printf '# variant:%s\n' "$defs"
    printf 'if [ "%s" = "${IRK_W0_PRISTINE}" ]; then exit 0; fi\n' "$d"
    printf 'printf "%%s\\n" "%s"\n' "$IRK_W0_PHRASES"
    printf 'exit 1\n'
  } > "$out"
  chmod +x "$out"
fi
exit 0
STUB
chmod +x "$WORK/bin/nim"

echo
echo "=== running the real production runner with an instrumented cp ==="
START=$(date +%s)
env PATH="$WORK/bin:$PATH" IRK_W0_EVENTS="$EVENTS" \
  IRK_W0_PRISTINE="$PRISTINE" IRK_W0_PHRASES="$PHRASES" \
  NIM="$WORK/bin/nim" GATE_LOG_DIR="$WORK/logs" \
  bash "$RUNNER" > "$WORK/runner.out" 2>&1
STATUS=$?
echo "runner exit status: ${STATUS} ($(( $(date +%s) - START ))s)"

if [ -n "${IRK_W0_KEEP:-}" ]; then
  mkdir -p "$IRK_W0_KEEP"
  cp "$EVENTS" "$IRK_W0_KEEP/events.log" 2>/dev/null || true
  cp "$WORK/runner.out" "$IRK_W0_KEEP/runner.out" 2>/dev/null || true
fi

echo
echo "--- the runner's own last lines ---"
tail -6 "$WORK/runner.out" | sed 's/^/    | /'

echo
echo "=== observed event order ==="
echo "events recorded: $(wc -l < "$EVENTS" | tr -d ' ')"
echo "--- publish events ---"
grep -n '^publish' "$EVENTS" | sed 's/^/    /' || echo "    (none)"
echo "--- last five restore events ---"
grep -n '^restore' "$EVENTS" | tail -5 | sed 's/^/    /' || echo "    (none)"
TOTAL=$(grep -c '^restore' "$EVENTS" || true)
FIRST_PUBLISH=$(grep -n '^publish' "$EVENTS" | head -1 | cut -d: -f1)
LAST_RESTORE=$(grep -n '^restore' "$EVENTS" | tail -1 | cut -d: -f1)
echo
echo "first publish event: ${FIRST_PUBLISH:-none} of $(wc -l < "$EVENTS" | tr -d ' ') events"
echo "last restore event:  ${LAST_RESTORE:-none} (restores observed: ${TOTAL:-0})"

if [ -z "${FIRST_PUBLISH:-}" ] || [ -z "${LAST_RESTORE:-}" ]; then
  if [ -z "${FIRST_PUBLISH:-}" ] && [ "${IRK_W0_EXPECT:-violation}" = none ]; then
    echo "no accepted executable was published"
    echo "observed ordering: no-publication"
    echo "RESULT: PASS (no publication, as expected)"
    exit 0
  fi
  echo "FAIL an expected event was not observed"
  exit 1
fi

RESTORES_AFTER_PUBLISH=$(awk -v p="$FIRST_PUBLISH" 'NR>p && /^restore/' "$EVENTS" | wc -l | tr -d ' ')
echo "restores that follow the first publish: ${RESTORES_AFTER_PUBLISH}"

if [ "$RESTORES_AFTER_PUBLISH" -gt 0 ]; then
  VERDICT=violation
else
  VERDICT=ordered
fi
echo "observed ordering: ${VERDICT}"
if [ "$VERDICT" = "${IRK_W0_EXPECT:-violation}" ]; then
  echo "RESULT: PASS (the observed ordering is the expected one)"
  exit 0
fi
echo "RESULT: FAIL (expected ${IRK_W0_EXPECT:-violation}, observed ${VERDICT})"
exit 1
