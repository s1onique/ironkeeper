## The bounded diagnostic evidence document of one medium.
##
## ## What the document is
##
## One **versioned** document that binds the identity of a physical medium to
## the diagnostic questions that were asked, the answers that were received,
## the decoded observations and the raw bytes that the decoding came from.
## The document is the evidence: a reader can recompute every decoded value
## from the raw responses it carries, and a reader that disagrees with a
## decoder can write another one from the same bytes.
##
## ## The bounds
##
##   * at most 32 diagnostic commands in one operation;
##   * at most 64 KiB of preserved raw response per command;
##   * at most 4 MiB of preserved raw response per operation.
##
## A bound that is reached is **recorded**: the document says that the
## evidence was truncated, and it never claims a complete evidence set that
## it does not carry.
##
## ## What the document never claims
##
## It never claims that a byte of the medium's surface was read. Reading a
## diagnostic log page is not reading the medium, and the document's own
## `surface_bytes_read` field is absent on purpose: there is no such field,
## so no reader can mistake a diagnostic operation for a surface campaign.
##
## The document never merges a background scan event count into the pending
## defect count, never converts an unobserved count into zero, and never
## promotes a capability that was not observed.

import std/[algorithm, strutils, json]

from ironkeeper/storage/types import Observation, DeviceRecord, ObservationStatus,
  osObserved, osDerived, osUnavailable, osUnsupported, osInvalid, transportName,
  statusName
from ironkeeper/storage/scsicdb import DiagnosticCommand, BuiltCommand,
  dckLogSense, buildDiagnostic, commandText
from ironkeeper/storage/scsilog import parseLogPage
from ironkeeper/storage/scsitransport import ScsiResponse, sooCompleted
from ironkeeper/storage/scsicapability import DiagnosticTransport, probePage,
  probeCommand, isEnumeration, decodeSupportedPages, advertises, candidatePages,
  pageText, supportName, outcomeName, senseText, CapabilitySupport,
  PageAdvertisement, CapabilityRecord, DiagnosticOutcome, PageIdentity,
  csObservedSupported, csObservedUnsupported, csCommandUnsupported, csAdvertised,
  csUnknown, csContradictory, doObserved, doTruncated, doNotAttempted,
  doRefusedByAuthority, doMalformed, doUnavailable, doTransportFailed,
  doTimedOut, doPermissionDenied, doDeviceRejected, DecoderIdentity
from ironkeeper/storage/scsidefects import decodePendingDefects,
  decodeBackgroundScan, PendingDefects, BackgroundScan
from ironkeeper/storage/scsiacquisition import acquire, Acquisition,
  AcquisitionLimit, limitName, MaxAcquisitionExpansions, MaxAcquisitionResponseBytes
from ironkeeper/storage/scsiinfoexc import decodeInformationalExceptions,
  InformationalExceptions, informationalExceptionsAscText,
  informationalExceptionsAscqText, InformationalExceptionsCanonicalName,
  InformationalExceptionsLegacyName, informationalExceptionsPageName
from ironkeeper/storage/scsiltl import decodeErrorCounters,
  decodeNonMediumErrors, decodeTemperature, decodeLifetimeCycles,
  decodeSelfTestHistory, decodePortInventory, Counter, counterKindName,
  SelfTestHistory, ErrorCounters, NonMediumErrors, TemperatureReading,
  LifetimeCycles, PortInventory, selfTestSlotStateName, selfTestResultClassName
from ironkeeper/util/sha256 import sha256

const
  DiagnosticSchemaVersion* = 1
    ## The schema version of the diagnostic document.
  MaxDiagnosticCommands* = 32
    ## The implementation bound on the number of diagnostic commands of one
    ## operation.
  MaxCommandEvidenceBytes* = 64 * 1024
    ## The implementation bound on the preserved response of one command.
  MaxDiagnosticEvidenceBytes* = 4 * 1024 * 1024
    ## The implementation bound on the preserved evidence of one operation.
  DiagnosticOperation* = "sas_diagnostics"
    ## The name of the diagnostic operation.

type
  DiagnosticSubject* = object
    ## The physical medium the document is bound to.
    ##
    ## Every field is copied from the identity-bound device record that the
    ## operation selected. A document whose subject does not match the medium
    ## it is presented with is **not** that medium's evidence.
    deviceKey*: string
    registration*: string
    kernelName*: string
    wwn*: string
    serial*: string
    vendor*: string
    model*: string
    firmware*: string
    capacityBytes*: string
    transport*: string

  CommandEvidence* = object
    ## One command's preserved evidence.
    id*: string
    command*: string
    question*: string
      ## The name of the **logical question** this command answers. Two
      ## commands of one question share it, so a reader can see that a header
      ## probe and its expansion are one question's evidence rather than two.
    attempt*: int
      ## The one-based sequence of this command within its logical question.
      ## `1` is the planned command; `2` is the one permitted expansion.
    cdb*: string
      ## The exact validated command bytes.
    timeoutMs*: int
    ioctlOk*: bool
    ioctlErrno*: int
    scsiStatus*: int
    hostStatus*: int
    driverStatus*: int
    residual*: int
    support*: string
    outcome*: string
    senseClass*: string
    sense*: string
    requestedLength*: int
    availableLength*: int
    rawLength*: int
    rawDigest*: string
      ## The digest of the whole response.
    retainedDigest*: string
      ## The digest of the preserved prefix. It differs from `rawDigest`
      ## only when the evidence was truncated, and then the document says
      ## so instead of presenting a prefix digest as the response.
    senseHex*: string
    rawHex*: string
    truncated*: bool
    timestamp*: string
    decoder*: string

  DiagnosticAssessment* = object
    ## What the operation established, as distinct statements.
    ##
    ## The assessment of the operation's **completeness** is not an
    ## assessment of the **medium**: a complete diagnostic set says that
    ## every question was answered, and it never says that the medium is fit
    ## for service.
    plannedCommands*: int
    executedCommands*: int
      ## The commands that were actually issued. A question the guard
      ## refused, or that the plan could not express, is not executed, and a
      ## preserved evidence row for it does not make it one.
    issuedCommands*: int
      ## The same count, named for what it is.
    plannedQuestions*: int
      ## The logical questions the plan names. This is the plan's own size and
      ## does not change when one question needs two transport commands.
    attemptedQuestions*: int
      ## The logical questions for which at least one transport command
      ## actually reached the question - a command that returned an answer or
      ## a device rejection. A question refused before its first command was
      ## not attempted.
    answeredQuestions*: int
      ## The logical questions whose authoritative response answered the
      ## question (observed or truncated). A header probe and its expansion
      ## count as **one** answered question.
    unsupportedQuestions*: int
      ## The logical questions whose authoritative response established that
      ## the device does not support the page or subpage.
    unattemptedQuestions*: int
      ## The logical questions no command was ever issued for.
    transportCommands*: int
      ## The actual transport commands issued, counted per command rather than
      ## per question. It exceeds `attemptedQuestions` exactly when a
      ## length-driven expansion was issued.
    acquisitionExpansions*: int
      ## The logical questions whose acquisition actually **issued** the one
      ## permitted length-driven expansion. An expansion the guarded boundary
      ## refused never reached the device and is not counted here.
    refusedExpansions*: int
      ## The expansion attempts the guarded boundary refused before they
      ## reached the device. They are recorded as their own evidence row and
      ## counted separately, so a refused attempt is never read as an issued
      ## command.
    answeredCommands*: int
      ## The issued commands that carried a usable response.
    refusedCommands*: int
      ## The questions the operation guard refused before they reached the
      ## device.
    unattemptedCommands*: int
      ## The questions no command was ever built for.
    observedPages*: int
    unsupportedPages*: int
    commandUnsupported*: int
      ## The probes whose operation code the device rejected. This is a
      ## command-family statement and is never counted as a page statement.
    failedPages*: int
    pendingDefects*: string
      ## `observed`, `unsupported`, `unavailable`, `malformed`, `truncated`,
      ## `transport_failed`, `timed_out`, `permission_denied` or
      ## `not_attempted`.
    backgroundScan*: string
    missingMeasurements*: seq[string]
      ## The measurements the operation did not establish. An empty list is
      ## part of what `complete` means.
    enumerationProblems*: int
      ## The supported-pages enumerations that did not establish a complete
      ## advertisement: malformed, unhonoured, truncated or never answered.
      ## An incomplete advertisement names what it saw and never what it did
      ## not see, so an operation that carries one cannot call its capability
      ## evidence complete - even when every measurement it took is valid.
    contradictoryPages*: int
      ## The probes whose advertisement and answer disagreed. The
      ## contradiction is preserved on the capability record; it is counted
      ## here because it also withholds a claim of complete evidence.
    completeness*: string
      ## `complete`, `partial` or `failed`.
    detail*: string

  DiagnosticReport* = object
    ## The whole document.
    schemaVersion*: int
    subject*: DiagnosticSubject
    operation*: string
    timestamp*: string
    plan*: seq[string]
      ## The names of the questions the operation planned, in order. The
      ## roster the operation planned is part of the document, so a reader
      ## can compare it with the roster of commands in `commandEvidence`
      ## without a second source.
    ordinaryEnumeration*: PageAdvertisement
    subpageEnumeration*: PageAdvertisement
    capabilities*: seq[CapabilityRecord]
    observations*: seq[Observation]
    pendingDefects*: PendingDefects
    backgroundScan*: BackgroundScan
    selfTestHistory*: SelfTestHistory
    errorCounters*: seq[ErrorCounters]
    nonMediumErrors*: NonMediumErrors
    temperature*: TemperatureReading
    lifetimeCycles*: LifetimeCycles
    portInventory*: PortInventory
    informationalExceptions*: InformationalExceptions
      ## The decoded standard informational-exceptions page (0x2F/0x00).
    commandEvidence*: seq[CommandEvidence]
    limitations*: seq[string]
    assessment*: DiagnosticAssessment
    evidenceBytes*: int
    evidenceComplete*: bool

  DiagnosticQuestion* = object
    ## One planned question of a diagnostic operation.
    ##
    ## The question carries the page it addresses and the **exact command**
    ## it was validated into, so the composition asks the command the plan
    ## established rather than one it rebuilt from a label.
    name*: string
    page*: PageIdentity
    command*: DiagnosticCommand
    built*: BuiltCommand
    refusal*: string

  DiagnosticQuestionSet* = object
    ## The questions one diagnostic operation asks, in order.
    ##
    ## There is exactly one set. It is the operation's coverage: the
    ## commands, their order and their allocations are read from here and
    ## from nowhere else.
    questions*: seq[DiagnosticQuestion]
    refused*: seq[string]

proc digestOf*(data: seq[byte]): string =
  ## The SHA-256 digest of a response, as lowercase hexadecimal.
  ##
  ## The digest binds a decoded observation to the bytes it came from. It is
  ## an integrity check over those bytes; it says nothing about where the
  ## bytes came from, and this document never presents it as provenance.
  if data.len == 0:
    return sha256(newSeq[byte](0))
  sha256(data)

proc hexOf*(data: seq[byte]): string =
  ## The lowercase hexadecimal text of a bounded response.
  const Digits = "0123456789abcdef"
  result = newStringOfCap(data.len * 2)
  for b in data:
    result.add Digits[int(b shr 4)]
    result.add Digits[int(b and 0x0f)]

proc subjectOf*(device: DeviceRecord): DiagnosticSubject =
  ## The subject of a diagnostic document, taken from the device record.
  result.deviceKey = device.major & ":" & device.minor
  result.registration = device.diskSequence
  result.kernelName = device.kernelName
  result.wwn = device.wwn
  result.serial = device.serial
  result.vendor = device.vendor
  result.model = device.model
  result.firmware = device.firmware
  result.capacityBytes = device.capacityBytes
  result.transport = transportName(device.transport)

proc evidenceOf*(id: string, record: CapabilityRecord, raw: seq[byte],
                 budget: var int): CommandEvidence =
  ## One bounded evidence record, with its own bound and the operation
  ## budget applied.
  var bytes = raw
  var truncated = false
  if bytes.len > MaxCommandEvidenceBytes:
    bytes.setLen(MaxCommandEvidenceBytes)
    truncated = true
  if budget < 0:
    budget = 0
  if bytes.len > budget:
    bytes.setLen(budget)
    truncated = true
  budget -= bytes.len
  CommandEvidence(id: id, command: record.command, cdb: record.cdb,
                  timeoutMs: record.timeoutMs, ioctlOk: record.ioctlOk,
                  ioctlErrno: record.ioctlErrno,
                  scsiStatus: record.scsiStatus,
                  hostStatus: record.hostStatus,
                  driverStatus: record.driverStatus,
                  residual: record.residual,
                  support: supportName(record.support),
                  outcome: outcomeName(record.outcome),
                  senseClass: record.senseClass,
                  sense: senseText(record.sense),
                  senseHex: hexOf(record.sense.raw),
                  requestedLength: record.requestedLength,
                  availableLength: record.availableLength,
                  rawLength: raw.len, rawDigest: digestOf(raw),
                  retainedDigest: digestOf(bytes),
                  rawHex: hexOf(bytes), truncated: truncated,
                  timestamp: record.timestamp, decoder: record.decoder)

# A page that did not answer is reported by constructing its decode result
# with the transport outcome and an empty record set, at the call site. A
# refusal is not a malformed answer, so the decoder outcome is the transport
# outcome and never `doMalformed`.



proc sourceOf(device: DeviceRecord): string =
  ## The stable name of the device an observation was taken from.
  if device.kernelName.len > 0: "/dev/" & device.kernelName
  elif device.major.len > 0: device.major & ":" & device.minor
  else: ""

proc evidenceRefOf*(report: DiagnosticReport, pageCode, subpageCode: int): string =
  ## The command-evidence identity of one page, or the empty string.
  ##
  ## An observation that came from a decoded page names the command it came
  ## from, so a reader can walk from the value to the exact response and its
  ## digest without guessing which question produced it.
  for record in report.capabilities:
    if record.page.pageCode == pageCode and
       record.page.subpageCode == subpageCode:
      return record.evidenceId
  ""

proc boundTo(reference, field: string): string =
  ## A source field, bound to the command evidence it came from.
  if reference.len > 0: field & " via " & reference else: field

# The composition below runs the finalization stages it owns. They are
# declared here because the composition precedes them in the file and a
# reader should meet the composition first.
proc emitObservations*(report: var DiagnosticReport, source: string)
proc assess*(report: var DiagnosticReport, plan: DiagnosticQuestionSet)

proc runDiagnosticComposition*(send: DiagnosticTransport, device: DeviceRecord,
                               plan: DiagnosticQuestionSet, timestamp: string,
                               clock: proc (): string {.closure, gcsafe.} = nil):
    DiagnosticReport =
  ## Ask every question of the plan, in the order the plan gives, and return
  ## the **finalized** document.
  ##
  ## This is the one authoritative composition of a diagnostic operation. It
  ## performs the acquisition (one command per planned question, through the
  ## transport it was given), the decoding, the observation emission and the
  ## assessment, in that order, and it returns the document a reader can
  ## recompute from the raw bytes it carries. The executor uses this
  ## composition and nothing else: a caller that assembled the same stages by
  ## hand would be exercising a composition production does not use.
  ##
  ## Nothing here activates a scan, starts a test, resets a counter or writes
  ## to the medium: the transport is data-in by construction.
  result.schemaVersion = DiagnosticSchemaVersion
  result.subject = subjectOf(device)
  result.operation = DiagnosticOperation
  result.timestamp = timestamp
  result.plan = @[]
  for planned in plan.questions:
    result.plan.add planned.name
  result.ordinaryEnumeration = PageAdvertisement(declaredLength: -1)
  result.subpageEnumeration = PageAdvertisement(declaredLength: -1)
  result.capabilities = @[]
  result.observations = @[]
  result.commandEvidence = @[]
  result.errorCounters = @[]
  result.limitations = @[]
  result.limitations.add("the protocol-specific port page is preserved as " &
    "an inventory of parameter codes and bytes; per-PHY counters are " &
    "observed through sysfs and are never decoded from those bytes")
  result.evidenceComplete = true
  var budget = MaxDiagnosticEvidenceBytes
  var sequence = 0

  # The instant of each command is the instant it was observed. A caller
  # that supplies no clock cannot distinguish the commands of one operation
  # by time, and the document then carries the operation instant for every
  # command rather than pretending to a precision it does not have.
  proc observedAt(): string =
    if clock.isNil: timestamp else: clock()

  for planned in plan.questions:
    if sequence >= MaxDiagnosticCommands:
      result.limitations.add("the command bound was reached: the remaining " &
        "questions of the plan were not attempted")
      result.evidenceComplete = false
      break
    inc sequence
    let baseId = "cmd-" & $sequence
    # The bounded acquisition asks the logical question and, when the
    # validated header of the response declares more than the response
    # carried, spends the one permitted length-driven expansion.
    var acquired = acquire(send, planned.command, observedAt, budget)
    # Every actual transport command keeps its own evidence identity, CDB,
    # timestamp, outcome and raw digest. A header probe and its expansion are
    # two commands of **one** logical question, so they share `question` and
    # differ only in `attempt`.
    var authoritativeId = baseId
    for attempt in acquired.attempts:
      let attemptId = if attempt.sequence == 1: baseId
                      else: baseId & "." & $attempt.sequence
      if attempt.sequence == acquired.authoritative:
        authoritativeId = attemptId
      var attemptEvidence =
        evidenceOf(attemptId, attempt.record, attempt.raw, budget)
      attemptEvidence.question = planned.name
      attemptEvidence.attempt = attempt.sequence
      result.commandEvidence.add attemptEvidence
    var record = acquired.record
    let raw = acquired.raw
    record.evidenceId = authoritativeId
    # The acquisition's own limit is published as an explicit limitation, so a
    # consumer can distinguish "the page is complete" from "the page is a
    # prefix we could not expand" without re-deriving it from the header.
    if acquired.limit != alNone and acquired.limitDetail.len > 0:
      result.limitations.add("acquisition of " & planned.name & ": " &
        acquired.limitDetail)

    if isEnumeration(record.page):
      # The enumeration is decoded once, by its own grammar, and it is kept
      # apart from the direct probes: an enumeration that failed says
      # nothing about a page that answered.
      if record.page.subpageCode == 0x00:
        result.ordinaryEnumeration = record.advertisement
      else:
        result.subpageEnumeration = record.advertisement
        if record.outcome in {doObserved, doTruncated} and
           not record.advertisement.honoured:
          result.limitations.add("the supported-subpage enumeration was not " &
            "honoured by the device; the ordinary enumeration keeps its own " &
            "validity")
      result.capabilities.add record
      continue

    # ---- the advertisement is compared only when it is itself valid --------
    #
    # An enumeration that was malformed, unhonoured, truncated or never
    # answered establishes neither the presence nor the absence of a page.
    # Comparing a probe against it would turn a failed advertisement into a
    # contradiction about a page that answered perfectly well.
    let ordinaryValid = result.ordinaryEnumeration.complete
    let subpageValid = result.subpageEnumeration.complete
    let named =
      (ordinaryValid and advertises(result.ordinaryEnumeration, record.page)) or
      (subpageValid and advertises(result.subpageEnumeration, record.page))
    let absentEverywhere = ordinaryValid and subpageValid and
      not advertises(result.ordinaryEnumeration, record.page) and
      not advertises(result.subpageEnumeration, record.page)
    if record.support == csUnknown and named:
      record.support = csAdvertised
      record.evidence = if record.evidence.len == 0:
                          "advertised in the supported pages enumeration"
                        else:
                          record.evidence & "; advertised in the supported " &
                            "pages enumeration"
    elif record.support == csObservedUnsupported and named:
      record.support = csContradictory
      record.evidence = record.evidence & "; the page was advertised by a " &
        "complete enumeration"
    elif record.support == csObservedSupported and absentEverywhere:
      record.support = csContradictory
      record.evidence = "the page answered but neither complete enumeration " &
        "advertised it"
    result.capabilities.add record

    let answered = record.outcome in {doObserved, doTruncated}
    case record.page.pageCode
    of 0x15:
      if record.page.subpageCode == 0x01:
        if answered:
          result.pendingDefects =
            decodePendingDefects(parseLogPage(raw, 0x15, 0x01))
        else:
          result.pendingDefects = PendingDefects(outcome: record.outcome,
            detail: (if record.detail.len > 0: record.detail
                     else: record.evidence), decoder: record.decoder)
      else:
        if answered:
          result.backgroundScan =
            decodeBackgroundScan(parseLogPage(raw, 0x15, 0x00))
        else:
          result.backgroundScan = BackgroundScan(outcome: record.outcome,
            detail: (if record.detail.len > 0: record.detail
                     else: record.evidence), decoder: record.decoder)
    of 0x02, 0x03, 0x05:
      let direction = (if record.page.pageCode == 0x02: "write"
                       elif record.page.pageCode == 0x03: "read" else: "verify")
      if answered:
        result.errorCounters.add decodeErrorCounters(
          parseLogPage(raw, record.page.pageCode, 0x00), direction)
      else:
        result.errorCounters.add ErrorCounters(direction: direction,
          outcome: record.outcome,
          detail: (if record.detail.len > 0: record.detail
                   else: record.evidence), decoder: record.decoder)
    of 0x06:
      if answered:
        result.nonMediumErrors =
          decodeNonMediumErrors(parseLogPage(raw, 0x06, 0x00))
      else:
        result.nonMediumErrors = NonMediumErrors(outcome: record.outcome,
          detail: (if record.detail.len > 0: record.detail
                   else: record.evidence), decoder: record.decoder)
    of 0x0d:
      if answered:
        result.temperature =
          decodeTemperature(parseLogPage(raw, 0x0d, 0x00))
      else:
        result.temperature = TemperatureReading(outcome: record.outcome,
          detail: (if record.detail.len > 0: record.detail
                   else: record.evidence), decoder: record.decoder)
    of 0x0e:
      if answered:
        result.lifetimeCycles =
          decodeLifetimeCycles(parseLogPage(raw, 0x0e, 0x00))
      else:
        result.lifetimeCycles = LifetimeCycles(outcome: record.outcome,
          detail: (if record.detail.len > 0: record.detail
                   else: record.evidence), decoder: record.decoder)
    of 0x10:
      if answered:
        result.selfTestHistory = decodeSelfTestHistory(raw)
      else:
        result.selfTestHistory = SelfTestHistory(outcome: record.outcome,
          detail: (if record.detail.len > 0: record.detail
                   else: record.evidence), decoder: record.decoder)
    of 0x18:
      if answered:
        result.portInventory =
          decodePortInventory(parseLogPage(raw, 0x18, 0x00))
      else:
        result.portInventory = PortInventory(outcome: record.outcome,
          detail: (if record.detail.len > 0: record.detail
                   else: record.evidence), decoder: record.decoder)
    of 0x2f:
      # The standard informational-exceptions page. It is decoded through its
      # own grammar; a response that did not answer leaves the page's transport
      # outcome stated and no invented ASC/ASCQ/temperature.
      if answered:
        result.informationalExceptions = decodeInformationalExceptions(raw)
      else:
        result.informationalExceptions = InformationalExceptions(
          outcome: record.outcome,
          detail: (if record.detail.len > 0: record.detail
                   else: record.evidence), decoder: record.decoder)
    else:
      discard
  result.evidenceBytes = MaxDiagnosticEvidenceBytes - budget

  # ---- the finalized document ----------------------------------------------
  #
  # The observations are emitted from the decoded document and the
  # assessment is computed from it, here, so that every consumer of the
  # composition receives a document that states its own observations and its
  # own completeness. A caller that had to run these stages itself would be
  # running a composition production does not use.
  emitObservations(result, sourceOf(device))
  assess(result, plan)

proc statusOf(outcome: DiagnosticOutcome, support: CapabilitySupport):
    ObservationStatus =
  ## The observation status that a diagnostic outcome and support state
  ## together justify.
  ##
  ## Only command-specific evidence of an unsupported page yields
  ## `unsupported`; a transport failure, a timeout, a refusal by permission
  ## or a page that was never attempted yields `unavailable`, because the
  ## capability was not established. A malformed answer is `invalid`.
  case outcome
  of doObserved, doTruncated:
    return osObserved
  of doMalformed:
    return osInvalid
  of doDeviceRejected:
    if support == csObservedUnsupported:
      return osUnsupported
    return osUnavailable
  of doUnavailable, doTransportFailed, doTimedOut, doPermissionDenied,
     doNotAttempted, doRefusedByAuthority:
    return osUnavailable

proc observationOf(name: string, counter: Counter, source: string,
                   collectedAt: string, reference = ""): Observation =
  ## One observation of one counter.
  ##
  ## `reference` is the identity of the command evidence the counter was read
  ## from. A counter observation without it would name the parameter it came
  ## from but not the command, and a reader could not walk from the value to
  ## the response.
  if counter.present:
    Observation(name: name, status: osObserved, value: counter.value,
                unit: counter.unit, source: source,
                sourceField: boundTo(reference, counterKindName(counter.kind)),
                collectedAt: collectedAt)
  else:
    Observation(name: name, status: osUnavailable, value: "",
                unit: counter.unit, source: source,
                sourceField: boundTo(reference, counterKindName(counter.kind)),
                collectedAt: collectedAt,
                reason: "the device did not report this counter")

proc commandInstantOf*(report: DiagnosticReport, pageCode, subpageCode: int):
    string =
  ## The instant the command that addressed one page was observed.
  ##
  ## An observation of a measurement comes from exactly one command, and the
  ## instant that command was observed is the instant the measurement was
  ## taken. Falling back to the operation instant would stamp a measurement
  ## with a time at which it may not have been taken, so the fallback is used
  ## only when the operation established no such command at all.
  for record in report.capabilities:
    if record.page.pageCode == pageCode and
       record.page.subpageCode == subpageCode and record.timestamp.len > 0:
      return record.timestamp
  report.timestamp

proc pendingDefectObservation*(report: DiagnosticReport, source: string):
    Observation =
  ## The dedicated pending defect count of the diagnostic operation.
  ##
  ## This is the **only** place in the diagnostic pathway where the name
  ## `scsi.pending_defect_count` is produced, and it is produced from the
  ## dedicated pending defects page alone. It is never produced from a
  ## background scan result, from an empty event list, from a grown defect
  ## count or from the success of any other command.
  var support = csUnknown
  var reference = ""
  for record in report.capabilities:
    if record.page.pageCode == 0x15 and record.page.subpageCode == 0x01:
      support = record.support
      reference = record.evidenceId
  # The count is observed only when the count parameter was actually read.
  # A page that answered but did not carry the parameter - or carried it
  # truncated or twice - establishes no count, and an empty observed value
  # would be a fabricated zero in everything but name.
  let status = if report.pendingDefects.countObserved:
                 statusOf(report.pendingDefects.outcome, support)
               elif report.pendingDefects.outcome in {doMalformed, doTruncated}:
                 osInvalid
               else:
                 osUnavailable
  result = Observation(name: "scsi.pending_defect_count", status: status,
    value: (if status == osObserved: report.pendingDefects.count else: ""),
    unit: "defects", source: source,
    sourceField: boundTo(reference, "0x15/0x01 parameter 0x0000"),
    collectedAt: commandInstantOf(report, 0x15, 0x01),
    reason: report.pendingDefects.detail)
  if status != osObserved and result.reason.len == 0:
    result.reason = "the pending defect count was not established: " &
      outcomeName(report.pendingDefects.outcome)

proc emitObservations*(report: var DiagnosticReport, source: string) =
  ## Turn the decoded document into observations.
  ##
  ## Capability observations and measurement observations are kept apart: a
  ## capability name never carries a measured value, and a measurement is
  ## never published for a page that did not answer.
  report.observations = @[]
  # Each observation is stamped with the instant of the command it came from,
  # not with the instant the operation started. The operation may take a
  # minute or more, and a measurement stamped with the start of the operation
  # would claim to have been taken at a time at which that command had not
  # been issued.
  let scanInstant = commandInstantOf(report, 0x15, 0x00)
  let nonMediumInstant = commandInstantOf(report, 0x06, 0x00)
  let temperatureInstant = commandInstantOf(report, 0x0d, 0x00)
  let lifetimeInstant = commandInstantOf(report, 0x0e, 0x00)
  let historyInstant = commandInstantOf(report, 0x10, 0x00)
  report.observations.add pendingDefectObservation(report, source)
  let scanRef = evidenceRefOf(report, 0x15, 0x00)
  let scan = report.backgroundScan
  let scanStatus = if scan.statusPresent: statusOf(scan.outcome, csUnknown)
                   elif scan.outcome in {doMalformed, doTruncated}: osInvalid
                   else: statusOf(scan.outcome, csUnknown)
  report.observations.add Observation(name: "scsi.background_scan_status",
    status: (if scan.statusPresent: osObserved else: scanStatus),
    value: (if scan.statusPresent: scan.statusName else: ""), unit: "state",
    source: source,
    sourceField: boundTo(scanRef, "0x15/0x00 status parameter"),
    collectedAt: scanInstant,
    reason: (if scan.statusPresent: "" else: scan.detail))
  if scan.statusPresent and scan.accumulatedPowerOnMinutes.len > 0:
    report.observations.add Observation(
      name: "scsi.background_power_on_minutes", status: osObserved,
      value: scan.accumulatedPowerOnMinutes, unit: "minutes", source: source,
      sourceField: boundTo(scanRef, "0x15/0x00 accumulated power on time"),
      collectedAt: scanInstant)
    report.observations.add Observation(
      name: "scsi.background_power_on_hours", status: osDerived,
      value: scan.accumulatedPowerOnHours, unit: "hours", source: source,
      sourceField: boundTo(scanRef, "0x15/0x00 accumulated power on time " &
        "divided by 60"), collectedAt: scanInstant)
  else:
    report.observations.add Observation(
      name: "scsi.background_power_on_minutes", status: scanStatus, value: "",
      unit: "minutes", source: source,
      sourceField: boundTo(scanRef, "0x15/0x00 accumulated power on time"),
      collectedAt: scanInstant, reason: scan.detail)
  for counters in report.errorCounters:
    let prefix = "scsi." & counters.direction & "_errors"
    let directionPage = (if counters.direction == "write": 0x02
                         elif counters.direction == "read": 0x03 else: 0x05)
    let instant = commandInstantOf(report, directionPage, 0x00)
    let reference = evidenceRefOf(report, directionPage, 0x00)
    report.observations.add observationOf(prefix & ".corrected_total",
      counters.totalErrorsCorrected, source, instant, reference)
    report.observations.add observationOf(prefix & ".uncorrected_total",
      counters.totalUncorrectedErrors, source, instant, reference)
    report.observations.add observationOf(prefix & ".bytes_processed",
      counters.totalBytesProcessed, source, instant, reference)
    report.observations.add observationOf(prefix & ".correction_invocations",
      counters.correctionAlgorithmInvocations, source, instant, reference)
  report.observations.add observationOf("scsi.non_medium_errors",
    report.nonMediumErrors.count, source, nonMediumInstant,
    evidenceRefOf(report, 0x06, 0x00))
  report.observations.add observationOf("scsi.temperature_current",
    report.temperature.current, source, temperatureInstant,
    evidenceRefOf(report, 0x0d, 0x00))
  # ---- the standard informational exceptions page -------------------------
  # The page 0x2F observation is published beside the 0x0D temperature
  # observation, never on top of it: the two pages are separate observations,
  # each stamped with the instant of the command that produced it, so a reader
  # can compare them instead of having one silently replace the other.
  let infoInstant = commandInstantOf(report, 0x2f, 0x00)
  let infoRef = evidenceRefOf(report, 0x2f, 0x00)
  let info = report.informationalExceptions
  # The page's own outcome decides what an **absent field** means, and it never
  # decides that the absence was an observation. A page that answered without a
  # field established no value for it, so the field is `unavailable`; a page
  # that was cut off or malformed established nothing that can be trusted, so
  # the field is `invalid`. Neither is a zero and neither is an empty observed
  # value: the defect this replaces published `observed` with an empty value
  # for a field the page never carried, which reads as a measurement of
  # nothing.
  let infoAbsentStatus =
    if info.outcome in {doMalformed, doTruncated}: osInvalid
    else: osUnavailable
  # A field is observed only when the page **answered** and the field is
  # present. The page has to have answered first: a zero-valued struct field of
  # an unanswered page (an unattempted, refused, rejected or failed question)
  # would otherwise read as an observed `0x00`, which is the fabrication this
  # guard removes.
  let infoAnswered = info.outcome in {doObserved, doTruncated}
  report.observations.add Observation(name: "scsi.informational_exception_asc",
    status: (if infoAnswered and info.asc >= 0: osObserved
             else: infoAbsentStatus),
    value: (if infoAnswered and info.asc >= 0:
              informationalExceptionsAscText(info) else: ""),
    unit: "additional_sense_code", source: source,
    sourceField: boundTo(infoRef, "0x2F/0x00 parameter 0x0000 byte 0"),
    collectedAt: infoInstant,
    reason: (if infoAnswered and info.asc >= 0: "" else: info.detail))
  report.observations.add Observation(name: "scsi.informational_exception_ascq",
    status: (if infoAnswered and info.ascq >= 0: osObserved
             else: infoAbsentStatus),
    value: (if infoAnswered and info.ascq >= 0:
              informationalExceptionsAscqText(info) else: ""),
    unit: "additional_sense_code_qualifier", source: source,
    sourceField: boundTo(infoRef, "0x2F/0x00 parameter 0x0000 byte 1"),
    collectedAt: infoInstant,
    reason: (if infoAnswered and info.ascq >= 0: "" else: info.detail))
  # The temperature the informational-exceptions page reports is a second
  # source of temperature. It is named for its page and keeps its own instant:
  # it never overwrites scsi.temperature_current, and an unavailable value is
  # the empty string with an unavailable status rather than a fabricated zero.
  report.observations.add Observation(
    name: "scsi.informational_exceptions_temperature",
    status: (if infoAnswered and info.temperature.len > 0: osObserved
             else: infoAbsentStatus),
    value: (if infoAnswered: info.temperature else: ""),
    unit: (if info.temperatureUnit.len > 0: info.temperatureUnit
           else: "celsius"),
    source: source,
    sourceField: boundTo(infoRef, "0x2F/0x00 parameter 0x0000 byte 2"),
    collectedAt: infoInstant,
    reason: (if infoAnswered and info.temperature.len > 0: ""
             else: info.detail))
  let cycleReference = evidenceRefOf(report, 0x0e, 0x00)
  report.observations.add observationOf("scsi.start_stop_count",
    report.lifetimeCycles.accumulatedStartStopCycles, source, lifetimeInstant,
    cycleReference)
  report.observations.add observationOf("scsi.load_unload_count",
    report.lifetimeCycles.accumulatedLoadUnloadCycles, source,
    lifetimeInstant, cycleReference)
  report.observations.add observationOf("scsi.specified_start_stop_cycles",
    report.lifetimeCycles.specifiedStartStopCycles, source, lifetimeInstant,
    cycleReference)
  report.observations.add observationOf("scsi.specified_load_unload_cycles",
    report.lifetimeCycles.specifiedLoadUnloadCycles, source, lifetimeInstant,
    cycleReference)
  let lifetimeRef = evidenceRefOf(report, 0x0e, 0x00)
  if report.lifetimeCycles.manufacturedYear.len > 0:
    report.observations.add Observation(
      name: "scsi.manufactured_year", status: osObserved,
      value: report.lifetimeCycles.manufacturedYear, unit: "year",
      source: source,
      sourceField: boundTo(lifetimeRef, "0x0e/0x00 parameter 0x0001"),
      collectedAt: lifetimeInstant)
    report.observations.add Observation(
      name: "scsi.manufactured_week", status: osObserved,
      value: report.lifetimeCycles.manufacturedWeek, unit: "week",
      source: source,
      sourceField: boundTo(lifetimeRef, "0x0e/0x00 parameter 0x0001"),
      collectedAt: lifetimeInstant)
  let history = report.selfTestHistory
  let historyRef = evidenceRefOf(report, 0x10, 0x00)
  # The number of entries is a measurement only when the whole entry list was
  # decoded. A truncated or malformed list has a prefix count, and publishing
  # that prefix as "the self-test entries" would promote a fragment of the
  # page to the page's answer.
  let entriesStatus =
    if history.outcome in {doObserved, doTruncated} and not history.complete:
      osInvalid
    else:
      statusOf(history.outcome, csUnknown)
  report.observations.add Observation(name: "scsi.self_test_entries",
    status: (if history.complete: osObserved else: entriesStatus),
    value: (if history.complete: $history.entries.len else: ""),
    unit: "entries", source: source,
    sourceField: boundTo(historyRef, "0x10/0x00"),
    collectedAt: historyInstant, reason: history.detail)
  for entry in history.entries:
    report.observations.add Observation(
      name: "scsi.self_test_" & $entry.index & ".result", status: osObserved,
      value: entry.resultName, unit: "state", source: source,
      sourceField: boundTo(historyRef, "0x10/0x00 result code " &
        $entry.resultCode), collectedAt: historyInstant)
  for record in report.capabilities:
    report.observations.add Observation(
      name: "scsi.capability." & record.page.pageCode.toHex(2) & "_" &
        record.page.subpageCode.toHex(2),
      status: (if record.support == csObservedSupported: osObserved
               else: statusOf(record.outcome, record.support)),
      value: supportName(record.support), unit: "capability",
      source: source, sourceField: boundTo(record.evidenceId, record.command),
      collectedAt: record.timestamp, reason: record.evidence)

proc assess*(report: var DiagnosticReport, plan: DiagnosticQuestionSet) =
  ## State what the operation established, in terms of the operation.
  ##
  ## The completeness of a diagnostic operation is not a statement about the
  ## medium. A complete operation says that every planned question was asked
  ## and answered; it says nothing about surface readability and it is never
  ## a media acceptance.
  ##
  ## The counts are counted, not inferred: a command the guard refused or the
  ## builder could not express was never issued, so it is not an executed
  ## command, and an evidence row that exists for it is a record of a
  ## question that was not put to the device.
  let planned = plan.questions.len
  var issued = 0
  var answered = 0
  var refused = 0
  var unattempted = 0
  var observed = 0
  var unsupported = 0
  var commandUnsupported = 0
  var failed = 0
  var truncatedPages = 0
  var enumerationProblems = 0
  var contradictions = 0
  for record in report.capabilities:
    case record.support
    of csObservedSupported: inc observed
    of csObservedUnsupported: inc unsupported
    of csCommandUnsupported: inc commandUnsupported
    of csContradictory: inc contradictions
    else: discard
    if isEnumeration(record.page) and not record.advertisement.complete:
      # Malformed, unhonoured, truncated and unanswered enumerations all say
      # the same thing about what was not established: the advertisement is
      # not a complete statement, so the operation cannot claim complete
      # capability evidence. The measurements it did take keep their own
      # validity - it is the claim to completeness that is withheld.
      inc enumerationProblems
    if record.outcome == doTruncated:
      # A truncated answer carries a prefix of the page. The prefix can hold
      # an independently valid count, but it cannot establish that the page
      # was read in full, so it never lets the operation call itself
      # complete.
      inc truncatedPages
    case record.outcome
    of doRefusedByAuthority: inc refused
    of doNotAttempted: inc unattempted
    else:
      inc issued
      if record.outcome in {doObserved, doTruncated}:
        inc answered
    if record.outcome in {doTransportFailed, doTimedOut, doPermissionDenied}:
      inc failed
  # The logical-question counts are counted from the plan and the capabilities,
  # while the transport-command count is counted from the evidence rows: a
  # header probe and its expansion are two commands of **one** question, and
  # the two must not be confused for two answered questions.
  var attemptedQuestions = 0
  var answeredQuestions = 0
  var unsupportedQuestions = 0
  var acquisitionExpansions = 0
  var refusedExpansions = 0
  for record in report.capabilities:
    if record.outcome notin {doNotAttempted, doRefusedByAuthority}:
      inc attemptedQuestions
    if record.outcome in {doObserved, doTruncated}:
      inc answeredQuestions
    if record.support == csObservedUnsupported:
      inc unsupportedQuestions
  for evidence in report.commandEvidence:
    if evidence.attempt > 1:
      # An expansion attempt is an issued command only when it actually reached
      # the transport. A refusal at the guarded boundary keeps its evidence row
      # - the attempt happened - but no command was issued, so it is counted as
      # a refused expansion and never as an issued one.
      if evidence.outcome == "refused_by_authority":
        inc refusedExpansions
      elif evidence.outcome != "not_attempted":
        inc acquisitionExpansions
  var transportCommands = 0
  for evidence in report.commandEvidence:
    if evidence.attempt == 1:
      # Only an attempt that reached the question is a transport command. A
      # question refused before its first command leaves one evidence row with
      # outcome `refused_by_authority` and no transport command.
      if evidence.outcome notin ["not_attempted", "refused_by_authority"]:
        inc transportCommands
    else:
      if evidence.outcome notin ["not_attempted", "refused_by_authority"]:
        inc transportCommands
  report.assessment.plannedCommands = planned
  report.assessment.issuedCommands = issued
  report.assessment.executedCommands = issued
  report.assessment.answeredCommands = answered
  report.assessment.refusedCommands = refused
  report.assessment.unattemptedCommands = unattempted
  report.assessment.plannedQuestions = planned
  report.assessment.attemptedQuestions = attemptedQuestions
  report.assessment.answeredQuestions = answeredQuestions
  report.assessment.unsupportedQuestions = unsupportedQuestions
  report.assessment.unattemptedQuestions = planned - attemptedQuestions
  report.assessment.transportCommands = transportCommands
  report.assessment.acquisitionExpansions = acquisitionExpansions
  report.assessment.refusedExpansions = refusedExpansions
  report.assessment.observedPages = observed
  report.assessment.unsupportedPages = unsupported
  report.assessment.commandUnsupported = commandUnsupported
  report.assessment.failedPages = failed
  report.assessment.pendingDefects = outcomeName(report.pendingDefects.outcome)
  report.assessment.backgroundScan = outcomeName(report.backgroundScan.outcome)
  # A measurement is established only when it was observed, or when the
  # device said in so many words that the page is not supported. A
  # malformed, truncated, unavailable, refused or unattempted measurement is
  # a missing measurement, and a missing measurement keeps the evidence from
  # being complete: a command that was answered is not a measurement that
  # was obtained.
  #
  # The list is derived from the plan, so every page the operation asked
  # about - the three error-counter directions included - is accounted for,
  # and no page outside the plan is.
  # The decoded outcome of one planned measurement. A page that answered
  # without the quantity it was asked for did not establish that quantity:
  # the transport outcome says the answer arrived, the decoded outcome says
  # whether the measurement was obtained.
  proc measurementOutcome(report: DiagnosticReport,
                          planned: DiagnosticQuestion):
      tuple[known: bool, outcome: DiagnosticOutcome] =
    result.known = true
    case planned.page.pageCode
    of 0x02, 0x03, 0x05:
      let direction = (if planned.page.pageCode == 0x02: "write"
                       elif planned.page.pageCode == 0x03: "read" else: "verify")
      result.outcome = doNotAttempted
      for counters in report.errorCounters:
        if counters.direction == direction:
          result.outcome = counters.outcome
    of 0x06: result.outcome = report.nonMediumErrors.outcome
    of 0x0d: result.outcome = report.temperature.outcome
    of 0x0e: result.outcome = report.lifetimeCycles.outcome
    of 0x10: result.outcome = report.selfTestHistory.outcome
    of 0x15:
      result.outcome = if planned.page.subpageCode == 0x01:
                         report.pendingDefects.outcome
                       else:
                         report.backgroundScan.outcome
    of 0x18: result.outcome = report.portInventory.outcome
    else: result.known = false

  var missing: seq[string] = @[]
  for planned in plan.questions:
    if isEnumeration(planned.page):
      continue
    let decoded = measurementOutcome(report, planned)
    var established = false
    for record in report.capabilities:
      if record.page.pageCode == planned.page.pageCode and
         record.page.subpageCode == planned.page.subpageCode:
        if record.support == csObservedUnsupported:
          # The device said in so many words that the page is not supported:
          # the measurement does not exist, and its absence is established.
          established = true
        elif decoded.known:
          # The measurement is established only when the decoded page
          # produced it. A truncated page keeps its independently valid
          # quantities, and the truncation is what makes the operation
          # partial rather than missing.
          established = decoded.outcome in {doObserved, doTruncated}
        elif record.outcome in {doObserved, doTruncated}:
          established = true
    if not established:
      missing.add planned.name
  report.assessment.missingMeasurements = missing
  report.assessment.enumerationProblems = enumerationProblems
  report.assessment.contradictoryPages = contradictions
  if issued == 0:
    report.assessment.completeness = "failed"
  elif not report.evidenceComplete or issued < planned or failed > 0 or
       missing.len > 0 or truncatedPages > 0 or enumerationProblems > 0 or
       contradictions > 0:
    report.assessment.completeness = "partial"
  else:
    report.assessment.completeness = "complete"
  report.assessment.detail = "the diagnostic operation planned " & $planned &
    " question(s), issued " & $issued & ", answered " & $answered &
    ", was refused " & $refused & " and left " & $unattempted &
    " unattempted; it established " & $observed & " observed page(s), " &
    $unsupported & " unsupported page(s), " & $commandUnsupported &
    " unsupported command(s) and " & $failed & " failed transfer(s); " &
    $enumerationProblems & " enumeration(s) did not establish a complete " &
    "advertisement and " & $contradictions & " probe(s) contradicted one; " &
    "it establishes no surface coverage and no media acceptance"

proc jsonOf(subject: DiagnosticSubject): JsonNode =
  ## The subject of a diagnostic document.
  result = newJObject()
  result["device_key"] = newJString(subject.deviceKey)
  result["registration"] = newJString(subject.registration)
  result["kernel_name"] = newJString(subject.kernelName)
  result["wwn"] = newJString(subject.wwn)
  result["serial"] = newJString(subject.serial)
  result["vendor"] = newJString(subject.vendor)
  result["model"] = newJString(subject.model)
  result["firmware"] = newJString(subject.firmware)
  result["capacity_bytes"] = newJString(subject.capacityBytes)
  result["transport"] = newJString(subject.transport)

proc jsonOf(record: CapabilityRecord): JsonNode =
  ## One capability record, with its two axes and its evidence.
  result = newJObject()
  result["page"] = newJString(pageText(record.page))
  result["command"] = newJString(record.command)
  result["cdb"] = newJString(record.cdb)
  # The identity of the command evidence this record came from. Without it a
  # reader of the document can see a capability but cannot walk to the
  # response that established it.
  result["evidence_id"] = newJString(record.evidenceId)
  result["support"] = newJString(supportName(record.support))
  result["outcome"] = newJString(outcomeName(record.outcome))
  result["evidence"] = newJString(record.evidence)
  result["sense_class"] = newJString(record.senseClass)
  result["sense"] = newJString(senseText(record.sense))
  result["command_rejected"] = newJBool(record.commandRejected)
  if record.fieldRejected.len > 0:
    result["field_rejected"] = newJString(record.fieldRejected)
  result["requested_length"] = newJInt(record.requestedLength)
  result["available_length"] = newJInt(record.availableLength)
  result["raw_bytes"] = newJInt(record.rawBytes)
  result["evidence_ref"] = newJString(record.evidenceRef)
  result["timestamp"] = newJString(record.timestamp)
  result["decoder"] = newJString(record.decoder)
  if isEnumeration(record.page):
    # An enumeration states what it established about itself: whether it was
    # honoured, whether it was complete and how far it got. A reader can then
    # see that an incomplete advertisement contributed no absence.
    var advertisement = newJObject()
    advertisement["honoured"] = newJBool(record.advertisement.honoured)
    advertisement["complete"] = newJBool(record.advertisement.complete)
    advertisement["outcome"] =
      newJString(outcomeName(record.advertisement.outcome))
    advertisement["declared_length"] = newJInt(record.advertisement.declaredLength)
    advertisement["available_length"] = newJInt(record.advertisement.availableLength)
    advertisement["pairs"] = newJInt(record.advertisement.pairs.len)
    result["advertisement"] = advertisement
  if record.detail.len > 0:
    result["detail"] = newJString(record.detail)

proc jsonOf(evidence: CommandEvidence): JsonNode =
  ## One command's preserved evidence.
  result = newJObject()
  result["id"] = newJString(evidence.id)
  result["command"] = newJString(evidence.command)
  result["question"] = newJString(evidence.question)
  result["attempt"] = newJInt(evidence.attempt)
  result["cdb"] = newJString(evidence.cdb)
  result["timeout_ms"] = newJInt(evidence.timeoutMs)
  result["ioctl_ok"] = newJBool(evidence.ioctlOk)
  result["ioctl_errno"] = newJInt(evidence.ioctlErrno)
  result["scsi_status"] = newJInt(evidence.scsiStatus)
  result["host_status"] = newJInt(evidence.hostStatus)
  result["driver_status"] = newJInt(evidence.driverStatus)
  result["residual"] = newJInt(evidence.residual)
  result["support"] = newJString(evidence.support)
  result["outcome"] = newJString(evidence.outcome)
  result["requested_length"] = newJInt(evidence.requestedLength)
  result["available_length"] = newJInt(evidence.availableLength)
  result["raw_bytes"] = newJInt(evidence.rawLength)
  result["raw_sha256"] = newJString(evidence.rawDigest)
  result["retained_sha256"] = newJString(evidence.retainedDigest)
  result["sense_hex"] = newJString(evidence.senseHex)
  result["raw_hex"] = newJString(evidence.rawHex)
  result["truncated"] = newJBool(evidence.truncated)
  result["timestamp"] = newJString(evidence.timestamp)
  result["decoder"] = newJString(evidence.decoder)

proc jsonOf(observation: Observation): JsonNode =
  ## One observation, with the provenance the incumbent vocabulary carries.
  result = newJObject()
  result["name"] = newJString(observation.name)
  result["status"] = newJString(statusName(observation.status))
  result["value"] = newJString(observation.value)
  result["unit"] = newJString(observation.unit)
  result["source"] = newJString(observation.source)
  result["source_field"] = newJString(observation.sourceField)
  result["collected_at"] = newJString(observation.collectedAt)
  if observation.reason.len > 0:
    result["reason"] = newJString(observation.reason)
  if observation.scope.len > 0:
    result["scope"] = newJString(observation.scope)

proc jsonOf(counter: Counter): JsonNode =
  ## One counter, with its unit and its kind.
  result = newJObject()
  result["present"] = newJBool(counter.present)
  result["value"] = newJString(counter.value)
  result["unit"] = newJString(counter.unit)
  result["kind"] = newJString(counterKindName(counter.kind))

proc evidenceSemantics*(report: DiagnosticReport,
                        executionDisposition: string): JsonNode =
  ## The six independent dimensions of a diagnostic document, stated once.
  ##
  ## A reader that has to infer these from a mixture of counts and prose will
  ## eventually conflate two of them, so the document states each dimension by
  ## name:
  ##
  ## 1. **Execution disposition** - what happened to the *execution*: did it
  ##    exhaust the roster it planned, or was it refused, cancelled or stopped?
  ##    The composition is a pure function of the responses and cannot know
  ##    this, so a report read on its own states the dimension as `null`; the
  ##    operation receipt, which does know, states the value in its place.
  ## 2. **Diagnostic completeness** - how much of the planned evidence the
  ##    device actually answered: `complete`, `partial` or `failed`.
  ## 3. **Command roster completion** - whether every planned question was
  ##    asked. A completed execution has a complete roster even when its
  ##    diagnostic completeness is `partial`.
  ## 4. **Raw evidence retention completeness** - whether every byte the
  ##    commands returned was preserved within the evidence budget. A response
  ##    that was fully retained may still be a prefix the device never expanded.
  ## 5. **Per-measurement observation status** - each observation carries its
  ##    own `observed`/`unavailable`/`unsupported`/`invalid` status, so an
  ##    unsupported capability is never read as a measurement of zero.
  ## 6. **Media verdict** - a diagnostic operation establishes none; the field
  ##    is `null` rather than an omission, so its absence cannot be mistaken
  ##    for a pass.
  result = newJObject()
  result["dimensions_are_independent"] = newJBool(true)
  if executionDisposition.len > 0:
    result["execution_disposition"] = newJString(executionDisposition)
  else:
    result["execution_disposition"] = newJNull()
  result["diagnostic_completeness"] =
    newJString(report.assessment.completeness)
  let rosterComplete = report.assessment.unattemptedCommands == 0 and
    report.assessment.refusedCommands == 0 and
    report.assessment.issuedCommands >= report.assessment.plannedCommands
  result["command_roster_completion"] =
    newJString(if rosterComplete: "complete" else: "incomplete")
  result["evidence_retention_completeness"] =
    newJString(if report.evidenceComplete: "complete" else: "partial")
  var statuses: array[ObservationStatus, int]
  for observation in report.observations:
    inc statuses[observation.status]
  var measurements = newJObject()
  measurements["individual_status_per_observation"] = newJBool(true)
  for status in ObservationStatus:
    measurements[statusName(status)] = newJInt(statuses[status])
  result["per_measurement_status"] = measurements
  result["media_verdict"] = newJNull()

proc toJson*(report: DiagnosticReport): JsonNode =
  ## The versioned diagnostic document.
  ##
  ## The document carries the identity, the capabilities, the observations,
  ## the decoded quantities and the bounded raw evidence. It carries **no**
  ## media verdict and no surface coverage: a diagnostic operation is not a
  ## qualification, and a reader of this document cannot mistake it for one.
  result = newJObject()
  result["schema_version"] = newJInt(report.schemaVersion)
  result["subject"] = jsonOf(report.subject)
  result["operation"] = newJString(report.operation)
  result["observed_at"] = newJString(report.timestamp)
  var planned = newJArray()
  for name in report.plan:
    planned.add newJString(name)
  result["plan"] = planned
  var capabilities = newJArray()
  for record in report.capabilities:
    capabilities.add jsonOf(record)
  result["capabilities"] = capabilities
  var observations = newJArray()
  for observation in report.observations:
    observations.add jsonOf(observation)
  result["observations"] = observations

  var pending = newJObject()
  pending["outcome"] = newJString(outcomeName(report.pendingDefects.outcome))
  pending["count_observed"] = newJBool(report.pendingDefects.countObserved)
  pending["count"] = newJString(report.pendingDefects.count)
  pending["agreement"] = newJString(report.pendingDefects.agreement)
  pending["records_complete"] = newJBool(report.pendingDefects.recordsComplete)
  pending["truncated"] = newJBool(report.pendingDefects.truncated)
  pending["detail"] = newJString(report.pendingDefects.detail)
  var records = newJArray()
  for record in report.pendingDefects.records:
    var item = newJObject()
    item["index"] = newJInt(record.index)
    item["lba"] = newJString(record.lba)
    item["accumulated_power_on_hours"] =
      newJString(record.accumulatedPowerOnHours)
    records.add item
  pending["records"] = records
  result["pending_defects"] = pending

  let scan = report.backgroundScan
  var scanNode = newJObject()
  scanNode["outcome"] = newJString(outcomeName(scan.outcome))
  scanNode["status"] = newJString(scan.statusName)
  scanNode["accumulated_power_on_minutes"] =
    newJString(scan.accumulatedPowerOnMinutes)
  scanNode["accumulated_power_on_hours"] =
    newJString(scan.accumulatedPowerOnHours)
  scanNode["scans_performed"] = newJString(scan.scansPerformed)
  scanNode["medium_scans_performed"] = newJString(scan.mediumScansPerformed)
  scanNode["scan_progress_percent"] = newJString(scan.scanProgressPercent)
  scanNode["events_complete"] = newJBool(scan.eventsComplete)
  scanNode["detail"] = newJString(scan.detail)
  var events = newJArray()
  for event in scan.events:
    var item = newJObject()
    item["index"] = newJInt(event.index)
    # The lifetime reference the event carries: without it an event says where
    # the block was but not when in the device's life it was recorded, and a
    # reader cannot relate it to the counters of the same operation.
    item["accumulated_power_on_minutes"] =
      newJString(event.accumulatedPowerOnMinutes)
    item["lba"] = newJString(event.lba)
    item["sense_key"] = newJInt(event.senseKey)
    item["asc"] = newJInt(event.asc)
    item["ascq"] = newJInt(event.ascq)
    item["reassign_status"] = newJString(event.reassignStatus)
    item["recovered"] = newJBool(event.recovered)
    item["unresolved"] = newJBool(event.unresolved)
    events.add item
  scanNode["events"] = events
  result["background_scan"] = scanNode

  var history = newJArray()
  for entry in report.selfTestHistory.entries:
    var item = newJObject()
    item["index"] = newJInt(entry.index)
    # The slot state and the result class are stated explicitly, so a reader
    # can tell an established test from a slot fact without inferring it from a
    # power-on hour or an LBA that happens to be zero.
    item["state"] = newJString(selfTestSlotStateName(entry.state))
    item["test"] = newJString(entry.testName)
    item["result"] = newJString(entry.resultName)
    item["result_class"] = newJString(selfTestResultClassName(entry.resultClass))
    item["segment"] = newJInt(entry.failedSegment)
    item["power_on_hours"] = newJString(entry.powerOnHours)
    item["in_progress"] = newJBool(entry.inProgress)
    item["lba_first_failure"] = newJString(entry.lbaFirstFailure)
    item["sense_key"] = newJInt(entry.senseKey)
    item["asc"] = newJInt(entry.asc)
    item["ascq"] = newJInt(entry.ascq)
    history.add item
  result["self_test_history"] = history
  # The complete slot roster is published beside the established tests, so a
  # reader can see that nineteen allocated slots were empty rather than
  # nineteen tests having disappeared. It is additive: `self_test_history`
  # keeps its meaning of "tests", and `self_test_slots` carries every slot.
  var slotRoster = newJArray()
  for slot in report.selfTestHistory.slots:
    var item = newJObject()
    item["index"] = newJInt(slot.index)
    item["state"] = newJString(selfTestSlotStateName(slot.state))
    slotRoster.add item
  result["self_test_slots"] = slotRoster
  result["self_test_established"] = newJInt(report.selfTestHistory.established)
  result["self_test_unused_slots"] = newJInt(report.selfTestHistory.unusedSlots)

  var counters = newJArray()
  for direction in report.errorCounters:
    var item = newJObject()
    item["direction"] = newJString(direction.direction)
    item["outcome"] = newJString(outcomeName(direction.outcome))
    item["corrected_total"] = jsonOf(direction.totalErrorsCorrected)
    item["uncorrected_total"] = jsonOf(direction.totalUncorrectedErrors)
    item["bytes_processed"] = jsonOf(direction.totalBytesProcessed)
    item["correction_invocations"] =
      jsonOf(direction.correctionAlgorithmInvocations)
    counters.add item
  result["error_counters"] = counters
  result["non_medium_errors"] = jsonOf(report.nonMediumErrors.count)
  result["temperature"] = jsonOf(report.temperature.current)
  # The informational-exceptions page is published under its canonical name.
  # `legacy_name` records the historical designation so a report that used to
  # call this page `vendor_page_2f` can still be joined to this one.
  var infoNode = newJObject()
  infoNode["page"] = newJString(InformationalExceptionsCanonicalName)
  infoNode["legacy_name"] = newJString(InformationalExceptionsLegacyName)
  infoNode["outcome"] = newJString(outcomeName(report.informationalExceptions.outcome))
  infoNode["parameter_present"] =
    newJBool(report.informationalExceptions.parameterPresent)
  infoNode["asc"] = newJString(informationalExceptionsAscText(
    report.informationalExceptions))
  infoNode["ascq"] = newJString(informationalExceptionsAscqText(
    report.informationalExceptions))
  # The ASCQ travels as the raw wire byte; whether it qualifies a reported
  # condition is a separate, explicitly published decision. A nonzero ASCQ
  # beside a zero ASC has no specified meaning and must not be rendered as an
  # exception, so the decision is carried rather than inferred by a reader.
  infoNode["ascq_meaning_established"] =
    newJBool(report.informationalExceptions.ascqMeaningEstablished)
  infoNode["temperature"] = newJString(
    report.informationalExceptions.temperature)
  infoNode["temperature_unit"] = newJString(
    report.informationalExceptions.temperatureUnit)
  # The raw encoded temperature byte travels beside the interpretation, so a
  # reader can always check the encoding behind the reading. `-1` means the
  # parameter length did not carry the field.
  infoNode["temperature_raw_encoding"] =
    newJInt(report.informationalExceptions.temperatureRawEncoding)
  # The saturated zero encoding (`0x00`) states a temperature at or below
  # zero degrees, never an exact measurement; `temperature_unavailable`
  # states the `0xFF` "unable to detect" encoding, which establishes no
  # measurement at all. Both flags are published so a surface never has to
  # infer the encoding from the raw command bytes.
  infoNode["temperature_at_or_below_zero"] =
    newJBool(report.informationalExceptions.temperatureAtOrBelowZero)
  infoNode["temperature_unavailable"] =
    newJBool(report.informationalExceptions.temperatureUnavailableSentinel)
  infoNode["no_exception_reported"] =
    newJBool(report.informationalExceptions.noExceptionReported)
  infoNode["reported_exception"] =
    newJBool(report.informationalExceptions.reportedException)
  infoNode["detail"] = newJString(report.informationalExceptions.detail)
  # Every parameter the page carried is preserved verbatim, so a reader can see
  # the bytes this decoder did not interpret.
  var infoParams = newJArray()
  for parameter in report.informationalExceptions.preservedParameters:
    var item = newJObject()
    item["code"] = newJInt(parameter.code)
    item["control"] = newJInt(parameter.control)
    item["length"] = newJInt(parameter.data.len)
    item["data_hex"] = newJString(hexOf(parameter.data))
    infoParams.add item
  infoNode["parameters"] = infoParams
  result["informational_exceptions"] = infoNode

  var lifetime = newJObject()
  lifetime["manufactured_year"] =
    newJString(report.lifetimeCycles.manufacturedYear)
  lifetime["manufactured_week"] =
    newJString(report.lifetimeCycles.manufacturedWeek)
  lifetime["start_stop"] =
    jsonOf(report.lifetimeCycles.accumulatedStartStopCycles)
  lifetime["load_unload"] =
    jsonOf(report.lifetimeCycles.accumulatedLoadUnloadCycles)
  lifetime["specified_start_stop"] =
    jsonOf(report.lifetimeCycles.specifiedStartStopCycles)
  lifetime["specified_load_unload"] =
    jsonOf(report.lifetimeCycles.specifiedLoadUnloadCycles)
  result["lifetime"] = lifetime

  var port = newJArray()
  for parameter in report.portInventory.parameters:
    var item = newJObject()
    item["code"] = newJInt(parameter.code)
    item["length"] = newJInt(parameter.length)
    item["data_hex"] = newJString(hexOf(parameter.data))
    port.add item
  result["port_parameters"] = port

  var evidence = newJArray()
  for command in report.commandEvidence:
    evidence.add jsonOf(command)
  result["command_evidence"] = evidence
  var limitations = newJArray()
  for limitation in report.limitations:
    limitations.add newJString(limitation)
  result["limitations"] = limitations

  var assessment = newJObject()
  assessment["planned_commands"] = newJInt(report.assessment.plannedCommands)
  assessment["issued_commands"] = newJInt(report.assessment.issuedCommands)
  assessment["executed_commands"] = newJInt(report.assessment.executedCommands)
  assessment["answered_commands"] = newJInt(report.assessment.answeredCommands)
  assessment["refused_commands"] = newJInt(report.assessment.refusedCommands)
  assessment["unattempted_commands"] =
    newJInt(report.assessment.unattemptedCommands)
  # The logical questions and the actual transport commands are separate
  # quantities: a header probe and its expansion answer one question with two
  # commands, so `transport_commands` may exceed `attempted_questions` and
  # `answered_questions` never counts the two commands twice.
  assessment["planned_questions"] = newJInt(report.assessment.plannedQuestions)
  assessment["attempted_questions"] =
    newJInt(report.assessment.attemptedQuestions)
  assessment["answered_questions"] = newJInt(report.assessment.answeredQuestions)
  assessment["unsupported_questions"] =
    newJInt(report.assessment.unsupportedQuestions)
  assessment["unattempted_questions"] =
    newJInt(report.assessment.unattemptedQuestions)
  assessment["transport_commands"] = newJInt(report.assessment.transportCommands)
  assessment["acquisition_expansions"] =
    newJInt(report.assessment.acquisitionExpansions)
  assessment["refused_expansions"] =
    newJInt(report.assessment.refusedExpansions)
  assessment["observed_pages"] = newJInt(report.assessment.observedPages)
  assessment["unsupported_pages"] =
    newJInt(report.assessment.unsupportedPages)
  assessment["command_unsupported"] =
    newJInt(report.assessment.commandUnsupported)
  assessment["failed_pages"] = newJInt(report.assessment.failedPages)
  assessment["enumeration_problems"] =
    newJInt(report.assessment.enumerationProblems)
  assessment["contradictory_pages"] =
    newJInt(report.assessment.contradictoryPages)
  assessment["pending_defects"] = newJString(report.assessment.pendingDefects)
  assessment["background_scan"] = newJString(report.assessment.backgroundScan)
  var missing = newJArray()
  for name in report.assessment.missingMeasurements:
    missing.add newJString(name)
  assessment["missing_measurements"] = missing
  assessment["completeness"] = newJString(report.assessment.completeness)
  assessment["detail"] = newJString(report.assessment.detail)
  result["assessment"] = assessment
  result["evidence_bytes"] = newJInt(report.evidenceBytes)
  result["evidence_complete"] = newJBool(report.evidenceComplete)
  # The six dimensions are stated once, as separate named statements, so a
  # consumer cannot conflate an execution that completed with evidence that is
  # complete, or a fully retained response with a page the device finished.
  # The composition does not know the execution disposition, so it is `null`
  # here; the operation receipt states the value in its place.
  result["evidence_semantics"] = evidenceSemantics(report, "")
  # A diagnostic operation establishes no media verdict. The field is present
  # and null so that a reader cannot mistake its absence for an omission.
  result["media_verdict"] = newJNull()
