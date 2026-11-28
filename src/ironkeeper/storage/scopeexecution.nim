## The execution of one acquisition scope of one selected device.
##
## ## What it does
##
## The module owns the **identity authority around a backend
## invocation**: the identity of the selected device is captured before
## the invocation and again after it, and every condition that prevents
## a further active command refuses the continuation.
##
## It also owns the **evidence ownership** of a scope: every scope has
## its own artefacts, and the evidence of one scope never overwrites the
## evidence of another scope.
##
## ## The rules
##
##   * A device that disappeared, a device whose identity changed and a
##     rediscovery that did not complete all **refuse** the attribution.
##   * A contradictory tool-reported identity refuses the continuation.
##   * An unresolved process refuses the continuation.
##   * A scope that was not requested is never invoked, and a scope that
##     was not requested is never a failed scope.
##   * A failed scope never removes the observations of another scope.

import std/strutils

from ironkeeper/storage/types import DeviceRecord, Observation, ExecOutcome,
  outcomeName
from ironkeeper/storage/sysfs import discover, DiscoveryRoots
from ironkeeper/storage/identity import reconcile, identityFingerprint
from ironkeeper/storage/procexec import ExecLimits
from ironkeeper/storage/toolpaths import ToolPaths
from ironkeeper/storage/collection import CollectionResult, ToolExecution
from ironkeeper/storage.acquisition import AcquisitionGroup, newAcquisitionGroup,
  AcquisitionResult, AcquisitionState, asIncomplete, mergeGroup,
  refuseAttribution
from ironkeeper/storage.collect import collectSmartScope, collectCapacity
from ironkeeper/storage.profiles import AcquisitionScope, SmartScope,
  scopeName, smartScopeOf, smartctlArguments, isScsiTransport, artifactStem,
  commandText
from ironkeeper/storage.evidence import EvidenceArtifact

type
  IdentityCheck* = enum
    ## The result of one identity check around a backend invocation.
    icUnchanged
      ## The device is still there and its identity is unchanged.
    icChanged
      ## The device is still there, but its identity changed.
    icMissing
      ## The device is gone.
    icIncomplete
      ## The rediscovery did not complete, so the identity could not be
      ## established as unchanged.

  Continuation* = object
    ## The single authoritative continuation condition of a collection.
    ##
    ## The condition is **one** decision, not a set of independent flags.
    ## Every condition that prevents a further active command sets the
    ## same field, so that a refused attribution, a changed device, an
    ## incomplete rediscovery, an unresolved process and a contradictory
    ## tool-reported identity all have the **same** effect: no further
    ## backend invocation follows.
    allowed*: bool
    reason*: string
      ## Why the continuation was refused. Empty when it was allowed.

  ScopeExecution* = object
    ## The result of one acquisition scope.
    observations*: seq[Observation]
    executions*: seq[ToolExecution]
    findings*: seq[string]
    group*: AcquisitionGroup
      ## The authoritative record of the scope.
    acquisition*: AcquisitionResult
      ## The coverage of the scope.
    artifacts*: seq[EvidenceArtifact]
      ## The evidence of the scope.
    attributionBound*: bool
    attributionReason*: string

proc continuationAllowed*(): Continuation =
  ## The initial continuation state: the collection may proceed.
  Continuation(allowed: true, reason: "")

proc refuse*(continuation: var Continuation, reason: string) =
  ## Refuse the continuation.
  ##
  ## The first reason is kept: it is the condition that stopped the
  ## collection, and the later ones are consequences of it.
  if continuation.allowed:
    continuation.allowed = false
    continuation.reason = reason

proc checkIdentity*(roots: DiscoveryRoots, device: DeviceRecord): IdentityCheck =
  ## Check that the selected device is still the same device.
  ##
  ## The rediscovery is **not** allowed to default to the original device:
  ## a device that disappeared must be reported as missing, and a
  ## rediscovery that did not complete must be reported as incomplete.
  ## Neither may be reported as "unchanged".
  var inventory = discover(roots)
  if not inventory.complete:
    return icIncomplete
  var found = false
  var current: DeviceRecord
  for d in inventory.devices:
    if d.kernelName == device.kernelName:
      current = d
      found = true
      break
  if not found:
    return icMissing
  reconcile(inventory)
  for d in inventory.devices:
    if d.kernelName == device.kernelName:
      current = d
      break
  if identityFingerprint(current) != identityFingerprint(device):
    return icChanged
  icUnchanged

proc attributionReasonFor*(check: IdentityCheck, device: DeviceRecord): string =
  ## The reason why the attribution of a collection was refused.
  case check
  of icUnchanged: ""
  of icChanged:
    "the identity of " & device.kernelName & " changed during the " &
    "collection; the observations are retained as unbound evidence"
  of icMissing:
    "the device " & device.kernelName & " disappeared during the " &
    "collection; the observations are retained as unbound evidence"
  of icIncomplete:
    "the rediscovery of " & device.kernelName & " did not complete, so the " &
    "identity could not be established as unchanged; the observations are " &
    "retained as unbound evidence"

proc runScope*(device: DeviceRecord, roots: DiscoveryRoots, paths: ToolPaths,
                limits: ExecLimits, scope: AcquisitionScope,
                requested: bool,
                continuation: var Continuation): ScopeExecution =
  ## Run one acquisition scope of one selected device.
  ##
  ## The scope is invoked only when it was requested and only when the
  ## continuation is still allowed. Every backend invocation is surrounded
  ## by an identity check.
  result.group = newAcquisitionGroup(scopeName(scope))
  result.group.requested = requested
  result.attributionBound = true
  if not requested:
    # An operation that was not requested is never a failed operation.
    return

  let pre = checkIdentity(roots, device)
  if pre != icUnchanged:
    let reason = attributionReasonFor(pre, device)
    result.attributionBound = false
    result.attributionReason = reason
    result.findings.add reason
    result.group.state = asIncomplete
    result.group.reasons.add reason
    result.group.attribution = "refused"
    result.acquisition.refuseAttribution(reason)
    continuation.refuse(reason)
    return

  let devicePath = if device.paths.len > 0: device.paths[0] else: ""
  var collected: CollectionResult
  var execution: ToolExecution
  var command = ""
  var toolName = ""
  if scope == acsCapacity:
    command = commandText("sg_readcap",
                          @["--readonly", "--long", "--json", devicePath])
    toolName = "sg_readcap"
    let capacity = collectCapacity(device, paths, limits)
    collected = capacity.result
    execution = capacity.execution
  else:
    command = commandText("smartctl",
                          smartctlArguments(smartScopeOf(scope), devicePath,
                                            isScsiTransport(device.transport)))
    toolName = "smartctl"
    let smart = collectSmartScope(device, paths, limits, smartScopeOf(scope))
    collected = smart.result
    execution = smart.execution

  result.observations = collected.observations
  result.findings = collected.findings
  result.acquisition = collected.acquisition
  result.executions.add execution
  result.group.invoked = true
  result.group.command = command
  result.group.outcome = outcomeName(execution.outcome)
  result.group.exitStatus = execution.exitCode
  result.group.exitStatusPresent = true
  result.group.state = collected.acquisition.state
  result.group.observationCount = collected.observations.len
  for r in collected.acquisition.reasons:
    result.group.reasons.add r
  for f in collected.findings:
    result.group.findings.add f
  result.group.attribution =
    (if collected.attributionBound: "bound" else: "refused")

  # ---- the evidence of this scope -----------------------------------------
  # Every scope owns its artefacts: the evidence of one scope never
  # overwrites the evidence of another scope.
  let stem = artifactStem(scope)
  result.artifacts.add EvidenceArtifact(name: stem & ".stdout",
    content: execution.stdout, kind: "tool_stdout", tool: toolName,
    outcome: $execution.outcome, exitStatus: execution.exitCode,
    note: (if execution.truncated: "the output was truncated by the " &
      "configured bound" else: ""))
  result.artifacts.add EvidenceArtifact(name: stem & ".stderr",
    content: execution.stderr, kind: "tool_stderr", tool: toolName,
    outcome: $execution.outcome, exitStatus: execution.exitCode)
  result.group.evidence.add stem & ".stdout"
  result.group.evidence.add stem & ".stderr"

  if not collected.attributionBound:
    result.attributionBound = false
    result.attributionReason = collected.attributionReason
    # A contradictory tool-reported identity refuses the continuation: no
    # further backend invocation may follow a refused attribution.
    continuation.refuse(collected.attributionReason)

  if execution.unreaped:
    # An unresolved process ownership refuses the continuation: the
    # previous invocation is not finished, and a second backend
    # invocation would race with it.
    continuation.refuse("the " & toolName & " process could not be reaped " &
      "and its state is unresolved")

  let post = checkIdentity(roots, device)
  if post != icUnchanged:
    let reason = attributionReasonFor(post, device)
    result.attributionBound = false
    result.attributionReason = reason
    result.findings.add reason
    result.group.state = asIncomplete
    result.group.reasons.add reason
    result.group.attribution = "refused"
    result.acquisition.refuseAttribution(reason)
    continuation.refuse(reason)
