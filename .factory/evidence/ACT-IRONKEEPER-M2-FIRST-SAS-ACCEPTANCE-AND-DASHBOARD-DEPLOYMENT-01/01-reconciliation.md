# 01 — reconciliation of the actual physical operation (W0)

Observed on the laboratory host `root@192.168.50.201` between
`2026-12-13T16:31:00Z` and `2026-12-13T16:34:00Z` through the existing
Unix-socket control plane, the persistent evidence store and the
incumbent systemd state. Nothing was restarted, signalled, replaced or
opened: every command in this work item reads.

## Repository subject

| Item | Observed |
|---|---|
| Branch | `act/ironkeeper-device-ownership-safety-01` |
| HEAD | `8a20f589a258a9e95d7dd3081190291d8f318def` |
| Working tree | clean (`git status --porcelain` empty) |

## The deployed control plane (unchanged by this ACT)

`system.status` at `2026-12-13T16:30:54Z`:

| Field | Observed |
|---|---|
| `status` / `role` | `running` / `service` |
| `started_at` | `2026-12-13T15:20:24Z` (uptime 4230 s) |
| `source.commit` | `d516ba29cc6fb11148dfc99a146363e157277fd1` |
| `source.build_variant` | `production` |
| `executable.path` / `digest` | `/usr/local/bin/ironkeeper` / `d9a5fd83cd23c7e7e099f4481849b2728d4a511e0f88c061d9e3e373974ee948` |
| `inventory_complete` | `true`, observed `2026-12-13T16:29:55Z` |
| `device_count` / `job_count` / `active_job_count` | `15` / `3` / `1` |
| `findings` | empty |

`d516ba2` is the incumbent implementation the ACT names as currently
deployed. It is not the accepted dashboard subject and it was not
replaced in this work item.

## The physical operation

`job.status` for `job-20261213T153619Z-0001`:

| Field | Observed | Reconciles with the campaign identity |
|---|---|---|
| `state` | `running` | — |
| `state_reason` | `the worker is alive and published coverage` | — |
| `device.key` | `8:144` | yes |
| `device.wwn` | `naa.5000c50059ad07db` | yes |
| `device.serial` | `6XS362L10000B2399EB6` | yes |
| `device.model` | `ST9900805SS` | yes |
| `device.registration` | `18` | yes |
| `device.capacity_bytes` | `900185481216` | yes |
| `operation` / `profile` / `policy_version` | `media_qualification` / `sas-used-v1` / `irk-media-qualification-policy-1` | yes |
| `attempt` | `1` | — |
| `allow_wake` | `true` | the operator's explicit wake authorisation |
| `authority.digest` | `868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781` | the materialised maintenance document |
| `authority.expires_at` | `2026-12-13T23:36:03Z` | yes |
| `source.commit` | `d516ba29cc6fb11148dfc99a146363e157277fd1` | the incumbent build |
| `pinned_executable.digest` | `d9a5fd83…ee948` | equal to `executable.digest` |
| `supervision.unit` | `ironkeeper-job-20261213T153619Z-0001.service` | yes |
| `supervision.invocation_id` | `d7e1db4e91b0458498a12d1a3b0615c6` | yes |
| `supervision.worker_pid` / `start_ticks` | `64546` / `48929688` | — |
| `supervision.boot_id` | `b5665439-6b2f-461d-98ab-82d09852e409` | — |
| `created_at` | `2026-12-13T15:36:19Z` | yes |
| `terminal.published` | `false` (`terminal.json` does not exist) | — |

`systemctl show` of the worker unit at the same time:

```
ActiveState=active
SubState=running
InvocationID=d7e1db4e91b0458498a12d1a3b0615c6
MainPID=64546
ExecMainStartTimestamp=Sun 2026-12-13 18:36:19 MSK
ExecMainExitTimestamp=
Result=success
ExecMainCode=0
ExecMainStatus=0
```

The unit's own `ExecStart` names the pinned executable inside the state
directory
(`/var/lib/ironkeeper/executables/d9a5fd83…ee948/ironkeeper
service-worker --job /var/lib/ironkeeper/jobs/job-20261213T153619Z-0001`),
and the job record's `pinned_executable.path` is that same path, so the
executable actually running is the executable the job record pinned.
`Result=success` on a still-running transient unit is systemd's initial
value, not a terminal outcome, and `ExecMainExitTimestamp` is empty.

`attestation.report` for the job:

```json
{"jsonrpc": "2.0", "id": 1, "error": {"code": 1002,
 "message": "the job job-20261213T153619Z-0001 has published no terminal receipt",
 "data": "the file /var/lib/ironkeeper/jobs/job-20261213T153619Z-0001/terminal.json does not exist"}}
```

No terminal receipt exists. Nothing in this ACT constructed one.

## Live progress and durable checkpoint

Latest progress snapshot (`progress.json`, published
`2026-12-13T16:33:55Z`):

| Field | Observed |
|---|---|
| `stage` | `SCANNING` |
| `bytes_read` | `500971864064` of `900185481216` (`5500` basis points) |
| `bytes_per_second` | `145234999` |
| `elapsed_seconds` | `3449` |
| `remaining_seconds` | `2748` |
| `temperature_celsius` | empty, `temperature_status = observed_periodically_in_receipt` |
| `read_errors` | empty, `admission_state = decided_by_the_worker` |
| `execution_state` | `running` |

Latest durable checkpoint (`checkpoint.json`, `observed_at`
`2026-12-13T16:30:55Z`, sequence `109`):

| Field | Observed |
|---|---|
| `device` | key `8:144`, registration `18`, boot id `b5665439…e409`, capacity `900185481216` |
| `geometry` | `alignment_bytes 4096`, `alignment_observed true`, `next_offset 477496344576` |
| `coverage` | `contiguous_from 0`, `covered_bytes 477496344576`, `complete false` |
| `coverage_source` | `periodic_progress` |
| `stage` | `SCANNING` |
| `read_errors` | empty |
| `worker` | unit, invocation `d7e1db4e…15c6`, boot id, pid `64546`, start ticks `48929688` |
| `executable` | pinned path and digest `d9a5fd83…ee948` |
| `authority` | document `maintenance-scope.json`, digest `868c96cb…09781`, expiry `2026-12-13T23:36:03Z` |
| `baseline` | `manifest.json`, digest `7d07bd7c99c3630a09da513598a9ab5c5e89c99b7eff16f851eb903578482c46` |

In this sample `covered_bytes` equals `next_offset` exactly. The
periodic discrepancy the ACT asks about is **not reproduced** by the
evidence that survives: `checkpoint.json` is overwritten in place and
the per-job `attestation-job-20261213T153619Z-0001-8:144/` directory
holds a single `progress.json`, so the earlier checkpoint bodies no
longer exist. What can be established is that the surviving
checkpoint's own coverage and offset agree; the earlier discrepancy is
**unresolved, not refuted**, and cannot be reconstructed from the
preserved campaign evidence alone.

## Salient reconciliation findings

1. Job identity, worker invocation, boot identity, pinned executable,
   medium identity, registration, capacity and authority agree across
   the job record, the checkpoint, the custody record, the manifest, the
   submission record and the pin record. There is **one** physical
   operation, and it is the campaign this ACT names.
2. The operation is **still running and progressing**: coverage rose
   monotonically across the observations of this work item
   (`478860541952` at `16:31:05Z` → `500971864064` at `16:33:55Z`),
   while the measured rate stayed near `145` MB/s.
3. No terminal receipt exists, so no terminal media acceptance, no
   terminal checkpoint reconciliation and no deployment is admissible in
   this work item.
4. `temperature_celsius` and `read_errors` are published as **absent**
   during the run rather than as zero, and the snapshot states the
   reason. That is consistent with the incumbent worker's schedule (it
   publishes telemetry in the terminal receipt) and is not a defect
   observed here.
5. Nothing in this work item restarted the service, signalled the
   worker, replaced its executable, modified the maintenance authority,
   re-issued operator authority or opened the device.

## Consequence for the work items that follow

W1 (terminal evidence), W1.2..W1.6 (telemetry, thermal, checkpoint,
media verdict) and W3 (production deployment) are **deferred**: they
require a published terminal receipt, and W3 additionally requires the
worker to have terminated. W2 (native dashboard qualification) and W4
(fleet reconciliation) do not depend on the worker and were executed
while it ran; they are recorded in `03-native-dashboard-qualification.md`
and `05-fleet-readiness.md`.

