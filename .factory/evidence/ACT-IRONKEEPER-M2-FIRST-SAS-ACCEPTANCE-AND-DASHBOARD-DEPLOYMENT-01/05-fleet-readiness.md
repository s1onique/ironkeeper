# 05 — remaining SAS fleet readiness (W4)

Derived from Ironkeeper's own passive inventory (`inventory.list` over the
live control socket at `2026-12-13T16:31:56Z`) and from the observations
Ironkeeper had already collected. No disk was woken, probed or
self-tested: `inventory.list` opens no physical device, runs no
observation tool and reads no sector.

## Observed fleet: 15 physical devices, 8 of them SAS

| Kernel name (current) | WWN | Serial | Vendor | Model | Firmware | Capacity (B) | Protocol | Identity confidence | Ownership observation | Previously collected SMART evidence | Existing attestation history | Qualification status |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `sdf` | `naa.5000cca0570377c4` | `KXG1X3UR` | HITACHI | HCBRE0900GBAS10K | not available | 900185481216 | sas | passive WWN+serial, single kernel number `8:80` | no job, no admission reservation, no mount/swap/dm/ZFS observation in inventory | none retained | none | **not qualified** — candidate |
| `sdg` | `naa.5000cca07f2dcfc4` | `0DGU615H` | LENOVO-X | HUC101890CSS20 | `K2HB` (2026-11-27 observation) | 900185481216 | sas | authoritative (2026-11-27 observation) | as above, `8:96` | one `device inspect --smart` observation set from 2026-11-27 | none | **not qualified** — candidate |
| `sdh` | `naa.5000cca05701ce24` | `KXG0ZT3J` | HITACHI | HUC109090CSS600 | not available | 900185481216 | sas | passive WWN+serial, `8:112` | as above | none retained | none | **not qualified** — candidate |
| `sdi` | `naa.5000cca01646f504` | `KPH80RZF` | HITACHI | HCBRE0900GBAS10K | not available | 900185481216 | sas | passive WWN+serial, `8:128` | as above | none retained | none | **not qualified** — candidate |
| `sdj` | `naa.5000c50059ad07db` | `6XS362L10000B2399EB6` | IBM-ESXS | ST9900805SS | `B55E` (2026-11-27 observation) | 900185481216 | sas | authoritative (2026-11-27 observation) | **the campaign medium**: registration `18`, admission reservation held by `job-20261213T153619Z-0001`, kernel-exclusive claim | baseline manifest captured at submission; the campaign's own SMART pair is in its receipt when it publishes | one campaign: `job-20261213T153619Z-0001` (running) | **commissioning in progress** |
| `sdk` | `naa.500003950812c18c` | `93C0A06VFTH3` | IBM-ESXS | AL13SEB900 | not available | 900185481216 | sas | passive WWN+serial, `8:160` | as above | none retained | none | **not qualified** — candidate |
| `sdl` | `naa.50000395081175d8` | `93B0A04GFTH3` | IBM-ESXS | AL13SEB900 | not available | 900185481216 | sas | passive WWN+serial, `8:176` | as above | none retained | none | **not qualified** — candidate |
| `sdm` | `naa.5000cca07f2e3d24` | `0DGUE9ZH` | LENOVO-X | HUC101890CSS20 | not available | 900185481216 | sas | passive WWN+serial, `8:192` | as above | none retained | none | **not qualified** — candidate |

Non-SAS devices in the same inventory (recorded so that they cannot be
mistaken for candidates): `nvme0n1`, `nvme1n1` (Samsung 970 EVO Plus,
`eui.*`), and `sda`..`sde` (Intel/Samsung SATA SSDs).

### Why the firmware column is mostly "not available"

The service's inventory document publishes `kernel_name`, `key`, `wwn`,
`serial`, `vendor`, `model`, `protocol`, `capacity_bytes`,
`registration`, `identity_confidence`, `ownership`, `smart`,
`temperature`, `usage`, `eligibility` and `heading` — it does **not**
publish a firmware revision field. The only firmware revisions Ironkeeper
has ever observed are in the two 2026-11-27 observation bundles
(`obs-5000c50059ad07db.json` → `B55E`, `obs-5000cca07f2dcfc4.json` →
`K2HB`). The remaining six revisions are **not available from existing
evidence**, and obtaining them requires an authorised read-only
acquisition (a `device inspect` with `--allow-wake`), which this ACT does
not authorise. They are recorded as unavailable rather than guessed.

### Reconciliation of the historical kernel labels

Every historical label of the ACT (`sdf`…`sdm`) still resolves to the same
stable identity (WWN and serial) it had when it was recorded; the labels
are positions, not identities. `sdj` is still `naa.5000c50059ad07db` at
`8:144` registration `18`. No disk was replaced, renamed or re-seated
between the historical observation and this inventory.

### The remaining seven candidates

`sdf`, `sdg`, `sdh`, `sdi`, `sdk`, `sdl`, `sdm` — all 900 GB class SAS
drives, all `protocol = sas`, all without an operation, an admission
reservation or an attestation. **None of them is authorised by this
ACT.** They are enumerated, not woken.

## Current implementation constraints on concurrency

Reconstructed from the deployed implementation and from the campaign's
own evidence — these are observations, not proposals:

1. **Singleton maintenance authority.** The authority document is a single
   file at `/etc/ironkeeper/maintenance-scope.json` carrying one
   `subject_key` (`8:144`), one `registration`, one `operations` list and
   one validity window. A second device-scoped authorisation would replace
   the first, not accompany it. The operator's file is preserved at
   `/etc/ironkeeper/maintenance-scope.json.pre-first-physical-2026-12-13T15:36:03Z`
   and was not touched by this ACT.
2. **One active physical operation.** `system.status` publishes
   `active_job_count`; admission is decided per device but the authority
   is host-wide, so a second concurrent submission has no authority to
   consume.
3. **Per-device admission reservation.** The reservation binds the whole
   disk as the observed dependency graph attributed it and is mandatory
   for every guarded operation, so two operations on *different* disks do
   not collide on the reservation itself — the collision is in the
   authority, not in the lock.
4. **Independent worker supervision.** Each job is its own transient
   systemd unit in `ironkeeper-jobs.slice` with its own InvocationID,
   MainPID, boot id and pinned executable. This part is already
   per-operation and needs no change.
5. **Existing checkpoint and evidence storage.** `jobs/<job_id>/` already
   separates state per job (`job.json`, `progress.json`, `checkpoint.json`,
   `custody.json`, `worker.json`, `manifest.json`, `submission.json`,
   `authority.json`, `terminal.json`, `attestation-<job>-<key>/`), and
   `executables/<digest>/` is content-addressed. Two jobs would occupy two
   directories with no structural conflict.

## The smallest increment that allows two simultaneous qualifications

Named, not implemented (the ACT forbids implementing it here):

**A per-device authority set instead of a single authority document.**

* Replace the single `/etc/ironkeeper/maintenance-scope.json` with a
  directory of per-device documents
  (`/etc/ironkeeper/maintenance.d/<subject_key>-<registration>.json`),
  each keeping the schema-2 fields it already has: `subject_key`,
  `registration`, `operations`, `policy_version`, `starts_at`,
  `expires_at`, `operator`, `reason`. The *document* shape does not
  change; only its cardinality does, so the existing strict reader and
  the existing digest discipline apply unchanged.
* Admission resolves the authority **of the submitted device** and refuses
  a document whose `subject_key` is not the device being submitted
  (fail closed, as today). Submission therefore cannot replace another
  device's authority: writing device B's document never touches device A's.
* Expiry and revocation become per-device by construction: deleting or
  letting one document expire cannot revoke another, and a revocation
  must name the subject it revokes.
* `job.cancel` stays keyed by `job_id` and is already per-job; it needs no
  new shape, only the guarantee that cancelling one job cannot cancel
  another (which the existing worker-unit binding already provides).
* A bound `max_workers` (default `1`, so today's behaviour is the default)
  in the configuration document, enforced at admission: the limiter counts
  active jobs and refuses with an explicit reason when the bound is
  reached. This keeps the one-active-operation behaviour until the
  operator raises the bound.
* The shared physical-device reservation is unchanged: it is already
  per-disk, and it is what prevents two operations on *one* disk.
* Systemd supervision and the native scanner are unchanged: each job is
  already its own unit and its own pinned executable.

What that increment deliberately does **not** do: it does not add a
scheduler, a queue, a lease service, a new state store or a second
authority mechanism. The smallest honest change is the cardinality of one
document plus one admission bound.

Two things must be established before that increment can be qualified,
and neither is established today:

* **Thermal and electrical headroom for two concurrent surface reads.**
  Two 145–160 MB/s reads share one HBA and two SAS expanders; the fleet
  matrix above records no observed concurrent-load telemetry.
* **The evaluator's false-positive surface.** `sas-used-v1` is being
  assessed against this campaign (`02-first-sas-result.md`); running seven
  more media through an evaluator whose weaknesses are not yet closed
  would multiply the same defect rather than test it.

