# W0 — Identity and resource reconciliation (FINALIZATION)

Captured `2026-12-14T06:58Z` from `root@192.168.50.201` (`hostname=pve`,
`uname=Linux 7.0.2-6-pve x86_64`).

Raw observations: `w0-reconcile-observation.log`, `w0-records-and-loops.log`.

## 1. Repository identity — conserved

```text
head=0238ba1d28080519900d49d1df725cd7f6eb6cf6      (ENTRY_HEAD, matches the ACT)
branch=act/ironkeeper-device-ownership-safety-01    (tracks origin/, not ahead)
```

Working tree at entry carried the accepted predecessor corrections (14 tracked
modifications, `src/ironkeeper/storage/ownership/producerwitness.nim` untracked,
plus predecessor evidence). Not reset, stashed, cleaned or reverted.

## 2. Deployed incumbent — conserved, digest exactly as required

```text
unit=ironkeeper.service            ActiveState=active  SubState=running
MainPID=369830                     NRestarts=0
InvocationID=a0cceda3084045b7ba5edb2eeb21a9c9
FragmentPath=/etc/systemd/system/ironkeeper.service
ExecStart=/usr/local/bin/ironkeeper serve --config /etc/ironkeeper/ironkeeper.json
exe_sha256=107a3dadb740850ce7a169769c5a192e5ce4978ecf33e0a8cdecd8e23d332303
exe_size=3682856  owner=root:root  mode=755
```

The digest equals the identity the ACT requires it to remain. Nothing in this
continuation restarted, replaced or signalled that unit.

## 3. Operator authority — unchanged, read only

```text
868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781  /etc/ironkeeper/maintenance-scope.json
57c3e6fef5029ef1c09edaae186a83060155ec35656b80a51ced3aec1a4e8321  /etc/ironkeeper/ironkeeper.json
```

Both digests match the values recorded by the predecessor: not consumed,
replaced or widened.

## 4. Qualification records — three distinct identities, reconciled not merged

| File | SHA-256 | Bytes | Rows |
|---|---|---|---|
| `/var/lib/ironkeeper/qualification/residual-detectors.record` (installed production) | `06f55ea2…` | 539 | `linux_raid_member`, `LVM2_member` ×2, `zfs_member` |
| `/root/irk-stage/detector-record-candidate/residual-detectors.record` (deployment candidate) | `d9b9c9b2…` | 414 | `zfs_member`, `LVM2_member`, `linux_raid_member` |
| `/root/irk-w0-preserved/qualification/residual-detectors.record` | `d9b9c9b2…` | 414 | same as candidate |
| predecessor campaign copies (`/var/lib/ironkeeper-fixture/campaign-state/…`, `/var/lib/irk-c3-state/…`) | `06f55ea2…` | 539 | identical to production |

Full digests:

```text
06f55ea21d0b5828c7312d559b9d07d0a5affcd457efd539ea6441b1c6868eb9  production
d9b9c9b222a600015531bf13c49c34367f10dc55108700c425e77a3006b3eaaa  candidate / preserved
```

The record bodies:

```text
# installed production
qualification  linux_raid_member  sha256:3cca5c5159f846e77054401b0618d6fff7f67d6b6d774c4aff3ba39514d3f960
qualification  LVM2_member        sha256:42dd43729092fa5b17a62fb96825f193e5a9e1a437b421cf63ff6ad53b00960d
qualification  LVM2_member        sha256:843049f07c5babd46ad3facb527360ca82b111e68f1d17236dc6f1bed033c84d
qualification  zfs_member         sha256:2990a23dfa0c75ddc672a433d56c073f128b2fd66509d96dbc5cf916b1173f75

# deployment candidate
qualification  zfs_member         sha256:f021948941230aaa6cbeff91c90e8c07cd2c179b9fdfb89df70d9fdd9d8a848f
qualification  LVM2_member        sha256:db57341d116b07fe91bedb18be13f2bd01a98c72ecc22acd6267542602793bdd
qualification  linux_raid_member  sha256:42e75d99e52cb1aa7263b1511969239e131fc10301a23e231ab19de9f99743f5
```

The two `LVM2_member` rows in the production record are two *independently
established* producer witnesses; the candidate holds one. Substituting the
candidate byte-for-byte would discard one established qualification, so the
candidate must be **reconciled**, not installed in place (W3.2). The library
binding is identical in both (`2.41.5`, `16-Jun-2026`, `480`, `4`, `0`).

Exported byte-for-byte into this bundle under `exported-qualification/`:

```text
d9b9c9b222a600015531bf13c49c34367f10dc55108700c425e77a3006b3eaaa  candidate-residual-detectors.record
d9b9c9b222a600015531bf13c49c34367f10dc55108700c425e77a3006b3eaaa  preserved-w0-residual-detectors.record
06f55ea21d0b5828c7312d559b9d07d0a5affcd457efd539ea6441b1c6868eb9  production-residual-detectors.record
```

Nothing was installed into production.

## 5. Transient units — 44 observed, all `failed`, none running

`systemctl list-units --all --plain --no-legend "ironkeeper-job-*.service"` →
**44** units, every one `loaded failed failed`.

Decisive classification evidence: for each of the 44 units the recorded
`ExecMainPID` was probed against `/proc`:

```text
alive_worker_pids=0    absent_worker_pids=44
```

and the only live `serve` process on the host is the production incumbent
(`369830`). **No failed transient unit corresponds to a live worker.** A
`failed` unit is a terminal record, not a running process; equating the two
would have produced 44 phantom workers.

Classification by owner and state-root identity (`ExecStart` path):

| Class | Units | Owner (state root) | Disposition |
|---|---|---|---|
| `failed`, predecessor durability campaign (`12:14`–`13:21`) | 15 | `/var/lib/ironkeeper-fixture/{campaign-state,state,mine-plain,head-state,probe-state,v4-state}` | historical job evidence — **preserve** |
| `failed`, predecessor C1 (`13:12`–`13:21`) | 6 | `/var/lib/irk-c1/state` | historical job evidence — **preserve** |
| `failed`, predecessor C2 (`13:53`–`13:55`) | 3 | `/var/lib/irk-c2-state` | historical job evidence — **preserve** |
| `failed`, predecessor C3 (`14:32`–`14:51`) | 8 | `/var/lib/irk-c3-state` | historical job evidence — **preserve** |
| `failed`, this ACT's W2 predecessor attempts (`01:17`–`01:18`) | 4 | `/root/irk-w2/state`, `/var/lib/irk-w2/state` | invocation-owned; evidence exported, then disposable |
| `failed`, this ACT's W2/W3 refusal attempts (`02:32`–`02:36`) | 7 | `/var/lib/ironkeeper-fixture/irk-w2-inv-*` | invocation-owned — disposable after settlement |
| `failed`, this ACT's W5 campaign (`06:45`) | 1 | `/var/lib/ironkeeper-fixture/irk-w2-inv-20261214T064556Z` | invocation-owned; accepted campaign, evidence captured |

The two `Result=signal / ExecMainStatus=11` units
(`…T011826Z-0001`, `…T011848Z-0001`) are the predecessor `SIGSEGV`
receipt-composition crashes. Their workers are absent from `/proc`, so no
reservation survives them.

## 6. Loop attachments — five backing files, three attachments to one

```text
/dev/loop0 -> /root/irk-m2lite-fixture.img               7:0  predecessor lab media
/dev/loop1 -> /root/irk-lvm-witness.img                  7:1  predecessor producer media
/dev/loop2 -> /root/irk-zfs-witness.img                  7:2  predecessor producer media
/dev/loop3 -> /root/ms-fixture.img                       7:3  predecessor lab media
/dev/loop4 -> /var/lib/ironkeeper-fixture/campaign.img   7:4  predecessor fixture — EXCLUDED
/dev/loop5 -> /root/irk-w2/fixture.img                   7:5  this ACT — invocation-owned
/dev/loop6 -> /root/irk-w2/fixture.img                   7:6  this ACT — invocation-owned
/dev/loop7 -> /root/irk-w2/fixture.img                   7:7  this ACT — invocation-owned
```

`sysfs` reports `backing_file=/root/irk-w2/fixture.img`, `ro=0`, `autoclear=0`
for all three of `loop5/6/7`. Three simultaneous attachments to one backing file
is concrete evidence of the double-registration defect named by W4.1: the
predecessor harness attached the same image repeatedly instead of registering
the invocation fixture exactly once. `loop4` and the producer media
(`loop1`, `loop2`) are predecessor-owned and excluded; the producer media are
the evidence base for W3.1.

## 7. Live foreign/predecessor services — preserved, not settled

```text
369830    /usr/local/bin/ironkeeper serve --config /etc/ironkeeper/ironkeeper.json   (production)
4127354   /opt/irk-act02/ironkeeper-fixture serve --config …-d.json --http-port 9191
4128312   /opt/irk-act02/ironkeeper-fixture serve --config ….json   --http-port 9189
4130811   /opt/irk-act02/ironkeeper-fixture serve --config …-c.json --http-port 9190
4131141   /opt/irk-act02/ironkeeper-fixture serve --config …-e.json --http-port 9192
4132575   /root/irk-v4/ironkeeper-fixture  serve --config …-f.json  --http-port 9193
4132802   /root/irk-head/ironkeeper-fixture serve --config …-g.json --http-port 9194
```

`ironkeeper-fixture.service` is `active/running` (`MainPID=4128312`) and owns
`/dev/loop4` plus `/var/lib/ironkeeper-fixture/campaign.img`. It is
**predecessor-owned and excluded** from settlement.

## 8. Sockets

| Socket | State | Class |
|---|---|---|
| `/run/ironkeeper/control.sock` | LISTEN, owner pid 369830 | production — preserve |
| `/run/ironkeeper-fixture/control.sock`, `/run/irkf3..7/control.sock` | LISTEN, owners 4127354 / 4128312 / 4130811 / 4131141 / 4132575 / 4132802 | predecessor — preserve |
| `/root/irk-w2/control.sock`, `/var/lib/irk-w2/control.sock` | stale, **not** LISTEN | invocation-owned — disposable |
| `/run/irk-c1/control.sock` | stale, **not** LISTEN | predecessor historical — preserve |

Resources with no invocation-ownership evidence are reported here and preserved.

## 9. Invocation-owned disposable roots — settlement schedule

| Root | Size | Ownership evidence |
|---|---|---|
| `/root/irk-w2` | 2.1M | W2 predecessor harness custody (`w2_witness.py`, `witness*.log`, `fixture.img`) |
| `/var/lib/irk-w2` | 3.0M | W2 attempt state root (named by the units' `ExecStart`) |
| `/root/irk-w1-base` | 3.2M | W1 qualification base (`run_native_qualification.sh`, `inv-*`) |
| `/root/irk-w1-run` | 13M | W1 qualification run |
| `/root/irk-w5` | 144M | W5 pinned toolchain, subject tree, gate output |
| `/root/irk-stage` | 2.0M | detector-record candidate staging |
| `/root/irk-staging` | 2.0M | staged `79562ff` artifact (superseded, preserved as evidence) |
| `/var/lib/ironkeeper-fixture/irk-w2-inv-*` | — | this ACT's W2/W3 invocation state roots |

Required records are exported **before** any removal:

* `/root/irk-w0-preserved` — 18 terminal receipts, 22 service/witness logs, the
  qualification record and `receipts.sha256` (the predecessor's export of the W2
  evidence), preserved on the host and referenced from this bundle;
* `exported-qualification/` in this bundle — the three qualification records,
  byte-identical to the host copies (digests above).

Destructive settlement of these roots is performed only at W6, after the final
executable and detector-record candidate are staged, because W4/W5 still need
invocation-owned fixtures. Each removal names one verified invocation-owned
identity; no wildcard `systemctl stop`, wildcard `reset-failed`, `losetup -D`,
blanket process termination or recursive deletion of an unverified root is used.

## W0 disposition

Reconciled: entry HEAD and index/worktree state, the deployed incumbent
(`107a3dad…` — exactly the identity the ACT requires), operator authority
(`868c96cb…`, `57c3e6fe…`), three distinct qualification-record identities with
their full bodies and digests, and all 44 transient units with unit name,
InvocationID, executable, state root, recorded worker PID (every one absent from
`/proc`) and a per-unit disposition. Loop attachments and sockets classified;
the triple attachment of `loop5/6/7` to a single backing file is recorded as the
reproduced W4.1 defect. The predecessor fixture service, `/dev/loop4`, the
producer media and the historical job evidence are conserved and excluded.

Outstanding from this item: destructive settlement of the invocation-owned roots
above, scheduled for W6.
