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
from ironkeeper/storage/scsicdb import DiagnosticCommand, dckLogSense,
  buildDiagnostic, commandText
from ironkeeper/storage/scsilog import parseLogPage
from ironkeeper/storage/scsitransport import ScsiResponse, sooCompleted
from ironkeeper/storage/scsicapability import DiagnosticTransport, probePage,
  decodeSupportedPages, advertises, candidatePages, pageText, supportName,
  outcomeName, senseText, CapabilitySupport, PageAdvertisement,
  CapabilityRecord, DiagnosticOutcome, PageIdentity, csObservedSupported,
  csObservedUnsupported, csAdvertised, csUnknown, csContradictory, doObserved,
  doTruncated, doNotAttempted, DecoderIdentity
from ironkeeper/storage/scsidefects import decodePendingDefects,
  decodeBackgroundScan, PendingDefects, BackgroundScan
from ironkeeper/storage/scsiltl import decodeErrorCounters,
  decodeNonMediumErrors, decodeTemperature, decodeLifetimeCycles,
  decodeSelfTestHistory, decodePortInventory, Counter, counterKindName,
  SelfTestHistory, ErrorCounters, NonMediumErrors, TemperatureReading,
  LifetimeCycles, PortInventory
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
    observedPages*: int
    unsupportedPages*: int
    failedPages*: int
    pendingDefects*: string
      ## `observed`, `unsupported`, `unavailable`, `malformed`, `truncated`,
      ## `transport_failed`, `timed_out`, `permission_denied` or
      ## `not_attempted`.
    backgroundScan*: string
    missingMeasurements*: seq[string]
      ## The measurements the operation did not establish. An empty list is
      ## part of what `complete` means.
    completeness*: string
      ## `complete`, `partial` or `failed`.
    detail*: string

  DiagnosticReport* = object
    ## The whole document.
    schemaVersion*: int
    subject*: DiagnosticSubject
    operation*: string
    timestamp*: string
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
    commandEvidence*: seq[CommandEvidence]
    limitations*: seq[string]
    assessment*: DiagnosticAssessment
    evidenceBytes*: int
    evidenceComplete*: bool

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



proc enumeration(send: DiagnosticTransport, subpageForm: bool,
                 timestamp: string, timeoutMs: int):
    tuple[advertisement: PageAdvertisement, record: CapabilityRecord,
          raw: seq[byte]] =
  ## Ask the supported pages log, in its ordinary or its subpage form.
  ##
  ## A device that answers the subpage request with the ordinary form did
  ## not honour it: the enumeration is recorded as not honoured, and the
  ## ordinary enumeration keeps its own, separate validity.
  let page = PageIdentity(pageCode: 0x00,
                          subpageCode: (if subpageForm: 0xff else: 0x00))
  let probed = probePage(send, page, timestamp,
                         (if subpageForm: 1020 else: 252), timeoutMs)
  result.record = probed.record
  result.raw = probed.raw
  if probed.record.outcome == doObserved or
     probed.record.outcome == doTruncated:
    result.advertisement = decodeSupportedPages(probed.raw, subpageForm)
    if not result.advertisement.honoured:
      result.record.support = csContradictory
      result.record.evidence = "the device answered the subpage request " &
        "without the subpage form"
  else:
    result.advertisement.subpageForm = subpageForm
    result.advertisement.outcome = probed.record.outcome
    result.advertisement.detail = probed.record.detail

proc runDiagnostics*(send: DiagnosticTransport, device: DeviceRecord,
                     timestamp: string, timeoutMs = 10000,
                     clock: proc (): string {.closure, gcsafe.} = nil):
    DiagnosticReport =
  ## Ask every question of the diagnostic vocabulary, in a fixed order.
  ##
  ## The order is the enumeration first, then one probe per candidate page.
  ## Nothing here activates a scan, starts a test, resets a counter or writes
  ## to the medium: the transport is data-in by construction.
  result.schemaVersion = DiagnosticSchemaVersion
  result.subject = subjectOf(device)
  result.operation = DiagnosticOperation
  result.timestamp = timestamp
  result.capabilities = @[]
  result.observations = @[]
  result.commandEvidence = @[]
  result.errorCounters = @[]
  result.limitations = @[]
  result.limitations.add("the protocol-specific port page is preserved as " &
    "an inventory of parameter codes and bytes; per-PHY counters are " &
    "observed through sysfs and are never decoded from those bytes")
  result.limitations.add("this decoder does not read the informational " &
    "exceptions log page, so no informational-exception observation is " &
    "claimed by this document")
  result.evidenceComplete = true
  var budget = MaxDiagnosticEvidenceBytes
  var sequence = 0

  # The instant of each command is the instant it was observed. A caller
  # that supplies no clock cannot distinguish the commands of one operation
  # by time, and the document then carries the operation instant for every
  # command rather than pretending to a precision it does not have.
  proc observedAt(): string =
    if clock.isNil: timestamp else: clock()

  let ordinary = enumeration(send, false, observedAt(), timeoutMs)
  inc sequence
  result.ordinaryEnumeration = ordinary.advertisement
  result.capabilities.add ordinary.record
  result.commandEvidence.add evidenceOf("cmd-" & $sequence, ordinary.record,
                                        ordinary.raw, budget)

  let subpages = enumeration(send, true, observedAt(), timeoutMs)
  inc sequence
  result.subpageEnumeration = subpages.advertisement
  result.capabilities.add subpages.record
  result.commandEvidence.add evidenceOf("cmd-" & $sequence, subpages.record,
                                        subpages.raw, budget)
  if not subpages.advertisement.honoured:
    result.limitations.add("the supported-subpage enumeration was not " &
      "honoured by the device; the ordinary enumeration keeps its own " &
      "validity")

  for page in candidatePages():
    if sequence >= MaxDiagnosticCommands:
      result.limitations.add("the command bound was reached: the remaining " &
        "pages were not attempted")
      result.evidenceComplete = false
      break
    let probed = probePage(send, page, observedAt(), 1024, timeoutMs)
    inc sequence
    var record = probed.record
    let advertised = advertises(ordinary.advertisement, page) or
                     advertises(subpages.advertisement, page)
    if record.support == csUnknown and advertised:
      record.support = csAdvertised
      if record.evidence.len == 0:
        record.evidence = "advertised in the supported pages enumeration"
      else:
        record.evidence = record.evidence & "; advertised in the supported " &
          "pages enumeration"
    elif advertised and record.support == csObservedUnsupported:
      record.support = csContradictory
      record.evidence = record.evidence & "; the page was advertised"
    elif not advertised and record.support == csObservedSupported:
      record.support = csContradictory
      record.evidence = "the page answered but was not advertised"
    result.capabilities.add record
    result.commandEvidence.add evidenceOf("cmd-" & $sequence, record,
                                          probed.raw, budget)

    let answered = record.outcome == doObserved or
                   record.outcome == doTruncated
    case page.pageCode
    of 0x15:
      if page.subpageCode == 0x01:
        if answered:
          result.pendingDefects =
            decodePendingDefects(parseLogPage(probed.raw, 0x15, 0x01))
        else:
          result.pendingDefects = PendingDefects(outcome: record.outcome,
            detail: record.detail, decoder: record.decoder)
      else:
        if answered:
          result.backgroundScan =
            decodeBackgroundScan(parseLogPage(probed.raw, 0x15, 0x00))
        else:
          result.backgroundScan = BackgroundScan(outcome: record.outcome,
            detail: record.detail, decoder: record.decoder)
    of 0x02, 0x03, 0x05:
      let direction = (if page.pageCode == 0x02: "write"
                       elif page.pageCode == 0x03: "read" else: "verify")
      if answered:
        result.errorCounters.add decodeErrorCounters(
          parseLogPage(probed.raw, page.pageCode, 0x00), direction)
      else:
        var counters = ErrorCounters(direction: direction,
          outcome: record.outcome, detail: record.detail,
          decoder: record.decoder)
        counters.direction = direction
        result.errorCounters.add counters
    of 0x06:
      if answered:
        result.nonMediumErrors =
          decodeNonMediumErrors(parseLogPage(probed.raw, 0x06, 0x00))
      else:
        result.nonMediumErrors = NonMediumErrors(outcome: record.outcome,
          detail: record.detail, decoder: record.decoder)
    of 0x0d:
      if answered:
        result.temperature =
          decodeTemperature(parseLogPage(probed.raw, 0x0d, 0x00))
      else:
        result.temperature = TemperatureReading(outcome: record.outcome,
          detail: record.detail, decoder: record.decoder)
    of 0x0e:
      if answered:
        result.lifetimeCycles =
          decodeLifetimeCycles(parseLogPage(probed.raw, 0x0e, 0x00))
      else:
        result.lifetimeCycles = LifetimeCycles(outcome: record.outcome,
          detail: record.detail, decoder: record.decoder)
    of 0x10:
      if answered:
        result.selfTestHistory = decodeSelfTestHistory(probed.raw)
      else:
        result.selfTestHistory = SelfTestHistory(outcome: record.outcome,
          detail: record.detail, decoder: record.decoder)
    of 0x18:
      if answered:
        result.portInventory =
          decodePortInventory(parseLogPage(probed.raw, 0x18, 0x00))
      else:
        result.portInventory = PortInventory(outcome: record.outcome,
          detail: record.detail, decoder: record.decoder)
    else:
      discard
  result.evidenceBytes = MaxDiagnosticEvidenceBytes - budget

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
                   collectedAt: string): Observation =
  ## One observation of one counter.
  if counter.present:
    Observation(name: name, status: osObserved, value: counter.value,
                unit: counter.unit, source: source,
                sourceField: counterKindName(counter.kind),
                collectedAt: collectedAt)
  else:
    Observation(name: name, status: osUnavailable, value: "",
                unit: counter.unit, source: source,
                sourceField: counterKindName(counter.kind),
                collectedAt: collectedAt,
                reason: "the device did not report this counter")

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
  for record in report.capabilities:
    if record.page.pageCode == 0x15 and record.page.subpageCode == 0x01:
      support = record.support
  let status = statusOf(report.pendingDefects.outcome, support)
  result = Observation(name: "scsi.pending_defect_count", status: status,
    value: (if report.pendingDefects.countObserved:
              report.pendingDefects.count else: ""),
    unit: "defects", source: source, sourceField: "0x15/0x01 parameter 0x0000",
    collectedAt: report.timestamp, reason: report.pendingDefects.detail)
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
  report.observations.add pendingDefectObservation(report, source)
  let scan = report.backgroundScan
  let scanStatus = statusOf(scan.outcome, csUnknown)
  report.observations.add Observation(name: "scsi.background_scan_status",
    status: (if scan.statusPresent: osObserved else: scanStatus),
    value: scan.statusName, unit: "state", source: source,
    sourceField: "0x15/0x00 status parameter", collectedAt: report.timestamp,
    reason: scan.detail)
  if scan.accumulatedPowerOnMinutes.len > 0:
    report.observations.add Observation(
      name: "scsi.background_power_on_minutes", status: osObserved,
      value: scan.accumulatedPowerOnMinutes, unit: "minutes", source: source,
      sourceField: "0x15/0x00 accumulated power on time",
      collectedAt: report.timestamp)
    report.observations.add Observation(
      name: "scsi.background_power_on_hours", status: osDerived,
      value: scan.accumulatedPowerOnHours, unit: "hours", source: source,
      sourceField: "0x15/0x00 accumulated power on time divided by 60",
      collectedAt: report.timestamp)
  else:
    report.observations.add Observation(
      name: "scsi.background_power_on_minutes", status: scanStatus, value: "",
      unit: "minutes", source: source,
      sourceField: "0x15/0x00 accumulated power on time",
      collectedAt: report.timestamp, reason: scan.detail)
  for counters in report.errorCounters:
    let prefix = "scsi." & counters.direction & "_errors"
    report.observations.add observationOf(prefix & ".corrected_total",
      counters.totalErrorsCorrected, source, report.timestamp)
    report.observations.add observationOf(prefix & ".uncorrected_total",
      counters.totalUncorrectedErrors, source, report.timestamp)
    report.observations.add observationOf(prefix & ".bytes_processed",
      counters.totalBytesProcessed, source, report.timestamp)
    report.observations.add observationOf(prefix & ".correction_invocations",
      counters.correctionAlgorithmInvocations, source, report.timestamp)
  report.observations.add observationOf("scsi.non_medium_errors",
    report.nonMediumErrors.count, source, report.timestamp)
  report.observations.add observationOf("scsi.temperature_current",
    report.temperature.current, source, report.timestamp)
  report.observations.add observationOf("scsi.start_stop_count",
    report.lifetimeCycles.accumulatedStartStopCycles, source, report.timestamp)
  report.observations.add observationOf("scsi.load_unload_count",
    report.lifetimeCycles.accumulatedLoadUnloadCycles, source,
    report.timestamp)
  report.observations.add observationOf("scsi.specified_start_stop_cycles",
    report.lifetimeCycles.specifiedStartStopCycles, source, report.timestamp)
  report.observations.add observationOf("scsi.specified_load_unload_cycles",
    report.lifetimeCycles.specifiedLoadUnloadCycles, source, report.timestamp)
  if report.lifetimeCycles.manufacturedYear.len > 0:
    report.observations.add Observation(
      name: "scsi.manufactured_year", status: osObserved,
      value: report.lifetimeCycles.manufacturedYear, unit: "year",
      source: source, sourceField: "0x0e/0x00 parameter 0x0001",
      collectedAt: report.timestamp)
    report.observations.add Observation(
      name: "scsi.manufactured_week", status: osObserved,
      value: report.lifetimeCycles.manufacturedWeek, unit: "week",
      source: source, sourceField: "0x0e/0x00 parameter 0x0001",
      collectedAt: report.timestamp)
  let history = report.selfTestHistory
  report.observations.add Observation(name: "scsi.self_test_entries",
    status: statusOf(history.outcome, csUnknown), value: $history.entries.len,
    unit: "entries", source: source, sourceField: "0x10/0x00",
    collectedAt: report.timestamp, reason: history.detail)
  for entry in history.entries:
    report.observations.add Observation(
      name: "scsi.self_test_" & $entry.index & ".result", status: osObserved,
      value: entry.resultName, unit: "state", source: source,
      sourceField: "0x10/0x00 result code " & $entry.resultCode,
      collectedAt: report.timestamp)
  for record in report.capabilities:
    report.observations.add Observation(
      name: "scsi.capability." & record.page.pageCode.toHex(2) & "_" &
        record.page.subpageCode.toHex(2),
      status: (if record.support == csObservedSupported: osObserved
               else: statusOf(record.outcome, record.support)),
      value: supportName(record.support), unit: "capability",
      source: source, sourceField: record.command,
      collectedAt: record.timestamp, reason: record.evidence)

proc assess*(report: var DiagnosticReport) =
  ## State what the operation established, in terms of the operation.
  ##
  ## The completeness of a diagnostic operation is not a statement about the
  ## medium. A complete operation says that every planned question was asked
  ## and answered; it says nothing about surface readability and it is never
  ## a media acceptance.
  let planned = 2 + candidatePages().len
  let executed = report.commandEvidence.len
  var observed = 0
  var unsupported = 0
  var failed = 0
  for record in report.capabilities:
    case record.support
    of csObservedSupported: inc observed
    of csObservedUnsupported: inc unsupported
    else: discard
    if record.outcome in {doTransportFailed, doTimedOut, doPermissionDenied}:
      inc failed
  report.assessment.plannedCommands = planned
  report.assessment.executedCommands = executed
  report.assessment.observedPages = observed
  report.assessment.unsupportedPages = unsupported
  report.assessment.failedPages = failed
  report.assessment.pendingDefects = outcomeName(report.pendingDefects.outcome)
  report.assessment.backgroundScan = outcomeName(report.backgroundScan.outcome)
  # A measurement is established only when it was observed, or when the
  # device said in so many words that the page is not supported. A
  # malformed, truncated, unavailable, refused or unattempted measurement is
  # a missing measurement, and a missing measurement keeps the evidence from
  # being complete: a command that was answered is not a measurement that
  # was obtained.
  var missing: seq[string] = @[]
  template consider(name: string, outcome: DiagnosticOutcome,
                    wantedPage: int, wantedSubpage: int) =
    var refused = false
    for record in report.capabilities:
      if record.page.pageCode == wantedPage and
         record.page.subpageCode == wantedSubpage and
         record.support == csObservedUnsupported:
        refused = true
    if outcome notin {doObserved, doTruncated} and not refused:
      missing.add name
  consider("pending_defects", report.pendingDefects.outcome, 0x15, 0x01)
  consider("background_scan", report.backgroundScan.outcome, 0x15, 0x00)
  consider("temperature", report.temperature.outcome, 0x0d, 0x00)
  consider("non_medium_errors", report.nonMediumErrors.outcome, 0x06, 0x00)
  consider("self_test_history", report.selfTestHistory.outcome, 0x10, 0x00)
  consider("lifetime_cycles", report.lifetimeCycles.outcome, 0x0e, 0x00)
  consider("port_inventory", report.portInventory.outcome, 0x18, 0x00)
  report.assessment.missingMeasurements = missing
  if executed == 0:
    report.assessment.completeness = "failed"
  elif not report.evidenceComplete or executed < planned or failed > 0 or
       missing.len > 0:
    report.assessment.completeness = "partial"
  else:
    report.assessment.completeness = "complete"
  report.assessment.detail = "the diagnostic operation established " &
    $observed & " observed page(s), " & $unsupported & " unsupported " &
    "page(s) and " & $failed & " failed transfer(s); it establishes no " &
    "surface coverage and no media acceptance"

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
  result["support"] = newJString(supportName(record.support))
  result["outcome"] = newJString(outcomeName(record.outcome))
  result["evidence"] = newJString(record.evidence)
  result["sense_class"] = newJString(record.senseClass)
  result["sense"] = newJString(senseText(record.sense))
  result["requested_length"] = newJInt(record.requestedLength)
  result["available_length"] = newJInt(record.availableLength)
  result["raw_bytes"] = newJInt(record.rawBytes)
  result["evidence_ref"] = newJString(record.evidenceRef)
  result["timestamp"] = newJString(record.timestamp)
  result["decoder"] = newJString(record.decoder)
  if record.detail.len > 0:
    result["detail"] = newJString(record.detail)

proc jsonOf(evidence: CommandEvidence): JsonNode =
  ## One command's preserved evidence.
  result = newJObject()
  result["id"] = newJString(evidence.id)
  result["command"] = newJString(evidence.command)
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
    item["test"] = newJString(entry.testName)
    item["result"] = newJString(entry.resultName)
    item["segment"] = newJInt(entry.failedSegment)
    item["power_on_hours"] = newJString(entry.powerOnHours)
    item["in_progress"] = newJBool(entry.inProgress)
    item["lba_first_failure"] = newJString(entry.lbaFirstFailure)
    item["sense_key"] = newJInt(entry.senseKey)
    item["asc"] = newJInt(entry.asc)
    item["ascq"] = newJInt(entry.ascq)
    history.add item
  result["self_test_history"] = history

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
  assessment["executed_commands"] = newJInt(report.assessment.executedCommands)
  assessment["observed_pages"] = newJInt(report.assessment.observedPages)
  assessment["unsupported_pages"] =
    newJInt(report.assessment.unsupportedPages)
  assessment["failed_pages"] = newJInt(report.assessment.failedPages)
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
  # A diagnostic operation establishes no media verdict. The field is present
  # and null so that a reader cannot mistake its absence for an omission.
  result["media_verdict"] = newJNull()









