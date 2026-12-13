## The pending defects and background scan decoders.
##
## ## Two quantities that never substitute for each other
##
## The dedicated pending defects log (`0x15/0x01`) reports a **count** in a
## defined parameter, and each pending defect in its own parameter. The
## background scan results log (`0x15/0x00`) reports the state of the
## device's background media scan and the events it recorded. They are
## different questions with different answers:
##
##   * this module never produces `scsi.pending_defect_count` from a
##     background scan result, an empty event list, a grown defect count, a
##     successful read or a health status;
##   * the count is read from parameter `0x0000` and **never** from the
##     number of decoded defect parameters: a truncated record list is a
##     truncated list, not a smaller count;
##   * an observed count of zero is a real zero, and an absent count is
##     `unavailable` with the reason recorded.
##
## ## What is preserved
##
## Every record keeps its index, its LBA as an exact decimal string and, for
## a pending defect, the accumulated power-on hours the device reported with
## it. The record list is bounded, the truncation is preserved, and a
## malformed parameter stops the record decode without discarding the count
## that was already parsed.
##
## ## What is not claimed
##
## Decoder version 1 decodes the documented fields of a background scan
## event: the LBA, the sense key, the additional sense code and qualifier and
## the reassignment status. It does **not** decode an event timestamp: the
## event parameter of SBC-3 carries none that this decoder can establish from
## the response, and an invented timestamp would be worse than an explicit
## absence. The remaining bytes of every event are preserved verbatim.
##
## Nothing here activates, restarts, suspends or reconfigures background
## scanning. The page is read and nothing else.

import std/strutils

from ironkeeper/storage/scsilog import LogPage, LogParameter, be16, be32, be64,
  parameterOf, selectParameter
from ironkeeper/storage/scsicapability import DiagnosticOutcome, doObserved,
  doUnavailable, doMalformed, doTruncated, DecoderIdentity

const
  PendingDefectCountParameter* = 0x0000
    ## The parameter that carries the pending defect count.
  PendingDefectFirstRecordParameter* = 0x0001
    ## The first parameter that carries a pending defect record.
  MaxPendingDefectRecords* = 2048
    ## The implementation bound on decoded pending defect records.
  BackgroundScanStatusParameter* = 0x0000
    ## The parameter that carries the background scan status.
  BackgroundScanStatusMinimum* = 12
    ## The shortest status parameter data that carries every field.
  BackgroundScanEventMinimum* = 20
    ## The shortest event parameter data that carries the accumulated
    ## power-on time, the reassignment status, the sense key and the LBA.
  MaxBackgroundScanEvents* = 2048
    ## The implementation bound on decoded background scan events.

type
  PendingDefectRecord* = object
    ## One pending defect, as the device reported it.
    index*: int
      ## The index the device gave the record, not a position in a list.
    lba*: string
      ## The logical block address as an exact decimal string, or the empty
      ## string when the record does not carry one.
    accumulatedPowerOnHours*: string
      ## The device lifetime reference of the record, or the empty string.

  PendingDefects* = object
    ## The result of decoding the dedicated pending defects page.
    outcome*: DiagnosticOutcome
    count*: string
      ## The exact count, or the empty string when it was not observed.
    countObserved*: bool
    records*: seq[PendingDefectRecord]
    recordsComplete*: bool
      ## True when every record parameter of the page was decoded.
    truncated*: bool
    malformed*: bool
    agreement*: string
      ## The relationship between the count and the decoded records:
      ## `consistent`, `fewer_records_than_count`, `more_records_than_count`
      ## or `unknown`. The count is never replaced by a record tally.
    detail*: string
    decoder*: string

  BackgroundScanEvent* = object
    ## One recorded background scan event.
    index*: int
    accumulatedPowerOnMinutes*: string
      ## The device lifetime reference the event carries, in minutes.
    lba*: string
    senseKey*: int
      ## `-1` when the event does not carry a sense key.
    asc*: int
    ascq*: int
    reassignValue*: int
    reassignStatus*: string
    recovered*: bool
      ## True when the device reports the block as recovered or reassigned.
    unresolved*: bool
      ## True when the device reports a medium error that it did not
      ## recover or reassign.
    raw*: seq[byte]
      ## Every byte of the event parameter, preserved verbatim.

  BackgroundScan* = object
    ## The result of decoding the background scan results page.
    outcome*: DiagnosticOutcome
    statusPresent*: bool
    statusValue*: int
    statusName*: string
    accumulatedPowerOnMinutes*: string
    accumulatedPowerOnHours*: string
      ## Derived from the minutes and kept **next to** them: the original
      ## value and unit are never replaced.
    scansPerformed*: string
    mediumScansPerformed*: string
    scanProgressRaw*: int
    scanProgressPercent*: string
    events*: seq[BackgroundScanEvent]
    eventsComplete*: bool
    truncated*: bool
    detail*: string
    decoder*: string

const
  BmsStatusNames = ["no_scans_active", "scan_active", "pre_scan_active",
    "halted_fatal_error", "halted_vendor_pattern",
    "halted_medium_formatted_without_plist", "halted_vendor_specific",
    "halted_temperature_out_of_range", "waiting_bms_interval_timer"]

  ReassignStatusNames = ["reserved", "require_write_or_reassign",
    "successfully_reassigned", "reserved_3", "reassignment_failed",
    "recovered_via_rewrite_in_place", "reassigned_by_app_valid_data",
    "reassigned_by_app_no_valid_data", "unsuccessfully_reassigned_by_app"]

proc bmsStatusName*(value: int): string =
  ## The stable name of a background scan (BMS) status value.
  ##
  ## A value outside the defined range is named by its number: it is never
  ## mapped onto "no scans active".
  if value >= 0 and value < BmsStatusNames.len:
    BmsStatusNames[value]
  else:
    "undefined_" & $value

proc reassignStatusName*(value: int): string =
  ## The stable name of a reassignment status value.
  if value >= 0 and value < ReassignStatusNames.len:
    ReassignStatusNames[value]
  else:
    "undefined_" & $value

proc decodePendingDefects*(page: LogPage): PendingDefects =
  ## Decode the dedicated pending defects page.
  ##
  ## The count comes from parameter `0x0000` only. The defect records are
  ## decoded separately, they are bounded, and their number is compared with
  ## the count **without** ever replacing it.
  result.decoder = DecoderIdentity
  result.records = @[]
  result.truncated = page.truncated
  result.malformed = page.malformed
  result.agreement = "unknown"
  result.countObserved = false

  if page.declaredLength < 0:
    # The page does not answer this question at all.
    result.outcome = doMalformed
    result.detail = page.problem
    return

  # The count comes from the singleton parameter `0x0000` only. A page that
  # publishes it twice has published an ambiguity, not a count: the selection
  # refuses it, the count stays unobserved and the page is reported malformed.
  let countParameter = selectParameter(page, PendingDefectCountParameter)
  if countParameter.found:
    if not countParameter.usable:
      result.malformed = true
      result.detail = countParameter.detail
    elif countParameter.parameter.data.len < 4:
      result.malformed = true
      result.detail = "the pending defect count parameter carries " &
        $countParameter.parameter.data.len & " bytes instead of a count"
    else:
      result.count = $be32(countParameter.parameter.data, 0)
      result.countObserved = true

  var boundLimited = false
  for parameter in page.parameters:
    if parameter.code < PendingDefectFirstRecordParameter:
      continue
    if result.records.len >= MaxPendingDefectRecords:
      boundLimited = true
      break
    if parameter.data.len < 12:
      result.malformed = true
      if result.detail.len == 0:
        result.detail = "a pending defect record carries fewer than twelve " &
          "bytes"
      continue
    result.records.add PendingDefectRecord(
      index: parameter.code,
      accumulatedPowerOnHours: $be32(parameter.data, 0),
      lba: be64(parameter.data, 4))

  result.recordsComplete = not result.malformed and not page.truncated and
    not boundLimited

  if result.countObserved and result.recordsComplete:
    if result.count == $result.records.len:
      result.agreement = "consistent"
    elif result.records.len < parseInt(result.count):
      result.agreement = "fewer_records_than_count"
    else:
      result.agreement = "more_records_than_count"

  if result.malformed:
    result.outcome = doMalformed
  elif page.truncated:
    result.outcome = doTruncated
  elif result.countObserved:
    result.outcome = doObserved
  else:
    result.outcome = doUnavailable
    result.detail = "the page does not carry the pending defect count " &
      "parameter: the count was not observed"

proc progressPercent(raw: int): string =
  ## A 1/65536 progress value as a percentage with two decimals.
  ##
  ## The conversion is integer arithmetic: a progress value is a fraction,
  ## not an error counter, and it never passes through a floating-point
  ## accumulator.
  if raw < 0:
    return ""
  let hundredths = (raw * 10000) div 65536
  $(hundredths div 100) & "." & align($(hundredths mod 100), 2, '0')

proc decodeBackgroundScan*(page: LogPage): BackgroundScan =
  ## Decode the background scan results page.
  ##
  ## The status parameter and the event parameters are decoded separately.
  ## An empty event list is reported as an empty event list: it is **not**
  ## reported as a completed media scan, and it never becomes evidence about
  ## the pending defect count.
  result.decoder = DecoderIdentity
  result.events = @[]
  result.statusPresent = false
  result.statusValue = -1
  result.scanProgressRaw = -1
  result.truncated = page.truncated
  result.eventsComplete = false

  if page.declaredLength < 0:
    result.outcome = doMalformed
    result.detail = page.problem
    return

  # The status is a singleton parameter. A page that publishes it twice does
  # not establish a scan state, so the status stays unobserved rather than
  # taking whichever occurrence came first.
  let status = selectParameter(page, BackgroundScanStatusParameter)
  if status.found and not status.usable:
    result.detail = status.detail
    result.outcome = doMalformed
    return
  if status.found:
    let data = status.parameter.data
    if data.len < 12:
      result.detail = "the background scan status parameter carries " &
        $data.len & " bytes instead of the twelve of the status"
    else:
      result.statusPresent = true
      result.statusValue = int(data[5])
      result.statusName = bmsStatusName(result.statusValue)
      let minutes = be32(data, 0)
      result.accumulatedPowerOnMinutes = $minutes
      result.accumulatedPowerOnHours = $(minutes div 60)
      result.scansPerformed = $be16(data, 6)
      result.scanProgressRaw = be16(data, 8)
      result.scanProgressPercent = progressPercent(result.scanProgressRaw)
      result.mediumScansPerformed = $be16(data, 10)

  var boundLimited = false
  var malformedEvent = false
  for parameter in page.parameters:
    if parameter.code < 1:
      continue
    if result.events.len >= MaxBackgroundScanEvents:
      boundLimited = true
      break
    var event = BackgroundScanEvent(index: parameter.code, senseKey: -1,
                                    asc: -1, ascq: -1, raw: parameter.data)
    if parameter.data.len < BackgroundScanEventMinimum:
      malformedEvent = true
      result.events.add event
      continue
    # The standard event payload: accumulated power-on minutes at 0-3, the
    # reassignment status in the high nibble and the sense key in the low
    # nibble of byte 4, ASC at 5, ASCQ at 6 and the LBA at 12-19.
    event.accumulatedPowerOnMinutes = $be32(parameter.data, 0)
    event.lba = be64(parameter.data, 12)
    event.reassignValue = int((parameter.data[4] shr 4) and 0x0f)
    event.senseKey = int(parameter.data[4] and 0x0f)
    event.asc = int(parameter.data[5])
    event.ascq = int(parameter.data[6])
    event.reassignStatus = reassignStatusName(event.reassignValue)
    # Only the statuses that establish that the block's contents are
    # available again count as recovered. Status 7 explicitly reports a
    # reassignment without valid data, so it is adverse, not recovered.
    event.recovered = event.reassignValue in [2, 5, 6]
    event.unresolved = event.senseKey == 0x03 and not event.recovered
    result.events.add event

  result.eventsComplete = not malformedEvent and not page.malformed and
    not page.truncated and not boundLimited
  if malformedEvent:
    result.detail = "a background scan event carries fewer than twelve bytes"
  elif boundLimited:
    result.detail = "the event list was truncated at the implementation bound"
  elif page.truncated:
    result.detail = page.problem

  if malformedEvent or page.malformed:
    result.outcome = doMalformed
  elif page.truncated:
    result.outcome = doTruncated
  elif result.statusPresent:
    result.outcome = doObserved
  else:
    result.outcome = doUnavailable
    if result.detail.len == 0:
      result.detail = "the page does not carry the background scan status " &
        "parameter: the scan status was not observed"


