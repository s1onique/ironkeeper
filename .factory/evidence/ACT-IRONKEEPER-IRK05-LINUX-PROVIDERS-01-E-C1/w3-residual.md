# W3 — the residual qualification authority

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E-C1.

## The defect at `802e546`

Qualification lived in a process-local mutable list,
`nativeQualifiedDetectors`, that started empty in every process. A detector a
native qualification had exercised with a producer-created medium was therefore
qualified **in exactly one process** and unqualified in the next. There was no
record of which library version, library date or effective probing
configuration the claim was established against, so nothing could refuse an
inheritance across a different library.

## What replaced it

New module `src/ironkeeper/storage/ownership/qualificationrecord.nim` — a
bounded, immutable, evidence-bound record.

| Property | Mechanism |
| --- | --- |
| bounded | `MaxRecordBytes` (64 KiB) on load, `MaxRecordEntries` (64), `MaxFieldLength` (256); an over-size, truncated or malformed record is a **refusal** |
| immutable | there is no mutating API: `withQualification` returns a **new** record; `saveQualificationRecord` is the only write and it names the file |
| evidence-bound | an entry is refused without the digest of the producer-created witness evidence it rests on |
| configuration-bound | `qualificationFor` requires the library **version**, **date** and **both effective flag values** to agree; anything else is `false` |

`metadataprobe` now consults the record and nothing else:

* `productionStateRoot()` reads the deployment's trusted root
  (`IRONKEEPER_STATE_ROOT`, fixed default), the same root the admission
  reservation uses.
* `qualificationAuthority()` loads the record **once per process**; an
  unreadable record is recorded in `qualificationAuthorityReason()` and does
  **not** degrade silently into "nothing qualified".
* `installQualificationRecord(record)` is the only way the authority changes.
* `qualifiedByNativeWitness(detector, configuration)` answers from the record
  for that configuration.
* `recordNativeDetectorWitness(detector, configuration, evidenceDigest,
  stateRoot)` loads the deployment's record, appends an entry and persists it.
* `resetQualificationAuthorityForTest()` exists only under
  `-d:ironkeeperTestSeams`.

ZFS stays explicitly unqualified: `UnqualifiedUntilNativeEvidence =
["zfs_member"]` makes `withQualification` refuse that detector outright, so no
record can qualify the ZFS residual label until producer-created native ZFS
evidence exists.

The four acquisition outcomes remain distinguished in `addResidualObligations`:
recognised = **positive**; completed with no candidate and a qualified detector
= **qualified negative**; `bkAmbiguous` = **ambiguous** (complete as an answer,
never a negative); `bkIncomplete`/`bkLibraryError`/`bkUnresolved` = **partial**
(nothing concluded).

## Witnesses

`tests/unit/storage_ownership_tests.nim`:

| Witness | Assertion |
| --- | --- |
| no record | no detector is qualified before any record exists |
| record | a producer-created witness is recorded with its evidence digest |
| same configuration | the recorded detector is qualified for its configuration |
| fresh process | the process authority is forgotten, the deployment record is loaded from the state root, and the detector is **still qualified** |
| other library version | qualification is not inherited (2.39.0 record vs 2.41.0 runtime) |
| other probing configuration | qualification is not inherited (one superblock flag changed) |
| ZFS | `zfs_member` cannot be qualified, and the refusal says it stays unqualified |
| no evidence | a qualification without an evidence digest is refused |
| corrupt record | a non-record file is refused rather than read as empty |

## Results

```
ok   storage-ownership (492 checks, 1097 ms)     # was 481 after W2, 462 at 802e546
ok   unit-suites
```

## Non-vacuity (targeted)

In a disposable copy, only the configuration binding in `qualificationFor` was
relaxed to `if true: return true`:

```
FAIL storage-ownership (2 of 492 checks failed)
  - T: expected qualification is not inherited by another library version
  - T: expected qualification is not inherited by another probing configuration
```

## Qualification restrictions

* macOS arm64 workstation only. No linked libblkid here, so the record is
  exercised with constructed configurations; the native linkage and the real
  detector enumeration remain pending on native Linux.
* `zfs_member` remains unqualified by construction, not by omission.
* The native qualification that would populate the record is CI's job; no
  record is shipped with this ACT.
