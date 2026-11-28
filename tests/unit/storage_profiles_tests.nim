## Unit witnesses of the acquisition profiles and of the non-medium error
## count.
##
## The witnesses exercise the **production** modules: the profile that
## turns a scope into an invocation, the narrowly scoped extraction of
## the non-medium error count and the normalisation that reconciles the
## two sources of that count. They never reimplement the logic they
## test.

import std/[json, strutils]

import testkit

from ironkeeper/storage/nonmedium import extractNonMediumCount, NonMediumLabel
from ironkeeper/storage/profiles import SmartScope, ssCoreSmart,
  ssExtendedBackground, ssExtendedSasPhy, ssExtendedDefects,
  smartctlArguments, extendedSmartScopes, isScsiTransport, unsupportedMarker
from ironkeeper/storage.smartnorm import normalizeSmart, originalOutputText
from ironkeeper/storage.externaljson import parseExternal
from ironkeeper/storage.smartstatus import decodeSmartExit
from ironkeeper/storage/types import Transport, trSas, trScsi, trSata, trNvme,
  Observation, osObserved, osUnavailable, osInvalid, osConflicting

proc observationOf(observations: seq[Observation], name: string): Observation =
  ## The observation of that name, or an empty one.
  for o in observations:
    if o.name == name:
      return o
  Observation(name: name, status: osUnavailable, value: "", unit: "",
              source: "", sourceField: "", collectedAt: "")

proc runSuite*(): int =
  var t = newTestSuite("storage-profiles")

  # ---- the profiles are closed and bounded --------------------------------
  t.checkEq("the core profile of a SCSI device asks for the core log",
            smartctlArguments(ssCoreSmart, "/dev/sdb", true).join(" "),
            "-a --json=ov /dev/sdb")
  t.checkEq("the core profile of an ATA device keeps its behaviour",
            smartctlArguments(ssCoreSmart, "/dev/sda", false).join(" "),
            "-x --json=o /dev/sda")
  t.checkEq("the background scope is a bounded invocation",
            smartctlArguments(ssExtendedBackground, "/dev/sdb", true).join(" "),
            "-i -l background --json=ov /dev/sdb")
  t.checkEq("the SAS PHY scope is a bounded invocation",
            smartctlArguments(ssExtendedSasPhy, "/dev/sdb", true).join(" "),
            "-i -l sasphy --json=ov /dev/sdb")
  t.checkEq("the defect scope is a bounded invocation",
            smartctlArguments(ssExtendedDefects, "/dev/sdb", true).join(" "),
            "-i -l defects --json=ov /dev/sdb")
  t.checkEq("the extended scopes are a closed set of three",
            extendedSmartScopes().len, 3)
  for scope in extendedSmartScopes():
    let arguments = smartctlArguments(scope, "/dev/sdb", true)
    t.checkNotContains("the extended scope never asks for the whole extended " &
      "output", arguments.join(" "), "-x")
    t.checkNotContains("the extended scope never resets a counter",
                       arguments.join(" "), "reset")
  t.check("a SAS transport uses the SCSI profile", isScsiTransport(trSas))
  t.check("a SCSI transport uses the SCSI profile", isScsiTransport(trScsi))
  t.check("an ATA transport keeps its own profile", not isScsiTransport(trSata))
  t.check("an NVMe transport keeps its own profile", not isScsiTransport(trNvme))

  # ---- the non-medium error count ------------------------------------------
  var counted = extractNonMediumCount(
    "Error counter log:\n" & NonMediumLabel & "        0\n")
  t.checkEq("a count of zero is an observed zero", counted.status, osObserved)
  t.checkEq("the observed value is the exact decimal value", counted.value, "0")
  t.checkEq("the extraction reports one occurrence", counted.occurrences, 1)

  counted = extractNonMediumCount(NonMediumLabel & " 17\n")
  t.checkEq("a nonzero count is observed", counted.status, osObserved)
  t.checkEq("the observed value is exact", counted.value, "17")

  counted = extractNonMediumCount("Error counter log:\n")
  t.checkEq("a count that the output does not carry is unavailable",
            counted.status, osUnavailable)
  t.checkEq("an absent count is not a zero", counted.value, "")

  counted = extractNonMediumCount(NonMediumLabel & " 0\n" & NonMediumLabel &
                                   " 3\n")
  t.checkEq("two counts that disagree are a conflict", counted.status,
            osConflicting)
  t.checkEq("a conflicting count carries no value", counted.value, "")

  counted = extractNonMediumCount(NonMediumLabel & " 0\n" & NonMediumLabel &
                                   " 0\n")
  t.checkEq("two counts that agree are observed", counted.status, osObserved)
  t.checkEq("the agreed value is the value", counted.value, "0")
  t.checkEq("the duplicate is reported explicitly", counted.occurrences, 2)

  counted = extractNonMediumCount(NonMediumLabel & " many\n")
  t.checkEq("a malformed count is invalid", counted.status, osInvalid)
  t.checkEq("a malformed count is not a zero", counted.value, "")

  counted = extractNonMediumCount("Track following error count [Hitashi]: 4\n")
  t.checkEq("another label is never the non-medium count", counted.occurrences, 0)

  # ---- the normalisation reconciles the two sources ------------------------
  let document = """
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0,
   "output": ["Non-medium error count:        0"]},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "smart_status": {"passed": true}}
"""
  let parsed = parseExternal(document)
  t.check("the synthetic document is ingested", parsed.ok)
  if parsed.ok:
    let normalized = normalizeSmart(parsed.root, "smartctl", "2026-01-01T00:00:00Z",
                                    originalOutputText(parsed.root))
    let count = observationOf(normalized.observations, "scsi.non_medium_errors")
    t.checkEq("the count of the original textual output is observed",
              count.status, osObserved)
    t.checkEq("the observed count is the exact value", count.value, "0")
    t.checkEq("the provenance of the count is the original textual output",
              count.sourceField, "original textual output")

  let structured = """
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0,
   "output": ["Non-medium error count:        3"]},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "non_medium_error_count": 0,
 "smart_status": {"passed": true}}
"""
  let parsedStructured = parseExternal(structured)
  t.check("the contradictory document is ingested", parsedStructured.ok)
  if parsedStructured.ok:
    let normalized = normalizeSmart(parsedStructured.root, "smartctl",
                                    "2026-01-01T00:00:00Z",
                                    originalOutputText(parsedStructured.root))
    let count = observationOf(normalized.observations, "scsi.non_medium_errors")
    t.checkEq("two sources that disagree are a conflict", count.status,
              osConflicting)

  # ---- the exit status classification is unchanged ------------------------
  let failed = decodeSmartExit(4)
  t.check("the exit status four reports a failed command", failed.commandFailed)
  t.check("the exit status four does not report a failing device",
          not failed.failingStatus)
  let health = decodeSmartExit(8)
  t.check("the exit status eight reports a failing device", health.failingStatus)
  t.check("the exit status eight does not report a failed command",
          not health.commandFailed)

  # ---- an unsupported capability needs positive evidence -------------------
  t.check("the background scope knows its unsupported marker",
          unsupportedMarker(ssExtendedBackground).len > 0)
  t.check("the SAS PHY scope knows no unsupported marker",
          unsupportedMarker(ssExtendedSasPhy).len == 0)

  t.finish()
