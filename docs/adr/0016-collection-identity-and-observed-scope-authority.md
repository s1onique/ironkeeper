# ADR-0016 — Collection identity, observed scope and the mandatoriness of geometry

**Status:** accepted
**Date:** 2026-11-29
**Epic:** IRK-05
**ACT:** ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01-AMENDMENT-02

## Context

ADR-0015 established that execution authority comes from a verified
descriptor and an invocation-scoped guard, and that the guard revalidates
the ownership evidence after it has opened the device. Two mechanisms were
left as Booleans that a caller supplied:

* `identityAuthoritative`, `metadataProbed`, `deploymentSupported` and
  `maintenanceCoordinated` were assertions next to the evidence rather
  than properties read out of it;
* `revalidateOwnership` was a callback returning an `OwnershipReport`, and
  nothing about the report said which collection produced it.

Both are authority defects of a specific kind. A Boolean a caller sets is a
Boolean a caller can set under pressure, and a report with no provenance
can be satisfied by an old report: a revalidation that replays the
collection the guard already acted on looks, from the outside, exactly like
a revalidation that ran. A timestamp does not discriminate the two, because
two passes inside one second are indistinguishable and a caller can write
any timestamp it likes into a structure.

A separate defect sat underneath both. The geometry of the subject — the
capacity and the two sector sizes an operation intends to write within —
was optional. An operation that stated no capacity was not refused for
stating no capacity; it simply had less to verify.

## Decision

**1. A collection pass has an issued identity.** `ironkeeper/storage/
ownership/collection.nim` mints a `CollectionIdentity` when a pass starts:
an issue order local to the process, a process marker drawn from
`/dev/urandom` (or, when that is unavailable, an explicitly weaker process
label), and the interval the pass ran in. The identity is stamped onto the
report by `collectOwnership` and cannot be written by a caller. A bounded
registry of issued identities lets the process answer one question: *did
this process mint this identity?*

**2. A replay cannot serve as revalidation.** The guard accepts the
refreshed evidence only when its identity was issued by this process, names
the selected subject and registration, and is **after** the identity of the
pass the guard started from — later in issue order *and* not starting
before the earlier pass finished. A pass nobody issued, a pass of another
process, a pass of an earlier moment, and a pass whose interval was
rewritten after the fact all refuse.

**3. Authority is read out of the collection, not asserted beside it.** The
guard reads the identity confidence and the residual-metadata provider
outcome from the report. `poNotReported` is a distinct state of the closed
provider manifest: an obligation nobody answered is never an obligation
that was answered correctly, and a required provider that reported twice
with contradicting outcomes is a contradiction that resolves nothing.

**4. Deployment and maintenance scope are observed, and they fail closed.**
`ironkeeper/storage/safety/scope.nim` reads the deployment from the release
markers of the host and the maintenance window from a scope document that
enters through the strict reader and names its subjects as canonical device
numbers. An absent marker, an absent document, a malformed document,
another schema version, an expired window, a subject the window does not
name, and a window that declares an unimplemented obligation all leave the
guard unavailable. The guard never fills the absence of a maintenance
boundary with a permissive default.

**5. The geometry of the subject is mandatory.** An operation that cannot
state the capacity or either sector size of its subject is refused before
any descriptor is opened; an unobserved quantity is refused even when the
expectation is stated; and the widths the kernel answered with are part of
the observation, so an answer that arrived in a narrower slot than the ABI
writes is not a value at all.

**6. The capability is single use and deterministically revoked.** The
capability carries the geometry and the collection identity it was granted
from, so the consumer cannot substitute another subject or another
geometry. Entering the consumer boundary re-verifies the descriptor, is
bound to the granted operation and subject, and closes the descriptor when
the invocation terminates — including when the consumer raised.

## Consequences

* The intrusive eligibility of this build remains **indeterminate** for a
  real host, because the ZFS, residual-LVM, residual-MD, raw-consumer and
  qualified residual-signature providers are absent. That is the correct
  verdict, not a regression: the manifest names those obligations as
  `not_reported` instead of letting a consumer discover them as absent.
* A maintenance window must be issued as a document before an intrusive
  operation can be authorised. That is a deployment obligation on the
  operator, and it is deliberate.
* A replay test is now expressible: the guard can be shown to refuse an
  old report, which is the only way to witness that revalidation means
  something.

## Witnesses and non-vacuity

The repository-owned non-vacuity gate reverses each of these checks and
shows that the corresponding witness fails: the width of a native answer,
the mandatoriness of the geometry, the fail-closed absent scope document,
the replay refusal and the issued-identity requirement. The native kernel
witnesses compare the observations of a real block device with the
kernel's own statements of it — the sysfs `dev` attribute, `uevent`
`DISKSEQ` and the queue block-size attributes — recorded by CI before the
witness runs, and the mandatory mode of that witness fails closed when the
fixture of the invocation is absent.
