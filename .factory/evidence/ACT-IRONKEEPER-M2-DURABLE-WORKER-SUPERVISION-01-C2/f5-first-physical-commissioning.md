# F5 — First physical SAS commissioning (operator decision and result)

ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01-C2 — FINALIZATION
Observed 2026-12-13 on `root@192.168.50.201` (Linux 7.0.2-6-pve, x86_64).
No new ACT was opened; this record closes the F4 handoff under the operator
decision. No fixture campaign, no scope expansion.

## Operator decision (recorded 2026-12-13)

1. **Alternative recovery witness — ACCEPTED.** The F2
   historical-evidence reconciliation qualification is accepted as the
   recovery witness for initial read-only physical commissioning. The
   original final-subject live **Witness C remains outstanding** in the
   parallel product-qualification workstream. It is **not** marked PASS and
   nothing here establishes a live Witness C.
2. **ADR-0018 — APPROVED for activation** under its existing device-scoped
   isolation and managed-host trust model. Every ownership, reservation,
   identity, maintenance and fail-closed requirement is preserved unchanged.
3. **Fresh eight-hour read-only `media_qualification` AUTHORIZED** for
   `naa.5000c50059ad07db` / serial `6XS362L10000B2399EB6` /
   `IBM-ESXS ST9900805SS` / `900185481216` bytes, last observed key `8:144`,
   last observed registration `18`, profile `sas-used-v1`, policy
   `irk-media-qualification-policy-1`, exclusion
   `kernel-exclusive-claim`, maximum temperature `60 °C`.
4. **Explicit wake PERMITTED:** `allow_wake=true`.

## Revalidation immediately before submission (2026-12-13T15:36:19Z)

| fact | observation |
| --- | --- |
| WWN alias | `/dev/disk/by-id/wwn-0x5000c50059ad07db` → `/dev/sdj` |
| canonical device number | `/sys/block/sdj/dev` = `8:144` |
| registration | `/sys/block/sdj/diskseq` = `18`; `/dev/disk/by-diskseq/18` → `sdj` |
| capacity | `1758174768` sectors = `900185481216` bytes |
| unit serial (udev) | `6XS362L10000B2399EB6` |
| model / vendor | `ST9900805SS` / `IBM-ESXS` |
| holders / slaves | both empty |
| mount / swap | no `mountinfo` reference; `/proc/swaps` header only |
| device-mapper / ZFS / PVE | `dmsetup`: none; no `zpool` member; no `/etc/pve` reference |
| deployed executable | `/usr/local/bin/ironkeeper` sha256 `d9a5fd83cd23c7e7e099f4481849b2728d4a511e0f88c061d9e3e373974ee948` |
| source identity | `d516ba29cc6fb11148dfc99a146363e157277fd1` (recorded in the job plan) |
| control socket | `/run/ironkeeper/control.sock`, `srw-------` root:root |
| service | `active`, pid `56454`; inventory observed `2026-12-13T15:35:31Z`, `inventory_complete: true`, 15 devices |
| device view | `key 8:144`, `registration 18`, `wwn naa.5000c50059ad07db`, `capacity 900185481216`, `identity_confidence authoritative` |
| active jobs before submission | `active_job_count: 0` |
| incumbent authority | `maintenance-scope.json` sha256 `c93abb4e…bb16`, `surface_read`, window `2026-12-12T01:35:37Z..05:35:37Z` — **expired**, not reused |

## The fresh maintenance authority (materialized, 2026-12-13T15:36:03Z)

`/etc/ironkeeper/maintenance-scope.json`, mode `0600 root:root`, sha256
`868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781`:

```json
{
  "schema_version": "2",
  "subject_key": "8:144",
  "registration": "18",
  "operations": ["media_qualification"],
  "policy_version": "irk-media-qualification-policy-1",
  "issued_at": "2026-12-13T15:36:03Z",
  "starts_at": "2026-12-13T15:36:03Z",
  "expires_at": "2026-12-13T23:36:03Z",
  "exclusion_mechanism": "kernel-exclusive-claim",
  "operator": "operator-first-physical-sas-commissioning",
  "reason": "operator-authorized eight-hour read-only media qualification of naa.5000c50059ad07db (IBM-ESXS ST9900805SS, serial 6XS362L10000B2399EB6) at device 8:144 registration 18; ADR-0018 approved"
}
```

The incumbent document was **preserved**, not edited in place:
`/etc/ironkeeper/maintenance-scope.json.pre-first-physical-2026-12-13T15:36:03Z`
(sha256 `c93abb4e…bb16`). The new document was validated by the strict reader
and the incumbent maintenance boundary at submission.

## The single submission

Exactly **one** operation was submitted, through the production socket
`/run/ironkeeper/control.sock` (JSON-RPC `attestation.start`, device `8:144`,
operation `media_qualification`, profile `sas-used-v1`, authorization
`maintenance-scope.json`, `allow_wake: true`). No retry, no second
submission, no guard bypass.

**Admitted.** Answer `result.job_id = job-20261213T153619Z-0001`,
`result.state = accepted`, plan bound to the device identity above, authority
digest `868c96cb…9781` and window `…15:36:03Z..23:36:03Z`.

| fact | observation |
| --- | --- |
| Job ID | `job-20261213T153619Z-0001` |
| worker unit | `ironkeeper-job-20261213T153619Z-0001.service` (transient, `/run/systemd/transient/`, slice `ironkeeper-jobs.slice`) |
| InvocationID | `d7e1db4e91b0458498a12d1a3b0615c6` |
| unit state | `active` / `running`, MainPID `64546`, boot `b5665439-6b2f-461d-98ab-82d09852e409` |
| supervision | systemd (`supervised_by: systemd`); service pid `56454`; custody records worker pid `64546`, start ticks `48929688` |
| pinned executable | `/var/lib/ironkeeper/executables/d9a5fd83…ee948/ironkeeper`; pinned = running digest `d9a5fd83…ee948` |
| worker command | `…/ironkeeper service-worker --job /var/lib/ironkeeper/jobs/job-20261213T153619Z-0001` |

## Genuine non-zero increasing coverage (sampled from `job.status`)

```text
15:36:29Z  1,048,576      58,254,222 B/s   remaining 15452 s  SCANNING
15:36:39Z  1,261,436,928 125,854,228 B/s   remaining  7142 s  SCANNING
15:36:59Z  4,587,520,000 152,718,798 B/s   remaining  5864 s  SCANNING
15:37:20Z  7,929,331,712 158,428,206 B/s   remaining  5631 s  SCANNING
15:37:57Z 13,754,171,392 157,303,788 B/s   remaining  5635 s  SCANNING
15:38:28Z 19,188,940,800 156,704,538 B/s   remaining  5622 s  SCANNING
15:38:38Z 20,849,885,184 157,406,330 B/s   remaining  5586 s  SCANNING
```

Sample at 15:38:38Z: **2.32 %** of `900185481216` bytes, `read_errors` empty,
`admission_state: decided_by_the_worker`, `execution_state: running`.

## Durable checkpoint (acknowledged, advancing)

`/var/lib/ironkeeper/jobs/job-20261213T153619Z-0001/checkpoint.json`
(sha256 at the sample `fc6170affdf92cd0acd2cc9147995dee49e8478b52f023741271272613c0d5b2`):

| fact | observation |
| --- | --- |
| sequence | `5` (monotonic; earlier sample `4`) |
| durable covered bytes | `20,012,072,960` (`contiguous_from 0`, `complete false`) |
| coverage source | `periodic_progress` |
| stage / observed_at | `SCANNING` / `2026-12-13T15:38:33Z` |
| geometry | alignment `4096`, `alignment_observed true`, `next_offset 15426650112` |
| identity binding | device `8:144`, registration `18`, boot `b5665439-…`, capacity `900185481216`, manifest digest `7d07bd7c…2c46`, authority digest `868c96cb…9781`, worker invocation `d7e1db4e…15c6` |

The checkpoint is published through a temporary file in the job directory with
the file and its directory synchronised before the publication is reported
complete (ADR-0019). During the run the terminal receipt's
`checkpoint_publication` acknowledgement has not been published yet, because
the worker owns the operation and the run is still live.

## Throughput, temperature and estimate

* **Measured throughput:** `157,406,330 B/s` ≈ `157.4 MB/s` (≈ `150 MiB/s`) at
  the 15:38:38Z sample; the series is stable in the 155–159 MB/s band.
* **Temperature:** **not published during the run.** The progress snapshot
  carries `temperature_celsius: ""` with
  `temperature_status: observed_periodically_in_receipt`: the worker observes
  the medium's temperature on the incumbent schedule and publishes it in the
  terminal receipt, and the transfer boundary carries no thermal observation.
  No value is invented and none is read by an extra device operation.
* **Estimated completion:** `2026-12-13T17:11:48Z` (derived from the measured
  coverage and throughput: 5586 s remaining at 15:38:38Z). The worker owns the
  estimate and re-derives it at every published snapshot.

## Dashboard visibility

* Service listens on loopback only: `LISTEN 127.0.0.1:9187` (pid 56454).
* `GET http://127.0.0.1:9187/` → `200` (dashboard document, 11330 bytes), which
  fetches `api/v1/status`, `api/v1/devices` and `api/v1/jobs`.
* `GET http://127.0.0.1:9187/api/v1/jobs` → `200` and carries
  `job-20261213T153619Z-0001`, `state: running`,
  `operation: media_qualification`, live `progress` (bytes read, throughput,
  remaining seconds, stage `SCANNING`).
* Reachable from the workstation through
  `ssh -L 9187:127.0.0.1:9187 root@192.168.50.201`, then
  `http://127.0.0.1:9187/`.

## Exact cancellation procedure

Through the production control plane (preferred; the service verifies the
unit's InvocationID before signalling, and the worker stops at its next
transfer boundary keeping the coverage it achieved):

```bash
ssh root@192.168.50.201 'python3 - <<PY'
import json, socket
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.settimeout(30)
s.connect("/run/ironkeeper/control.sock")
s.sendall((json.dumps({"jsonrpc": "2.0", "id": 1, "method": "job.cancel",
                       "params": {"job_id": "job-20261213T153619Z-0001"}}) + "\n").encode())
data = b""
while not data.endswith(b"\n"):
    chunk = s.recv(65536)
    if not chunk:
        break
    data += chunk
s.close()
print(data.decode())
PY'
```

The job state is changed only by the terminal receipt the worker publishes (or
by supervision when the worker is gone without one): cancellation is not
success and the coverage it keeps is the coverage the reader achieved.

## Boundary

* Read-only only: no format, discard, signature erasure, firmware operation,
  storage admission, pool creation or other physical-device operation.
* Submission is not admission: admission was decided by the worker immediately
  before it acquired the device, and the guard's fail-closed semantics are
  unchanged.
* The persistent worker owns the operation; this record does not wait for full
  completion and claims no terminal verdict.
* No live Witness C PASS and no `GO_OWNERSHIP_SAFETY` are claimed.
