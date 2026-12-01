# W1D — the interval closes with a reconciliation, and a failed pass retires its authority

Item: `w1d` — the subject is reconciled at the end of the observation interval
before authority is sealed, an unsuccessful pass leaves no reusable pending
authority, and an opened descriptor has one owner and guaranteed cleanup.

Subject: the worktree at `cb4e0a0` plus commit `c1963b6` (`ownership: reconcile
the subject at the end of the pass interval`), branch
`act/ironkeeper-device-ownership-safety-01`, worktree clean at write time. Every
number and quotation below is output produced on this macOS development host in
this continuation. No SSH session, host operation, VM or QEMU instance was used.

## The interval now closes with a reconciliation

`src/ironkeeper/storage/ownership/collect.nim` already reconciled its subject
twice: once before the pass begins (which pass to run) and once inside the
interval (which device the pass is about). Both can agree and still be stale by
the time the last provider answered: a device removed and re-created during the
pass carries a new `diskseq` generation, and evidence gathered across that event
describes no single device. `collectSubjectOwnership` therefore re-observes the
subject at the instant the interval closes, after `observePass` and **before**
`sealOwnership`:

```nim
  let closing = authorityAtIntervalEnd(request, discoverInventory(roots))
  if not closing.observed:
    return CollectedOwnership(report: report, finalised: false, failure: ...)
  if closing.registration != authority.registration:
    return CollectedOwnership(report: report, finalised: false, failure: ...)
  sealOwnership(report, started)
```

`authorityAtIntervalEnd` is the same observation path the pass uses elsewhere:
production performs a fresh `discoverInventory` (the accepted discovery and
identity reconciliation) and takes what that publishes for the subject; nothing
about the subject at the end of the interval is an assertion of a caller. A
test-enabled fixture states the registration its imitation of a host publishes at
that instant, through a new `lateRegistration` field compiled only behind
`ironkeeperTestSeams` — the one substitution every earlier check is blind to. It
publishes state, never authority: the reconciliation, the refusal and the
retirement below are production code.

Two properties follow from the shape of the refusal. The evidence is returned
**unsealed**, so a guard or a verifier refuses it (`verifyCollected` says so),
and the refusal still carries the pass's report: what the providers positively
established about a device that really existed is preserved when a later
acquisition fails, instead of being discarded with the authority.

## A failed pass leaves no reusable pending authority

A begun pass owns a pending identity in `storage/ownership/collection.nim`. The
three refusal paths that run after `beginCollection` returned without retiring
it, and an exception inside a provider would have done the same. A pending
identity is not inert: `finalizeCollection` matches a pending record by
ordinal, marker, subject and registration, so an identity that outlives its pass
is an authority that a later finalisation could match — content bound to an
interval that never contained it.

`collection.nim` gained a total retirement operation that mints nothing:

```nim
proc abandonCollection*(started: CollectionIdentity): bool
```

and `collectSubjectOwnership` guarantees it on every exit:

```nim
  defer:
    if isPending(started):
      discard abandonCollection(started)
```

so the mid-interval registration-change refusal, the interval-conflict refusal,
the new end-of-interval refusal, a seal that fails to finalise and an exception
unwinding through a provider all leave the same state: no sealed authority and no
pending one. A witness-only read of the registry,
`pendingPasses*(): int`, exists behind `ironkeeperTestSeams` because that state
is otherwise invisible from outside the module; it reads a counter and changes no
behaviour.
## Witnesses

Seam unit suite (`tests/unit/storage_ownership_tests.nim`, built with
`-d:ironkeeperTestSeams` as `build/w1d_seam_tests`, and again through
`tools/build.sh` into `build/unit_tests`):

```
ok   storage-ownership (356 checks, 1030 ms)
```

The W1C record had 349; the 7 new checks drive the production collector:

* a fixture pass whose subject re-registers at the end of its interval
  (`lateRegistration = "77"` while the pass observes `42`) seals nothing —
  `verifyCollected` returns a refusal rather than `""`;
* the refusal places the change at the end of the interval
  (`"at the end of the interval of the pass"`) and names both generations it
  observed (`"from 42 to 77"`);
* the refusal preserves what the pass completed: `reportOf(drifted).providers`
  is non-empty, so a failed acquisition does not erase positively established
  findings;
* `pendingPasses()` is unchanged after that refused pass, and unchanged after a
  sealed pass — the positive control is the same fixture publishing one
  registration throughout its interval, which seals normally, so the refusal
  above measures the substitution and not a collector that never seals.

## Targeted non-vacuity (selected-phase qualification)

Each mutation was applied to the worktree, the seam suite rebuilt and run, then
the pre-mutation copy restored. This qualifies the W1D invariants only; it is not
the repository's full mutation inventory.

```
M-A end-of-interval reconciliation block removed        -> FAIL 3 of 356
M-B retirement guard replaced by `if false`             -> FAIL 2 of 356
M-C abandonCollection no longer deletes the record      -> FAIL 2 of 356
```

`M-B` and `M-C` fail on the pending-registry witnesses (`a sealed pass leaves
nothing pending: expected 0 but got 1`), which is what a leak looks like from the
outside: the leaked identity of the refused pass is still standing when the next
pass is measured. Restored baseline after the mutation set:
`ok storage-ownership (356 checks, 1405 ms)` with the copied source byte-identical
to the pre-mutation file (`diff -q` clean).

## Gates re-run on the committed subject

* `HOME=/tmp IRK_DEPS_PATH=/tmp/ci-jschema/src tools/build.sh`:
  `GATE_BUILD_EXIT=0`, `==> build complete`.
* `HOME=/tmp ./build/unit_tests` → `ok unit-suites`;
  `./build/contract_tests` → `ok contract-suites`;
  `./build/integration_tests` → `ok integration-suites`.
* Production-artefact scan (`strings build/ironkeeper`), every count zero:
  `pendingPasses=0`, `lateRegistration=0`, `installSeamDescriptor=0`,
  `seamAnswerFor=0`, `tamperCollectedOwnership=0`, `identityConfidence=0`,
  `IRONKEEPER_SYSFS_ROOT=0`. The new seam surfaces are therefore absent from the
  production binary, as are the older ones.
* `nim check` of `storage/ownership/collect.nim` in **production** mode and in
  seam mode: no errors. `nim check` of `src/ironkeeper.nim` in production mode:
  zero `Error:` lines.

## Descriptor custody

The third clause of this item was witnessed while closing W1C and reuses the
existing handle facilities rather than a new mechanism: the seam descriptor
counters in `storage/safety/devicehandle.nim` report
`seamDescriptorCloses == seamDescriptorOpens` and `seamDescriptorLive == 0` after
normal completion, after a refusal at consumer entry, after a refusal for a
prerequisite that became unavailable, and after a consumer that raised; a granted
guard opens exactly one more descriptor and the consumer runs exactly once. The
custody is structural — one `DeviceHandle` per capability, released by
`revokeCapability` in the `finally` of `runGuarded` and by the handle's
destructor — so the exception path needs no additional owner. Those witnesses are
recorded in `.factory/evidence/irk05-c/w1c-eligibility-boundary.md`.

## Limits and open findings

* The end-of-interval reconciliation is witnessed through the fixture's published
  state, because this host owns no block device and the fixture cannot produce a
  kernel `diskseq` transition. The production branch of `authorityAtIntervalEnd`
  (a fresh discovery and the accepted identity reconciliation) is compiled,
  type-checked and executed on every pass — every non-fixture witness in this
  suite runs through it — but no witness drives a real registration change
  through it. That belongs to native qualification (W4), which remains blocked on
  the operator-scope contradiction in the task body: no SSH session was opened.
* The **in-interval** registration-change refusal (`"changed between the
  resolution of the subject and its re-observation inside the interval of the
  pass"`) still has no witness that changes published state between those two
  observations of one pass: the seam publishes one state per request, and
  `lateRegistration` deliberately models only the end-of-interval instant. The
  end-of-interval reconciliation now covers that substitution class one instant
  later, which is the instant immediately before sealing — the one that matters
  for authority — and the earlier check remains as defence in depth.
* No production command reaches `acquireGuard`/`runGuarded` yet, so the custody
  witnesses exercise the production guard procedure rather than a production
  command. Wiring the intrusive production path through the guard is a W7
  obligation and is not claimed here.
* Exception-path retirement is guaranteed structurally by the `defer` and was not
  driven by a raising provider; the two mutations above show the retirement is
  load-bearing, not that an exception was observed unwinding.
* Full repository mutation inventory not run. This is selected-phase
  qualification.

