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

Per-case logs of the final full gate run are kept under
`/tmp/irk-final-gate-logs/` and copied into this evidence directory as
`nonvacuity-logs/`.
