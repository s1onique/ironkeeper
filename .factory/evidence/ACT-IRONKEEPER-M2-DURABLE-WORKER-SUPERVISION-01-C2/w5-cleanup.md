# W5 — cleanup and handoff

## Fixture infrastructure

* Invocation-owned fixture control plane (socket `/run/irk-c3/control.sock`,
  TCP `127.0.0.1:9195`, config `/etc/ironkeeper-fixture/ironkeeper-c3.json`,
  state `/var/lib/irk-c3-state`) is **stopped**: no `ironkeeper-fixture-blkid
  serve` process remains, `irk-c3-fixture` is not an active unit, and no
  `ironkeeper-job-*` unit is running or activating (`0` lines from
  `systemctl list-units --state=running,activating`).
* The ephemeral runtime directory `/run/irk-c3` was removed. The campaign
  evidence was preserved: `/root/irk-c3-campaign/*.out` (witness A and the
  witness B/C attempts), `/var/lib/irk-c3-state/jobs/*` (receipts, checkpoints,
  custody records and refusal receipts) and `/root/irk-c3-campaign/{start.sh,
  rpc.py,witness_a.py,witness_b.py,witness_c.py,run_witness.sh}`.
* Two predecessor fixture listeners remain on `127.0.0.1:9191` and
  `127.0.0.1:9194`. They were **not** started by this invocation and were
  therefore left untouched, as the ACT authorises stopping only
  invocation-owned infrastructure.

## Operator authority

The original operator maintenance authority was restored byte-for-byte:

| document | digest |
| --- | --- |
| `/etc/ironkeeper/maintenance-scope.json` (restored) | `c93abb4ebd36fb86fa626b0b0d042a5daff8ebf10b8ae860ac406f2195e3bb16` |
| `/etc/ironkeeper/maintenance-scope.json.saved` (source) | `c93abb4ebd36fb86fa626b0b0d042a5daff8ebf10b8ae860ac406f2195e3bb16` |
| `/root/maintenance-scope.sdj.json` (independent copy) | `c93abb4ebd36fb86fa626b0b0d042a5daff8ebf10b8ae860ac406f2195e3bb16` |
| fixture scope that was installed during the witnesses | `d5298e254d218fa7a9999fc16d5eb07d0292881ad8f6a7a4da3a776bc74345a2` |

Restoring the document does not reactivate an expired window: the restored
authority keeps its original `starts_at`/`expires_at`, and the service
re-evaluates them on every submission.

## Physical candidate revalidated (read-only)

| observation | value |
| --- | --- |
| by-id link | `wwn-0x5000c50059ad07db`, `scsi-35000c50059ad07db` |
| kernel device | `/dev/sdj`, `8:144` |
| sysfs capacity | `1758174768` sectors = `900185481216` bytes |
| vendor / model / rev | `IBM-ESXS` / `ST9900805SS` / `B55E` |
| wwid | `naa.5000c50059ad07db` |
| holders | none |

No physical operation was started and no physical authority was materialised.
