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
