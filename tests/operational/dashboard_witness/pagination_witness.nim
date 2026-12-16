## The pagination witness.
##
## It exercises the **production** pagination functions the service serves with
## (`parsePageIndex`, `backgroundScanPage`) against the deterministic synthetic
## fixture this directory produces. It reimplements none of the logic it
## checks: every assertion reads a document the production code built.
##
## The fixture is generated evidence, not acquired evidence. A PASS here says
## the pagination domain and the roster slicing behave; it says nothing about a
## physical disk.

import std/[json, os, strutils, tables]
import ironkeeper/service/diagnostic_view

var passed = 0
var failed = 0

proc witness(id, statement: string, ok: bool, detail = "") =
  if ok:
    inc passed
    echo id & " PASS " & statement
  else:
    inc failed
    echo id & " FAIL " & statement &
         (if detail.len > 0: " [" & detail & "]" else: "")

proc expectedOnPage(page, events: int): int =
  ## The events a page must carry, derived from the fixture's declared
  ## population rather than from the implementation under test.
  const size = 50
  if page < 0 or page * size >= events:
    return 0
  min(size, events - page * size)

proc main(): int =
  let fixturePath =
    if paramCount() >= 1: paramStr(1)
    else: "tests/operational/dashboard_witness/pagination-fixture.json"
  if not fileExists(fixturePath):
    echo "PGFIXTURE FAIL the fixture is absent at " & fixturePath
    echo "passed: 0"
    echo "failed: 1"
    return 2
  let report = parseFile(fixturePath)
  let events = report["background_scan"]["events"].len
  let pageCount = (events + 49) div 50

  # ---- the fixture's own declared shape (independent of the service) -------
  witness("PG00a", "the fixture declares 2048 events", events == 2048, $events)
  witness("PG00b", "the fixture declares 41 pages", pageCount == 41, $pageCount)

  # ---- PG01 valid first, second and penultimate pages ---------------------
  for page in [0, 1, pageCount - 2]:
    let doc = backgroundScanPage(report, page)
    witness("PG01." & $page,
            "page " & $page & " serves its full slice",
            doc["returned"].getInt == expectedOnPage(page, events) and
              doc["returned"].getInt == 50,
            $doc["returned"].getInt)

  # ---- PG02 the valid final 48-event page ---------------------------------
  block:
    let doc = backgroundScanPage(report, pageCount - 1)
    witness("PG02", "the final page serves exactly 48 events",
            doc["returned"].getInt == 48, $doc["returned"].getInt)

  # ---- PG03 negative index refused ---------------------------------------
  block:
    let refused = parsePageIndex("-1")
    witness("PG03", "a negative page index is refused", not refused.ok)

  # ---- PG04 out-of-range index refused -----------------------------------
  block:
    let doc = backgroundScanPage(report, pageCount)
    witness("PG04", "an out-of-range page serves no event and says why",
            doc["returned"].getInt == 0 and
              doc["reason"].getStr.contains("outside the bounded roster"),
            $doc["returned"].getInt)
    witness("PG04b", "the page count is published as 41",
            doc["page_count"].getInt == 41, $doc["page_count"].getInt)

  # ---- PG05 non-numeric index refused ------------------------------------
  var lexical = 0
  for lexeme in ["abc", "", "1.5", "1x", " 2", "2 "]:
    inc lexical
    witness("PG05." & $lexical,
            "the lexeme [" & lexeme & "] is refused",
            not parsePageIndex(lexeme).ok)

  # ---- PG06 overflow and ambiguous representations refused ---------------
  var ambiguous = 0
  for lexeme in ["99999999999999999999", "9223372036854775808", "+2", "01", "-0"]:
    inc ambiguous
    witness("PG06." & $ambiguous,
            "the over-wide or non-canonical lexeme [" & lexeme & "] is refused",
            not parsePageIndex(lexeme).ok)

  # ---- a canonical index is still accepted (the refusal is not blind) ----
  block:
    let accepted = parsePageIndex("40")
    witness("PG06c", "a canonical in-domain index is accepted",
            accepted.ok and accepted.value == 40, $accepted.value)

  # ---- PG07 requested and returned identities agree ----------------------
  block:
    var agree = true
    for page in 0 ..< pageCount:
      let doc = backgroundScanPage(report, page)
      if doc["page"].getInt != page or
         doc["returned"].getInt != expectedOnPage(page, events):
        agree = false
    witness("PG07", "every served page publishes the identity it served", agree)

  # ---- PG08 / PG09 no duplicated and no omitted event --------------------
  block:
    var seen = initTable[int, bool]()
    var ordered = true
    var duplicates = 0
    var next = 0
    for page in 0 ..< pageCount:
      let doc = backgroundScanPage(report, page)
      for item in doc["events"]:
        let index = item["index"].getInt
        if index != next:
          ordered = false
        if seen.hasKey(index):
          inc duplicates
        seen[index] = true
        inc next
    witness("PG08", "no event is duplicated across pages", duplicates == 0,
            $duplicates)
    witness("PG09", "no event is omitted and the order is the roster order",
            ordered and next == events, $next & "/" & $events)

  # ---- PG10 exact decimal-string LBA conservation ------------------------
  block:
    var exact = true
    var aboveBoundary = 0
    # The safe-integer boundary as a decimal string. An LBA is "above" it when
    # it is longer, or the same length and lexicographically greater; comparing
    # digit text keeps the check exact and avoids introducing the very float
    # conversion this witness is meant to exclude.
    const safeBoundary = "9007199254740991"
    for page in 0 ..< pageCount:
      let doc = backgroundScanPage(report, page)
      for item in doc["events"]:
        if item["lba"].kind != JString:
          exact = false
          continue
        let text = item["lba"].getStr
        let index = item["index"].getInt
        let source = report["background_scan"]["events"][index]["lba"]
        if source.kind != JString or source.getStr != text:
          exact = false
        if text.len > safeBoundary.len or
           (text.len == safeBoundary.len and text > safeBoundary):
          inc aboveBoundary
    witness("PG10", "every LBA is conserved as its exact decimal string", exact)
    witness("PG10b", "the fixture really exercises above-safe-integer LBAs",
            aboveBoundary > 0, $aboveBoundary)

  # ---- PG11 an established empty roster is explicit ---------------------
  block:
    var emptyReport = newJObject()
    emptyReport["background_scan"] = %*{"state": "complete", "events": []}
    let doc = backgroundScanPage(emptyReport, 0)
    witness("PG11", "an established empty roster serves page 0 explicitly",
            doc["roster_state"].getStr == "empty" and
              doc["returned"].getInt == 0 and
              doc["reason"].getStr.contains("established empty page"),
            doc["reason"].getStr)
    let beyond = backgroundScanPage(emptyReport, 1)
    witness("PG11b", "a page beyond an empty roster is out of range",
            beyond["returned"].getInt == 0 and
              beyond["reason"].getStr.contains("outside"),
            beyond["reason"].getStr)
    var absentReport = newJObject()
    let absent = backgroundScanPage(absentReport, 0)
    witness("PG11c", "an absent roster is not presented as an empty one",
            absent["roster_state"].getStr == "absent",
            absent["roster_state"].getStr)

  # ---- PG12-PG14 are service-boundary properties, not projection ones ----
  # An unknown job, a non-diagnostic job and an invalid receipt are refused by
  # the route and the receipt-admission authority, so they are reported as not
  # established at this level instead of being asserted from a stand-in.
  echo "PG12 NOT_ESTABLISHED_AT_MODULE_LEVEL unknown job refused by the route"
  echo "PG13 NOT_ESTABLISHED_AT_MODULE_LEVEL non-diagnostic job refused by the route"
  echo "PG14 NOT_ESTABLISHED_AT_MODULE_LEVEL invalid receipt refused by the route"
  echo "PG15 NOT_ESTABLISHED_AT_MODULE_LEVEL histograms are a route property"
  echo "PG16 NOT_ESTABLISHED_AT_MODULE_LEVEL 41 pages over actual HTTP"
  echo "PG17 NOT_ESTABLISHED_AT_MODULE_LEVEL roster conservation across restart"

  echo "passed: " & $passed
  echo "failed: " & $failed
  if failed > 0: 1 else: 0

discard main()
