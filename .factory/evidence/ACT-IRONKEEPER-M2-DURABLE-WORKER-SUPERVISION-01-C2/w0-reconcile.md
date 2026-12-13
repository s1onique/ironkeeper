# C2 continuation — W0 reconcile and conserve

ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01-C2 — CONTINUATION-01
Observed 2026-12-13 on `root@192.168.50.201` (Linux 7.0.2-6-pve, x86_64).

## 1. Source identity and the conserved predecessor work

| fact | observation |
| --- | --- |
| branch | `act/ironkeeper-device-ownership-safety-01` |
| entry HEAD | `fd1b6ba8c0759a2d3ef9857f504ccff7758318bf` (unchanged) |
| dirty paths | exactly the nine authorized predecessor paths, no untracked file |

```
 M src/ironkeeper/service/atomic.nim                 10 +  1 -
 M src/ironkeeper/service/checkpoint.nim             44 +  0 -
 M src/ironkeeper/service/jobs.nim                   13 +  0 -
 M src/ironkeeper/service/operations.nim             21 +  2 -
 M src/ironkeeper/service/pinning.nim               102 + 43 -
 M src/ironkeeper/service/units.nim                  41 +  4 -
 M src/ironkeeper/service/worker.nim                351 + 45 -
 M src/ironkeeper/storage/attestation/surface.nim    28 +  4 -
 M tests/unit/service_durability_tests.nim          439 +  4 -
```

Nothing was reset, stashed or discarded. The predecessor campaign logs and
receipts are untouched and their digests are unchanged:

```
e584f10bbc78101bbe34beb92d33e4abd021d3375cf51e7a2a4ebc72ebc7cd0c  durability-scan-receipt-job-20261213T131811Z-0001.json
d87f2d54c07ec86998db6c02409906d538db73d6e50d781bcf7c3285215d2f1e  cancelled-receipt-job-20261213T132121Z-0001.json
959a98e8c93928b80d89150b16131dfd3cc89b9a54f8791da2cc687346758acf  refusal-receipt-job-20261213T131258Z-0001.json
0bf136a1e41ec7fb6c1862ec8f366650371dfde4a02b15154a10351aae845170  campaign-step-log.txt
1da555ebe6780339c0bd4b7353d4a237eb895ccd8ec653055fbcad8c7f13776b  campaign-cancel-restart-log.txt
```

The C1 state root on the laboratory still holds all six job directories and
their terminal receipts (`/var/lib/irk-c1/state/jobs/…`), and the C2 fixture
state root holds its three job directories, the pinned executable and the
provisioned detector-qualification record — the accepted predecessor evidence
is conserved, not re-run.

## 2. Nothing is running that could be confused with the new work

| check | observation |
| --- | --- |
| running transient workers | `systemctl list-units 'ironkeeper-job-*' --state=running` → empty (every historical job unit is `failed`, none `active`) |
| queued systemd jobs | `systemctl list-jobs` → “No jobs running.” |
| physical candidate | `/sys/block/sdj/holders` empty, `fuser -v /dev/sdj` empty, no `/proc/*/fd` reference to `sdj` |
| reservations | `/var/lib/ironkeeper/run/ironkeeper/locks/` holds `device-7-0`, `device-7-3`, `device-7-4`, `device-7-5` only — no lock for `device-8-144` |
| load | 0.83 — the only CPU consumers are the two Proxmox guests (`kvm -id 200/201`), not Ironkeeper |
| production | `ironkeeper.service` still serves the C1 executable (pid 4165384, port 9187) |

The one C2-owned process is the fixture control plane
(`/opt/irk-c2/ironkeeper-fixture`, digest `757d9246…`, pid 2081, 0.1 % CPU).
It owns no device: it reconciles the interrupted job
`job-20261213T135504Z-0001` in place, rewriting that job's mutable `job.json`
about every 24 s (`updated_at` 14:21:06Z → 14:21:30Z) with the same
`state: recovery_required`. That is a control-plane record rewrite, not a
worker and not a physical operation. Six further fixture control planes from
earlier ACTs (`act02` ×4, `irk-v4`, `irk-head`) are idle (`0:02` CPU each), hold
no device and were left exactly as found; they are not invocation-owned here.

## 3. Maintenance-authority reconciliation

Four documents exist in `/etc/ironkeeper`. Digests are the authority here, not
the file names — one of the names is misleading.

| document | sha256 | names | issued by |
| --- | --- | --- | --- |
| `maintenance-scope.json.saved` | `c93abb4ebd36fb86fa626b0b0d042a5daff8ebf10b8ae860ac406f2195e3bb16` | `8:144` / registration `18`, `surface_read`, `irk-ownership-policy-1`, window 2026-12-12T01:35:37Z..05:35:37Z | `m2lite-qualification`, “surface attestation qualification of the SAS candidate” |
| `maintenance-scope.json.c2-prev` | `425e90e385f2792df7c7c9880da6d63cc78e1fce27456e5894f1f540b903be26` | `7:3` / registration `37`, `media_qualification`, window 06:12:37Z..07:02:37Z | `act-m2lite-media-surface-integration`, “invocation-owned block fixture witness” |
| `maintenance-scope.c1-campaign.json` | `539957b5c0941258d8ca537536ee390e72f4c863990c70665da41fb8256328f2` | `7:4` / registration `50`, window 12:19:55Z..14:11:55Z | `act-durable-worker-supervision-01` (fixture) |
| `maintenance-scope.json` (installed) | `ee35aab70a1522affbe4d8cf18478ef4b69c2bba90623924dc0a56f242628be4` | `7:4` / registration `50`, window 13:52:51Z..15:22:51Z | `act-durable-worker-supervision-01-c2` (fixture) |

**Provenance.** `maintenance-scope.json.saved` has mtime 2026-12-12T06:20Z, so it
predates every fixture campaign on this host, and it is byte-identical to the
operator's own copy `/root/maintenance-scope.sdj.json` (same digest
`c93abb4e…`, mtime 06:21Z). Its subject `8:144` / registration `18` is the
physical SAS candidate, whose live identity is still exactly that (`lsblk`:
`sdj 8:144`, `ST9900805SS`, serial `6XS362L10000B2399EB6`, WWN
`0x5000c50059ad07db`). **`maintenance-scope.json.saved` is the original operator
authority, digest `c93abb4ebd36fb86fa626b0b0d042a5daff8ebf10b8ae860ac406f2195e3bb16`.**

**The misleading name is reconciled.** `/root/maintenance-scope.operator-backup.json`
(its twin `.act02.json`, and `.c2-prev`) carry digest `425e90e3…`, whose
`operator` field is `act-m2lite-media-surface-integration` and whose `reason` is
“invocation-owned block fixture witness” on loop `7:3`. Despite the file name it
is **fixture** authority from an earlier ACT, not operator authority; restoring
it at exit would leave fixture authority installed. It is therefore not the
restore source, and that is recorded here so the trap is not re-entered.

At exit: fixture operations stop first, then `maintenance-scope.json` is
restored byte-for-byte from `maintenance-scope.json.saved` (`c93abb4e…`). That
document's window expired at 2026-12-12T05:35:37Z, so restoring it reactivates
nothing; a fresh operator-issued window is requested separately.
