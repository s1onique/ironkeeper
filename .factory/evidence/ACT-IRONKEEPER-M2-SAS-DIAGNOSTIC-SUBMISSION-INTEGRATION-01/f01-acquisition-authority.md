# F01 — the creation authority of an established qualification

Subject: `ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-SUBMISSION-INTEGRATION-01` /
FINALIZATION-C1, residual finding **F01**. Corrected against the entry worktree
(`e7ccfc70`, tree `c111e0bb`) and exercised on the isolated Linux amd64 host
`192.168.50.201` with the repository-pinned Nim 2.4.2
(`/root/irk-c1/tmp/nim/nim-2.4.2`). No production service was touched, no
deployed artefact was replaced, and no device outside invocation-owned media was
opened.

## 1. The residual defect, reproduced through the production interface

The W1 correction made `ProducerWitnessEvidence` opaque and gave it one
constructor, but that constructor still accepted the **caller's description** of
the library's answer:

```nim
proc observeMedium*(detector, medium, expected: string,
                    recognised: openArray[string],
                    libraryVersion, libraryDate: string,
                    superblockFlags, partitionFlags: int)
```

`observeMedium` performed one `stat` of the named medium and then built the
evidence from `recognised`, `libraryVersion`, `libraryDate` and the two flag
values it was handed. So an **existing empty regular file** could be combined
with an invented list of recognised formats and an invented library
configuration, and the resulting value passed `evidenceRefusal`, was accepted by
`withQualification`, and was written into the record by
`recordNativeDetectorWitness`. The `stat` established that a file existed; it
established nothing about what the library recognised on it.

## 2. The corrected boundary

* **`storage/ownership/mediumobservation.nim` (new).** `MediumObservation` is
  the established observation: private fields, read-only accessors, and one
  constructor - `observeOpenedMedium(fd)` - which runs the incumbent qualified
  libblkid probe over an already-opened descriptor and records the library's own
  `TYPE` tags, its version and date, and the effective superblock and partition
  flags. It also records the `st_dev`/`st_ino` identity of the object the probe
  read. `coversMedium` is the binding rule and owns the module's one effect: a
  `stat` of the medium a witness names, which must be the object the probe read.
* **`storage/ownership/producerwitness.nim`.** `observeMedium` now takes
  `(detector, medium, expected, established: MediumObservation)`. It takes **no**
  recognised formats and **no** configuration from the caller; it reads both
  from the observation, binds the observation to the named medium, and applies
  the structural witness rule. The module no longer owns any I/O effect.
* **`qualification/nativequal.nim`.** The trusted acquisition path opens the
  medium read-only (`O_NOFOLLOW`), calls `observeOpenedMedium`, and hands the
  established observation to the creation rule. `qualifyDetector` names only the
  subject, the medium and the expected format.
* **Unchanged:** `recordNativeDetectorWitness`, the detector-to-format
  correspondence check (`detectorRecognisedAs`, against the aliases the library
  publishes), the record format, the digest rendering, loading and conservation
  of previously established records, and the `UnqualifiedUntilNativeEvidence`
  rule. No signature, no PKI, no attestation framework, no record migration.
* **Test-only constructor.** `mediumobservation.observeMediumForTest` exists
  inside `when defined(ironkeeperTestSeams)` and is therefore compiled out of
  every production artefact. It binds to the identity of a medium that must
  exist; it cannot establish production qualification authority.

## 3. Mandatory witnesses

| # | Witness | Where |
|---|---|---|
| 1 | An existing empty regular file plus invented recognised formats cannot qualify a detector | unit: real acquisition over an empty file + the caller's format surface is unrepresentable |
| 2 | An existing unrelated filesystem cannot establish another detector's qualification | unit: `detectorRecognisedAs` refusal (retained) and the medium-identity binding |
| 3 | Caller-supplied configuration cannot masquerade as an observed configuration | unit: `observeMedium` has no configuration parameter; an established observation carries the library's own version/date/flags |
| 4 | Genuine producer-created ZFS, LVM and MD media remain qualified through the real native acquisition path | operational campaign (`f01-native-campaign.log`) |
| 5 | The established seven-entry reconciled record remains readable and conserved | unit: parse + render comparison against the repository-custody record |

The unit suite at the corrected tree, pinned Nim 2.4.2:

```text
without the libblkid backend   ok   storage-ownership (552 checks, 294 ms)
with the libblkid backend      ok   storage-ownership (550 checks, 293 ms)
```

The two counts differ because the acquisition branch of two witnesses has a
different number of checks in a build that can and cannot probe; both builds
pass, and each takes its own branch.

### 3.1 The real native acquisition path (witness 4)

Producer-created media, read-only, on the isolated host:

```text
zfs_member         /root/irk-zfs-witness.img                 sha256 41b14776…  (ZFS label)
LVM2_member        /root/irk-lvm-witness.img                 sha256 a9aeaa4e…  (pvcreate)
linux_raid_member  /root/irk-c1/f01-campaign/media/md-a.img  sha256 e1a26089…  (mdadm 4.4, --metadata=1.2 raid1)
```

The campaign ran `nativequal.qualifyAll` - the production path, no test seam -
and reported `failures=0`. The record it wrote into the invocation-owned state
root is bound to the exact library identity:

```text
ironkeeper-qualification-record	1
qualification	zfs_member	2.41.5	16-Jun-2026	480	4	0	sha256:f021948941230aaa6cbeff91c90e8c07cd2c179b9fdfb89df70d9fdd9d8a848f
qualification	LVM2_member	2.41.5	16-Jun-2026	480	4	0	sha256:db57341d116b07fe91bedb18be13f2bd01a98c72ecc22acd6267542602793bdd
qualification	linux_raid_member	2.41.5	16-Jun-2026	480	4	0	sha256:e1d3e832bbb182b05330ccb411f077a7317d29894cec919bbea23f3938182016
```

The ZFS and LVM digests are **identical to the digests the deployed seven-entry
record carries** (`f0219489…` for ZFS and `db57341d…` for LVM), which is the
conservation of the digest derivation across this correction. The MD digest
differs from the deployed entry because this invocation produced its own MD
medium: a qualification is a fact about a medium, so the entry names the
evidence of the medium that was actually observed.

### 3.2 Non-vacuity at the acquisition boundary

Each correction was reversed in place, rebuilt with the pinned toolchain, and
re-run; the source was then restored, verified byte-identical (`cmp -s`) and
re-run green.

| Reversal | Result |
|---|---|
| **R1** the acquisition fabricates a recognised format (`recognisedFormats` appends `ext4`) | `3 checks failed`: *an empty regular file recognised no format*, *the empty-file refusal names the recognised formats* (the witness is compiled into both build branches) |
| **R2** the medium-identity binding is removed from `coversMedium` | `3 checks failed`: *an observation of one existing medium cannot describe another*, *the rebound refusal names the medium* |
| **R3** the `ironkeeperTestSeams` guard around the test-only constructor is removed | the production probe (no `-d:ironkeeperTestSeams`) **compiles** (`exit=0`); with the guard restored it fails (`exit=1`, `undeclared identifier: 'observeMediumForTest'`) |

R1 is the reversal of the actual defect: with recognition fabricated at the
acquisition boundary, an empty regular file becomes a witness again and the
witness that forbids it fails. R3 is the build-boundary witness that the
test-only constructor is absent from a production compilation.

## 4. Honest limits

* The recognised formats state a **library** observation, not a producer
  provenance. There is no signature in this project and none was invented.
* The operational campaign is the evidence for the producer-created media; the
  unit witnesses exercise the same production rules over media the suite owns.
* No record was installed into the production state root, nothing was deployed,
  and no physical device was opened.
