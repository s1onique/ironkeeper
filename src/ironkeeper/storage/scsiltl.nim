## The lifetime diagnostic decoders of the read-only log pages.
##
## ## What a counter is
##
## A counter is not an integer with a label. Every counter this module
## produces carries its exact value as a decimal string, its unit, and the
## **kind** of quantity it is:
##
##   * `ckMonotonic` - it only grows, except across a reset, a wrap or a
##     device replacement;
##   * `ckGauge` - it describes a current state and may move either way;
##   * `ckCategorical` - it is a code, not a magnitude;
##   * `ckTimestampLike` - it is a device lifetime reference;
##   * `ckVendorUnknown` - it is a number whose semantics are not
##     established.
##
## The distinction matters because a decrease of a monotonic counter is a
## **discontinuity**, not negative error growth. This module does **not**
## compare counters: the diagnostic pathway emits observations, and the
## incumbent identity-bound comparison in
## `ironkeeper/storage/attestation/compose.nim` remains the only authority
## that computes a delta. A second comparison implementation here would be a
## second, weaker authority over the same facts.
##
## ## Exact values
##
## A four-byte field becomes a 64-bit integer and an eight-byte field is
## rendered from its bytes, so no counter passes through a floating-point
## value and no counter loses its high digits. A derived convenience value
## (hours next to minutes) is always kept **beside** the original.
##
## ## What is deliberately not decoded
##
## The manufacturer date is taken from the start-stop log page and is kept
## apart from the firmware revision: the two are different facts and this
## module never substitutes one for the other. The protocol-specific port
## page is decoded as an inventory of parameter codes and lengths with the
## bytes preserved: its per-PHY payload layout is not assumed here, and the
## PHY counters that Ironkeeper already observes through sysfs remain the
## authoritative transport observation. No value is invented for a
## parameter this module does not understand.

import std/strutils

from ironkeeper/storage/scsilog import LogPage, LogParameter, be16, be32, be64,
  parameterOf, selectParameter, duplicateCodes, SubpageSupportedValue
from ironkeeper/storage/scsicapability import DiagnosticOutcome, doObserved,
  doUnavailable, doMalformed, doTruncated, DecoderIdentity

const
  MaxSelfTestEntries* = 20
    ## The number of self-test result entries of the self-test log page.
  SelfTestEntryLength* = 20
    ## The length of one self-test result entry.
  SelfTestPageLength* = 400
    ## The page length of a complete self-test results page (0x190).

type
  CounterKind* = enum
    ## What kind of quantity a counter is.
    ckMonotonic
    ckGauge
    ckCategorical
    ckTimestampLike
    ckVendorUnknown

  Counter* = object
    ## One observed counter, with its exact value, unit and kind.
    present*: bool
    value*: string
      ## The exact decimal text of the value.
    unit*: string
    kind*: CounterKind

  ErrorCounters* = object
    ## The counters of one direction of the error counter log.
    direction*: string
      ## `read`, `write` or `verify`.
    correctedWithoutDelay*: Counter
    correctedWithDelay*: Counter
    totalRereadsRewrites*: Counter
    totalErrorsCorrected*: Counter
    correctionAlgorithmInvocations*: Counter
    totalBytesProcessed*: Counter
    totalUncorrectedErrors*: Counter
    outcome*: DiagnosticOutcome
    detail*: string
    decoder*: string

  NonMediumErrors* = object
    ## The non-medium error log.
    count*: Counter
    outcome*: DiagnosticOutcome
    detail*: string
    decoder*: string

  TemperatureReading* = object
    ## The temperature log page.
    current*: Counter
    reference*: Counter
    outcome*: DiagnosticOutcome
    detail*: string
    decoder*: string

  LifetimeCycles* = object
    ## The start-stop cycle counter log page.
    ##
    ## The manufacturer date is the date of manufacture that the device
    ## reports. It is **not** the firmware revision and it is not the
    ## current date.
    manufacturedYear*: string
    manufacturedWeek*: string
    specifiedStartStopCycles*: Counter
    accumulatedStartStopCycles*: Counter
    specifiedLoadUnloadCycles*: Counter
    accumulatedLoadUnloadCycles*: Counter
    outcome*: DiagnosticOutcome
    detail*: string
    decoder*: string

  SelfTestEntry* = object
    ## One self-test history entry.
    index*: int
    testCode*: int
    testName*: string
    resultCode*: int
    resultName*: string
    failedSegment*: int
    powerOnHours*: string
    inProgress*: bool
    lbaFirstFailure*: string
    senseKey*: int
    asc*: int
    ascq*: int
    vendorByte*: int

  SelfTestHistory* = object
    ## The decoded self-test history.
    entries*: seq[SelfTestEntry]
    complete*: bool
    truncated*: bool
    outcome*: DiagnosticOutcome
    detail*: string
    decoder*: string

  PortParameter* = object
    ## One parameter of the protocol-specific port page.
    code*: int
    length*: int
    data*: seq[byte]

  PortInventory* = object
    ## The protocol-specific port page as an inventory.
    parameters*: seq[PortParameter]
    outcome*: DiagnosticOutcome
    detail*: string
    decoder*: string

proc counterKindName*(kind: CounterKind): string =
  ## The stable wire name of a counter kind.
  case kind
  of ckMonotonic: "monotonic"
  of ckGauge: "gauge"
  of ckCategorical: "categorical"
  of ckTimestampLike: "timestamp_like"
  of ckVendorUnknown: "vendor_unknown"

proc unsignedOf(data: seq[byte]): string =
  ## The exact unsigned value of a big-endian byte run, or the empty string
  ## when the run carries no value this decoder represents.
  ##
  ## The value is assembled from the bytes, so a full four-byte field never
  ## becomes a negative number and an eight-byte field never loses its high
  ## bytes.
  if data.len == 0 or data.len > 8:
    return ""
  var value: uint64 = 0
  for b in data:
    value = (value shl 8) or uint64(b)
  $value

proc counterOf(page: LogPage, code: int, unit: string, kind: CounterKind,
               maxWidth: int, conflicts: var seq[string]): Counter =
  ## The counter of one parameter, or a counter that was not observed.
  ##
  ## The value is decoded from the length the device actually reported: a
  ## general statistic parameter may be shorter than its maximum width, and
  ## a shorter parameter is the value of the bytes it carries rather than a
  ## truncated or negative number. A parameter longer than the documented
  ## maximum width is not decoded, because its extra bytes are not part of
  ## the counter.
  ##
  ## A code the page publishes more than once is **not** resolved by taking
  ## the first occurrence: the ambiguity is appended to `conflicts` and no
  ## counter is produced, because "the device reported this counter" and
  ## "the decoder picked one of two candidates" are different statements.
  result = Counter(present: false, unit: unit, kind: kind)
  let selected = selectParameter(page, code)
  if not selected.found:
    return
  if not selected.usable:
    conflicts.add selected.detail
    return
  if selected.parameter.data.len > maxWidth:
    return
  let value = unsignedOf(selected.parameter.data)
  if value.len == 0:
    return
  result.present = true
  result.value = value

proc pageOutcome(page: LogPage, observed: bool): DiagnosticOutcome =
  ## The outcome of a page whose parameters were read.
  if page.declaredLength < 0 or page.malformed:
    doMalformed
  elif page.truncated:
    doTruncated
  elif observed:
    doObserved
  else:
    doUnavailable

proc decodeErrorCounters*(page: LogPage, direction: string): ErrorCounters =
  ## Decode one error counter log page.
  ##
  ## The counters are monotonic counts of events, the two "corrected"
  ## counters are the device's own decomposition of them, and the bytes
  ## processed is an eight-byte monotonic total. No threshold is applied
  ## here and none is invented: a cumulative corrected-error count is a
  ## property of the drive's history, not a fault.
  result.direction = direction
  result.decoder = DecoderIdentity
  var conflicts: seq[string] = @[]
  result.correctedWithoutDelay =
    counterOf(page, 0x0000, "errors", ckMonotonic, 4, conflicts)
  result.correctedWithDelay =
    counterOf(page, 0x0001, "errors", ckMonotonic, 4, conflicts)
  result.totalRereadsRewrites =
    counterOf(page, 0x0002, "operations", ckMonotonic, 4, conflicts)
  result.totalErrorsCorrected =
    counterOf(page, 0x0003, "errors", ckMonotonic, 4, conflicts)
  result.correctionAlgorithmInvocations =
    counterOf(page, 0x0004, "invocations", ckMonotonic, 4, conflicts)
  result.totalBytesProcessed =
    counterOf(page, 0x0005, "bytes", ckMonotonic, 8, conflicts)
  result.totalUncorrectedErrors =
    counterOf(page, 0x0006, "errors", ckMonotonic, 4, conflicts)

  let observed = result.correctedWithoutDelay.present or
    result.totalErrorsCorrected.present or
    result.totalUncorrectedErrors.present
  result.outcome = pageOutcome(page, observed)
  if page.problem.len > 0:
    result.detail = page.problem
  if conflicts.len > 0:
    # An error-counter page that publishes one of its counters twice states
    # no usable value for it. The page is reported as malformed rather than
    # as a partial observation, because the ambiguity is a property of the
    # page and not of one counter.
    result.outcome = doMalformed
    result.detail = conflicts.join("; ")

proc decodeNonMediumErrors*(page: LogPage): NonMediumErrors =
  ## Decode the non-medium error log page.
  ##
  ## A non-medium error is an error the device does not attribute to the
  ## medium. The count stays its own quantity: it is never added to a media
  ## error count and never subtracted from one.
  result.decoder = DecoderIdentity
  var conflicts: seq[string] = @[]
  result.count = counterOf(page, 0x0000, "errors", ckMonotonic, 4, conflicts)
  result.outcome = pageOutcome(page, result.count.present)
  if page.problem.len > 0:
    result.detail = page.problem
  elif conflicts.len > 0:
    result.outcome = doMalformed
    result.detail = conflicts.join("; ")
  elif not result.count.present:
    result.detail = "the page does not carry the non-medium error count"

const
  TemperatureParameterMinimum* = 2
    ## The bytes of a temperature parameter: a reserved byte and the
    ## temperature in degrees Celsius.
  TemperatureUnavailable* = 0xff
    ## The byte that means the device does not report a temperature.

proc temperatureOf(page: LogPage, code: int,
                   conflicts: var seq[string]): Counter =
  ## The temperature of one parameter, or a counter that was not observed.
  ##
  ## The temperature is data byte 1 of a two-byte parameter. The byte `0x00`
  ## is the device's "zero degrees or less" and is observed as zero; the
  ## byte `0xff` is its explicit "not available" and is reported as no
  ## observation at all, never as 255 degrees.
  ##
  ## A temperature parameter the page publishes twice is ambiguous, and the
  ## ambiguity is recorded instead of one of the two readings.
  result = Counter(present: false, unit: "celsius", kind: ckGauge)
  let selected = selectParameter(page, code)
  if not selected.found:
    return
  if not selected.usable:
    conflicts.add selected.detail
    return
  let data = selected.parameter.data
  if data.len < TemperatureParameterMinimum:
    return
  if int(data[1]) == TemperatureUnavailable:
    return
  result.present = true
  result.value = $int(data[1])

proc decodeTemperature*(page: LogPage): TemperatureReading =
  ## Decode the temperature log page.
  ##
  ## The current temperature and the reference temperature are gauges: they
  ## describe a state and may move in either direction.
  result.decoder = DecoderIdentity
  var conflicts: seq[string] = @[]
  result.current = temperatureOf(page, 0x0000, conflicts)
  result.reference = temperatureOf(page, 0x0001, conflicts)
  result.outcome = pageOutcome(page, result.current.present)
  if page.problem.len > 0:
    result.detail = page.problem
  elif conflicts.len > 0:
    result.outcome = doMalformed
    result.detail = conflicts.join("; ")
  elif not result.current.present:
    let parameter = selectParameter(page, 0x0000)
    if parameter.found and parameter.usable and
        parameter.parameter.data.len >= TemperatureParameterMinimum:
      result.detail = "the device reports the current temperature as not " &
        "available"
    else:
      result.detail = "the page does not carry a current temperature"

proc asciiField(data: seq[byte], offset, length: int): string =
  ## A fixed-width ASCII field of digits, or the empty string.
  ##
  ## The value is accepted only when every byte is a decimal digit: a field
  ## of spaces or of filler is an absent date, never a zero week.
  if offset < 0 or offset + length > data.len:
    return ""
  var text = ""
  for i in 0 ..< length:
    let c = data[offset + i]
    if c < byte('0') or c > byte('9'):
      return ""
    text.add char(c)
  text

proc decodeLifetimeCycles*(page: LogPage): LifetimeCycles =
  ## Decode the start-stop cycle counter log page.
  ##
  ## The manufacturer date is read from parameter `0x0001` as the ASCII year
  ## and week the device reports. It is kept as its own fields, and it is
  ## never presented as a firmware date or as the date of the observation.
  result.decoder = DecoderIdentity
  var conflicts: seq[string] = @[]
  let manufactured = selectParameter(page, 0x0001)
  if manufactured.found and manufactured.usable and
     manufactured.parameter.data.len >= 6:
    result.manufacturedYear = asciiField(manufactured.parameter.data, 0, 4)
    result.manufacturedWeek = asciiField(manufactured.parameter.data, 4, 2)
  elif manufactured.found and not manufactured.usable:
    conflicts.add manufactured.detail
  result.specifiedStartStopCycles =
    counterOf(page, 0x0003, "cycles", ckMonotonic, 4, conflicts)
  result.accumulatedStartStopCycles =
    counterOf(page, 0x0004, "cycles", ckMonotonic, 4, conflicts)
  result.specifiedLoadUnloadCycles =
    counterOf(page, 0x0005, "cycles", ckMonotonic, 4, conflicts)
  result.accumulatedLoadUnloadCycles =
    counterOf(page, 0x0006, "cycles", ckMonotonic, 4, conflicts)
  let observed = result.accumulatedStartStopCycles.present or
    result.accumulatedLoadUnloadCycles.present
  result.outcome = pageOutcome(page, observed)
  if page.problem.len > 0:
    result.detail = page.problem
  elif not observed:
    result.detail = "the page does not carry an accumulated cycle counter"

const
  SelfTestCodeNames = ["default", "background_short", "background_long",
    "reserved_3", "abort_background", "foreground_short", "foreground_long",
    "reserved_7"]

  SelfTestResultNames = ["completed", "aborted_by_user", "aborted_device_reset",
    "unknown_error_incomplete", "completed_segment_failed",
    "failed_first_segment", "failed_second_segment", "failed_segment",
    "reserved_8", "reserved_9", "reserved_10", "reserved_11", "reserved_12",
    "reserved_13", "reserved_14", "self_test_in_progress"]

proc selfTestCodeName*(value: int): string =
  ## The stable name of a self-test code.
  if value >= 0 and value < SelfTestCodeNames.len:
    SelfTestCodeNames[value]
  else:
    "undefined_" & $value

proc selfTestResultName*(value: int): string =
  ## The stable name of a self-test result.
  if value >= 0 and value < SelfTestResultNames.len:
    SelfTestResultNames[value]
  else:
    "undefined_" & $value

const
  SelfTestPageCode* = 0x10
    ## The self-test results log page.
  SelfTestFirstParameter* = 0x0001
    ## The parameter code of the first self-test result entry.
  SelfTestLastParameter* = 0x0014
    ## The parameter code of the last self-test result entry.
  SelfTestParameterDataLength* = 16
    ## The data length of one self-test result parameter: the parameter is
    ## twenty bytes including its four-byte header.

proc decodeSelfTestHistory*(body: seq[byte]): SelfTestHistory =
  ## Decode the self-test results page.
  ##
  ## The page is a **parameter list**: each of its twenty entries is a
  ## twenty-byte parameter with a two-byte code, a control byte, a length
  ## byte and sixteen data bytes. The decoder validates the page identity,
  ## the declared length, the parameter code range and the parameter length
  ## before it decodes an entry, and it stops at an unused entry.
  ##
  ## An entry whose failing LBA is the all-ones sentinel reports no LBA at
  ## all: the sentinel is a statement that the device does not carry the
  ## address, not an address of 2^64-1.
  ##
  ## The decoder **reads** the history. It never starts, aborts or resumes a
  ## self-test, and it never claims that a test is running from anything but
  ## the device's own in-progress result code.
  result.decoder = DecoderIdentity
  result.entries = @[]
  result.complete = false
  if body.len < 4:
    result.outcome = doMalformed
    result.detail = "the response is shorter than a log page header"
    return
  let page = int(body[0] and 0x3f)
  let subpage = int(body[1])
  if page != SelfTestPageCode:
    result.outcome = doMalformed
    result.detail = "the response reports page 0x" & page.toHex(2) &
      " instead of the self-test results page"
    return
  if subpage != 0 and subpage != SubpageSupportedValue:
    result.outcome = doMalformed
    result.detail = "the response reports subpage 0x" & subpage.toHex(2) &
      " for a page without a subpage"
    return
  let declared = be16(body, 2)
  let available = body.len - 4
  if declared < 0:
    result.outcome = doMalformed
    result.detail = "the declared page length is not available"
    return
  if declared > available:
    result.truncated = true
    result.detail = "the response declares " & $declared &
      " bytes but carries " & $available
  let limit = min(declared, available)
  var offset = 0
  var malformed = false
  while offset + SelfTestEntryLength <= limit and
        result.entries.len < MaxSelfTestEntries:
    let code = be16(body, 4 + offset)
    let length = int(body[4 + offset + 3])
    if code == 0 and length == 0:
      # An unused parameter: the device filled nothing here, so the
      # history ends without a defect.
      break
    if code < SelfTestFirstParameter or code > SelfTestLastParameter or
       length != SelfTestParameterDataLength:
      malformed = true
      result.detail = "a self-test parameter carries code 0x" &
        code.toHex(4) & " and " & $length & " data bytes instead of a " &
        "result entry"
      break
    let data = 4 + offset + 4
    let codeByte = int(body[data])
    let resultCode = codeByte and 0x0f
    var lbaUnavailable = true
    for i in 0 ..< 8:
      if int(body[data + 4 + i]) != 0xff:
        lbaUnavailable = false
    result.entries.add SelfTestEntry(
      index: code,
      testCode: (codeByte shr 5) and 0x07,
      testName: selfTestCodeName((codeByte shr 5) and 0x07),
      resultCode: resultCode, resultName: selfTestResultName(resultCode),
      failedSegment: int(body[data + 1]),
      powerOnHours: $be16(body, data + 2),
      inProgress: resultCode == 0x0f,
      lbaFirstFailure: (if lbaUnavailable: "" else: be64(body, data + 4)),
      senseKey: int(body[data + 12] and 0x0f),
      asc: int(body[data + 13]),
      ascq: int(body[data + 14]),
      vendorByte: int(body[data + 15]))
    offset += SelfTestEntryLength
  if malformed:
    result.outcome = doMalformed
  elif result.truncated:
    result.outcome = doTruncated
  else:
    result.outcome = doObserved
  result.complete = not malformed and not result.truncated and
    (result.entries.len < MaxSelfTestEntries or offset >= limit)

proc decodePortInventory*(page: LogPage): PortInventory =
  ## The protocol-specific port page, as an inventory.
  ##
  ## Every parameter keeps its code, its length and its bytes. Decoder
  ## version 1 does not interpret the per-PHY payload of this page: the page
  ## layout is not assumed, and no counter is invented from a parameter whose
  ## semantics this decoder has not established. The transport PHY counters
  ## that Ironkeeper observes through sysfs remain the authoritative
  ## per-PHY observation.
  result.decoder = DecoderIdentity
  result.parameters = @[]
  if page.declaredLength < 0:
    result.outcome = doMalformed
    result.detail = page.problem
    return
  for parameter in page.parameters:
    result.parameters.add PortParameter(code: parameter.code,
                                        length: parameter.data.len,
                                        data: parameter.data)
  result.outcome = pageOutcome(page, result.parameters.len > 0)
  if page.problem.len > 0:
    result.detail = page.problem
  elif result.parameters.len == 0:
    result.detail = "the page carries no port parameters"
