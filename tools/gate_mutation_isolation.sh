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

# The repository the publication probe archives is resolved **once, here**, from
# the checkout this gate is running in, and it must genuinely carry `.git`.
#
# The probe runs from a sandbox copy of the sources, which `git archive` produces
# without any `.git`, so the probe cannot infer the repository from its own
# location: the caller has to name one. A call site that named the sandbox made
# every publication-boundary probe fail in its own archive step - before the
# publication invariant was observed at all - and the gate then reported a
# defect it had never looked for.
REPO_ROOT="$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null || true)"
# A linked worktree stores `.git` as a **file** pointing at the real metadata
# directory, so a `-d` test wrongly rejects a perfectly normal checkout. Git is
# the authority on whether a directory is a repository and on whether it has a
# resolvable commit, so both questions are asked of Git instead.
#
# F16: a successful `--show-toplevel` does not prove the discovered root **is**
# the root this gate runs in. Git answers with the *enclosing* repository for any
# directory nested inside one, so a checkout extracted under another repository's
# tree would silently archive that other repository. The two paths are therefore
# compared in canonical form - `pwd -P` resolves symbolic links and `..`, and Git
# reports a resolved path - so a legitimate canonical equivalent (`/tmp/x` vs
# `/private/tmp/x`) still matches while a genuinely nested directory does not.
canonical_path() { ( cd "$1" 2>/dev/null && pwd -P ) || true; }
CANON_ROOT="$(canonical_path "$ROOT")"
CANON_REPO="$(canonical_path "${REPO_ROOT:-}")"
if [ -z "${REPO_ROOT:-}" ] || [ -z "$CANON_ROOT" ] || [ -z "$CANON_REPO" ] || \
        [ "$CANON_ROOT" != "$CANON_REPO" ] || \
        ! git -C "$REPO_ROOT" rev-parse --show-toplevel >/dev/null 2>&1 || \
        ! git -C "$REPO_ROOT" rev-parse --verify 'HEAD^{commit}' >/dev/null 2>&1; then
  echo "gate: FAIL mutation-isolation: the checkout this gate runs in is not the"
  echo "    | root of the repository it discovers (found: ${REPO_ROOT:-none}), so"
  echo "    | the publication probe has no repository to archive"
  echo "gate: FAIL mutation-isolation"
  exit 1
fi

PASSED=0
FAILED=0

pass() {
  echo "ok   $1"
  PASSED=$((PASSED + 1))
}

fail() {
  echo "FAIL $1"
  FAILED_LABELS="${FAILED_LABELS:-}$1 "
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
cp "$ROOT"/tools/gate*.sh "$ROOT"/tools/mutation_publication_probe.sh "$SANDBOX/tools/" 2>/dev/null || true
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
#
# The run is given a temporary root of **this gate's own**, so a disposable
# tree it leaves behind is attributable to this invocation and to nothing
# else. The predecessor let the run inherit `$TMPDIR` and then scanned all of
# `$TMPDIR` for the disposable layout, so it also matched the orphans of
# earlier, unrelated runs: the witness could report a leftover this gate had
# not created. `mktemp -d` honours `$TMPDIR` and the runner mints its copy
# there, so a root of our own still observes every place the run can write.
RUN_TMP="$WORK/run-tmp"
mkdir -p "$RUN_TMP"
set +e
env NIM="$WORK/bin/nim-slow" GATE_LOG_DIR="$WORK/logs" TMPDIR="$RUN_TMP" \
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
#
# The root scanned here is the one this gate handed to the run, so anything
# found in it was minted during this invocation. The predecessor scanned the
# whole of `$TMPDIR` for a `source/src` layout, which also matched leftovers
# of earlier runs - the witness could not tell its own orphan from someone
# else's, and could therefore fail for a reason it had not created.
LEFTOVER=""
for d in "$RUN_TMP"/tmp.*; do
  [ -d "$d" ] || continue
  LEFTOVER="${LEFTOVER}${LEFTOVER:+ }$d"
done
if [ -n "$LEFTOVER" ]; then
  fail "interrupted-cleanup: a disposable tree was left behind: $LEFTOVER"
else
  pass "interrupted-cleanup: no disposable tree was left behind"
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
#
# The predecessor searched this file for the literal installation command of
# an earlier design. That was a textual guess about a shape rather than an
# observation of behaviour: when the runner changed how it installs, the
# search found nothing, and under `errexit` the failed command substitution
# ended the whole witness with an unexplained exit status. The boundary is
# observed by execution below, and the single structural assertion that
# remains converts a missing search result into a diagnostic.
echo
echo "=== the publication boundary is observed by execution ==="

run_probe() {
  local label="$1"
  shift
  local out="$WORK/probe-$(echo "$label" | tr -c 'a-z0-9' '-').out"
  set +e
  bash "$SANDBOX/tools/mutation_publication_probe.sh" \
    --repo "$REPO_ROOT" --runner "$SANDBOX/tools/gate_storage_non_vacuity.sh" \
    "$@" > "$out" 2>&1
  local status=$?
  set -e
  if [ "$status" -eq 0 ]; then
    pass "$label"
  else
    fail "$label"
    tail -25 "$out" | sed 's/^/    | /'
  fi
}

# 1. The invariant itself: a whole campaign runs, and the accepted executables
#    are published only after the last restoration, from the restored sources,
#    into the primary build - never from a mutated build.
run_probe "publication-boundary: a campaign publishes from the restored sources after the last restoration" \
  --expect ordered

# 2. Negative control: no publication boundary at all. The probe must report
#    that nothing was published, rather than dying or assuming success.
run_probe "publication-boundary: a runner without a publication step is detected" \
  --patch no-publication --expect none

# 3. Negative control: the publication moved ahead of the mutation phases. The
#    probe must report a restoration that follows the publication, and that a
#    published variant was not built from the restored sources.
run_probe "publication-boundary: publication before the last restoration is detected" \
  --patch early-publication --expect violation

# 4. Negative control: a campaign whose mutation witnesses did not fail still
#    publishing. The probe must report the publication of a failed campaign.
run_probe "publication-boundary: publication after a failed mutation witness is detected" \
  --patch unconditional-publication --force-fail --expect published-despite-failure

echo
echo "=== the publication call is the last stage of the runner ==="

PUB_CALL_LINE="$(grep -n '^publish_accepted_executables$' "$SANDBOX/tools/gate_storage_non_vacuity.sh" |
  cut -d: -f1 | tail -1 || true)"
LAST_PHASE_LINE="$(grep -n '^phase ' "$SANDBOX/tools/gate_storage_non_vacuity.sh" |
  cut -d: -f1 | tail -1 || true)"
if [ -z "${PUB_CALL_LINE:-}" ]; then
  fail "publication-call: the runner has no publication call" \
    "the search for a bare 'publish_accepted_executables' line found nothing"
elif [ -z "${LAST_PHASE_LINE:-}" ]; then
  fail "publication-call: the runner registers no mutation phase" \
    "the search for a 'phase <label>' line found nothing"
elif [ "$PUB_CALL_LINE" -gt "$LAST_PHASE_LINE" ]; then
  pass "publication-call: the publication call follows the last phase registration"
else
  fail "publication-call: the publication call precedes a phase registration" \
    "publication at line ${PUB_CALL_LINE}" \
    "last phase at line ${LAST_PHASE_LINE}"
fi

echo
echo "=== an unknown phase selection is refused ==="

SELECT_OUT="$WORK/unknown-selection.out"
set +e
env NIM="$WORK/bin/nim-absent" GATE_LOG_DIR="$WORK/logs" \
  IRK_NONVACUITY_PHASES=not-a-phase-of-this-gate \
  bash "$SANDBOX/tools/gate_storage_non_vacuity.sh" > "$SELECT_OUT" 2>&1
SELECT_STATUS=$?
set -e
if [ "$SELECT_STATUS" -ne 0 ] &&
   grep -q 'is not a phase of this gate' "$SELECT_OUT" &&
   ! grep -q 'gate: PASS storage-non-vacuity' "$SELECT_OUT"; then
  pass "unknown-selection: an unknown phase selection is refused"
else
  fail "unknown-selection: an unknown phase selection was not refused" \
    "exit status ${SELECT_STATUS}"
  tail -5 "$SELECT_OUT" | sed 's/^/    | /'
fi

echo
echo "=== a disposable tree that cannot be removed cannot pass silently ==="

# A removal that fails must be reported and must not yield a verdict. The `rm`
# the runner reaches is replaced on `PATH` by one that refuses, so the removal
# genuinely fails; the run is driven down its fast refusal path so that nothing
# but the cleanup runs. The predecessor swallowed this case: `cleanup` declined
# to remove the directory and said nothing, so a surviving weakened copy was
# indistinguishable from a settled one.
NOFAIL_BIN="$WORK/nofail-bin"
mkdir -p "$NOFAIL_BIN"
cat > "$NOFAIL_BIN/rm" <<'EOF'
#!/bin/sh
# Refuses every removal, so the disposable tree survives.
exit 1
EOF
chmod +x "$NOFAIL_BIN/rm"

CLEAN_TMP="$WORK/cleanup-tmp"
mkdir -p "$CLEAN_TMP"
set +e
env PATH="$NOFAIL_BIN:$PATH" TMPDIR="$CLEAN_TMP" GATE_LOG_DIR="$WORK/logs" \
  IRK_NONVACUITY_PHASES=not-a-phase-of-this-gate \
  bash "$SANDBOX/tools/gate_storage_non_vacuity.sh" \
  > "$WORK/cleanup-failure.out" 2>&1
CLEAN_STATUS=$?
set -e

CLEAN_SURVIVOR=""
for d in "$CLEAN_TMP"/tmp.*; do
  [ -d "$d" ] || continue
  CLEAN_SURVIVOR="$d"
  break
done

if [ "$CLEAN_STATUS" -eq 0 ]; then
  fail "cleanup-failure: a run whose disposable tree survived removal exited 0" \
    "exit status ${CLEAN_STATUS}"
elif grep -q 'gate: PASS storage-non-vacuity' "$WORK/cleanup-failure.out"; then
  fail "cleanup-failure: a run whose disposable tree survived removal published a PASS"
  tail -5 "$WORK/cleanup-failure.out" | sed 's/^/    | /'
elif ! grep -q 'disposable tree survived removal' "$WORK/cleanup-failure.out"; then
  fail "cleanup-failure: the surviving disposable tree was not reported" \
    "the run failed for some other reason, so this control proves nothing"
  tail -5 "$WORK/cleanup-failure.out" | sed 's/^/    | /'
elif [ -z "$CLEAN_SURVIVOR" ]; then
  fail "cleanup-failure: the control produced no surviving tree" \
    "so the witness would have passed without exercising a removal failure"
else
  pass "cleanup-failure: a disposable tree that survived removal failed the run"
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
  # The verdict names the witnesses that actually failed. The predecessor
  # printed "an injected interruption reached the primary tree" for every
  # non-zero tally, including the interrupted-cleanup leftover, where the
  # primary tree had just been observed to be byte-identical: a verdict that
  # named a property the gate had reported to hold.
  echo "RESULT: FAIL — ${FAILED} interruption witness(es) failed:${FAILED_LABELS:- (unlabelled)}"
  exit 1
fi
echo "RESULT: PASS — every injected interruption was contained"
exit 0

