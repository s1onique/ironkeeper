# W1 — the real residual-detector deficiency: capability, qualification, and two defects

Host: `pve` `192.168.50.201`, Linux 7.0.2-6-pve x86_64.
Raw evidence: `w1-native-qualification.log` (full campaign, `failures=0`),
`w1-probe/detector_capability.c` (read-only C measurement of the library),
`w1-probe/run_native_qualification.sh` (invocation-owned campaign driver).
Harness in repository custody: `tests/operational/w1_native_qualification.nim`.

## The library that actually answers

```text
object      /usr/lib/x86_64-linux-gnu/libblkid.so.1.1.0  (libblkid.so.1 -> it)
sha256      116b712c143ac68bb59f6d8e32ed8e05e0772c730a9ba55ec544dd28916af58c
version     2.41.5
date        16-Jun-2026
```

The version and date are the library's own (`blkid_get_library_version`, read
back through `blkidapi.qualifiedConfiguration`), not the version string of the
`blkid` CLI.

## A01 — library capability distinguished from Ironkeeper qualification

The deficiency was **not** a missing detector. Measured directly against the
linked library (`detector_capability.c`):

```text
library_version=2.41.5
library_date=16-Jun-2026
enumerated name=linux_raid_member usage=4 index=1
enumerated name=LVM2_member     usage=4 index=19
enumerated name=zfs_member      usage=2 index=47
enumerated_total=80
known_fstype(zfs_member)=1 enumerated=1
known_fstype(LVM2_member)=1 enumerated=1
known_fstype(linux_raid_member)=1 enumerated=1
```

Through Ironkeeper's own boundary the same three are supported, and the library
publishes `LVM1_member` as the alias of `LVM2_member`:

```text
detector=zfs_member        linked=true supported=true aliases=
detector=LVM2_member       linked=true supported=true aliases=LVM1_member
detector=linux_raid_member linked=true supported=true aliases=
```

Two defects conflated capability with qualification, and both are now corrected
at their own boundary:

1. **`metadataprobe.addResidualObligations`** published *"the qualified detector
   set of libblkid 2.41.5 contains no detector for LVM2_member"* for a detector
   the library demonstrably enumerates. The singleton `else` branch covered
   three different facts. It is now split into: the library enumerates no
   detector (`not available`), the probing configuration was not accepted
   (`not configured`), and *the detector is enumerated and configured but this
   deployment's record does not qualify it for that configuration*. The
   preserved refusal receipt (`w2-terminal-receipt.json`) carried the first
   wording for a case that is the third fact.

2. **`qualificationrecord.withQualification`** deadlocked `zfs_member`: the
   entry for a detector in `UnqualifiedUntilNativeEvidence` was refused unless
   the record *already* carried producer evidence for it, while that procedure
   is the only writer of the record. The restriction could therefore never be
   lifted, and the module's own documentation ("the restriction is lifted by
   the evidence") was unreachable. The first entry is now admitted only as
   `qbProducerWitness` carrying the digest of its evidence and the exact
   library configuration; a non-producer-witness entry is still refused.
   `UnqualifiedUntilNativeEvidence` still names `zfs_member`, and
   `requiresResidualObligations` is unchanged.

The A01 control in the harness proves the distinction behaviourally: with an
**empty** authority over the same blank medium,

```text
unqualified zfs_residual_label outcome=poUnsupported reason=the detector zfs_member stays unqualified until producer-created native evidence for its format exists, ...
unqualified lvm_residual outcome=poUnsupported reason=the detector LVM2_member is enumerated by the linked library libblkid 2.41.5 and the qualified probing configuration was accepted, but this deployment's qualification record does not qualify it for that library configuration, ...
unqualified md_residual outcome=poUnsupported reason=the detector linux_raid_member is enumerated by the linked library libblkid 2.41.5 and the qualified probing configuration was accepted, but this deployment's qualification record does not qualify it for that library configuration, ...
```

and the harness asserts, for all three, that the reason neither says
`contains no detector` nor `enumerates no detector`, while the obligation stays
open.

## A02 — required detector presence and probe configuration

| Detector | In library enumeration | `blkid_known_fstype` | Usage class |
|---|---|---|---|
| `zfs_member` | yes, index 47 | 1 | 2 = `BLKID_USAGE_FILESYSTEM` |
| `LVM2_member` | yes, index 19 | 1 | 4 = `BLKID_USAGE_RAID` |
| `linux_raid_member` | yes, index 1 | 1 | 4 = `BLKID_USAGE_RAID` |

The qualified probing configuration is read back from the target header, not
written by hand:

```text
superblock_flags=480 = BLKID_SUBLKS_TYPE(1<<5)|SECTYPE(1<<6)|USAGE(1<<7)|VERSION(1<<8)
partition_flags=4    = BLKID_PARTS_ENTRY_DETAILS(1<<2)
```

No anti-usage filter is applied: `blkidapi` contains no `blkid_probe_filter_superblocks_usage`
call, so RAID/other-usage detectors are not excluded from the configured probe.
The detectors are not merely enumerated: the exact configured probe executed
each one on a producer-created medium (`outcome=bkCompleted configured=yes
performed=yes` for all three, below).

## A03 — producer-created positive witnesses, one per detector

| Detector | Medium | Producer | Probe result |
|---|---|---|---|
| `zfs_member` | `/root/irk-zfs-witness.img` (predecessor-owned, read-only) | ZFS itself; the label belongs to pool `irk-zfs-witness` | `bkCompleted`, `TYPE=zfs_member`, category `ecZfsLabel` |
| `LVM2_member` | `/root/irk-lvm-witness.img` (predecessor-owned, read-only) | `pvcreate` | `bkCompleted`, `TYPE=LVM2_member VERSION="LVM2 001"`, category `ecLvmPv` |
| `linux_raid_member` | `$QROOT/media/md-a.img` (invocation-owned) | `mdadm` 4.4, `--metadata=1.2 --level=raid1 --raid-devices=2` on two invocation-owned 64 MiB images | `bkCompleted`, `TYPE=linux_raid_member VERSION=1.2`, category `ecMdMember` |

The MD witness is produced, observed and stopped inside the campaign on
invocation-owned resources:

```text
loop_a=/dev/loop8 loop_b=/dev/loop9
mdadm: array /dev/md/irk-w1-20261214T022011Z started.
md127 : active raid1 loop9[1] loop8[0]   64512 blocks super 1.2 [2/2] [UU]
md_stop_rc=0
== isolation: md and loop state after teardown ==
Personalities : [raid1]
unused devices: <none>
```

The `losetup` list after teardown is identical to the list before it: no loop
device and no array of this invocation outlives the campaign. `mdadm` is a
fixture producer only; no Ironkeeper source imports or invokes it, so it is not
a runtime dependency.

The two predecessor media are byte-identical before and after:

```text
f3b114ba7884998b35c1b26559cd543416001772682c6feedb8a1918ca37b9ba  /root/irk-zfs-witness.img
a9aeaa4ed9a36bd89a4e85c71a9a1347a6b3d421dddd6b869d7ed1eb8a3d9a4e  /root/irk-lvm-witness.img
```

### W1.2 — why the predecessor record entries were not inherited

The deployed record carries `zfs_member` `sha256:2990a23d…`, `LVM2_member`
`sha256:843049f0…` and `sha256:42dd4372…`, `linux_raid_member`
`sha256:3cca5c51…`. The evidence text those digests cover is
`medium=…/expected=…/recognised=…/library=…/library_date=…/superblock_flags=…/partition_flags=…`
(`nativequal.qualifyDetector`). Recomputing it over the media that are present
produced `f0219489…` (ZFS) and `db57341d…` (LVM), so the media paths and
recognition context the predecessor entries were established with are **not
recoverable** from the surviving evidence. Custody and applicability therefore
could not be established for those entries, and they were not treated as
inherited qualification. Only the producer-created media were reused, read-only,
and their own qualification was re-established here.

## A04 — negative controls

The controlled blank is an image this invocation created (`truncate -s 64MiB`):

```text
blank: outcome=bkNegative matches=0 configured=yes performed=yes
```

Under the freshly established record the same blank becomes a **qualified**
negative for all three obligations, and the reason states exactly what that
means:

```text
qualified zfs_residual_label outcome=poComplete reason=libblkid 2.41.5 recognised no zfs_member on the probed object; this is an absence inside the qualified detector set of that library version and establishes no absence of residual ownership outside it
qualified lvm_residual outcome=poComplete reason=libblkid 2.41.5 recognised no LVM2_member ...
qualified md_residual outcome=poComplete reason=libblkid 2.41.5 recognised no linux_raid_member ...
```

Under an empty authority the identical acquisition is `poUnsupported` for all
three (A01 above): absence of qualification is not absence of ownership.

Failure and unavailability are never promoted to absence, and ambiguity is never
a negative. These are pinned by the existing unit witnesses in
`tests/unit/storage_ownership_tests.nim`: `bkUnavailable` -> `poUnavailable`
(group i), `bkIncomplete` -> `poPartial` while an already-recognised finding
stays `poComplete` (group g), `bkUnresolved` -> `poPartial` (group h), and
`bkAmbiguous` -> `poComplete` with *"automatic use of this device is unsafe"*
(group f). Omitting the record (A01) is the "detector omitted or excluded"
control: the obligation stays open and names the qualification.

## A05 — the qualified record is correctly bound

The record written into the invocation-owned state root
(`$QROOT/state/qualification/residual-detectors.record`):

```text
ironkeeper-qualification-record	1
qualification	zfs_member	2.41.5	16-Jun-2026	480	4	0	sha256:f021948941230aaa6cbeff91c90e8c07cd2c179b9fdfb89df70d9fdd9d8a848f
qualification	LVM2_member	2.41.5	16-Jun-2026	480	4	0	sha256:db57341d116b07fe91bedb18be13f2bd01a98c72ecc22acd6267542602793bdd
qualification	linux_raid_member	2.41.5	16-Jun-2026	480	4	0	sha256:42e75d99e52cb1aa7263b1511969239e131fc10301a23e231ab19de9f99743f5
```

Every entry names the detector, the exact `libraryVersion` and `libraryDate`, the
effective `superblockFlags` `480` and `partitionFlags` `4`, basis `0`
(`qbProducerWitness`) and the digest of the evidence it rests on. The record
parses (`loadQualificationRecord`), and `qualifiedByNativeWitness` is true for
each detector **for this exact configuration**; inheritance across another
library version or another probing configuration is refused, which the unit
witnesses in group (j3) pin.

The record is **not** installed into the live service: it lives under an
invocation-owned root created by this campaign. Production authority was not
touched.

## Focused regression and pre-existing failures

`tests/unit/storage_ownership_tests.nim` (test seams, `-d:ironkeeperTestSeams`)
with the corrected sources: 511 of 516 checks pass. The five failures are all in
the ZFS **pool-membership** group (lines ~1454-1472, "membership of a pool the
backend published...", "a qualified empty pool inventory...") and concern
`zpool status` inventory witnesses, not residual-detector qualification. A
baseline build of the same suite from the HEAD versions of the three touched
files fails the **same five** checks (513 checks, five failures), so they are
pre-existing and environment-dependent, not caused by this work.

## W1 disposition

The actual detector deficiency is resolved: the linked library carries all three
detectors, the configured probe executes them, producer-created witnesses exist
for ZFS, LVM and MD, the negative control is a qualified negative, the record is
bound to the exact library identity and probing configuration, and the two
boundaries that had conflated capability with qualification are corrected with
regressions. Nothing was deployed, no physical device was opened, and the
production qualification record was not modified.


