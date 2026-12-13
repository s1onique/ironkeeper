# Step 2 — minimal service-owned native fixture witness

ACT-IRONKEEPER-M2-SERVICE-FIRST-PHYSICAL-READ-01
Observed: 2026-12-13 on `root@192.168.50.201` (Linux 7.0.2-6-pve, x86_64)

## 1. The instance that produced it

```
source commit    0da90ccce7d77a9addc7bad1e07c2ffc1149fc47 (parent 74d03f1)
build            nim c -d:release --opt:speed --mm:orc
                   -d:ironkeeperTesting -d:ironkeeperTestSeams
                   -d:ironkeeperBlkid --passC:-D_GNU_SOURCE
                   --passC:-pthread --passL:-pthread --passL:-lblkid
                   -d:ironkeeperSourceCommit=0da90cc…
binary           /root/irk-act01/build/ironkeeper-fixture
sha256           2281748e83ea0fd85085eda6f4e751c5abceb2da634d9065acc7f22ace082eac
variant          testing (the production artefact is a different binary, df8e2502…)
control socket   /run/ironkeeper-fixture/control.sock
dashboard        http://127.0.0.1:9188/
state            /var/lib/ironkeeper-fixture/state
fixture          loop4 = 7:4 / registration 46 / 64 MiB, then loop5 = 7:5 /
                 registration 47 / 8 GiB, both backed by files under
                 /var/lib/ironkeeper-fixture/ (the only root the seam admits)
authority        IRONKEEPER_FIXTURE_AUTHORITY named ONE kernel name per
                 instance: `loop4` for the first operation, `loop5` after a
                 restart. The seam admits exactly the named fixture.
maintenance      /etc/ironkeeper/maintenance-scope.json, schema_version 2,
                 temporarily naming the fixture device (7:4/46, then 7:5/47),
                 operation media_qualification, policy
                 irk-media-qualification-policy-1, exclusion
                 kernel-exclusive-claim. The operator's own document was
                 conserved byte-for-byte at
                 /root/maintenance-scope.operator-backup.json and restored
                 after the witness.
```

The witness was reached **only** through `attestation.prepare` /
`attestation.start` / `job.status` / `job.cancel` / `attestation.report` over
the Unix socket. No `ironkeeper attest run` and no `device media qualify` was
invoked: the worker is service-owned.

## 2. The operations

| job | fixture | terminal state | coverage | verdict | media policy |
| --- | --- | --- | --- | --- | --- |
| `job-20261213T114900Z-0002` | 7:4, 64 MiB | failed | 67108864 / 67108864, complete, 64 transfers, direct_io | INCOMPLETE | eligible |
| `job-20261213T114936Z-0001` | 7:5, 8 GiB | failed | 8589934592 / 8589934592, complete, 8192 transfers, direct_io | INCOMPLETE | eligible |
| `job-20261213T115004Z-0003` | 7:5, 8 GiB | **cancelled** | **27262976** / 8589934592, incomplete, 26 transfers, direct_io | CANCELLED | eligible |


## 3. What each operation establishes

* **Real guard admission.** The media-qualification policy the *guard*
  produced while the verified descriptor and the admission reservation were
  held reports `decision: eligible` with every requirement satisfied:
  `stable_physical_identity`, `operator_maintenance_authority`,
  `verified_read_only_descriptor`, `appropriate_reservation`,
  `no_known_active_conflict`, `operational_isolation`,
  `residual_findings_preserved`. `storage_admission` and `pool_approval`
  remain `not_granted`: the qualification approves nothing for a pool.
* **Increasing native byte coverage.** The first durable snapshot of the
  8 GiB operation is `bytes_read = 1048576` at 0.6 s; the operation then
  reached 8589934592 bytes over 8192 transfers. The reader increments its
  coverage at every transfer boundary and the worker publishes it at the
  incumbent 5-second human interval.
* **Complete fixture coverage.** `complete: true`,
  `coverage_basis_points: 10000` on both completed operations, with
  `direct_io: true` on every transfer.
* **Durable terminal evidence.** The verdicts are the profile's own:
  `INCOMPLETE` with `mandatory_observation_missing` for the SMART
  observations (`device_reported_health`, `scsi.grown_defect_count`,
  `scsi.pending_defect_count`, `scsi.non_medium_errors`,
  `scsi.read_uncorrected`) because a loop fixture reports no health
  counters. That is a truthful verdict about a medium with no telemetry:
  not a pass, and not a negative signature observation.
* **Responsive HTTP and RPC during the operation.** While the 8 GiB read
  was in flight: RPC `job.status` maximum 1.7 ms over 15 calls, and
  `/api/v1/status` answered 12 times with a maximum of 515.9 ms.
* **Cancellation with nonzero retained coverage.** `job.cancel` was
  delivered at the first nonzero snapshot (1048576 bytes) and the worker
  stopped at its next transfer boundary. The receipt keeps what was really
  read: **27262976 bytes of 8589934592**, 26 transfers, `complete: false`,
  verdict `CANCELLED`, service disposition `cancelled`. No byte count was
  invented and nothing was rounded up to a success.

## 4. Two refusals that are not defects

* An operation naming `loop5` while the instance's fixture authority named
  `loop4` was refused: *"the collection reported the identity confidence
  unresolved, so the guard has no authoritative persistent identity"*. The
  seam names one kernel name; it cannot admit a second device or a class of
  devices. The witness was repeated with the authority naming `loop5`.
* One operation was refused before the consumer with *"the collection read
  the environment of the host while its view of the host was restricted"*
  (one unresolved ownership provider). That is the fail-closed
  mount-namespace obligation: a process that vanished during enumeration
  leaves a mount namespace unreadable, so the pass establishes no host-wide
  coverage. One bounded retry after the previous worker had exited was
  admitted, and the cancellation witness came from it.

## 5. What was not done

No physical device was opened, read or written by this section. No sector of
the SAS candidate was touched, no formatting, discard, signature erasure,
firmware operation or pool creation was performed, and no second scanner,
daemon or dashboard was developed. The deployed production service
(`/usr/local/bin/ironkeeper`, commit `0da90cc…`, digest `df8e2502…`) and its
registry were not involved: the fixture ran as a separate instance on its own
state directory, socket and port, and it was stopped afterwards.
