# W2B — the `devid` property interface, read from the real imported pools

Bounded, read-only operator-host observation at tier 4 (real imported pools). No pool was
imported or exported, no label was written, no device was scanned or wiped, no storage
mutation of any kind. Nothing was installed. One invocation, one authoritative observation.

## The exact producer invocation and its exit semantics

```sh
zfs version
zpool list -H -o name
zpool get -H -p -o name,property,value guid <pool>
zpool get -H -p -o name,property,value,source guid,devid <pool> all-vdevs
```

Executed as one read-only script over `ssh -o BatchMode=yes`, exit status **0**, stdout and
stderr preserved together. Producer identity, read from the host rather than recalled:

```
zfs-2.4.2-pve1
zfs-kmod-2.4.2-pve1
```

Two pools were imported on the host. No wire format was invented: every field below is what
that `argv` printed.

## What the property interface actually answers

The capture is reproduced with identifiers anonymised consistently, because the original
carries real device serials, EUIs and pool names and is therefore **not committed**; the
original was not modified either. Redaction map: pool names → `POOL-A`, `POOL-B`; ATA device
names → `ata-DEV-1` … `ata-DEV-5`; NVMe namespace names → `nvme-EUI-1`, `nvme-EUI-2`; pool
and vdev GUIDs → synthetic digits preserving shape (decimal, distinct per vdev).

| Pool | Structural vdev | Leaf vdev | vdev `guid` | vdev `devid` | `devid` source |
|---|---|---|---|---|---|
| `POOL-A` | `root-0`, `mirror-0` | `nvme-EUI-1-part3`, `nvme-EUI-2-part3` | present, numeric | `-` | `default` |
| `POOL-B` | `root-0`, `raidz2-0` | `ata-DEV-1` … `ata-DEV-5` | present, numeric | `ata-DEV-n-part1` | `-` |

The pool-level `guid` answers for both pools; the structural vdevs answer `guid` and report
`devid` as `-`.

## What this establishes, and what it does not

1. **The interface exists and answers on the host's own producer** (OpenZFS 2.4.2), with the
   `all-vdevs` scope and the `-p` machine form. So the candidate interface recorded in W2B is
   real, not assumed.
2. **`devid` is not uniformly present.** On the NVMe-leaf pool it is `-` with source
   `default` — that is *absence of the property*, not a zero value and not a negative
   observation. A provider that assumed it always answers would be wrong on this host.
3. **Where it answers, `devid` is a partition-scoped token**, `ata-DEV-n-part1`, derived from
   the device's kernel name plus partition. It is not a world-wide name. It is therefore not
   equivalent to a WWN, a serial or an EUI, and the vdev *name* column is a separate thing
   again — on `POOL-A` the names carry EUI-shaped text while their `devid` is absent, which
   shows naming and identity must not be conflated.
4. **The cross-document join is conditional, not general.** For the ATA leaves, pool `guid` +
   vdev `guid` + `devid` are mutually joinable; for the NVMe leaves the join has nothing to
   join on. A provider must therefore treat `devid` as an optional attribute and keep the
   join's applicability per vdev.
5. **Definitive persistent membership is still not established**, and now with a concrete
   reason rather than a precaution: turning `ata-DEV-n-part1` into an accepted M1 persistent
   identity requires a further observation that binds that kernel-name-shaped token to a
   world-wide identifier (a by-id style mapping was not observed here), and the property is
   absent for a whole class of real vdevs. Current path association remains the strongest
   defensible claim, published as a conservative blocker rather than as membership.

## Boundary and custody

This is operator-host observation, not CI and not provider execution: it says nothing about
native libblkid, the kernel ABI rows or provider completeness, and it must not be read as a
substitute for them (tier 4 cannot answer tier 2 or tier 3 questions). The raw capture lives
outside the repository at `/tmp/w2b-raw-capture.txt` (33 lines) and is deliberately not
committed, because committing real serials, EUIs and topology is not authorized. Nothing in
the original was edited: the anonymisation above is a copy, produced for the record.

## Addendum — what that `devid` token actually is (second bounded read-only observation)

The open question raised above was whether the token can be bound to a world-wide identity.
One further bounded read-only observation answers what the token *is*, and it changes the
shape of the remaining gap. Exit status **0**. Same host, same custody rules: no import or
export, no label write, no scan or wipe, no installation, no storage mutation.

```sh
ls -l /dev/disk/by-id
ls -l /dev/disk/by-wwn
lsblk -p -o NAME,TYPE,TRAN,WWN,SERIAL,MODEL
cat /dev/<dev>/device/wwid          # this probe FAILED for argv reasons — see below
```

### Observed

* The by-id namespace exists with **47 entries**, of which 38 are partition-level
  (`-partN`): 15 `ata-…`, 24 `nvme-…`, 8 `scsi-…`.
* **The naming form is transport-dependent**: `ata-<model>_<serial>`, `nvme-eui.<EUI>`, and
  `scsi-3<WWN>` — the last being the NAA/WWN form for the **8 SAS** disks. The host also has
  5 SATA disks and 2 NVMe namespaces.
* **The `devid` token from the first capture is exactly a by-id basename.** Every leaf
  `devid` in `POOL-B` matched an existing partition symlink of the same name, and the pool's
  vdev names matched the whole-disk symlinks. So the recorded `devid` is a **udev naming
  alias**, not a world-wide identifier authored by the device.
* The members do have world-wide identifiers — `lsblk` reports a WWN and a serial for each
  SATA and SAS disk — but **no ZFS property carries them**, and `/dev/disk/by-wwn` does not
  exist on this host.
* One probe in that argv was wrong and is recorded as such: `cat /dev/sdX/device/wwid`
  returned `Not a directory`, because the sysfs attribute lives under `/sys/block/…`, not
  under `/dev`. That is an argv error in this observation, not evidence that the attribute is
  absent, and it was not re-run: one authoritative observation per question.

### What follows, and what still may not be claimed

* For the SATA vdevs the alias is derived from **model plus serial**, so parsing it yields a
  serial, not the WWN that the same disk also publishes.
* For SAS members the alias form is `scsi-3<WWN>`, i.e. WWN-shaped — so a `devid` for a SAS
  vdev could in principle be bound to a WWN. **But no SAS device appeared as a vdev member in
  either imported pool**, so this route was **not observed** and stays a hypothesis for the
  next ACT rather than a qualification. Producing such an observation would require adding a
  pool or writing a label, which is not authorized.
* Therefore definitive persistent membership remains unestablished, now with the reason stated
  precisely: the only persistent-looking ZFS identity field is a transport-dependent naming
  alias, it is absent on one whole vdev class, and the world-wide identifiers that do exist
  live in a different producer that the provider never joins to it.
* Identifiers here are anonymised in the same scheme as above (`ATA-DEV-n`, `EUI-n`, `<WWN>`,
  `SAS-SER-n`); the raw captures remain outside the repository at `/tmp/w2b-raw-capture.txt`
  and `/tmp/w2b2-raw.txt`, unmodified and uncommitted.


## Addendum 2 — argv exit semantics, the second document's own `devid`, and the WWN vocabularies

A third bounded read-only observation, exit statuses recorded per command, same custody rules:
no import or export, no label write, no scan or wipe, no installation, no storage mutation.

```sh
zpool get -H -p -o name,property,value guid,devid POOL-B all-vdevs   # scope after the pool name
zpool get -H -p guid all-vdevs                                       # scope in the pool slot
zpool status -P --json POOL-B
udevadm info -q property -n /dev/disk/by-id/ata-DEV-1-part1
cat /sys/block/sda/device/wwid
zpool get -H -p -o name devid POOL-B all-vdevs | cut -f1 | sed -E 's/^([a-z]+)-.*/\1/' | sort | uniq -c
```

### Observed

* **Argument position is part of the contract.** With `all-vdevs` in the scope position after the
  pool name the command exits **0** and answers; with `all-vdevs` in the pool slot it exits **1**
  with `Cannot get properties of all-vdevs: no such pool available.` A provider that got this
  wrong would read a *backend failure* as a *missing property*, which is the conflation W2C/W2D
  forbid.
* **`zpool status -P --json` carries `devid` itself**, not only `path`: for `POOL-B` the document
  is 3733 bytes and contains **5 `devid` occurrences** — one per leaf — with each leaf's `path`
  printed as `/dev/disk/by-id/ata-DEV-n-part1` and a separate `phys_path` of the form
  `pci-<BDF>-ata-N.M`. The `phys_path` is connector topology, not device identity, and
  must not be joined as if it were.
* **The two documents agree on the join key.** The pool `guid` and the `raidz2-0` `guid` are
  numerically identical in `zpool status -P --json` and in `zpool get … all-vdevs`, so pool
  identity and vdev GUID reconcile across the observations before any recorded device identity is
  used — which is what W2B requires; the document was not re-read a second time for this.
* **The world-wide identifier the earlier addendum could only infer is now read directly**, and
  the failed probe from addendum 1 is corrected rather than left as a gap: for the leaf whose
  `devid` is `ata-DEV-1-part1`, `readlink` gives `/dev/sda1`, udev reports
  `ID_SERIAL=DEV-1` (model+serial), `ID_SERIAL_SHORT=SER-1` and `ID_WWN=0x<WWN>`, while
  `/sys/block/sda/device/wwid` gives `naa.<WWN>`. **The same NAA descriptor appears in two
  textual vocabularies and in neither case as the `devid` token.** So a `devid` → WWN binding
  would have to go through a by-id alias parse plus a udev/sysfs join, and each of those vocabularies
  is producer-specific.
* **Transport census of the pool's vdev names**: 5 `ata-` leaves plus the structural `raidz2-0`
  and `root-0`. No `scsi-`/SAS vdev exists in either imported pool, so the WWN-shaped
  `scsi-3<WWN>` `devid` form remains **unobserved**, exactly as addendum 1 recorded.

### Effect on the standing conclusion

None of this softens it; it sharpens the reason. `devid` is qualified now as a
transport-dependent udev by-id alias with partition scope, present on the ATA leaves and absent on
the NVMe leaves, joinable to a WWN only through another producer's vocabulary, and never observed
in a form that is itself a device-authored world-wide identifier. Definitive persistent membership
therefore stays unestablished by observation, and the accepted provider behavior — current path
association published as a conservative blocker, never as membership — is the honest outcome.

Raw output of this observation was kept outside the repository (`/tmp/w2b3-raw.txt`) and the
anonymisation above is a copy; no original capture was edited. Real pool names, models, serials,
EUIs and WWNs are not committed.

