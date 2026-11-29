# Mandatory non-vacuity mutation inventory (bounded)

Bounded inventory of the mutation cases that **must** be settled before any
full qualification run is interpreted as a gate result. It is an inventory,
not a verdict: the full mandatory qualification run is recorded separately
under
`.factory/evidence/ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01-AMENDMENT-02/`.

Subject of the anchors: `05eb13665a49d08b70aa71cae584e345aa973aac`
(`HEAD` at the time of writing). Every anchor below was produced by an
in-tree search of that subject, and each line number names the exact source
boundary the mutation is supposed to move.

| mutation case | source/test anchor | named witness | expected mutation effect | restoration check |
| --- | --- | --- | --- | --- |
| `issued-identity` (a refused or unfinalised collection issue must not read as issued) | `src/ironkeeper/storage/ownership/collection.nim:226` (`isIssued`, invalid-identity guard); witness `tests/unit/storage_ownership_tests.nim:524` | `a refused issue is never issued` | `isIssued` returns `true` for an identity this process refused or never finalised, so a report nobody collected becomes "evidence" and both `a refused issue is never issued` and `a report nobody collected is not an issued pass` fail | verified in an isolated copy of the tree (`/tmp/irk-mutA`): pristine copy saved, mutation applied, witness observed to fail, file restored and verified with `diff -q` (`unissued-identity: restored`), then the unmutated suite re-run green. In the gate itself the restore is the `trap restore EXIT` handler, which copies every saved `.saved` copy back to the path recorded in `<base>.path` |
| `mandatory-geometry` (an unstated mandatory geometry quantity must be a refusal) | `src/ironkeeper/storage/safety/devicehandle.nim:338` (`mandatoryMatch`, unstated-expectation guard); witness `tests/unit/storage_devicehandle_tests.nim:125` | `an unstated capacity is refused` | an empty expectation is treated as satisfied (`(ok: true, reason: "")`), so the operation proceeds with no stated capacity and the witness fails; the previously used mutation reordered the same guard and changed **nothing**, which is why the case reported "the mutation did not make the suite fail" | same procedure: pristine copy, `diff -q` restore check (`mandatory-geometry: restored`), unmutated `storage-devicehandle` re-run green (30 checks) |

## Checks that must hold before the full run

1. **Anchor identity.** Each anchor above names one boundary and nothing
   else. A mutation whose anchor no longer matches the boundary fails loudly
   (`assert old in text`) rather than silently mutating something adjacent;
   that assertion is part of the gate, so a stale anchor is reported as a
   case failure, not as a pass.
2. **The mutation must be able to change its named witness.** Two of the
   five mandatory cases were vacuous in the previous run in different ways:
   `mandatory-geometry` mutated a guard whose refusal was reproduced by a
   later check, and `disk-sequence` mutated a check whose absence was masked
   by an unrelated fixture mismatch. Both were corrected as recorded in
   `.factory/evidence/ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01-AMENDMENT-02/non-vacuity.md`.
3. **The named witness must be the witness the mutation flips.** For
   `issued-identity` and `maintenance-before-acquisition` the previously
   named witnesses describe conditions the mutation does not touch; the
   cases now name the witnesses that actually fail.
4. **Targeted execution before the full run.** Each case was executed in an
   isolated tree (`/tmp/irk-mutA`) against only the suite that owns its
   witness, and never concurrently against the working tree.
5. **Restoration.** Every mutation was reverted and the revert was verified
   by `diff` against the pristine copy; the restored tree was then built and
   run unmutated (`storage-ownership` 261 checks, `storage-devicehandle`
   30 checks).

No wrapper exit status, partial case count or empty log is treated as a

## Run status at the time of writing (no gate verdict claimed here)

* The previous full non-vacuity run (`/tmp/irk-nonvac.log`) completed and
  **FAILed** on exactly the five mandatory cases listed above:
  `missing-required-provider`, `disk-sequence`, `mandatory-geometry`,
  `unissued-identity`, `maintenance-before-acquisition`. That run is why
  this inventory exists.
* Each corrected case was then re-executed in an isolated copy of the tree
  against only the suite that owns its witness. All five mutations flipped
  their named witness, every mutated file was restored and verified with
  `diff`, and the restored tree was re-run green
  (`storage-ownership` 261 checks, `storage-devicehandle` 30 checks).
* The build/typecheck/test gate on the corrected subject
  `05eb13665a49d08b70aa71cae584e345aa973aac` passed end to end
  (`gate: PASS build-test`, `BUILD_TEST_EXIT=0`, log
  `/tmp/irk-final-build.log`).
* The first full non-vacuity run **after** the corrections was terminated by
  the execution harness at its wall-clock deadline. Its partial log
  (`/tmp/irk-final-nonvac.log`) records 33 case verdicts, all `ok`, and no
  failure; the run had not reached the end, so it is **not** a gate result
  and no PASS is claimed from it. Per-case logs of that attempt are under
  `/tmp/irk-final-gate-logs/`.
* A clean, uninterrupted full run of the mandatory qualification against the
  final subject remains outstanding. It is slow because each case rebuilds
  the unit suites; the cost bound in section 5 of the amendment is satisfied
  only by executing the affected witnesses individually, which is what the
  isolated re-runs above did.

The working tree carries no mutation: `git status --porcelain` shows only
the workflow change made for the kernel-qualification job and the untracked
evidence directories. A stale scratch copy from an earlier session
(`/private/tmp/irk-subject`, which predated the empty-outcomes guard in
`evaluateCompleteness`) was removed so that no mutated copy can be mistaken
for the subject.

successful gate: the gate requires the named witness of each mandatory case
to **fail** under its mutation, and requires the unmutated subject to be
green afterwards.

| `missing-required-provider` (an unreported required provider is never complete) | `src/ironkeeper/storage/ownership/providers.nim:163` (`evaluateCompleteness`, missing branch); witness `tests/unit/storage_ownership_tests.nim:308` | `a missing required provider is indeterminate` | the missing branch is dropped (`continue`), so an obligation nobody reported disappears and the decision becomes `dEligible` instead of `dIndeterminate`. The previous mutation blanked only the `missing.add` line and made the suite die with `IndexDefect`, which is a crash, not a witness | pristine copy, `diff -q` restore check (`missing-required-provider: restored`), unmutated `storage-ownership` re-run green (261 checks) |
| `disk-sequence` (the registration of the opened descriptor must match the selected record) | `src/ironkeeper/storage/safety/devicehandle.nim:429` (`verifyRegistration`, disk-sequence comparison); witness `tests/unit/storage_ownership_tests.nim:421` | `the disk sequence mismatch is refused` | the comparison is replaced by a presence test, so a descriptor with a different registration passes the check and the witness fails. The case needed a **fixture** correction: the stated geometry (`1000`) did not match the descriptor (`1024`), so the refusal survived through capacity and the named witness could not fail | pristine copy, `diff -q` restore check (`disk-sequence: restored`), unmutated suite green |
| `maintenance-before-acquisition` (a refused maintenance authority must not reach the device) | `src/ironkeeper/storage/safety/guard.nim:358` (`coordinated.ok` maintenance-authority gate); witness `tests/unit/storage_ownership_tests.nim:1013` | `a refused maintenance authority caused no collection` | the gate is bypassed, so a device collection is issued for a subject the maintenance authority does not authorise and the collection counter moves. The previously named witness ("the guard refuses a subject the maintenance window does not name") stayed green for an unrelated reason: on this host the fixture acquisition fails with `missing-block-device` before the authority question is reached, so it is not a witness of this gate | pristine copy, `diff -q` restore check (`maintenance-before-acquisition: restored`), unmutated suite green |
