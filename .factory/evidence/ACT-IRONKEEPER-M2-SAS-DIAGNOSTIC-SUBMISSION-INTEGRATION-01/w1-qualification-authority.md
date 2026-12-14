# W1 — the qualification creation authority

Reproduced and corrected at the entry subject with the repository-pinned Nim
2.4.2 on an invocation-owned native Linux tree (`root@192.168.50.201`,
`/root/irk-c1`). The production modules reviewed were `producerwitness.nim`,
`qualificationrecord.nim`, `metadataprobe.nim` and `nativequal.nim`.

## W1.1 — the authority gap, exercised through the production interface

`/root/irk-c1/w1_gap.nim` imports the production modules and drives the
production qualification interface. At the **entry** subject it reported:

```text
defect1_absent_medium_accepted=true reason=
defect1_ext4_qualified=true
defect2_detector_format_mismatch_accepted=true reason=
defect2_zfs_member_qualified=true
defect3_retarget_compiles=true digest_preserved=true
defect3_retargeted_record_admitted=true
defect4_fabricated_digest_parses=true
defect4_fabricated_record_installed=true
```

So all four claims were reachable, and none of them was an observation:

| Defect | What was reachable | Why |
|---|---|---|
| 1 | an observation naming a medium that does not exist promoted a detector | `ProducerWitnessEvidence` was an ordinary object with public fields; nothing checked the medium |
| 2 | `zfs_member` was recorded although the library recognised `ext4` | only `expected ∈ recognised` was checked, never the detector's own identity |
| 3 | an established entry was retargeted while its evidence digest was retained | `DetectorQualification` fields were public and `QualificationRecord.qualifications` was writable |
| 4 | a hand-composed record with `sha256:aaaa…` became the process authority | `installQualificationRecord` was exported, and the document rule was the only validity test |

The same run shows the distinction the correction had to preserve: loading a
record from the **trusted state root** is the ordinary persisted-record path,
whereas creation and installation were reachable from an ordinary
value-construction path.

## W1.2 — the bounded correction

* `producerwitness.nim`: `ProducerWitnessEvidence` is **opaque** (private fields,
  read-only accessors) and has exactly one constructor, `observeMedium`, which
  refuses an unnamed or nonexistent medium (one `stat`, the effect this module
  now owns) and applies the structural witness rule at creation. A struct
  literal, a copy with one field replaced and a hand-written digest can no longer
  describe an observation.
* `qualificationrecord.nim`: `DetectorQualification` is opaque with read-only
  accessors and `QualificationRecord.qualifications` is read-only, so an
  established qualification cannot be retargeted. The two record-owning rules
  (`withQualification` from an observation, `parseRecord` from a document) remain
  the only producers of an entry.
* `metadataprobe.nim`: the **detector identity** is checked at the record writer,
  `detectorRecognisedAs`, against the formats the library actually recognised and
  the aliases the **library** publishes for them (`blkid.detectorAliases`) — no
  hand-written alias table. `installQualificationRecord` is no longer exported:
  the authority changes only by loading the trusted state root or by the native
  acquisition writer.
* `nativequal.nim`: builds its observation through `observeMedium` instead of a
  struct literal; the acquisition path itself (open read-only with
  `O_NOFOLLOW`, probe the descriptor, require the expected format) is unchanged.

Not introduced: no attestation framework, no signature, no PKI, no record-format
migration. The record format and its seven-entry reconciled record are untouched.

## Witnesses at the corrected subject (unit suite, pinned Nim 2.4.2)

```text
ok   storage-ownership (530 checks, 306 ms)
ok   unit-suites
unit_exit=0
```

The new checks, all on production paths: an observation of a nonexistent medium
is refused and the refusal names the medium; a detector that is not the
recognised format is refused and the refusal names both; the recognised format is
still a witness for its own detector; a detector whose format was not recognised
is not qualified; a standalone well-formed digest still parses as a document but
is not the digest of any observation; and a qualification entry, a producer
witness, an entry field write and an in-memory installation are each
**unrepresentable** (`compiles` witnesses).

## Non-vacuity (reversal witnesses, `/root/irk-c1/w1_reversals.sh`)

Each correction was disabled, rebuilt and re-run; each time the corresponding
witness failed, and the restored tree was byte-identical and green.

```text
R1 medium-existence check removed      -> 2 checks failed  (absent-medium refusal, and its reason)
R2 detector-identity rule disabled     -> 3 checks failed  (mismatch refusal, its reason, non-qualification)
R3 entry constructible again           -> 1 check failed   (an entry cannot be constructed)
R4 installation boundary exported again -> 1 check failed  (a record cannot be installed from memory)
restored_identical producerwitness.nim True
restored_identical qualificationrecord.nim True
restored_identical metadataprobe.nim True
restored: run_exit=0
```

## W1 disposition

The four reachable creation and mutation defects are refused; loading previously
established records and the library/configuration matching are intact; the
genuine native qualification path is preserved unchanged and is exercised again
in the operational campaign at the final subject (W5).
