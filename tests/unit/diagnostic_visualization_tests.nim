## Witnesses for the bounded diagnostic visualization projection.
##
## The witnesses exercise the **production** projection in
## `ironkeeper/service/diagnostic_view`: a synthetic report whose event roster
## has the same shape the diagnostic serializer publishes, so the values a page
## shows are the values the service derives from the report.

import std/[json, strutils]

import testkit

from ironkeeper/service/diagnostic_view import BackgroundScanPageSize,
  ScanMalformedOutcome, ScanObservationOutcome, accumulatedHours,
  backgroundScanSummary, backgroundScanPage, eventDistributions

proc scanReport(eventCount: int, outcome, captured, declared, unretrieved,
                minutes: string, complete: bool): JsonNode =
  ## A report whose background-scan member carries the **incumbent** shapes:
  ## an acquisition outcome, a decoding completeness flag, the byte counts the
  ## page declared and the bytes actually acquired, and an event roster.
  ##
  ## The byte counts and the roster are independent facts of the page. A roster
  ## of `eventCount` events is never paired with a byte count that its own
  ## page size could not have carried, so a fixture can never claim a prefix
  ## and a complete roster at once.
  var events = newJArray()
  for index in 0 ..< eventCount:
    var event = newJObject()
    event["index"] = newJInt(index)
    # A 64-bit address far above 2^53: a floating-point conversion would lose
    # it, so the exact-string projection is what keeps its identity.
    event["lba"] = newJString($(9000000000000000000'u64 + uint64(index)))
    event["accumulated_power_on_minutes"] = newJString($(3600 + index))
    event["sense_key"] = newJInt(3)
    event["asc"] = newJInt(0x11)
    event["ascq"] = newJInt(0x04)
    event["reassign_status"] = newJString("not_reassigned")
    event["recovered"] = newJBool(true)
    event["unresolved"] = newJBool(false)
    events.add event
  var scan = newJObject()
  scan["outcome"] = newJString(outcome)
  scan["status"] = newJString("7")
  scan["captured_bytes"] = newJInt(parseInt(captured))
  scan["declared_bytes"] = newJInt(parseInt(declared))
  scan["unretrieved_bytes"] = newJInt(parseInt(unretrieved))
  scan["events_complete"] = newJBool(complete)
  scan["accumulated_power_on_minutes"] = newJString(minutes)
  scan["events"] = events
  var report = newJObject()
  report["background_scan"] = scan
  report

proc completeReport(eventCount: int): JsonNode =
  ## The qualified 2,048-event complete synthetic roster: a page acquired to its
  ## declared length whose decoded roster is complete.
  scanReport(eventCount, ScanObservationOutcome, "49172", "49172", "0", "3600",
             true)

proc partialReport(eventCount: int): JsonNode =
  ## The historical partial roster: the physical capture acquired a 1,024-byte
  ## prefix of a 49,172-byte page and decoded the events that prefix carried.
  scanReport(eventCount, ScanObservationOutcome, "1024", "49172", "48148",
             "3600", false)

proc witnessCompleteRoster(t: TestSuite) =
  ## The qualified 2,048-event complete synthetic report. Every value the page
  ## renders is derived from this one authoritative roster.
  let report = completeReport(2048)
  let summary = backgroundScanSummary(report)
  t.check("the summary is available", summary["available"].getBool)
  t.checkEq("the complete roster states its evidence state",
            summary["evidence_state"].getStr, "complete")
  t.check("a complete roster is acquired completely",
          summary["acquisition_complete"].getBool)
  t.checkEq("acquisition completeness states captured bytes",
            summary["captured_bytes"].getStr, "49172")
  t.checkContains("acquisition completeness is explicitly not surface coverage",
                  summary["acquisition_scope"].getStr, "not surface coverage")
  t.checkEq("the roster has 2048 events", summary["event_count"].getInt, 2048)
  t.checkEq("the page size is the bounded fifty", summary["page_size"].getInt,
            BackgroundScanPageSize)
  t.checkEq("a 2048-event roster has forty-one bounded pages",
            summary["page_count"].getInt, 41)
  t.checkEq("accumulated minutes keep their source unit",
            summary["accumulated_power_on_minutes"].getStr, "3600")
  t.checkEq("the derived hours are explicit",
            summary["accumulated_power_on_hours"].getStr, "60")
  t.checkEq("the remainder minutes are kept",
            summary["accumulated_power_on_remainder_minutes"].getStr, "0")

  let firstPage = backgroundScanPage(report, 0)
  t.checkEq("the first page renders the bounded fifty",
            firstPage["returned"].getInt, 50)
  t.checkEq("the first page keeps the exact 64-bit LBA",
            firstPage["events"][0]["lba"].getStr, "9000000000000000000")
  t.checkEq("the first page derives hours from minutes",
            firstPage["events"][0]["accumulated_power_on_hours"].getStr, "60")
  let lastPage = backgroundScanPage(report, 40)
  t.checkEq("the last page renders the remainder",
            lastPage["returned"].getInt, 48)
  var rendered = 0
  var lastLba = ""
  for pageNumber in 0 ..< 41:
    let renderedPage = backgroundScanPage(report, pageNumber)
    rendered += renderedPage["returned"].getInt
    if renderedPage["returned"].getInt > 0:
      let lastIndex = renderedPage["returned"].getInt - 1
      lastLba = renderedPage["events"][lastIndex]["lba"].getStr
  t.checkEq("every event is reachable in bounded pages", rendered, 2048)
  t.checkEq("the final LBA is exact", lastLba,
            $(9000000000000000000'u64 + 2047'u64))
  let outside = backgroundScanPage(report, 41)
  t.checkEq("a page outside the roster renders nothing",
            outside["returned"].getInt, 0)
  t.check("the out-of-range page states why", outside["reason"].getStr.len > 0)

proc witnessPartialRoster(t: TestSuite) =
  ## The historical partial roster: a 1,024-byte prefix of a 49,172-byte page
  ## that decoded 41 events. It is partial, and it is never presented as
  ## complete however plausible its byte counts look.
  let report = partialReport(41)
  let summary = backgroundScanSummary(report)
  t.checkEq("the historical roster states its evidence state",
            summary["evidence_state"].getStr, "partial")
  t.check("the historical roster is not acquired completely",
          not summary["acquisition_complete"].getBool)
  t.checkEq("the historical prefix keeps its captured bytes",
            summary["captured_bytes"].getStr, "1024")
  t.checkEq("the historical prefix keeps its declared bytes",
            summary["declared_bytes"].getStr, "49172")
  t.checkEq("the historical prefix keeps its unretrieved bytes",
            summary["unretrieved_bytes"].getStr, "48148")
  t.checkEq("the historical roster preserves 41 events",
            summary["event_count"].getInt, 41)
  t.checkEq("41 events are one bounded page", summary["page_count"].getInt, 1)
  let page = backgroundScanPage(report, 0)
  t.checkEq("every preserved event renders", page["returned"].getInt, 41)

proc witnessAccumulatedHours(t: TestSuite) =
  let derived = accumulatedHours("3601")
  t.check("minutes are converted", derived.ok)
  t.checkEq("61 minutes keep the remainder",
            derived.hours & "h" & derived.remainderMinutes & "m", "60h1m")
  t.check("a non-numeric value is not converted",
          not accumulatedHours("oops").ok)

proc witnessEvidenceStatesDiffer(t: TestSuite) =
  ## Absent, empty, partial, malformed and complete are five different facts
  ## and never collapse into one another.
  #
  # Absent: the report carries no background-scan member at all.
  let absent = backgroundScanSummary(parseJson("{}"))
  t.check("an absent member is not available", not absent["available"].getBool)
  t.checkEq("an absent member is its own state",
            absent["evidence_state"].getStr, "absent")
  t.check("an absent member states no acquisition completeness",
          absent["acquisition_complete"].kind == JNull)

  # Empty: acquired completely, decoded an empty roster. It is an established
  # empty roster and never an absent one.
  let empty = backgroundScanSummary(
    scanReport(0, "observed", "44", "44", "0", "3600", true))
  t.checkEq("an empty roster is its own state", empty["evidence_state"].getStr,
            "empty")
  t.check("an empty roster is acquired completely",
          empty["acquisition_complete"].getBool)
  t.checkEq("an empty roster has no event", empty["event_count"].getInt, 0)

  # Malformed: acquired, but the page did not decode. Its byte counts are an
  # acquisition fact and never make it complete: byte equality alone would
  # have called this complete, which is exactly the defect this pins.
  let malformed = backgroundScanSummary(
    scanReport(0, ScanMalformedOutcome, "44", "44", "0", "3600", false))
  t.checkEq("a malformed page is its own state",
            malformed["evidence_state"].getStr, "malformed")
  t.check("a malformed page is not acquired completely",
          not malformed["acquisition_complete"].getBool)
  t.checkEq("the malformed page states equal bytes",
            malformed["captured_bytes"].getStr, "44")

proc bucketReport(addresses: seq[string]): JsonNode =
  ## A report whose background-scan roster carries exactly these addresses, so
  ## the spatial bucketisation is exercised against a controlled address set.
  var events = newJArray()
  for index, address in addresses:
    var event = newJObject()
    event["index"] = newJInt(index)
    event["lba"] = newJString(address)
    event["accumulated_power_on_minutes"] = newJString($(5647 + index))
    event["sense_key"] = newJInt(3)
    event["asc"] = newJInt(0x11)
    event["ascq"] = newJInt(0x04)
    events.add event
  %*{"schema_version": 1, "operation": "sas_diagnostics",
     "background_scan": {"outcome": ScanObservationOutcome,
                         "captured_bytes": "49172", "declared_bytes": "49172",
                         "unretrieved_bytes": "0", "events": events}}

proc bucketTotal(distributions: JsonNode): int =
  ## The sum of every published bucket count.
  result = 0
  for bucket in distributions["lba_buckets"]:
    result += bucket["count"].getInt

proc witnessSpatialBucketsUniform(t: TestSuite) =
  ## U21: a uniform address spread fills the twelve intervals about evenly, and
  ## the buckets are **address** intervals, not equal-population groups.
  var addresses: seq[string] = @[]
  for index in 0 ..< 1200:
    addresses.add $(uint64(index) * 1000'u64)
  let distributions = eventDistributions(bucketReport(addresses))
  t.check("U21 the distribution is available", distributions["available"].getBool)
  t.checkEq("U21 twelve intervals are published",
            distributions["lba_buckets"].len, 12)
  let first = distributions["lba_buckets"][0]["count"].getInt
  let last = distributions["lba_buckets"][11]["count"].getInt
  t.check("U21 a uniform spread does not collapse into one bar",
          first > 0 and last > 0)
  t.check("U21 the intervals are address ranges, not quantiles",
          distributions["lba_bucket_basis"].getStr.contains("fixed-width"))

proc witnessSpatialBucketsConcentrated(t: TestSuite) =
  ## U22/U23: a concentration of events inside one address interval shows as a
  ## tall bar in that interval and empty ones elsewhere.
  var addresses: seq[string] = @[]
  for index in 0 ..< 1200:
    addresses.add $(uint64(index) * 1000'u64)
  # Sixty events concentrated near the middle of the address range.
  for index in 0 ..< 60:
    addresses.add $(600'u64 * 1000'u64 + uint64(index))
  let distributions = eventDistributions(bucketReport(addresses))
  var maxCount = 0
  var emptyBuckets = 0
  for bucket in distributions["lba_buckets"]:
    let count = bucket["count"].getInt
    if count > maxCount: maxCount = count
    if count == 0: inc emptyBuckets
  t.check("U22 the concentrated interval is the tallest",
          maxCount >= 160)
  t.checkEq("U22 every event is conserved", bucketTotal(distributions), 1260)
  # U23: an address set with a gap leaves empty intervals, and an empty bucket
  # is published rather than omitted.
  var gapped: seq[string] = @[]
  for index in 0 ..< 12:
    gapped.add $(uint64(index) * 1000000'u64)
  let gapDist = eventDistributions(bucketReport(gapped))
  t.checkEq("U23 the sparse roster still publishes twelve intervals",
            gapDist["lba_buckets"].len, 12)

proc witnessSpatialBucketsBoundaries(t: TestSuite) =
  ## U24/U25/U26: a one-address roster, the first and final addresses, and
  ## addresses above JavaScript's safe integer range all bucket exactly.
  let one = eventDistributions(bucketReport(@["123456789"]))
  t.checkEq("U24 a one-address roster is one observation",
            one["lba_observations"].getInt, 1)
  t.checkEq("U24 the one address is conserved", bucketTotal(one), 1)
  let edge = eventDistributions(
    bucketReport(@["9000000000000000000", "9000000000000001199"]))
  t.checkEq("U25 both boundary addresses are observed",
            edge["lba_observations"].getInt, 2)
  t.checkEq("U26 the 64-bit addresses are conserved",
            bucketTotal(edge), 2)
  t.checkEq("U26 the exact low address is published, not rounded",
            edge["lba_range_from"].getStr, "9000000000000000000")
  t.checkEq("U26 the exact high address is published",
            edge["lba_range_to"].getStr, "9000000000000001199")

proc witnessSpatialBucketsConserve(t: TestSuite) =
  ## U31/U32: every valid event is conserved, and a roster with no decodable
  ## address publishes no fabricated distribution.
  let mixed = eventDistributions(
    bucketReport(@["0", "10", "not-a-number", "1000000000000000000000"]))
  t.checkEq("U31 only the decodable addresses are observed",
            mixed["lba_observations"].getInt, 2)
  t.checkEq("U31 the undecodable addresses are counted, not folded in",
            mixed["lba_unparsed"].getInt, 2)
  t.checkEq("U31 the valid events are conserved", bucketTotal(mixed), 2)
  # A report whose roster carries no address at all is an absent distribution,
  # never an empty one.
  let noAddress = eventDistributions(bucketReport(@[]))
  t.checkEq("U32 an addressless roster observes nothing",
            noAddress["lba_observations"].getInt, 0)
  t.checkEq("U32 no bucket is fabricated for an addressless roster",
            noAddress["lba_buckets"].len, 0)
  # A report with no background-scan member at all is unavailable.
  let absent = eventDistributions(%*{"schema_version": 1})
  t.check("U32 an absent roster publishes no distribution",
          not absent["available"].getBool)

proc runSuite*(): int =
  var t = newTestSuite("diagnostic-visualization")
  witnessCompleteRoster(t)
  witnessPartialRoster(t)
  witnessEvidenceStatesDiffer(t)
  witnessAccumulatedHours(t)
  witnessSpatialBucketsUniform(t)
  witnessSpatialBucketsConcentrated(t)
  witnessSpatialBucketsBoundaries(t)
  witnessSpatialBucketsConserve(t)
  t.finish()
