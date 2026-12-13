# 02 — first physical SAS evidence assessment (W1): EXECUTED

**Status: assessed from the terminal receipt. Execution disposition
`completed`; `sas-used-v1` media verdict `INCOMPLETE`.**

The predecessor work item deferred this assessment because no terminal
receipt existed. A **single** observation of the worker at
`2026-12-13T17:38:31Z` found it terminated (`ActiveState=inactive`,
`SubState=dead`, `MainPID=0`, `InvocationID` empty, `ps -p 64546` empty),
and `terminal.json` published at `2026-12-13T17:36:32Z`. Nothing was
restarted, resumed, replayed, signalled or opened to obtain this evidence:
every command reads.

By the time of the observation systemd had already reaped the transient
unit's execution fields (`ExecMainStartTimestamp` and
`ExecMainExitTimestamp` are empty). The worker's terminal identity is
therefore carried by the job record, `custody.json`, `checkpoint.json` and
the receipt — not by systemd — and those all name the same invocation
`d7e1db4e91b0458498a12d1a3b0615c6`.

## The immutable terminal records

| Record | Size | SHA-256 |
|---|---|---|
| Terminal receipt `terminal.json` | `171595` | `09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a` |
| Terminal checkpoint `checkpoint.json` | `1498` | `8cc1cbd82755b97fb7098daa4af07416c4045fa136c465e234136227cf02ce0e` |
| Job record `job.json` | `1988` | `ae897d411bd561a5fb1a0d9811e94ae3917dda30e8d8979a4e606f64fac76406` |
| Custody record `custody.json` | `828` | `2f24c95fc530be5f47b18b9222c55ff9c1b97b003936171d16cd19c6473a7b59` |
| Worker record `worker.json` | `492` | `b920b2ab599abc7167b0018ff593ff4df56af8fbab15c104c16dcd7fa40bccd4` |
| Frozen manifest `manifest.json` | `456` | `7d07bd7c99c3630a09da513598a9ab5c5e89c99b7eff16f851eb903578482c46` |
| Receipt immutability claim `terminal.json.claim` | `0` | `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` |

The zero-length `terminal.json.claim` is the receipt's `O_CREAT|O_EXCL`
immutability claim: the receipt was claimed once and a second publication
is refused. `attestation.report` for `job-20261213T153619Z-0001` now
answers instead of refusing with error `1002`; its `176452`-byte response
reports `stage TERMINAL`, `verdict INCOMPLETE`,
`service_disposition completed`, `service_job_id job-20261213T153619Z-0001`,
and is the same document as the file.

## W1.1 — exact final surface coverage

| Quantity | Receipt value |
|---|---|
| `coverage.capacity_bytes` | `900185481216` |
| `coverage.bytes_requested` | `900185481216` |
| `coverage.bytes_read` | `900185481216` |
| `coverage.complete` | `true` |
| `coverage.coverage_basis_points` | `10000` |
| `coverage.transfers` | `858484` |
| `coverage.direct_io` | `true` |

The surface was read end to end, once, with direct I/O: bytes read equal
bytes requested and equal the device's own capacity, from offset `0`, in
`858484` transfers. `10000` basis points is `100.00 %`. This is terminal
coverage published by the worker, not live progress: the last live sample
reached `899870097408` B (`9900` bp) two seconds before the receipt, and
that difference is the final partial transfer, not a gap. The receipt
states no coverage gap, and the checkpoint's `covered_bytes` equals the
capacity (W1.6), so no unread residue remains inside the device.

## W1.2 — actual read-error evidence

Three distinct observations exist, and they are **not** interchangeable:

| Observation | Value | What it establishes |
|---|---|---|
| `checkpoint.read_errors` | `""` (empty) | The transfer-level error counter is **unavailable** in the durable checkpoint, not zero. The worker publishes this field absent and the dashboard renders it as unavailable with a reason. |
| `scsi.read_uncorrected` | `0` → `0`, delta `0` | The device's uncorrected **read** error counter did not move across the scan. |
| `scsi.verify_uncorrected` | `0` → `0`, delta `0` | The device's uncorrected **verify** error counter did not move. |
| `scsi.non_medium_errors` | `55887` → `55887`, delta `0` | A large but **pre-existing** cumulative counter that did not grow during the scan. It is reported as an unchanged cumulative value, not as an error rate of this operation. |
| `scsi.grown_defect_count` | `2` → `2`, delta `0` | Two grown defects exist on the medium and no new one appeared. |

The evidence that this read passed without a media error is the SMART pair
(`read_uncorrected`, `verify_uncorrected` unchanged at `0`, grown defects
unchanged at `2`) — **not** the empty checkpoint field. No zero was
manufactured for a field the worker did not publish, and the pre-existing
`55887` non-medium errors were not reclassified as this operation's errors
nor silently dropped.

## W1.3 — actual duration and average throughput

| Quantity | Receipt value |
|---|---|
| `timing.duration_ms` | `7198956` (`7198.956` s ≈ `1 h 59 min 58.96 s`) |
| `timing.scan_duration_ms` | `7198956` (equal to the duration: no pause is hidden in it) |
| `timing.bytes_per_second` | `125043892` (`≈ 125.04 MB/s` decimal, `≈ 119.25 MiB/s`) |
| `instants.baseline_collected_at` | `2026-12-13T15:36:20Z` |
| `instants.final_collected_at` | `2026-12-13T17:36:27Z` |
| `job.json` `created_at` / `terminal_at` | `2026-12-13T15:36:19Z` / `2026-12-13T17:36:32Z` |

`900185481216 B / 7198.956 s = 1250439xx B/s`, which agrees with the
receipt's own `bytes_per_second` to rounding. This is the authoritative
mean throughput computed from the receipt's byte count and duration — the
live `145039539` B/s estimate quoted by the predecessor, and the
`125063579` B/s last live sample, are windowed estimates and are **not**
used for the mean. The live estimate over-reported the steady rate by
about `16 %`; the receipt is the correct source.

The scan is one uninterrupted interval: `baseline_collected_at` to
`final_collected_at` is `7207 s`, of which `7198.956 s` is measured scan
time. The executor's timeout was not reached and no restart occurred — a
restart would have produced a new attempt, and `attempt` is `1`.

## W1.4 — complete baseline/final SAS SMART comparison

The receipt carries **15** comparisons, **7** of them mandatory. Fourteen
are `unchanged`; one is `unknown` because a mandatory gauge was not
observed at either end. No counter was reset, no gauge was summed, and no
unknown was promoted to a delta.

| Comparison | Kind | Mand. | Relation | Baseline | Final | Delta |
|---|---|---|---|---|---|---|
| `device_reported_health` | categorical | yes | unchanged | `pass` | `pass` | — |
| `scsi.grown_defect_count` | monotonic-counter | yes | unchanged | `2` | `2` | `0` |
| `scsi.pending_defect_count` | pending-defect-gauge | yes | **unknown** | unavailable | unavailable | — |
| `scsi.non_medium_errors` | monotonic-counter | yes | unchanged | `55887` | `55887` | `0` |
| `scsi.read_uncorrected` | monotonic-counter | yes | unchanged | `0` | `0` | `0` |
| `scsi.verify_uncorrected` | monotonic-counter | yes | unchanged | `0` | `0` | `0` |
| `scsi.temperature_current` | gauge | yes | unchanged | `29` | `30` | — |
| `sas.port_0.phy_0.invalid_dword_count` | monotonic-counter | no | unchanged | `0` | `0` | `0` |
| `sas.port_0.phy_0.running_disparity_error_count` | monotonic-counter | no | unchanged | `0` | `0` | `0` |
| `sas.port_0.phy_0.loss_of_dword_synchronization_count` | monotonic-counter | no | unchanged | `0` | `0` | `0` |
| `sas.port_0.phy_0.phy_reset_problem_count` | monotonic-counter | no | unchanged | `0` | `0` | `0` |
| `sas.port_1.phy_0.invalid_dword_count` | monotonic-counter | no | unchanged | `0` | `0` | `0` |
| `sas.port_1.phy_0.running_disparity_error_count` | monotonic-counter | no | unchanged | `0` | `0` | `0` |
| `sas.port_1.phy_0.loss_of_dword_synchronization_count` | monotonic-counter | no | unchanged | `0` | `0` | `0` |
| `sas.port_1.phy_0.phy_reset_problem_count` | monotonic-counter | no | unchanged | `0` | `0` | `0` |

The complete available comparison is therefore: **the medium's health
state and every observed error counter are identical before and after**,
the temperature gauge moved `29 → 30 °C` inside its approved limit, and
the **only** unavailable mandatory observation is
`scsi.pending_defect_count`. Eight SAS phy counters on two ports are all
`0` and unchanged, so the transport used by this read is clean.

`scsi.pending_defect_count` is a `pending-defect-gauge`, not a counter:
the device did not report it at either point of the scan. That is a
missing observation and it is reported as `unknown` — it is neither a
zero nor a delta.

## W1.5 — thermal minimum, maximum and observation availability

| Quantity | Receipt value |
|---|---|
| `thermal.approved_limit_celsius` | `60` |
| `approved_limit_provenance` | `scsi.temperature_trip` (the device's own trip temperature, `65 °C`) less the five-degree margin of `sas-used-v1` |
| Observations | `122` |
| Observation availability | `122 / 122` `status=observed`; **zero** unavailable, unknown or malformed |
| First observation | `0 B`, `0 ms`, `29 °C`, `within_limit true` |
| Last observation | `900185481216 B`, `7198956 ms`, `30 °C`, `within_limit true` |
| **Minimum** | **`29 °C`** (at the start of the scan) |
| **Maximum** | **`31 °C`** (plateau from `180 s` to the middle of the scan) |
| Margin to the approved limit | `29 °C`, i.e. the peak is `51.7 %` of the limit |

Thermal safety is established from the receipt's own observations, not
from the fact that the scan reached its end: 122 samples at a nominal
sixty-second cadence span the whole interval, every one is `observed`,
and every one is `within_limit`. The peak of `31 °C` is far below the
approved `60 °C`, so the operation did not approach the profile's thermal
boundary. The live `temperature_celsius` field being empty during the run
was a **publication schedule**, not an absence of measurement: the
receipt proves the measurement existed.

## W1.6 — terminal checkpoint coverage and publication outcome

| Quantity | `checkpoint.json` | Reconciliation |
|---|---|---|
| `sequence` | `240` (rising from `109` at handoff) | the checkpoints are one job's, one attempt's |
| `stage` | `terminal` | agrees with the receipt's `stage TERMINAL` |
| `coverage_source` | `terminal_outcome` | the final coverage is the receipt's, not a periodic sample |
| `coverage.contiguous_from` | `0` | contiguous from the start |
| `coverage.covered_bytes` | `900185481216` | **equal** to the receipt's `bytes_read` and to capacity |
| `coverage.complete` | `true` | agrees with the receipt's `complete true` |
| `geometry.next_offset` | `900185481216` | equal to `covered_bytes` — no periodic discrepancy in the terminal sample |
| `geometry.alignment_bytes` / `observed` | `4096` / `true` | a 4 KiB-aligned read pattern was established |
| `device` | key `8:144`, reg `18`, boot `b5665439…e409`, capacity `900185481216` | agrees with the receipt and the manifest |
| `worker` | invocation `d7e1db4e…15c6`, pid `64546`, start ticks `48929688` | agrees with `custody.json` and `worker.json` |
| `executable` | pinned path, `d9a5fd83…ee948` | equal to the receipt's `executed_binary.sha256` |
| `authority` | `maintenance-scope.json`, `868c96cb…09781`, expires `2026-12-13T23:36:03Z` | unchanged, unexpired at the time of the scan |
| `observed_at` | `2026-12-13T17:36:31Z` | one second before the receipt's `terminal_at` |

**Publication outcome.** `checkpoint_publication` in the receipt is
`acknowledged: true`, `coverage_source: terminal_outcome`,
`covered_bytes: 900185481216`: the worker published the terminal
checkpoint and the receipt records that the publication was acknowledged,
and the on-disk checkpoint agrees with it exactly.

**Historical absence of `publication_digest`.** The receipt carries **no**
`publication_digest` field. This worker predates that field, so its
absence is the property of the worker, not a defect of the receipt and not
a gap introduced by this ACT. It was **not** manufactured
retrospectively: no digest was computed and written back, and the receipt
file is byte-identical to the one the worker published
(`09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a`).
The consequence is a real limitation: this checkpoint's publication is
acknowledged but **not cryptographically bound** to the receipt, so the
terminal checkpoint is corroborated by its own content agreement rather
than by a published digest.

Also unchanged from the deferred assessment: the earlier periodic
`covered_bytes` / `next_offset` discrepancy the predecessor was asked
about remains **unresolved, not refuted** — `checkpoint.json` is
overwritten in place, so the earlier bodies no longer exist and cannot be
reconstructed from preserved evidence.

## The original `sas-used-v1` verdict and every reason code behind it

| Quantity | Receipt value |
|---|---|
| `profile` / `policy_version` | `sas-used-v1` / `irk-media-qualification-policy-1` |
| `stage` | `TERMINAL` |
| `verdict` | **`INCOMPLETE`** (preserved; not repaired, not re-evaluated) |
| `service_disposition` | `completed` |
| `media_qualification.decision` | `eligible` |
| `media_qualification.reasons` / `.blockers` | empty / empty |
| `storage_admission` / `pool_approval` | `not_granted` / `not_granted` |

The verdict carries **exactly one** reason code. There is no second
reason, no hidden blocker and no blocked requirement:

| # | Reason code | Underlying observation | Evidence provenance |
|---|---|---|---|
| 1 | `mandatory_observation_missing` | "`scsi.pending_defect_count` was not observed at both points of the scan" | `comparisons[2]`: `kind pending-defect-gauge`, `mandatory true`, `baseline_status unavailable`, `final_status unavailable`, `relation unknown`, no `baseline_value` and no `final_value` |

The verdict does **not** say the disk failed. It says a mandatory
gauge — the device's own pending-defect count — was unavailable at both
ends, so the policy's required evidence set was not complete and the
profile must fail closed rather than report `PASS`:

* all seven `media_qualification.requirements` are `satisfied`
  (`stable_physical_identity`, `operator_maintenance_authority`,
  `verified_read_only_descriptor`, `appropriate_reservation`,
  `no_known_active_conflict`, `operational_isolation`,
  `residual_findings_preserved`);
* `decision eligible` means the admission decision that *permitted* the
  read was `eligible`, and `storage_admission not_granted` means the
  operation granted **no** storage admission — nothing was returned to
  service;
* the six other mandatory comparisons are `unchanged` with the device
  reporting `health pass`.

## Independent engineering assessment of the physical medium

This is an assessment of the evidence, not a new verdict, and it does not
replace the receipt's `INCOMPLETE`.

1. **Surface integrity.** `900185481216` bytes of `900185481216`
   were read directly, contiguously from offset `0`, in `858484`
   transfers, `direct_io true`, and the checkpoint's terminal
   `covered_bytes` and `next_offset` both equal the capacity. There is no
   unread region and no short read.
2. **No media error was observed.** `scsi.read_uncorrected` and
   `scsi.verify_uncorrected` are `0 → 0`; `scsi.grown_defect_count` is
   `2 → 2`; device health is `pass → pass`. Reading the entire surface
   produced **no** uncorrected read error and **no** new grown defect.
3. **Pre-existing non-medium error history.** `scsi.non_medium_errors`
   is `55887`, unchanged across the scan. It is a cumulative lifetime
   counter and its magnitude is large, but it did not grow during a full
   surface read and it counts non-medium conditions (transport, reset,
   invalid command class), not media defects. Its present meaning cannot
   be decomposed from the available observation, and it is **not**
   evidence of a media failure of this read.
4. **Transport.** Both SAS phys of both ports report `0` invalid dwords,
   `0` running disparity errors, `0` loss of dword synchronisation and
   `0` phy reset problems, unchanged: the link was clean for the whole
   pass.
5. **Thermal.** Peak `31 °C` against an approved `60 °C`, with all `122`
   observations available — a comfortable margin, no throttling evidence.
6. **What is unknown, and why it matters.** Pending-defect count is the
   device's own view of defects it has reallocated but not yet rewritten.
   It is the one mandatory gauge the drive refused to expose. That is an
   **unavailable device capability / missing observation**, not a media
   deficiency and not an evaluator defect: the evaluator read the field it
   was told to read, found it absent at both points, and correctly
   recorded `unknown` instead of inventing a `0`.
7. **Engineering conclusion.** On the evidence available, the medium shows
   **no** sign of surface degradation: a full 900 GB direct read with zero
   uncorrected errors, no new grown defects, healthy device state, clean
   transport counters and a wide thermal margin. The drive is a
   *plausible* candidate for reuse, but this operation cannot qualify it:
   `INCOMPLETE` is the honest verdict, `PASS` would overstate the evidence,
   and `FAIL` would invent a deficiency that was not observed.

## What `INCOMPLETE` actually is

| Candidate cause | Established? | Basis |
|---|---|---|
| Actual media deficiencies | **No** | zero uncorrected read/verify errors, no new grown defect, health `pass`, clean phy counters, full coverage |
| Unavailable device capability | **Yes, this is the cause** | `scsi.pending_defect_count` was not reported by the device at baseline or at final |
| Observation failure of the reader | **No** | all `122` thermal samples and all `14` other comparisons were observed; coverage, transfers and timing are complete; the reader reached the end of the surface |
| Evaluator limitation / defect | **Not established, and not investigated** | the evaluator behaved exactly as `sas-used-v1` requires for an absent mandatory gauge; no evaluator change was made in this operation |

`INCOMPLETE` therefore means: *the read succeeded, the medium showed no error, and
one mandatory device-provided gauge was unavailable, so the profile's evidence
set was incomplete.*

## Read errors and failed offsets

* **Failed offsets: none.** No offset is named as failed anywhere in the
  receipt, the checkpoint or the progress sample; coverage is contiguous
  from `0` to capacity, so there is no hole where a transfer failed.
* **Read errors: not observed.** The transfer-level `read_errors` field is
  empty — an unavailable value, not a zero — while the device-level
  counters that would reveal a media read failure (`scsi.read_uncorrected`,
  `scsi.verify_uncorrected`) are `0` at both ends of the scan.
* The single missing mandatory observation is a **gauge that was not
  reported**, not a counter that moved.

## Worker custody and reservation settlement

| Question | Observation |
|---|---|
| Is the worker gone? | Yes. `ps -p 64546` finds no process (exit `1`); `systemctl is-active` of the unit answers `inactive`; `ActiveState=inactive`, `SubState=dead`, `MainPID=0`, `InvocationID` empty. |
| Is the job terminal? | Yes. `job.json` `state=completed`, `terminal_at=2026-12-13T17:36:32Z`; `job.status` agrees and recovers the state *from the receipt*, not from an exit code. |
| Is custody settled? | Yes for the live sense: no process holds the device. `custody.json` remains as the immutable record of who held it (`pid 64546`, invocation `d7e1db4e…15c6`, pinned executable `d9a5fd83…`), which is what preserves the attribution; it is evidence, not an outstanding claim. |
| Is the reservation released? | Yes in the service's own accounting: `system.status` reports `active_job_count = 0` (it counts every job whose state is not terminal), and the job is terminal. The request record `requests/676cd143….json` remains with `claimed_at: ""`, i.e. the request identity is recorded and carries no live claim. |
| Did anything start a new operation? | No. `job_count` is still `3`, `device_count` `15`, `findings` empty, and no submission occurred. |

## Limitations of this assessment

1. `publication_digest` is historically absent from this receipt; the
   terminal checkpoint is therefore corroborated by content agreement, not
   by a published digest (W1.6).
2. The pre-existing periodic `covered_bytes` / `next_offset` discrepancy
   remains unresolved because the intermediate checkpoint bodies were
   overwritten in place.
3. `media_qualification.findings` records that the fdinfo of descriptors
   `0..N` of process `1` could not be read, i.e. the descriptor inventory of
   PID 1 was not fully enumerable. That is a real observability limitation
   of the host, recorded by the worker, and `operational_isolation` is
   nevertheless `satisfied`.
4. This assessment is of the **receipt's** evidence. It cannot examine the
   medium again, and no new physical operation was performed.

## Exported records for operator review

The **complete original** terminal receipt is exported byte-for-byte, not
summarised, so the operator can review every observation:

| Exported file (this bundle) | Source on the host | SHA-256 |
|---|---|---|
| `receipts/job-20261213T153619Z-0001-terminal.json` | `/var/lib/ironkeeper/jobs/job-20261213T153619Z-0001/terminal.json` | `09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a` |
| `receipts/job-20261213T153619Z-0001-attestation.report.json` | the `attestation.report` JSON-RPC response from `/run/ironkeeper/control.sock` | `5a897a5888cf268eeace3a7d8a4e55e897569c70cc4b0f62c96f182a24630a40` |

The two files are the same document in two forms: the exported receipt's
digest equals the digest the host computes over
`/var/lib/ironkeeper/jobs/job-20261213T153619Z-0001/terminal.json`, and the
RPC response carries that same document as its `result`. The receipt on the
host was not modified, re-serialised or re-written to produce either copy.

The export contains real device identifiers (`naa.5000c50059ad07db`,
`6XS362L10000B2399EB6`) and real SMART counters. It is exported because the
operator asked for the complete receipt for review, and it is confined to
this ACT's evidence bundle.
