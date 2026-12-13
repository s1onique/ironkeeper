# ACT-IRONKEEPER-M2-SERVICE-FIRST-PHYSICAL-READ-01 — terminal account

Terminal disposition: **`IRONKEEPER_READY_OPERATOR_APPROVAL_REQUIRED`**

The service is commissioned, the native backend is live and the fixture
witnesses are green. The physical SAS campaign did **not** start: the operator
authorization it requires was not granted — the approval request was answered
with AMENDMENT-01 (durable service-owned attestation jobs) — and the amendment
makes its own durability acceptance a precondition of the physical launch.
Nothing on the candidate was opened, read or written.

## 1. Exact deployed source and executable identity

```
branch           act/ironkeeper-device-ownership-safety-01
entry HEAD       74d03f10211e622123b48825570eeecad7af17d4 (preserved)
correction       0da90ccce7d77a9addc7bad1e07c2ffc1149fc47
evidence         c148739 (step 2 witness), this document
deployed binary  /usr/local/bin/ironkeeper  mode 0755
sha256           df8e2502b7387325cc67949e36b44cda8da8cc4dbb20bb242a15e6a114a043ee
service reports  source.commit 0da90ccce7d77a9addc7bad1e07c2ffc1149fc47
                 source.version 0.1.0-dev   build_variant production
                 executable.digest df8e2502b7387325  failure ""
built with       nim c -d:release --opt:speed --mm:orc
                   -d:ironkeeperSourceCommit=0da90cc… -d:ironkeeperBlkid
                   --passC:-D_GNU_SOURCE --passC:-pthread
                   --passL:-pthread --passL:-lblkid
```

The commit is a compiled-in build input; the digest is computed over the bytes
of the running executable. No test seam is present in the shipped artefact:
zero occurrences of `IRONKEEPER_FIXTURE_AUTHORITY` and zero of
`IRONKEEPER_SYSROOT`-class overrides.

## 2. Native backend status

```
linkage (new)    libblkid.so.1 => /lib/x86_64-linux-gnu/libblkid.so.1
writing ifaces   none (no blkid_do_wipe / blkid_wipe_all reference)
linkage (before) the previously deployed binary resolved NO libblkid at all
                 and carried no blkid symbol: that was the commissioning defect
```

The residual-signature backend is therefore **live** in the shipped artefact.
The earlier libblkid crash was not suppressed and was not reported as negative
signature evidence; it was fixed at the boundary it belonged to by the
predecessor commit and the backend is now linked and exercised.

## 3. Fixture progress and cancellation verdict

Service-owned worker, reached **only** through the Unix socket of a separate
fixture instance (testing build of the same commit, sha256 `2281748e…`):

| job | device | coverage | transfers | verdict |
| --- | --- | --- | --- | --- |
| `job-20261213T114900Z-0002` | 7:4, 64 MiB | 67108864 / 67108864, complete | 64 direct I/O | INCOMPLETE |
| `job-20261213T114936Z-0001` | 7:5, 8 GiB | 8589934592 / 8589934592, complete | 8192 direct I/O | INCOMPLETE |
| `job-20261213T115004Z-0003` | 7:5, 8 GiB | **27262976** / 8589934592, cancelled | 26 direct I/O | CANCELLED |

The guard really admitted: the media policy it produced while holding the
verified descriptor and the admission reservation reports `eligible` with every
requirement satisfied, and `storage_admission`/`pool_approval` remain
`not_granted`. The completed operations return `INCOMPLETE` with
`mandatory_observation_missing` for the SMART observations, because a loop
fixture reports no health counters — a truthful verdict, not a pass. While the

## 4. Actual operator authorization

**None was granted for the candidate.** The request below was put to the
operator and was answered with AMENDMENT-01 instead of an approval:

```
device           naa.5000c50059ad07db / serial 6XS362L10000B2399EB6
device number    8:144        registration 18
capacity         900185481216 bytes (1758174768 sectors of 512)
operation        media_qualification
policy           irk-media-qualification-policy-1   profile sas-used-v1
exclusion        kernel-exclusive-claim
duration         up to eight hours, read-only, allow_wake
```

Live revalidation performed before asking: `/sys/block/sdj/dev` = `8:144`,
`diskseq` = `18`, `size` = 1758174768, udev `ID_WWN` = `0x5000c50059ad07db`,
`ID_SCSI_SERIAL` = `6XS362L10000B2399EB6`; no mount, no swap, no holders, no
slaves, no `/etc/fstab` entry, no `/etc/pve` reference, no kernel target, no
export. The candidate is unchanged and idle.

No maintenance-scope document was written for `8:144`/`18`. The live document
still names the expired fixture scope (`7:3`/`37`, window ended
`2026-12-13T07:02:37Z`), which covers neither the candidate nor the operation.

## 5. Physical job identity

**None.** No `attestation.prepare` and no `attestation.start` was issued against
the candidate, so there is no physical job id, no worker unit and no receipt.
The only jobs in the deployed registry are the two historical synthetic
witness records from the predecessor ACT (`job-20260101T000000Z-9001/9002`),
both terminal.

## 6. Current bytes read, throughput, temperature and ETA

Physical campaign: **not applicable — it never started.**

Fixtures, for completeness: 8 GiB completed at ~1.0 GB/s measured by the
publisher (1048576000 bytes/s in the first snapshot), 64 MiB completed in
64 direct-I/O transfers, and the cancelled operation retained 27262976 bytes
after 26 transfers. Temperature is published as unavailable
(`temperature_celsius: ""`, `temperature_status:
observed_periodically_in_receipt`) because a loop fixture exposes no sensor;
no value was invented. The physical profile would have observed the device's
own temperature at the incumbent 60-second interval against the approved
60 °C limit derived from `scsi.temperature_trip` less the five-degree margin.

## 7. Dashboard URL

```
http://127.0.0.1:9187/            deployed service (commit 0da90cc, production)
http://127.0.0.1:9188/            fixture instance used for the witness (stopped)
```

`/api/v1/status` answers 200 on the deployed instance; RPC is the control socket
`/run/ironkeeper/control.sock`. The dashboard and the job RPC read the same
`jobView` document, so they cannot disagree about a job.

## 8. Exact remaining blocker

1. **Operator authorization for the candidate**, as stated in §4. Without it no
   authority document may be materialized and the guard would refuse the
   submission — correctly.
2. **AMENDMENT-01 durability acceptance**, which the amendment itself makes a
   precondition of A6: `CONTROL_PLANE_RESTART_SURVIVAL`,
   `CONTROL_PLANE_CRASH_SURVIVAL`, `JOB_IDENTITY_CONSERVATION`,
   `WORKER_IDENTITY_CONSERVATION`, `COVERAGE_CONTINUITY`,
   `DURABLE_CHECKPOINT_PUBLICATION`, `DUPLICATE_WORKER_PREVENTION`. At `0da90cc`
   workers are fork/exec children inside the control plane's cgroup
   (`deploy/ironkeeper.service` uses `KillMode=mixed`), there is no
   `ironkeeper-jobs.slice`, no per-job unit and no systemd invocation identity,
   the worker executable is not pinned or content-addressed, `progress.json` is
   renamed without `fsync` and carries no checkpoint contract, and
   reconciliation uses pid plus kernel start ticks only. The gap analysis with
   file-level references and the bounded implementation shape is
   `amendment-01-durability-gap.md` in this directory.

Neither blocker may be fabricated away, and the amendment's acceptance
conditions were not claimed.

## 9. What was corrected, preserved and not done

Corrected in `0da90cc` (bounded, with a regression witness and a demonstrated
non-vacuity): the durable job record is published **before** a worker exists;
the worker establishes its custody identity (`custody.json`: job, pid, kernel
start ticks, manifest, executable, source commit) before it acquires the guard
and refuses a job another worker holds; a failed terminal publication can never
produce a `succeeded` state, and a refused second publication never rewrites
the state an immutable receipt publishes. The authority snapshot is conserved
unchanged and admission stays bound to the **live** authority, so revocation
remains effective.

Preserved: the entry HEAD, every predecessor commit, the deployed unit, the
operator's maintenance document (conserved at
`/root/maintenance-scope.operator-backup.json` during the witness and restored
byte-for-byte), the deployed service's registry, and the candidate's medium.

Not done, deliberately: no write, format, discard, signature erasure, firmware
operation, storage reconfiguration or pool creation; no new scanner, daemon,
dashboard or qualification framework; no arm64 qualification; no mutation
campaign; no automatic scan replay; and no half-finished migration of the
control plane to independent worker units while a campaign is pending.
