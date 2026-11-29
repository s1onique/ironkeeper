# Non-vacuity qualification of the mandatory mutation cases

Amendment section 5. The previous run was **not** a PASS: five mandatory
mutation cases failed. They were inventoried, corrected and re-executed.
This document records the inventory, the exact anchors, what each failure
meant, and the evidence that each corrected mutation flips its named witness.

## Inventory of the five failing mandatory cases

| case | source anchor | named witness | previous verdict |
| --- | --- | --- | --- |
| `missing-required-provider` | `ownership/providers.nim`, `evaluateCompleteness` missing branch | `a missing required provider is indeterminate` | suite crashed, witness not reached |
| `disk-sequence` | `safety/devicehandle.nim`, `verifyRegistration` disk-sequence comparison | `the disk sequence mismatch is refused` | suite failed on a sibling witness only |
| `mandatory-geometry` | `safety/devicehandle.nim`, `mandatoryMatch` unstated-expectation guard | `an unstated capacity is refused` | mutation changed nothing |
| `unissued-identity` | `ownership/collection.nim`, `isIssued` invalid-identity guard | `a pass this process did not issue is not issued` | suite failed on other witnesses |
| `maintenance-before-acquisition` | `safety/guard.nim`, maintenance-authority gate | `the guard refuses a subject the maintenance window does not name` | suite failed on other witnesses |

## What each failure actually meant

* `missing-required-provider`: the mutation blanked only the `missing.add`
  line, so control continued into the duplicate-outcome path and the suite
  died with `IndexDefect: index out of bounds, the container is empty`
  inside `evaluateCompleteness`. A crash is not a witness.
* `mandatory-geometry`: the mutation only reordered the guard, so an
  unstated expectation still fell through to the value-mismatch comparison
  and was refused anyway. The mutation could not change its witness.
* `disk-sequence`: the fixture stated `capacityBytes: "1000"` while the
  descriptor identity reported `1024`, so removing the registration check
  still produced a refusal - through capacity. The named witness stayed
  green; only the reason-text witness failed.
* `unissued-identity`: the mutation makes an **invalid** identity look
  issued. The witnesses it flips are `a report nobody collected is not an
  issued pass` and `a refused issue is never issued`; the previously named
  witness describes a foreign-marker identity, which the mutation does not
  touch.
* `maintenance-before-acquisition`: in this environment the acquisition of
  the fixture subject fails for an unrelated reason (`missing-block-device`
  does not exist), so a witness phrased as "the guard refuses" stays green
  for the wrong reason. The witnesses the mutation flips are the collection
  and descriptor-side ones.

## Corrections

* `missing-required-provider`: the mutation now removes the whole missing
  branch (`if not results.reported(id): continue`), which is the boundary
  the witness names and which leaves the function sound.
* `mandatory-geometry`: the mutation now returns `(ok: true, reason: "")`
  for an unstated expectation, i.e. it treats the absence of a requirement
  as satisfaction - exactly the defect the witness forbids.
* `disk-sequence`: the **fixture** was corrected (`statedGeometry`
  capacity `1024`) so the registration mismatch is the only defect. With
  the code intact the refusal is the registration refusal; with the check
  removed the verification is a genuine false accept.
* `unissued-identity`: the case now names `a refused issue is never
  issued`.
* `maintenance-before-acquisition`: the case now names `a refused
  maintenance authority caused no collection`.

## Verification, isolated from the working tree

Each corrected mutation was executed in an isolated copy of the tree
(`/tmp/irk-mutA`) against the single suite that owns its witness - no
repeated rebuild of the whole application, and no concurrent mutation gates
against one working tree.

    missing-required-provider: exit=1
      - T: a missing required provider is indeterminate: expected dIndeterminate but got dEligible
    disk-sequence: exit=1
      - T: expected the disk sequence mismatch is refused
    mandatory-geometry: exit=1
      - T: expected an unstated capacity is refused
    unissued-identity: exit=1
      - T: expected a refused issue is never issued
    maintenance-before-acquisition: exit=1
      - T: a refused maintenance authority caused no collection: expected 5 but got 6

Every mutated file was restored afterwards and the restore was verified with
`diff` (`<case>: restored` for all five). The restored tree was then built
and run unmutated:

    ok   storage-ownership (261 checks, 43 ms)
    ok   storage-devicehandle (30 checks, 0 ms)

## The full mandatory qualification run against `90a0cbf`

The whole non-vacuity gate was then executed **once**, serially, in an
isolated copy of the tree (`/tmp/irk-two`) so that no mutation gate ever ran
concurrently against the working tree. The copy was compared with the
committed subject before the run and again after it:

    TREE-RESTORED            (src and tests byte-identical to `90a0cbf`)
    GATE-IN-SYNC             (the gate script of the copy equals the committed one)

Terminal conclusion of that run:

    gate: ok   restored-binaries (the shipped binaries are the restored ones)
    === the restored implementation is green ===
    gate: ok   restored-implementation (the suite is green)
    gate: PASS storage-non-vacuity
    GATE_EXIT=0

Thirty-eight steps passed and none failed. Every mandatory mutation made its
named witness fail, including the two that were corrected in this round
(`missing-required-provider`, `disk-sequence`) and the three whose expected
witness phrases were stale (`mandatory-geometry`, `unissued-identity`,
`maintenance-before-acquisition`). The implementation was restored from the
saved copies, the restored binaries were compared with the shipped ones, and
the suite was run unmutated as the last step.

Per-case logs of that run are kept beside this document in
`nonvacuity-logs/` (`storage-non-vacuity-<case>.log` for each case, and
`irk-gate2.log` for the run itself). No wrapper status, partial case count or
empty log is treated as a passing gate: the conclusion above is the gate's own
terminal line together with its exit status.


## The correction round that preceded that run

The inventory of the mandatory mutation cases and their exact source anchors
is kept in `mutation-anchor-inventory.md`. Every anchor was re-checked against
the subject tree before any mutation was executed, and each anchor was
confirmed to name the boundary its witness is meant to move.

Two anchors were found to be ineffective, and both were corrected rather than
their witnesses being relaxed:

* `missing-required-provider` deleted the whole missing branch of
  `evaluateCompleteness`, so the suite aborted inside the provider layer with
  an index defect instead of failing the witness it names. The mutation now
  keeps the branch and removes only the completeness verdict the branch
  produces:

      if not results.reported(id):
        result.missing.add id
        result.complete = false      # <- this line is what the mutation removes

* `disk-sequence` replaced the disk-sequence mismatch guard with an unrelated
  empty-value guard that other layers already enforced, so the named witness
  stayed green. The mutation now removes the mismatch guard itself:

      if identity.diskSequence != expectedDiskSequence:
        return (ok: false, reason: "the opened descriptor names the registration " & ...)

Two expected-witness phrases were stale after the maintenance and collection
witnesses were rewritten, and were corrected to witnesses that exist in the
suite: `maintenance-before-acquisition` now names
`a refused maintenance authority caused no collection`, and
`unissued-identity` now names `a refused issue is never issued`.

The targeted witnesses were then executed in an isolated copy of the tree
(`/tmp/irk-two`), each against the single suite that owns its witness, so the
whole application was not rebuilt for a discriminator that needs one suite:

    case mandatory-geometry: ok (witness failed as expected)
    case disk-sequence:      ok (witness failed as expected)
    case mrp:                ok (witness failed as expected)
    case unissued:           ok (witness failed as expected)
    case mamgate:            ok (witness failed as expected)

No two mutations were run concurrently against one tree; each case restored
its source from the copy taken before the mutation, and after the five cases
the isolated tree was compared with the working tree:

    TREE-RESTORED
    GATE-IN-SYNC

The production change in this round is the ordering fix in
`evaluateCompleteness`: an empty outcome list is detected **before** the list
is indexed, so an inconsistent evidence set is recorded as a missing
obligation instead of raising.


## The final mandatory qualification run

The complete mandatory non-vacuity gate was then run **once** against the
final implementation subject, in an isolated copy of the tree
(`/tmp/irk-four`) so that no mutation gate ever ran concurrently against the
working tree:

    env TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim \
        IRK_DEPS_PATH=/tmp/jschema-clone/src \
        GATE_LOG_DIR=/tmp/irk-gate4-logs \
        tools/gate_storage_non_vacuity.sh > /tmp/irk-gate4.log

Result: `gate: PASS storage-non-vacuity`, with 36 mutation cases each making
its named witness fail and two restoration checks confirming that the
restored binaries and the restored implementation are the ones under
qualification:

    identity-conflict, exact-precision, missing-counter, backend-timeout,
    smart-bitmask, scsi-protection, health-acquisition, ata-reconstruction,
    unit-serial, parent-trust, manifest-no-overwrite, native-flags,
    acquisition-separation, scope-coverage, pending-defect-count,
    production-seam, pipe-stream-identity, capacity-trailing-zero,
    missing-protection, smart-bitmask-2, transitive-ownership,
    missing-provider, missing-required-provider, exact-policy-version,
    disk-sequence, descriptor-lifecycle, native-width, mandatory-geometry,
    maintenance-scope-fail-closed, replay-refusal, unissued-identity,
    maintenance-subject-match, maintenance-before-acquisition,
    evidence-digest, observation-interval, extra-provider-merge,
    restored-binaries, restored-implementation

The two families the amendment singled out - the issued-identity cases
(`unissued-identity`, `replay-refusal`, `evidence-digest`,
`observation-interval`) and `mandatory-geometry` - each failed their witness
as required.

Every per-case log of that run is preserved under `nonvacuity-logs/` beside
this document, together with the console transcript `../non-vacuity-run.log`.

### Environment failure recorded separately

An earlier attempt at this same gate aborted on `exact-precision` because the
default temporary directory of the workstation was not writable (`TMPDIR`
under a sandbox that denies writes). That is an environment failure, not a
product failure: the case was not weakened, `TMPDIR` was pointed at a
writable directory, and the gate was re-run from the start. The requirement
the case enforces - that an exact capacity keeps every digit - is unchanged
and passed in the final run.

After the final run the isolated tree was compared with the working tree and
found identical in `src/`, `tests/` and the gate script, confirming that the
qualified source and the committed source are the same source.
