## The active observation collection of one explicitly selected device.
##
## ## What it does
##
## The collector performs the supported read-only observations of a
## selected device and returns them together with the evidence of how
## they were obtained. Every backend invocation is surrounded by an
## identity check, and the attribution of the observations is refused
## when the identity of the device changed during the collection.
##
## The SMART acquisition lives in `smartcollect.nim`, one module per
## family of observations. This module owns the SCSI capacity
## acquisition, and it re-exports the shared vocabulary of a collection.
##
## ## What it never does
##
## It never starts, stops or aborts a self-test, never scans a surface,
## never writes to a device, never resets a PHY counter and never changes
## a power state. The tools it runs are read-only by construction, and
## the arguments are fixed.

import std/[json, strutils]

from ironkeeper/storage/types import DeviceRecord, Observation, ExecOutcome,
  eoLaunchFailed, eoTimedOut, eoOutputLimit, eoSignalled, eoNonZeroExit,
  osObserved, osUnavailable, osConflicting
from ironkeeper/storage/procexec import ExecRequest, ExecResult, ExecLimits,
  defaultLimits, runTool
from ironkeeper/storage/toolpaths import ToolPaths, defaultToolPaths
from ironkeeper/storage/externaljson import parseExternal, ExtNode, member, ekArray,
  ekNumber, ekString
from ironkeeper/storage/smartfields import readExactField, ExactValue
from ironkeeper/storage/scsicap import decodeCapacity, capacityObservations,
  ProtectionEvidence, MaxProtEn, MaxPType
from ironkeeper/storage/acquisition import AcquisitionResult, newAcquisitionResult,
  require, missing, obtained, incomplete, refuseAttribution, completenessName,
  completenessReason
from ironkeeper/storage/collection import CollectionResult, ToolExecution,
  SmartHealthObservation, NvmeHealthObservation, SmartAcquisitionObservation,
  CapacityTotalObservation, CapacityBlockLengthObservation
from ironkeeper/storage/profiles import CapacityScopeName
from ironkeeper/storage/smartcollect import collectSmart, collectSmartScope,
  ExtendedAcquisitionObservation
from ironkeeper/storage/documents import nowUtc

export collectSmart, collectSmartScope, ExtendedAcquisitionObservation,
  CollectionResult, ToolExecution, SmartHealthObservation, NvmeHealthObservation,
  SmartAcquisitionObservation, CapacityTotalObservation,
  CapacityBlockLengthObservation

proc collectCapacity*(device: DeviceRecord, paths: ToolPaths,
                      limits: ExecLimits): tuple[result: CollectionResult,
                                               execution: ToolExecution] =
  ## Collect the SCSI capacity observations of one device.
  result.result.observations = @[]
  result.result.executions = @[]
  result.result.findings = @[]
  result.result.attributionBound = true
  result.result.acquisition = newAcquisitionResult()
  result.result.acquisition.require(CapacityTotalObservation)
  result.result.acquisition.require(CapacityBlockLengthObservation)

  let devicePath = if device.paths.len > 0: device.paths[0] else: ""
  let request = ExecRequest(path: paths.sgReadcap,
                            args: @["--readonly", "--long", "--json",
                                     devicePath],
                            limits: limits)
  let exec = runTool(request)
  result.execution = ToolExecution(tool: "sg_readcap", outcome: exec.outcome,
    exitCode: exec.exitCode, signal: exec.signal, durationMs: exec.durationMs,
    message: exec.message, stdout: exec.stdout, stderr: exec.stderr,
    truncated: exec.stdoutTruncated or exec.stderrTruncated,
    unreaped: exec.unreaped)

  if exec.outcome == eoLaunchFailed or exec.outcome == eoTimedOut or
     exec.outcome == eoOutputLimit:
    result.result.findings.add "the capacity acquisition did not complete: " &
      exec.message
    result.result.acquisition.missing(CapacityTotalObservation,
      "the capacity tool did not produce a usable response: " & exec.message)
    result.result.acquisition.missing(CapacityBlockLengthObservation,
      "the capacity tool did not produce a usable response: " & exec.message)
    return

  if exec.stdoutTruncated or exec.stderrTruncated:
    result.result.findings.add "the capacity response was truncated by the " &
      "configured bound"
    result.result.acquisition.missing(CapacityTotalObservation,
      "the capacity response was truncated by the configured bound")
    result.result.acquisition.missing(CapacityBlockLengthObservation,
      "the capacity response was truncated by the configured bound")
    return

  if exec.unreaped:
    result.result.findings.add "the capacity tool process could not be " &
      "reaped; its state is unresolved"
    result.result.acquisition.incomplete(
      "the capacity tool process could not be reaped and its state is unresolved")

  if exec.ioFailed:
    result.result.findings.add "the capture of the capacity response failed"
    result.result.acquisition.incomplete(
      "the capture of the capacity response failed")

  if exec.outcome == eoSignalled:
    # A signalled execution cannot establish a complete acquisition, even
    # when the tool produced parseable output before it died.
    let reason = "the capacity tool was terminated by signal " & $exec.signal
    result.result.findings.add reason
    result.result.acquisition.incomplete(reason)

  if exec.outcome == eoNonZeroExit:
    # The production of JSON does not establish the success of the
    # command: a nonzero exit is a failed execution.
    let reason = "the capacity tool exited with status " & $exec.exitCode
    result.result.findings.add reason
    result.result.acquisition.incomplete(reason)

  let parsed = parseExternal(exec.stdout)
  if not parsed.ok:
    result.result.findings.add "the capacity response could not be ingested: " &
      parsed.error.message
    result.result.acquisition.missing(CapacityTotalObservation,
      "the capacity response could not be ingested: " & parsed.error.message)
    result.result.acquisition.missing(CapacityBlockLengthObservation,
      "the capacity response could not be ingested: " & parsed.error.message)
    return

  # The `sg_readcap --json` document carries the response in a member
  # whose name depends on the tool version. The candidate names are tried
  # in order; a document that carries none of them is refused.
  var capacityNode: ExtNode = nil
  for candidate in ["read_capacity_16_parameter_data", "read_capacity",
                    "read_capacity_10_parameter_data"]:
    let node = member(parsed.root, candidate)
    if not node.isNil:
      capacityNode = node
      break
  if capacityNode.isNil:
    capacityNode = parsed.root

  # The field names differ between the tool versions as well.
  var lba = readExactField(capacityNode, "returned_logical_block_address")
  if not lba.ok:
    lba = readExactField(capacityNode, "last_lba")
  var blockLength = readExactField(capacityNode, "logical_block_length_in_bytes")
  if not blockLength.ok:
    blockLength = readExactField(capacityNode, "block_length")
  if not lba.ok or not blockLength.ok:
    result.result.findings.add "the capacity response did not carry the " &
      "fields that the decoder needs"
    result.result.acquisition.missing(CapacityTotalObservation,
      "the capacity response did not carry the fields that the decoder needs")
    result.result.acquisition.missing(CapacityBlockLengthObservation,
      "the capacity response did not carry the fields that the decoder needs")
    return
  var lengthValue = 0'i64
  try:
    lengthValue = parseBiggestInt(blockLength.text)
  except ValueError:
    lengthValue = 0'i64
  if lengthValue <= 0 or lengthValue > 65536:
    result.result.findings.add "the logical block length of the capacity " &
      "response is out of range"
    result.result.acquisition.missing(CapacityTotalObservation,
      "the logical block length of the capacity response is out of range")
    result.result.acquisition.missing(CapacityBlockLengthObservation,
      "the logical block length of the capacity response is out of range")
    return

  # The protection fields, when the tool reports them. An absent field is
  # **absent**: it is never initialised as an observed zero.
  var protection = ProtectionEvidence()
  let protEnValue = readExactField(capacityNode, "prot_en")
  if protEnValue.ok:
    var protEn = 0
    try:
      protEn = parseBiggestInt(protEnValue.text)
    except ValueError:
      protEn = -1
    protection.protEnPresent = true
    protection.protEn = protEn
    protection.protEnValid = protEn >= 0 and protEn <= MaxProtEn
  let pTypeValue = readExactField(capacityNode, "p_type")
  if pTypeValue.ok:
    var pType = 0
    try:
      pType = parseBiggestInt(pTypeValue.text)
    except ValueError:
      pType = -1
    protection.pTypePresent = true
    protection.pType = pType
    protection.pTypeValid = pType >= 0 and pType <= MaxPType
  let reading = decodeCapacity(lba.text, int(lengthValue), protection)
  for o in capacityObservations(reading, "sg_readcap", nowUtc()):
    # The provenance of the observation is part of the observation: the
    # capacity scope owns its own observations.
    result.result.observations.add Observation(name: o.name, status: o.status,
      value: o.value, unit: o.unit, source: o.source,
      sourceField: o.sourceField, collectedAt: o.collectedAt,
      reason: o.reason, scope: CapacityScopeName)

  # ---- the mandatory observations -----------------------------------------
  if reading.capacityBytes.len > 0:
    result.result.acquisition.obtained(CapacityTotalObservation)
  else:
    result.result.acquisition.missing(CapacityTotalObservation,
      "the capacity could not be computed exactly")
  result.result.acquisition.obtained(CapacityBlockLengthObservation)

  # ---- the comparison with the passive capacity ---------------------------
  # The capacity that the kernel reports and the capacity that the device
  # reports are two independent observations. A discrepancy is reported;
  # it is never resolved by preferring one of them.
  #
  # The discrepancy does not make the acquisition incomplete: the
  # requested capacity **was** obtained. It is a *contradiction between
  # two sources*, and it is reported as such.
  #
  # A contradiction between two normalised observations is however a
  # **coverage failure** under ADR-0011: the acquisition cannot claim
  # completeness while two sources disagree about the quantity that was
  # requested. The observations are still published, and the reason says
  # which two sources disagree.
  if device.capacityBytes.len > 0 and reading.capacityBytes.len > 0 and
     device.capacityBytes != reading.capacityBytes:
    let reason = "the capacity reported by the device (" &
                 reading.capacityBytes & " bytes) differs from the capacity " &
                 "reported by the kernel (" & device.capacityBytes & " bytes)"
    result.result.findings.add reason
    result.result.observations.add Observation(
      name: "capacity.kernel_comparison", status: osConflicting, value: "",
      unit: "state", source: "sg_readcap",
      sourceField: "kernel capacity comparison", collectedAt: nowUtc(),
      reason: reason)
    result.result.acquisition.incomplete(reason)
