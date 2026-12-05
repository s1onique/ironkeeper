# W2B — the SAS `devid` token form, and what the producer actually derives it from

A fourth bounded **read-only** operator-host observation, plus the upstream source of the
producer that the host's own OpenZFS ships. Exit status **0**. Same custody rules as the three
observations recorded in `w2b-operator-devid-capture.md`: no pool was imported or exported, no
label was written, no device was scanned, wiped or opened for write, nothing was installed, and
no storage mutation of any kind occurred. The only host access was a read-only script over the
operator-supplied `ssh -o BatchMode=yes` transport.

This observation answers the one question the earlier addenda left open — the SAS `devid` token
form — and it **changes a production behaviour**, which is why it is recorded here rather than
folded into the earlier capture.

## 1. The producer rule, read from the source of the host's own OpenZFS

The host runs `zfs-2.4.2-pve1` / `zfs-kmod-2.4.2-pve1`. The upstream tag `zfs-2.4.2` was fetched
and the derivation of `devid` read from it, in `lib/libzutil/os/linux/zutil_import_os.c`:

```c
int
zfs_device_get_devid(struct udev_device *dev, char *bufptr, size_t buflen)
{
        ...
        /* The bus based by-id path is preferred */
        bus = udev_device_get_property_value(dev, "ID_BUS");
        if (bus == NULL) {
                /* DM_UUID -> "dm-uuid-<...>"; /dev/zvol/<dataset>; else "nvme-" */
        }
        /* locate the bus specific by-id link */
        (void) snprintf(devbyid, sizeof (devbyid), "%s%s-", DEV_BYID_PATH, bus);
        entry = udev_device_get_devlinks_list_entry(dev);
        while (entry != NULL) {
                name = udev_list_entry_get_name(entry);
                if (strncmp(name, devbyid, strlen(devbyid)) == 0) {
                        name += strlen(DEV_BYID_PATH);
                        (void) strlcpy(bufptr, name, buflen);
                        return (0);
                }
                ...
```

`DEV_BYID_PATH` is `/dev/disk/by-id/`. So the rule is exact and short:

> **`devid` is the basename of the device's own `/dev/disk/by-id` symlink whose name begins with
> `<ID_BUS>-`** (falling back to `dm-uuid-…`, the `/dev/zvol/…` path, or the `nvme-` prefix).

The `devid` is therefore an **alias name chosen by udev**, never an identifier authored by the
device. The kernel copies the value into the vdev label (`ZPOOL_CONFIG_DEVID`,
`module/zfs/vdev_label.c`), which is why `zpool status -P --json` and `zpool get … all-vdevs`
report the same text.

## 2. The rule executed against the host's real devices

The host's `libzfs.so.7` exports the producer itself (`nm -D` shows `zfs_device_get_devid`), so
the token was obtained by **calling the producer on the host's real devices** rather than by
inferring it. The call is read-only: it resolves a udev device and copies a symlink name.

```python
ud = udev_new()
d = udev_device_new_from_subsystem_sysname(ud, "block", <name>)
rc = zfs_device_get_devid(d, buf, 128)
```

Observed, with identifiers anonymised consistently (`SAS-SERIAL-A`, `SAS-SERIAL-B`, `ATA-DEV-n`,
`EUI-n`; the raw capture is held outside the repository, unmodified):

| Device | Class | `devid` returned by the producer | `ID_BUS` |
|---|---|---|---|
| `sdf` | **SAS** | `scsi-3<SAS-SERIAL-A>` | `scsi` |
| `sdm` | **SAS** | `scsi-3<SAS-SERIAL-B>` | `scsi` |
| `sda1` | SATA partition | `ata-ATA-DEV-1-part1` | `ata` |
| `sdb1` | SATA partition | `ata-ATA-DEV-2-part1` | `ata` |
| `nvme0n1p3` | NVMe partition | `nvme-<EUI-1>-part3` | *(absent → `nvme-`)* |

Every returned token is exactly the basename of a `/dev/disk/by-id` symlink of that device, and
the producer returned `0` in every case. The `zpool get … all-vdevs` capture from the earlier
observation is reproduced by the same rule for the pool members: the SATA leaves' `devid` is
`ata-ATA-DEV-n-part1`, and the NVMe leaves' `devid` is `-` because the **kernel** recorded no
`devid` for those vdevs when the pool was created — the absence is in the label, not in the
producer.

## 3. The world-wide identifier, in the udev and sysfs vocabularies

For the same two SAS devices, read-only from the same pass:

| Quantity | Producer | Value |
|---|---|---|
| `ID_BUS` | udev | `scsi` |
| `ID_SERIAL` | udev | `3<SAS-SERIAL-A>` |
| `ID_SERIAL_SHORT` | udev | `5<SAS-SERIAL-A>` |
| `ID_WWN` | udev | `0x5<SAS-SERIAL-A>` |
| `ID_WWN_WITH_EXTENSION` | udev | `0x5<SAS-SERIAL-A>` |
| `wwid` | `/sys/block/<dev>/device/wwid` | `naa.5<SAS-SERIAL-A>` |
| by-id links | udev | `/dev/disk/by-id/scsi-3<SAS-SERIAL-A>` and `/dev/disk/by-id/wwn-0x5<SAS-SERIAL-A>` |
| **`devid`** | **OpenZFS producer** | **`scsi-3<SAS-SERIAL-A>`** |

**The `devid` token is the SCSI-serial alias, and it is *not* the WWN.** The same world-wide
descriptor appears in three vocabularies — `0x5<…>` (udev `ID_WWN`), `naa.5<…>` (sysfs `wwid`) and
`scsi-3<…>` (the udev alias the producer chose) — and the leading NAA nibble differs between
them (`3` in the alias, `5` in the other two). A `devid` therefore **cannot** be read as a WWN by
substring, by prefix or by any transformation of the token; the binding from the alias to the
world-wide identifier has to go through the alias namespace of the device, in the udev/sysfs
vocabularies.

### What is observed, and what is not

* **The SAS token form is now observed**, not hypothesised: `scsi-<SCSI serial>`, with the
  partition scope appended for a partition member, exactly as the ATA form
  `ata-<model>_<serial>-partN` and the NVMe form `nvme-<eui>-partN`.
* **It was obtained without changing pool composition.** No SAS device is a member of either
  imported pool, and adding one would require writing a label, which is not authorized. The
  token was obtained by executing the producer that OpenZFS itself uses, on the host's real SAS
  devices — so the *form* is qualified by the producer's own output, while the *pool-level*
  appearance of a SAS `devid` remains unobserved. This distinction is stated rather than blurred.
* Definitive persistent membership **remains unestablished**, and now for a precise reason: the
  only persistent-looking ZFS identity field is a udev by-id **alias name** in a
  transport-dependent vocabulary, it is absent on a whole class of real vdevs, and the
  world-wide identifier lives in different vocabularies in different producers.

## 4. The production consequence — a real defect this exposed

The provider compared a published `devid` only against the **bare** accepted identity terms
(`wwn`, `serial`, `diskseq`). The producer rule above shows that a real `devid` is an **alias
basename** — `ata-<model>_<serial>-partN`, `scsi-<serial>`, `nvme-<eui>-partN` — which equals none
of those bare terms. So on a real host **every correctly published member was classified
`maContradictory`**: its positive membership was withheld, the coverage was lowered to partial
and the conservative blocker was kept on a member that was in fact correctly published. The
substitution defence was, in that state, indistinguishable from ordinary correct operation.

The correction (`src/ironkeeper/storage/ownership/zfsmembership.nim`) recognises a published
`devid` that names **one of the aliases the resolved device itself publishes** under
`/dev/disk/by-id`, read from the accepted discovery of the same pass. Such a member is a **path
association**, exactly as before — never `maReconciled`, because an alias is a name that can be
re-pointed at another device, and a name is not a world-wide identity. An identifier that names
no alias of the resolved device stays **contradictory**, and so does the alias of a *different*
device.

### Witnesses (executed)

* **Unit suite green at the corrected subject**: `ok storage-ownership (396 checks)`,
  `ok storage-zfs-real-interface (255 checks)`, `ok unit-suites`, exit `0`.
* **New regression witnesses** (3 checks): a member publishing the alias of the device its own
  path resolves to is *not* a contradiction and still publishes its membership; it never reaches
  reconciled membership; the alias of another device *does* contradict it and keeps the coverage
  partial.
* **Non-vacuity demonstrated**: removing the alias branch from the production file and rebuilding
  the same suite fails **exactly those 3 checks** (`FAIL storage-zfs-real-interface (3 of 255
  checks failed)`, exit `1`). The implementation was restored and the suite re-run green.
* The dependency tree used for these builds is the CI-pinned `jschema` checkout
  `a936862556f24fde475059c560c1a13f00291457`, whose archived tree digest is
  `323f47f85dba93a0f96bd3ffd6ec964abe2663e260c988596d7a49a0d68573a8` — the value CI itself pins.

## 5. Boundary and custody

This is operator-host observation (tier 4) of the **ZFS backend's identity vocabulary**, not CI,
not provider execution and not kernel-ABI qualification; it cannot answer the libblkid fixture
rows, the native device-number rows or the provider-completeness rows, and it is not read as a
substitute for them. The raw capture (53 lines, containing real serials, WWNs and topology) is
held **outside** the repository and was not committed; the anonymisation above is a copy, and no
original capture was edited. A digest of the raw bytes is an integrity check, not a proof of
provenance.
