#!/usr/bin/env bash
# The non-vacuity gate of the storage observation subsystem.
#
# A test that passes whether or not the behaviour it is meant to pin down
# is present proves nothing. This gate therefore **reverses** each
# critical check, shows that the corresponding witness **fails**, and then
# restores the implementation.
#
# The gate never leaves a broken implementation behind: every mutation is
# reverted from a saved copy, and the suite is run again at the end to
# prove that the restored implementation is green.
#
# Environment:
#   NIM             path to the nim binary (default: nim from PATH)
#   IRK_DEPS_PATH   extra --path entries for the dependency
#   GATE_LOG_DIR    where the diagnostic logs are written

set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

# shellcheck source=tools/gate.sh
. "$ROOT/tools/gate.sh"

NIM="${NIM:-nim}"
DEPS_PATH="${IRK_DEPS_PATH:-$HOME/.nimble/pkgs2/jschema-0.1.0/src}"
DEPS_ARG=()
if [ -n "$DEPS_PATH" ]; then
  DEPS_ARG=(--path:"$DEPS_PATH")
fi

WORK="$(mktemp -d)"
FAILED=()
MUTATIONS=0
MUTATIONS_RETIRED=0

# The mutation is applied to a **disposable copy** of the source tree, never
# to the tree the operator works in.
#
# The predecessor applied every mutation directly to `src/...` in the primary
# working tree and restored it afterwards. A run that was interrupted between
# the mutation and the restore therefore left a weakened production
# implementation in the operator's tree, and a build artefact produced from a
# mutated implementation was installed over the accepted one. Both are
# unacceptable, and neither is a matter of timing luck: the mutation simply
# must not happen in the tree that matters.
#
# The copy below is owned by this invocation. It is created under the
# invocation's own temporary directory, it is the only place a mutation is
# ever written, and it is removed on exit - including on a signal, because
# the trap is installed before the copy exists.
#
# The copy carries the sources the gate compiles and nothing else: `src` for
# the production modules, `tests` for the suites, and the `tools` and `schemas`
# trees that the suites read. The schemas are copied because the embedded
# schema module is checked against them, and the copy is a copy of the
# **current** sources, so a mutation anchor that is absent in the copy is
# absent in the tree too.
SOURCE_TREE="$WORK/source"

make_source_tree() {
  mkdir -p "$SOURCE_TREE"
  cp -R "$ROOT/src" "$SOURCE_TREE/src"
  cp -R "$ROOT/tests" "$SOURCE_TREE/tests"
  cp -R "$ROOT/tools" "$SOURCE_TREE/tools"
  cp -R "$ROOT/schemas" "$SOURCE_TREE/schemas"
  # The suites also read **repository custody**: the reconciled detector record
  # the qualification campaign produced lives under `.factory/evidence`, and a
  # suite resolves it from the source path it was compiled from - which, here,
  # is the disposable copy. Without the custody the copy is not a copy of the
  # tree the suites are written against: the record read raises an unhandled
  # IOError, the phase dies instead of being measured, and the failure says
  # nothing about the mutation. The evidence is read-only input to the suites,
  # so copying it cannot weaken a mutation: the mutation targets stay under
  # `$SOURCE_TREE/src`.
  if [ -d "$ROOT/.factory/evidence" ]; then
    mkdir -p "$SOURCE_TREE/.factory"
    cp -R "$ROOT/.factory/evidence" "$SOURCE_TREE/.factory/evidence"
  fi
}

# The primary tree must be unchanged by this gate, and the gate says so by
# checking it rather than by promising it. The check runs before the first
# mutation and again after the last one, and a difference is a gate failure:
# a gate that cannot show that it left the tree alone has not shown that it
# did.
assert_primary_tree_unchanged() {
  local phase="$1"
  local dirty
  dirty="$(cd "$ROOT" && git --no-pager status --porcelain=v1 -- src tests tools schemas 2>/dev/null || true)"
  if [ -n "$dirty" ]; then
    echo "gate: FAIL primary-tree-unchanged-$phase: the gate changed the primary working tree:" >&2
    printf '%s\n' "$dirty" >&2
    echo "::error title=non-vacuity primary-tree::$phase the gate changed the primary working tree" >&2
    FAILED+=("primary-tree-unchanged-$phase")
    return 1
  fi
  echo "gate: ok   primary-tree-unchanged-$phase (the primary working tree is untouched)"
  return 0
}

restore() {
  ## Restore every mutated file from its saved copy.
  ##
  ## The mutation lives in the disposable copy of the source tree, so this
  ## restores the copy and never the operator's tree. The original path is
  ## recorded next to the saved copy, so the file is restored where it was
  ## inside the copy, and a stray copy is never left behind.
  for saved in "$WORK"/*.saved; do
    [ -e "$saved" ] || continue
    local base
    base="$(basename "$saved" .saved)"
    if [ -e "$WORK/$base.path" ]; then
      cp "$saved" "$(cat "$WORK/$base.path")"
    fi
  done
}

# assert_no_mutation_pending
#
# True when no mutation obligation is still outstanding: every saved copy is
# byte-identical to the file it was taken from. A run that left a mutation in
# flight has no restored implementation, and the accepted executables must not
# be produced from it.
assert_no_mutation_pending() {
  local saved base target
  local pending=0
  for saved in "$WORK"/*.saved; do
    [ -e "$saved" ] || continue
    base="$(basename "$saved" .saved)"
    [ -e "$WORK/$base.path" ] || continue
    target="$(cat "$WORK/$base.path")"
    if ! cmp -s "$saved" "$target"; then
      echo "gate: FAIL mutation-pending: the mutation of $target was never restored" >&2
      echo "::error title=non-vacuity mutation-pending::$base still carries its mutation"
      FAILED+=("mutation-pending-$base")
      pending=1
    fi
  done
  [ "$pending" -eq 0 ]
}

# retire_mutations
#
# Discharge the mutation obligation. Every mutation has been restored and the
# restoration has been verified byte-for-byte, so the saved copies are removed:
# the exit trap then has nothing left to restore, and a reader of the gate
# cannot mistake a discharged obligation for one that is still pending.
retire_mutations() {
  local saved base
  for saved in "$WORK"/*.saved; do
    [ -e "$saved" ] || continue
    base="$(basename "$saved" .saved)"
    rm -f "$saved" "$WORK/$base.path"
    MUTATIONS_RETIRED=$((MUTATIONS_RETIRED + 1))
  done
  echo "gate: ok   mutations-retired (${MUTATIONS_RETIRED} restored mutation(s) discharged)"
}

cleanup() {
  ## Remove only what this invocation created.
  ##
  ## The temporary directory is this invocation's own, so its removal cannot
  ## touch the primary tree, the shipped binaries or another invocation's
  ## files. The trap that runs this is installed before the temporary
  ## directory exists, so an early failure cannot leave one behind.
  if [ -z "${WORK:-}" ] || [ ! -d "$WORK" ]; then
    return 0
  fi
  ## Ownership is settled by provenance, not by location.
  ##
  ## `WORK` is the directory `mktemp -d` minted for **this** invocation, so it
  ## is this invocation's to remove wherever it lives. The predecessor settled
  ## it by matching `$WORK` against a list of known temporary roots
  ## (`/tmp/*`, `/var/folders/*`). `mktemp -d` honours `$TMPDIR`, and the
  ## qualification campaign exports `TMPDIR` to its own directory, so the
  ## minted path matched no arm of that list and was deliberately not removed.
  ## The disposable copy - the only place a mutation is ever written - then
  ## survived **every** run, interrupted or not, and the interrupted-cleanup
  ## witness reported a leftover the interruption had nothing to do with.
  ## A location allow-list cannot decide ownership: the one fact that matters
  ## is that this invocation created the directory, and `mktemp -d` is it.
  ##
  ## A path that is not the minted directory is still never removed: the
  ## `tmp.` shape `mktemp -d` produces is verified, and a symbolic link is
  ## refused rather than followed.
  case "$(basename "$WORK")" in
    tmp.*) ;;
    *)
      echo "gate: FAIL disposable-cleanup: this is not the path the invocation" >&2
      echo "    | minted, so it is not removed: $WORK" >&2
      echo "::error title=non-vacuity disposable-cleanup::the disposable path was not minted by this invocation"
      return 1
      ;;
  esac
  if [ -L "$WORK" ]; then
    echo "gate: FAIL disposable-cleanup: the minted path was replaced by a" >&2
    echo "    | symbolic link, so it is not followed: $WORK" >&2
    echo "::error title=non-vacuity disposable-cleanup::the disposable path was replaced by a symbolic link"
    return 1
  fi
  rm -rf -- "$WORK" 2>/dev/null || true
  if [ -e "$WORK" ]; then
    echo "gate: FAIL disposable-cleanup: the disposable tree survived removal: $WORK" >&2
    echo "::error title=non-vacuity disposable-cleanup::the disposable tree survived removal"
    return 1
  fi
  return 0
}

# The cleanup runs on an ordinary exit, on a failure and on an interrupt. A
# cancelled run therefore cannot leave a weakened implementation anywhere,
## because the weakened implementation only ever existed in the disposable
## copy, and the copy is removed. A cleanup that does not settle the copy is a
## failure rather than a detail: `exit 1` from the exit trap turns an otherwise
## successful run into a failed one, so a disposable tree that survives removal
## can never be reported as a PASS.
trap 'restore; cleanup || exit 1' EXIT
trap 'restore; cleanup; exit 130' INT
trap 'restore; cleanup; exit 143' TERM

# mutate <file> <python-expression-file>
#
# The Python snippet receives the path of the file to mutate as its first
# argument. The file is saved before the mutation.
#
# The path is resolved **inside the disposable source tree**, so the mutation
# is written there and nowhere else. A path that does not exist in the copy
# is a gate failure rather than a silent no-op: a mutation that did not apply
# would report a witness that failed for some other reason.
mutate() {
  local file="$1"
  local snippet="$2"
  phase_active || return 0
  local target="$SOURCE_TREE/$file"
  local base
  base="$(basename "$file")"
  if [ ! -f "$target" ]; then
    echo "gate: FAIL mutation-target: the mutation target is absent from the disposable source tree: $file" >&2
    echo "::error title=non-vacuity mutation-target::$file is absent from the disposable source tree" >&2
    FAILED+=("mutation-target-$base")
    return 1
  fi
  cp "$target" "$WORK/$base.saved"
  echo "$target" > "$WORK/$base.path"
  python3 "$snippet" "$target"
}

# The unit suite is rebuilt for every mutation, because the mutation is in
# the production code that the suite exercises.
# The builds of this gate share **one** compilation cache. Every mutation
# changes a single module, so the incremental build recompiles that module
# and its dependents instead of the whole tree. The gate stays inside the
# time budget of the CI job.
NIMCACHE="$WORK/nimcache"
NIMCACHE_TESTING="$WORK/nimcache-testing"
mkdir -p "$NIMCACHE" "$NIMCACHE_TESTING"

# The disposable source tree is made **before** the first mutation, and the
# primary tree is checked **before** the first mutation as well. The check
# is made against the tree the operator works in, and it is what makes the
# claim checkable rather than promised.
make_source_tree
assert_primary_tree_unchanged "before"

# phase <label>
#
# Marks the phase that follows and, when `IRK_NONVACUITY_PHASES` is set,
# decides whether it runs. The variable exists so that a **targeted**
# RED/GREEN witness can be taken through this exact boundary without
# executing the whole inventory, which the ACT forbids on a workstation.
#
#   IRK_NONVACUITY_PHASES=""                  every phase runs (the gate)
#   IRK_NONVACUITY_PHASES="scope-coverage"    only the listed phases run
#
# A label is matched exactly. A label that names no phase of this gate is a
# gate failure, because a selection that silently selects nothing would run
# an empty gate and report success.
SELECTED_PHASES="${IRK_NONVACUITY_PHASES:-}"
PHASE_ACTIVE=1
PHASE_LABEL=""

phase() {
  PHASE_LABEL="$1"
  PHASE_ACTIVE=1
  ALL_PHASES="${ALL_PHASES:-} $1"
  if [ -n "$SELECTED_PHASES" ]; then
    case ",$SELECTED_PHASES," in
      *",$1,"*) PHASE_ACTIVE=1 ;;
      *) PHASE_ACTIVE=0; echo "=== phase $1: skipped (not selected) ===" ;;
    esac
  fi
  return 0
}

# assert_selection_is_real
#
# A selection that names a phase this gate does not have would run nothing
# and report success. That is a gate failure, not an empty pass.
assert_selection_is_real() {
  [ -n "$SELECTED_PHASES" ] || return 0
  local label
  local known
  for label in ${SELECTED_PHASES//,/ }; do
    known=0
    for candidate in ${ALL_PHASES:-}; do
      if [ "$candidate" = "$label" ]; then known=1; break; fi
    done
    if [ "$known" -ne 1 ]; then
      echo "gate: FAIL selection: '$label' is not a phase of this gate" >&2
      echo "::error title=non-vacuity selection::$label is not a phase of this gate"
      FAILED+=("selection-$label")
      return 1
    fi
  done
  return 0
}

# phase_active
#
# True when the current phase should perform its mutation. Every helper that
# would otherwise build, run or report is guarded by this, so a skipped phase
# costs nothing and cannot contribute a verdict.
phase_active() {
  [ "${PHASE_ACTIVE:-1}" -eq 1 ]
}

build_unit() {
  # The suite is compiled from the **disposable** source tree, so the module
  # the mutation changed is the module the suite exercises. Compiling from the
  # primary tree would silently measure the unmutated implementation.
  phase_active || return 0
  $NIM c --mm:orc --hints:off --nimcache:"$NIMCACHE" \
    -d:ironkeeperTestSeams --path:"$SOURCE_TREE/src" \
    --passC:-I"$SOURCE_TREE/src" \
    --path:"$SOURCE_TREE/tests/unit" "${DEPS_ARG[@]}" \
    -o:"$WORK/unit_tests" "$SOURCE_TREE/tests/unit/all_unit_tests.nim" \
    > "$WORK/build.log" 2>&1
  return $?
}

# expect_unit_failure <label> <expected-witness-phrase>
#
# The mutation must make the suite fail, and the failure must name the
# witness that is expected to catch it.
# The diagnostic log of a phase is kept in the repository-level log
# directory, so that a failure can be diagnosed from the collected
# diagnostics without repository admin rights.
#
# A failing phase is also reported as a workflow annotation. The
# annotation is part of the public check-run record of the job, so the
# reason of a failure is readable without the job log.
expect_unit_failure() {
  local label="$1"
  local phrase="$2"
  phase_active || return 0
  set +e
  "$WORK/unit_tests" > "$WORK/$label.log" 2>&1
  local status=$?
  set -e
  cp "$WORK/$label.log" "$GATE_LOG_DIR/storage-non-vacuity-$label.log" 2>/dev/null || true
  if [ "$status" -eq 0 ]; then
    echo "gate: FAIL $label: the mutation did not make the suite fail" >&2
    echo "::error title=non-vacuity $label::the mutation did not make the suite fail"
    FAILED+=("$label")
    return 0
  fi
  if ! grep -q "$phrase" "$WORK/$label.log"; then
    echo "gate: FAIL $label: the suite failed, but not on the expected witness" >&2
    echo "  expected witness: $phrase" >&2
    echo "::error title=non-vacuity $label::the suite failed, but not on the expected witness: $phrase"
    tail -20 "$WORK/$label.log" >&2
    FAILED+=("$label")
    return 0
  fi
  echo "gate: ok   $label (the witness failed as expected)"
}

echo "=== non-vacuity: identity conflict refusal ==="
cat > "$WORK/mutate_identity.py" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
old = """    if identity.conflicts.len > 0:
      identity.confidence = icAmbiguous"""
new = """    if identity.conflicts.len > 0:
      identity.confidence = icProbable"""
assert old in text, "the identity mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PY
phase identity-conflict
mutate src/ironkeeper/storage/identity.nim "$WORK/mutate_identity.py"
build_unit
expect_unit_failure identity-conflict "a duplicated world-wide name is ambiguous"
restore

echo "=== non-vacuity: exact counter precision ==="
cat > "$WORK/mutate_precision.py" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  var lead = 0
  while lead < result.len - 1 and result[lead] == '0':
    inc lead
  let trimmed = result[lead .. ^1]"""
new = """  let trimmed = result.strip(chars = {'0'})"""
assert old in text, "the precision mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PY
phase exact-precision
mutate src/ironkeeper/storage/externaljson.nim "$WORK/mutate_precision.py"
build_unit
expect_unit_failure exact-precision "a counter with trailing zeros keeps every digit"
restore

echo "=== non-vacuity: a missing counter is never a zero ==="
cat > "$WORK/mutate_missing.py" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  outcomes.add Observation(name: name, status: osUnavailable, value: "",
                           unit: unit, source: source, sourceField: field,
                           collectedAt: collectedAt, reason: reason)"""
new = """  outcomes.add Observation(name: name, status: osObserved, value: "0",
                           unit: unit, source: source, sourceField: field,
                           collectedAt: collectedAt, reason: reason)"""
assert old in text, "the missing-counter mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PY
phase missing-counter
mutate src/ironkeeper/storage/smartnorm.nim "$WORK/mutate_missing.py"
build_unit
expect_unit_failure missing-counter "a missing field is not fabricated as zero"
restore

echo "=== non-vacuity: the backend deadline is enforced ==="
cat > "$WORK/mutate_timeout.py" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
old = """    if now >= deadline:
      # The deadline is authoritative, including after the pipes reached
      # end of file: a child that closed both streams and kept running is
      # still terminated here.
      timedOut = true
      break"""
new = """    if now >= deadline:
      discard"""
assert old in text, "the timeout mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PY
phase backend-timeout
mutate src/ironkeeper/storage/procexec.nim "$WORK/mutate_timeout.py"
build_unit
expect_unit_failure backend-timeout "a timeout is classified as a timeout"
restore

echo "=== non-vacuity: the SMART exit bitmask is decoded ==="
cat > "$WORK/mutate_bitmask.py" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  result.failingStatus = (status and SmartBitFailingStatus) != 0"""
new = """  result.failingStatus = false"""
assert old in text, "the bitmask mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PY
phase smart-bitmask
mutate src/ironkeeper/storage/smartstatus.nim "$WORK/mutate_bitmask.py"
build_unit
expect_unit_failure smart-bitmask "the failing-status bit is decoded"
restore

echo "=== non-vacuity: the SCSI protection mapping ==="
cat > "$WORK/mutate_protection.py" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  case pType
  of 0: ptType1
  of 1: ptType2
  of 2: ptType3
  else: ptReserved"""
new = """  case pType
  of 0: ptType1
  of 1: ptType2
  of 2: ptType3
  else: ptType0"""
assert old in text, "the protection mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PY
phase scsi-protection
mutate src/ironkeeper/storage/scsicap.nim "$WORK/mutate_protection.py"
build_unit
expect_unit_failure scsi-protection "PROT_EN 1 and P_TYPE 3 is reserved"
restore


echo "=== non-vacuity: the health status is not an acquisition failure ==="
cat > "$WORK/mutate_health.py" <<'PYHEALTH'
import sys
path = sys.argv[1]
text = open(path).read()
old = """    let acquisitionFailureBit = bits.commandLine or bits.deviceOpen or
                                bits.commandFailed"""
new = """    let acquisitionFailureBit = bits.commandLine or bits.deviceOpen or
                                bits.commandFailed or bits.failingStatus"""
assert old in text, "the health mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYHEALTH
phase health-acquisition
mutate src/ironkeeper/storage/smartcollect.nim "$WORK/mutate_health.py"
build_unit
expect_unit_failure health-acquisition "a complete failing-health response is a complete acquisition"
restore

echo "=== non-vacuity: the ATA world-wide name is reconstructed ==="
cat > "$WORK/mutate_ata.py" <<'PYATA'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if naa > 0xF'u64:"""
new = """  if false:"""
assert old in text, "the ATA mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYATA
phase ata-reconstruction
mutate src/ironkeeper/storage/toolidentity.nim "$WORK/mutate_ata.py"
build_unit
expect_unit_failure ata-reconstruction "an NAA that does not fit its four bits is malformed"
restore

echo "=== non-vacuity: the unit serial is protocol specific ==="
# The mutation restores the **predecessor** discovery behaviour: the
# generic udev identifier of a SCSI device is taken as its unit serial.
# On a SAS unit that identifier is the world-wide name of the unit, so
# the restored behaviour reproduces the live counterexample of the
# operator. The witness that catches it is the unit-serial suite.
cat > "$WORK/mutate_serial.py" <<'PYSERIAL'
import sys
path = sys.argv[1]
text = open(path).read()
old = '''    if scsiSerial.len > 0:
      result.serial = scsiSerial
      result.source = "udev:ID_SCSI_SERIAL"
    elif cached.valid:
      result.serial = cached.value
      result.source = "vpd:page_0x80"'''
new = '''    if genericShort.len > 0:
      result.serial = genericShort
      result.source = "udev:ID_SERIAL_SHORT"
    elif generic.len > 0:
      result.serial = generic
      result.source = "udev:ID_SERIAL"'''
assert old in text, "the serial mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYSERIAL
phase unit-serial
mutate src/ironkeeper/storage/unitserial.nim "$WORK/mutate_serial.py"
build_unit
expect_unit_failure unit-serial "the unit serial of a SCSI device is the udev-recorded unit serial"
restore

echo "=== non-vacuity: the trust policy of the parent is enforced ==="
cat > "$WORK/mutate_trust.py" <<'PYTRUST'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if (st.st_mode and (Mode(0o022))) != 0:"""
new = """  if false:"""
assert old in text, "the trust mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYTRUST
phase parent-trust
mutate src/ironkeeper/storage/evidence.nim "$WORK/mutate_trust.py"
build_unit
expect_unit_failure parent-trust "an unsafe parent permission is refused"
restore

echo "=== non-vacuity: the manifest is never overwritten ==="
cat > "$WORK/mutate_publish.py" <<'PYPUB'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  let rc = c_linkat(dirfd, oldName.cstring, dirfd, newName.cstring, 0)"""
new = """  let rc = c_renameat(dirfd, oldName.cstring, dirfd, newName.cstring)"""
assert old in text, "the publication mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYPUB
phase manifest-no-overwrite
mutate src/ironkeeper/storage/fsauth.nim "$WORK/mutate_publish.py"
build_unit
expect_unit_failure manifest-no-overwrite "an existing manifest destination is refused"
restore

echo "=== non-vacuity: the directory-only open refuses a regular file ==="
cat > "$WORK/mutate_flags.py" <<'PYFLAGS'
import sys
path = sys.argv[1]
text = open(path).read()
# The directory-only guarantee is reversed: the open no longer requires a
# directory, and the verification of the opened object is removed as well.
old = """static int irk_fs_flag_directory(void) { return O_DIRECTORY; }"""
new = """static int irk_fs_flag_directory(void) { return 0; }"""
assert old in text, "the flag mutation anchor was not found"
text = text.replace(old, new, 1)
old2 = """  if not isDirectoryDescriptor(fd):
    discard posix.close(fd)
    return FsResult(ok: false, fd: -1, errorCode: OSErrorCode(ENOTDIR).cint)"""
new2 = """  if false:
    discard posix.close(fd)"""
assert old2 in text, "the verification mutation anchor was not found"
text = text.replace(old2, new2, 1)
open(path, "w").write(text)
PYFLAGS
phase native-flags
mutate src/ironkeeper/storage/fsauth.nim "$WORK/mutate_flags.py"
build_unit
expect_unit_failure native-flags "a regular file is refused by the directory-only operation"
restore

# The compiled-CLI suite is built for the mutations that change the
# behaviour of the shipped binary.
build_integration() {
  # The compiled-CLI suite exercises the **shipped binaries**, so both
  # variants are rebuilt for the mutation.
  #
  # A skipped phase builds nothing: `build_integration` is guarded so that a
  # targeted run of one phase does not pay for the builds of the others.
  phase_active || return 0
  #
  # The two variants use **separate** compilation caches: they differ in
  # their compile-time definition, and a shared cache would let one
  # variant reuse the objects of the other.
  #
  # The executables are placed at `$SOURCE_TREE/build/`, because that is
  # the contract of the suites that consume them. A suite resolves the
  # binary it exercises from its **own** source location:
  #
  #   let root = currentSourcePath().parentDir().parentDir().parentDir()
  #   return root / "build" / "ironkeeper-testing"
  #
  # The suites compiled here live in `$SOURCE_TREE/tests/integration`, so
  # their `root` is `$SOURCE_TREE` and the path they look for is
  # `$SOURCE_TREE/build/ironkeeper[-testing]`. Producing the binaries under
  # `$WORK` instead left every integration phase failing on
  # `expected the binary under test exists` - a missing executable, not the
  # behaviour the mutation was meant to weaken. The location is a contract,
  # so it is written once here and never overridden by a caller: the
  # binaries stay inside the invocation-owned disposable tree, and the
  # primary worktree's `build/` is untouched by every mutated build.
  mkdir -p "$SOURCE_TREE/build"
  $NIM c --mm:orc --hints:off --nimcache:"$NIMCACHE" \
    --path:"$SOURCE_TREE/src" --passC:-I"$SOURCE_TREE/src" \
    "${DEPS_ARG[@]}" -o:"$SOURCE_TREE/build/ironkeeper" \
    "$SOURCE_TREE/src/ironkeeper.nim" \
    > "$WORK/build.log" 2>&1 || return 1
  # The test-enabled variant carries **both** test definitions, exactly as
  # `tools/build.sh` builds it. The observation-root substitution that a
  # compiled-CLI witness needs in order to place a collection pass at a
  # named fixture environment exists behind `ironkeeperTestSeams` alone
  # (ADR-0017): a variant compiled with only `ironkeeperTesting` refuses the
  # fixture environment, the collector's own fresh discovery then withholds
  # the fixture subject, and the compiled-CLI suite dies on a missing
  # document key long before the witness this phase is looking for. The
  # production variant above stays free of both definitions, which is what
  # the seam-isolation phase below mutates.
  $NIM c --mm:orc --hints:off --nimcache:"$NIMCACHE_TESTING" \
    -d:ironkeeperTesting -d:ironkeeperTestSeams --path:"$SOURCE_TREE/src" \
    --passC:-I"$SOURCE_TREE/src" \
    "${DEPS_ARG[@]}" \
    -o:"$SOURCE_TREE/build/ironkeeper-testing" "$SOURCE_TREE/src/ironkeeper.nim" \
    >> "$WORK/build.log" 2>&1 || return 1
  $NIM c --mm:orc --hints:off --nimcache:"$NIMCACHE" \
    --path:"$SOURCE_TREE/src" --passC:-I"$SOURCE_TREE/src" \
    --path:"$SOURCE_TREE/tests/unit" --path:"$SOURCE_TREE/tests/contract" \
    --path:"$SOURCE_TREE/tests/integration" \
    "${DEPS_ARG[@]}" -o:"$WORK/integration_tests" \
    "$SOURCE_TREE/tests/integration/all_integration_tests.nim" \
    >> "$WORK/build.log" 2>&1 || return 1
  # The binaries built here are **mutated** binaries. They exist only inside
  # this invocation's temporary directory and are never installed over the
  # accepted production artefacts in `build/`. A build output produced from a
  # weakened implementation must not replace an accepted one, and the
  # predecessor installed exactly that.
  #
  # The compiled-CLI suites are invoked with the disposable tree as their
  # repository root, so the mutated binaries they consume are the ones the
  # mutation produced. Stale binaries from the primary tree can therefore
  # never be measured: the primary `build/` is not on any path the suite
  # resolves, and `IRONKEEPER_BIN` is deliberately not exported here.
  return 0
}

# expect_integration_failure <label> <expected-witness-phrase>
#
# The mutation must make the compiled-CLI suite fail, and the failure
# must name the witness that is expected to catch it.
expect_integration_failure() {
  local label="$1"
  local phrase="$2"
  phase_active || return 0
  if [ ! -x "$SOURCE_TREE/build/ironkeeper" ] ||
     [ ! -x "$SOURCE_TREE/build/ironkeeper-testing" ]; then
    # A missing executable is never a behavioural witness. It is a defect in
    # this gate, and it is reported as one rather than being allowed to look
    # like the mutation was caught.
    echo "gate: FAIL $label: the disposable tree did not produce the binaries under test" >&2
    echo "  expected: $SOURCE_TREE/build/ironkeeper and $SOURCE_TREE/build/ironkeeper-testing" >&2
    echo "::error title=non-vacuity $label::the disposable tree did not produce the binaries under test"
    FAILED+=("$label")
    return 0
  fi
  set +e
  "$WORK/integration_tests" > "$WORK/$label.log" 2>&1
  local status=$?
  set -e
  cp "$WORK/$label.log" "$GATE_LOG_DIR/storage-non-vacuity-$label.log" 2>/dev/null || true
  if [ "$status" -eq 0 ]; then
    echo "gate: FAIL $label: the mutation did not make the suite fail" >&2
    echo "::error title=non-vacuity $label::the mutation did not make the suite fail"
    FAILED+=("$label")
    return 0
  fi
  if ! grep -q "$phrase" "$WORK/$label.log"; then
    echo "gate: FAIL $label: the suite failed, but not on the expected witness" >&2
    echo "  expected witness: $phrase" >&2
    echo "::error title=non-vacuity $label::the suite failed, but not on the expected witness: $phrase"
    tail -20 "$WORK/$label.log" >&2
    FAILED+=("$label")
    return 0
  fi
  echo "gate: ok   $label (the witness failed as expected)"
}

echo "=== non-vacuity: the extended scopes are separately bounded ==="
# The mutation restores the **monolithic** extended acquisition: every
# extended scope asks the tool for the whole extended output with one
# command, exactly as the predecessor did. The extended scopes are then
# no longer independent of each other, and the witness of the compiled-CLI
# suite catches it.
cat > "$WORK/mutate_profiles.py" <<'PYPROFILES'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  of ssExtendedBackground:
    @["-i", "-l", "background", "--json=ov", devicePath]
  of ssExtendedSasPhy:
    @["-i", "-l", "sasphy", "--json=ov", devicePath]
  of ssExtendedDefects:
    @["-i", "-l", "defects", "--json=ov", devicePath]"""
new = """  of ssExtendedBackground:
    @["-x", "--json=ov", devicePath]
  of ssExtendedSasPhy:
    @["-x", "--json=ov", devicePath]
  of ssExtendedDefects:
    @["-x", "--json=ov", devicePath]"""
assert old in text, "the profile mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYPROFILES
phase acquisition-separation
mutate src/ironkeeper/storage/profiles.nim "$WORK/mutate_profiles.py"
build_integration
# The witness that catches the mutation is the unsupported scope: an
# extended scope that does not ask for its own log can never obtain its
# own quantity, and it can never report the unsupported capability of
# that log.
expect_integration_failure acquisition-separation "the unsupported scope is unsupported"
restore

echo "=== non-vacuity: a scope that obtained no quantity is not complete ==="
# The mutation restores the **sequence-length** coverage of the extended
# scopes: a scope that produced any observation at all claims that it
# obtained the quantity that it requested. An unavailable observation of
# the requested quantity then satisfies the coverage, and the scope
# claims a completeness that the evidence does not have.
cat > "$WORK/mutate_coverage.py" <<'PYCOVERAGE'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  of ssExtendedBackground:
    for o in observations:
      if o.name == BackgroundScanObservation and
         (o.status == osObserved or o.status == osDerived):
        return true
    return false"""
new = """  of ssExtendedBackground:
    return observations.len > 0"""
assert old in text, "the coverage mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYCOVERAGE
phase scope-coverage
mutate src/ironkeeper/storage/smartcollect.nim "$WORK/mutate_coverage.py"
build_integration
expect_integration_failure scope-coverage "a background scope without a background scan result is partial"
restore

echo "=== non-vacuity: the pending defect count is never fabricated ==="
# The mutation fabricates the pending defect count from the length of the
# pending defect table. The count is a distinct quantity of the device:
# it is never the length of the table.
cat > "$WORK/mutate_pending.py" <<'PYPENDING'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if member(pending, "count").isNil:
    addUnavailable(outcomes, name, unit, source, "scsi_pending_defects.count",
                   collectedAt,
                   "the pending defect list does not carry a count")
    return"""
new = """  if member(pending, "count").isNil:
    let table = member(pending, "table")
    if not table.isNil and table.kind == ekArray:
      outcomes.add Observation(name: name, status: osObserved,
                               value: $table.items.len, unit: unit,
                               source: source,
                               sourceField: "scsi_pending_defects.table",
                               collectedAt: collectedAt)
      return
    addUnavailable(outcomes, name, unit, source, "scsi_pending_defects.count",
                   collectedAt,
                   "the pending defect list does not carry a count")
    return"""
assert old in text, "the pending-defect mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYPENDING
phase pending-defect-count
mutate src/ironkeeper/storage/smartnorm.nim "$WORK/mutate_pending.py"
build_unit
expect_unit_failure pending-defect-count "a pending defect list without a count is unavailable"
restore

echo "=== non-vacuity: the production binary has no test seams ==="
# The production build must not honour the test seams. The mutation
# makes the *production* build read the tool seam, and the witness that
# catches it is the seam-isolation witness of the compiled-CLI suite.
cat > "$WORK/mutate_seam.py" <<'PYSEAM'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  when TestingBuild:
    let sysfs = getEnv(SysfsRootEnv)"""
new = """  when true:
    let sysfs = getEnv(SysfsRootEnv)"""
assert old in text, "the seam mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYSEAM
phase production-seam
mutate src/ironkeeper/cli/storage.nim "$WORK/mutate_seam.py"
build_integration
expect_integration_failure production-seam "the production binary does not"
restore

echo "=== non-vacuity: the pipe stream identity is preserved ==="
cat > "$WORK/mutate_stream.py" <<'PYSTREAM'
import sys
path = sys.argv[1]
text = open(path).read()
old = """        let isOut = streamOf[i] == 0"""
new = """        let isOut = i == 0"""
assert old in text, "the stream mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYSTREAM
phase pipe-stream-identity
mutate src/ironkeeper/storage/procexec.nim "$WORK/mutate_stream.py"
build_unit
expect_unit_failure pipe-stream-identity "the standard error keeps its own data"
restore

echo "=== non-vacuity: the trailing zero of a capacity is conserved ==="
cat > "$WORK/mutate_capacity.py" <<'PYCAP'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  let product = dec.mulSmall(a, b)
  (ok: product.ok, value: product.value)"""
new = """  let product = dec.mulSmall(a, b)
  var trimmed = product.value
  while trimmed.len > 0 and trimmed[^1] == '0':
    trimmed.setLen(trimmed.len - 1)
  (ok: product.ok, value: trimmed)"""
assert old in text, "the capacity mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYCAP
phase capacity-trailing-zero
mutate src/ironkeeper/storage/scsicap.nim "$WORK/mutate_capacity.py"
build_unit
expect_unit_failure capacity-trailing-zero "the capacity conserves every digit"
restore

echo "=== non-vacuity: a missing protection field is never Type 0 ==="
cat > "$WORK/mutate_protection.py" <<'PYPROT'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if not evidence.protEnPresent:
    return ptMissing"""
new = """  if not evidence.protEnPresent:
    return ptType0"""
assert old in text, "the protection mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYPROT
phase missing-protection
mutate src/ironkeeper/storage/scsicap.nim "$WORK/mutate_protection.py"
build_unit
expect_unit_failure missing-protection "a missing protection field is never Type 0"
restore

echo "=== non-vacuity: the SMART exit bitmask of a combination is decoded ==="
cat > "$WORK/mutate_bitmask2.py" <<'PYBIT'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  result.failingStatus = (status and SmartBitFailingStatus) != 0"""
new = """  result.failingStatus = false"""
assert old in text, "the bitmask mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYBIT
phase smart-bitmask-2
mutate src/ironkeeper/storage/smartstatus.nim "$WORK/mutate_bitmask2.py"
build_unit
expect_unit_failure smart-bitmask-2 "the combination decodes the failing-status bit"
restore

echo "=== non-vacuity: the transitive ownership propagation ==="
cat > "$WORK/mutate_transitive.py" <<'PYTRANS'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  for edge in graph.edges:
    # The partition relationship is a dependency like every other one: the
    # partition depends on the whole disk, and a consumer of the partition
    # is therefore a consumer of the disk.
    outgoing.mgetOrPut(edge.backing, @[]).add edge.consumer"""
new = """  for edge in graph.edges:
    if edge.kind == "block_holder":
      outgoing.mgetOrPut(edge.backing, @[]).add edge.consumer"""
assert old in text, "the transitive mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYTRANS
phase transitive-ownership
mutate src/ironkeeper/storage/ownership/graph.nim "$WORK/mutate_transitive.py"
build_unit
expect_unit_failure transitive-ownership "the transitive consumer of the disk is found"
restore

echo "=== non-vacuity: a missing provider is never an absence ==="
cat > "$WORK/mutate_absence.py" <<'PYABSENCE'
import sys
path = sys.argv[1]
text = open(path).read()
old = """    if not entry.resolved:
      result.findings.add "the swap source " & entry.source &
        " could not be resolved: " & entry.reason
      inc unresolvedSwaps
      continue"""
new = """    if not entry.resolved:
      continue"""
assert old in text, "the absence mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYABSENCE
phase missing-provider
mutate src/ironkeeper/storage/ownership/reconcile.nim "$WORK/mutate_absence.py"
build_unit
expect_unit_failure missing-provider "the unresolved swap source is reported as a finding"
restore

echo "=== non-vacuity: a missing required provider is never complete ==="
cat > "$WORK/mutate_provider_manifest.py" <<'PYPROVIDER'
import sys
path = sys.argv[1]
text = open(path).read()
old = """    if not results.reported(id):
      result.missing.add id
      result.complete = false
      continue"""
new = """    if not results.reported(id):
      result.missing.add id
      continue"""
assert old in text, "the provider manifest mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYPROVIDER
phase missing-required-provider
mutate src/ironkeeper/storage/ownership/providers.nim "$WORK/mutate_provider_manifest.py"
build_unit
expect_unit_failure missing-required-provider "a missing required provider is indeterminate"
restore

echo "=== non-vacuity: the policy version is the exact one ==="
cat > "$WORK/mutate_policy_version.py" <<'PYPOLICY'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if context.intent.policyVersion != policyVersionOf(context.intent.operation):"""
new = """  if false:"""
assert old in text, "the policy version mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYPOLICY
phase exact-policy-version
mutate src/ironkeeper/storage/safety/guard.nim "$WORK/mutate_policy_version.py"
build_unit
expect_unit_failure exact-policy-version "the refusal names the policy version the guard enforces"
restore

echo "=== non-vacuity: the disk sequence mismatch is refused ==="
cat > "$WORK/mutate_diskseq.py" <<'PYDISKSEQ'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if identity.diskSequence != expectedDiskSequence:
    return (ok: false, reason: "the opened descriptor names the registration " &
      identity.diskSequence & " and not the expected " & expectedDiskSequence)"""
new = ""
assert old in text, "the disk sequence mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYDISKSEQ
phase disk-sequence
mutate src/ironkeeper/storage/safety/devicehandle.nim "$WORK/mutate_diskseq.py"
build_unit
expect_unit_failure disk-sequence "the disk sequence mismatch is refused"
restore

echo "=== non-vacuity: the descriptor lifecycle of the traversal ==="
cat > "$WORK/mutate_descriptor.py" <<'PYDESCRIPTOR'
import sys
path = sys.argv[1]
text = open(path).read()
old = """      else:
        discard posix.close(root.fd)
      current = next.fd"""
new = """      current = next.fd"""
assert old in text, "the descriptor mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYDESCRIPTOR
phase descriptor-lifecycle
mutate src/ironkeeper/storage/fsauth.nim "$WORK/mutate_descriptor.py"
build_unit
expect_unit_failure descriptor-lifecycle "the component-wise resolution does not leak a descriptor"
restore

echo "=== non-vacuity: the width of a native answer is mandatory ==="
cat > "$WORK/mutate_width.py" <<'PYWIDTH'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if writtenBytes != sizeof(uint64).int:
    return unobserved("the kernel wrote " & $writtenBytes &
                      " byte(s) for a 64-bit query of " & $sizeof(uint64) &
                      " byte(s)", errorCode)"""
new = """  if false:
    return unobserved("the kernel wrote " & $writtenBytes &
                      " byte(s) for a 64-bit query of " & $sizeof(uint64) &
                      " byte(s)", errorCode)"""
assert old in text, "the native width mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYWIDTH
phase native-width
mutate src/ironkeeper/storage/safety/devapi.nim "$WORK/mutate_width.py"
build_unit
expect_unit_failure native-width "a 64-bit answer of 4-byte width is refused"
restore

echo "=== non-vacuity: the geometry the operation requires is mandatory ==="
cat > "$WORK/mutate_geometry.py" <<'PYGEOMETRY'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if expected.len == 0 or not isCanonicalDecimal(expected):
    return (ok: false, reason: "the operation states no canonical " & name &
      ", so the subject of the operation cannot be verified")"""
new = """  if expected.len == 0:
    return (ok: true, reason: "")
  if not isCanonicalDecimal(expected):
    return (ok: false, reason: "the operation states no canonical " & name &
      ", so the subject of the operation cannot be verified")"""
assert old in text, "the mandatory geometry mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYGEOMETRY
phase mandatory-geometry
mutate src/ironkeeper/storage/safety/devicehandle.nim "$WORK/mutate_geometry.py"
build_unit
expect_unit_failure mandatory-geometry "an unstated capacity is refused"
restore

echo "=== non-vacuity: an absent maintenance declaration fails closed ==="
cat > "$WORK/mutate_scope.py" <<'PYSCOPE'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if not fileExists(path):
    result.failures.add "the maintenance authority was not observed: no " &
      "maintenance scope document was found at " & path & ", so no declared " &
      "maintenance intent covers any device"
    return"""
new = """  if not fileExists(path):
    result.ok = true
    return"""
assert old in text, "the maintenance scope mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYSCOPE
phase maintenance-scope-fail-closed
mutate src/ironkeeper/storage/safety/maintenance.nim "$WORK/mutate_scope.py"
build_unit
expect_unit_failure maintenance-scope-fail-closed "an absent declaration is not coordination"
restore

echo "=== non-vacuity: a replayed collection does not revalidate ==="
cat > "$WORK/mutate_replay.py" <<'PYREPLAY'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if not isAfter(initial, refreshedIdentity):"""
new = """  if false:"""
assert old in text, "the replay refusal anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYREPLAY
phase replay-refusal
mutate src/ironkeeper/storage/safety/guard.nim "$WORK/mutate_replay.py"
build_unit
expect_unit_failure replay-refusal "a pass older than the pass the guard acted on revalidates nothing"
restore

echo "=== non-vacuity: an unissued collection identity is not evidence ==="
cat > "$WORK/mutate_issued.py" <<'PYISSUED'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if identity.ordinal <= 0 or identity.marker.len == 0 or
      identity.finishedAt.len == 0:
    return false"""
new = """  if identity.ordinal <= 0 or identity.marker.len == 0 or
      identity.finishedAt.len == 0:
    return true"""
assert old in text, "the issued identity anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYISSUED
phase unissued-identity
mutate src/ironkeeper/storage/ownership/collection.nim "$WORK/mutate_issued.py"
build_unit
expect_unit_failure unissued-identity "a refused issue is never issued"
restore

echo "=== non-vacuity: the maintenance authority is matched to the subject ==="
cat > "$WORK/mutate_maintenance_subject.py" <<'PYMAMSUBJECT'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if scope.subjectKey != subject:
    return (false, "the maintenance authority covers the device " &"""
new = """  if false:
    return (false, "the maintenance authority covers the device " &"""
assert old in text, "the maintenance subject mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYMAMSUBJECT
phase maintenance-subject-match
mutate src/ironkeeper/storage/safety/maintenance.nim "$WORK/mutate_maintenance_subject.py"
build_unit
expect_unit_failure maintenance-subject-match "the refusal names the device the window does not cover"
restore

echo "=== non-vacuity: the guard refuses a subject its maintenance authority does not cover ==="
cat > "$WORK/mutate_maintenance_gate.py" <<'PYMAMGATE'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if not coordinated.ok:
    result.reasons.add "the maintenance authority does not authorise this " &"""
new = """  if false:
    result.reasons.add "the maintenance authority does not authorise this " &"""
assert old in text, "the maintenance gate mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYMAMGATE
phase maintenance-before-acquisition
mutate src/ironkeeper/storage/safety/guard.nim "$WORK/mutate_maintenance_gate.py"
build_unit
expect_unit_failure maintenance-before-acquisition "a refused maintenance authority caused no collection"
restore

echo "=== non-vacuity: sealed evidence is bound to its own content digest ==="
cat > "$WORK/mutate_digest.py" <<'PYDIGEST'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if evidenceDigest(evidence.report) != identity.digest:"""
new = """  if false:"""
assert old in text, "the digest mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYDIGEST
phase evidence-digest
mutate src/ironkeeper/storage/ownership/collect.nim "$WORK/mutate_digest.py"
build_unit
expect_unit_failure evidence-digest "provider results replaced after the pass finished are refused"
restore

echo "=== non-vacuity: the identity is bound to the observation interval ==="
cat > "$WORK/mutate_interval.py" <<'PYINTERVAL'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if report.collectedAt < identity.startedAt or
      report.collectedAt > identity.finishedAt:"""
new = """  if false:"""
assert old in text, "the interval mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYINTERVAL
phase observation-interval
mutate src/ironkeeper/storage/ownership/collect.nim "$WORK/mutate_interval.py"
build_unit
expect_unit_failure observation-interval "an observation outside the interval of the pass that claims"
restore

echo "=== non-vacuity: an additional provider never replaces an observation ==="
cat > "$WORK/mutate_extra_merge.py" <<'PYEXTRA'
import sys
path = sys.argv[1]
text = open(path).read()
old = """    result.providers.add p
    result.findings.add "the additional result of the provider " &"""
new = """    var kept: seq[ProviderResult] = @[]
    for existing in result.providers:
      if existing.provider != p.provider:
        kept.add existing
    result.providers = kept
    result.providers.add p
    result.findings.add "the additional result of the provider " &"""
assert old in text, "the additional-provider merge mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYEXTRA
phase extra-provider-merge
mutate src/ironkeeper/storage/ownership/reconcile.nim "$WORK/mutate_extra_merge.py"
build_unit
expect_unit_failure extra-provider-merge "the additional result did not displace the established one"
restore
echo "=== non-vacuity: an MD consumer is attributed, not left unnamed ==="
cat > "$WORK/mutate_md_attribution.py" <<'PYMDATTR'
import sys
path = sys.argv[1]
text = open(path).read()
old = """    if consumerNode.mdLevel.len > 0:
      category = ecMdArray"""
new = """    if false:
      category = ecMdArray"""
assert old in text, "the MD attribution mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYMDATTR
phase md-attribution
mutate src/ironkeeper/storage/ownership/reconcile.nim "$WORK/mutate_md_attribution.py"
build_unit
expect_unit_failure md-attribution "the MD consumer is recorded as array membership with its level"
restore

echo "=== non-vacuity: an unidentified stacked subsystem fails the stack obligations closed ==="
cat > "$WORK/mutate_stack_unattributed.py" <<'PYSTACKUNATT'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if unattributedDm.len > 0:
    let stackReason ="""
new = """  if false:
    let stackReason ="""
assert old in text, "the unattributed-stack mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYSTACKUNATT
phase stack-unattributed-subsystem
mutate src/ironkeeper/storage/ownership/reconcile.nim "$WORK/mutate_stack_unattributed.py"
build_unit
expect_unit_failure stack-unattributed-subsystem "all three stack obligations go partial on an unidentified subsystem"
restore


echo "=== non-vacuity: the pass performs the ZFS membership observation ==="
cat > "$WORK/mutate_zfs_membership.py" <<'PYZFSMEMBER'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  providers.add zfsstatus.providerResult(status, membership)"""
new = """"""
assert old in text, "the ZFS membership mutation anchor was not found"
assert text.count(old) == 1, "the ZFS membership mutation anchor is not unique"
open(path, "w").write(text.replace(old, new, 1))
PYZFSMEMBER
phase zfs-membership-observation
mutate src/ironkeeper/storage/ownership/collect.nim "$WORK/mutate_zfs_membership.py"
build_unit
expect_unit_failure zfs-membership-observation "the membership of a pool the backend published is observed by the pass"
restore

echo "=== non-vacuity: a ZFS member name is never authority for a binding ==="
# The forbidden behaviour is **not** a refusal of shared names: two members that
# end with the same component and resolve to distinct objects must both bind,
# and the suite witnesses that. What must stay forbidden is a fallback *by name*
# - resolving a published member as a name under the device root when the path
# it states resolves nowhere. This mutation reintroduces exactly that fallback,
# and the witness that catches it is the dangling alias whose basename matches a
# real device of the pass: under the mutant the alias binds that device.
cat > "$WORK/mutate_zfs_basename_fallback.py" <<'PYZFSBIND'
import sys
path = sys.argv[1]
text = open(path).read()
old = """    let resolved = resolveMemberPath(devRoot, binding.statedPath)"""
new = """    var resolved = resolveMemberPath(devRoot, binding.statedPath)
    if resolved.failure.len > 0:
      resolved = resolveMemberPath(devRoot, binding.statedPath.splitPath.tail)"""
assert old in text, "the ZFS basename-fallback mutation anchor was not found"
assert text.count(old) == 1, "the ZFS basename-fallback mutation anchor is not unique"
open(path, "w").write(text.replace(old, new, 1))
PYZFSBIND
phase zfs-basename-fallback
mutate src/ironkeeper/storage/ownership/zfsmembership.nim "$WORK/mutate_zfs_basename_fallback.py"
build_unit
expect_unit_failure zfs-basename-fallback "a dangling alias binds nothing even when the basename exists"
restore

echo "=== non-vacuity: a recognised allocation class is accounted in any shape ==="
# The predecessor read a pool-level allocation-class container only when it
# happened to be an object, so `special: null` or `cache: []` disappeared without
# a word and the pool looked complete on the strength of its data topology. This
# mutation restores that predecessor behaviour.
cat > "$WORK/mutate_zfs_class_shape.py" <<'PYZFSCLASS'
import sys
path = sys.argv[1]
text = open(path).read()
old = """      if value.kind == JObject:
        pool.containers.add field
      decodeContainer(state, pool, field, value)"""
new = """      if value.kind != JObject:
        continue
      pool.containers.add field
      decodeContainer(state, pool, field, value)"""
assert old in text, "the allocation-class shape mutation anchor was not found"
assert text.count(old) == 1, "the allocation-class shape mutation anchor is not unique"
open(path, "w").write(text.replace(old, new, 1))
PYZFSCLASS
phase zfs-allocation-class-shape
mutate src/ironkeeper/storage/ownership/zfsdocument.nim "$WORK/mutate_zfs_class_shape.py"
build_unit
expect_unit_failure zfs-allocation-class-shape "an allocation class published as null names its own shape"
restore

echo "=== non-vacuity: completeness is accounted per imported pool ==="
# An aggregate leaf count across pools is not coverage: a pool whose own
# data-topology container is empty established nothing about that pool. The
# mutation removes the per-pool accounting, leaving a document with one good pool
# and one empty pool looking complete.
cat > "$WORK/mutate_zfs_per_pool.py" <<'PYZFSPOOL'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if pool.containers.len > 0 and pool.roots.len == 0 and
      ZfsPoolContainerKey in pool.containers:"""
new = """  if false:"""
assert old in text, "the per-pool completeness mutation anchor was not found"
assert text.count(old) == 1, "the per-pool completeness mutation anchor is not unique"
open(path, "w").write(text.replace(old, new, 1))
PYZFSPOOL
phase zfs-per-pool-completeness
mutate src/ironkeeper/storage/ownership/zfsdocument.nim "$WORK/mutate_zfs_per_pool.py"
build_unit
expect_unit_failure zfs-per-pool-completeness "an empty data-topology container is never completeness"
restore

echo "=== non-vacuity: a member's registration comes from its own device ==="
cat > "$WORK/mutate_zfs_registration.py" <<'PYZFSREG'
import sys
path = sys.argv[1]
text = open(path).read()
old = """      registration = graph.nodes[node.parentKey].registration
      registrationSource = node.parentKey"""
new = """      registration = ""
      registrationSource = node.parentKey"""
assert old in text, "the ZFS registration mutation anchor was not found"
assert text.count(old) == 1, "the ZFS registration mutation anchor is not unique"
open(path, "w").write(text.replace(old, new, 1))
PYZFSREG
phase zfs-member-registration
mutate src/ironkeeper/storage/ownership/zfsmembership.nim "$WORK/mutate_zfs_registration.py"
build_unit
expect_unit_failure zfs-member-registration "its registration is the disk sequence of its own parent disk"
restore

echo "=== the phase inventory is complete before the selection is validated ==="
# The C1 continuation registers its four phases **before** the selection is
# validated. The `phase` helper appends a label when its phase runs, so a label
# defined only further down would be refused as "not a phase of this gate" and
# a targeted run could not name it.
#
# This is also where the incumbent accepted executables stop being replaced:
# the predecessor published the restored binaries **here**, before the four C1
# phases below had even executed, so a campaign that failed afterwards still
# had already overwritten the accepted artefacts. Publication now happens once,
# in the terminal stage of this script, after every selected phase has executed
# and every mutation has been restored.
ALL_PHASES="${ALL_PHASES:-} admission-record-exact custody-completion-gate qualification-configuration-binding raw-consumer-exact-descriptor"
if ! assert_selection_is_real; then
  gate_summarise "storage-non-vacuity" "${FAILED[@]}" || exit 1
  exit 1
fi
if [ -n "$SELECTED_PHASES" ]; then
  echo "gate: ok   selection (targeted run: ${SELECTED_PHASES//,/ }; not a complete qualification)"
else
  echo "gate: ok   selection (complete inventory: every phase of this gate is selected)"
fi

echo "=== non-vacuity: the admission record is exact (C1/W1) ==="
cat > "$WORK/mutate_admission_record.py" <<'PYRECORD'
import sys
path = sys.argv[1]
text = open(path).read()
old = """  if posix.ftruncate(fd, 0) != 0:
    return (ok: false, reason: \"the reservation file could not be truncated \" &
            \"before the record was written: \" & osErrorMsg(osLastError()))
"""
new = ""
assert old in text, "the admission record mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYRECORD
phase admission-record-exact
mutate src/ironkeeper/storage/safety/admissionlock.nim "$WORK/mutate_admission_record.py"
build_unit
expect_unit_failure admission-record-exact "the short-record reservation is obtained"
restore

echo "=== non-vacuity: the custody completion gate (C1/W2) ==="
cat > "$WORK/mutate_custody_gate.py" <<'PYCUSTODY'
import sys
path = sys.argv[1]
text = open(path).read()
old = """    if not blkid.unresolvedWorkerFinished(record.jobToken):
      return false"""
new = """    if false and not blkid.unresolvedWorkerFinished(record.jobToken):
      return false"""
assert old in text, "the custody completion mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYCUSTODY
phase custody-completion-gate
mutate src/ironkeeper/storage/safety/custody.nim "$WORK/mutate_custody_gate.py"
build_unit
expect_unit_failure custody-completion-gate "reclamation before completion is refused"
restore

echo "=== non-vacuity: qualification is bound to a configuration (C1/W3) ==="
cat > "$WORK/mutate_qualification_binding.py" <<'PYQUAL'
import sys
path = sys.argv[1]
text = open(path).read()
old = """    if entry.libraryVersion == libraryVersion and
       entry.libraryDate == libraryDate and
       entry.superblockFlags == superblockFlags and
       entry.partitionFlags == partitionFlags:
      return true"""
new = """    if true:
      return true"""
assert old in text, "the qualification binding mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYQUAL
phase qualification-configuration-binding
mutate src/ironkeeper/storage/ownership/qualificationrecord.nim "$WORK/mutate_qualification_binding.py"
build_unit
expect_unit_failure qualification-configuration-binding "qualification is not inherited by another library version"
restore

echo "=== non-vacuity: the raw-consumer exclusion is wired in (C1/W4) ==="
cat > "$WORK/mutate_raw_consumer_wiring.py" <<'PYRAW'
import sys
path = sys.argv[1]
text = open(path).read()
old = "    let owned = rawconsumers.ownedDescriptorKeys(ownedDescriptorsNamed)"
new = "    let owned = initTable[string, bool]()  # mutation: ignore the supplied identity"
assert old in text, "the raw-consumer wiring mutation anchor was not found"
open(path, "w").write(text.replace(old, new, 1))
PYRAW
phase raw-consumer-exact-descriptor
mutate src/ironkeeper/storage/ownership/collect.nim "$WORK/mutate_raw_consumer_wiring.py"
build_unit
expect_unit_failure raw-consumer-exact-descriptor "the invocation-owned verified descriptor is excluded by the pass"
restore

echo "=== every mutation is restored ==="
# The **last restoration boundary** of this gate. No source file is mutated
# below this line, so every artefact produced from here on is produced from
# the restored implementation.
restore
PHASE_ACTIVE=1
if assert_no_mutation_pending; then
  retire_mutations
fi

echo "=== the restored implementation is green ==="
build_unit
set +e
"$WORK/unit_tests" > "$WORK/restored.log" 2>&1
status=$?
set -e
if [ "$status" -ne 0 ]; then
  echo "gate: FAIL restored-implementation: the suite is not green after the restore" >&2
  tail -20 "$WORK/restored.log" >&2
  FAILED+=("restored-implementation")
else
  echo "gate: ok   restored-implementation (the suite is green)"
fi

echo "=== the accepted executables are produced from the restored sources ==="
# Publication is the last thing this gate does to the tree, and it is guarded.
#
# A campaign that failed a phase, could not restore a mutation or could not
# verify the restored implementation publishes **nothing**: the incumbent
# accepted executables survive a failed run, and a failed run cannot leave a
# successful qualification verdict behind it.
#
# Both variants are staged and checked inside this invocation's temporary
# directory before either of them is moved into `build/`. Nothing unverified is
# ever moved into place, and the move itself is a same-filesystem rename of a
# finished file.
publish_accepted_executables() {
  local name
  local digest
  local staged="$WORK/accepted"
  local primary="$ROOT/build"
  if [ "${#FAILED[@]}" -gt 0 ]; then
    echo "gate: FAIL publication-withheld: a failed campaign publishes no accepted executable" >&2
    echo "::error title=non-vacuity publication-withheld::a failed campaign publishes no accepted executable"
    FAILED+=("publication-withheld")
    return 0
  fi
  if ! build_integration; then
    echo "gate: FAIL restored-binaries: the restored disposable tree did not build" >&2
    echo "::error title=non-vacuity restored-binaries::the restored disposable tree did not build"
    FAILED+=("restored-binaries")
    return 0
  fi
  rm -rf "$staged"
  mkdir -p "$staged"
  for name in ironkeeper ironkeeper-testing; do
    if [ ! -x "$SOURCE_TREE/build/$name" ]; then
      echo "gate: FAIL restored-binaries: the restored disposable tree produced no $name" >&2
      echo "::error title=non-vacuity restored-binaries::the restored disposable tree produced no $name"
      FAILED+=("restored-binaries")
      return 0
    fi
    cp "$SOURCE_TREE/build/$name" "$staged/$name"
    chmod +x "$staged/$name"
    # Identity: the staged artefact is byte-identical to the one the restored
    # build produced and is executable where it is published from.
    if ! cmp -s "$SOURCE_TREE/build/$name" "$staged/$name" || [ ! -x "$staged/$name" ]; then
      echo "gate: FAIL restored-binaries: the staged $name is not the restored build" >&2
      FAILED+=("restored-binaries")
      return 0
    fi
    digest="$(shasum -a 256 "$staged/$name" 2>/dev/null | cut -d' ' -f1 || true)"
    echo "gate: ok   accepted-executable-$name${digest:+ (sha256 $digest)}"
  done
  # Applicability: the variants differ in their compile-time definition, so
  # publishing one file twice is not a publication of two variants.
  if cmp -s "$staged/ironkeeper" "$staged/ironkeeper-testing"; then
    echo "gate: FAIL restored-binaries: the two accepted variants are the same file" >&2
    echo "::error title=non-vacuity restored-binaries::the two accepted variants are the same file"
    FAILED+=("restored-binaries")
    return 0
  fi
  mkdir -p "$primary"
  for name in ironkeeper ironkeeper-testing; do
    mv -f "$staged/$name" "$primary/$name"
    if [ ! -x "$primary/$name" ]; then
      echo "gate: FAIL restored-binaries: $primary/$name is not executable after publication" >&2
      FAILED+=("restored-binaries")
      return 0
    fi
  done
  rmdir "$staged" 2>/dev/null || true
  echo "gate: ok   restored-binaries (the accepted executables are the restored ones)"
}
publish_accepted_executables

# The gate is over. The primary tree is checked **again**, after every
# mutation and every rebuild. The gate claims that it never changed the tree
# the operator works in, and this is where the claim is settled.
assert_primary_tree_unchanged "after"

if [ "${#FAILED[@]}" -gt 0 ]; then
  gate_summarise "storage-non-vacuity" "${FAILED[@]}" || exit 1
  exit 1
fi
gate_summarise "storage-non-vacuity"
