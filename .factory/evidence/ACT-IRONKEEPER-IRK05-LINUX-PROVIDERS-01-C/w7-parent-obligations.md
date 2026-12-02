# W7 — the remaining parent-ACT obligations, assessed against source

Method: the closed provider vocabulary in
`src/ironkeeper/storage/ownership/providers.nim:20-47` is the authoritative list of
ownership obligations, so each workstream is assessed by asking what production
actually reports for it, not by asking what a design document intends. Every
provider id was grepped across `src/ironkeeper`, and the construction sites of
`ProviderResult(` were read together with `reconcile.nim`, which is where the
collector builds its provider set.

## What each obligation actually reports

| Obligation (`ProviderId`) | Reported by production code? | Read from |
|---|---|---|
| `block_graph`, `block_dependencies` | yes | `reconcile.nim:260,266,291,298,303` |
| `mount_namespaces` | yes | `reconcile.nim:340,346` |
| `swap` | yes | `reconcile.nim:412` |
| `zfs_active_membership` | yes | `zfsstatus.nim`, merged into the provider set |
| `residual_signature` | yes — libblkid over the verified descriptor | `metadataprobe.nim`, `safety/blkidapi.nim` |
| `zfs_residual_label`, `lvm_residual`, `md_residual` | **no construction site at all** — never reported | grep over `src/ironkeeper` excluding `providers.nim` returns nothing |
| `raw_consumers` | **no construction site at all** | as above |
| `lvm_active`, `md_active`, `multipath` | yes — **but by proxy**, see below | `reconcile.nim:421-432` |

`poNotReported` is defined at `providers.nim:51-54` as never completeness, so the
five obligations with no construction site contribute an **incomplete** obligation
and intrusive eligibility stays indeterminate. That is the fail-closed direction,
and it is where the build stands.

## The finding: three obligations marked complete on borrowed evidence

`src/ironkeeper/storage/ownership/reconcile.nim:416-432`:

```nim
  # The active LVM, MD and multipath relationships are established
  # through the sysfs tree of the kernel, which is the graph collection
  # itself. They are therefore covered exactly as far as the graph is.
  if graph.complete:
    result.providers.add ProviderResult(provider: pvLvmActive, outcome: poComplete, source: "sysfs")
    result.providers.add ProviderResult(provider: pvMdActive,  outcome: poComplete, source: "sysfs")
    result.providers.add ProviderResult(provider: pvMultipath, outcome: poComplete, source: "sysfs")
```

This is the shape the parent ACT forbids — *"do not mark an absent provider as
complete simply because another provider found no ownership"* — arrived at from the
other side: three obligations are reported **complete** because a *different*
provider succeeded. Two things are wrong about it, and the second is the dangerous
one:

* a complete sysfs graph carries holder and slave edges. It does not by itself
  distinguish a device-mapper target that is an LVM logical volume from one that is
  a dm-crypt container, an MD array from a multipath map, or a multipath map whose
  paths belong to another WWID. The graph is a **topology**; these three obligations
  are **identity** questions;
* the error is **permissive**. A borrowed `poComplete` raises derived collection
  completeness, and completeness is what intrusive eligibility consumes. A provider
  that observed nothing should lower it. The defect can therefore move an operation
  from "indeterminate" toward "eligible", which is the one direction the rules never
  allow.

The comment's premise is only half true, and saying so matters for the fix:
device-mapper relationships really do appear in the sysfs tree, so part of what
these obligations need is present. What is missing is the observation that names the
relationship **kind** and its persistent identity — for MD, array membership and
level rather than a holder edge; for multipath, the WWID-to-path mapping. So the
correct answer is not "report them unavailable and consider it safe": the graph does
carry part of the obligation, and an honest fix says which part and reports the rest
as partial with its reason.


## Is the derived completeness witnessed?

No. The only test references to these three ids are
`tests/unit/storage_ownership_tests.nim:32-35` (the import list) and `:360-362`, where
`ProviderResult(provider: pvLvmActive, outcome: poComplete, source: "sysfs")` and its
two siblings are built as **fixture input** to a policy-decision test. Nothing in
`tests/` exercises `reconcile.nim`'s derivation and asks what those three rows should
be for a graph-complete collection, so the behaviour is neither asserted nor
contradicted by any witness — it is un-policed, which is how a permissive default
survives. A fix therefore has to arrive with a witness that drives the real
collector, not just with changed rows.

## Status of each remaining workstream

* **Active LVM / MD relationships** — superseded by `w7-stack-attribution-fix.md`: the collector
  now attributes an MD consumer by its `md/level` attribute and a device-mapper consumer by its
  uuid family, states the observation behind each complete row, and reports all three
  active-stack obligations partial when a device-mapper subsystem cannot be identified. What
  remains open is the kind-and-identity observation on a real host — array membership and level
  semantics, and the multipath world-wide-id to path binding — which needs the Linux host that
  the CI qualification job provides, not this workstation.
* **Multipath** — same derivation, and additionally no WWID-to-path observation
  anywhere in `src/ironkeeper`. A loop-device fixture cannot produce a real multipath
  map, so this is CI/host work.
* **Raw consumers** — `pvRawConsumers` has no construction site in production. The
  graph's holder edges show kernel holders, not userspace openers, so the obligation
  is genuinely unobserved rather than covered by something else.
* **Maintenance scope and exclusion** — `storage/safety/maintenance.nim:45` declares
  the one honoured mechanism, `honouredExclusionMechanism* = "kernel-exclusive-claim"`.
  A scope document never excludes a competing consumer, which is what the board
  already records.
* **Invocation-owned admission lock** — no such facility exists; the token `Lock`
  appears nowhere in `src/ironkeeper`. Inventing a second admission mechanism is what
  this continuation was told not to do, so the honest status is "absent, and its
  absence is declared".
* **Guarded native capability lifecycle** — implemented and witnessed locally: the
  capability binds operation, subject, geometry and collection, is single use, and is
  revoked when the invocation ends. The native discriminators (real permission
  refusal, descriptor inheritance across `exec`, the C memory boundary, a successful
  guarded no-op consumer, revocation of an acquired descriptor) remain unexecuted for
  want of a runner.
* **Complete qualification** — the local inventory reaches its verdict (41 phases,
  43 `gate: ok`, zero FAIL at `820c7b8`); native qualification is unexecuted because
  the branch cannot be published from here.
* **Operator acceptance** — not executed; `LAB-IRK-OWNERSHIP-SAFETY-01` stays open.

## Recommended next ACT

A provider-completeness ACT whose first task is the derived-completeness block at
`reconcile.nim:416-432`: state which obligation those three rows really carry, give
them their own observations where a real observation exists, report the rest as
partial with its reason, and add a witness that drives the **real collector** to show
that a graph-complete collection cannot claim a kind-specific obligation it never
observed. Then publish this branch and run the native job, because LVM, MD, multipath
and raw consumers all terminate at the same missing thing: a Linux host with real
storage relationships. IRK-06 remains blocked and should stay blocked until that
provider set is honest.

## What this assessment does not claim

It records production source as read at `6670784`. It does not run the collector
against a host that has LVM, MD or multipath, because no authorized Linux execution
environment for this subject exists. The finding that the three rows are derived
rather than observed is therefore a **source** finding, and what a real host would
make of them stays open — a question the recommended witness answers by construction,
not one this segment may answer by argument.

## Reachability of the proxy-completeness defect (established after the finding was written)

The finding said the defect *could* move eligibility toward eligible. Whether it is actually
on a live path is a separate question, and it was answered from the production call chain
rather than assumed:

| Link | Observed |
|---|---|
| Where the three rows are set | `src/ironkeeper/storage/ownership/reconcile.nim:421-432` — `poComplete` for `pvLvmActive`, `pvMdActive`, `pvMultipath` whenever `graph.complete` |
| Who consumes them | `src/ironkeeper/storage/safety/guard.nim:292-295` — `required = requiredProviders(isIntrusive(intent.operation))`, then `evaluateCompleteness(report.providers, required)`; an incomplete set is a refusal |
| Whether they are in the mandatory set | `src/ironkeeper/storage/ownership/providers.nim:204-205` — `activeProviders()` returns `pvBlockGraph, pvBlockDependencies, pvMountNamespaces, pvSwap, pvLvmActive, pvMdActive, pvMultipath, pvZfsActiveMembership`, and `requiredProviders` at `248-258` is `activeProviders()` for a passive operation and `activeProviders() & prerequisiteProviders()` for an intrusive one |

So the three borrowed rows are mandatory obligations for **every** operation, passive and
intrusive alike. The consequence separates by operation class, and the separation matters:

* **Passive/advisory ownership assessment — live today.** With `graph.complete`, the whole
  active-holder assessment is reported complete on sysfs topology alone: the conclusion
  \"no one currently holds this device\" is reached without any provider having observed
  LVM, MD or multipath state. That claim is already being made.
* **Intrusive eligibility — currently still refused, but by an unrelated gap.** The
  residual obligations `pvZfsResidualLabel`, `pvLvmResidual`, `pvMdResidual`,
  `pvRawConsumers` (`providers.nim:215-216`) have no production construction site, so they
  stay `poNotReported`, `evaluateCompleteness` reports them missing, and the guard refuses.
  The safety here is a side effect of a *different* incompleteness.

That second point is why the defect is fragile rather than merely untidy: whoever later adds
the residual providers will, in the same change, silently make intrusive eligibility depend
on a completeness claim that no provider observed. The fix and the residual providers must
not be sequenced in the wrong order, and the next ACT should therefore take the three rows
first.

## The fix was attempted here, measured, and reverted (executed, not argued)

The paragraph above said the next ACT should take the three rows first. This session then
tried exactly that, ran it against the real unit gate, and reverted it. The whole
measurement — the candidate patch, the local-gate environment facts, the A/B counts, the
failing witness list and the correction below — is in
`w7-stack-completeness-experiment.md`, with the run log preserved as
`w7-stack-fix-unit-run.log` and the change as `w7-stack-completeness-candidate.patch`.

Two results change the shape of the next ACT, and both are observations rather than
inference:

* the borrowed completeness is **load-bearing**: with the three rows made honest, the unit
  gate reported `FAIL storage-ownership (19 of 389 checks failed)` and
`FAIL storage-provider-merge (1 of 17)`, and fourteen of those failures are the
  descriptor-custody and consumer-entry witnesses, which reach their subject only through an
  eligible fixture path that the borrowed rows helped mint;
* this document's own premise was **too strong**. The collector already reads `dm_uuid` — the
  same fixture pass emits `ecLvmLv` evidence for `dm-0`, and `reconcile.nim` tests
  `dm_uuid.startswith("mpath-")` — so the sysfs pass does observe part of the relationship
  kind. The defect is the **unqualified scope** of that observation plus the missing
  persistent-identity part (MD level and member set, multipath world-wide-id to path
  binding), not three rows credited to nothing at all.

The ordering for the next ACT therefore becomes: audit what kind evidence the graph already
classifies, narrow the three rows to the part that really has no observation, and give the
fixture paths that need eligibility a real kind observation — in that order. Applying a
blanket `poPartial` first, as this session did, removes authority where an observation exists
and damages witnesses unrelated to the defect.

