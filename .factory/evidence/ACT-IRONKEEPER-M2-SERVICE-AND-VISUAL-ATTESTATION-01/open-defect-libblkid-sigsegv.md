# Open qualification defect: native libblkid SIGSEGV

ACT-IRONKEEPER-M2-SERVICE-AND-VISUAL-ATTESTATION-01, W0
Recorded: 2026-12-13

## Status

**OPEN.** Preserved, not repaired by this ACT. The ACT authorises a repair
only if the crash blocks service execution or compromises operation custody,
refusal handling or evidence integrity; it does not. The service delivers
its commissions through the media-qualification path, which does not enter
the crashing branch (see §3).

## 1. Exact reproduction

Taken from the predecessor bundle,
`.factory/evidence/act-m2lite-media-surface/provider-defects.txt` §4, which
records the observation on `root@192.168.50.201`
(Linux `7.0.2-6-pve`, Nim 2.2.4, libblkid 2.41.5):

```
nim c -d:release -d:ironkeeperTesting -d:ironkeeperTestSeams \
      --define:ironkeeperBlkid --passL:-lblkid \
      -o:build/unit_tests tests/unit/all_unit_tests.nim
./build/unit_tests
```

Observed: the suites before `storage-blkid-native` pass; that suite prints

```
blkid-backend: linked=yes library_version=2.41.5 ...
blkid-refused-descriptor: outcome=bkBoundaryError matches=0 ...
blkid-authority: performed=false ok=false evidence=0 providers=1
  coverage=covPartial reason=the opened descriptor does not name the
  device the pass resolved: the opened descriptor is not a block device
SIGSEGV: Illegal storage access. (Attempt to read from nil?)
```

and the process exits **139**. The suites after it — `storage-ownership`
among them — do not run in that invocation.

Leading hypothesis (recorded as a hypothesis, **not** an attributed cause,
by ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-C): the block that stores
`version[0]` / `date[0]` writes before its null guards. It is **not**
confirmed: the crash has never been attributed to a line.

## 2. Consequence that must not be misreported

* The aggregate native unit suite of this tree **does not run to completion
  in one invocation**. This ACT therefore does **not** represent that suite
  as passing; any suite-level statement in this bundle names the individual
  binary and the individual filter it covers.
* A crash is **not** evidence of absence. The crashing probe is the
  *refused-descriptor / non-block-device* path; the crash is never read as
  "this device carries no residual signature". `bkBoundaryError`,
  `bkUnavailable`, `bkLibraryError`, `bkUnresolved` and `bkIncomplete` all
  map to `poPartial` / `covPartial`, so the residual obligation stays open
  and the guard refuses the operation.

## 3. Why it does not block this ACT

* The production service is built **without** `-d:ironkeeperTesting` and
  **without** `-d:ironkeeperTestSeams` (W5). The crash was observed in a
  test build of the native witness suite.
* The media-qualification path reached a *completed* detector finding on
  the same tree with the real backend
  (`.factory/evidence/act-m2lite-media-surface/native-oracle-witness.txt`),
  i.e. it produced `eligible` and full coverage rather than entering the
  crashing branch.
* No service code path opens a *refused* descriptor through the libblkid
  boundary: the service worker receives the descriptor it opened and
  verified itself, and admission refusal happens before the boundary is
  asked to accept a descriptor it did not obtain.

## 4. What remains owed

An engineering defect closure: attribute the crash to a line, repair it,
and demonstrate non-vacuity by reversing the repair and watching the
`storage-blkid-native` suite fail again. Until then the aggregate native
unit suite is a **known-incomplete** gate and the ownership-safety
qualification (`GO_OWNERSHIP_SAFETY`) remains withheld.
