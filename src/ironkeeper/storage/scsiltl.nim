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

  SelfTestSlotState* = enum
    ## What one allocated self-test log slot establishes.
    ##
    ## The log allocates twenty slots whether or not the device has ever run a
    ## test: an unused slot carries a valid parameter code and control header
    ## with a **zero payload**. Counting an unused slot as a completed test is
    ## the defect this state exists to remove.
    stsUnused
      ## The slot carries no result: its payload is entirely zero.
    stsEstablished
      ## The slot carries a real, decodable self-test result.
    stsMalformed
      ## The slot names a code or length that does not describe a result.
    stsDuplicate
      ## The slot repeats a parameter code an earlier slot already carried, so
      ## one of the two values cannot be established.

  SelfTestResultClass* = enum
    ## The class of an established self-test result.
    ##
    ## It is a classification of the device's own result code, not a verdict
    ## about the medium: a `completed` test is a test that finished, and it is
    ## neither a health PASS nor a statement about any sector.
    strcCompleted
      ## The test completed without an error the device recorded.
    strcFailed
      ## The test completed with a failure the device recorded.
    strcAborted
      ## The test was aborted (by user, by reset, or unknown).
    strcInProgress
      ## The device reports the test as still in progress.
    strcReserved
      ## A reserved result code.
    strcUnknown
      ## A result code outside the defined set.

  SelfTestEntry* = object
    ## One self-test history entry.
    index*: int
    state*: SelfTestSlotState
      ## What the slot establishes. Only `stsEstablished` entries carry a
      ## measurement; the others are slot facts, never test results.
    testCode*: int
    testName*: string
    resultCode*: int
    resultName*: string
    resultClass*: SelfTestResultClass
    failedSegment*: int
    powerOnHours*: string
    inProgress*: bool
    lbaFirstFailure*: string
    senseKey*: int
    asc*: int
    ascq*: int
    vendorByte*: int
    raw*: seq[byte]
      ## The exact sixteen-byte payload of the slot, preserved verbatim.

  SelfTestHistory* = object
    ## The decoded self-test history.
    entries*: seq[SelfTestEntry]
      ## The **established** tests, and only those. `entries.len` is therefore
      ## the number of historical tests, not the number of allocated slots.
    slots*: seq[SelfTestEntry]
      ## Every allocated slot the page carried, established or not, so that a
      ## reader can see the whole roster and its identities.
    established*: int
      ## The number of established tests.
    unusedSlots*: int
      ## The number of allocated slots that carry no result.
    malformedSlots*: int
      ## The number of slots that could not be decoded.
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

proc selfTestResultClass*(value: int): SelfTestResultClass =
  ## The class of an established self-test result code.
  ##
  ## The classes are deliberately distinct: a completed test, a failed test, an
  ## aborted test, a test in progress, a reserved code and a code outside the
  ## defined set are six different facts, and a reader that has to know whether
  ## a test passed must not receive "completed" for any of the last four.
  case value
  of 0x00: strcCompleted
  of 0x04, 0x05, 0x06, 0x07: strcFailed
  of 0x01, 0x02, 0x03: strcAborted
  of 0x0f: strcInProgress
  of 0x08 .. 0x0e: strcReserved
  else: strcUnknown

proc selfTestSlotStateName*(state: SelfTestSlotState): string =
  ## The stable wire name of a self-test slot state.
  case state
  of stsUnused: "unused"
  of stsEstablished: "established"
  of stsMalformed: "malformed"
  of stsDuplicate: "duplicate"

proc selfTestResultClassName*(value: SelfTestResultClass): string =
  ## The stable wire name of a self-test result class.
  case value
  of strcCompleted: "completed"
  of strcFailed: "failed"
  of strcAborted: "aborted"
  of strcInProgress: "in_progress"
  of strcReserved: "reserved"
  of strcUnknown: "unknown"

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
  ## The page is a **parameter list** of twenty allocated slots. A slot is
  ## allocated whether or not the device ever ran a test, and an unused slot
  ## carries a valid parameter code and control header with an all-zero
  ## sixteen-byte payload. This decoder therefore reads **every** slot and
  ## classifies it, and it counts an entry as a historical test only when the
  ## slot carries a result.
  ##
  ## The rules the classification follows:
  ##
  ##   * a slot whose payload is entirely zero is `stsUnused` - a slot fact,
  ##     not a completed test;
  ##   * a populated slot is `stsEstablished` whatever its result code, because
  ##     "the test completed", "the test failed", "the test is in progress" and
  ##     "the result is reserved" are different answers and none of them is the
  ##     absence of an answer;
  ##   * a populated slot is **never** discarded for a zero power-on hour or a
  ##     zero failing LBA: a device that has run a test at hour zero, or that is
  ##     running one now, reports exactly that;
  ##   * a parameter whose length is not sixteen bytes is `stsMalformed`, and
  ##   * a parameter that repeats an earlier parameter code is `stsDuplicate`,
  ##     because one of the two values cannot be the one answer.
  ##
  ## An entry whose failing LBA is the all-ones sentinel reports no LBA at
  ## all. The decoder **reads** the history: it never starts, aborts or
  ## resumes a test, and it never claims that a test is running from anything
  ## but the device's own in-progress result code.
  result.decoder = DecoderIdentity
  result.entries = @[]
  result.slots = @[]
  result.established = 0
  result.unusedSlots = 0
  result.malformedSlots = 0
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
  var seen: seq[tuple[code: int, slot: int]] = @[]
  while offset + 4 <= limit:
    let code = be16(body, 4 + offset)
    let length = int(body[4 + offset + 3])
    if code < 0:
      inc result.malformedSlots
      break
    if code < SelfTestFirstParameter or code > SelfTestLastParameter or
       length != SelfTestParameterDataLength or offset + 4 + length > limit:
      # The parameter does not describe a sixteen-byte result. It is preserved
      # as a malformed slot and the scan continues at the next parameter the
      # length byte names, so one bad slot does not hide the rest.
      result.slots.add SelfTestEntry(index: code, state: stsMalformed)
      inc result.malformedSlots
      offset += 4 + length
      continue
    var data = newSeq[byte](length)
    for i in 0 ..< length:
      data[i] = body[4 + offset + 4 + i]
    var populated = false
    for b in data:
      if b != 0:
        populated = true
        break
    # The parameter code is the identity of **one** allocated slot, so the
    # duplicate check comes before the classification and applies to every
    # well-formed slot whatever its payload. Unused/unused, unused/established
    # and established/unused are the same defect: the page published one slot
    # identity twice, so neither occurrence is the slot's one answer. The first
    # occurrence was classified before the repetition was seen, so it is
    # demoted here instead of being left as the answer the page did not give.
    var earlierSlot = -1
    for known in seen:
      if known.code == code:
        earlierSlot = known.slot
        break
    if earlierSlot >= 0:
      if result.slots[earlierSlot].state == stsEstablished:
        dec result.established
        var retained: seq[SelfTestEntry] = @[]
        for entry in result.entries:
          if entry.index != code:
            retained.add entry
        result.entries = retained
      elif result.slots[earlierSlot].state == stsUnused:
        dec result.unusedSlots
      let earlierRaw = result.slots[earlierSlot].raw
      result.slots[earlierSlot] = SelfTestEntry(index: code,
                                                state: stsDuplicate,
                                                raw: earlierRaw)
      result.slots.add SelfTestEntry(index: code, state: stsDuplicate, raw: data)
      inc result.malformedSlots
      offset += 4 + length
      continue
    seen.add (code: code, slot: result.slots.len)
    if not populated:
      result.slots.add SelfTestEntry(index: code, state: stsUnused, raw: data)
      inc result.unusedSlots
      offset += 4 + length
      continue
    let codeByte = int(data[0])
    let resultCode = codeByte and 0x0f
    var lbaUnavailable = true
    for i in 0 ..< 8:
      if int(data[4 + i]) != 0xff:
        lbaUnavailable = false
    let testCode = (codeByte shr 5) and 0x07
    var entry = SelfTestEntry(
      index: code, state: stsEstablished, testCode: testCode,
      testName: selfTestCodeName(testCode), resultCode: resultCode,
      resultName: selfTestResultName(resultCode),
      resultClass: selfTestResultClass(resultCode),
      failedSegment: int(data[1]), powerOnHours: $be16(data, 2),
      inProgress: resultCode == 0x0f,
      lbaFirstFailure: (if lbaUnavailable: "" else: be64(data, 4)),
      senseKey: int(data[12] and 0x0f), asc: int(data[13]),
      ascq: int(data[14]), vendorByte: int(data[15]), raw: data)
    result.slots.add entry
    result.entries.add entry
    inc result.established
    offset += 4 + length
  var duplicates = 0
  for slot in result.slots:
    if slot.state == stsDuplicate:
      inc duplicates
  if duplicates > 0:
    result.outcome = doMalformed
    result.detail = $duplicates & " self-test slot(s) repeat a parameter " &
      "code, so the page does not establish one answer per slot"
  elif result.malformedSlots > 0:
    result.outcome = doMalformed
    if result.detail.len == 0:
      result.detail = $result.malformedSlots & " self-test slot(s) do not " &
        "describe a result"
  elif result.truncated:
    result.outcome = doTruncated
  else:
    result.outcome = doObserved
  result.complete = result.malformedSlots == 0 and not result.truncated
  if result.complete and result.established == 0:
    result.detail = "the page allocates " & $result.slots.len &
      " slot(s) and every one of them is unused: the device has recorded no " &
      "self-test result"
  elif result.complete:
    result.detail = "the page allocates " & $result.slots.len & " slot(s): " &
      $result.established & " established test(s) and " & $result.unusedSlots &
      " unused slot(s)"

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
