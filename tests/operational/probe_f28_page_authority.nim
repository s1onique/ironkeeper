## F28 probe: exercises the real backgroundScanPage authority for all six
## roster/acquisition rows and its page-refusal decisions.
##
## The acquisition state is driven exactly as the service derives it - from
## `background_scan.outcome` and `background_scan.events_complete` - and never
## from the length of the event array.
import std/json
import ironkeeper/service/diagnostic_view

var failures = 0
proc check(name: string, ok: bool, detail: string) =
  if ok: echo "ok   ", name, "  ", detail
  else: echo "FAIL ", name, "  ", detail
  if not ok: inc failures

let lbas = %*[{"index": 0, "lba": "9007199254740993"},
              {"index": 1, "lba": "10"}]

proc row(name: string, scan: JsonNode, page: int,
         wantState, wantComplete: string, wantEvents: int, wantValid: bool) =
  let doc = backgroundScanPage(%*{"background_scan": scan}, page)
  let state = doc["roster_state"].getStr
  let complete = if doc["acquisition_completeness"].kind == JString:
                   doc["acquisition_completeness"].getStr else: "<null>"
  let valid = doc["page_valid"].getBool
  check(name, state == wantState and complete == wantComplete and
    doc["returned"].getInt == wantEvents and valid == wantValid,
    "state=" & state & " completeness=" & complete &
    " returned=" & $doc["returned"].getInt & " valid=" & $valid)

row("F28-absent-unknown", %*{}, 0, "absent", "unknown", 0, false)
row("F28-empty-unknown", %*{"events": []}, 0, "empty", "unknown", 0, true)
row("F28-empty-partial",
  %*{"outcome": "complete", "events_complete": false, "events": []},
  0, "empty", "partial", 0, true)
row("F28-empty-complete",
  %*{"outcome": "complete", "events_complete": true, "events": []},
  0, "empty", "complete", 0, true)
row("F28-populated-partial",
  %*{"outcome": "complete", "events_complete": false, "events": lbas},
  0, "present", "partial", 2, true)
row("F28-populated-complete",
  %*{"outcome": "complete", "events_complete": true, "events": lbas},
  0, "present", "complete", 2, true)

# A page that did not decode establishes no roster and is never promoted to a
# complete acquisition merely because its byte counts looked whole.
let malformed = backgroundScanPage(
  %*{"background_scan": %*{"outcome": "malformed", "events_complete": true,
                           "events": lbas}}, 0)
check("F28-malformed-not-complete",
  malformed["acquisition_completeness"].getStr == "partial",
  "completeness=" & malformed["acquisition_completeness"].getStr)

let emptyOut = backgroundScanPage(%*{"background_scan": %*{"events": []}}, 3)
check("F28-empty-out-of-range-refused",
  emptyOut["page_valid"].getBool == false,
  "valid=" & $emptyOut["page_valid"].getBool)

let popOut = backgroundScanPage(
  %*{"background_scan": %*{"events_complete": true, "events": lbas}}, 99)
check("F28-populated-out-of-range-refused",
  popOut["page_valid"].getBool == false,
  "valid=" & $popOut["page_valid"].getBool)

# The exact 64-bit LBA travels as text and is never routed through a float.
let served = backgroundScanPage(
  %*{"background_scan": %*{"events_complete": true, "events": lbas}}, 0)
check("F28-exact-lba-preserved",
  served["events"][0]["lba"].kind == JString and
  served["events"][0]["lba"].getStr == "9007199254740993",
  "lba=" & served["events"][0]["lba"].getStr)

echo "passed: ", (11 - failures), "  failed: ", failures
quit(if failures == 0: 0 else: 1)
