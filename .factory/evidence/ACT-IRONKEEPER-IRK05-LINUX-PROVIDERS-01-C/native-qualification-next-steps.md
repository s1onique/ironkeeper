# What the operator reads after publication, and what it buys

This is a handoff for the rows continuation C could not execute. It does not restate the
acceptance procedure, which already exists and stays **not executed**:
[LAB-IRK-OWNERSHIP-SAFETY-01](../ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01/operator-handoff.md).

Subject: branch `act/ironkeeper-device-ownership-safety-01`; last subject described here is
`03c5fb1` (41 commits since `ENTRY_HEAD` `981b5c7`), and this file is committed after it, so
the branch tip afterwards is this commit — read `git log --oneline -1` for the current tip.
Sources as tested: `07989e4`; gate tooling `820c7b8`.

## 1. Publish, branch only

```sh
git push -u origin act/ironkeeper-device-ownership-safety-01
```

Nothing is merged and `main` is not advanced. This session could not do it, which is why
these rows are unexecuted — see `publication-preflight-blocked.md`.

## 2. Jobs whose terminal conclusion is the evidence

| Job | Where | Runner |
|---|---|---|
| `build-test` | `ci.yml:59` | `${{ matrix.runner }}` — amd64 and arm64 |
| `validator-qualification` | `ci.yml:335` | `ubuntu-24.04` |
| `libblkid-qualification` | `ci.yml:471` | `${{ matrix.runner }}` — amd64 and arm64 |
| `secret-scan` | `ci.yml:799` | `ubuntu-24.04` |
| `kernel-abi` | `kernel-qualification.yml:46` | `${{ matrix.runner }}` — amd64 and arm64 |

Record the run id per job and per architecture. A submitted workflow is not a succeeded
workflow, and a green wrapper exit is not evidence — read the rows below.

## 3. `libblkid-qualification` — the rows that must appear

In `blkid-witness.log`, produced under `IRONKEEPER_BLKID_QUALIFICATION=mandatory`, so an
unexecuted native witness fails the job instead of reporting itself inapplicable:

* `ok   storage-blkid-native` — the suite ran;
* `blkid-fixture lvm-pv: outcome=` — the LVM PV row answered;
* `blkid-fixture md-member: outcome=` — the MD member row answered;
* `blkid-gap declared zfs-label:` — the declared gap is visible rather than implied.

In `linkage-identity.txt`, which is a fact about the produced artifact rather than about a
build flag: `linked_libblkid:` names the resolved `libblkid.so.1` path, and
`referenced_writing_interfaces: 0` — a non-zero count of `blkid_do_wipe`/`blkid_wipe_all`
fails the job. `undefined_blkid_references` is recorded for the audit trail.

In `member-allocation.txt`: the device, its backing file, its size and `uname -srm`. The
member rows cannot come from an image file, because `pvcreate` and `mdadm` insist on a
block device, so the association must be this invocation's own and its identity must have
been verified before anything wrote to it.

Teardown is judged by the owned **association** disappearing within a bounded interval, on
two independent reads. A persistent `/dev/loopN` node is not a leak. The MD array the
witness started carries this invocation's own name and must be stopped — an array that
outlives the job is a leaked effect.

## 4. What closes the `zfs-label` row

The authorised runners carry no ZFS kernel module, so no honest producer for a ZFS label
exists there and the row is declared as a gap (`ci.yml:634-636`, asserted at `672`,
required visible at `683`). It closes only with a ZFS-capable authorised runner or a real
imported-pool observation at tier 4 of `native-qualification-tiers.md`. A handcrafted
label, an operator-host label write or an amd64 container under arm64 emulation would not
close it.

## 5. W2B — the one capture that could advance persistent membership

Read-only on the operator host, preserving argv, exit status, stdout and stderr:

```sh
zpool status -P --json <pool>
zpool get -j -p guid,devid <pool> all-vdevs
```

Boundaries: no import or export, no label write, no disk scan or wipe, no storage
mutation, identifiers redacted before commit. A joinable pool GUID plus vdev GUID plus
`devid`, unqualified, is still only path association: definitive persistent membership stays
unestablished until `devid` is qualified into the accepted M1 persistent-identity
vocabulary — see `w2-status.md`.

## 6. What publication does not buy

Native evidence does not close the provider set. The permissive defect at
`src/ironkeeper/storage/ownership/reconcile.nim:421-432` — `lvm_active`, `md_active` and
`multipath` reported complete on the block graph's completeness — still stands, and four
obligations (`zfs_residual_label`, `lvm_residual`, `md_residual`, `raw_consumers`) have no
construction site at all. IRK-06 stays blocked behind that work: see
`w7-parent-obligations.md`.
