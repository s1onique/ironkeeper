# ADR-0015 — Ownership evidence, operation eligibility and execution authority

**Status:** accepted
**Date:** 2026-11-29
**Epic:** IRK-05
**ACT:** ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01

## Context

Milestone M1 qualified the *observation* layer: Ironkeeper can say which
device it selected, what the device reports about itself, and how complete
that collection was. M1 deliberately stopped short of any statement about
whether a device may be operated on.

The next milestones — the durable job engine (IRK-06), the native surface
scanner (IRK-07) and the SMART self-test controller — all need an answer
to one question: *may this operation run on this device right now?*

Answering it from the observation layer alone would be wrong in a specific
and dangerous way. A device can be simultaneously:

* healthy (its SMART self-test passed),
* correctly identified (it carries an authoritative WWN),
* an active member of a ZFS pool or an LVM volume group,
* and ineligible for a surface qualification.

The first three facts say nothing about the fourth.

## Decision

Ironkeeper separates nine concepts and never collapses them:

1. **Device identity** — which device this is.
2. **Observed ownership and usage** — what the kernel says about the use
   of the device.
3. **Residual storage metadata** — what the device still carries from a
   previous owner.
4. **Evidence completeness** — whether the required coverage was obtained.
5. **Operation intent** — what the operator asked for.
6. **Operation eligibility** — the decision the policy derives from 1–5.
7. **Live execution authority** — the verified descriptor and the
   invocation-scoped guard.
8. **Device health** — what the device reports about itself.
9. **Future qualification or admission into service** — not assigned here.

The core invariant is:

> No intrusive storage operation may execute unless the selected identity,
> the current ownership evidence, the operation-specific policy and the
> live device handle jointly authorize that operation.

Three consequences follow.

### Ownership evidence is scoped absence, never absence

Every ownership observation carries a scope and a status. The status
vocabulary distinguishes `present`, `absent_within_scope`, `unavailable`,
`unsupported`, `invalid` and `conflicting`. An entry that is missing from
one mount namespace is `absent_within_scope`; a namespace that could not
be read is `unavailable`. Neither is a proof that the disk is unused.

### Eligibility has three outcomes, and two of them stop the operation

The decision vocabulary is `eligible`, `denied` and `indeterminate`.
`denied` means positive evidence established a violation. `indeterminate`
means the evidence was insufficient. **Both** prevent a future intrusive
execution. Only `eligible` permits the guard to be acquired, and it never
means "permanently safe", "universally unowned" or "admitted into service".

### A preflight report is not an execution capability

The preflight is an *advisory* boundary. It collects evidence, evaluates
the policy and publishes a document. It does not reserve the disk, it does
not acquire a descriptor, and the document it produces says so explicitly
(`execution_authority: not_granted`). A successful preflight from an
earlier invocation can never authorize a later operation, because the
ownership of a device can change between the two moments.

The *guard* is the second boundary. It owns a verified read-only
descriptor, and it revalidates the ownership after the acquisition. A
guard that was granted and whose ownership changed afterwards is revoked.

## Consequences

* The initial policy is deliberately conservative: an active filesystem,
  swap area, LVM/MD/ZFS membership or any residual ownership metadata
  blocks an intrusive operation. This is a statement about Ironkeeper's
  admission model, not about the universal safety of a SMART self-test on
  a mounted disk.
* The subsystem fails closed. A missing backend, an unreadable namespace,
  an unresolved relationship, a cyclic graph or a missing node produce
  incomplete coverage, and incomplete coverage never yields `eligible`.
* Major/minor equality is never sufficient to bind a descriptor. The
  disk sequence number of the registration is required, and its absence
  keeps the intrusive policy indeterminate.
* Exclusive acquisition is not a universal lock and does not replace
  maintenance coordination. It is treated as one piece of evidence among
  the others, and `EBUSY` is positive conflicting-claim evidence while
  other errors are classified by their actual meaning.
* Long-running operations that outlive the invoking process need durable
  custody and execution fencing. That contract belongs to IRK-06, and this
  milestone does not claim it.

## Rejected alternatives

* **A single "safe"/"unsafe" Boolean.** It collapses identity, ownership,
  coverage and health, and it cannot distinguish "not owned" from "not
  observed".
* **Pathname-based re-checking at execution time.** A pathname can be
  substituted between the check and the use; a descriptor cannot.
* **Trusting the exit status of a metadata tool.** A tool that fails has
  not established the absence of ownership.
* **An escape hatch (`--force`, `--ignore-ownership`).** The policy exists
  precisely to prevent an operation from beginning because Ironkeeper
  failed to discover a conflicting owner.
