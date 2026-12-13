# C1 — the acceptance campaign and the durability oracle

ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01-C1
Observed 2026-12-13 on `root@192.168.50.201` (Linux 7.0.2-6-pve, x86_64),
fixture device `loop4` (`7:4`, registration `50`, 2 GiB), scope
`media_qualification`, `irk-media-qualification-policy-1`, `allow_wake=true`.

Source: HEAD `9f0f3f4` plus this ACT's changeset (per-provider table,
`publishExclusive` atomic publication, seam-gated pacing forwarded to the
worker unit). Instrumented build digest
`00fc4f5c97733a3f6c52e0c008517d647af7648ba0714559cab402d77f476473`.

## 0. What unblocked admission — the cause the per-provider table named

The refusal's three unresolved providers were `zfs_residual_label`,
`lvm_residual` and `md_residual`, all `unsupported`. The unit gives the worker
`IRONKEEPER_STATE_ROOT=<deployment state root>`; the residual probe resolves
its **qualification authority** at
`<state root>/qualification/residual-detectors.record`. The fixture
deployment's state root carried no such record, so the authority was empty and
the three detectors stayed unqualified. The guard failed closed exactly as it
must; the missing artefact was the deployment's own qualification record.

Remedy: the record the same host established under the production root
(libblkid 2.41.5, dated 16-Jun-2026, flag values 480/4/0, entries bound to
sha256 evidence digests) was provisioned into the campaign deployment's state
root at `/var/lib/irk-c1/state/qualification/residual-detectors.record`.
Nothing in the assessment, the guard, the containment or the reservation was
changed, and no detector was declared qualified by this ACT: the record is the
deployment's evidence, and a record whose configuration does not match is
still refused by the loader.

## 1. The durability oracle — one admitted native scan across a restart and a crash

Artifacts: [`durability-scan-receipt-job-20261213T131811Z-0001.json`](durability-scan-receipt-job-20261213T131811Z-0001.json),
[`campaign-step-log.txt`](campaign-step-log.txt)

| step | event | observation |
| --- | --- | --- |
| 0 | submit `media_qualification` for `7:4` | `job-20261213T131811Z-0001` accepted |
| 1 | scan runs | checkpoint sequence 1; worker unit `ironkeeper-job-20261213T131811Z-0001.service`, invocation `cdb5f75a93c643828defe45497fdf909` |
| 2 | graceful restart: `SIGTERM` of the control-plane main process (`pid 4159560`), then restart | checkpoint **sequence 2**: the worker kept reading and publishing |
| 3 | crash: `SIGKILL` of the control-plane main process (`pid 4159757`); control plane confirmed dead; then restart | checkpoint **sequence 3**; the same worker invocation |
| 4 | duplicate submission while active | refused: *"a physical operation is already active … (the job job-20261213T131811Z-0001 is running)"* |
| 5 | terminal | receipt published |

Authoritative documents for the same job:

* `checkpoint.json` at `13:19:14Z`: `sequence 3`, `stage SCANNING`,
  `coverage.covered_bytes 1561329664`, worker
  `unit ironkeeper-job-… service`, `invocation_id cdb5f75a…`,
  `pid 4159597`, `start_ticks 48100909`.
* `worker.json`: the same unit, invocation, boot id
  `b5665439-6b2f-461d-98ab-82d09852e409`, pinned executable digest
  `00fc4f5c…`.
* Terminal receipt: `admission_decision eligible`, media decision `eligible`,
  `coverage 2147483648 of 2147483648`, `complete true`,
  `transfers 2048`, `direct_io true`, and 13 per-provider rows.

**The oracle passes**: one admitted native scan read the whole fixture surface
through the held descriptor, and the same worker invocation continued to
publish checkpoints across both a graceful control-plane restart and a
`SIGKILL` of the control-plane main process.

The receipt's verdict is `INCOMPLETE` for a reason that is not a durability
failure and is recorded here rather than glossed over: the seven reasons are
`mandatory_observation_missing` for `device_reported_health` and the
`scsi.*` counters. A loop fixture publishes no SCSI health, so the *device
verdict* cannot be complete. That is the fixture's property, not the
supervision's.


## 2. Cancellation, restart, no replay

Artifacts: [`cancelled-receipt-job-20261213T132121Z-0001.json`](cancelled-receipt-job-20261213T132121Z-0001.json),
[`campaign-cancel-restart-log.txt`](campaign-cancel-restart-log.txt)

| step | event | observation |
| --- | --- | --- |
| 6 | submit, then cancel | `job-20261213T132121Z-0001`, admitted; checkpoint `sequence 1`, `covered 1048576`, `stage SCANNING`; worker invocation `0381e08e0e6b4eb9b3fa80ee315be737`; cancellation accepted |
| 6 | terminal | receipt `verdict CANCELLED`, `stage TERMINAL`, `coverage 54525952 of 2147483648`, `complete false`, `transfers 52`, reasons `['cancelled']`, admission `eligible` |
| 7 | graceful control-plane restart | job state unchanged; checkpoint unchanged (`sequence 1`, `1048576`); terminal receipt digest unchanged (`d87f2d54…`); worker invocation unchanged (`0381e08e…`) |

**The cancellation receipt keeps the coverage the reader achieved and claims
no more** (52 MiB of 2 GiB), and the restart replays nothing: the checkpoint
does not advance, the receipt digest is identical, and no second worker exists
for the job. The job's *state* is `failed` while the *receipt verdict* is
`CANCELLED`; the two are different facts and are reported separately.

## 3. One step that did not run, and why it is recorded

An earlier attempt (`job-20261213T132005Z-0001`) was refused at its **initial**
collection with *"the collection read the environment of the host while its
view of the host was restricted"* and `1 unresolved provider(s)`. The cause was
the campaign harness itself: its polling processes exited while the worker
enumerated `/proc/*/ns/mnt`, so the mount-namespace provider reported `partial`
and the guard failed closed. The step was rerun with no orchestration work
inside the observation window and admitted on the first attempt. This is an
environmental race in the observation, honestly recorded — not a product
failure and not a pass.

## 4. Known harness defect in the step log

`campaign-step-log.txt` prints `covered=None` and an empty worker unit: the
harness read `checkpoint.json` with the wrong member names
(`covered_bytes` instead of `coverage.covered_bytes`, and a `worker_unit`
member the job record does not have). The **sequence numbers in that log are
real**, and every byte count, unit and invocation in this document was read
afterwards from the authoritative documents themselves. The harness was not
retro-edited.

## 5. Deployment gate

Deployment follows only because the oracle above passed. No physical disk
authorization was requested, no physical device was opened, and the
maintenance scope that named the fixture device is restored to the operator's
own document after the campaign.
