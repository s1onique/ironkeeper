#!/usr/bin/env bash
# The bounded interruption witness for the mutation-isolation property.
#
# The predecessor's mutation runner applied every mutation directly to the
# primary working tree and restored it afterwards. A run that was interrupted
# between the mutation and the restore therefore left a **weakened production
# implementation** in the tree the operator works in, and a build artefact
# produced from a mutated implementation was installed over the accepted one.
#
# This harness proves the corrected invariant:
#
#   > An interrupted, abandoned or failed mutation run cannot leave a
#   > weakened production implementation in the primary working tree, and
#   > cannot replace the accepted production artefacts.
#
# It exercises the **actual production runner**
# (`tools/gate_storage_non_vacuity.sh`) against an isolated copy of the
# repository. It does not reimplement the runner: it runs the real script and
# observes the real tree.
#
# Usage:
#   tools/gate_mutation_isolation.sh
#
# Exit status:
#   0  every injected interruption was contained
#   1  at least one injected interruption reached the primary tree

set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/irk-mutation-isolation.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

PASSED=0
FAILED=0

pass() {
  echo "ok   $1"
  PASSED=$((PASSED + 1))
}

fail() {
  echo "FAIL $1"
  shift
  while [ "$#" -gt 0 ]; do
    echo "    | $1"
    shift
  done
  FAILED=$((FAILED + 1))
}

# The sandbox is an isolated **copy** of the repository, so the harness may
# interrupt a run without putting the operator's own tree at risk.
SANDBOX="$WORK/repo"
mkdir -p "$SANDBOX"
git -C "$ROOT" archive HEAD | tar x -C "$SANDBOX"
cp "$ROOT"/tools/gate*.sh "$SANDBOX/tools/" 2>/dev/null || true
chmod +x "$SANDBOX"/tools/*.sh

# A stand-in compiler. It never compiles anything: it only has to let the
# runner get far enough to apply a mutation, so that the interruption lands
# on a mutation that is actually in flight.
#
# The stand-in writes a real executable to the requested output path, so the
# runner's later steps find the artefacts it expects and the run continues
# far enough for the signal to arrive while a mutation is in flight.
mkdir -p "$WORK/bin"

cat > "$WORK/bin/nim-slow" <<'EOF'
#!/bin/sh
out=""
prev=""
for a in "$@"; do
  case "$prev" in -o:*) out="${a#-o:}" ;; esac
  prev="$a"
done
if [ -n "$out" ]; then
  printf '#!/bin/sh\necho "stand-in"\nexit 0\n' > "$out"
  chmod +x "$out"
fi
exit 0
EOF
chmod +x "$WORK/bin/nim-slow"

# The witness must interrupt the runner while a mutation is **actually in
# flight**, otherwise it proves nothing: a run interrupted before the first
# mutation leaves the tree unchanged whichever tree the mutation targets.
#
# The runner applies a mutation and only then builds. The stand-in compiler
# therefore observes the moment: it is invoked for the build that follows
# the first mutation, and at that point the mutation has been written. The
# stand-in signals the harness from inside that build and then waits, so the
# signal arrives while the mutation is in flight and has not yet been
# restored.
#
# The marker file records that the first mutation had already been applied
# when the interruption was requested.
cat > "$WORK/bin/nim-slow" <<'EOF'
#!/bin/sh
out=""
prev=""
for a in "$@"; do
  case "$prev" in -o:*) out="${a#-o:}" ;; esac
  prev="$a"
done
if [ -n "$out" ]; then
  printf '#!/bin/sh\necho "stand-in"\nexit 0\n' > "$out"
  chmod +x "$out"
fi
# The first build of the run follows the first mutation, so the mutation is
# in flight here. Record that and wait for the harness to interrupt.
if [ ! -e "$IRK_MUTATION_MARKER" ]; then
  : > "$IRK_MUTATION_MARKER"
  sleep 30
fi
exit 0
EOF
chmod +x "$WORK/bin/nim-slow"

# The state of a source tree, as a digest of its content. A digest is used
# here as an integrity check over the bytes, not as a proof of provenance.
tree_digest() {
  local dir="$1"
  (cd "$dir" && find src tests tools schemas -type f 2>/dev/null | LC_ALL=C sort |
    while IFS= read -r f; do
      printf '%s ' "$f"
      shasum -a 256 "$f" 2>/dev/null | cut -d' ' -f1
    done) | shasum -a 256 | cut -d' ' -f1
}

echo "=== the interrupted run must not change the primary tree ==="

# The digest of the sandbox tree before the run.
BEFORE="$(tree_digest "$SANDBOX")"

# The runner is started and then interrupted with SIGTERM while a mutation
# is in flight. The runner's own trap removes the disposable copy, so the
# weakened implementation exists only in a directory that no longer exists.
set +e
env NIM="$WORK/bin/nim-slow" GATE_LOG_DIR="$WORK/logs" \
  IRK_MUTATION_MARKER="$WORK/mutation-in-flight" \
  bash "$SANDBOX/tools/gate_storage_non_vacuity.sh" \
  > "$WORK/interrupted.out" 2>&1 &
RUN_PID=$!

# The harness waits for the stand-in to report that a mutation is in flight.
# The wait is bounded: if the marker never appears, the run is interrupted
# anyway and the witness says that the interruption could not be placed.
MARKER_WAITED=0
i=0
while [ "$i" -lt 60 ]; do
  if [ -e "$WORK/mutation-in-flight" ]; then
    MARKER_WAITED=1
    break
  fi
  sleep 0.5
  i=$((i + 1))
done

if [ "$MARKER_WAITED" -ne 1 ]; then
  echo "FAIL the interruption could not be placed while a mutation was in flight"
  FAILED=$((FAILED + 1))
else
  echo "the interruption was placed while a mutation was in flight"
fi

kill -TERM "$RUN_PID" 2>/dev/null
wait "$RUN_PID" 2>/dev/null
STATUS=$?
set -e

echo "the interrupted run exited with status ${STATUS}"

AFTER="$(tree_digest "$SANDBOX")"

if [ "$BEFORE" = "$AFTER" ]; then
  pass "interrupted-run: the source tree is byte-identical after the interruption"
else
  fail "interrupted-run: the source tree changed across the interruption"
  echo "    | before: $BEFORE"
  echo "    | after:  $AFTER"
  (cd "$SANDBOX" && git --no-pager diff --stat 2>/dev/null || true) | sed 's/^/    | /'
fi

echo
echo "=== the interrupted run must not replace the accepted artefacts ==="

# The runner under test is the one in the sandbox, and the sandbox starts
# with no `build/` directory at all, because `git archive` carries only the
# tracked tree. A runner that installed a mutated binary would leave one
# behind.
if [ -e "$SANDBOX/build/ironkeeper" ] || [ -e "$SANDBOX/build/ironkeeper-testing" ]; then
  fail "interrupted-artefacts: the interrupted run installed a binary"
  ls -l "$SANDBOX/build" 2>/dev/null | sed 's/^/    | /'
else
  pass "interrupted-artefacts: the interrupted run installed no binary"
fi

echo
echo "=== the disposable tree is removed by the interrupted run ==="

# The runner's temporary directory is its own; an interrupted run must not
# leave a weakened copy of the source tree behind in the temporary area.
# A leftover is identified by the temporary directories that hold the
# `source/src` layout that the runner creates.
LEFTOVER=""
for d in "${TMPDIR:-/tmp}"/tmp.*; do
  [ -d "$d/source/src" ] || continue
  LEFTOVER="$d"
  break
done
if [ -n "$LEFTOVER" ]; then
  fail "interrupted-cleanup: a disposable source tree was left behind: $LEFTOVER"
else
  pass "interrupted-cleanup: no disposable source tree was left behind"
fi

echo
echo "=== the runner mutates only inside its disposable tree ==="

# The runner's `mutate` helper must resolve its target inside the
# disposable copy. The check is a source check of the production runner:
# the mutation target must be built from the disposable tree's root, and
# the mutation must not be written to a path under the repository root.
MUTATE_BLOCK="$(sed -n '/^mutate() {/,/^}/p' "$SANDBOX/tools/gate_storage_non_vacuity.sh")"
if printf '%s' "$MUTATE_BLOCK" | grep -q 'SOURCE_TREE'; then
  pass "mutation-target: the mutate helper resolves its target in the disposable tree"
else
  fail "mutation-target: the mutate helper does not resolve its target in the disposable tree"
fi

if printf '%s' "$MUTATE_BLOCK" | grep -q 'python3 "\$snippet" "\$target"'; then
  pass "mutation-write: the mutation is written to the disposable target"
else
  fail "mutation-write: the mutation is not written to the disposable target"
fi

# The runner must not install the mutated binaries over the accepted ones.
# The only installation step is the restoration step at the end, and it
# must follow the last restore.
INSTALL_LINE="$(grep -n 'cp "\$WORK/ironkeeper"' "$SANDBOX/tools/gate_storage_non_vacuity.sh" |
  cut -d: -f1 | tail -1)"
LAST_RESTORE="$(grep -n '^restore$' "$SANDBOX/tools/gate_storage_non_vacuity.sh" |
  cut -d: -f1 | tail -1)"
if [ -n "$INSTALL_LINE" ] && [ -n "$LAST_RESTORE" ] &&
   [ "$INSTALL_LINE" -gt "$LAST_RESTORE" ]; then
  pass "artefact-installation: the installation follows the last restore"
else
  fail "artefact-installation: the installation does not follow the last restore"
  echo "    | install at line: ${INSTALL_LINE}"
  echo "    | last restore at line: ${LAST_RESTORE}"
fi

echo
echo "=== an abandoned run must not publish a PASS ==="

# A run that is abandoned does not reach the verdict. The runner's verdict
# is printed by `gate_summarise`, and it is only reached at the end of the
# script. An interrupted run therefore prints no verdict, and a reader that
# looks for the verdict must not find one.
if grep -q 'gate: PASS storage-non-vacuity' "$WORK/interrupted.out"; then
  fail "abandoned-verdict: the interrupted run published a PASS verdict"
else
  pass "abandoned-verdict: the interrupted run published no verdict"
fi

echo
echo "=== summary ==="
echo "passed: ${PASSED}  failed: ${FAILED}"
if [ "$FAILED" -gt 0 ]; then
  echo "RESULT: FAIL — an injected interruption reached the primary tree"
  exit 1
fi
echo "RESULT: PASS — every injected interruption was contained"
exit 0

