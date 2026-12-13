# W0 — reconcile and adopt the execution decision

ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01
Observed 2026-12-13 on `root@192.168.50.201` (Linux 7.0.2-6-pve, x86_64)
against the entry subject.

## 1. Source identity at entry

```
branch            act/ironkeeper-device-ownership-safety-01
HEAD              9069bc5e38f7fc0a67aca85adf02a6baff6edc55
tree              clean
predecessor       0da90ccce7d77a9addc7bad1e07c2ffc1149fc47 (preserved)
```

The predecessor commits and their evidence are untouched: this ACT adds
commits on top of `9069bc5` and modifies no existing evidence document.

## 2. Deployed executable and service state at entry

```
executable        /usr/local/bin/ironkeeper
sha256            df8e2502b7387325cc67949e36b44cda8da8cc4dbb20bb242a15e6a114a043ee
source commit    0da90ccce7d77a9addc7bad1e07c2ffc1149fc47
build            0.1.0-dev, production, native libblkid linked
service          ironkeeper.service: active (running), enabled
started          2026-12-13 14:47:31 MSK
InvocationID     8936e490fad5434eaae4ff67f701801d
MainPID          4098897
CGroup           /system.slice/ironkeeper.service (one task)
dashboard        http://127.0.0.1:9187/
control socket   /run/ironkeeper/control.sock
boot id          b5665439-6b2f-461d-98ab-82d09852e409
systemd          257 (257.13-1~deb13u1)
```

## 3. Job inventory at entry — no physical campaign is running

```
job-20260101T000000Z-9001  abandoned  worker 999999      (no receipt)
job-20260101T000000Z-9002  abandoned  worker 4059077     (no receipt)
```

Both are terminal (`abandoned`) records with no worker and no receipt. No
unit, no worker process and no device reservation is active. There is
therefore nothing to pre-empt before the control-plane service is changed,
and no physical campaign can be interrupted by this ACT.

## 4. The adopted architecture

Recorded in [ADR-0019](../../../docs/adr/0019-independent-durable-worker-supervision.md):

* `ironkeeper.service` remains the control plane (submission, records,
  evidence).
* One **independent transient systemd service per job**,
  `ironkeeper-job-<job>.service`, in the dedicated `ironkeeper-jobs.slice`.
* The worker is the existing `ironkeeper service-worker --job <directory>`
  entry point, submitted by `src/ironkeeper/service/units.nim` through
  `/usr/bin/systemd-run` with a structured argv (no shell, no caller-provided
  unit name, property, command or path).
* The worker unit has its own containment (`Restart=no`,
  `RuntimeMaxSec` from the maintenance authority, explicit hardening), no
  dependency on the control plane, and no weakened `KillMode` on either side.
* The existing filesystem-based job registry remains the record of the job,
  now extended with the unit, invocation and boot identity of its worker.

The gap analysis of AMENDMENT-01
(`../ACT-IRONKEEPER-M2-SERVICE-FIRST-PHYSICAL-READ-01/amendment-01-durability-gap.md`)
is reused as the statement of what was missing; this ACT implements it and
does not re-derive it.
