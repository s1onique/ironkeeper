## The producer witness a residual-detector qualification rests on.
##
## ## The defect this boundary closes
##
## Qualification used to be admitted from a **digest string** alone. A caller
## that named a nonempty `sha256:` literal and set the basis to
## `qbProducerWitness` could promote a detector, and a syntactically valid
## digest - or even a malformed one such as `sha256:0f1e2d` - was accepted
## because the admission rule could only see that the string was nonempty. A
## string, a basis enum and a digest are each **claims**; none of them is
## evidence that a producer witness occurred. Only an observation is.
##
## ## What this module is
##
## A `ProducerWitnessEvidence` is that observation: the medium the library was
## asked to recognise, the format the operator expected, the formats the
## library **actually** recognised, and the exact runtime configuration the
## observation was made under. `producerEvidenceDigest` derives the digest from
## that observation, so the digest a record stores is a function of the
## evidence and never a value a caller supplies.
##
## `evidenceRefusal` is the admission rule: an observation that names no
## recognised format, or that did not recognise the expected format, is not a
## witness for the detector and is refused.
##
## ## What it cannot do
##
## Without a provenance signature - which this project does not have and does
## not invent - the module cannot prove that an observation happened on a real
## medium. It can and does refuse a claim that is not an observation, and it
## binds the recorded digest to the observation it was derived from.

import std/strutils

import ironkeeper/util/sha256
import ironkeeper/storage/ownership/mediumobservation as mediumobservation

const
  EvidenceDigestPrefix* = "sha256:"
    ## The prefix every evidence digest carries.
  EvidenceDigestHexLength* = 64
    ## The length of the hexadecimal body of a SHA-256 digest.
  MaxRecognisedFormats* = 16
    ## The largest number of recognised formats one observation may name.

type
  ProducerWitnessEvidence* = object
    ## The observation a residual-detector qualification rests on.
    ##
    ## The fields are **private on purpose**. An evidence value can be obtained
    ## only through `observeMedium`, which is the one creation rule: it checks
    ## that the medium it was handed actually exists before it describes an
    ## observation of it, and it applies the structural witness rule to what it
    ## produced. A caller can therefore read an observation anywhere, but it
    ## cannot compose one - a struct literal, a copy with one field replaced and
    ## a hand-written digest are each unable to name a medium that was never
    ## there.
    detectorValue: string
      ## The detector the qualification is recorded against.
    mediumValue: string
      ## The producer-created medium the observation was made on.
    expectedValue: string
      ## The format the operator expected the library to recognise.
    recognisedValue: seq[string]
      ## The formats the library **actually** recognised on the medium.
    libraryVersionValue: string
      ## The runtime library version the observation was made with.
    libraryDateValue: string
      ## The runtime library date the observation was made with.
    superblockFlagsValue: int
      ## The effective superblock probing flags of that observation.
    partitionFlagsValue: int
      ## The effective partition probing flags of that observation.

func detector*(evidence: ProducerWitnessEvidence): string =
  ## The detector the qualification is recorded against.
  evidence.detectorValue

func medium*(evidence: ProducerWitnessEvidence): string =
  ## The producer-created medium the observation was made on.
  evidence.mediumValue

func expected*(evidence: ProducerWitnessEvidence): string =
  ## The format the operator expected the library to recognise.
  evidence.expectedValue

func recognised*(evidence: ProducerWitnessEvidence): seq[string] =
  ## The formats the library actually recognised on the medium.
  evidence.recognisedValue

func libraryVersion*(evidence: ProducerWitnessEvidence): string =
  ## The runtime library version the observation was made with.
  evidence.libraryVersionValue

func libraryDate*(evidence: ProducerWitnessEvidence): string =
  ## The runtime library date the observation was made with.
  evidence.libraryDateValue

func superblockFlags*(evidence: ProducerWitnessEvidence): int =
  ## The effective superblock probing flags of the observation.
  evidence.superblockFlagsValue

func partitionFlags*(evidence: ProducerWitnessEvidence): int =
  ## The effective partition probing flags of the observation.
  evidence.partitionFlagsValue

func renderEvidence*(evidence: ProducerWitnessEvidence): string =
  ## The canonical bytes the evidence digest is computed over.
  ##
  ## The rendering is deterministic - the same observation always renders to the
  ## same bytes - so a digest recomputed from the evidence always agrees with the
  ## one a record stores. It is the same rendering the native qualification has
  ## always used, so the digests of established records remain comparable.
  result = "medium=" & evidence.medium & "\n"
  result.add "expected=" & evidence.expected & "\n"
  result.add "recognised=" & evidence.recognised.join(",") & "\n"
  result.add "library=" & evidence.libraryVersion & "\n"
  result.add "library_date=" & evidence.libraryDate & "\n"
  result.add "superblock_flags=" & $evidence.superblockFlags & "\n"
  result.add "partition_flags=" & $evidence.partitionFlags & "\n"

proc producerEvidenceDigest*(evidence: ProducerWitnessEvidence): string =
  ## The digest of the observation the qualification rests on.
  ##
  ## The digest is **derived** here and is never a value the caller supplies, so
  ## a record entry can only be added by naming an observation. It is an
  ## integrity check over the evidence, not a proof of provenance.
  let rendered = renderEvidence(evidence)
  if rendered.len == 0:
    return ""
  EvidenceDigestPrefix & sha256(rendered.toOpenArrayByte(0, rendered.len - 1))

func wellFormedEvidenceDigest*(digest: string): bool =
  ## Whether a digest is a well-formed `sha256:` followed by 64 lowercase hex.
  ##
  ## A record that names a digest of any other shape is refused: a truncated or
  ## invented literal such as `sha256:0f1e2d` is not a digest this project wrote.
  if not digest.startsWith(EvidenceDigestPrefix):
    return false
  let body = digest[EvidenceDigestPrefix.len .. ^1]
  if body.len != EvidenceDigestHexLength:
    return false
  for character in body:
    if character notin {'0'..'9', 'a'..'f'}:
      return false
  true

proc evidenceRefusal*(evidence: ProducerWitnessEvidence): string =
  ## Why this observation is not a producer witness, or "" when it is one.
  ##
  ## An observation that names no recognised format did not observe a medium;
  ## an observation that did not recognise the **expected** format is not a
  ## witness for the detector it would qualify. Both are refusals, so a claim
  ## cannot be promoted by a string or a basis alone.
  if evidence.detector.len == 0:
    return "a producer witness must name the detector it qualifies"
  if evidence.medium.len == 0:
    return "a producer witness must name the medium it observed"
  if evidence.expected.len == 0:
    return "a producer witness must name the format the operator expected"
  if evidence.recognised.len == 0:
    return "a producer witness must name at least one format the library " &
      "recognised on the medium"
  if evidence.recognised.len > MaxRecognisedFormats:
    return "a producer witness names more recognised formats than the bound"
  for format in evidence.recognised:
    if format.len == 0:
      return "a producer witness names an empty recognised format"
  if evidence.expected notin evidence.recognised:
    return "the library did not recognise the expected format " &
      evidence.expected & " on the medium, so the medium is not a witness for " &
      "the detector " & evidence.detector
  if evidence.libraryVersion.len == 0 or evidence.libraryDate.len == 0:
    return "a producer witness must name the library configuration it was " &
      "observed with"
  ""

proc observeMedium*(detector, medium, expected: string,
                    established: mediumobservation.MediumObservation):
                      tuple[ok: bool, reason: string,
                            evidence: ProducerWitnessEvidence] =
  ## Describe one observation of one medium, or refuse to.
  ##
  ## This is the **only** constructor of a `ProducerWitnessEvidence`, and it is
  ## therefore the only way a qualification can come into existence. It takes
  ## the medium the witness names, the format the operator expected, and the
  ## observation the **trusted native acquisition path** established with the
  ## library. It takes **no recognised formats and no library configuration
  ## from the caller**: those are the library's answers and are read from the
  ## observation, so an existing medium can no longer be paired with an invented
  ## list of formats or an invented configuration.
  ##
  ## Two rules are applied here:
  ##
  ##   * the named medium must be the object the probe read
  ##     (`mediumobservation.coversMedium`), so an observation of one medium
  ##     cannot be recorded as an observation of another;
  ##   * the structural witness rule (`evidenceRefusal`) is applied, so an
  ##     observation that recognised no format, or that did not recognise the
  ##     expected one, is refused at creation rather than later.
  ##
  ## The module owns no effect any more: the medium is opened and probed by the
  ## native acquisition path that produced the observation, and the identity
  ## check is `coversMedium`'s single `stat`. This procedure is the judge of an
  ## observation, not the observer of a medium.
  ##
  ## It does not, and cannot, prove that the medium was produced by the real
  ## producer of the format - the project has no provenance signature and
  ## invents none. It refuses an observation that is not the library's, which is
  ## what a fabricated witness was.
  result = (ok: false, reason: "", evidence: ProducerWitnessEvidence())
  if medium.len == 0:
    result.reason = "a producer witness must name the medium it observed"
    return
  let covered = mediumobservation.coversMedium(established, medium)
  if not covered.ok:
    result.reason = covered.reason
    return
  let observedFormats = mediumobservation.recognised(established)
  var formats = newSeq[string](observedFormats.len)
  for index, format in observedFormats:
    formats[index] = format
  let observation = ProducerWitnessEvidence(detectorValue: detector,
    mediumValue: medium, expectedValue: expected, recognisedValue: formats,
    libraryVersionValue: mediumobservation.libraryVersion(established),
    libraryDateValue: mediumobservation.libraryDate(established),
    superblockFlagsValue: mediumobservation.superblockFlags(established),
    partitionFlagsValue: mediumobservation.partitionFlags(established))
  let refusal = evidenceRefusal(observation)
  if refusal.len > 0:
    result.reason = refusal
    return
  result = (ok: true, reason: "", evidence: observation)

