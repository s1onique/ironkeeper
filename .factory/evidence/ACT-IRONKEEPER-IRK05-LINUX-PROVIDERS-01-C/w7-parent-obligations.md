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

* **Active LVM / MD relationships** — the collector emits rows for both, derived from
  the graph as above. The sysfs topology part is reachable locally; the
  kind-and-identity part needs a Linux host with real arrays, i.e. the CI
  qualification job rather than this workstation.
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
