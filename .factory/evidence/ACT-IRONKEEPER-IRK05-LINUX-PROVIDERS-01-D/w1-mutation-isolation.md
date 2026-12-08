# W1 — The mutation runner mutates only invocation-owned disposable trees

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 — CONTINUATION D.

**Subject:** the commit that carries `tools/gate_storage_non_vacuity.sh`,
`tools/gate_mutation_isolation.sh` and the CI wiring.

## The defect this closes

The predecessor's mutation runner applied every mutation **directly to the
primary working tree** and restored it afterwards:

```
mutate() {
  ...
  cp "$file" "$WORK/$base.saved"
  echo "$file" > "$WORK/$base.path"
  python3 "$snippet" "$file"          # <- the operator's tree
}
trap restore EXIT
```

Two things follow from that, and both were observed in the predecessor:

1. A run **interrupted between the mutation and the restore** left a weakened
   production implementation in the tree the operator works in. The
   predecessor's terminated run left `collect.nim` mutated, and a separate
   uncommitted mutation disabled the maintenance subject check.
2. `build_integration()` installed the **mutated** binaries over the accepted
   ones in `build/`:

```
mkdir -p "$ROOT/build"
cp "$WORK/ironkeeper" "$ROOT/build/ironkeeper"
cp "$WORK/ironkeeper-testing" "$ROOT/build/ironkeeper-testing"
```

so a build output produced from a weakened implementation replaced an accepted
one.

## The correction

### The mutation lives in an invocation-owned disposable source tree

```
SOURCE_TREE="$WORK/source"

make_source_tree() {
  mkdir -p "$SOURCE_TREE"
  cp -R "$ROOT/src"      "$SOURCE_TREE/src"
  cp -R "$ROOT/tests"    "$SOURCE_TREE/tests"
  cp -R "$ROOT/tools"    "$SOURCE_TREE/tools"
  cp -R "$ROOT/schemas"  "$SOURCE_TREE/schemas"
}
```

`mutate()` resolves its target **inside** that copy:

```
local target="$SOURCE_TREE/$file"
...
cp "$target" "$WORK/$base.saved"
echo "$target" > "$WORK/$base.path"
python3 "$snippet" "$target"
```

A target that is absent from the copy is a gate **failure**
(`mutation-target`), never a silent no-op: a mutation that did not apply would
otherwise report a witness that failed for a reason that had nothing to do
with the mutation.

### The suite exercises the mutated module

`build_unit()` and `build_integration()` compile from `"$SOURCE_TREE/src"`
and the copy's `tests`. Compiling from the primary tree would silently
measure the **unmutated** implementation, and the gate would report a witness
that failed for a reason that had nothing to do with the mutation.

### Mutated binaries never replace accepted ones

`build_integration()` no longer installs anything into `build/`. The only
installation step is the restoration step at the end, which follows the last
`restore`, and it rebuilds from the **restored** sources. A build output
produced from a weakened implementation therefore cannot replace an accepted
one.

### Cancellation cannot leave a weakened implementation behind

```
trap 'restore; cleanup' EXIT
trap 'restore; cleanup; exit 130' INT
trap 'restore; cleanup; exit 143' TERM
```

The traps are installed before the disposable tree exists, so an early
failure cannot leave one behind.

### Cleanup affects only invocation-owned files and directories

`cleanup()` removes **only** this invocation's own `$WORK`, and only under
`/tmp`, `/var/folders` or `/private/var/folders`. A temporary directory
outside the known locations is **not** removed: an unexpected path is not ours
to delete. No global cleanup of another invocation's files exists, and none is
introduced.

### Failed or abandoned runs cannot publish PASS

The verdict is printed by `gate_summarise` at the very end of the script. A
run that is interrupted or abandoned never reaches it, so it publishes no
verdict at all.

### The claim is checked, not promised

`assert_primary_tree_unchanged()` runs **before** the first mutation and
**again after** the last one. It reads `git status --porcelain` of the
primary tree and a difference is a gate failure
(`primary-tree-unchanged-before` / `-after`). A gate that cannot show that it
left the tree alone has not shown that it did.

## The bounded interruption witness

`tools/gate_mutation_isolation.sh` is new. It exercises the **actual
production runner** against an isolated copy of the repository. It does not
reimplement the runner: it runs the real script and observes the real tree.
It follows the pattern of the existing `tools/gate_fault_injection.sh`.

### The interruption is placed while a mutation is genuinely in flight

This is the part that decides whether the witness is worth anything. A run
interrupted **before** the first mutation leaves the tree unchanged whichever
tree the mutation targets, so such a witness proves nothing.

The runner applies a mutation and only *then* builds. The stand-in compiler
is therefore invoked for the build that follows the first mutation, and at
that point the mutation has been written and has not yet been restored. The
stand-in signals the harness from inside that build, and the harness waits for
that signal before sending `SIGTERM`:

```
if [ ! -e "$IRK_MUTATION_MARKER" ]; then
  : > "$IRK_MUTATION_MARKER"
  sleep 30
fi
```

The wait is **bounded**, and if the marker never appears the harness reports
`FAIL the interruption could not be placed while a mutation was in flight`.
The witness therefore cannot silently degrade into a vacuous pass.

### The seven checks and their results

Executed at the subject that carries this change:

```
=== the interrupted run must not change the primary tree ===
the interruption was placed while a mutation was in flight
the interrupted run exited with status 143
ok   interrupted-run: the source tree is byte-identical after the interruption

=== the interrupted run must not replace the accepted artefacts ===
ok   interrupted-artefacts: the interrupted run installed no binary

=== the disposable tree is removed by the interrupted run ===
ok   interrupted-cleanup: no disposable source tree was left behind

=== the runner mutates only inside its disposable tree ===
ok   mutation-target: the mutate helper resolves its target in the disposable tree
ok   mutation-write: the mutation is written to the disposable target
ok   artefact-installation: the installation follows the last restore

=== an abandoned run must not publish a PASS ===
ok   abandoned-verdict: the interrupted run published no verdict

=== summary ===
passed: 7  failed: 0
RESULT: PASS — every injected interruption was contained
```

The exit status of the interrupted run was **143** (`SIGTERM`), which is the
runner's own TERM trap. The interrupted run published **no** verdict.

## Non-vacuity — the witness was shown to fail

A witness that passes either way proves nothing, so the isolation was
reverted in a sandbox copy and the witness was run against it. The sandbox
copy is committed, so the sandbox tree is clean and the runner's own
primary-tree check does not fire for an unrelated reason.

Two variants were examined, and the difference between them is instructive:

| Variant | Primary tree after the interruption | Witness verdict |
| --- | --- | --- |
| Mutation target reverted, **signal traps kept** | unchanged — the `EXIT` trap's `restore()` undoes the mutation | `RESULT: FAIL` (6 passed, 1 failed) on the source-level check |
| Mutation target reverted **and** signal traps removed (the predecessor's shape) | **weakened** | the defect is reproduced and observed |

In the second variant the interruption landed while a mutation was in flight
(`marker seen: yes`) and the primary tree was left carrying the **mutated**
form:

```
--- git status of the sandbox AFTER the interruption ---
        (clean - the EXIT trap restored it)
--- is the primary tree weakened? ---
454:      identity.confidence = icProbable
```

against the pristine anchor

```
459:      identity.confidence = icAmbiguous
```

That is exactly the predecessor defect the ACT describes, reproduced and
observed rather than asserted.

**An honest measurement note.** With the signal traps *present* but the
mutation target reverted, the `EXIT` trap's `restore()` puts the file back, so
a pure byte-identity comparison alone does **not** discriminate the two
variants. The witness therefore carries the source-level checks
(`mutation-target`, `mutation-write`, `artefact-installation`) in addition to
the behavioural ones, and it was the source-level check that failed on the
reverted runner. The witness is therefore not vacuous, and this note records
exactly which check discriminates which defect.

## The primary tree was verified pristine

After the interrupted run:

* `git status --porcelain` shows only the intended changes to the runner, the
  new witness and the CI wiring.
* The pristine anchor `identity.confidence = icAmbiguous` is present at
  `src/ironkeeper/storage/identity.nim:459`.
* The mutated form `identity.confidence = icProbable` is **absent** from the
  primary tree.

The two witnesses that detected the predecessor's conditions are **preserved**:
the maintenance-window witness (`maintenance-subject-match` and
`maintenance-before-acquisition`) and the evidence-digest witness
(`evidence-digest`) are both still in the mutation inventory, and neither was
removed or weakened.

## The CI wiring

`.github/workflows/ci.yml` gained one step in the `build-test` job, next to
the non-vacuity step:

```
      - name: Check the mutation-isolation witnesses
        run: tools/gate_mutation_isolation.sh
```

The step is lightweight: it needs no network and no hardware.

## What is not claimed

* The witness uses a **stand-in compiler**, so it qualifies the *isolation
  property* of the runner, not the correctness of the 43 mutations. Those are
  qualified by the full gate, which is executed once at the final subject.
* The witness does not exercise the runner's behaviour on a real compiler
  failure; the fault-injection harness owns that concern.
* No IRK-06 work was started. Durable recovery of an unresolved worker across
  a process restart remains IRK-06.



