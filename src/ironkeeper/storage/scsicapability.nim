## The capability model of one medium's SCSI diagnostic surface.
##
## ## Two axes, never one
##
## The module keeps **capability support** and **observation outcome** apart.
## "The device advertised the page" and "we read the page" are different
## facts, and neither implies the other:
##
##   * support: unknown, advertised, observed supported, observed
##     unsupported, contradictory;
##   * outcome: not attempted, observed, unavailable, malformed, truncated,
##     transport failed, device rejected, permission denied, timed out,
##     refused by authority.
##
## A page that is advertised but whose collection failed is **not**
## unsupported, and a page that is not advertised but answered correctly is
## **observed supported** with a recorded contradiction. The distinction is
## the whole point of the module: it is what turns "the pending defect count
## was absent" into an answerable question.
##
## ## What a probe preserves
##
## Every probe keeps the requested command, the support evidence, the
## response classification, the sense data, the requested and available
## lengths, the observation timestamp, a reference to the raw response and
## the identity of the decoder. Raw bytes are bounded by the caller and the
## bound is recorded when it is reached.
##
## ## What it never claims
##
## A model name is not a capability. Nothing here caches a conclusion across
## a firmware change, a replacement or a registration change: the record
## carries the identity it was taken from, and a caller that finds a
## different identity must discard the record rather than re-use it.

import std/strutils

from ironkeeper/storage/scsicdb import DiagnosticCommand, BuiltCommand,
  dckLogSense, buildDiagnostic, commandText, SubpageSupportedSubpages,
  SubpageNoSubpage, cdbBytes, commandLength
from ironkeeper/storage/scsilog import be16, parseLogPage
from ironkeeper/storage/scsitransport import ScsiResponse, SenseData,
  ScsiOutcome, sooCompleted, sooDeviceRejected, sooTransportFailed,
  sooTimedOut, sooPermissionDenied, sooUnavailable, sooCommandRefused,
  senseClassName, classifySense, refusesCommand, succeeded

const
  DecoderIdentity* = "irk-scsi-log-v1"
    ## The identity of the decoders in this module and in the page
    ## decoders built on it.
  MaxDiagnosticEvidenceBytes* = 65536
    ## The implementation ceiling of one command's preserved response.

type
  CapabilitySupport* = enum
    ## Whether the medium supports a diagnostic page.
    csUnknown
    csAdvertised
      ## The supported-pages log named it, and no probe was made.
    csObservedSupported
      ## A probe answered with a usable response of the requested page.
    csObservedUnsupported
      ## A probe was refused with command-specific sense evidence.
    csContradictory
      ## The advertisement and the probe disagree.

  DiagnosticOutcome* = enum
    ## What happened when the page was requested.
    doNotAttempted
    doObserved
    doUnavailable
    doMalformed
    doTruncated
    doTransportFailed
    doDeviceRejected
    doPermissionDenied
    doTimedOut
    doRefusedByAuthority

  PageIdentity* = object
    ## One log page and subpage pair.
    pageCode*: int
    subpageCode*: int

  PageAdvertisement* = object
    ## The result of one supported-pages enumeration.
    outcome*: DiagnosticOutcome
    subpageForm*: bool
      ## True when the subpage form was requested.
    honoured*: bool
      ## True when the response carried the page and subpage that were
      ## requested. A response that ignored the subpage field is not an
      ## enumeration of subpages.
    pairs*: seq[PageIdentity]
    detail*: string

  CapabilityRecord* = object
    ## Everything one probe established, and everything it preserved.
    page*: PageIdentity
    command*: string
    cdb*: string
      ## The exact validated command bytes, as lowercase hexadecimal. A
      ## reader can re-issue the command from this field alone.
    timeoutMs*: int
      ## The deadline the question carried.
    support*: CapabilitySupport
    outcome*: DiagnosticOutcome
    evidence*: string
    sense*: SenseData
    senseClass*: string
    ioctlOk*: bool
    ioctlErrno*: int
    scsiStatus*: int
    hostStatus*: int
    driverStatus*: int
    residual*: int
      ## The residual the driver reported, which may be negative.
    requestedLength*: int
    availableLength*: int
    rawBytes*: int
    evidenceRef*: string
      ## The identity of the preserved raw response.
    timestamp*: string
      ## The instant this command was observed, not the instant the
      ## operation started.
    decoder*: string
    detail*: string

proc supportName*(s: CapabilitySupport): string =
  ## The stable wire name of a capability support state.
  case s
  of csUnknown: "unknown"
  of csAdvertised: "advertised"
  of csObservedSupported: "observed_supported"
  of csObservedUnsupported: "observed_unsupported"
  of csContradictory: "contradictory"

proc outcomeName*(o: DiagnosticOutcome): string =
  ## The stable wire name of a diagnostic observation outcome.
  case o
  of doNotAttempted: "not_attempted"
  of doObserved: "observed"
  of doUnavailable: "unavailable"
  of doMalformed: "malformed"
  of doTruncated: "truncated"
  of doTransportFailed: "transport_failed"
  of doDeviceRejected: "device_rejected"
  of doPermissionDenied: "permission_denied"
  of doTimedOut: "timed_out"
  of doRefusedByAuthority: "refused_by_authority"

proc pageText*(page: PageIdentity): string =
  ## The stable text of a page, `0x15/0x01`.
  "0x" & page.pageCode.toHex(2) & "/0x" & page.subpageCode.toHex(2)

proc decodeSupportedPages*(body: seq[byte], subpageForm: bool):
    PageAdvertisement =
  ## Decode a supported log pages response.
  ##
  ## The payload of this page is **not** a parameter list: it is a run of
  ## one-byte page codes, or of two-byte page and subpage pairs. A device
  ## that ignores the subpage field answers with the ordinary form, and that
  ## is reported as `honoured: false` rather than silently read as a subpage
  ## enumeration.
  ##
  ## A truncated enumeration keeps the pairs that were present and reports
  ## the truncation: it never claims to be complete.
  result.pairs = @[]
  result.subpageForm = subpageForm
  if body.len < 4:
    result.outcome = doMalformed
    result.detail = "the response is shorter than a log page header"
    return
  let page = int(body[0] and 0x3f)
  let subpage = int(body[1])
  if page != 0:
    result.outcome = doMalformed
    result.detail = "the response reports page 0x" & page.toHex(2) &
      " instead of the supported pages page"
    return
  result.honoured = (if subpageForm: subpage == 0xff else: subpage == 0)
  let declared = be16(body, 2)
  let available = body.len - 4
  if declared < 0:
    result.outcome = doMalformed
    result.detail = "the declared page length is not available"
    return
  if subpageForm and not result.honoured:
    # The device answered the subpage request in the ordinary form. Its
    # payload is a run of one-byte page codes, so reading it as pairs would
    # invent page/subpage combinations the device never named. The answer is
    # a valid ordinary enumeration that does not enumerate subpages, and it
    # contributes no pair to this enumeration.
    result.outcome = doObserved
    result.detail = "the device answered the subpage request in the " &
      "ordinary form; the answer is not a subpage enumeration"
    return
  let limit = min(declared, available)
  var offset = 0
  while offset < limit:
    if subpageForm:
      if offset + 1 >= limit:
        break
      result.pairs.add PageIdentity(pageCode: int(body[4 + offset] and 0x3f),
                                    subpageCode: int(body[4 + offset + 1]))
      offset += 2
    else:
      result.pairs.add PageIdentity(pageCode: int(body[4 + offset] and 0x3f),
                                    subpageCode: 0)
      offset += 1
  if declared > available:
    result.outcome = doTruncated
    result.detail = "the enumeration declares " & $declared &
      " bytes but carries " & $available
  else:
    result.outcome = doObserved

proc advertises*(advertisement: PageAdvertisement, page: PageIdentity): bool =
  ## True when an enumeration names the page.
  ##
  ## A truncated or unhonoured enumeration still names the pairs it carried:
  ## the answer is what the device said, not what the enumeration claims.
  for pair in advertisement.pairs:
    if pair.pageCode == page.pageCode and
       (pair.subpageCode == page.subpageCode or
        (advertisement.subpageForm and pair.subpageCode == 0xff)):
      return true
  false

proc candidatePages*(): seq[PageIdentity] =
  ## The pages whose capability a diagnostic operation attempts to establish.
  ##
  ## The list is the target diagnostic vocabulary of the ACT. It is not a
  ## claim that every medium supports every page: that is exactly what the
  ## probe establishes.
  @[PageIdentity(pageCode: 0x02, subpageCode: 0x00),
    PageIdentity(pageCode: 0x03, subpageCode: 0x00),
    PageIdentity(pageCode: 0x05, subpageCode: 0x00),
    PageIdentity(pageCode: 0x06, subpageCode: 0x00),
    PageIdentity(pageCode: 0x0d, subpageCode: 0x00),
    PageIdentity(pageCode: 0x0e, subpageCode: 0x00),
    PageIdentity(pageCode: 0x10, subpageCode: 0x00),
    PageIdentity(pageCode: 0x15, subpageCode: 0x00),
    PageIdentity(pageCode: 0x15, subpageCode: 0x01),
    PageIdentity(pageCode: 0x18, subpageCode: 0x00),
    PageIdentity(pageCode: 0x2f, subpageCode: 0x00)]

type
  DiagnosticTransport* = proc (built: BuiltCommand,
                               commandText: string): ScsiResponse
    {.closure, gcsafe.}
    ## The transport of one diagnostic operation.
    ##
    ## The composition is given a transport rather than an open descriptor,
    ## so that the same production composition can be exercised against
    ## bounded binary responses without a device and without a second
    ## implementation of the composition.

proc senseText*(sense: SenseData): string =
  ## The stable text of the sense fields, with unknown fields named.
  let key = if sense.senseKey < 0: "unknown" else: "0x" & sense.senseKey.toHex(2)
  let asc = if sense.asc < 0: "unknown" else: "0x" & sense.asc.toHex(2)
  let ascq = if sense.ascq < 0: "unknown" else: "0x" & sense.ascq.toHex(2)
  "sense_key=" & key & " asc=" & asc & " ascq=" & ascq

proc classifyProbe*(response: ScsiResponse, page: PageIdentity,
                    record: var CapabilityRecord) =
  ## Turn one transport result into a capability state and an outcome.
  ##
  ## This is the only place where the two axes are set, and the rules are
  ## deliberately asymmetric: only a command-specific refusal establishes
  ## an unsupported capability, and every other failure leaves the support
  ## **unknown**. A page that answered correctly is observed supported even
  ## when its payload is truncated, because the truncation is an outcome of
  ## the observation and not a property of the page.
  record.requestedLength = response.requestedLength
  record.availableLength = response.availableLength
  record.sense = response.sense
  record.ioctlOk = response.ioctlOk
  record.ioctlErrno = response.ioctlErrno
  record.scsiStatus = response.scsiStatus
  record.hostStatus = response.hostStatus
  record.driverStatus = response.driverStatus
  record.residual = response.residual
  record.senseClass = senseClassName(classifySense(response.sense))
  case response.outcome
  of sooUnavailable:
    record.support = csUnknown
    record.outcome = doUnavailable
    record.evidence = response.detail
  of sooPermissionDenied:
    record.support = csUnknown
    record.outcome = doPermissionDenied
    record.evidence = "the descriptor did not permit the command"
  of sooTimedOut:
    record.support = csUnknown
    record.outcome = doTimedOut
    record.evidence = "the command exceeded its deadline"
  of sooTransportFailed:
    record.support = csUnknown
    record.outcome = doTransportFailed
    record.evidence = "the transfer did not reach the device"
  of sooCommandRefused:
    # The command never reached the device, so the question was not asked
    # and nothing about the page was established.
    record.support = csUnknown
    record.outcome = doNotAttempted
    record.evidence = "the command representation was refused at the " &
      "execution boundary: " & response.detail
  of sooDeviceRejected:
    record.outcome = doDeviceRejected
    if refusesCommand(response.sense):
      record.support = csObservedUnsupported
      record.evidence = "the device refused the command itself: " &
        senseText(response.sense)
    else:
      record.support = csUnknown
      record.evidence = "the device refused the command without " &
        "unambiguous command-specific evidence: " & senseText(response.sense)
  of sooCompleted:
    if not succeeded(response):
      record.support = csUnknown
      record.outcome = doMalformed
      record.detail = "the transfer did not carry a usable length"
      return
    let parsed = parseLogPage(response.data, page.pageCode, page.subpageCode)
    if parsed.truncated:
      record.support = csObservedSupported
      record.outcome = doTruncated
    elif not parsed.complete:
      record.support = csUnknown
      record.outcome = doMalformed
    else:
      record.support = csObservedSupported
      record.outcome = doObserved
    if parsed.problem.len > 0:
      record.detail = parsed.problem

proc cdbHex*(built: BuiltCommand): string =
  ## The exact command bytes of a validated command, as lowercase hex.
  const digits = "0123456789abcdef"
  result = ""
  let cdb = built.cdbBytes
  for i in 0 ..< built.commandLength:
    result.add digits[int(cdb[i] shr 4)]
    result.add digits[int(cdb[i] and 0x0f)]

proc probePage*(send: DiagnosticTransport, page: PageIdentity,
                timestamp: string, allocationLength = 1024,
                timeoutMs = 10000):
    tuple[record: CapabilityRecord, raw: seq[byte]] =
  ## Ask one page and preserve everything the answer established.
  ##
  ## The raw response is bounded: when it exceeds the evidence ceiling the
  ## record says so, and the preserved bytes are a prefix rather than a
  ## silently shortened page.
  let command = DiagnosticCommand(kind: dckLogSense, pageCode: page.pageCode,
                                  subpageCode: page.subpageCode,
                                  allocationLength: allocationLength,
                                  timeoutMs: timeoutMs)
  var record = CapabilityRecord(page: page, command: commandText(command),
                                support: csUnknown, outcome: doNotAttempted,
                                decoder: DecoderIdentity, timestamp: timestamp,
                                timeoutMs: timeoutMs)
  let built = buildDiagnostic(command)
  if not built.ok:
    record.outcome = doNotAttempted
    record.detail = built.refusal
    return (record, newSeq[byte](0))
  record.cdb = cdbHex(built.command)
  let response = send(built.command, commandText(command))
  classifyProbe(response, page, record)
  var raw = response.data
  if raw.len > MaxDiagnosticEvidenceBytes:
    raw.setLen(MaxDiagnosticEvidenceBytes)
    record.detail = "the raw response was truncated at the evidence ceiling"
  record.rawBytes = raw.len
  record.evidenceRef = "scsi:" & record.command & ":" & $record.rawBytes & "B"
  (record, raw)


