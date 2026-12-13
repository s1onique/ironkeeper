# ADR-0018 — Media qualification as a separate, explicitly selected policy

**Status:** accepted — approved by the operator and activated on 2026-12-13
**Date:** 2026-12-12, amended 2026-12-13 (device-scoped isolation and the
managed-host trust model), approved for activation 2026-12-13
**Epic:** IRK-05
**ACT:** ACT-IRONKEEPER-M2-LITE-ADMISSION-SATISFIABILITY-01, amended by
ACT-IRONKEEPER-M2-LITE-MEDIA-SURFACE-INTEGRATION-01

## Context

Ironkeeper's storage-operation policy (`irk-ownership-policy-1`, ADR-0015)
answers one question: *may this operation run on this device right now?*
Its intents are the SMART self-tests and the whole-surface read, and its
answer is deliberately conservative - an operation whose prerequisites are
not fully covered is **indeterminate**, and an indeterminate decision
prevents execution exactly as a denial does.

A native laboratory campaign needs a different question: *may this
non-destructive observation of this medium be performed, and what does the
medium carry?* The two are not the same question, and answering the second
with the first is what made the laboratory path unsatisfiable.

The reasons are concrete and were observed on the laboratory host
`root@192.168.50.201`:

* The intrusive prerequisite set includes the **raw-consumer** provider.
  The raw-consumer provider is a point-in-time enumeration of procfs: it
  reports what it saw and how completely it saw it, and it **cannot**
  establish a universal absence of consumers - a process that opens the
  device a microsecond after the enumeration is not in the inventory. So
  the intrusive prerequisite set demanded a completeness that the
  provider's own semantics cannot deliver.
* The residual-metadata obligation is answered by an **active** probe over
  an **already opened** descriptor. Requiring that obligation at the
  initial evaluation - before any descriptor is acquired - required
  evidence that only a later stage could produce, so the path was
  unsatisfiable before it began.
* The applicable exclusion mechanisms are narrower than the requirement
  suggests, and their real guarantees have to be stated rather than
  assumed. The kernel's exclusive claim on the descriptor excludes the
  device's other users **while the descriptor is held**; it does not
  exclude a consumer that never opens the device, and it is not a
  universal lock. The admission reservation coordinates **this
  programme's own invocations** and nothing else. A successful `O_EXCL`
  is **not** a universal absence: an advisory lock that no other
  participant observes excludes nothing.

A media qualification is not a storage admission. It does not admit a
device to service, does not claim that a device is unowned, and does not
approve a device for pool creation.

## Decision

Ironkeeper adds a **separate policy** for media qualification and keeps
the storage-operation policy **unchanged**.

### 1. The policy is explicitly selected and separately versioned

The operation selects the policy, and the selection is the operation
itself. `opMediaQualification` is governed by
`irk-media-qualification-policy-1`; every other intent keeps
`irk-ownership-policy-1`.

* There is **no generic force flag**. No flag, option or environment
  variable can name one policy while being judged against the other, and
  none can waive an obligation of either.
* `policyVersionOf(op)` derives the governing version **from the
  operation**. The guard enforces the derived version at every boundary,
  so an intent that names the wrong policy is refused at the first
  boundary and never reaches an acquisition.
* A media document therefore names the media policy, and a preflight
  document names the storage-operation policy. Neither can be read
  against the other.

### 2. The media policy requires, at minimum

| Requirement | Rule |
|---|---|
| Stable physical identity | The authoritative persistent identity (WWN or serial) must be observed and must agree with the operator's authorized selection. |
| Operator maintenance authority | A valid maintenance window over **this** device, **this** registration and **this** operation, read from the host at the moment of the decision. |
| Verified read-only descriptor | The descriptor must be verified against the device number, the registration and the geometry, through the same guard. |
| Appropriate reservation | The whole-disk admission reservation must be held and bound to the observed registration. |
| No known active conflict | Any **positive** blocker - an active swap area, an active ZFS membership, an active filesystem or device-mapper relationship, an observed raw consumer - refuses the qualification. |
| Operational isolation for unresolved concurrent access | Where a consumer could not be excluded, the qualification requires a **storage-access domain in which the selected physical device is not reachable by any other party**. The scope is the device and its storage-access domain, **not** an otherwise idle physical host. Where the managed-host conditions of section 4 hold, that domain is the managed host itself; where they do not, the requirement is the stronger isolated access domain. |
| Residual metadata findings preserved | Every residual finding, every positive signature and every coverage uncertainty is carried into the media evidence unchanged. |

### 3. The media policy authorises nothing else

The media qualification authorises **no** write, no discard, no format,
no firmware update and no pool operation, and it produces **media
evidence only**. It never implies that the disk is unowned, that it is
approved for pool creation, or that it may be brought into service.

### 4. The isolation requirement is device-scoped and stated, not assumed

The requirement concerns the **selected physical device and its
storage-access domain**. It does **not** require an otherwise idle
physical host: a managed host that serves other work is an acceptable
access domain when the conditions below hold for the selected device.

#### 4.1 What the requirement is

Where the exclusion mechanisms cannot establish that no other party can
reach the **selected device**, the qualification **returns the precise
access-domain requirement** rather than proceeding. The requirement has
two forms, and the weaker one may only be used when every managed-host
condition of 4.2 holds:

* **The managed host, when its conditions hold.** The device is not
  reachable by any other party through the host: no conflicting VM,
  container, storage assignment or network export holds or can acquire
  it during the qualification.
* **A stronger isolated access domain, when they do not.** The device is
  attached to a host that is not shared with any other workload, is not
  exported over the network (iSCSI, Fibre Channel, NFS), is not visible
  to any other hypervisor or container runtime, and no other process,
  service or virtual machine on that host holds the device or may acquire
  it while the qualification runs.

The kernel's exclusive claim and the admission reservation do **not**
satisfy either form on their own. They exclude the device's other users
while the descriptor is held and this programme's own invocations
respectively; they exclude nothing else.

#### 4.2 The managed-host trust model

The weaker form is available only when **all** of the following hold for
the selected device. Each condition is established, not assumed, and any
one of them failing moves the requirement to the stronger form rather
than to a pass:

1. **Administratively trusted host and maintenance participants.** The
   host and everyone with maintenance access to it are trusted by the
   operator for the duration of the operation. This is a stated trust
   assumption, not an observation.
2. **Explicit operator authorization** covering the exact selected
   device, its current registration, the operation and the time
   interval. An authorization for another device, another registration,
   another operation or an expired interval authorizes nothing.
3. **No known active ownership conflict** for the selected device: no
   active swap area, ZFS membership, filesystem or device-mapper
   relationship, and no observed raw consumer.
4. **No unresolved ownership uncertainty material to the selected
   operation.** Uncertainty about a different device, or about a source
   that cannot bear on this device's concurrent access, does not by
   itself move the requirement; uncertainty that could mean another
   party is using *this* device does.
5. **Verified read-only descriptor and an appropriate whole-disk
   reservation**, both held for the duration of the operation and bound
   to the observed registration.
6. **Device-specific maintenance coordination**: the maintenance window
   covers this device, this registration and this operation, and the
   host's maintenance participants are coordinated around it.
7. **No conflicting VM, container, storage or network-export
   assignment** of the device.
8. **No claim that process enumeration or `O_EXCL` establishes a
   universal absence of other consumers.** The raw-consumer inventory is
   a point-in-time observation of a declared scope; a successful
   `O_EXCL` is not a universal lock. Neither is presented as proof that
   no other party exists.
9. **Residual metadata findings and uncertainty are preserved** in the
   resulting media evidence, including every coverage gap that made the
   exclusion incomplete.

#### 4.3 What this decision does not authorize

Where the managed-host conditions cannot be established, the stronger
isolated access domain of 4.1 is required, and the qualification returns
that requirement instead of proceeding. This decision does **not**
authorize controller or HBA passthrough to another host, does not
authorize host downtime, and does not authorize storage
reconfiguration, re-cabling or re-zoning to manufacture an isolated
domain. Each of those is a separate operator decision with its own
authority.

### 5. The strict storage-operation policy is unchanged

`irk-ownership-policy-1` keeps its conservative matrix. The media
qualification is **not** a mode of it and does not relax it. Code that
both policies share - the guard, the staged probing path, the ownership
providers, the raw-consumer inventory - keeps the storage-operation
policy's existing refusal semantics: an indeterminate or denied
storage-operation decision still prevents the storage operation exactly
as it did before this decision, and no shared change may turn a refusal
into an eligibility. The amendment that establishes the media
qualification is the operator's to approve; until it is, the media
operation exists in the vocabulary and in the guard's authorisation
rules, and no command invokes it on physical hardware.

## Consequences

* A laboratory campaign can be performed on a medium that carries
  residual ownership metadata and is not in service, because the media
  qualification refuses a **known active** conflict and demands isolation
  only where the conflict is **unresolved**.
* The raw-consumer provider's semantics are honest end to end: it reports
  a completed observation of the declared process scope, never a
  universal absence. The universal absence comes from the kernel's
  exclusive claim on the held descriptor, and the coverage uncertainty is
  carried into the media evidence.
* The staged admission path is shared: the media qualification enters the
  same guard, at the same stages, through the same held descriptor, and
  the bounded residual probe of stage C is the only active observation
  the media policy requires beyond it.
* An operator who wants the storage-admission behaviour for a media
  qualification has to amend the storage-operation policy explicitly.
  Nothing in this decision does that for them.

## Links

* ADR-0015 - Ownership evidence, operation eligibility and execution
  authority (the storage-operation policy this decision does not change)
* ADR-0016 - Collection identity and observed scope authority
* ADR-0017 - Production collection authority from own observations
* `src/ironkeeper/storage/safety/policy.nim` - the operation vocabulary
  and the two policy versions
* `src/ironkeeper/storage/safety/mediapolicy.nim` - the **rules** of the
  media-qualification policy: the requirement set, the device-scoped
  access-domain requirement (the managed host when its conditions hold,
  the stronger isolated domain when they do not) and the pure evaluation
  of one qualification
* `src/ironkeeper/cli/mediaqual.nim` - the `ironkeeper device media
  qualify` command, which enters the shared guard under this policy and
  publishes media evidence only

## Implementation notes

The policy is implemented as a **module of its own**, not as a mode of the
storage-operation policy:

* `safety/policy.nim` owns the **selection**: the operation vocabulary and
  the version each operation selects. `policyVersionOf(opMediaQualification)`
  derives `irk-media-qualification-policy-1` from the operation, and the
  guard enforces the derived version at every boundary.
* `safety/mediapolicy.nim` owns the **rules**: the requirement set (stable
  physical identity, operator maintenance authority, verified read-only
  descriptor, appropriate reservation, no known active conflict, operational
  isolation, preserved residual findings), the precise isolated-laboratory
  requirement, and the pure evaluation of one qualification.
* `cli/mediaqual.nim` composes them: it enters the **same** guard, at the
  **same** stages, through the **same** held descriptor, and publishes the
  media evidence.

The two modules agree on the version by construction, and
`mediapolicy.mediaPolicyVersionAgrees()` states it: there is one media
policy with one version, and a document that named one while the guard
enforced the other would claim a policy it was never judged against.

The media document says explicitly what it is **not**: it carries
`storage_admission: not_granted` and `pool_approval: not_granted`, and its
`authority_note` states that it is not a storage admission, that it does not
claim the device is unowned, that it does not approve the device for pool
creation, and that it authorises no write, discard, format, firmware update
or pool operation.

**Activation.** The status of this record is *accepted*: the operator approved
the text **as revised** on 2026-12-13 and the policy is active. The approval
covers the 2026-12-13 amendment that scopes the isolation requirement to the
selected device and its storage-access domain, and every ownership,
reservation, identity, maintenance and fail-closed requirement of this record
is preserved unchanged. The command that exercises the policy requires an
explicit operator selection of the device and the explicit `--allow-wake`
authorisation for the bounded residual probe. The record was *proposed* until
that approval; an approval of the pre-amendment text would not have carried
over to the amended text, and the operator approved the text as revised. The
first physical activation is recorded in
`.factory/evidence/ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01-C2/f5-first-physical-commissioning.md`
(device `8:144`, registration `18`, `media_qualification`, eight-hour window).
