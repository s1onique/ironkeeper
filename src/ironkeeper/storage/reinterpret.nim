##!-- An offline reinterpretation of a captured diagnostic receipt.
##
## The reinterpretation is a **different document** from the receipt it reads.
## A receipt states what one execution established with the decoders that ran
## at the time; this document states what the **corrected** decoders now make
## of the same captured bytes. It exists because a decoder defect is not cured
## by re-reading the device: the bytes are already recorded, and the honest
## correction is a second reading of them.
##
## It therefore never:
##
## * issues a command, opens a device or reads a surface - its only input is
##   the parsed receipt;
## * replaces, rewrites or retroactively upgrades the original receipt;
## * enters the production job registry as a newly executed operation;
## * claims bytes the original acquisition never retrieved. The background
##   scan of the historical receipt was captured at a 1,024-byte allocation
##   against a declared 49,172-byte response, and no offline reading can make
##   the missing 48,148 bytes appear. The event history stays explicitly
##   incomplete, whatever the decoder now does with the bytes it has.
##
## The document is identified as offline in four independent places: the
## `origin` field, the `offline` flag, the decoder identity and the note that
## travels with the provenance. A reader cannot mistake it for a fresh
## physical observation without ignoring all four.

import std/[json, strutils]

from ironkeeper/storage/scsicapability import outcomeName, DiagnosticOutcome,
  doObserved, doTruncated, doUnavailable, doMalformed, doDeviceRejected
from ironkeeper/storage/scsilog import parseLogPage, LogPage
from ironkeeper/storage/scsiltl import decodeSelfTestHistory,
  selfTestSlotStateName, selfTestResultClassName
from ironkeeper/storage/scsidefects import decodeBackgroundScan,
  decodePendingDefects
from ironkeeper/storage/scsiinfoexc import decodeInformationalExceptions,
  informationalExceptionsAscText, informationalExceptionsAscqText

const
  ReinterpretationSchemaVersion* = 1
    ## The schema version of the reinterpretation document.
  ReinterpretationOrigin* = "offline_reinterpretation"
    ## The origin stated by every reinterpretation document.
  ReinterpretationDecoderIdentity* = "irk-scsi-diagnostic-offline-v1"
    ## The identity of the corrected decoder set this document was produced
    ## with. It is not the decoder identity of the receipt it reads.

type
  ReinterpretationProvenance* = object
    ## What the document states about the receipt it reads.
    ##
    ## Every field is supplied by the caller that read the receipt, because
    ## this module performs no I/O: a digest it computed itself from bytes it
    ## also read would still be a claim about its own input.
    receiptPath*: string
    receiptDigest*: string
    interpretationTimestamp*: string

proc bytesOfHex(hex: string): seq[byte] =
  result = @[]
  var i = 0
  while i + 1 < hex.len:
    let pair = hex[i .. i + 1]
    var value = 0
    for c in pair:
      value = value * 16 + (if c in {'0'..'9'}: ord(c) - ord('0')
                            elif c in {'a'..'f'}: ord(c) - ord('a') + 10
                            elif c in {'A'..'F'}: ord(c) - ord('A') + 10
                            else: 0)
    result.add byte(value and 0xff)
    i += 2

proc pageOfEvidence(entry: JsonNode): tuple[page, subpage: int] =
  ## The page identity a captured command addressed, from its command text.
  ##
  ## Both the historical receipts and the current ones describe the command
  ## as `LOG SENSE 0x15/0x00`, so the identity is read from that text rather
  ## than from a field the historical receipt does not carry.
  result = (page: -1, subpage: -1)
  if not entry.hasKey("command"): return
  let text = entry["command"].getStr
  let marker = text.find("0x")
  if marker < 0: return
  let slash = text.find('/', marker)
  if slash < 0: return
  try:
    result.page = parseHexInt(text[marker + 2 ..< slash])
    let tail = text[slash + 1 .. ^1]
    let tailMarker = tail.find("0x")
    result.subpage = if tailMarker == 0: parseHexInt(tail[2 .. ^1])
                     else: parseHexInt(tail)
  except ValueError:
    result = (page: -1, subpage: -1)

proc evidenceFor(receipt: JsonNode, page, subpage: int): JsonNode =
  ## The captured evidence row that addressed one page, or nil.
  ##
  ## The row is the **authoritative** command of its logical question: when a
  ## receipt carries an expansion (`attempt` 2), the row that answered the
  ## question is the one whose page matches and whose response the decoder
  ## used. The first matching row is the planned command; that is the row the
  ## historical receipt has, and it is the row this document reads.
  result = nil
  if not receipt.hasKey("command_evidence"): return
  for entry in receipt["command_evidence"]:
    let identity = pageOfEvidence(entry)
    if identity.page == page and identity.subpage == subpage:
      return entry

proc rawOf(entry: JsonNode): seq[byte] =
  ## The captured response bytes of one evidence row.
  if entry.isNil or not entry.hasKey("raw_hex"): return @[]
  bytesOfHex(entry["raw_hex"].getStr)

proc commandIdOf(entry: JsonNode): string =
  if entry.isNil or not entry.hasKey("id"): "" else: entry["id"].getStr

proc hexBytes(data: seq[byte]): string =
  ## The lowercase hexadecimal text of a byte sequence.
  const digits = "0123456789abcdef"
  result = newStringOfCap(data.len * 2)
  for value in data:
    result.add digits[int(value shr 4)]
    result.add digits[int(value and 0x0f)]

proc selfTestNode(entry: JsonNode): JsonNode =
  ## The corrected reading of the self-test page.
  result = newJObject()
  result["source_command"] = newJString(commandIdOf(entry))
  result["page"] = newJString("0x10/0x00")
  let raw = rawOf(entry)
  if raw.len == 0:
    result["outcome"] = newJString(outcomeName(doUnavailable))
    result["detail"] = newJString("the original receipt preserved no response " &
      "bytes for this page")
    return
  let history = decodeSelfTestHistory(raw)
  result["outcome"] = newJString(outcomeName(history.outcome))
  result["slots"] = newJInt(history.slots.len)
  result["established"] = newJInt(history.established)
  result["unused_slots"] = newJInt(history.unusedSlots)
  result["malformed_slots"] = newJInt(history.malformedSlots)
  result["complete"] = newJBool(history.complete)
  result["truncated"] = newJBool(history.truncated)
  result["detail"] = newJString(history.detail)
  # Only established tests are listed as tests: an unused slot is a slot
  # fact, and listing it here would repeat the defect this document corrects.
  var tests = newJArray()
  for test in history.entries:
    var item = newJObject()
    item["index"] = newJInt(test.index)
    item["state"] = newJString(selfTestSlotStateName(test.state))
    item["test"] = newJString(test.testName)
    item["result"] = newJString(test.resultName)
    item["result_class"] = newJString(selfTestResultClassName(test.resultClass))
    item["power_on_hours"] = newJString(test.powerOnHours)
    item["in_progress"] = newJBool(test.inProgress)
    item["lba_first_failure"] = newJString(test.lbaFirstFailure)
    item["sense_key"] = newJInt(test.senseKey)
    item["asc"] = newJInt(test.asc)
    item["ascq"] = newJInt(test.ascq)
    tests.add item
  result["tests"] = tests
  var slots = newJArray()
  for slot in history.slots:
    var item = newJObject()
    item["index"] = newJInt(slot.index)
    item["state"] = newJString(selfTestSlotStateName(slot.state))
    slots.add item
  result["slots_roster"] = slots

proc backgroundScanNode(entry: JsonNode): tuple[node: JsonNode,
                                                   declaredTotal, captured,
                                                   unretrieved: int] =
  ## The corrected reading of the background-scan page, with the acquisition
  ## arithmetic stated beside it.
  ##
  ## The declared total comes from the response header, never from a constant.
  ## The captured count is what the original acquisition actually retrieved,
  ## and the unretrieved count is the difference: a number this document
  ## states so that no reader can mistake the event roster for the whole
  ## device history.
  result.node = newJObject()
  result.node["source_command"] = newJString(commandIdOf(entry))
  result.node["page"] = newJString("0x15/0x00")
  result.declaredTotal = -1
  result.captured = 0
  result.unretrieved = 0
  let raw = rawOf(entry)
  result.captured = raw.len
  if raw.len == 0:
    result.node["outcome"] = newJString(outcomeName(doUnavailable))
    result.node["detail"] = newJString("the original receipt preserved no " &
      "response bytes for this page")
    return
  let page: LogPage = parseLogPage(raw, 0x15, 0x00)
  let scan = decodeBackgroundScan(page)
  result.node["outcome"] = newJString(outcomeName(scan.outcome))
  result.node["status"] = newJString(scan.statusName)
  result.node["declared_payload_bytes"] = newJInt(page.declaredLength)
  if page.declaredLength >= 0:
    result.declaredTotal = page.declaredLength + 4
  result.node["declared_total_bytes"] = newJInt(result.declaredTotal)
  result.node["captured_bytes"] = newJInt(result.captured)
  if result.declaredTotal > result.captured:
    result.unretrieved = result.declaredTotal - result.captured
  result.node["unretrieved_bytes"] = newJInt(result.unretrieved)
  result.node["events"] = newJInt(scan.events.len)
  result.node["events_complete"] = newJBool(scan.eventsComplete)
  result.node["truncated"] = newJBool(scan.truncated)
  result.node["detail"] = newJString(scan.detail)
  var events = newJArray()
  for event in scan.events:
    var item = newJObject()
    item["index"] = newJInt(event.index)
    item["lba"] = newJString(event.lba)
    item["accumulated_power_on_minutes"] =
      newJString(event.accumulatedPowerOnMinutes)
    item["sense_key"] = newJInt(event.senseKey)
    item["asc"] = newJInt(event.asc)
    item["ascq"] = newJInt(event.ascq)
    item["reassign_status"] = newJString(event.reassignStatus)
    item["recovered"] = newJBool(event.recovered)
    item["unresolved"] = newJBool(event.unresolved)
    events.add item
  result.node["event_records"] = events

proc pendingDefectsNode(entry: JsonNode): JsonNode =
  ## The corrected reading of the pending-defects page.
  ##
  ## The historical device rejected the subpage field. That is an
  ## evidence-backed unsupported capability, and the measurement stays
  ## unavailable: the count is the empty string, never `0`.
  result = newJObject()
  result["source_command"] = newJString(commandIdOf(entry))
  result["page"] = newJString("0x15/0x01")
  let raw = rawOf(entry)
  if raw.len == 0:
    let recorded = if entry.isNil or not entry.hasKey("outcome"): ""
                   else: entry["outcome"].getStr
    result["outcome"] = newJString(
      if recorded.len > 0: recorded else: outcomeName(doUnavailable))
    if not entry.isNil and entry.hasKey("support"):
      result["support"] = entry["support"]
    result["count_observed"] = newJBool(false)
    result["count"] = newJString("")
    result["detail"] = newJString("the original response carried no bytes; " &
      "the pending-defect measurement remains unavailable and is never a zero " &
      "count")
    return
  let defects = decodePendingDefects(parseLogPage(raw, 0x15, 0x01))
  result["outcome"] = newJString(outcomeName(defects.outcome))
  result["count_observed"] = newJBool(defects.countObserved)
  result["count"] = newJString(defects.count)
  result["records_complete"] = newJBool(defects.recordsComplete)
  result["agreement"] = newJString(defects.agreement)
  result["detail"] = newJString(defects.detail)

proc informationalExceptionsNode(entry: JsonNode): JsonNode =
  ## The corrected reading of the standard informational-exceptions page.
  result = newJObject()
  result["source_command"] = newJString(commandIdOf(entry))
  result["page"] = newJString("0x2F/0x00")
  result["canonical_name"] = newJString("informational_exceptions")
  result["legacy_name"] = newJString("vendor_page_2f")
  let raw = rawOf(entry)
  if raw.len == 0:
    result["outcome"] = newJString(outcomeName(doUnavailable))
    result["detail"] = newJString("the original receipt preserved no response " &
      "bytes for this page")
    return
  let exceptions = decodeInformationalExceptions(raw)
  result["outcome"] = newJString(outcomeName(exceptions.outcome))
  result["parameter_present"] = newJBool(exceptions.parameterPresent)
  result["asc"] = newJString(informationalExceptionsAscText(exceptions))
  result["ascq"] = newJString(informationalExceptionsAscqText(exceptions))
  result["temperature"] = newJString(exceptions.temperature)
  result["temperature_unit"] = newJString(exceptions.temperatureUnit)
  result["no_exception_reported"] = newJBool(exceptions.noExceptionReported)
  result["reported_exception"] = newJBool(exceptions.reportedException)
  result["detail"] = newJString(exceptions.detail)
  var parameters = newJArray()
  for parameter in exceptions.preservedParameters:
    var item = newJObject()
    item["code"] = newJInt(parameter.code)
    item["control"] = newJInt(parameter.control)
    item["length"] = newJInt(parameter.data.len)
    item["data_hex"] = newJString(hexBytes(parameter.data))
    parameters.add item
  result["parameters"] = parameters

proc recordedTests(receipt: JsonNode): int =
  ## How many self-test rows the original receipt published, so the correction
  ## can be stated as two numbers rather than as prose.
  if receipt.hasKey("self_test_history"): receipt["self_test_history"].len
  else: -1

proc reinterpretReceipt*(receipt: JsonNode,
                         provenance: ReinterpretationProvenance): JsonNode =
  ## The offline reinterpretation of one captured receipt.
  ##
  ## The function is pure: it reads the parsed receipt and returns the
  ## document. The digest, the path and the timestamp are the caller's
  ## statements about its own input, so this function never presents a digest
  ## it computed from the bytes it also read as provenance.
  result = newJObject()
  result["schema_version"] = newJInt(ReinterpretationSchemaVersion)
  result["origin"] = newJString(ReinterpretationOrigin)
  result["offline"] = newJBool(true)
  result["note"] = newJString("Offline reinterpretation of captured bytes " &
    "with the corrected decoders. It issues no command, opens no device and " &
    "reads no surface. It does not replace, rewrite or upgrade the original " &
    "terminal receipt, and it is not a newly executed operation in the " &
    "production job registry.")

  var original = newJObject()
  original["receipt_path"] = newJString(provenance.receiptPath)
  original["receipt_sha256"] = newJString(provenance.receiptDigest)
  if receipt.hasKey("job_id"): original["job_id"] = receipt["job_id"]
  if receipt.hasKey("service_job_id"):
    original["service_job_id"] = receipt["service_job_id"]
  if receipt.hasKey("operation"): original["operation"] = receipt["operation"]
  if receipt.hasKey("observed_at"):
    original["observed_at"] = receipt["observed_at"]
  if receipt.hasKey("schema_version"):
    original["schema_version"] = receipt["schema_version"]
  original["modified"] = newJBool(false)
  result["original"] = original

  var decoder = newJObject()
  decoder["identity"] = newJString(ReinterpretationDecoderIdentity)
  decoder["interpretation_timestamp"] =
    newJString(provenance.interpretationTimestamp)
  decoder["origin"] = newJString(ReinterpretationOrigin)
  result["decoder"] = decoder

  # The execution disposition is a historical fact this document does not
  # change: the execution really did run as the receipt states.
  if receipt.hasKey("execution") and receipt["execution"].hasKey("state"):
    result["execution_disposition"] = receipt["execution"]["state"]
  else:
    result["execution_disposition"] = newJNull()

  var corrected = newJObject()
  corrected["self_test"] = selfTestNode(evidenceFor(receipt, 0x10, 0x00))
  let scan = backgroundScanNode(evidenceFor(receipt, 0x15, 0x00))
  corrected["background_scan"] = scan.node
  corrected["pending_defects"] = pendingDefectsNode(evidenceFor(receipt, 0x15, 0x01))
  corrected["informational_exceptions"] =
    informationalExceptionsNode(evidenceFor(receipt, 0x2f, 0x00))
  result["corrected_observations"] = corrected

  # The correction, stated as the numbers it moves. The historical receipt
  # published one row per allocated slot; the corrected decoder publishes one
  # row per established test and counts the empty slots separately.
  var correction = newJObject()
  correction["self_test_rows_originally_reported"] = newJInt(recordedTests(receipt))
  # The corrected counts are stated only when the corrected reading established
  # them. A receipt that preserved no self-test response bytes carries no
  # counts, and a missing count stays absent rather than becoming a zero.
  if corrected["self_test"].hasKey("established"):
    correction["self_test_established_corrected"] =
      newJInt(corrected["self_test"]["established"].getInt)
    correction["self_test_unused_slots_corrected"] =
      newJInt(corrected["self_test"]["unused_slots"].getInt)
  result["correction"] = correction

  # The background-scan history stays incomplete, and this document says so
  # with the arithmetic that makes it unavoidable.
  # The two kinds of limitation are stated separately, because they answer
  # different questions. An **inherited** limitation is a fact of the
  # historical operation that no offline reading can undo: the acquisition
  # retrieved a prefix, and the device rejected a subpage field. A **decoder**
  # limitation is what this reading itself does not claim: it reads one page at
  # one instant, it establishes no surface coverage, and it does not replace the
  # original receipt. Joining them into one list would let a reader attribute a
  # historical restriction to the current decoder, so they are published as two
  # named lists and `remaining_limitations` keeps the union for readers of the
  # predecessor document.
  var inherited = newJArray()
  if receipt.hasKey("limitations"):
    for limitation in receipt["limitations"]:
      inherited.add limitation
  inherited.add newJString("the background-scan event history remains " &
    "incomplete: the original acquisition captured " & $scan.captured &
    " of " & $scan.declaredTotal & " declared bytes, so " &
    $scan.unretrieved & " bytes were never retrieved and no offline reading " &
    "can supply them; the preserved events are a partial history, not the " &
    "whole device history and not a pending-defect count")
  inherited.add newJString("the pending-defect measurement remains " &
    "unavailable and unsupported: the device rejected the subpage field, and " &
    "an unavailable count is never zero")
  var decoderLimits = newJArray()
  decoderLimits.add newJString("the informational-exceptions reading is an " &
    "observation of that page at that instant; a 0x00/0x00 pair means no " &
    "informational exception was reported then, and it is not a media-health " &
    "pass")
  decoderLimits.add newJString("this reinterpretation establishes no surface " &
    "coverage, no storage admission and no media verdict")
  decoderLimits.add newJString("the original terminal receipt is unmodified; " &
    "this document is a separate offline reading of its captured bytes")
  result["inherited_limitations"] = inherited
  result["decoder_limitations"] = decoderLimits
  var limitations = newJArray()
  for limitation in inherited:
    limitations.add limitation
  for limitation in decoderLimits:
    limitations.add limitation
  result["remaining_limitations"] = limitations
