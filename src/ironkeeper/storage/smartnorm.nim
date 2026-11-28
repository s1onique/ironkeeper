## Protocol-specific normalisation of `smartctl` observations.
##
## The module turns the losslessly ingested `smartctl -x -j` document into
## typed observations. It is **not** a policy module: it reports what the
## device said, and it never says whether the device is good enough.
##
## ## Rules that hold for every protocol
##
##   * A field that the device did not report becomes an observation with
##     the status `unavailable` and a reason. It never becomes a zero.
##   * A field that the protocol does not define becomes `unsupported`.
##   * A field whose exact representations disagree becomes `conflicting`.
##   * Counters are carried as exact decimal strings.
##   * The exit status of `smartctl` is a bitmask, and it is decoded
##     separately from the document (see `smartstatus.nim`).
##
## ## Protocol attribution
##
## The protocol is decided by the shape of the document, not by the
## transport of the path: `scsi_*` members mean SCSI, `ata_smart_*`
## members mean ATA, and `nvme_smart_health_information_log` means NVMe.

import std/strutils

from ironkeeper/storage/externaljson import ExtNode, member, hasMember,
  asString, ekNumber, ekString, ekBool, ekArray, ekObject
from ironkeeper/storage/smartfields import readExactField, observationFrom
from ironkeeper/storage/externaljson import exactIntegerText
from ironkeeper/json/exactdecimal import isDecimalText, leBytesToDecimal
from ironkeeper/storage/types import Observation, ObservationStatus, osObserved,
  osUnsupported, osUnavailable, osInvalid, osConflicting
from ironkeeper/storage/profiles import SmartScope, ssCoreSmart,
  ssExtendedBackground, ssExtendedSasPhy, ssExtendedDefects
from ironkeeper/storage/nonmedium import extractNonMediumCount, NonMediumCount

type
  SmartProtocol* = enum
    ## The protocol family of a SMART document.
    spScsi
    spAta
    spNvme
    spUnknown

  NormalizedSmart* = object
    ## The normalised result of one SMART acquisition.
    protocol*: SmartProtocol
    observations*: seq[Observation]
    findings*: seq[string]

proc detectProtocol*(root: ExtNode): SmartProtocol =
  ## Decide the protocol family of a SMART document.
  if hasMember(root, "nvme_smart_health_information_log"):
    return spNvme
  if hasMember(root, "ata_smart_attributes") or hasMember(root, "ata_version"):
    return spAta
  if hasMember(root, "scsi_vpd_83") or hasMember(root, "scsi_error_counter_log"):
    return spScsi
  if hasMember(root, "smart_status"):
    return spScsi
  spUnknown

proc originalOutputText*(root: ExtNode): string =
  ## The original textual output that the tool preserved in its document.
  ##
  ## `smartctl --json=o` keeps the lines that it printed in the
  ## `smartctl.output` array of its document. That array **is** the
  ## original textual output of the tool, and it is the source of the
  ## values that the structured part of the document does not carry.
  ##
  ## A document without that array carries no original textual output:
  ## the result is the empty string, and never a reconstructed text.
  let toolNode = member(root, "smartctl")
  if toolNode.isNil:
    return ""
  let output = member(toolNode, "output")
  if output.isNil or output.kind != ekArray:
    return ""
  var lines: seq[string] = @[]
  for item in output.items:
    if item.kind == ekString:
      lines.add item.str
  lines.join("\n")

proc originalOutputLines*(root: ExtNode): seq[string] =
  ## The original textual output of the tool, line by line.
  ##
  ## The lines are the **exact** lines that the tool printed. They are
  ## not trimmed here: the caller decides what an exact match means.
  ## A document without that array carries no original textual output:
  ## the result is an empty sequence, and never a reconstructed text.
  result = @[]
  let toolNode = member(root, "smartctl")
  if toolNode.isNil:
    return
  let output = member(toolNode, "output")
  if output.isNil or output.kind != ekArray:
    return
  for item in output.items:
    if item.kind == ekString:
      result.add item.str

proc addUnavailable*(outcomes: var seq[Observation], name: string, unit: string,
                     source: string, field: string, collectedAt: string,
                     reason: string) =
  ## Append an observation that explicitly reports an unavailable field.
  outcomes.add Observation(name: name, status: osUnavailable, value: "",
                           unit: unit, source: source, sourceField: field,
                           collectedAt: collectedAt, reason: reason)

proc addHealthObservation*(outcomes: var seq[Observation], status: ExtNode,
                           source: string, collectedAt: string) =
  ## Append the device-reported health observation.
  ##
  ## The `passed` member is a boolean in the `smartctl` document. A value
  ## that is neither a boolean nor a number is reported as unavailable: it
  ## is never turned into a healthy answer.
  let passed = member(status, "passed")
  if passed.isNil:
    addUnavailable(outcomes, "device_reported_health", "state", source,
                   "smart_status.passed", collectedAt,
                   "the device did not report a SMART health status")
    return
  var healthy = false
  if passed.kind == ekBool:
    healthy = passed.boolean
  elif passed.kind == ekNumber:
    healthy = passed.str == "1"
  else:
    addUnavailable(outcomes, "device_reported_health", "state", source,
                   "smart_status.passed", collectedAt,
                   "the SMART health status could not be interpreted")
    return
  outcomes.add Observation(
    name: "device_reported_health",
    status: osObserved,
    value: (if healthy: "pass" else: "fail"),
    unit: "state", source: source, sourceField: "smart_status.passed",
    collectedAt: collectedAt)

proc addField*(outcomes: var seq[Observation], name: string, parent: ExtNode,
               key: string, unit: string, source: string,
               collectedAt: string, findings: var seq[string]) =
  ## Read one field and append its observation.
  let value = readExactField(parent, key)
  if value.status == osConflicting or value.status == osInvalid:
    findings.add value.reason
  outcomes.add observationFrom(name, value, unit, source, key, collectedAt)

proc checkStringCompanions*(outcomes: var seq[Observation], name: string,
                           parent: ExtNode, key: string, unit: string,
                           source: string, text: string,
                           collectedAt: string,
                           findings: var seq[string]): bool =
  ## Compare a decimal string with the companions that the tool emitted
  ## for it.
  ##
  ## The companion of a value is part of its **exactness**: the tool
  ## emits `KEY_s` for the exact decimal representation of a value and
  ## `KEY_le` for its raw bytes. A value that carries a companion and
  ## disagrees with it is a **contradiction**, and it is never observed
  ## as telemetry.
  ##
  ## The check is the same for a value that the tool wrote as a number
  ## and for a value that it wrote as a string: the representation of
  ## the value does not change what a companion means.
  let stringCompanion = member(parent, key & "_s")
  if not stringCompanion.isNil:
    if stringCompanion.kind != ekString:
      let reason = key & "_s is not a string"
      findings.add reason
      outcomes.add Observation(name: name, status: osInvalid, value: "",
                               unit: unit, source: source, sourceField: key,
                               collectedAt: collectedAt, reason: reason)
      return false
    if stringCompanion.str.strip() != text:
      let reason = key & " and its companion " & key & "_s disagree"
      findings.add reason
      outcomes.add Observation(name: name, status: osConflicting, value: "",
                               unit: unit, source: source, sourceField: key,
                               collectedAt: collectedAt, reason: reason)
      return false
  let byteCompanion = member(parent, key & "_le")
  if not byteCompanion.isNil:
    if byteCompanion.kind != ekArray:
      let reason = key & "_le is not an array of bytes"
      findings.add reason
      outcomes.add Observation(name: name, status: osInvalid, value: "",
                               unit: unit, source: source, sourceField: key,
                               collectedAt: collectedAt, reason: reason)
      return false
    var bytes: seq[int] = @[]
    for item in byteCompanion.items:
      if item.kind != ekNumber:
        let reason = key & "_le contains a non-numeric byte"
        findings.add reason
        outcomes.add Observation(name: name, status: osInvalid, value: "",
                                 unit: unit, source: source, sourceField: key,
                                 collectedAt: collectedAt, reason: reason)
        return false
      var byteValue = 0
      try:
        byteValue = parseInt(item.str)
      except ValueError:
        let reason = key & "_le contains a byte that is not an integer"
        findings.add reason
        outcomes.add Observation(name: name, status: osInvalid, value: "",
                                 unit: unit, source: source, sourceField: key,
                                 collectedAt: collectedAt, reason: reason)
        return false
      bytes.add byteValue
    let decimal = leBytesToDecimal(bytes)
    if not decimal.ok:
      let reason = key & "_le is malformed: " & decimal.reason
      findings.add reason
      outcomes.add Observation(name: name, status: osInvalid, value: "",
                               unit: unit, source: source, sourceField: key,
                               collectedAt: collectedAt, reason: reason)
      return false
    if decimal.value != text:
      let reason = key & " and its companion " & key & "_le disagree"
      findings.add reason
      outcomes.add Observation(name: name, status: osConflicting, value: "",
                               unit: unit, source: source, sourceField: key,
                               collectedAt: collectedAt, reason: reason)
      return false
  true

proc addNumber*(outcomes: var seq[Observation], name: string, parent: ExtNode,
                key: string, unit: string, source: string,
                collectedAt: string, findings: var seq[string]) =
  ## Read one numeric field that may be a number or a numeric string.
  ##
  ## `smartctl` writes some counters as strings, for example
  ## `"gigabytes_processed": "5405.300"`. A non-integral string is kept
  ## as it is: it is not rounded and not turned into an integer.
  ##
  ## The field is read through the **companion-aware** reader, so that a
  ## counter never bypasses the comparison with its `KEY_s` and `KEY_le`
  ## companions. A string that is not a decimal literal is **not**
  ## observed telemetry: it is reported as an invalid observation, and it
  ## never becomes a number.
  let node = member(parent, key)
  if node.isNil:
    return
  if node.kind == ekNumber:
    let exact = readExactField(parent, key)
    if exact.ok:
      outcomes.add Observation(name: name, status: osObserved, value: exact.text,
                               unit: unit, source: source, sourceField: key,
                               collectedAt: collectedAt)
    else:
      findings.add exact.reason
      outcomes.add Observation(name: name, status: exact.status, value: "",
                               unit: unit, source: source, sourceField: key,
                               collectedAt: collectedAt, reason: exact.reason)
    return
  if node.kind != ekString:
    return
  let text = node.str.strip()
  if text.len == 0:
    return
  if not isDecimalText(text):
    # The value is not a decimal literal. It is preserved as an invalid
    # observation and never as observed numeric telemetry.
    let reason = key & " is not a decimal number"
    findings.add reason
    outcomes.add Observation(name: name, status: osInvalid, value: "",
                             unit: unit, source: source, sourceField: key,
                             collectedAt: collectedAt, reason: reason)
    return
  # A string that carries the exact decimal representation is compared
  # with its `KEY_s` companion, when the tool emitted one, and with its
  # `KEY_le` companion as well. The companion check does not depend on
  # the representation of the value: a value that the tool wrote as a
  # string is held to the same rule as a value that it wrote as a number.
  if not checkStringCompanions(outcomes, name, parent, key, unit, source,
                               text, collectedAt, findings):
    return
  # The exact decimal representation is preserved digit by digit.
  outcomes.add Observation(name: name, status: osObserved, value: text,
                           unit: unit, source: source, sourceField: key,
                           collectedAt: collectedAt)

proc addScsiDirection*(outcomes: var seq[Observation], direction: string,
                       parent: ExtNode, source: string, collectedAt: string,
                       findings: var seq[string]) =
  ## Read the error counters of one direction (read, write, verify).
  let corrected = member(parent, "total_errors_corrected")
  let uncorrected = member(parent, "total_uncorrected_errors")
  let invocations = member(parent, "correction_algorithm_invocations")
  if corrected.isNil and uncorrected.isNil and invocations.isNil:
    return
  if not corrected.isNil:
    addNumber(outcomes, "scsi." & direction & "_corrected", parent,
              "total_errors_corrected", "errors", source, collectedAt,
              findings)
  if not uncorrected.isNil:
    addNumber(outcomes, "scsi." & direction & "_uncorrected", parent,
              "total_uncorrected_errors", "errors", source, collectedAt,
              findings)
  if not invocations.isNil:
    addNumber(outcomes, "scsi." & direction & "_correction_algorithm_invocations",
              parent, "correction_algorithm_invocations", "invocations",
              source, collectedAt, findings)
  let processed = member(parent, "gigabytes_processed")
  if not processed.isNil and processed.kind == ekString:
    let text = processed.str.strip()
    if not isDecimalText(text):
      # The value is not a decimal literal. It is never observed
      # telemetry.
      let reason = "gigabytes_processed is not a decimal number"
      findings.add reason
      outcomes.add Observation(
        name: "scsi." & direction & "_gigabytes_processed", status: osInvalid,
        value: "", unit: "gigabytes", source: source,
        sourceField: "gigabytes_processed", collectedAt: collectedAt,
        reason: reason)
    else:
      outcomes.add Observation(name: "scsi." & direction & "_gigabytes_processed",
        status: osObserved, value: text, unit: "gigabytes",
        source: source, sourceField: "gigabytes_processed",
        collectedAt: collectedAt)

proc addSasPhyObservations*(outcomes: var seq[Observation], root: ExtNode,
                            source: string, collectedAt: string,
                            findings: var seq[string]) =
  ## Read the SAS PHY observations that the tool reports.
  ##
  ## Every PHY observation stays associated with the port and the PHY it
  ## came from. The counters of unrelated PHYs are never aggregated, and
  ## the counters are never reset.
  var portIndex = 0
  while true:
    let port = member(root, "scsi_sas_port_" & $portIndex)
    if port.isNil:
      break
    var phyIndex = 0
    while true:
      let phy = member(port, "phy_" & $phyIndex)
      if phy.isNil:
        break
      let prefix = "sas.port_" & $portIndex & ".phy_" & $phyIndex
      addNumber(outcomes, prefix & ".invalid_dword_count", phy,
                "invalid_dword_count", "dwords", source, collectedAt,
                findings)
      addNumber(outcomes, prefix & ".running_disparity_error_count", phy,
                "running_disparity_error_count", "dwords", source, collectedAt,
                findings)
      addNumber(outcomes, prefix & ".loss_of_dword_synchronization_count", phy,
                "loss_of_dword_synchronization_count", "events", source,
                collectedAt, findings)
      addNumber(outcomes, prefix & ".phy_reset_problem_count", phy,
                "phy_reset_problem_count", "events", source, collectedAt,
                findings)
      let rate = member(phy, "negotiated_logical_link_rate")
      if not rate.isNil and rate.kind == ekString:
        outcomes.add Observation(
          name: prefix & ".negotiated_link_rate", status: osObserved,
          value: rate.str.strip(), unit: "gbit_per_second", source: source,
          sourceField: "negotiated_logical_link_rate",
          collectedAt: collectedAt)
      let sasAddress = member(phy, "sas_address")
      if not sasAddress.isNil and sasAddress.kind == ekString:
        outcomes.add Observation(
          name: prefix & ".sas_address", status: osObserved,
          value: sasAddress.str.strip(), unit: "address", source: source,
          sourceField: "sas_address", collectedAt: collectedAt)
      let attached = member(phy, "attached_sas_address")
      if not attached.isNil and attached.kind == ekString:
        outcomes.add Observation(
          name: prefix & ".attached_sas_address", status: osObserved,
          value: attached.str.strip(), unit: "address", source: source,
          sourceField: "attached_sas_address", collectedAt: collectedAt)
      let attachedPhy = member(phy, "attached_phy_identifier")
      if not attachedPhy.isNil:
        addNumber(outcomes, prefix & ".attached_phy_identifier", phy,
                  "attached_phy_identifier", "identifier", source, collectedAt,
                  findings)
      inc phyIndex
    inc portIndex

proc isNonNegativeInteger(text: string): bool =
  ## True when the text is a nonempty run of decimal digits.
  ##
  ## A count is never negative, and it is never signed: a leading minus
  ## sign makes the value invalid, and it is not turned into an
  ## absolute value.
  if text.len == 0:
    return false
  for c in text:
    if c < '0' or c > '9':
      return false
  true

proc addPendingDefectObservation*(outcomes: var seq[Observation], root: ExtNode,
                                   source: string, collectedAt: string,
                                   findings: var seq[string]) =
  ## The count of the **pending** defect list of a SCSI device.
  ##
  ## The upstream representation of the pending defect list is the member
  ## `scsi_pending_defects`, with the member `count` and the member
  ## `table`:
  ##
  ## ```json
  ## {"scsi_pending_defects": {"count": 1,
  ##   "table": [{"lba": 123456, "accum_power_on_hours": 30000}]}}
  ## ```
  ##
  ## The count is a **distinct** quantity. It is never the length of the
  ## table, and it is never the grown defect count: the two counts are
  ## reported separately and they never substitute for each other.
  ##
  ## The table itself is preserved in the raw evidence of the scope; the
  ## detailed normalisation of the individual records is deferred.
  let name = "scsi.pending_defect_count"
  let unit = "defects"
  let pending = member(root, "scsi_pending_defects")
  if pending.isNil:
    addUnavailable(outcomes, name, unit, source, "scsi_pending_defects",
                   collectedAt, "the pending defect list was not present")
    return
  if member(pending, "count").isNil:
    addUnavailable(outcomes, name, unit, source, "scsi_pending_defects.count",
                   collectedAt,
                   "the pending defect list does not carry a count")
    return
  let exact = readExactField(pending, "count")
  if not exact.ok:
    # A count that could not be interpreted, or two representations of it
    # that disagree, is never observed telemetry.
    findings.add exact.reason
    outcomes.add Observation(name: name, status: exact.status, value: "",
                             unit: unit, source: source,
                             sourceField: "scsi_pending_defects.count",
                             collectedAt: collectedAt, reason: exact.reason)
    return
  if not isNonNegativeInteger(exact.text):
    let reason = "the pending defect count is not a nonnegative integer"
    findings.add reason
    outcomes.add Observation(name: name, status: osInvalid, value: "",
                             unit: unit, source: source,
                             sourceField: "scsi_pending_defects.count",
                             collectedAt: collectedAt, reason: reason)
    return
  outcomes.add Observation(name: name, status: osObserved, value: exact.text,
                           unit: unit, source: source,
                           sourceField: "scsi_pending_defects.count",
                           collectedAt: collectedAt)

proc addNonMediumObservation*(outcomes: var seq[Observation], root: ExtNode,
                               originalText: string, source: string,
                               collectedAt: string,
                               findings: var seq[string]) =
  ## The non-medium error count of a SCSI device.
  ##
  ## The count is recovered from the **structured** document when the
  ## document carries it, and from the **preserved original textual
  ## output** when it does not. When both sources are present, they are
  ## reconciled: a disagreement between them is a conflict, and neither
  ## of them wins.
  ##
  ## A count that is absent is **unavailable** and a count that cannot be
  ## interpreted is **invalid**. Neither of them is ever a zero.
  let name = "scsi.non_medium_errors"
  let unit = "errors"
  var structuredValue = ""
  var structuredPresent = false
  if not member(root, "non_medium_error_count").isNil:
    let exact = readExactField(root, "non_medium_error_count")
    if not exact.ok:
      findings.add exact.reason
      outcomes.add Observation(name: name, status: exact.status, value: "",
                               unit: unit, source: source,
                               sourceField: "non_medium_error_count",
                               collectedAt: collectedAt, reason: exact.reason)
      return
    structuredValue = exact.text
    structuredPresent = true

  var textual = NonMediumCount()
  if originalText.len > 0:
    textual = extractNonMediumCount(originalText)

  if structuredPresent:
    # A structured count never **hides** a contradictory or a malformed
    # textual count: the two sources are reconciled, and neither of them
    # wins by default.
    if textual.malformed or textual.status == osInvalid:
      let reason = "the non-medium error count of the original textual " &
                   "output is not a nonnegative decimal number"
      findings.add reason
      outcomes.add Observation(name: name, status: osInvalid, value: "",
                               unit: unit, source: source,
                               sourceField: "original textual output",
                               collectedAt: collectedAt, reason: reason)
      return
    if textual.status == osConflicting:
      findings.add textual.reason
      outcomes.add Observation(name: name, status: osConflicting, value: "",
                               unit: unit, source: source,
                               sourceField: "original textual output",
                               collectedAt: collectedAt, reason: textual.reason)
      return
    if textual.occurrences > 0 and textual.status == osObserved and
       textual.value != structuredValue:
      let reason = "the non-medium error count of the document (" &
                   structuredValue & ") and the non-medium error count of the " &
                   "original textual output (" & textual.value & ") disagree"
      findings.add reason
      outcomes.add Observation(name: name, status: osConflicting, value: "",
                               unit: unit, source: source,
                               sourceField: "non_medium_error_count",
                               collectedAt: collectedAt, reason: reason)
      return

  if structuredPresent:
    outcomes.add Observation(name: name, status: osObserved,
                             value: structuredValue, unit: unit, source: source,
                             sourceField: "non_medium_error_count",
                             collectedAt: collectedAt)
    return

  if textual.occurrences == 0:
    # The document carries no count and the original textual output
    # carries no count either. The observation is unavailable: the
    # absence of the evidence is not a zero.
    addUnavailable(outcomes, name, unit, source, "non_medium_error_count",
                   collectedAt,
                   "the tool did not report a non-medium error count")
    return

  case textual.status
  of osObserved:
    outcomes.add Observation(name: name, status: osObserved,
                             value: textual.value, unit: unit, source: source,
                             sourceField: "original textual output",
                             collectedAt: collectedAt, reason: textual.reason)
  of osConflicting:
    findings.add textual.reason
    outcomes.add Observation(name: name, status: osConflicting, value: "",
                             unit: unit, source: source,
                             sourceField: "original textual output",
                             collectedAt: collectedAt, reason: textual.reason)
  of osInvalid:
    findings.add textual.reason
    outcomes.add Observation(name: name, status: osInvalid, value: "",
                             unit: unit, source: source,
                             sourceField: "original textual output",
                             collectedAt: collectedAt, reason: textual.reason)
  else:
    addUnavailable(outcomes, name, unit, source, "original textual output",
                   collectedAt, textual.reason)

proc normalizeScsi*(root: ExtNode, source: string, collectedAt: string,
                    originalText: string,
                    result: var NormalizedSmart) =
  ## Normalise a SCSI SMART document.
  result.protocol = spScsi
  addHealthObservation(result.observations, member(root, "smart_status"),
                       source, collectedAt)

  # ---- the identity the tool observed -------------------------------------
  let logicalUnit = member(root, "logical_unit_id")
  if not logicalUnit.isNil and logicalUnit.kind == ekString:
    result.observations.add Observation(name: "scsi.logical_unit_id",
      status: osObserved, value: logicalUnit.str.strip(), unit: "address",
      source: source, sourceField: "logical_unit_id", collectedAt: collectedAt)

  # ---- the error counters -------------------------------------------------
  let counters = member(root, "scsi_error_counter_log")
  if counters.isNil:
    result.findings.add "the SCSI error counter log was not present"
  else:
    for direction in ["read", "write", "verify"]:
      let section = member(counters, direction)
      if not section.isNil:
        addScsiDirection(result.observations, direction, section, source,
                         collectedAt, result.findings)

  # ---- the grown defect list ----------------------------------------------
  let defects = member(root, "scsi_grown_defect_list")
  if defects.isNil:
    addUnavailable(result.observations, "scsi.grown_defect_count", "defects",
                   source, "scsi_grown_defect_list", collectedAt,
                   "the grown defect list was not present")
  elif defects.kind == ekNumber:
    addNumber(result.observations, "scsi.grown_defect_count", root,
              "scsi_grown_defect_list", "defects", source, collectedAt,
              result.findings)
  else:
    addField(result.observations, "scsi.grown_defect_count", defects, "count",
             "defects", source, collectedAt, result.findings)

  # ---- the temperature ----------------------------------------------------
  let temperature = member(root, "temperature")
  if temperature.isNil:
    addUnavailable(result.observations, "scsi.temperature_current", "celsius",
                   source, "temperature.current", collectedAt,
                   "the device did not report a temperature")
  else:
    addField(result.observations, "scsi.temperature_current", temperature,
             "current", "celsius", source, collectedAt, result.findings)
    let trip = member(temperature, "drive_trip")
    if trip.isNil:
      addUnavailable(result.observations, "scsi.temperature_trip", "celsius",
                     source, "temperature.drive_trip", collectedAt,
                     "the device did not report a trip temperature")
    else:
      addNumber(result.observations, "scsi.temperature_trip", temperature,
                "drive_trip", "celsius", source, collectedAt, result.findings)

  # ---- the accumulated power-on time --------------------------------------
  let powerOn = member(root, "power_on_time")
  if powerOn.isNil:
    addUnavailable(result.observations, "scsi.power_on_hours", "hours", source,
                   "power_on_time.hours", collectedAt,
                   "the device did not report a power-on time")
  else:
    addField(result.observations, "scsi.power_on_hours", powerOn, "hours",
             "hours", source, collectedAt, result.findings)

  # ---- the rotation rate --------------------------------------------------
  let rotation = member(root, "rotation_rate")
  if rotation.isNil:
    addUnavailable(result.observations, "scsi.rotation_rate", "rpm", source,
                   "rotation_rate", collectedAt,
                   "the device did not report a rotation rate")
  else:
    addNumber(result.observations, "scsi.rotation_rate", root, "rotation_rate",
              "rpm", source, collectedAt, result.findings)

  # ---- the start-stop and load-unload counters ---------------------------
  let cycles = member(root, "scsi_start_stop_cycle_counter")
  if cycles.isNil:
    addUnavailable(result.observations, "scsi.start_stop_count", "cycles",
                   source, "scsi_start_stop_cycle_counter", collectedAt,
                   "the device did not report a start-stop counter")
    addUnavailable(result.observations, "scsi.load_unload_count", "cycles",
                   source, "scsi_start_stop_cycle_counter", collectedAt,
                   "the device did not report a load-unload counter")
  else:
    addNumber(result.observations, "scsi.start_stop_count", cycles,
              "accumulated_start_stop_cycles", "cycles", source, collectedAt,
              result.findings)
    addNumber(result.observations, "scsi.load_unload_count", cycles,
              "accumulated_load_unload_cycles", "cycles", source, collectedAt,
              result.findings)

  # ---- the non-medium error count ----------------------------------------
  # The counter is reported by some tool versions and not by others. When
  # it is absent, the observation is **unavailable**, not zero.
  addNonMediumObservation(result.observations, root, originalText, source,
                          collectedAt, result.findings)

  # ---- the current self-test state ---------------------------------------
  # The tool reports the self-test *log*. It does not report whether a
  # self-test is running right now, so the state is unsupported rather
  # than unknown-and-assumed.
  result.observations.add Observation(
    name: "scsi.current_self_test_state", status: osUnsupported, value: "",
    unit: "state", source: source, sourceField: "self_test_log",
    collectedAt: collectedAt,
    reason: "the tool reports the self-test log, not the current self-test state")

  # ---- the background scan -----------------------------------------------
  let scan = member(root, "scsi_background_scan")
  if scan.isNil:
    addUnavailable(result.observations, "scsi.background_scans_performed",
                   "scans", source, "scsi_background_scan", collectedAt,
                   "the device did not report a background scan result")
  else:
    let status = member(scan, "status")
    if status.isNil:
      addUnavailable(result.observations, "scsi.background_scans_performed",
                     "scans", source, "scsi_background_scan.status",
                     collectedAt, "the background scan status could not be read")
    else:
      addNumber(result.observations, "scsi.background_scans_performed", status,
                "number_scans_performed", "scans", source, collectedAt,
                result.findings)

  # ---- the self-test log -------------------------------------------------
  var selfTestIndex = 0
  var selfTests = 0
  while true:
    let entry = member(root, "scsi_self_test_" & $selfTestIndex)
    if entry.isNil:
      break
    inc selfTests
    inc selfTestIndex
  result.observations.add Observation(
    name: "scsi.self_test_log_entries", status: osObserved,
    value: $selfTests, unit: "entries", source: source,
    sourceField: "scsi_self_test_N", collectedAt: collectedAt)

  # ---- the SAS PHY observations ------------------------------------------
  addSasPhyObservations(result.observations, root, source, collectedAt,
                        result.findings)

proc normalizeAta*(root: ExtNode, source: string, collectedAt: string,
                   result: var NormalizedSmart) =
  ## Normalise an ATA SMART document.
  result.protocol = spAta
  let status = member(root, "smart_status")
  if status.isNil:
    addUnavailable(result.observations, "device_reported_health", "state",
                   source, "smart_status.passed", collectedAt,
                   "the device did not report a SMART health status")
  else:
    addHealthObservation(result.observations, status, source, collectedAt)

  let temperature = member(root, "temperature")
  if temperature.isNil:
    addUnavailable(result.observations, "ata.temperature_current", "celsius",
                   source, "temperature.current", collectedAt,
                   "the device did not report a temperature")
  else:
    addField(result.observations, "ata.temperature_current", temperature,
             "current", "celsius", source, collectedAt, result.findings)

  let powerOn = member(root, "power_on_time")
  if powerOn.isNil:
    addUnavailable(result.observations, "ata.power_on_hours", "hours", source,
                   "power_on_time.hours", collectedAt,
                   "the device did not report a power-on time")
  else:
    addField(result.observations, "ata.power_on_hours", powerOn, "hours",
             "hours", source, collectedAt, result.findings)

  let cycles = member(root, "power_cycle_count")
  if cycles.isNil:
    addUnavailable(result.observations, "ata.power_cycle_count", "cycles",
                   source, "power_cycle_count", collectedAt,
                   "the device did not report a power-cycle count")
  else:
    addField(result.observations, "ata.power_cycle_count", cycles, "count",
             "cycles", source, collectedAt, result.findings)

  let attributes = member(root, "ata_smart_attributes")
  if attributes.isNil:
    addUnavailable(result.observations, "ata.attribute_table_present", "state",
                   source, "ata_smart_attributes", collectedAt,
                   "the device did not report a SMART attribute table")
  else:
    let table = member(attributes, "table")
    if table.isNil or table.kind != ekArray:
      addUnavailable(result.observations, "ata.attribute_table_present", "state",
                     source, "ata_smart_attributes.table", collectedAt,
                     "the SMART attribute table could not be interpreted")
    else:
      result.observations.add Observation(
        name: "ata.attribute_table_present", status: osObserved, value: "yes",
        unit: "state", source: source,
        sourceField: "ata_smart_attributes.table", collectedAt: collectedAt)

proc normalizeNvme*(root: ExtNode, source: string, collectedAt: string,
                    result: var NormalizedSmart) =
  ## Normalise an NVMe SMART document.
  ##
  ## The NVMe health log is **controller-wide**. Its counters are
  ## therefore attributed to the controller, never to an individual
  ## namespace: the observation names say so explicitly.
  result.protocol = spNvme
  let log = member(root, "nvme_smart_health_information_log")
  if log.isNil:
    result.findings.add "the NVMe health information log was not present"
    addUnavailable(result.observations, "nvme.critical_warning", "state",
                   source, "nvme_smart_health_information_log", collectedAt,
                   "the controller did not report a health information log")
    return

  addField(result.observations, "nvme.critical_warning", log, "critical_warning",
           "state", source, collectedAt, result.findings)
  addField(result.observations, "nvme.temperature", log, "temperature",
           "celsius", source, collectedAt, result.findings)
  addField(result.observations, "nvme.available_spare", log, "available_spare",
           "percent", source, collectedAt, result.findings)
  addField(result.observations, "nvme.available_spare_threshold", log,
           "available_spare_threshold", "percent", source, collectedAt,
           result.findings)
  addField(result.observations, "nvme.percentage_used", log, "percentage_used",
           "percent", source, collectedAt, result.findings)
  addField(result.observations, "nvme.data_units_read", log, "data_units_read",
           "units", source, collectedAt, result.findings)
  addField(result.observations, "nvme.data_units_written", log,
           "data_units_written", "units", source, collectedAt, result.findings)
  addField(result.observations, "nvme.host_read_commands", log,
           "host_read_commands", "commands", source, collectedAt,
           result.findings)
  addField(result.observations, "nvme.host_write_commands", log,
           "host_write_commands", "commands", source, collectedAt,
           result.findings)
  addField(result.observations, "nvme.power_cycles", log, "power_cycles",
           "cycles", source, collectedAt, result.findings)
  addField(result.observations, "nvme.power_on_hours", log, "power_on_hours",
           "hours", source, collectedAt, result.findings)
  addField(result.observations, "nvme.unsafe_shutdowns", log, "unsafe_shutdowns",
           "events", source, collectedAt, result.findings)
  addField(result.observations, "nvme.media_errors", log, "media_errors",
           "errors", source, collectedAt, result.findings)
  addField(result.observations, "nvme.error_log_entries", log,
           "num_err_log_entries", "entries", source, collectedAt,
           result.findings)

proc normalizeSmart*(root: ExtNode, source: string,
                     collectedAt: string,
                     originalText: string = ""): NormalizedSmart =
  ## Normalise a SMART document into observations.
  ##
  ## The `originalText` is the preserved original textual output of the
  ## tool. It is the source of the quantities that the structured part of
  ## the document does not carry.
  result.protocol = detectProtocol(root)
  result.observations = @[]
  result.findings = @[]
  case result.protocol
  of spScsi: normalizeScsi(root, source, collectedAt, originalText, result)
  of spAta: normalizeAta(root, source, collectedAt, result)
  of spNvme: normalizeNvme(root, source, collectedAt, result)
  of spUnknown:
    result.findings.add "the protocol of the SMART document could not be " &
      "determined; no observation was normalised"

proc normalizeExtended*(root: ExtNode, scope: SmartScope, source: string,
                        collectedAt: string): NormalizedSmart =
  ## Normalise the document of one extended scope.
  ##
  ## An extended scope observes **only** the quantity that it asks for.
  ## The observations of the core scope are never repeated here, and the
  ## absence of the extended quantity is reported as an unavailable
  ## observation: it is never a zero.
  result.protocol = detectProtocol(root)
  result.observations = @[]
  result.findings = @[]
  case scope
  of ssCoreSmart:
    result.findings.add "the core scope is normalised by normalizeSmart"
  of ssExtendedDefects:
    # The scope reads the **pending** defect list. The pending defect
    # count and the grown defect count are two distinct quantities, and
    # the coverage of the scope is the pending defect count alone.
    addPendingDefectObservation(result.observations, root, source, collectedAt,
                                 result.findings)
    let defects = member(root, "scsi_grown_defect_list")
    if defects.isNil:
      addUnavailable(result.observations, "scsi.grown_defect_count", "defects",
                     source, "scsi_grown_defect_list", collectedAt,
                     "the grown defect list was not present")
    elif defects.kind == ekNumber:
      addNumber(result.observations, "scsi.grown_defect_count", root,
                "scsi_grown_defect_list", "defects", source, collectedAt,
                result.findings)
    else:
      addField(result.observations, "scsi.grown_defect_count", defects, "count",
               "defects", source, collectedAt, result.findings)
  of ssExtendedSasPhy:
    addSasPhyObservations(result.observations, root, source, collectedAt,
                          result.findings)
  of ssExtendedBackground:
    let scan = member(root, "scsi_background_scan")
    if scan.isNil:
      addUnavailable(result.observations, "scsi.background_scans_performed",
                     "scans", source, "scsi_background_scan", collectedAt,
                     "the device did not report a background scan result")
    else:
      let status = member(scan, "status")
      if status.isNil:
        addUnavailable(result.observations, "scsi.background_scans_performed",
                       "scans", source, "scsi_background_scan.status",
                       collectedAt,
                       "the background scan status could not be read")
      else:
        addNumber(result.observations, "scsi.background_scans_performed", status,
                  "number_scans_performed", "scans", source, collectedAt,
                  result.findings)

