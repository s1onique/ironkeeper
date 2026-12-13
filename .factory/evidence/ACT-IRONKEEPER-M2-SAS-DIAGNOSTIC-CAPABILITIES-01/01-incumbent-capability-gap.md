# 01 — Incumbent capability gap (W0)

ACT: `ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-CAPABILITIES-01`
Entry HEAD: `aab1507a120b84928b721802ff5d40296a64ebf8`
Branch: `act/ironkeeper-device-ownership-safety-01`
Inspection subject: the working tree at that HEAD (no file was modified by
this inspection).

This document records **what the incumbent implementation actually does**,
which boundary is missing, and what the completed physical campaign can and
cannot answer. It is a reading of the existing source, not a proposal.

## 1. Where `scsi.pending_defect_count` is produced

The observation is produced by exactly one chain, and every element of it is
an **ingestion of a third-party tool's JSON document**. Ironkeeper never
speaks to the device to obtain this quantity.

| Stage | Implementation | Fact |
|---|---|---|
| Scope declaration | `src/ironkeeper/storage/profiles.nim:41-46` | `ssExtendedDefects` is "The pending and the grown defect lists". |
| Command selection | `src/ironkeeper/storage/profiles.nim:144-145` | `smartctl -i -l defects --json=ov <device path>` — the argument list is fixed; the device path is the only caller-supplied value. |
| Process execution | `src/ironkeeper/storage/smartcollect.nim:146-154` | `runTool(ExecRequest(...))` — an external `smartctl` child process (`storage/procexec.nim`). |
| Exit-status ingestion | `src/ironkeeper/storage/smartcollect.nim:163-165`, `storage/smartstatus.nim` | The process status is decoded as a **bitmask of smartctl exit bits**, and each bit becomes an observation. No CDB, no SCSI status, no sense data. |
| Document ingestion | `src/ironkeeper/storage/smartcollect.nim:199-206` | `parseExternal(exec.stdout)` — the tool's stdout is parsed as JSON (`storage/externaljson.nim`). |
| Identity reconciliation | `src/ironkeeper/storage/smartcollect.nim:231-235` | The identifiers *reported by the tool* are reconciled against the selected device. Good: the evidence is identity-bound. |
| Decoding | `src/ironkeeper/storage/smartnorm.nim:838-843` → `addPendingDefectObservation` at `smartnorm.nim:395-448` | The count is read from the JSON member `scsi_pending_defects.count`. |
| Observation name | `src/ironkeeper/storage/collection.nim:30` | `PendingDefectCountObservation = "scsi.pending_defect_count"`. |
| Coverage predicate | `src/ironkeeper/storage/smartcollect.nim:84-92` | The scope is satisfied only when `scsi.pending_defect_count` is `osObserved`/`osDerived`. |
| Assessment use | `src/ironkeeper/storage/attestation/profile.nim:75`, `attestation/compose.nim` | `sas-used-v1` treats the observation as a mandatory gauge. |

The absence branch is `smartnorm.nim:417-421`:

```nim
let pending = member(root, "scsi_pending_defects")
if pending.isNil:
  addUnavailable(outcomes, name, unit, source, "scsi_pending_defects",
                 collectedAt, "the pending defect list was not present")
  return
```

That is the exact producer of the campaign's `baseline_status: "unavailable"`,
`final_status: "unavailable"` and of the sole verdict reason
`mandatory_observation_missing` /
`scsi.pending_defect_count was not observed at both points of the scan`
(see `.factory/evidence/ACT-IRONKEEPER-M2-FIRST-SAS-ACCEPTANCE-AND-DASHBOARD-DEPLOYMENT-01/receipts/job-20261213T153619Z-0001-attestation.report.json:1005-1016, 1164-1169`).

## 2. The seven determinations required by W0

| # | Question | Answer | Evidence |
|---|---|---|---|
| 1 | Does it issue the appropriate LOG SENSE command? | **No.** Ironkeeper issues no SCSI command at all. There is no SG_IO binding in the tree; the only block ioctls are `BLKGETSIZE64`, `BLKGETDISKSEQ`, `BLKSSZGET`, `BLPBSZGET` in `src/ironkeeper/storage/safety/devapi.nim:60-82`. Every SCSI log page is obtained by delegating to `smartctl`. | no `SG_IO`/`sg_io_hdr` symbol exists in `src/` or `tests/`. |
| 2 | Does it check supported log pages (`0x00/0x00`)? | **No.** The supported-page log is never requested by Ironkeeper; whatever `smartctl` internally decided is discarded. | no decoder exists for page `0x00`. |
| 3 | Does it check supported log subpages (`0x00/0xff`)? | **No.** Neither the subpage enumeration nor any subpage tuple is ever parsed. | same. |
| 4 | Does it capture SCSI sense information? | **No.** The only transport-ish evidence ingested is the smartctl exit-status bitmask (`storage/smartstatus.nim`). Neither SCSI status, host status, driver status, sense key, ASC nor ASCQ is preserved anywhere. | `smartcollect.nim:163-165`; no sense decoding exists in `storage/`. |
| 5 | Does it validate returned response lengths? | **No — it never sees a response.** There is no residual, no allocation length and no page-length check, because no raw response exists in the process. The only length discipline is the JSON parser's. | `parseExternal` only. |
| 6 | Does it decode the pending-defect count? | **Only from the third-party JSON member** `scsi_pending_defects.count`, with exact-integer, non-negative and dual-representation checks (`smartnorm.nim:427-448`). That decoder is correct for the document it is given; it has no access to the SCSI parameter. | `smartnorm.nim:395-448`. |
| 7 | Does it publish an unsupported/unavailable observation? | **Partially, and asymmetrically.** An absent member yields `osUnavailable` ("the pending defect list was not present"). An *explicitly unsupported* capability cannot be published at all for this scope: `unsupportedMarker(ssExtendedDefects)` returns the empty string (`profiles.nim:116-121`), so an unsupported pending-defect log is recorded as the same `osUnavailable` as a transport failure. | `profiles.nim:116-121`, `smartcollect.nim:260-267`. |

## 3. First missing boundary

The first missing boundary is at **acquisition**, one layer below the
decoder:

> Ironkeeper has no native SCSI command transport and no SCSI capability
> discovery. The pending-defect quantity is inferred from the *rendering
> choice* of a third-party tool, so the absence of that rendering carries no
> information about *why* it is absent.

Everything downstream of that boundary is consequently unreachable:
supported-page advertisement, subpage advertisement, direct page probes,
sense data, residual lengths and page-payload validation cannot be expressed
because no response byte ever enters the process.

A secondary, independent defect is visible in the same chain: the
`unsupported` classification is implemented for the background scope only
(`BackgroundUnsupportedMarker`, `profiles.nim:68-75`), so for
`ssExtendedDefects` an unsupported capability and an unavailable one are
indistinguishable. That is a violation of the "capability support" /
"observation outcome" separation this ACT must introduce, but it is a
*symptom*: adding a marker alone would still not tell us whether the

## 4. Why the campaign's two `unavailable` observations are ambiguous

`smartnorm.nim:417-421` reports one fact — the member was absent from the
document — and one interpretation — "the pending defect list was not
present". Four distinct worlds produce that same output:

1. **Unsupported.** The device does not implement log page `0x15/0x01`.
   Reference implementation behaviour (smartmontools `scsiprint.cpp`,
   `scsiPrintPendingDefectsLPage`) confirms this is silent with respect to
   JSON: a failed `scsiLogSense` prints a failure line to the *text* stream
   and omits `scsi_pending_defects` entirely, while the JSON document and the
   exit status can both look ordinary.
2. **Advertised but inaccessible or permission-limited.** The page may be
   refused, or the device may require a command form not exercised.
3. **Malformed.** A response that failed the tool's own length checks
   (`"truncated descriptor"`, `"too long"`, `"page mismatch"`) also yields no
   member.
4. **Decoder defect.** Any decode disagreement inside the tool is likewise
   indistinguishable from absence at this layer.

The preserved campaign evidence cannot separate these worlds, and this
document does not claim to. What the campaign *did* preserve is sufficient to
show the question is reachable: the `defects` scope ran, produced a document,
and that document carried no pending-defect member
(`receipts/job-20261213T153619Z-0001-attestation.report.json:1005-1016`).

Note also that the reference decoder reads the count from the **defined
parameter code 0x0000** (`count = sg_get_unaligned_be32(bp + 4)`), not from
the number of decoded entries — which is exactly the discipline W2.1
requires. Ironkeeper must implement that discipline natively rather than
inherit it blindly: the reference also contains a page-mismatch predicate
joined with `&&` (accepting a response where *either* the page or the subpage
matches), which Ironkeeper must not reproduce.

## 5. What is *not* wrong with the incumbent (do not rewrite it)

Recorded so that the successor work reuses rather than replaces:

* **Identity binding is already authoritative.** `DeviceRecord` identity, the
  verified read-only descriptor and the sysfs identity checks in
  `storage/safety/devicehandle.nim` are the authority for any new command.
* **Service, job, worker and evidence plumbing exists and is durable**
  (`service/jobs.nim`, `service/worker.nim`, `service/workers.nim`,
  `storage/evidence.nim`, ADR-0019).
* **The observation vocabulary already distinguishes** `osObserved`,
  `osDerived`, `osUnavailable`, `osUnsupported`, `osInvalid`, `osConflicting`
  (`storage/types.nim`), and the assessment refuses to equate them.
* **The pending/grown separation is already explicit** in the normaliser and
  in the coverage predicate (`smartnorm.nim:409-411`,
  `smartcollect.nim:84-92`). Nothing in this ACT may weaken it.

## 6. Consequences for the implementation work

1. A **closed, typed, read-only SCSI command vocabulary** over the existing
   verified descriptor (SG_IO), with no arbitrary CDB path, is a prerequisite
   for any capability statement.
2. **Supported-page and supported-subpage enumeration** must become a native
   observation, not an inference.
3. The **pending-defect decoder** must produce `observed zero`, `observed
   positive`, `unsupported`, `malformed`, `truncated`, `transport failed`,
   `timed out` and `not attempted` as distinct outcomes, and must never
   derive the count from a record list.
4. The **background-scan decoder** must remain a separate quantity from the
   pending-defect count.
5. The **`sas-used-v1` semantics must not change**: its mandatory gauge stays
   mandatory, and a capability-aware successor is a new profile that is not
   activated here.

## 7. Conservation statement

* No physical operation was performed for this inspection.
* The laboratory service was observed to be `active` and no `smartctl`
  process was running at inspection time; the previously qualified
  executable `/usr/local/bin/ironkeeper` remains in place.
* The completed campaign `job-20261213T153619Z-0001` and its receipt,
  checkpoint and manifest were **not** modified, re-run or re-read from the
  device. Only the committed exports under
  `.factory/evidence/ACT-IRONKEEPER-M2-FIRST-SAS-ACCEPTANCE-AND-DASHBOARD-DEPLOYMENT-01/`
  were read.
* No source file was changed by W0.

pending-defect log is unsupported, inaccessible, malformed or mis-decoded.

