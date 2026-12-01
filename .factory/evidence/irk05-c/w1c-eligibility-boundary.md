# W1C — one eligibility evaluator at the three guard boundaries

Item: `w1c` — one operation-specific eligibility evaluator at the initial
evaluation, at the post-acquisition revalidation and immediately before consumer
entry, each mandatory discriminator witnessed at a real boundary.

Subject: the worktree at `ff1344f` plus commit `fdbdd49` (`ownership: enforce one
eligibility evaluator at guard boundaries`) and commit `f1ea0a7` (`build: carry
the fixture-environment seam in the test-enabled build`), branch
`act/ironkeeper-device-ownership-safety-01`. Every number and quotation below is
output produced on this macOS development host in this continuation. No SSH
session, host operation, VM or QEMU instance was used.

## What the boundary now is

`src/ironkeeper/storage/safety/guard.nim` owns one evaluator and one enumeration
of the places it is consulted:

```nim
type EligibilityBoundary* = enum
  ebInitialEvaluation, ebPostAcquisitionRevalidation, ebConsumerEntry

proc assessEligibility*(report: OwnershipReport, intent: OperationIntent,
                        subject: string, registration: string,
                        boundary: EligibilityBoundary): EligibilityAssessment
```

It is called at all three boundaries and eligibility is decided nowhere else:
initial evaluation in `acquireGuard` (line 552), post-acquisition revalidation in
`revalidationReason` (line 369), consumer entry in `runGuarded` (line 752).
`revalidationReason` no longer takes a caller-supplied `seq[ProviderId]`; it takes
the `OperationIntent`, so which obligations apply follows the operation. The
three boundaries differ only in the phrase that names the evidence in a refusal
(`boundaryPhrase`).

Every input is an observation of the sealed collection belonging to **that**
boundary: policy identity (`intent.policyVersion` against `PolicyVersion`), the
subject and registration the evidence is about, observed execution scope
(`observationEnvironment == "host"` together with `hostWideCoverage`), identity
confidence, the residual-signature obligation (`poUnavailable` versus
`poInvalid`/`poPartial`), provider completeness, assessment completeness,
prerequisite completeness **for intrusive operations only**, and the positive
blockers. Required obligations come from
`requiredProviders(isIntrusive(intent.operation))`, never from a flag a caller
sets. Geometry and the descriptor's registration stay the business of
`verifyHandle`, which the guard also runs at all three boundaries, because only
the kernel can state them.

Consumer entry cannot be bypassed by holding a capability: `runGuarded` collects a
**fresh** sealed pass, verifies it, runs the evaluator on it and revokes the
capability when the evaluation fails or a blocker appeared
(`"the ownership of the device changed before the consumer was entered"`). The
revocation sits in a `finally`, so a consumer that raises releases the descriptor
too.

## The descriptor seam that made the granted path reachable

`src/ironkeeper/storage/safety/devicehandle.nim` gained a fixture facility that
exists only under `-d:ironkeeperTestSeams`:

```nim
proc installSeamDescriptor*(path: string, observation: NativeAbiObservation)
proc clearSeamDescriptors*()
proc seamDescriptorOpens*(path: string): int
proc seamDescriptorCloses*(path: string): int
proc seamDescriptorLive*(path: string): int
```

It registers the kernel ABI answer for one fixture path (block-device status,
major/minor, capacity, disk sequence, logical and physical sector sizes) and
counts opens, closes and live descriptors. The registered answer is projected by
the ordinary `identityFromAbi()` projection and verified by the ordinary
`verifyHandle`; the seam supplies no ownership report, no provider result, no
capability, no verdict and no geometry expectation. The internal hooks
(`seamAnswerFor`, `seamNoteOpen`, `seamNoteClose`) are `{.raises: [].}` and total,
because they are reached from the release path of every handle including its
destructor; they consult an empty table when nothing is registered.

This is what made the **granted** guard path witnessable on a host that owns no
block device: before it every guard witness refused before the descriptor, so
consumer entry — the boundary W1C is about — could not be reached at all.
## Executed witnesses

Seam unit suite (`tests/unit/storage_ownership_tests.nim`, run both through
`tools/build.sh` → `build/unit_tests` and as `build/w1c_seam_tests`):

```
ok   storage-ownership (349 checks, 762 ms)
```

The W1B record had 319 checks; the 30 new ones are the W1C block. Every
mandatory discriminator is exercised through a production guard procedure:

* identity became ambiguous after selection — `"a refresh that lost the
  authoritative identity revalidates nothing"`, produced by `revalidationReason`
  over a pass the fixture host published with `confidence = "inferred"`;
* registration changed — `"a refresh for another registration is refused"`, and
  the sealed-collection form `"the unsealed refresh is not evidence"`;
* provider completeness became incomplete — `"an incomplete refresh revalidates
  nothing"`, over a pass whose undertaken set was narrowed to the passive set
  while the intent names an intrusive operation;
* mandatory prerequisite became unavailable — `"a refresh that left the residual
  metadata unprobed revalidates nothing"` plus the prerequisite witness naming
  `"prerequisites"`, which only fires for the intrusive intent;
* positive blocker appeared after acquisition — `"the consumer is refused when a
  positive blocker appeared after the acquisition"`: the capability is granted
  while `8:99` carries no blocker, the seam observations are then re-installed so
  that a foreign mount over `8:99` exists, `runGuarded` refuses, the refusal names
  `"changed before the consumer was entered"`, the consumer counter stays at 1,
  `isAuthorized(capability)` is false, `seamDescriptorCloses == seamDescriptorOpens`
  and `seamDescriptorLive == 0`;
* policy version changed — `"an intent that names another policy revalidates
  nothing"` (`ironkeeper-ownership/v0` against a guard enforcing the current
  policy);
* consumer-entry evaluation cannot be bypassed — the two entry refusals above,
  plus `"a capability that has been entered is not reusable"` and `"the refused
  second entry ran no consumer"`.

Descriptor custody on the same fixture descriptor: a granted guard opens exactly
one more descriptor; the consumer runs exactly once; closes equal opens and no
descriptor is left live after normal completion, after a refusal at entry, after
a refusal for a prerequisite that became unavailable, and after a consumer that
raised (`"the exception of the consumer reaches its caller"`, `"no descriptor of
the fixture survived the exception"`).

## Targeted non-vacuity (selected-phase qualification)

Each mutation was applied to `guard.nim` in the worktree, the seam suite rebuilt
and run, then the pre-mutation copy restored. This qualifies the W1C invariants
only; it is not the full repository mutation gate.

```
M1 consumer-entry evaluator call replaced by an empty assessment -> FAIL 6 of 349
M2 post-acquisition evaluator call removed                      -> FAIL 6 of 349
M3 initial-evaluation evaluator call removed                    -> FAIL 5 of 349
M4 prerequisite completeness made unconditional instead of
  operation-specific                                            -> FAIL 1 of 349
M5 positive blockers ignored                                    -> FAIL 6 of 349
M6 policy-identity clause removed                               -> FAIL 1 of 349
M7 evaluator registration-binding clause removed                -> ok 349
```

`M7` is recorded as un-witnessed rather than passed: the registration binding is
enforced at the same boundary by `verifyCollected` as well as by the evaluator, so
removing only the evaluator's clause leaves the refusal standing. The discriminator
itself is witnessed; that clause is defensive duplication. Restored baseline after
the mutation set: `ok storage-ownership (349 checks, 826 ms)`, the worktree
`diff` against the pre-mutation copy clean and `git status` showing only the
intended files.

## Gates re-run

* `tools/build.sh` with the corrected definitions: `BUILD_EXIT=0`,
  `==> build complete`; then `ok unit-suites`, `ok contract-suites` and
  `ok integration-suites`; the storage CLI group alone reports
  `ok storage-integration (179 checks, 4872 ms)`.
* `nim check` in **production** mode (no seam define) for `storage/safety/guard.nim`,
  `storage/safety/devicehandle.nim`, `storage/ownership/collect.nim`,
  `storage/ownership/environment.nim`, `storage/ownership/reconcile.nim`,
  `storage/ownership/metadataprobe.nim`, `cli/ownership.nim` and
  `src/ironkeeper.nim`: all `check OK`.
* Production artefact scan (`strings build/ironkeeper`):
  `installSeamDescriptor=0`, `seamFixtures=0`, `installSeamObservations=0`,
  `probeInvocationCount=0`, `tamperCollectedOwnership=0`,
  `rebindCollectedIdentity=0`, `rootsHostScope=0`, `identityConfidence=0`,
  `IRONKEEPER_SYSFS_ROOT=0`.
## A gate that was red at HEAD: corrected, not weakened

The storage CLI integration suite was **red before this W1C edit existed**, and it
is recorded here because a predecessor evidence file (`w1b-selection-authority.md`)
claims it green against the committed build.

* Reproduced in a detached worktree at `HEAD` (`/tmp/irk-head`, every binary built
  from HEAD source, no W1C edit present). The suite aborts at its first ownership
  witness (`tests/integration/storage_cli_tests.nim:205`,
  `KeyError: subject`) because the command answers
  `invalid_invocation: the ownership collection of this invocation is not
  verifiable: the subject 8:16 is not a device this host names: the accepted
  discovery published no device numbered 8:16 at the roots of this pass`.
* Mechanism, read from source: the fixture-environment substitution exists only
  under `ironkeeperTestSeams` — `CollectionRequest.roots` and the
  `fixtureEnvironment` branch in `storage/ownership/collect.nim`, and
  `request.roots = options.ownershipRoots` in `cli/ownership.nim` — while
  `tools/build.sh` compiled `build/ironkeeper-testing` with `-d:ironkeeperTesting`
  only. That binary therefore has no substitution path: the pass read the real
  roots of whatever machine ran the gate, its own fresh discovery published no
  `8:16`, and `inventoryAuthority` withheld the subject
  (`collect.nim:718-722`) — a fail-closed refusal, exactly as designed.
* Executed control on the **same HEAD source** with the same fixture environment:
  rebuilding the application with `-d:ironkeeperTesting -d:ironkeeperTestSeams`
  gives `ok storage-integration (179 checks, 5308 ms)`, and a single invocation of
  that binary publishes `subject: 8:16` for the fixture subject.
* Correction: commit `f1ea0a7` adds `ironkeeperTestSeams` to the test-enabled
  application build in `tools/build.sh`, with the rationale recorded next to it.
  Nothing in a collector, a guard or a schema was relaxed. The production artefact
  still carries neither definition — the scan above includes `rootsHostScope`,
  `identityConfidence` and `IRONKEEPER_SYSFS_ROOT`, all zero — and the witnesses
  that police fixture scope (`storage_strict_host_authority` and the
  seam-isolation witness in the same suite) run against the corrected test-enabled
  binary and pass.

Consequence for the predecessor records: the W1A and W1B claims about the compiled-CLI
integration suite hold only for a test-enabled build that carries both definitions.
They are not withdrawn — the witnesses they cite run and pass — but their gate claim
was not reproducible from the committed build script, and that is now fixed.

## Limits of this witness set

* The consumer-entry and custody witnesses sit on a **fixture descriptor**: an
  ordinary temporary file whose kernel ABI answer is registered by the seam. What
  is real is the guard, the collection, the sealing, the verification, the
  evaluator and the handle lifecycle; the `ioctl`-derived facts are supplied by
  the seam because this host owns no block device. A witness over a real
  descriptor requires the native Linux qualification of W4 and is not claimed.
* The seam supplies only a kernel ABI answer and descriptor accounting. It cannot
  and does not supply an ownership report, a capability, a verdict or a geometry
  expectation, and the counters are read only by the test that owns the fixture.
* No production command reaches `acquireGuard`/`runGuarded` yet: `grep` over `src/`
  finds the guard consumer boundary reached only from `guard.nim` itself and from
  this suite. W1C closed the evaluator at the three boundaries; publishing a real
  production consumer through it is W1D's and W7's obligation, not claimed here.
* Mid-interval subject reconciliation inside a single pass (the state changing
  between the preliminary and the in-interval observation of the *same* pass) and
  the end-of-interval reconciliation of the pending authority remain W1D
  obligations.
* `M7` above: the evaluator's registration-binding clause has no unique witness.
* Native qualification (amd64/arm64 CI, kernel-produced `diskseq`, imported pools,
  libblkid) remains unexecuted. The operator-supplied SSH route named at the end of
  the task body contradicts the same body's prohibition on host access; no SSH
  session was opened, and native qualification is reported as blocked on that
  contradiction rather than as performed.


