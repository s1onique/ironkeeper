## The bounded, exact projection of a diagnostic report for presentation.
##
## The dashboard shows a diagnostic report through this module rather than by
## interpreting raw command bytes. Three properties are load-bearing:
##
##   * acquisition completeness is expressed as captured bytes over declared
##     bytes and is never presented as surface coverage, because the two
##     quantities have different denominators and different meanings;
##   * a logical block address is carried as its exact decimal **string**, never
##     as a floating point number, so identity and placement stay exact;
##   * accumulated operating time is preserved in its source unit (minutes) and
##     any hours value is an explicit division whose remainder is kept.
##
## The module performs no I/O: it reads a report document the receipt endpoint
## already returns.

import std/[json, strutils]

const
  BackgroundScanPageSize* = 50
    ## The bounded number of events one page of the roster renders, so a large
    ## roster never produces an unbounded number of DOM rows at once.

  PageIndexMaxDigits* = 18
    ## The widest decimal page index the service accepts.
    ##
    ## A roster would need 10^18 pages to make a wider index meaningful, so the
    ## width is a refusal bound rather than a capacity statement: a longer
    ## lexeme is reported as exceeding the supported width instead of being
    ## parsed into a wrapped value.

proc parsePageIndex*(text: string):
    tuple[ok: bool, reason: string, value: int] =
  ## Parse one requested page index into the accepted domain.
  ##
  ## The accepted domain is canonical *unsigned decimal*: at least one digit,
  ## no sign, no leading zero unless the value is exactly `"0"`, and no wider
  ## than `PageIndexMaxDigits`. Everything else is refused rather than
  ## normalised, because a page identity is a coordinate the response is
  ## checked against: turning `"+2"`, `"01"`, `"-1"` or `" 2"` into a page the
  ## caller did not name would publish an index the request never asked for.
  if text.len == 0:
    return (ok: false, reason: "the page index is empty", value: 0)
  for ch in text:
    if ch notin {'0' .. '9'}:
      return (ok: false,
              reason: "the page index is not a canonical unsigned decimal integer",
              value: 0)
  if text.len > 1 and text[0] == '0':
    return (ok: false,
            reason: "the page index carries a leading zero, which is not a " &
                    "canonical decimal integer",
            value: 0)
  if text.len > PageIndexMaxDigits:
    return (ok: false,
            reason: "the page index exceeds the supported width of " &
                    $PageIndexMaxDigits & " digits",
            value: 0)
  var value = 0
  for ch in text:
    value = value * 10 + (ord(ch) - ord('0'))
  (ok: true, reason: "", value: value)

type
  ScanEvidenceState* = enum
    ## The state of the background-scan evidence a report carries.
    ##
    ## The five states answer different questions and are never collapsed:
    ##
    ##   * `sesAbsent` - the report carries no background-scan member at all,
    ##     so no roster was acquired;
    ##   * `sesEmpty` - the page was acquired completely and held no event,
    ##     which is an established *empty* roster and not an absent one;
    ##   * `sesPartial` - the page was acquired only in part, so the roster is
    ##     a prefix of the events the device holds;
    ##   * `sesMalformed` - the page was acquired but did not decode, so it
    ##     establishes no roster;
    ##   * `sesComplete` - the page was acquired completely and its roster was
    ##     decoded in full.
    sesAbsent = "absent"
    sesEmpty = "empty"
    sesPartial = "partial"
    sesMalformed = "malformed"
    sesComplete = "complete"

const
  ScanObservationOutcome* = "observed"
    ## The incumbent decoding outcome of a page that was decoded.
  ScanTruncatedOutcome* = "truncated"
    ## The incumbent decoding outcome of a page acquired only in part.
  ScanMalformedOutcome* = "malformed"
    ## The incumbent decoding outcome of a page that did not decode.

proc integerText(node: JsonNode): string =
  ## The exact decimal text of an integer member, or the empty string when the
  ## member is absent or not an integer. A missing value stays missing.
  if node.isNil:
    return ""
  case node.kind
  of JInt:
    $node.getInt
  of JString:
    let text = node.getStr
    if text.len > 0 and text.allCharsInSet({'0' .. '9'}):
      text
    else:
      ""
  else:
    ""

proc accumulatedHours*(minutesText: string):
    tuple[hours: string, remainderMinutes: string, ok: bool] =
  ## Derive hours from accumulated power-on **minutes**, keeping the remainder.
  ## The conversion is explicit and never turns minutes into calendar dates: an
  ## accumulated operating time has no anchor to a wall clock.
  if minutesText.len == 0 or not minutesText.allCharsInSet({'0' .. '9'}):
    return ("", "", false)
  var total = 0'u64
  for ch in minutesText:
    let digit = uint64(ord(ch) - ord('0'))
    if total > (high(uint64) - digit) div 10'u64:
      return ("", "", false)
    total = total * 10'u64 + digit
  ($(total div 60'u64), $(total mod 60'u64), true)

proc objectMember(node: JsonNode, key: string): JsonNode =
  ## The object member of one document, or an empty object.
  if node.kind == JObject and node.hasKey(key) and
     node[key].kind == JObject:
    node[key]
  else:
    newJObject()

proc exactMember(node: JsonNode, key: string): string =
  ## The exact decimal text of one member, or the empty string.
  if node.kind == JObject and node.hasKey(key): integerText(node[key]) else: ""

proc signedMember(node: JsonNode, key: string): string =
  ## The exact text of one member whose value may carry a sign, or the empty
  ## string.
  ##
  ## A temperature is the one quantity the contract permits to be signed: the
  ## standard's informational-exceptions page can state a reading below zero,
  ## so a reading is read as its **exact text** and validated by
  ## `signedDecimal`, which accepts an optional sign. Reading it through the
  ## non-negative reader would silently drop a sub-zero observation and report a
  ## range over the remaining ones - a range narrower than what was measured.
  ## Counters and addresses keep the non-negative reader, because a negative
  ## count is not a count.
  if node.kind == JObject and node.hasKey(key):
    case node[key].kind
    of JInt: $node[key].getInt
    of JString: node[key].getStr
    else: ""
  else:
    ""

func textMember(node: JsonNode, key: string): string =
  ## The string member of one object, or the empty string.
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JString:
    node[key].getStr
  else:
    ""

proc counterComparisons(receipt: JsonNode, measures: JsonNode) =
  ## The counters a qualification receipt states in its one bounded comparison
  ## array, projected by their stable names.
  ##
  ## Only the counters a card renders are read, and each keeps its exact
  ## decimal text beside the status it actually had. A counter whose status is
  ## not `observed` is published as unobserved - never as a zero - so an
  ## unread gauge cannot be mistaken for a clean disk.
  if not receipt.hasKey("comparisons") or
     receipt["comparisons"].kind != JArray:
    return
  for entry in receipt["comparisons"]:
    case textMember(entry, "name")
    of "scsi.grown_defect_count":
      measures["grown_defects"] = newJString(textMember(entry, "final_value"))
      measures["grown_defects_status"] =
        newJString(textMember(entry, "final_status"))
      measures["grown_defects_relation"] = newJString(textMember(entry, "relation"))
    of "scsi.non_medium_errors":
      measures["non_medium_errors"] = newJString(textMember(entry, "final_value"))
      measures["non_medium_errors_baseline"] =
        newJString(textMember(entry, "baseline_value"))
      measures["non_medium_errors_status"] =
        newJString(textMember(entry, "final_status"))
    of "scsi.pending_defect_count":
      measures["pending_defect_capability"] =
        newJString(textMember(entry, "final_status"))
      measures["pending_defect_capability_note"] =
        newJString(textMember(entry, "note"))
    else:
      discard

func decimalCompare(left, right: string): int =
  ## Compare two non-negative decimal integers of unbounded length.
  ##
  ## The comparison never converts to a machine integer, so a 64-bit LBA keeps
  ## its identity: a longer decimal is larger, and two decimals of equal length
  ## compare as their text does.
  if left.len != right.len:
    (if left.len < right.len: -1 else: 1)
  elif left == right: 0
  elif left < right: -1
  else: 1

type
  SignedDecimal = object
    ## One validated, signed decimal integer of unbounded length.
    ##
    ## The temperature a receipt records is compared **numerically**, never as
    ## text and never through a machine integer: a longer decimal is not
    ## necessarily a larger one (`100` is three characters and larger than
    ## `29`, but `10` is two characters and smaller than `9`), so comparing
    ## lengths would silently pick the wrong extremum across a digit boundary.
    negative: bool
    digits: string
      ## The magnitude without a sign and without leading zeros, or `"0"`.

proc signedDecimal(text: string): tuple[value: SignedDecimal, ok: bool] =
  ## Validate one exact decimal integer, with an optional sign.
  ##
  ## A value that is not an exact decimal - a placeholder, a unit suffix, a
  ## fraction, an empty string - is not a measurement and is refused. Zero and
  ## negative values are accepted where the underlying contract permits them.
  result.ok = false
  if text.len == 0:
    return
  var index = 0
  var negative = false
  if text[0] in {'-', '+'}:
    negative = text[0] == '-'
    index = 1
  if index >= text.len:
    return
  for position in index ..< text.len:
    if text[position] notin {'0' .. '9'}:
      return
  var digits = text[index .. ^1]
  var trimmed = 0
  while trimmed + 1 < digits.len and digits[trimmed] == '0':
    inc trimmed
  digits = digits[trimmed .. ^1]
  # `-0` is zero: the sign of an exact zero states nothing.
  if digits == "0":
    negative = false
  result.value = SignedDecimal(negative: negative, digits: digits)
  result.ok = true

func compareDecimal(left, right: SignedDecimal): int =
  ## Compare two validated signed decimals numerically.
  if left.negative != right.negative:
    return (if left.negative: -1 else: 1)
  let magnitude = decimalCompare(left.digits, right.digits)
  if left.negative:
    -magnitude
  else:
    magnitude

proc thermalRange(thermal: JsonNode): tuple[minC, maxC, count: string] =
  ## The observed temperature range of a scan, from the receipt's own
  ## observations. A range states what was measured; it is never an average and
  ## never a claim about a limit.
  ##
  ## Only an observation the incumbent contract establishes as **measured** is
  ## counted: an observation whose status is `unavailable`, `invalid`,
  ## `unsupported`, `conflicting` or `derived` carries no physical temperature,
  ## so a placeholder or a plausible-looking number beside such a status is
  ## never promoted into the range. A receipt whose observations carry no
  ## status at all states no measured observation and is counted as none.
  var lowest = ""
  var highest = ""
  var lowestValue = SignedDecimal(negative: false, digits: "0")
  var highestValue = SignedDecimal(negative: false, digits: "0")
  var observed = 0
  if thermal.kind == JObject and thermal.hasKey("observations") and
     thermal["observations"].kind == JArray:
    for entry in thermal["observations"]:
      if entry.kind != JObject or not entry.hasKey("status") or
         entry["status"].kind != JString or entry["status"].getStr != "observed":
        continue
      let parsed = signedDecimal(signedMember(entry, "value_celsius"))
      if not parsed.ok:
        continue
      inc observed
      if observed == 1:
        lowestValue = parsed.value
        highestValue = parsed.value
        lowest = signedMember(entry, "value_celsius")
        highest = lowest
        continue
      if compareDecimal(parsed.value, lowestValue) < 0:
        lowestValue = parsed.value
        lowest = signedMember(entry, "value_celsius")
      if compareDecimal(parsed.value, highestValue) > 0:
        highestValue = parsed.value
        highest = signedMember(entry, "value_celsius")
  (lowest, highest, $(observed))

proc backgroundScanSummary*(report: JsonNode): JsonNode
  ## Forward declaration: the measurement projection below reports the
  ## background-scan summary of the same receipt, and the summary is defined
  ## after it because it is the larger projection.

proc evidenceMeasurements*(receipt: JsonNode, kind: int): JsonNode =
  ## The bounded measurements one established receipt publishes, in the shape a
  ## card renders.
  ##
  ## Every value is taken verbatim from the receipt - the exact decimal strings
  ## are preserved and a value the receipt did not state is omitted rather than
  ## rendered as a zero. The projection states what was measured; it draws no
  ## conclusion about the medium.
  var measures = newJObject()
  if receipt.isNil or receipt.kind != JObject:
    return measures
  if kind == 1:
    let coverage = objectMember(receipt, "coverage")
    let bytesRead = exactMember(coverage, "bytes_read")
    let capacity = exactMember(coverage, "capacity_bytes")
    if bytesRead.len > 0:
      measures["bytes_read"] = newJString(bytesRead)
    if capacity.len > 0:
      measures["capacity_bytes"] = newJString(capacity)
    if coverage.kind == JObject and coverage.hasKey("complete"):
      measures["coverage_complete"] = coverage["complete"]
    let basisPoints = exactMember(coverage, "coverage_basis_points")
    if basisPoints.len > 0:
      measures["coverage_basis_points"] = newJString(basisPoints)
    let transfers = exactMember(coverage, "transfers")
    if transfers.len > 0:
      measures["transfers"] = newJString(transfers)
  # ---- timing --------------------------------------------------------------
  let timing = objectMember(receipt, "timing")
  for key in ["duration_ms", "scan_duration_ms", "bytes_per_second"]:
    let value = exactMember(timing, key)
    if value.len > 0:
      measures[key] = newJString(value)
  # ---- thermal -------------------------------------------------------------
  let thermal = objectMember(receipt, "thermal")
  let limit = exactMember(thermal, "approved_limit_celsius")
  if limit.len > 0:
    measures["thermal_approved_limit_celsius"] = newJString(limit)
  let range = thermalRange(thermal)
  if range.count != "0":
    measures["thermal_observations"] = newJString(range.count)
    if range.minC.len > 0:
      measures["thermal_min_celsius"] = newJString(range.minC)
    if range.maxC.len > 0:
      measures["thermal_max_celsius"] = newJString(range.maxC)
  if thermal.kind == JObject and thermal.hasKey("failure"):
    measures["thermal"] = thermal["failure"]
  # ---- defects and non-medium errors ---------------------------------------
  let pending = objectMember(receipt, "pending_defects")
  if pending.len > 0:
    measures["pending_defect_outcome"] = newJString(
      if pending.hasKey("outcome") and pending["outcome"].kind == JString:
        pending["outcome"].getStr else: "")
    let observed = pending.hasKey("count_observed") and
      pending["count_observed"].kind == JBool and pending["count_observed"].getBool
    measures["pending_defect_count_observed"] = newJBool(observed)
    if observed:
      measures["pending_defect_count"] = newJString(exactMember(pending, "count"))
    measures["pending_defect_detail"] = newJString(
      if pending.hasKey("detail") and pending["detail"].kind == JString:
        pending["detail"].getStr else: "")
  if receipt.hasKey("non_medium_errors") and
     receipt["non_medium_errors"].kind == JArray:
    measures["non_medium_error_count"] = newJInt(receipt["non_medium_errors"].len)
  if receipt.hasKey("command_evidence") and
     receipt["command_evidence"].kind == JArray:
    measures["command_evidence_rows"] = newJInt(receipt["command_evidence"].len)
  # ---- the counters the receipt itself compared ----------------------------
  counterComparisons(receipt, measures)
  # ---- the background scan, in its own bounded shape -----------------------
  if receipt.hasKey("background_scan"):
    measures["background_scan"] = backgroundScanSummary(receipt)
  measures

proc backgroundScanSummary*(report: JsonNode): JsonNode =
  ## The bounded summary of the background-scan evidence of a report.
  var summary = newJObject()
  if report.isNil or report.kind != JObject or
     not report.hasKey("background_scan") or
     report["background_scan"].kind != JObject:
    summary["available"] = newJBool(false)
    summary["evidence_state"] = newJString($sesAbsent)
    summary["evidence_reason"] = newJString(
      "the report carries no background-scan member, so no page was acquired " &
      "and no roster of any state exists")
    # An absent page establishes nothing about completeness: the value is
    # absent, never `false`, so a reader cannot mistake it for a partial one.
    summary["acquisition_complete"] = newJNull()
    summary["event_count"] = newJInt(0)
    summary["reason"] = newJString(
      "the report carries no background-scan evidence")
    return summary
  let scan = report["background_scan"]
  summary["available"] = newJBool(true)
  summary["outcome"] = newJString(
    if scan.hasKey("outcome") and scan["outcome"].kind == JString:
      scan["outcome"].getStr else: "")
  summary["status"] = newJString(
    if scan.hasKey("status") and scan["status"].kind == JString:
      scan["status"].getStr else: "")
  summary["events_complete"] = newJBool(
    scan.hasKey("events_complete") and scan["events_complete"].kind == JBool and
    scan["events_complete"].getBool)
  # Acquisition completeness is captured bytes over declared bytes. It states
  # how much of the response was retrieved, not how much of the medium has been
  # read, and the summary says so explicitly.
  let captured = integerText(
    if scan.hasKey("captured_bytes"): scan["captured_bytes"] else: newJNull())
  let declared = integerText(
    if scan.hasKey("declared_bytes"): scan["declared_bytes"] else: newJNull())
  let unretrieved = integerText(
    if scan.hasKey("unretrieved_bytes"): scan["unretrieved_bytes"] else: newJNull())
  summary["acquisition_scope"] = newJString(
    "captured_bytes / declared_bytes describe how much of the background-scan " &
    "results page was retrieved; they are not surface coverage and never state " &
    "how much of the medium has been read")
  if captured.len > 0:
    summary["captured_bytes"] = newJString(captured)
  if declared.len > 0:
    summary["declared_bytes"] = newJString(declared)
  if unretrieved.len > 0:
    summary["unretrieved_bytes"] = newJString(unretrieved)
  let eventsNode =
    if scan.hasKey("events") and scan["events"].kind == JArray: scan["events"]
    else: newJArray()
  let eventCount = eventsNode.len
  # ---- the acquisition evidence state --------------------------------------
  #
  # The state is derived from the **incumbent acquisition and decoding
  # outcomes**, not from a byte-count comparison: a page can be acquired in
  # full and fail to decode, and a page can carry a plausible byte count while
  # its roster is a prefix. Byte equality is therefore an observation, never a
  # verdict, and the five states stay distinct.
  let outcome = if scan.hasKey("outcome") and scan["outcome"].kind == JString:
                  scan["outcome"].getStr else: ""
  let incumbentComplete = scan.hasKey("events_complete") and
    scan["events_complete"].kind == JBool and scan["events_complete"].getBool
  var evidenceState = sesAbsent
  var evidenceReason = ""
  if outcome == ScanMalformedOutcome:
    evidenceState = sesMalformed
    evidenceReason = "the background-scan page was acquired but did not decode, " &
      "so it establishes no event roster; any byte counts beside it are an " &
      "acquisition fact, not a decoded one"
  elif outcome.len == 0:
    evidenceState = sesAbsent
    evidenceReason = "the background-scan member states no acquisition outcome, " &
      "so the state of the page is not established"
  elif incumbentComplete and eventCount > 0:
    evidenceState = sesComplete
    evidenceReason = "the incumbent decoding outcome establishes a complete " &
      "roster of " & $eventCount & " event(s)"
  elif incumbentComplete:
    evidenceState = sesEmpty
    evidenceReason = "the page was acquired completely and its decoded roster is " &
      "empty, which is an established empty roster and not an absent one"
  else:
    evidenceState = sesPartial
    evidenceReason = "the incumbent decoding outcome states the roster is not " &
      "complete, so the " & $eventCount & " event(s) present are a prefix of " &
      "the events the device holds"
  summary["evidence_state"] = newJString($evidenceState)
  summary["evidence_reason"] = newJString(evidenceReason)
  # `acquisition_complete` states what the incumbent outcome establishes, and
  # is absent - never guessed from bytes - when the outcome establishes nothing.
  if evidenceState in {sesComplete, sesEmpty}:
    summary["acquisition_complete"] = newJBool(true)
  elif evidenceState in {sesPartial, sesMalformed}:
    summary["acquisition_complete"] = newJBool(false)
  else:
    summary["acquisition_complete"] = newJNull()
  summary["event_count"] = newJInt(eventCount)
  summary["page_size"] = newJInt(BackgroundScanPageSize)
  summary["page_count"] =
    newJInt((eventCount + BackgroundScanPageSize - 1) div BackgroundScanPageSize)
  let minutesText = integerText(
    if scan.hasKey("accumulated_power_on_minutes"):
      scan["accumulated_power_on_minutes"] else: newJNull())
  if minutesText.len > 0:
    summary["accumulated_power_on_minutes"] = newJString(minutesText)
    let hours = accumulatedHours(minutesText)
    if hours.ok:
      summary["accumulated_power_on_hours"] = newJString(hours.hours)
      summary["accumulated_power_on_remainder_minutes"] =
        newJString(hours.remainderMinutes)
  summary

proc backgroundScanPage*(report: JsonNode, page: int): JsonNode =
  ## One bounded page of the event roster, with the exact string LBA preserved.
  var doc = newJObject()
  doc["page"] = newJInt(page)
  doc["page_size"] = newJInt(BackgroundScanPageSize)
  doc["returned"] = newJInt(0)
  doc["page_count"] = newJInt(0)
  doc["event_count"] = newJInt(0)
  # ---- acquisition completeness is not the length of the roster -------------
  #
  # An empty array states that no event was observed in the retained evidence. It
  # does not state that the acquisition was complete, and a complete acquisition
  # of an empty roster is a third, different fact. The completeness is therefore
  # read from the receipt's own acquisition summary and from nothing else, so no
  # consumer can infer the completeness of the history from the array length.
  var completeness = "unknown"
  if report.kind == JObject:
    let acquisition = backgroundScanSummary(report)
    if acquisition.kind == JObject and acquisition.hasKey("acquisition_complete") and
       acquisition["acquisition_complete"].kind == JBool:
      completeness = if acquisition["acquisition_complete"].getBool:
        "complete" else: "partial"
  doc["acquisition_completeness"] = newJString(completeness)
  # `page_valid` is the route's decision, stated by the authority that knows the
  # roster: a page the roster cannot represent is not published as an empty
  # success. It defaults to false and is raised only where the page is real.
  doc["page_valid"] = newJBool(false)
  if report.isNil or report.kind != JObject or
     not report.hasKey("background_scan") or
     report["background_scan"].kind != JObject or
     not report["background_scan"].hasKey("events") or
     report["background_scan"]["events"].kind != JArray:
    doc["events"] = newJArray()
    doc["roster_state"] = newJString("absent")
    # No roster was established, so the acquisition is unknown. An absent roster
    # is never described as a complete history of nothing.
    doc["acquisition_completeness"] = newJString("unknown")
    doc["reason"] = newJString(
      "the report carries no background-scan event roster")
    return doc
  let roster = report["background_scan"]["events"]
  let eventCount = roster.len
  let pageCount = (eventCount + BackgroundScanPageSize - 1) div BackgroundScanPageSize
  doc["event_count"] = newJInt(eventCount)
  doc["page_count"] = newJInt(pageCount)
  var events = newJArray()
  # An established **empty** roster is not an absent one: the page was acquired
  # and held no event. Page 0 of it is a real page that returns no row, so it is
  # published as exactly that instead of as an out-of-range refusal.
  if eventCount == 0:
    doc["roster_state"] = newJString("empty")
    doc["events"] = events
    doc["returned"] = newJInt(0)
    if page != 0:
      doc["page_valid"] = newJBool(false)
      doc["reason"] = newJString("the requested page is outside the bounded roster")
    else:
      # The canonical empty representation, and nothing more is claimed from it:
      # an empty roster does not state that the acquisition was complete.
      doc["page_valid"] = newJBool(true)
      doc["reason"] = newJString(
        "the roster held no event, and page 0 is its canonical empty " &
        "representation")
    return doc
  doc["roster_state"] = newJString("present")
  if page < 0 or page >= pageCount:
    doc["events"] = events
    doc["page_valid"] = newJBool(false)
    doc["reason"] = newJString("the requested page is outside the bounded roster")
    return doc
  doc["page_valid"] = newJBool(true)
  let first = page * BackgroundScanPageSize
  let last = min(first + BackgroundScanPageSize, eventCount)
  for index in first ..< last:
    let event = roster[index]
    var item = newJObject()
    if event.kind == JObject:
      if event.hasKey("index") and event["index"].kind == JInt:
        item["index"] = newJInt(event["index"].getInt)
      # The LBA is carried as its exact decimal text. It is never parsed into a
      # floating point number, so a 64-bit address keeps its identity.
      if event.hasKey("lba") and event["lba"].kind == JString:
        item["lba"] = newJString(event["lba"].getStr)
      let minutes = integerText(
        if event.hasKey("accumulated_power_on_minutes"):
          event["accumulated_power_on_minutes"] else: newJNull())
      if minutes.len > 0:
        item["accumulated_power_on_minutes"] = newJString(minutes)
        let hours = accumulatedHours(minutes)
        if hours.ok:
          item["accumulated_power_on_hours"] = newJString(hours.hours)
          item["accumulated_power_on_remainder_minutes"] =
            newJString(hours.remainderMinutes)
      for key in ["sense_key", "asc", "ascq"]:
        if event.hasKey(key) and event[key].kind == JInt:
          item[key] = newJInt(event[key].getInt)
      for key in ["reassign_status", "recovered", "unresolved"]:
        if event.hasKey(key):
          item[key] = event[key]
    events.add item
  doc["events"] = events
  doc["returned"] = newJInt(events.len)
  doc

# ---- distributions ---------------------------------------------------------

const
  DistributionBuckets* = 12
    ## The **nominal** number of buckets a distribution publishes.
    ##
    ## It is a maximum, not a quota. A domain narrower than this count is
    ## partitioned into fewer intervals rather than padded with empty ones: two
    ## intervals of the form `[10,10]` do not partition anything, they count the
    ## same address twice while a different address falls outside the buckets
    ## altogether.
  PartitionConvention* =
    "inclusive fixed-width integer intervals over the observed domain; the " &
    "nominal bucket count is capped by the domain width so every interval holds " &
    "at least one integer, the boundary offsets are floor(i*span/count) for " &
    "i in 0..count-1, interval i is [boundary[i], boundary[i+1]-1] and the " &
    "final interval ends at the domain maximum, so the intervals are non-empty, " &
    "disjoint, strictly increasing and cover the domain exactly once"


proc sortedDecimals(values: seq[string]): seq[string] =
  ## The values in ascending numeric order.
  result = values
  for index in 1 ..< result.len:
    let value = result[index]
    var position = index - 1
    while position >= 0 and decimalCompare(result[position], value) > 0:
      result[position + 1] = result[position]
      dec position
    result[position + 1] = value

proc parseLba(text: string): tuple[ok: bool, value: uint64] =
  ## The exact integer value of a decimal address, or `ok = false`.
  ##
  ## Addresses are compared and bucketed as **integers**, never as floats and
  ## never as strings: a string comparison orders `10` before `9`, and a float
  ## silently loses the low bits of an address above 2^53. Overflow refuses
  ## rather than wrapping, so a malformed address is counted as unparsed rather
  ## than folded into a bucket it does not belong to.
  if text.len == 0:
    return (ok: false, value: 0'u64)
  var value = 0'u64
  for ch in text:
    if ch notin {'0' .. '9'}:
      return (ok: false, value: 0'u64)
    let digit = uint64(ord(ch) - ord('0'))
    if value > (high(uint64) - digit) div 10'u64:
      return (ok: false, value: 0'u64)
    value = value * 10'u64 + digit
  (ok: true, value: value)

func scaledBoundary(span, buckets, index: uint64): uint64 =
  ## `floor(index * span / buckets)` without overflow.
  ##
  ## The quotient and the remainder are scaled separately, so neither product
  ## can leave the 64-bit range: `index <= buckets`, so `(span div buckets) *
  ## index <= span`, and `(span mod buckets) * index < buckets * buckets`.
  (span div buckets) * index +
    ((span mod buckets) * index) div buckets

proc minutesOf(text: string): tuple[ok: bool, value: uint64] =
  ## The minute count of one decimal text, or `ok = false`.
  ##
  ## A count that would leave the 64-bit range is **refused**, never wrapped: a
  ## wrapped count would place an event inside an interval it never occupied,
  ## which is a fabricated placement rather than a missing one.
  result = (ok: false, value: 0'u64)
  if text.len == 0:
    return
  var value = 0'u64
  for character in text:
    if character notin {'0' .. '9'}:
      return
    let digit = uint64(ord(character) - ord('0'))
    if value > (high(uint64) - digit) div 10'u64:
      return
    value = value * 10'u64 + digit
  result = (ok: true, value: value)

type
  DistributionInterval = object
    ## One published interval of a distribution: an inclusive integer range of
    ## the domain, never empty.
    first, last: uint64

proc intervalPartition(lowest, highest: uint64): seq[DistributionInterval] =
  ## The partition of the inclusive domain `[lowest, highest]`.
  ##
  ## The count is the nominal bucket count capped by the domain width, so a
  ## narrow domain publishes fewer intervals instead of several empty ones.
  ## Boundaries are computed through `scaledBoundary`, so neither `i * span` nor
  ## `lowest + offset` can leave the 64-bit range, and the final interval ends at
  ## `highest` exactly. Every interval is therefore non-empty, the sequence is
  ## strictly increasing and disjoint, and the union is the domain.
  result = @[]
  let span = highest - lowest
  let count = min(uint64(DistributionBuckets), max(span, 1'u64))
  for index in 0'u64 ..< count:
    let firstOffset = scaledBoundary(span, count, index)
    var lastOffset = span
    if index + 1'u64 < count:
      lastOffset = scaledBoundary(span, count, index + 1'u64) - 1'u64
    result.add DistributionInterval(first: lowest + firstOffset,
                                    last: lowest + lastOffset)


proc eventDistributions*(report: JsonNode): JsonNode =
  ## The LBA and operating-time distributions of the one event roster.
  ##
  ## Both histograms are computed from the same decoded roster the event table
  ## pages through, so a chart and its table cannot disagree. A report whose
  ## roster did not decode publishes no distribution at all: an empty chart
  ## would be a fabricated measurement presented as an observation.
  ##
  ## The LBA buckets partition the **observed address range** into fixed-width
  ## address intervals, never into equal-population groups, and the projection
  ## says so. They are a shape of the observed roster, not a medium-relative
  ## range, and no address is ever turned into a float.
  var doc = newJObject()
  if report.isNil or report.kind != JObject or
     not report.hasKey("background_scan") or
     report["background_scan"].kind != JObject or
     not report["background_scan"].hasKey("events") or
     report["background_scan"]["events"].kind != JArray:
    doc["available"] = newJBool(false)
    doc["reason"] = newJString(
      "the report carries no decoded event roster, so no distribution is " &
      "published; an empty chart would be a fabricated measurement")
    return doc
  let roster = report["background_scan"]["events"]
  doc["available"] = newJBool(true)
  doc["roster_size"] = newJInt(roster.len)
  # The **actual** number of intervals published: the nominal count capped by
  # the domain width. A reader must never assume twelve.
  doc["bucket_count"] = newJInt(0)
  doc["partition_convention"] = newJString(PartitionConvention)
  doc["source"] = newJString(
    "the same decoded roster the event table pages through")
  var addresses: seq[uint64] = @[]
  var unparsedAddresses = 0
  var minutes: seq[uint64] = @[]
  var unparsedMinutes = 0
  for event in roster:
    if event.kind != JObject:
      continue
    if event.hasKey("lba") and event["lba"].kind == JString:
      let parsed = parseLba(event["lba"].getStr)
      if parsed.ok:
        addresses.add parsed.value
      else:
        inc unparsedAddresses
    if event.hasKey("accumulated_power_on_minutes"):
      let parsed = minutesOf(integerText(event["accumulated_power_on_minutes"]))
      if parsed.ok:
        minutes.add parsed.value
      else:
        inc unparsedMinutes
  # ---- the spatial LBA distribution ----------------------------------------
  #
  # The buckets are fixed-width **address intervals**, not equal-population
  # quantiles: quantiles make every bar roughly as tall as every other by
  # construction and so cannot show where addresses concentrate. The intervals
  # partition the **observed** address range, because this report establishes no
  # historically applicable medium geometry; the projection says so rather than
  # implying a fraction of the disk surface. The partition itself is the one
  # `PartitionConvention` states, so an independent reader can recompute it.
  var lbaBuckets = newJArray()
  if addresses.len > 0:
    var lowest = addresses[0]
    var highest = addresses[0]
    for value in addresses:
      if value < lowest: lowest = value
      if value > highest: highest = value
    let partition = intervalPartition(lowest, highest)
    doc["bucket_count"] = newJInt(partition.len)
    doc["lba_partition_mode"] = newJString("observed_range")
    doc["lba_bucket_basis"] = newJString(
      "inclusive fixed-width address intervals partitioning the observed " &
      "address range " & $lowest & " .. " & $highest & " into " &
      $partition.len & " non-empty intervals: every observed address belongs to " &
      "exactly one of them, no interval is duplicated or overlapping, and the " &
      "intervals describe where the observed events fall within this roster, " &
      "not a fraction of the medium")
    doc["lba_range_from"] = newJString($lowest)
    doc["lba_range_to"] = newJString($highest)

    # One interval per element of the partition, in ascending order. Each
    # observation is assigned to exactly one interval, and the sum of the counts
    # is the number of observed addresses by construction: an interval is never
    # emitted twice and no address can satisfy two intervals because `first` is
    # strictly greater than the previous `last`.
    for interval in partition:
      var count = 0
      for value in addresses:
        if value >= interval.first and value <= interval.last:
          inc count
      var bucket = newJObject()
      bucket["from_lba"] = newJString($interval.first)
      bucket["to_lba"] = newJString($interval.last)
      bucket["count"] = newJInt(count)
      lbaBuckets.add bucket
  else:
    doc["lba_bucket_basis"] = newJString(
      "the roster carried no observable address, so no address distribution " &
      "is published")
  doc["lba_buckets"] = lbaBuckets
  doc["lba_observations"] = newJInt(addresses.len)
  doc["lba_unparsed"] = newJInt(unparsedAddresses)
  # ---- the accumulated operating-time distribution -------------------------
  #
  # The same partition convention applies to accumulated power-on minutes: the
  # intervals are non-empty, disjoint and cover the observed minute range, and
  # the source unit stays minutes. An hour value is a published derivation of an
  # interval start, never a replacement for the minute boundaries.
  var hourBuckets = newJArray()
  doc["operating_time_bucket_count"] = newJInt(0)
  if minutes.len > 0:
    var lowest = minutes[0]
    var highest = minutes[0]
    for value in minutes:
      if value < lowest: lowest = value
      if value > highest: highest = value
    let partition = intervalPartition(lowest, highest)
    doc["operating_time_bucket_count"] = newJInt(partition.len)
    doc["operating_time_partition_mode"] = newJString("observed_range")
    doc["operating_time_bucket_basis"] = newJString(
      "inclusive fixed-width minute intervals partitioning the observed " &
      "accumulated power-on range " & $lowest & " .. " & $highest & " minutes " &
      "into " & $partition.len & " non-empty intervals; hours are a published " &
      "derivation of an interval start and never a calendar instant")
    for interval in partition:
      var bucket = newJObject()
      bucket["from_minutes"] = newJString($interval.first)
      bucket["to_minutes"] = newJString($interval.last)
      # Both the derived hours **and** the remainder minutes are published, so
      # two adjacent interval starts that fall inside the same whole hour stay
      # distinguishable; a label rounded to the hour alone would print the same
      # text for two different ranges.
      let fromHours = accumulatedHours($interval.first)
      if fromHours.ok:
        bucket["from_hours"] = newJString(fromHours.hours)
        bucket["from_remainder_minutes"] =
          newJString(fromHours.remainderMinutes)
      var count = 0
      for value in minutes:
        if value >= interval.first and value <= interval.last:
          inc count
      bucket["count"] = newJInt(count)
      hourBuckets.add bucket
  else:
    doc["operating_time_bucket_basis"] = newJString(
      "the roster carried no readable accumulated power-on minute, so no " &
      "operating-time distribution is published")
  doc["operating_time_buckets"] = hourBuckets
  doc["operating_time_observations"] = newJInt(minutes.len)
  doc["operating_time_unparsed"] = newJInt(unparsedMinutes)
  doc

# ---- the served diagnostic detail ------------------------------------------

const
  DiagnosticMembers* = ["schema_version", "subject", "observed_at", "plan",
    "capabilities", "observations", "pending_defects", "self_test_history",
    "error_counters", "non_medium_errors", "temperature", "lifetime",
    "port_inventory", "limitations", "evidence_bytes", "evidence_complete",
    "assessment", "informational_exceptions", "self_test_slots",
    "self_test_established", "self_test_unused_slots", "evidence_semantics"]
    ## The report members the diagnostic detail publishes, copied from the
    ## receipt rather than recomputed.

proc diagnosticDetail*(report: JsonNode, page: int): JsonNode =
  ## One bounded diagnostic detail document, served to the dashboard.
  ##
  ## The document is a projection of the receipt the operation published: every
  ## member is copied from that receipt, and the derived members - the
  ## acquisition summary, the event page and the distributions - are computed
  ## from the same decoded roster. Nothing here re-decodes a response, re-reads
  ## a device or forms a media verdict; the verdict member is the receipt's own.
  ##
  ## The document states which part of it is the original evidence and which
  ## part is the service's derived view, so a reader is never asked to treat a
  ## projection as the original capture.
  var doc = newJObject()
  doc["schema_version"] = newJInt(1)
  if report.isNil or report.kind != JObject:
    doc["available"] = newJBool(false)
    doc["reason"] = newJString(
      "no diagnostic report was published for this operation, so there is no " &
      "detail to present")
    return doc
  doc["available"] = newJBool(true)
  for member in DiagnosticMembers:
    if report.hasKey(member):
      doc[member] = report[member]
  # ---- provenance ----------------------------------------------------------
  #
  # The receipt is the original evidence: it is the document the operation
  # wrote. Everything this view adds is derived from it, and the view says so
  # rather than presenting a derived number as a captured one.
  var provenance = newJObject()
  provenance["original"] = newJString("terminal_receipt")
  provenance["original_statement"] = newJString(
    "the members copied below are the receipt's own statements, published " &
    "verbatim")
  provenance["derived"] = newJString("service_projection")
  provenance["derived_statement"] = newJString(
    "the acquisition summary, the event page and the distributions are derived " &
    "by the service from the receipt's decoded roster")
  if report.hasKey("evidence_semantics"):
    provenance["decoder"] = report["evidence_semantics"]
  provenance["observed_at"] = newJString(textMember(report, "observed_at"))
  doc["provenance"] = provenance
  # ---- acquisition completeness is not surface coverage --------------------
  doc["acquisition"] = backgroundScanSummary(report)
  doc["surface_coverage_distinction"] = newJString(
    "acquisition completeness states how much of the background-scan results " &
    "page was retrieved and decoded; it is not a statement about how much of " &
    "the medium has been read, and no surface coverage is inferred from it")
  doc["events"] = backgroundScanPage(report, page)
  doc["distributions"] = eventDistributions(report)
  doc
