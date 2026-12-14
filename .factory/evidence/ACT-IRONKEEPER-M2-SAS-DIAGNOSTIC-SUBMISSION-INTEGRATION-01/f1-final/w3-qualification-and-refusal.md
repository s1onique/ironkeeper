# W3 — Qualification authority, detector-record delivery and refusal truthfulness

## W3.1 — The trust boundary, and the defect it left open (F06)

### What each interface actually trusts

| Interface | What it receives | Where the digest comes from |
|---|---|---|
| `qualificationrecord.withQualification` | a `ProducerWitnessEvidence` **observation** | derived by `producerEvidenceDigest` |
| `metadataprobe.recordNativeDetectorWitness` | the same observation, plus a state root | derived by `withQualification` |
| `nativequal.qualifyDetector` | a medium path; it opens the medium read-only and probes it | derived from the probe's own `TYPE` tags |
| `qualificationrecord.parseRecord` | a document | read from field 8, shape-checked |
| `metadataprobe.installQualificationRecord` | an **already-constructed** record | *previously unchecked* |

`evidenceRefusal` is the admission rule: an observation that names no recognised
format, or whose `expected` format is not among `recognised`, is refused. So the
creation interfaces cannot be driven by a claimed digest: the digest a record
stores is a function of the observation.

### The reachable unsupported promotion that remained

`DetectorQualification` and `QualificationRecord` are plain objects with public
fields, and `installQualificationRecord` was exported and installed whatever it
was given. A caller could therefore build an entry with
`basis: qbProducerWitness` and an `evidenceDigest` of its own composition and
make it the authority the probe consults, with `qualificationFor` then answering
`true`. That is a caller-supplied digest plus `qbProducerWitness` promoting a
detector — exactly the shape the ACT asks about — and it bypassed
`withQualification` entirely.

### The correction, at both responsible boundaries

1. **The digest can no longer be supplied.** `DetectorQualification.evidenceDigest`
   was a public field; it is now the private `evidenceDigestValue` with a
   read-only accessor `evidenceDigest*(entry)`. Only `qualificationrecord` — the
   module that owns the two record rules, `withQualification` (derive from an
   observation) and `parseRecord` (read a document this module wrote) — can set
   it. An external caller can read an entry's digest but cannot name one, so a
   well-formed invented literal cannot be constructed at all.
2. **Installation is now admitted.** `qualificationrecord.admissionRefusal` is
   the installation rule, distinct from the creation rule and the document rule.
   `installQualificationRecord` applies it and, on refusal, does **not** install:
   the authority falls back to the empty record and the reason is published
   through `qualificationAuthorityReason()`, so the obligation stays open rather
   than being granted by an unbacked claim. It checks version, entry count, the
   bounded detector/library/version/date fields, evidence presence **before**
   digest shape (so "no evidence" and "malformed evidence" are distinguishable
   refusals), digest well-formedness, and duplicates.

### Witnesses

`tests/unit/storage_ownership_tests.nim`, in the qualification block:

* a genuine producer witness permits the first qualification (`swap`, then the
  ZFS bootstrap: an `expected` format the library did not recognise is refused,
  and the first genuine `zfs_member` observation qualifies);
* an evidence-less claim is refused and does not qualify;
* a malformed digest is refused — and note the `sha256:0f1e2d` literal the ACT
  names is used here as a **negative witness**, a literal that must be refused,
  not as a qualification;
* **new**: a hand-built entry carries no digest a caller could supply; the
  installation boundary refuses it; an unbacked claim does not promote
  `zfs_member`; the refusal is reported rather than silently empty; a second
  hand-built entry is refused as well; and a record **grown from a genuine
  observation is admitted**, so the boundary rejects claims without rejecting
  real qualifications;
* qualification is not inherited across another library version or another
  probing configuration;
* a fresh process that loads its record from the state root keeps the
  qualification.

Observed on Linux amd64 with the pinned Nim 2.4.2:

```text
ok   storage-ownership (530 checks, 310 ms)
UNIT_EXIT=0     (whole unit suite green)
```

### Non-vacuity of the new admission check

The admission check was temporarily disabled (the call to
`qualificationrecord.admissionRefusal` replaced by a constant empty refusal, so
`installQualificationRecord` installs whatever it is given) and the production
suite was run:

```text
FAIL storage-ownership (2 of 530 checks failed)
  - T: expected an unbacked claim does not promote a detector
  - T: expected the installation refusal is reported rather than silently empty
FAIL unit-suites (1 suite(s) failed)
```

Exactly the two new witnesses fail, and no others. The accepted implementation
was restored from a byte-identical copy and the suite returned to
`ok storage-ownership (530 checks, 307 ms)`. The check therefore carries weight:
without it, an unbacked claim promotes a detector.

Existing ownership policies were not changed: the guard, the policy module and
the obligation sets are untouched by this item.

## W3.2 — The deployment-candidate detector record (F07)

The predecessor's candidate at `/root/irk-stage/detector-record-candidate`
(`d9b9c9b2…`, 3 entries) would, if installed as-is, **drop one of the two
independently established `LVM2_member` witnesses** the installed production
record carries (`42dd4372…` and `843049f0…`). Substituting it would silently
discard a qualification, which the ACT forbids.

So the candidate was **reconciled**, not substituted. A small program
(`/root/irk-f1/mergerecord.nim`) loaded both documents through the production
reader (`loadQualificationRecord`), merged entries structurally (discarding only
field-for-field duplicates), checked the result with the production
`admissionRefusal`, rendered it with the production `renderRecord`, and read it
back through `loadQualificationRecord` to prove it parses:

```text
production_entries=4  candidate_entries=3  merged_entries=7
MERGE_EXIT=0
```

Reconciled candidate — every row bound to the same library configuration:

```text
sha256=9ca2dbe6f7aeb8ba19395c06f7ba1d4398844d3cba58fe1a0f3f7205a27da06c
size=919 bytes   record version=1
qualification  linux_raid_member  2.41.5  16-Jun-2026  480  4  0  sha256:3cca5c5159f846e77054401b0618d6fff7f67d6b6d774c4aff3ba39514d3f960
qualification  LVM2_member        2.41.5  16-Jun-2026  480  4  0  sha256:42dd43729092fa5b17a62fb96825f193e5a9e1a437b421cf63ff6ad53b00960d
qualification  LVM2_member        2.41.5  16-Jun-2026  480  4  0  sha256:843049f07c5babd46ad3facb527360ca82b111e68f1d17236dc6f1bed033c84d
qualification  zfs_member         2.41.5  16-Jun-2026  480  4  0  sha256:2990a23dfa0c75ddc672a433d56c073f128b2fd66509d96dbc5cf916b1173f75
qualification  zfs_member         2.41.5  16-Jun-2026  480  4  0  sha256:f021948941230aaa6cbeff91c90e8c07cd2c179b9fdfb89df70d9fdd9d8a848f
qualification  LVM2_member        2.41.5  16-Jun-2026  480  4  0  sha256:db57341d116b07fe91bedb18be13f2bd01a98c72ecc22acd6267542602793bdd
qualification  linux_raid_member  2.41.5  16-Jun-2026  480  4  0  sha256:42e75d99e52cb1aa7263b1511969239e131fc10301a23e231ab19de9f99743f5
```

Supporting identity and producer-evidence references:

```text
library_object=/usr/lib/x86_64-linux-gnu/libblkid.so.1.1.0
library_object_sha256=116b712c143ac68bb59f6d8e32ed8e05e0772c730a9ba55ec544dd28916af58c
library_symlink=/lib/x86_64-linux-gnu/libblkid.so.1 -> libblkid.so.1.1.0
library_version=2.41.5   library_date=16-Jun-2026
superblock_flags=480     partition_flags=4
producer media: /root/irk-zfs-witness.img  -> blkid TYPE=zfs_member
                /root/irk-lvm-witness.img  -> blkid TYPE=LVM2_member
installed into production: no
```

The reconciled candidate is exported byte-identically into this bundle as
`exported-qualification/reconciled-candidate-residual-detectors.record`, and it
is staged alongside the final executable at W6 — not inside a disposable
campaign directory.

## W3.3 — An actual admission refusal, and its reversal witness (F08)

### The receipt

An actual refusal produced by the **corrected** worker is preserved from the
accepted native campaign and exported into this bundle as
`exported-receipts/corrected-worker-refusal.terminal.json`
(`19af079be63c6f4beeb4fad60f710fbd40af15856033a99eda5c829c09b1b0e7`).

```text
schema_version = 1
execution.state = refused     execution.admission_refused = true
execution.questions_asked = 0 execution.planned_questions = 13
"stop" present in execution = False           <- gsAuthorised is NOT emitted
execution.assessment = None                    <- no fabricated assessment
subject_identity = "7:8"      registration = "156"
admission = {preserved, provider_rows, reasons}
service_disposition = "refused"
reason = "the maintenance authority does not authorise this operation on this
          device: the maintenance authority covers the device 8:144, which is
          not the selected device 7:8"
plan = 13 entries                              <- the intended roster is stated
```

Each required property is present:

* **valid schema version** — `schema_version = 1`;
* **requested vs observed identity** — the receipt states the selected subject
  `7:8` and registration `156` separately from the authority's device `8:144`,
  and the refusal reason names both sides of the mismatch;
* **actual guard decision, not a default enum** — `stop` is **absent**. The
  per-command guard was never asked a question, so no decision is stated; the
  enum's default `gsAuthorised` would have claimed the exact success that did
  not happen;
* **intended roster stated** — `plan` carries all 13 planned questions;
* **zero issued commands** — `questions_asked = 0` and the fixture transport
  journal received nothing (the campaign's `26 -> 26` journal counter);
* **no fabricated assessment or measurements** — no `assessment` object and no
  observation block: the operation never reached the medium;
* **exact refusal disposition** — `service_disposition = "refused"`, the
  incumbent classifier's own vocabulary.

The historical receipts under `/root/irk-w0-preserved` were **not** altered:
they still carry `stop=gsAuthorised` from the pre-correction worker, which is
exactly what makes the correction visible against them.

### The reversal witness

The defective zero-value serialization was temporarily restored — `stated["stop"] =
newJString($gsAuthorised)` in `diagnosticRefusalReceipt`, and the conditional in
`diagnosticReceipt` replaced by an unconditional `refused["stop"] =
newJString($execution.stop)` — and the production receipt witness was run:

```text
FAIL service-diagnostic/lifecycle (2 of 54 checks failed)
  - T: expected a refusal receipt states no guard decision it never took
  - T: expected a refusal receipt never publishes the guard's authorised default
FAIL unit-suites (1 suite(s) failed)
```

The accepted correction was then restored and the suite returned to green
(`service-diagnostic/receipt (18 checks)`, whole unit suite `UNIT_EXIT=0`). The
reversal therefore fails the production witness, which is what makes the
correction a witness rather than a claim.

## W3 disposition

Established: the trust boundary of all four qualification interfaces plus the
installation boundary, with the reachable unsupported promotion corrected at the
two responsible points (digest construction and installation admission);
genuine-observation admission still works; the reconciled deployment candidate
record with its full library and producer-evidence binding; and an actual
corrected-worker refusal receipt verified field by field, with its reversal
witness. Nothing was installed into production.
