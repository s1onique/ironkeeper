# W1B — selection authority is an expectation, not an observation

Item: `w1b` — expected identity/registration constraint vs observed identity;
fresh reconciliation before any active backend; A→B `major:minor` substitution
refused with the metadata probe never running.

Subject: the worktree at `826a5e6` plus commit `a3a64c1`
(`ownership: reconcile the authorized selection before any active backend`), on
branch `act/ironkeeper-device-ownership-safety-01`. Every number below is output
produced on this macOS development host in this continuation.

## What the boundary now is

`CollectionRequest` carries **expectations** and no observed values:

* `expectedRegistration` — the registration generation the operator's authorized
  selection was made against;
* `expectedIdentityKind` / `expectedIdentityValue` — the persistent identifier
  (wire name from the accepted `identifierKindName` vocabulary plus its canonical
  value) that selection was authorized against.

An empty expectation means *no expectation was expressed*; it is never an
expectation of nothing, and it is never filled in from an observation.

What the pass **observed** lives in `SubjectAuthority`: the kernel name, the
`diskseq` registration, the confidence the accepted reconciliation classified, and
now `identifiers: seq[Identifier]` — the identifiers that reconciliation
resolved. A production pass fills that from `identity.reconcile`'s output over its
own inventory; the seam-only `fixtureIdentifiers` publishes what a fixture host
states, marked `source: "<test seam>"`.

`selectionConflict(request, authority, observedFrom)` reconciles the two and is
called at **both** observation points of a pass:

* at the preliminary resolution of the subject, **before** `beginCollection`, so
  before any active backend of the pass exists;
* at the re-observation **inside** the interval, before `observePass` runs, so
  before the metadata probe, the ZFS backend and any descriptor acquisition.

The identity clause fails closed in both directions: a subject for which the pass
observed *no* persistent identifier is refused when the authorization named one
("could not be confirmed"), and a subject whose resolved identifier differs is
refused with both sides named in the reason.

The production CLI (`src/ironkeeper/cli/ownership.nim`) derives those expectations
from the record the selection was made against (`device.diskSequence`, plus the
first logical-unit non-serial identifier), so the collector holds the operator's
authorized selection and reconciles it against its own fresh observation. The CLI
contributes no observed value.

## The probe-invocation counter

`metadataprobe.nim` gained a witness instrument that exists **only** under
`-d:ironkeeperTestSeams`:

```nim
when defined(ironkeeperTestSeams):
  var probeInvocations = 0
  proc probeInvocationCount*(): int
  proc clearProbeInvocationCount*()
```

It is incremented at the single point in `runMetadataProbe` past both
authorization gates (`requested` **and** `wakeAuthorized`) and before any
descriptor is opened. It carries no authority, is never published with evidence,
and does not exist in a production binary. Counting the *entry* into the
authorised probe is deliberately stronger than counting reads: zero means the
pass never reached the backend that opens the medium.

Descriptor-bound verification before the first byte is unchanged: read-only
`O_RDONLY|O_CLOEXEC|O_NOFOLLOW` open, then `verifyHandle` against the
pass-resolved device number, registration and mandatory geometry, refusing before
any `pread` when verification fails.

## Executed witnesses

Seam unit suite (`tests/unit/storage_ownership_tests.nim` →
`build/storage_ownership_seam`):

```
nim c --mm:orc --hints:off --warnings:off -d:ironkeeperTestSeams \
  --path:src --path:/tmp/ci-jschema/src --nimcache:build/nimcache_seam \
  -o:build/storage_ownership_seam tests/unit/storage_ownership_tests.nim
./build/storage_ownership_seam
ok   storage-ownership (319 checks, 1620 ms)
```

The same suite reported 308 checks before the W1B block was added. The block
asserts:

* the mandatory A→B counterexample — the fixture host publishes registration `77`
  and identifier `scsi_wwn 5000c50000d0bbee` for `8:16`, consistently at both
  observation points, while the request carries the expectations of the selection
  the operator authorized (`42`, `5000c50000d0a2b1`) with the probe requested
  **and** woken: the pass is refused, the refusal names the observed registration
  and says the device at that number is not the authorized one, no collection is
  minted (`identityOf(...).ordinal <= 0`), no digest is published, no report is
  published, and `metadataprobe.probeInvocationCount() == 0`;
* the stronger form, where the inheriting device also inherited the registration
  generation so only the persistent identifier separates the two: refused, both
  identifiers named in the reason, `probeInvocationCount() == 0`;
* the positive control, where the expectation describes the device the host
  publishes: the pass finalises (`verifyCollected(...) == ""`) and
  `probeInvocationCount() == 1`, so the zeros above are not vacuous;
* a subject whose persistent identity was not observed: refused with "could not be
  confirmed", `probeInvocationCount() == 0`.

## Non-vacuity of the new invariant

Both expectation clauses in `selectionConflict` were temporarily disabled
(`if false and …`) in the worktree — never committed — and the suite was rebuilt
and run:

```
FAIL storage-ownership (12 of 319 checks failed)
```

The implementation was then restored from the pre-mutation copy and re-verified:
mutation markers in `collect.nim` = `0`, and the suite reported
`ok storage-ownership (319 checks, 1620 ms)` again. The witness therefore fails
without the fix and passes with it.

## Gates re-run after the W1B edits

* `nim check` with and without `-d:ironkeeperTestSeams` for
  `cli/ownership.nim`, `storage/safety/guard.nim`, `src/ironkeeper.nim`,
  `storage/ownership/collect.nim` and `storage/ownership/metadataprobe.nim`:
  all `ok` in both builds.
* Storage CLI integration suite rebuilt against this tree
  (`--path:tests/unit` so `testkit` resolves →
  `build/integration_storage_cli_w1b`):
  `ok storage-integration (179 checks, 4507 ms)`.
* Seam-leakage scan of the production artifact (`nim c` without the seam define →
  `build/ironkeeper_prod`): `probeInvocationCount` = 0,
  `clearProbeInvocationCount` = 0, `fixturePassiveOwnership` = 0,
  `ironkeeperTestSeams` = 0. One occurrence of the phrase "test seam" is present
  and it is the contract-registry description of the build-variant property
  (`contracts/schemaregistry.nim`: "A production build has no test seams; a
  test-enabled build honours the controlled fixture seams.") — schema
  documentation, not an input a caller can use. No authority-bearing seam
  identifier survives into the production binary.

## Limits of this witness set

* The A→B substitution is witnessed with the **fixture host** publishing the
  substituted device. Producing a real device appearing at a device number
  between two observations needs a Linux host; no host operation, VM, QEMU or SSH
  session was used to force one, and none of that evidence is claimed here.
* The in-interval expectation re-check is compiled, type-checked and reachable,
  but no witness makes the published state change *between* the preliminary and
  the in-interval observation, because the seam publishes one state per request.
  A mid-interval substitution witness belongs to W1D, whose obligation is the
  end-of-interval subject reconciliation; it needs a seam facility for a changing
  published state.
* No CLI-process-level substitution witness was built: the CLI now carries the
  expectations, and the refusal is witnessed at the collector boundary, which is
  where the active backend lives. A refusal observed only after a read would not
  have satisfied the mandate, and no such refusal is claimed.
* Native Linux qualification of the collector (kernel-produced `diskseq`, real
  udev identity data) remains unexecuted.
