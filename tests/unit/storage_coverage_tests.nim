## Witnesses of the requested observation coverage of the acquisition
## scopes.
##
## The witnesses exercise the **production** modules: the normalisation of
## the pending defect list, the scope-specific coverage predicates, the
## collector that applies them and the narrowly scoped extraction of the
## non-medium error count. They never reimplement the logic they test.

import std/[json, os, strutils]

import testkit

from ironkeeper/storage/types import DeviceRecord, Observation, dcPhysical,
  Identity, IdentityConfidence, icAuthoritative, ObservationStatus, osObserved,
  osUnavailable, osInvalid, osConflicting, osUnsupported, Transport, trSas
from ironkeeper/storage.smartcollect import collectSmartScope,
  scopeMandatoryObservation, scopeCoverageSatisfied
from ironkeeper/storage.smartnorm import normalizeSmart, normalizeExtended,
  originalOutputText
from ironkeeper/storage/externaljson import parseExternal
from ironkeeper/storage/profiles import ssExtendedBackground, ssExtendedDefects,
  ssExtendedSasPhy
from ironkeeper/storage/collection import PendingDefectCountObservation,
  BackgroundScanObservation
from ironkeeper/storage.acquisition import completenessName
from ironkeeper/storage/nonmedium import extractNonMediumCount, NonMediumLabel
from ironkeeper/storage/procexec import ExecLimits, defaultLimits,
  simulateCaptureFailure
from ironkeeper/storage/toolpaths import ToolPaths

proc observationOf(observations: seq[Observation], name: string): Observation =
  ## The observation of that name, or an empty one.
  for o in observations:
    if o.name == name:
      return o
  Observation(name: name, status: osUnavailable, value: "", unit: "",
              source: "", sourceField: "", collectedAt: "")

proc extendedObservations(document: string): seq[Observation] =
  ## The observations of the defect scope of a synthetic document.
  let parsed = parseExternal(document)
  if not parsed.ok:
    return @[]
  normalizeExtended(parsed.root, ssExtendedDefects, "smartctl",
                    "2026-01-01T00:00:00Z").observations

proc sasDevice(): DeviceRecord =
  ## A synthetic SAS device with a stable identity.
  result.kernelName = "sdb"
  result.deviceClass = dcPhysical
  result.transport = trSas
  result.model = "ST900MM0006"
  result.serial = "SYNTH001"
  result.wwn = "naa.5000c500a1b2c3d4"
  result.paths = @["/dev/sdb"]
  result.identity = Identity(confidence: icAuthoritative)

proc writeTool(directory: string, body: string): ToolPaths =
  ## A controlled `smartctl` that prints the given body.
  createDir(directory)
  let path = directory / "smartctl"
  writeFile(path, body)
  setFilePermissions(path, {fpUserRead, fpUserWrite, fpUserExec})
  ToolPaths(smartctl: path, sgReadcap: directory / "sg_readcap",
            variant: "testing")

proc scopeState(body: string, limits: ExecLimits): string =
  ## The completeness state of the background scope of a controlled tool.
  let directory = uniqueTempDir("ironkeeper-coverage-tool")
  let paths = writeTool(directory, body)
  let collected = collectSmartScope(sasDevice(), paths, limits,
                                    ssExtendedBackground)
  completenessName(collected.result.acquisition.state)

proc hasUnsupportedObservation(observations: seq[Observation]): bool =
  ## True when the scope reported an unsupported capability.
  for o in observations:
    if o.name == "smart.extended.background" and o.status == osUnsupported:
      return true
  false

proc runSuite*(): int =
  var t = newTestSuite("storage-coverage")

  # ======================================================================
  # The pending defect count
  # ======================================================================
  #
  # The count is read from the supported upstream representation, and it
  # is a distinct exact nonnegative observation.

  var observations = extendedObservations("""
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "scsi_pending_defects": {"count": 0, "table": []}}
""")
  var pending = observationOf(observations, PendingDefectCountObservation)
  t.checkEq("an observed pending defect count of zero is observed", pending.status,
            osObserved)
  t.checkEq("an observed pending defect count of zero is the exact value",
            pending.value, "0")

  observations = extendedObservations("""
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "scsi_pending_defects": {"count": 1,
   "table": [{"lba": 123456, "accum_power_on_hours": 30000}]}}
""")
  pending = observationOf(observations, PendingDefectCountObservation)
  t.checkEq("an observed nonzero pending defect count is observed", pending.status,
            osObserved)
  t.checkEq("an observed nonzero pending defect count is the exact value",
            pending.value, "1")

  observations = extendedObservations("""
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "scsi_pending_defects": {"table": [{"lba": 123456}]}}
""")
  pending = observationOf(observations, PendingDefectCountObservation)
  t.checkEq("a pending defect list without a count is unavailable",
            pending.status, osUnavailable)
  t.checkEq("a pending defect list without a count is not a zero", pending.value, "")

  observations = extendedObservations("""
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "scsi_pending_defects": {"count": "many", "table": []}}
""")
  pending = observationOf(observations, PendingDefectCountObservation)
  t.checkEq("a pending defect count that cannot be interpreted is invalid",
            pending.status, osInvalid)
  t.checkEq("an invalid pending defect count is not a zero", pending.value, "")

  observations = extendedObservations("""
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "scsi_pending_defects": {"count": -1, "table": []}}
""")
  pending = observationOf(observations, PendingDefectCountObservation)
  t.checkEq("a negative pending defect count is invalid", pending.status,
            osInvalid)

  observations = extendedObservations("""
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "scsi_pending_defects": {"count": 1, "count_s": "2", "table": []}}
""")
  pending = observationOf(observations, PendingDefectCountObservation)
  t.checkEq("two representations of the pending defect count that disagree are " &
            "conflicting", pending.status, osConflicting)
  t.checkEq("a conflicting pending defect count carries no value", pending.value, "")

  # The grown defect count alone never satisfies the pending coverage.
  observations = extendedObservations("""
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "scsi_grown_defect_list": {"count": 7}}
""")
  pending = observationOf(observations, PendingDefectCountObservation)
  t.checkEq("a grown defect count alone leaves the pending count unavailable",
            pending.status, osUnavailable)
  t.check("a grown defect count alone does not satisfy the pending coverage",
          not scopeCoverageSatisfied(ssExtendedDefects, observations))

  # The pending count and the grown count stay distinct.
  observations = extendedObservations("""
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "scsi_pending_defects": {"count": 2, "table": []},
 "scsi_grown_defect_list": {"count": 7}}
""")
  pending = observationOf(observations, PendingDefectCountObservation)
  let grown = observationOf(observations, "scsi.grown_defect_count")
  t.checkEq("the pending defect count is observed", pending.status, osObserved)
  t.checkEq("the grown defect count is observed", grown.status, osObserved)
  t.checkEq("the pending defect count is its own value", pending.value, "2")
  t.checkEq("the grown defect count is its own value", grown.value, "7")
  t.check("the pending count and the grown count are distinct observations",
          pending.value != grown.value)

  # ======================================================================
  # The scope-specific coverage predicates
  # ======================================================================

  t.checkEq("the defect scope requires the pending defect count",
            scopeMandatoryObservation(ssExtendedDefects),
            PendingDefectCountObservation)
  t.checkEq("the background scope requires the background scan result",
            scopeMandatoryObservation(ssExtendedBackground),
            BackgroundScanObservation)

  # A background scope whose document carries no background scan result
  # has not obtained the quantity that it requested.
  var parsed = parseExternal("""
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4"}
""")
  t.check("the synthetic document is ingested", parsed.ok)
  if parsed.ok:
    let normalized = normalizeExtended(parsed.root, ssExtendedBackground,
                                        "smartctl", "2026-01-01T00:00:00Z")
    t.check("a background scope without a background scan result is not covered",
            not scopeCoverageSatisfied(ssExtendedBackground,
                                       normalized.observations))
    let scan = observationOf(normalized.observations, BackgroundScanObservation)
    t.checkEq("the background scan result is unavailable, not a zero",
              scan.status, osUnavailable)

  # A background scope whose document carries the background scan result
  # is covered.
  parsed = parseExternal("""
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "scsi_background_scan": {"status": {"value": 2, "number_scans_performed": 7}}}
""")
  if parsed.ok:
    let normalized = normalizeExtended(parsed.root, ssExtendedBackground,
                                        "smartctl", "2026-01-01T00:00:00Z")
    t.check("a background scope with a background scan result is covered",
            scopeCoverageSatisfied(ssExtendedBackground, normalized.observations))

  # A SAS PHY scope whose document carries a PHY object without counters
  # has not obtained a counter.
  parsed = parseExternal("""
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "scsi_sas_port_0": {"phy_0": {"sas_address": "0x5000c500a1b2c3d4",
   "negotiated_logical_link_rate": "6.0 Gb/s"}}}
""")
  if parsed.ok:
    let normalized = normalizeExtended(parsed.root, ssExtendedSasPhy,
                                        "smartctl", "2026-01-01T00:00:00Z")
    t.check("a PHY object without counters does not satisfy the PHY coverage",
            not scopeCoverageSatisfied(ssExtendedSasPhy, normalized.observations))

  parsed = parseExternal("""
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "scsi_sas_port_0": {"phy_0": {"invalid_dword_count": 0,
   "sas_address": "0x5000c500a1b2c3d4"}}}
""")
  if parsed.ok:
    let normalized = normalizeExtended(parsed.root, ssExtendedSasPhy,
                                        "smartctl", "2026-01-01T00:00:00Z")
    t.check("an observed PHY counter satisfies the PHY coverage",
            scopeCoverageSatisfied(ssExtendedSasPhy, normalized.observations))

  # ======================================================================
  # The authority of an unsupported capability
  # ======================================================================

  let limits = defaultLimits()

  # A genuine unsupported marker with a reliable execution and evidence.
  let genuine = """
#!/bin/sh
cat <<'JSON'
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0,
  "output": ["Device does not support Background scan results logging"]},
 "model_name": "ST900MM0006",
 "serial_number": "SYNTH001",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "firmware_version": "0004"}
JSON
exit 0
"""
  t.checkEq("a genuine unsupported marker is reported as unsupported",
            scopeState(genuine, limits), "unsupported")

  # The same marker together with a failed capture: the capture failure
  # is the classification, and the unsupported capability never hides it.
  simulateCaptureFailure = true
  let captured = scopeState(genuine, limits)
  simulateCaptureFailure = false
  t.checkEq("an unsupported marker beside a failed capture keeps the failure",
            captured, "partial")

  # The same marker together with a contradictory identity.
  let contradicted = """
#!/bin/sh
cat <<'JSON'
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0,
  "output": ["Device does not support Background scan results logging"]},
 "model_name": "ST900MM0006",
 "serial_number": "SYNTH001",
 "logical_unit_id": "0x5000c500ffffffff",
 "firmware_version": "0004"}
JSON
exit 0
"""
  t.checkEq("an unsupported marker beside a contradictory identity keeps the " &
            "failure", scopeState(contradicted, limits), "partial")

  # Text that is similar but not the recognized line.
  let similar = """
#!/bin/sh
cat <<'JSON'
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0,
  "output": ["Device does not support Background scan results logging (extended)"]},
 "model_name": "ST900MM0006",
 "serial_number": "SYNTH001",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "firmware_version": "0004"}
JSON
exit 0
"""
  t.checkEq("text that is similar but not the recognized line is not an " &
            "unsupported capability", scopeState(similar, limits), "partial")

  # The marker inside the serialised document, but not in the preserved
  # original textual output of the tool.
  let serialised = """
#!/bin/sh
cat <<'JSON'
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0},
 "note": "Device does not support Background scan results logging",
 "model_name": "ST900MM0006",
 "serial_number": "SYNTH001",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "firmware_version": "0004"}
JSON
exit 0
"""
  t.checkEq("a substring of the serialised document is not an unsupported " &
            "capability", scopeState(serialised, limits), "partial")

  # The exit status four without any positive capability evidence.
  let failed = """
#!/bin/sh
cat <<'JSON'
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 4},
 "model_name": "ST900MM0006",
 "serial_number": "SYNTH001",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "firmware_version": "0004"}
JSON
exit 4
"""
  t.checkEq("the exit status four without positive capability evidence is not " &
            "an unsupported capability", scopeState(failed, limits), "partial")

  # The scope that observed an unsupported capability never reports one
  # when a failure hid it.
  let directory = uniqueTempDir("ironkeeper-coverage-tool")
  let paths = writeTool(directory, genuine)
  simulateCaptureFailure = true
  let collected = collectSmartScope(sasDevice(), paths, limits,
                                    ssExtendedBackground)
  simulateCaptureFailure = false
  t.check("a failed capture never produces an unsupported observation",
          not hasUnsupportedObservation(collected.result.observations))

  # ======================================================================
  # The non-medium error count
  # ======================================================================

  var counted = extractNonMediumCount(NonMediumLabel & "        0\n" &
                                       NonMediumLabel & "\n")
  t.checkEq("a valid count followed by an empty occurrence is invalid",
            counted.status, osInvalid)
  t.check("a valid count followed by an empty occurrence is malformed",
          counted.malformed)
  t.checkEq("a valid count followed by an empty occurrence is not a value",
            counted.value, "")

  counted = extractNonMediumCount(NonMediumLabel & "        0\n")
  t.check("a valid count alone is not malformed", not counted.malformed)

  # A valid structured count does not hide a malformed textual count.
  parsed = parseExternal("""
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0,
  "output": ["Non-medium error count:        0", "Non-medium error count:"]},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "non_medium_error_count": 5,
 "smart_status": {"passed": true}}
""")
  if parsed.ok:
    let normalized = normalizeSmart(parsed.root, "smartctl",
                                    "2026-01-01T00:00:00Z",
                                    originalOutputText(parsed.root))
    let count = observationOf(normalized.observations, "scsi.non_medium_errors")
    t.checkEq("a structured count does not hide a malformed textual count",
              count.status, osInvalid)

  # A valid structured count does not hide a contradictory textual count.
  parsed = parseExternal("""
{"json_format_version": [1, 0],
 "smartctl": {"version": [7, 5], "exit_status": 0,
  "output": ["Non-medium error count:        0", "Non-medium error count:        3"]},
 "model_name": "ST900MM0006",
 "logical_unit_id": "0x5000c500a1b2c3d4",
 "non_medium_error_count": 5,
 "smart_status": {"passed": true}}
""")
  if parsed.ok:
    let normalized = normalizeSmart(parsed.root, "smartctl",
                                    "2026-01-01T00:00:00Z",
                                    originalOutputText(parsed.root))
    let count = observationOf(normalized.observations, "scsi.non_medium_errors")
    t.checkEq("a structured count does not hide a contradictory textual count",
              count.status, osConflicting)

  t.finish()
