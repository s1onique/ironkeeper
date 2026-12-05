# W2 real-capture integration

Workstream: `w2-status`. Date: 2026-05-12.
Subject: `act/ironkeeper-device-ownership-safety-01` at
`f1b9fe685147a164e96867a2ba21b03e51700f6c` plus the W2 witness and fixture
changes recorded here (see `git log` for the commit that carries them).

`w2-status.md` recorded that the ZFS witnesses had only ever been exercised
against locally-fabricated documents and OpenZFS manual-page examples, and that
the two fixtures named as "2.4.2 real" are byte-identical manual-page copies. It
also left the persistent-identity (`devid`) property interface unqualified. This
record covers the part of that gap that was closed by observation rather than by
argument.

## Read-only captures from the operator host

No pool or device state was touched. No import, no label read, no write of any
kind, no device modification. The host was reached over SSH with the operator's
own agent; only read-only informational commands were run. No device identifier,
serial, WWN or topology detail of that host is written into this repository.

```
uname -r                 7.0.2-6-pve
zpool --version          zfs-2.4.2-pve1 / zfs-kmod-2.4.2-pve1

zpool status --json                        exit 0   5223 bytes
                                           sha256 0e0ed528e1abf068c0e60470b206cbb7d4a83d38d868247a7863ace368858ded
zpool get -j -p guid,devid rpool all-vdevs exit 0   1533 bytes
                                           sha256 6b5d15ee0a0392a4ab648c8abd2bcfb6705f587032d4840680edf9b96578c67d
zpool get -j -p guid,devid tank all-vdevs  exit 0   3641 bytes
                                           sha256 c932e501b0e548f1947650847afe4f4f34f1266be3ff2cb5269fc0c75e0dc0a7
```

Those files are kept OUTSIDE the repository (they carry the host's real
identifiers); the original captures were not edited in place. The committed
artifact is an anonymised copy of the status capture:
`tests/fixtures/storage/zfs/status-openzfs-2.4.2-pve-anonymised.json`, sha256
`f6d711787581b1adcd9a27a5aa74376169dde6f1cde5123e2793b4364178c8ac`, produced
from the earlier per-pool capture `/tmp/w2c-status-json-raw.txt` (5442 bytes,
sha256 `59097411cfdb895a5a45b9c4431aa4dcde5dfcd0d02d10370c97a9c52fb30dbf`) by
the substitutions listed in `w2b-operator-devid-capture.md` (pool names to
`POOL-A`/`POOL-B`, GUIDs to repeated-digit synthetic values, model and serial
text to `DEV-n`/`EUI-n`, `phys_path` to a synthetic PCI/ATA address). Nothing
else was altered: structure, `vdev_type`, `class`, `state`, error counters,
`scan_stats`, `slow_ios`, `devid` presence or absence and the version blocks are
as the producer wrote them. The previously committed
`status-openzfs-2.4.2-real-sanitized.json` (sha256
`ad1ad4a7566d0aa5739b125556ae01708ef687df24d89783f6ece4f63aebd4a4`) is untouched
and the two documents are distinct.

## Non-vacuity of the new witnesses

Targeted mutation on the production decode seam, temporary and not committed:

```
src/ironkeeper/storage/ownership/zfsdocument.nim:253
  decoded.persistentIdentity = statedText(node, "devid")
    -> decoded.persistentIdentity = ""            # MUTATION-IRK05C
```

`FAIL storage-zfs-real-interface (9 of 248 checks failed)`, including

```
the leaves that published a devid keep it as published text: expected 5 but got 0
the leaves that published no devid keep nothing at all:       expected 2 but got 7
every stated devid keeps its partition scope and its alias form: expected 5 but got 0
```

plus six W2B membership witnesses (preservation of the published identifier,
detection of the contradictory association, the failure naming the contradicting
identifier, calling it contradictory, and refusing to publish a membership claim
for a contradictory member). The implementation was restored (`git checkout --`;
`grep -c MUTATION-IRK05C` -> `0`) and the suite re-run clean:
`ok storage-zfs-real-interface (248 checks, 1683 ms)`. The full unit suite at the
same subject reported `UNIT_EXIT=0` with 21 `ok` suites and `ok unit-suites`.

## What this does not close

* The ZFS **provider** was not executed on Linux. Provider-native qualification
  belongs to W4 (`w4-native-ci`), which currently fails for unrelated reasons
  (libblkid witness rows, loop-device permissions).
* `devid` into the accepted M1 persistent-identity and alias vocabulary remains
  **unqualified**, and this observation weakens rather than strengthens the case
  for using it: on this host `devid` is the by-id alias itself. Definitive
  persistent membership is therefore not established, and `reconciled membership`
  is not reachable in this build - witnessed by "no observation of this build
  reaches reconciled membership".
* SAS/SATA `scsi-`-shaped members remain unobserved: this host's ZFS members are
  ATA and NVMe by-id paths only.

## What the real producer establishes

* **The root vdev container key is the pool NAME, not `root-0`.** In the
  manual-page examples the pool's data-topology container is keyed `root-0`; on
  this producer the container of pool `tank` is keyed `tank`, its child is keyed
  `raidz2-0`, and the leaves are keyed by device name. A decoder that keyed the
  root by name would find nothing on a real host. The committed capture keeps
  that shape, and the witnesses below show this repository's decoder walks it:
  `zfsdocument.nim` keys the topology by `vdev_type` (`:258`) and treats depth
  one as "the container the data topology hangs from" without naming it.
* **`status --json` carries no `type` key, only `vdev_type`; `get --json` carries
  both** (`type: "VDEV"` and `vdev_type`). The decoder reads `vdev_type` and
  reports a non-text `vdev_type` as a defect.
* **`devid` is conditional, and it is an alias rather than a world-wide name.**
  In the status capture the five ATA leaves publish `devid` equal to their
  published path's basename (`…-part1` for path `/dev/disk/by-id/…-part1`); the
  two NVMe leaves publish no `devid` key at all. In the `get` capture every vdev
  reports `devid`, but for the NVMe members its value is the producer's own unset
  marker `-`. On this host `devid` is therefore the **same namespace as the
  published path** - the udev by-id alias with partition scope - and adds no
  persistence over it. That points the same way the implementation already goes:
  a recorded `devid` is not evidence of a persistent identity, and the provider
  publishes it only as preserved text.
* **The two documents join on `pool_guid` plus per-vdev `guid`.** Both documents
  carry `pool_guid` and a `guid` per vdev, and the values agree across the two
  captures for the pool root, for `mirror-0`/`raidz2-0` and for each leaf; `get`
  keys its vdev records by the names the status document uses for its container
  keys. A join is expressible. It is not implemented, because the identity it
  would carry (`devid`) is an alias.
* **Keys this decoder had never met** appear in the real document - `slow_ios`,
  `scan_stats`, `error_count`, `phys_path`, `rep_dev_size`, `phys_space`, `txg`,
  `spa_version`, `zpl_version` - and the decoder met **zero issues** over them,
  with **complete coverage**: 2 pools, 11 nodes, 7 leaves. Tolerance of unknown
  keys is exercised by a producer, not only by a hand-written fixture.

## Witnesses added

`tests/unit/storage_zfs_tests.nim` gained 14 checks (suite 234 -> 248, all
passing) that decode the real capture through the production decoder and assert:
it decodes; its version is the qualified `zpool status 0.1`; both imported pools
are enumerated; the node total (11) and leaf total (7) are the descendant counts
the host published; coverage is complete; the decoder met no issue; every GUID
survives byte-exactly; the seven member paths are exactly the paths the host
published; the five leaves that published a `devid` keep it and the two that
published none keep **nothing** (an absence, never an empty identity); no NVMe
leaf states any persistent identifier; every stated `devid` keeps its partition
scope and its alias form (never silently turned into a `/dev/` path); and the two
pool GUIDs stay distinct and non-empty.

## The `get` document, for whoever implements the join

`zpool get -j -p guid,devid POOL all-vdevs` on this producer writes one document
per invoked pool (top-level `output_version`, `pool`, `vdevs`), with
`output_version = {command: "zpool get", vers_major 0, vers_minor 1}`. Each vdev
record carries `name`, `class`, `state`, `type` (`"VDEV"`), `vdev_type`, `guid`,
and - for disk leaves - `path`, `phys_path` and `devid`; each property is a
`{source, value}` pair rather than a bare value, and the `source.type` of a
property the pool did not set is reported with a `value` of `-`. The vdev records
are keyed by vdev name. No numeric device number appears in this document, and
the only identifiers it carries are the pool GUID, per-vdev GUIDs and the alias
text - which is why the join it makes possible is a join of names, not of
kernels, and why W2B's persistent-membership claim is still not established.
