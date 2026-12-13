# C1 — the per-provider diagnostic table of the failing post-acquisition guard invocation

ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01-C1
Observed 2026-12-13 on `root@192.168.50.201` (Linux 7.0.2-6-pve, x86_64)
from HEAD `9f0f3f475aaf87cb25b32ec5fb6befd37eb1e0c4` plus the instrumentation
described below.

## 1. Why the table had to be published first

The predecessor's evidence (`../ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01/w5-campaign-blocked.md`)
recorded `0 missing / 3 unresolved / 0 contradictory provider(s)` and stated
explicitly that the guard's per-provider table was published in no receipt, so
the three providers could not be named from evidence. A count is not a
diagnosis: the count names no obligation and no reason, so every "correction"
attempted against it was a guess.

The instrumentation is therefore the first engineering result, and it is
minimal and additive:

* `EligibilityAssessment.providers` — the rows of **every provider the
  boundary required**, an `unavailable` row with `resultFor`'s reason when a
  provider did not report (an obligation nobody observed is named, never
  omitted).
* `revalidationDiagnosis` — the post-acquisition boundary returns the reason
  **and** the rows; `revalidationReason` keeps its contract and delegates.
* `GuardResult.providerRows` — carried whatever the decision was.
* `mediaDocument.providers` and `AttestationReceipt.providerRows` →
  `authority.provider_outcomes` — the rows reach the published documents.

No assessment rule, completeness rule, required set or decision changed. The
rows are the observations the existing verdict was already derived from.

## 2. The captured refusal receipt

Artifact: [`refusal-receipt-job-20261213T131258Z-0001.json`](refusal-receipt-job-20261213T131258Z-0001.json)

Path: real worker unit. The instrumented control plane
(`serve`, state root `/var/lib/irk-c1/state`, socket
`/run/irk-c1/control.sock`, `IRONKEEPER_FIXTURE_AUTHORITY=loop4`,
`IRONKEEPER_TEST_PACING_MICROSECONDS=40000` — the value the fixture unit sets)
accepted `attestation.start` for `7:4`, `media_qualification`,
`sas-used-v1`, `allow_wake=true`, and its own transient unit executed the
pinned executable. The terminal receipt was read back through
`attestation.report`.

```
verdict REFUSED   stage ADMITTED   admission_decision indeterminate
reason: the revalidated collection leaves the mandatory ownership evidence
        incomplete: 0 missing provider(s), 3 unresolved provider(s) and
        0 contradictory provider(s); the revalidated collection leaves the
        prerequisites of an intrusive operation uncovered, so the operation
        has no residual-ownership evidence to act on
```

## 3. The table — the three unresolved providers, named

| provider | outcome | reason (abbreviated) |
| --- | --- | --- |
| block_graph | complete | |
| block_dependencies | complete | |
| mount_namespaces | complete | |
| swap | complete | |
| lvm_active | complete | every consumer enumerated; no `LVM-` dm uuid |
| md_active | complete | every consumer enumerated; no `md/level` attribute |
| multipath | complete | every consumer enumerated; no `mpath-` dm uuid |
| zfs_active_membership | complete | |
| **zfs_residual_label** | **unsupported** | the detector `zfs_member` stays unqualified until producer-created native evidence for its format exists |
| **lvm_residual** | **unsupported** | the qualified detector set of libblkid 2.41.5 contains no detector for `LVM2_member` |
| **md_residual** | **unsupported** | the qualified detector set of libblkid 2.41.5 contains no detector for `linux_raid_member` |
| raw_consumers | complete | point-in-time enumeration; no consumer observed |
| residual_signature | complete | nothing recognised by the qualified detector set |

**The three unresolved providers are `zfs_residual_label`, `lvm_residual`
and `md_residual`.** All three are the residual-metadata obligations whose
outcome is `unsupported` — not `partial`, not `unavailable`, not
contradictory — so the refusal is caused by the **detector qualification
set** this build presents, and not by the device, the descriptor, the
containment or the reservation.

## 4. What the table already rules out

* The device, the identity, the registration and the active ownership
  evidence are all complete: eight active providers plus `raw_consumers` and
  `residual_signature` report `complete`.
* The refusal is not a `partial`/`unavailable` race in the mount-namespace
  reader: in this worker-unit run `mount_namespaces` is `complete`. (A
  direct CLI invocation outside the unit reported it `partial` once, which is
  a separate observation and is not the cause of the worker's refusal.)
* The residual obligations are not merely unprobed — the probe ran and
  `residual_signature` is complete. The three obligations are refused by the
  **qualification of the detectors**, which is why the refusal is stable.

## 5. Next step the evidence dictates

The correction must be about the qualified detector set — which detectors
this build declares, and the evidence that qualifies them — not about the
guard, the containment, the state root or the reservation. Decision 2 of the
campaign (naming before correcting) is now satisfied.
