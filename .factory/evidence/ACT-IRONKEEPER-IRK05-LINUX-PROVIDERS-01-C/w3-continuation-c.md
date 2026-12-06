# W3 — descriptor-bound libblkid provider, continuation C

Tested source identity: `b2c0c97d3f4719d0cc6611ba13e63e72f42c5529` (branch `act/ironkeeper-device-ownership-safety-01`).

## W3A — dependency and native contract

The dependency is recorded in `docs/architecture/overview.md` (lines 796-847) with its
licence, its maintenance activity and why it is needed:

| Row | Value |
|---|---|
| Runtime library | `libblkid.so.1` (util-linux) |
| Licence | `LGPL-2.1+` (read from the package's own copyright file) |
| Build dependency | `libblkid-dev` |
| Runtime dependency | `libblkid1` |
| Native development header | `<blkid/blkid.h>`, included by the emitted C boundary |

The boundary is a **thin native boundary**, not a duplicated library ABI: the C code is
emitted inline and calls the library's own exported functions. The application remains **one
executable** with one documented native runtime dependency; no external service was
introduced.

The build contract is one flag: `IRK_BLKID=1` on a Linux host that has `libblkid-dev`.
A build without it is a valid build and reports the backend **unavailable** — which the
ownership subsystem never renders as a negative signature observation. `tools/build.sh`
refuses a requested backend it cannot honour, so an unavailable backend is a decision and
never an accident of the build line.

## W3B — descriptor authority

The probe is bound to the **already opened, already verified** descriptor:

* `blkid_new_probe()` creates the probe and `blkid_probe_set_device(pr, fd, 0, 0)` binds
  it to the descriptor (blkidapi.nim:358-362);
* `metadataprobe.nim:338` passes `handle.fd` — the descriptor the pass just verified;
* `blkid_new_probe_from_filename` and `blkid_probe_open_device` appear only in the
  comment explaining their exclusion and are **never called**;
* the pathname-based `blkid` CLI is not the production provider;
* the device is never reopened through an alias;
* `blkid_do_wipe` and `blkid_wipe_all` are referenced **nowhere** in the boundary;
* the descriptor stays owned by the caller — the boundary closes nothing.

A descriptor this boundary did not receive as an open descriptor is refused **before**
any library call (blkidapi.nim:349-356), so a negative descriptor can never be read as a
recognised signature or as a negative probe.

## W3C — coverage and result semantics

The supported probing configuration is qualified explicitly and is reported with every
claim: `blkid_probe_enable_superblocks` with a qualified superblock-flag set,
`blkid_probe_enable_partitions` with a qualified partition-flag set, over the descriptor
already held (blkidapi.nim:364-372).

The eight typed outcomes map **totally** onto the provider outcome and the coverage
status (`metadataprobe.nim:161-176`):

| Outcome | Provider outcome | Coverage |
|---|---|---|
| `bkCompleted` — a signature was recognised | `poComplete` | `covComplete` |
| `bkNegative` — a completed negative within the qualified detector set | `poComplete` | `covComplete` |
| `bkAmbiguous` — conflicting signatures | `poComplete` | `covComplete` |
| `bkIncomplete` — the acquisition was cut short | `poPartial` | `covPartial` |
| `bkLibraryError` — the library failed | `poPartial` | `covPartial` |
| `bkUnresolved` — the worker is still inside the library | `poPartial` | `covPartial` |
| `bkBoundaryError` — the boundary failed before probing | `poUnavailable` | `covUnavailable` |
| `bkUnavailable` — no linked backend | `poUnavailable` | `covUnavailable` |

**A negative result establishes only the absence of recognised signatures under the
qualified probing configuration.** The published finding says exactly that
(metadataprobe.nim:223-227): "the qualified detector set of libblkid … recognised no
signature; this establishes no absence of data, of proprietary metadata or of residual
ownership outside that set". It is never rendered as "the medium is empty".

**Positive findings are conserved** before any later branch can return: a cut-short
probe keeps its recognised candidate as evidence and as a blocker while its provider
stays partial rather than complete (`storage_ownership_tests.nim:2177-2194`).

The recognised formats are separated into their own categories
(metadataprobe.nim:136-157): partition table, filesystem signature, ZFS label, LVM PV,
MD member, swap, and an explicit `ecUnsupportedStorageRelationship` for a recognised
format this vocabulary does not cover — never folded into a known category.

**Residual metadata is not evidence that a corresponding subsystem is active.** The
ZFS label category is distinct from the active-membership category: the ownership suite
asserts `ecZfsActiveMember != ecZfsLabel` (storage_ownership_tests.nim:1026-1027).

The **handcrafted recogniser is retired**: `ownership/signatures.nim` no longer exists
(deleted in commit `c8b79d5`), and a search of the whole source tree for a magic-byte
recogniser returns nothing. The unlinked branch reports `bkUnavailable` with **no
fallback**.

## W3D — the bound and the custody

**No in-process synchronous call is advertised as having a hard deadline.** The
boundary states this explicitly (blkidapi.nim:65-71): `blkid_do_safeprobe` performs its
own blocking reads through the descriptor, nothing in the qualified API bounds its
duration, and the module does not pretend otherwise.

The isolation is an **invocation-owned execution boundary**: a worker thread created by
the boundary, joined by a bounded wait, reporting exactly one honest state
(blkidapi.nim:430-445):

* `DONE` — the worker answered and its channel is handed over;
* `UNRESOLVED` — the interval expired while the worker was still inside the library;
  the worker is **not cancelled and not detached**, and the descriptor it reads **stays
  open** and passes into process custody;
* `FAILED` — the worker could not be started and nothing was read.

The bound (`BlkidProbeTimeoutMilliseconds` = 5 s) bounds **how long the caller waits**,
not how long the library may run — the source says so in those words. The unresolved
state is reported honestly as `bkUnresolved`, never as a negative and never as a
cancelled probe, and the process refuses further intrusive authority from it
(metadataprobe.nim:339-347): the handle is **not** closed underneath the worker.

The worker inherits the already verified descriptor; it never rediscovers a pathname.
There is no detached worker, no uncontrolled thread and no blind retry. Durable
recovery across an application restart remains IRK-06.

## W3E — native witnesses

The fixtures are made by the **real producers** — `mkfs.ext4`, `mkswap`, `sfdisk`,
`pvcreate`, `mdadm` — never by hand-written magic bytes, on disposable images and
invocation-owned loop devices. No physical storage device is used.

The witness suite (`tests/unit/storage_blkid_native_tests.nim`, 29 checks) covers:

| Witness | Check |
|---|---|
| Negative probe on a controlled blank fixture | "a controlled blank is a completed probe", "a completed negative reached the fixture", "a completed negative ran under the qualified configuration" |
| GPT and MBR partition tables | "a … image is answered rather than failed" |
| ext4 | "mkfs.ext4 output is a completed probe", "… published a candidate" |
| Swap | "mkswap output is a completed probe", "… published a candidate" |
| LVM PV | the "lvm-pv" row over an invocation-owned block device |
| MD metadata | "MD member metadata is a completed or ambivalent answer", "the MD array this witness started is stopped again" |
| Multiple / conflicting signatures | "a medium with two signatures is never a completed negative", "… is answered", "an ambivalent answer enumerates every candidate" |
| Truncated or incomplete reads | the cut-short probe witness (storage_ownership_tests.nim:2177-2194) |
| Descriptor substitution refusal | "a substituted descriptor never reaches the backend", "a substituted descriptor is not an ok probe" |
| Missing wake authorization | "an active inspection without --allow-wake is refused" (storage_cli_tests.nim:360) |
| Missing or incompatible backend | "an unlinked backend states why it is unavailable", "a mandatory libblkid qualification needs a build that links libblkid" |
| Error versus negative | "a descriptor the kernel refuses is not a completed negative", "… is not a recognised signature", "… publishes no candidate" |
| Cleanup and descriptor lifetime | "no probe worker is left unresolved by this suite" |
| Positive finding conservation after a later failure | "a cut short probe preserves its positive finding" |

An **undeclared** unrun row fails a mandatory qualification
(storage_blkid_native_tests.nim:95-110): the gap has to be named in
`IRONKEEPER_BLKID_DECLARED_GAPS`, so "mandatory" cannot degenerate into "the rows that
happened to run all passed". The `zfs-label` row is currently a **declared gap** — no
authorised runner carries a ZFS-capable environment — and is reported as
`not-executed`, not as a passed row.

## Verdict

The narrow libblkid adapter is integrated through `metadataprobe.nim` over the already
opened, verified read-only descriptor, and the handcrafted recogniser is retired without
a fallback. The provider's typed result, evidence, coverage and conservative blocker
semantics are established in the source and witnessed by the suite.

**Native qualification is a separate item.** This record asserts the source contract;
the native execution status is recorded in the W4 record and the exit receipt, and this
workstation build does not link the library, so the libblkid rows are `not-executed`
here.
