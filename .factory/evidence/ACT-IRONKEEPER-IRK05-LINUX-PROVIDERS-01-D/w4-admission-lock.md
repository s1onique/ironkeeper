# W4 — The admission reservation and the unresolved-worker custody

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 — CONTINUATION D.

## Why a reservation is needed at all

The kernel's exclusive claim on a descriptor is the **only** exclusion this
build establishes on the *device*: while the descriptor is held, another
consumer cannot open the same device.

It is **not** a lock between Ironkeeper invocations. Two invocations of this
programme on the same host each take their own exclusive claim, and the
second is refused by the kernel only if the first still holds its
descriptor. Two invocations would each satisfy every device-level check and
still run an intrusive operation against each other.

So the reservation is the coordination between **this programme's own
invocations** — and the two mechanisms are kept apart, because equating
advisory locking or `O_EXCL` with universal exclusion of external consumers
is exactly the conflation the ACT forbids.

## The reservation

A new module, `src/ironkeeper/storage/safety/admissionlock.nim`, owns it.

### It binds the actual selected storage identity

The reservation binds the **canonical device number** of the subject, the
**whole disk** it belongs to, and the **registration** the pass observed.
An identity whose device number is not canonical is refused before anything
is created.

The lock file's name is derived from the **whole-disk identity only**:

```
device-8-16.lock
```

so a partition, its parent disk and its sibling partitions all resolve to
the **same** reservation. A device therefore cannot obtain a second
reservation merely because its pathname changed or because it is reached
through its partition.

The registration is deliberately **not** part of the name. A partition
carries its own registration and a disk carries another, so a name carrying
the registration would give the partition and the disk *different*
reservations — which is precisely the conflict the reservation has to
refuse. The registration is still **reconciled**: it is written into the
file, so an operator can read which subject is reserved.

### The trusted storage

The lock lives in a directory the operator owns. It is opened with
`O_DIRECTORY` and `O_NOFOLLOW` and then **verified** with `fstat`. Every
operation on the lock file is performed **relative to that handle** —
`openat`, `flock`, `unlinkat`. No operation ever names a lock file by a
pathname, so no pathname can be substituted between the check and the use.

The locking primitive is the platform's own advisory lock, read back from
its headers (`LOCK_EX`, `LOCK_NB`, `LOCK_UN`) — an established **local**
primitive. No distributed locking was introduced.

### Fail-closed contention

The reservation is taken with `LOCK_EX | LOCK_NB`. A reservation already
held is a **refusal**, never a wait and never a takeover:

```
another invocation already holds the admission reservation of 8:16
```

### Deterministic release

`releaseAdmissionLock` unlocks, unlinks the file **relative to the trusted
directory handle**, and closes both descriptors. Only the holder releases,
only its own file, and it never removes the lock directory: there is **no
global cleanup of other invocations' locks**.

### The guard takes it

`src/ironkeeper/storage/safety/guard.nim` takes the reservation as step
10a, immediately after the kernel's exclusive acquisition. On failure it
closes the handle it had acquired and refuses the operation — `dDenied` on
a conflict, `dIndeterminate` otherwise. The reservation travels in the
capability and is released with it.

`heldReservation(guard)` answers whether the reservation is still held, so
a conflicting operation is refused while the medium is still being read.

### The supported operational maintenance model is stated

`supportsOperationalMaintenance()` states the model exactly:

* the **kernel's exclusive claim** excludes the *device's other users*;
* the **admission reservation** coordinates *this programme's own
  invocations*;
* neither is a universal exclusion, and the **operator's** exclusion of
  other consumers is outside this build entirely;
* an operation whose safety depends on excluding a consumer this build
  cannot reach remains **unavailable**.

## The unresolved libblkid worker

The five-second wait is a **caller-wait bound**, not a hard I/O deadline:
the worker is still inside the library when it expires.

| Requirement | How it is met |
| --- | --- |
| The descriptor is preserved | `probeDescriptor` does not close it on the unresolved path; custody passes to the boundary |
| The admission reservation is preserved | the finding states that the worker is still reading the medium, so the reservation is kept and a conflicting operation is refused until the worker finishes |
| A conflicting subsequent operation is refused | the reservation is what refuses it |
| One accountable custodian | `unresolvedCustodian()` — this process owns every job and every descriptor, and it is the only party that may release them |
| Unresolved acquisitions are bounded | `BlkidMaxUnresolvedProbes = 8`; `probeDescriptor` **refuses** the acquisition that would exceed it |
| Eventual completion is observed | `releaseUnresolvedCustody()` asks which jobs are done and releases those; the ones still running keep their resources |
| A worker performing I/O is not reported as cancelled | the worker is only **observed**, never cancelled or interrupted |
| The descriptor is not closed underneath it | `reclaimUnresolvedProbe` closes it only **after** the worker is known to be done |

The completion observation is the worker's own semaphore: a non-blocking try
answers whether the worker has left the library, and the semaphore is
re-posted so the job stays readable for the caller that releases it.

Durable recovery **across a process restart** remains IRK-06.

## The witnesses

An **invocation-owned** trusted root: a directory the suite creates.

| # | Case | Established |
| --- | --- | --- |
| 1 | a reservation is obtained | it binds the identity it was taken for |
| 2 | a second independent invocation contends for the same subject | refused, reported as a conflict, naming the subject |
| 3 | an **alias** of the subject | cannot obtain a second reservation |
| 4 | a **parent and partition** operation | conflict refused |
| 5 | a **sibling** partition | conflict refused |
| 6 | an **unrelated subject** | proceeds independently |
| 7 | **normal completion** | releases the reservation; the subject is admissible again |
| 8 | a **refused** acquisition | holds no reservation |
| 9 | a reservation without a device number | refused, and says why |
| 10 | releasing one reservation | leaves the **other** one held — no global cleanup |

## Four real defects, found by failing witnesses

1. **`ensureLockDirectory` ignored its root argument** and always opened
   `/`, so the reservation was created in the real system root instead of the
   invocation-owned trusted root. Fixed: the trusted root is opened by its own
   path.

2. **The lock file name carried the registration**, so a partition resolved
   to a *different* lock file from its whole disk — defeating the
   parent/partition conflict the reservation exists to refuse. Fixed: the
   name is derived from the whole-disk identity only.

3. **A regression this work introduced**: the rewrite of `revoke()` dropped
   the line that appends the refusal reason to `guard.reasons`. Two
   pre-existing ownership witnesses failed. The line was **restored** — the
   production behaviour was not weakened and the pre-existing witnesses were
   not changed to accommodate the regression.

4. The release procedure could not take a `var` parameter through a
   `let`-bound reference, so `releaseAdmissionLock` takes the lock by value.

## The result

```
ok   storage-devicehandle (47 checks, 5 ms)
ok   storage-ownership (454 checks, 1099 ms)
ok   unit-suites
exit 0
```

## What is not claimed

* The **native** half of the lock qualification — two independent
  invocations contending on a real host, the `flock` behaviour on the target
  platform — is not established here. It belongs to the authorised native
  CI environment.
* The reservation does not exclude a consumer that never opens the device and
  never looks at the lock file. That exclusion is the operator's, through
  the maintenance scope document, and it is outside this build.
