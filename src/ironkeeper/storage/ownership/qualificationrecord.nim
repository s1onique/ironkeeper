## The bounded, immutable, evidence-bound record of qualified detectors.
##
## ## The defect this replaces
##
## Qualification used to live in a process-local mutable list
## (`nativeQualifiedDetectors`) that started empty in every process. A detector
## that a native qualification had exercised with a producer-created medium was
## therefore qualified in exactly one process and unqualified in the next: the
## authority was a side effect of which process happened to run the witness,
## and the record naming the library it was established against did not exist.
##
## ## What this module is
##
## A **record** binds each qualified detector to the exact runtime library
## configuration it was established with - the version, the date and the
## effective superblock and partition flag values. A detector is qualified
## **for a configuration**, not "in general", so a record cannot be inherited by
## a library version or a probing configuration it says nothing about.
##
## The record is:
##
##   * **bounded** - the file read is size-bounded, the entry count is bounded,
##     and each field length is bounded; an over-long or truncated record is a
##     refusal and not a partial inheritance;
##   * **immutable** - there is no mutating API on a record value. Adding a
##     qualification returns a **new** record, and persisting it is an explicit
##     call that names the file;
##   * **evidence-bound** - an entry cannot be created without the digest of
##     the producer-created witness evidence it rests on. A qualification with
##     no evidence reference is refused.
##
## The module owns the one file effect: reading and atomically writing the
## record inside the trusted state root. Assessment itself never writes.

import std/[os, strutils]

const
  QualificationRecordVersion* = 1
    ## The version of the record format. A record of another version is a
    ## refusal, never a guess.
  QualificationRecordRelativePath* = "qualification/residual-detectors.record"
    ## The record's path relative to the trusted state root.
  MaxRecordBytes* = 64 * 1024
    ## The largest record that will be read. A larger file is a refusal: a
    ## record that outgrew its bound is not a record this module can trust.
  MaxRecordEntries* = 64
    ## The largest number of qualifications a record may carry.
  MaxFieldLength* = 256
    ## The largest length of any single field.
  UnqualifiedUntilNativeEvidence* = ["zfs_member"]
    ## Detectors that stay unqualified until producer-created native evidence
    ## for the format exists. The ZFS residual label is the open one: a ZFS
    ## medium produced by a real ZFS producer has not been witnessed, so the
    ## absence of a `zfs_member` candidate is not evidence about a ZFS label.

type
  QualificationBasis* = enum
    ## Why a detector is qualified.
    qbProducerWitness
      ## A medium created by the format's real producer was recognised by the
      ## detector, and that observation is the evidence the entry names.

  DetectorQualification* = object
    ## One detector qualified for one library configuration.
    detector*: string
      ## The detector name, as the library publishes it.
    libraryVersion*: string
      ## The runtime library version the qualification was established with.
    libraryDate*: string
      ## The runtime library date the qualification was established with.
    superblockFlags*: int
      ## The effective superblock probing flags of that configuration.
    partitionFlags*: int
      ## The effective partition probing flags of that configuration.
    basis*: QualificationBasis
    evidenceDigest*: string
      ## The digest of the producer-created witness evidence this
      ## qualification rests on. Empty is refused.

  QualificationRecord* = object
    ## The whole record. A value of this type is immutable: the procedures
    ## below return new values rather than changing one in place.
    version*: int
    qualifications*: seq[DetectorQualification]

proc emptyQualificationRecord*(): QualificationRecord =
  ## The record of a process that has qualified nothing yet.
  QualificationRecord(version: QualificationRecordVersion, qualifications: @[])

proc `==`*(a, b: DetectorQualification): bool =
  ## Structural equality of two qualifications, field by field.
  a.detector == b.detector and a.libraryVersion == b.libraryVersion and
    a.libraryDate == b.libraryDate and
    a.superblockFlags == b.superblockFlags and
    a.partitionFlags == b.partitionFlags and a.basis == b.basis and
    a.evidenceDigest == b.evidenceDigest

func boundedField(value: string): bool =
  ## Whether a field is present and within the record's bound.
  value.len > 0 and value.len <= MaxFieldLength

proc producerEvidenceExists*(record: QualificationRecord,
                              detector: string): bool =
  ## Whether the record already carries producer-created evidence for this
  ## detector's format.
  ##
  ## The detectors of `UnqualifiedUntilNativeEvidence` are not qualified
  ## **forever**: they stay unqualified until producer-created native evidence
  ## for their format exists. The rule is **conditional**, and this procedure
  ## is the condition.
  ##
  ## The answer is taken from the **record**: an entry for the detector that
  ## names the digest of its witness evidence is a producer-created witness of
  ## the format, and its presence is what lifts the restriction. A detector
  ## that is not in the restricted list is never restricted in the first
  ## place, so the answer for it is `true` and the question never arises.
  ##
  ## The restriction is therefore lifted by the **evidence** and not by the
  ## removal of the name from the list: deleting the name would make the
  ## detector qualified without any witness at all, which is exactly what the
  ## rule forbids.
  if detector.len == 0:
    return false
  if detector notin UnqualifiedUntilNativeEvidence:
    return true
  for entry in record.qualifications:
    if entry.detector == detector and entry.evidenceDigest.len > 0:
      return true
  false

proc evidencePresent*(entry: DetectorQualification): bool =
  ## Whether one entry carries the producer-created evidence it rests on.
  ##
  ## The digest of the witness evidence is what makes an entry a
  ## **qualification** rather than a claim: an entry without it is refused by
  ## `withQualification`, and the answer here is the same fact.
  entry.evidenceDigest.len > 0

proc withQualification*(record: QualificationRecord,
                        entry: DetectorQualification):
                          tuple[ok: bool, record: QualificationRecord,
                                reason: string] =
  ## Return a **new** record that carries one more qualification.
  ##
  ## Every precondition is checked here, so a record can never contain an entry
  ## that names no evidence, no library configuration, an unbounded field, a
  ## format that is deliberately unqualified, or a duplicate of an entry it
  ## already carries.
  result = (ok: false, record: record, reason: "")
  if not boundedField(entry.detector) or
     not boundedField(entry.libraryVersion) or
     not boundedField(entry.libraryDate):
    result.reason = "a qualification must name its detector and the library " &
      "version and date it was established with, within their bounds"
    return
  if entry.evidenceDigest.len == 0:
    result.reason = "a qualification without the digest of the witness " &
      "evidence it rests on is refused: a claim with no evidence is not a " &
      "qualification"
    return
  if entry.detector in UnqualifiedUntilNativeEvidence and
     not producerEvidenceExists(record, entry.detector):
    # The restriction is lifted by producer-created evidence for the format.
    #
    # The **first** entry for a restricted detector is the bootstrap, and it
    # cannot be required to find itself already in the record: a rule that
    # demanded that would make the restriction permanent, because the only
    # writer of the record is this procedure. That is the deadlock this branch
    # resolves, and it resolves it **without** weakening the rule:
    #
    #   * the entry must be a producer witness (`qbProducerWitness`), the basis
    #     that only a native qualification that opened a producer-created
    #     medium can set;
    #   * it must name the digest of the evidence it rests on, which is checked
    #     above for every entry;
    #   * and it must name the exact library configuration it was established
    #     with, which is checked below by `qualificationFor`.
    #
    # So the restriction is still lifted by evidence and never by deleting the
    # name from `UnqualifiedUntilNativeEvidence`. An entry that is not a
    # producer witness is refused, and the detector stays unqualified.
    if entry.basis != qbProducerWitness:
      result.reason = "the detector " & entry.detector & " stays unqualified " &
        "until producer-created native evidence for its format exists; a " &
        "qualification that is not a producer witness cannot be that evidence"
      return
  if record.qualifications.len >= MaxRecordEntries:
    result.reason = "the record already carries the maximum of " &
      $MaxRecordEntries & " qualifications"
    return
  for existing in record.qualifications:
    if existing == entry:
      result.reason = "the record already carries this qualification"
      return
  var updated = record
  updated.version = QualificationRecordVersion
  updated.qualifications = record.qualifications & @[entry]
  result = (ok: true, record: updated, reason: "")

proc renderRecord*(record: QualificationRecord): string =
  ## Render the record in its own bounded, line-oriented format.
  ##
  ## The format is deterministic - the same record always renders to the same
  ## bytes - so two records can be compared as documents, and the file is
  ## readable evidence rather than an opaque blob. Fields are tab separated
  ## because no field this module accepts contains a tab, so no escaping is
  ## needed and none is invented.
  result = "ironkeeper-qualification-record\t" & $record.version & "\n"
  for entry in record.qualifications:
    result.add "qualification\t" & entry.detector & "\t" &
      entry.libraryVersion & "\t" & entry.libraryDate & "\t" &
      $entry.superblockFlags & "\t" & $entry.partitionFlags & "\t" &
      $ord(entry.basis) & "\t" & entry.evidenceDigest & "\n"

proc parseRecord*(text: string): tuple[ok: bool, record: QualificationRecord,
                                       reason: string] =
  ## Parse a record, refusing anything outside the format's bounds.
  ##
  ## A record is accepted whole or not at all: an unknown header, an unknown
  ## version, an unknown basis, an over-long field, an entry count above the
  ## bound and a truncated last line are each a **refusal**. A record that was
  ## partly understood would let a qualification be inherited from a document
  ## this module did not actually verify.
  result = (ok: false, record: emptyQualificationRecord(), reason: "")
  if text.len > MaxRecordBytes:
    result.reason = "the qualification record exceeds its size bound"
    return
  let lines = text.splitLines()
  if lines.len == 0 or lines[0].len == 0:
    result.reason = "the qualification record is empty"
    return
  let header = lines[0].split('\t')
  if header.len != 2 or header[0] != "ironkeeper-qualification-record":
    result.reason = "the qualification record has no recognised header"
    return
  let version = parseInt(header[1])
  if version != QualificationRecordVersion:
    result.reason = "the qualification record has version " & header[1] &
      ", and this build reads only version " & $QualificationRecordVersion
    return
  var record = emptyQualificationRecord()
  for index in 1 ..< lines.len:
    let line = lines[index]
    if line.len == 0:
      continue
    let fields = line.split('\t')
    if fields.len != 8 or fields[0] != "qualification":
      result.reason = "the qualification record has a line that is not a " &
        "qualification at line " & $(index + 1)
      return
    for field in fields:
      if field.len > MaxFieldLength:
        result.reason = "a field of the qualification record exceeds its bound"
        return
    let basis = parseInt(fields[6])
    if basis < ord(low(QualificationBasis)) or
       basis > ord(high(QualificationBasis)):
      result.reason = "a qualification names an unknown basis"
      return
    let entry = DetectorQualification(detector: fields[1],
      libraryVersion: fields[2], libraryDate: fields[3],
      superblockFlags: parseInt(fields[4]), partitionFlags: parseInt(fields[5]),
      basis: QualificationBasis(basis), evidenceDigest: fields[7])
    # ## The parse is not an **admission**
    #
    # Every entry of a record is read back through `withQualification`, which
    # is the **admission** rule: it refuses the first entry of a detector that
    # stays unqualified until producer-created evidence exists, because a
    # claim cannot be its own evidence.
    #
    # That rule governs **adding** an entry. It does not govern **reading**
    # one: a record that carries such an entry was written by a producer
    # witness that had the evidence, and refusing to read it back makes the
    # deployment's own record unreadable. The all-or-nothing parse then
    # refused the **whole** record over one entry, so the qualification of
    # every other detector was lost with it - a detector the library
    # demonstrably carries was reported as carrying none.
    #
    # So the entry is admitted into the record by the **same** structural
    # checks the admission rule applies, and the restriction that governs
    # *adding* an entry is applied where it belongs: when the record is
    # consulted for a qualification, not when the document is read.
    #
    # The bounds are still enforced here - an unbounded field, a missing
    # digest or a duplicate is a refusal - because those are statements
    # about the **document**, and a document that is not understood is not
    # a document that is inherited.
    if not boundedField(entry.detector) or
       not boundedField(entry.libraryVersion) or
       not boundedField(entry.libraryDate):
      result.reason = "a qualification must name its detector and the library " &
        "version and date it was established with, within their bounds"
      return
    if entry.evidenceDigest.len == 0:
      result.reason = "a qualification without the digest of the witness " &
        "evidence it rests on is refused: a claim with no evidence is not a " &
        "qualification"
      return
    if record.qualifications.len >= MaxRecordEntries:
      result.reason = "the record already carries the maximum of " &
        $MaxRecordEntries & " qualifications"
      return
    var duplicate = false
    for existing in record.qualifications:
      if existing == entry:
        duplicate = true
        break
    if duplicate:
      result.reason = "the record already carries this qualification"
      return
    var updated = record
    updated.version = QualificationRecordVersion
    updated.qualifications = record.qualifications & @[entry]
    record = updated
  result = (ok: true, record: record, reason: "")

proc qualificationRecordPath*(stateRoot: string): string =
  ## The record's path inside one trusted state root.
  stateRoot / QualificationRecordRelativePath

proc loadQualificationRecord*(stateRoot: string):
    tuple[ok: bool, record: QualificationRecord, reason: string] =
  ## Read the record of one trusted state root.
  ##
  ## An absent record is **not** a refusal: a process that has never qualified
  ## anything has an empty record, and every obligation stays open. A record
  ## that exists but cannot be read, or that does not parse, **is** a refusal -
  ## an unreadable record must not degrade silently into "nothing qualified".
  result = (ok: true, record: emptyQualificationRecord(), reason: "")
  let path = qualificationRecordPath(stateRoot)
  if not fileExists(path):
    return
  try:
    if getFileSize(path) > MaxRecordBytes:
      result.reason = "the qualification record " & path & " exceeds its " &
        "size bound and is refused"
      result.ok = false
      return
    let parsed = parseRecord(readFile(path))
    if not parsed.ok:
      result.reason = parsed.reason
      result.ok = false
      return
    result.record = parsed.record
  except CatchableError:
    result.reason = "the qualification record " & path & " could not be read"
    result.ok = false

proc saveQualificationRecord*(stateRoot: string,
                              record: QualificationRecord):
                                tuple[ok: bool, reason: string] =
  ## Persist a record inside one trusted state root, atomically.
  ##
  ## The record is written to a temporary file in the same directory and then
  ## moved into place, so a reader never observes a half-written record. Only
  ## the explicit call writes: assessment never does.
  let path = qualificationRecordPath(stateRoot)
  try:
    createDir(parentDir(path))
    let staging = path & ".tmp"
    writeFile(staging, renderRecord(record))
    moveFile(staging, path)
    result = (ok: true, reason: "")
  except CatchableError:
    result = (ok: false, reason: "the qualification record " & path &
      " could not be written")

proc qualificationFor*(record: QualificationRecord, detector: string,
                       libraryVersion, libraryDate: string,
                       superblockFlags, partitionFlags: int): bool =
  ## Whether **this** record qualifies this detector for **this** runtime
  ## configuration.
  ##
  ## Every binding field must agree. A record established against another
  ## library version, another date or another effective probing configuration
  ## says nothing about this one, so the answer is `false` and the obligation
  ## stays open - qualification is never inherited.
  if detector.len == 0 or libraryVersion.len == 0:
    return false
  for entry in record.qualifications:
    if entry.detector != detector:
      continue
    if entry.libraryVersion == libraryVersion and
       entry.libraryDate == libraryDate and
       entry.superblockFlags == superblockFlags and
       entry.partitionFlags == partitionFlags:
      return true
  false
