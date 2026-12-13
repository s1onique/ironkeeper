# F4 — Physical commissioning handoff

ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01-C2 — FINALIZATION
Observed 2026-12-13T15:21Z on `root@192.168.50.201`.

No physical maintenance authority was written and no physical operation was
submitted: the required operator decisions are not recorded. The submission
that would otherwise be attempted cannot be admitted, because the only installed
authority is an **expired `surface_read`** window and ADR-0018 is still
**proposed**.

## SAS candidate revalidated by stable identity (read-only)

| fact | observation |
| --- | --- |
| WWN | `naa.5000c50059ad07db` (`wwn-0x5000c50059ad07db`, `scsi-35000c50059ad07db`) |
| serial | `6XS362L10000B2399EB6` |
| model / vendor / rev | `ST9900805SS` / `IBM-ESXS` / `B55E` |
| capacity | `1758174768` sectors = `900185481216` bytes |
| kernel device | `/dev/sdj`, `8:144` |
| registration (diskseq) | `18` |
| protocol / identity confidence | `sas` / `authoritative` |
| holders | none |
| usage | not mounted; no `fuser` reference |

The deployed service's own `inventory.list` reports the same device
(`key 8:144`, `registration 18`, `capacity 900185481216`,
`identity_confidence authoritative`) with `inventory_complete: true`, `smart.health:
not_observed` (the passive inventory opens nothing and cannot wake the device)
and `eligibility.state: not_evaluated` (no operation proposed). The kernel device
number and registration are therefore reconciled between sysfs and the service.

## Why no submission was made

* The installed `/etc/ironkeeper/maintenance-scope.json` (sha256
  `c93abb4ebd36fb86fa626b0b0d042a5daff8ebf10b8ae860ac406f2195e3bb16`) names
  `8:144` / registration `18`, operation `["surface_read"]`, policy
  `irk-ownership-policy-1`, and a window `2026-12-12T01:35:37Z` ..
  `2026-12-12T05:35:37Z`. It is **expired** (now `2026-12-13T15:21Z`) and it
  authorizes `surface_read`, **not** `media_qualification`. Writing a
  replacement or editing it is outside this handoff.
* ADR-0018 (`docs/adr/0018-media-qualification-as-a-separate-policy.md`) is
  **Status: proposed (operator approval required before activation)**. It is not
  explicitly approved.
* Consequently no operation was submitted and no provider table was produced:
  no blind submission was attempted and no admission-retry campaign was started.

## Compact operator decision (all four required)

The physical read-only commissioning cannot proceed until these are recorded.
No authority has been written and no operation has been submitted.

1. **Alternative recovery-witness evidence — accept or reject.**
   F2 offers the *historical-evidence reconciliation qualification* on the
   preserved C2 interrupted attempt (`job-20261213T135504Z-0001`: exact
   checkpoint coverage `1048576` adopted, `recovery_required`, no replay; and
   the mismatch / failed-synchronisation refusals). Accepting it uses that
   evidence for initial read-only commissioning. It does **not** prove a live
   Witness C, which remains unobserved. → **ACCEPT** or **REJECT**.
2. **ADR-0018 activation.** Current status is `proposed`; it is not explicitly
   approved. Activating it makes `irk-media-qualification-policy-1` authoritative
   for `media_qualification`. → **APPROVE** or **HOLD**.
3. **Fresh eight-hour `media_qualification` authorization for this exact
   device.** A new maintenance-scope document naming `subject_key 8:144`,
   `registration 18`, `operations ["media_qualification"]`,
   `policy_version irk-media-qualification-policy-1`, with an eight-hour window
   beginning now. → **AUTHORIZE (8 h)** or **DECLINE**.
4. **Explicit wake permission.** An explicit `allow_wake: true` for this device
   and this operation. → **PERMIT** or **DENY**.

## What happens once the decisions are recorded

Exactly one operation is submitted through the production Unix socket
`/run/ironkeeper/control.sock`. If admission refuses, its actual provider table
is returned and the path stops — no repeated blind submission. If admitted, the
job identity, durable worker identity, temperature, throughput, ETA and dashboard
access are observed; the persistent worker owns the operation and the session
does not wait for the full scan.

No fabricated Witness C PASS and no GO_OWNERSHIP_SAFETY are claimed.
