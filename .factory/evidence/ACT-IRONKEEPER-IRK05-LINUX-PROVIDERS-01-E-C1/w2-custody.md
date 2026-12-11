# W2 — one owner for the unresolved worker's resources

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E-C1.

## The defect at `802e546`

`closeCapability` recorded `custodyRetained = true` when the capability's
descriptor was still being read by an unresolved libblkid worker, and then
returned. The descriptor and the admission reservation stayed owned by a
capability that had just been revoked. Nothing observed the worker's
completion and nothing released either resource: the reservation could never be
taken again and the descriptor was never closed. The boolean *described*
custody; it did not *hold* it.

## What replaced it

New module `src/ironkeeper/storage/safety/custody.nim` is the single owner.

* `retainCustody(handle, reservation, identity, jobToken)` moves the handle,
  the reservation, the device identity and the worker token into a
  `CustodyRecord`. It refuses a record with no worker token or no open
  descriptor.
* `closeCapability` now performs the **transfer**: it names the worker through
  `blkid.custodyTokenFor(fd)`, detaches the descriptor from the adapter's
  bookkeeping with `blkid.detachUnresolvedWorker(token)` (which closes
  nothing), hands both resources to `retainCustody`, and then **clears**
  `capability.handle` and `capability.reservation`. One owner before, one owner
  after, never two. If the transfer cannot be completed nothing is released -
  closing a descriptor under a live worker is the defect the path exists to
  prevent.
* `reclaimCustody(token)` observes `blkid.unresolvedWorkerFinished(token)` and
  releases descriptor *and* reservation together, exactly once, only after that
  observation; a second reclamation is refused. `reclaimCompletedCustody()`
  sweeps completed workers and is invoked by `runGuarded` after revocation.
* `isOpen(nil)` is now `false`, so a transferred handle answers truthfully
  instead of raising.

The libblkid boundary gained three observation/transfer primitives and no
policy: `custodyTokenFor(fd)`, `unresolvedWorkerFinished(token)` and
`detachUnresolvedWorker(token)`, in both the linked and the unlinked build.

## The eight-step witness (real guard boundary)

`tests/unit/storage_ownership_tests.nim`. The descriptor is the fixture's
ordinary open file (counted by the descriptor seam), the reservation is a real
advisory lock, and no duplicated stdin descriptor is used.

| Step | Witness | Observed |
| --- | --- | --- |
| 1 | reservation acquired | `the reservation of the guarded operation is held` |
| 2 | guarded operation entered | `the guarded operation with an unresolved acquisition is entered` |
| 3 | unresolved acquisition produced | the consumer registers the worker against the capability's own `handle.fd` |
| 4 | capability revoked | `the capability gave up its reservation on revocation`; `the unresolved worker's resources are held in custody`; `the custody names the subject whose medium is still being read` |
| 5 | conflicting reservation refused | `a conflicting reservation is refused while custody is held` (`conflicting` = true) |
| 6 | worker completion observed | `reclamation before completion is refused`; the custody count stays 1; then the seam reports completion |
| 7 | all resources reclaimed exactly once | `the completed worker's resources are reclaimed`; `a second reclamation of the same worker is refused`; custody empty; `no descriptor of the fixture is left open`; closes == opens |
| 8 | subsequent nonconflicting operation admitted | `a subsequent reservation of the same subject is admitted` |

## Results

```
ok   storage-ownership (481 checks, 1138 ms)     # was 462 checks at 802e546
ok   storage-devicehandle (78 checks)
ok   unit-suites
```

## Non-vacuity (targeted)

In a disposable copy, only the completion gate in `reclaimCustody` was
reversed (`if false and not unfinished`):

```
FAIL storage-ownership (3 of 481 checks failed)
  - T: expected reclamation before completion is refused
  - T: the refused reclamation kept the custody: expected 1 but got 0
FAIL unit-suites (1 suite(s) failed)
```

The witness is a real discriminator of the completion-before-release rule.

## Qualification restrictions

* macOS arm64 workstation only. A worker that is genuinely inside the library
  is exercised through the boundary's seam; native worker qualification remains
  pending.
* `zfs_member` and other residual formats remain unqualified (W3).
