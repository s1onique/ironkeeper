# Active ZFS membership observation

Closes the observation half of the outstanding ZFS workstream (section 6 of
the amendment). Implementation subject: the commit carrying
`feat(ownership): observe active ZFS membership through the kernel kstat
tree`.

## Why the obligation was open

`pvZfsActiveMembership` was in the closed provider vocabulary and the
assessment logic refused a complete assessment without it, but no provider
ran: an obligation this build could not observe was therefore declared
outside the passive undertaking. A collection could then be *complete* for
what it undertook while the ownership assessment itself stayed permanently
open.

## What runs now

`src/ironkeeper/storage/ownership/zfs.nim` observes which devices the
**imported** pools hold by reading the kstat tree the ZFS module publishes:

```text
<proc>/spl/kstat/zfs/<pool>/vdev-<n>
```

* the `path`, `devid` and `state` rows of each published vdev are read; no
  device is opened, no ZFS label format is parsed, no custom metadata parser
  exists - the established ZFS interface is the source;
* a stated path becomes a device number **only** through the sysfs inventory
  mapping the invocation already built, the same identity path every other
  provider uses;
* three states are kept distinct and are never collapsed:
  - the procfs root cannot be listed -> `unavailable`, nothing concluded;
  - procfs lists no `spl` entry -> the module is not loaded, so no imported
    pool holds a device: an observed absence;
  - `spl` exists, `spl/kstat/zfs` does not -> the module is loaded and no
    pool is imported: an observed absence;
* a vdev whose stated path this invocation never identified is **reported**,
  not dropped and not guessed: the observation becomes partial and the member
  produces no evidence about any device;
* the observation runs inside the collection pass, at the instant of the pass
  (`observePass` in `collect.nim`), so the identity of the pass binds the
  membership result and its evidence like every other observation. A caller
  supplies no provider result of its own; the isolated test seam supplies only
  a synthetic procfs root.
* `passiveUndertaking()` now names `pvZfsActiveMembership`. An obligation the
  build can observe is no longer hidden from the assessment that depends on
  it, so a collection that did not observe membership has no complete
  ownership assessment.

## Witness

`tests/unit/storage_zfs_tests.nim`, suite `storage-zfs-membership`, 28 checks,
registered in `tests/unit/all_unit_tests.nim`. It drives the production
observation over synthetic procfs kstat trees. No test opens a device.

```
zfs-membership witness: an unreadable procfs is not an absence of pools | observed: unavailable pools=0 members=0
zfs-membership witness: a module that is not loaded is an observed absence | observed: complete pools=0 members=0
zfs-membership witness: a loaded module with no imported pool | observed: complete pools=0 members=0
zfs-membership witness: an imported pool holds the subject | observed: complete pools=1 members=1 | claim: the imported ZFS pool tank holds /dev/disk/by-id/wwn-0x5000c50000d0a2b1 as vdev-0 in state ONLINE
zfs-membership witness: a member whose path was never identified stays unresolved | observed: partial pools=1 members=1
zfs-membership witness: a vdev that cannot be read is not an absent vdev | observed: partial pools=1 members=1
ok   storage-zfs-membership (28 checks, 4 ms)
```

The suite is also registered in `tests/unit/all_unit_tests.nim`; the aggregate
unit run includes `ok storage-zfs-membership (28 checks)` and exits 0.

## A production defect the witnesses found

`walkDir` yields the **full path** of each entry, not its name. The provider
compared entry names against `spl`, against pool names and against the
`vdev-<n>` prefix, and joined the entry back onto its root. Before the fix,
a procfs **without** ZFS reached the "module not loaded" branch for the wrong
reason and a pool could never be enumerated: the fixture that actually holds
the subject produced no member and indexed out of bounds. The witness
"an imported pool holds the subject" fails without the fix and passes with it.

## The obligation this closes and the one it does not

Closed as an observation: **active** ZFS membership. `assessmentComplete` can
now become true on a host whose procfs states the ZFS state.

Still open: the **residual** ZFS label obligation
(`pvZfsResidualLabel`) and the other residual obligations. They belong to the
qualified descriptor-bound metadata provider, and no provider of that runs in
this build. The intrusive manifest therefore still names them as
`not_reported`, and the CLI witness in `tests/integration/storage_cli_tests.nim`
now pins both halves: an unimplemented residual obligation stays
`not_reported` and is never claimed as covered, while the active ZFS
membership is reported. Before the ZFS provider ran, that witness had been
written against the ZFS entry as a stand-in for an unimplemented obligation;
it was stale, and it is corrected rather than relaxed - the intrusive
preflight is still refused while a residual obligation is open.

## Witness non-vacuity of the pass-level ZFS wiring

`storage-ownership` gained ten pass-level checks: a collection pass whose
seam procfs publishes an imported pool produces `ecZfsLabel` evidence bound to
the selected subject, reports the membership provider as `complete` with the
kstat source, and keeps the assessment complete; a collection pass whose seam
procfs cannot be read has `assessmentComplete == false`, reports the provider
as `unavailable` rather than `complete`, and its findings name the obligation
it could not cover.

Observed in an isolated tree (`/tmp/irk-six`, a copy of the subject) with one
mutation - the seam membership root ignored in `observePass`:

```
mutated
FAIL storage-ownership (6 of 269 checks failed)
  - T: expected a pool the kernel published becomes evidence in the pass
  - T: expected the finding says the imported pool holds the subject
  - T: expected an unreadable kstat tree leaves the assessment incomplete
  - T: expected the refusal names the ZFS membership obligation it could not cover
  - T: expected the refusal states the membership is unavailable, not absent
```

The mutation was applied only in the isolated copy; the working tree was never
broken, and the suite is green at the subject itself.
