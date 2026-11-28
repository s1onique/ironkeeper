## The SMART acquisition of one explicitly selected device.
##
## ## What it does
##
## The collector executes the command of **one** scope, preserves the
## complete raw response of the tool, normalises the response into typed
## observations and refuses the attribution of the observations when the
## identity of the device changed during the collection.
##
## The scopes are independent of each other: the collector of the core
## scope knows nothing about the extended scopes, and a failed extended
## scope never removes the observations of the core scope. The
## completeness of a scope is derived from the scope that was requested.
##
## ## What it never does
##
## It never starts, stops or aborts a self-test, never scans a surface,
## never writes to a device, never resets a PHY counter and never changes
## a power state. The tools it runs are read-only by construction, and
## the arguments are fixed by the profile of the scope.

import std/strutils

from ironkeeper/storage/types import DeviceRecord, Observation, ExecOutcome,
  eoLaunchFailed, eoTimedOut, eoOutputLimit, eoSignalled, eoNonZeroExit,
  eoSucceeded, osObserved, osDerived, osUnavailable, osUnsupported, osConflicting
from ironkeeper/storage/procexec import ExecRequest, ExecLimits, runTool
from ironkeeper/storage/toolpaths import ToolPaths
from ironkeeper/storage/externaljson import parseExternal, ExtNode, member,
  ekArray, ekNumber, ekString
from ironkeeper/storage/smartfields import readExactField, ExactValue
from ironkeeper/storage/smartnorm import normalizeSmart, normalizeExtended,
  originalOutputText, originalOutputLines, spNvme
from ironkeeper/storage/smartstatus import decodeSmartExit, exitBitObservations
from ironkeeper/storage/toolidentity import reconcileReportedIdentity
from ironkeeper/storage/acquisition import newAcquisitionResult, require,
  missing, obtained, incomplete, unsupported, refuseAttribution, asUnsupported
from ironkeeper/storage/collection import CollectionResult, ToolExecution,
  SmartHealthObservation, NvmeHealthObservation, SmartAcquisitionObservation,
  PendingDefectCountObservation, BackgroundScanObservation,
  SasPhyCountersObservation, SasPhyCounterSuffixes
from ironkeeper/storage/profiles import SmartScope, ssCoreSmart, ssExtendedBackground,
  ssExtendedSasPhy, ssExtendedDefects, smartctlArguments, isScsiTransport,
  unsupportedMarker, scopeObservationName, scopeName, scopeOfSmart
from ironkeeper/storage/documents import nowUtc

const
  ExtendedAcquisitionObservation* = "smart.extended.acquisition"
    ## The observation that reports a failed extended acquisition.

proc scopeMandatoryObservation*(scope: SmartScope): string =
  ## The name of the mandatory observation of a scope.
  ##
  ## The core scope has **no** single mandatory observation: its
  ## mandatory observation depends on the protocol of the device, and it
  ## is declared by the collector itself. Every extended scope requests
  ## exactly one quantity, and that quantity is the mandatory
  ## observation of the scope.
  case scope
  of ssCoreSmart: ""
  of ssExtendedBackground: BackgroundScanObservation
  of ssExtendedSasPhy: SasPhyCountersObservation
  of ssExtendedDefects: PendingDefectCountObservation

proc scopeCoverageSatisfied*(scope: SmartScope,
                             observations: seq[Observation]): bool =
  ## True when the scope obtained the quantity that it requested.
  ##
  ## The coverage is a **scope-specific predicate**, never a test on the
  ## length of the observation sequence: a scope that produced an
  ## unavailable or an invalid observation of its quantity has not
  ## obtained that quantity.
  case scope
  of ssCoreSmart:
    # The core scope declares its own mandatory observation, which
    # depends on the protocol of the device.
    return true
  of ssExtendedBackground:
    for o in observations:
      if o.name == BackgroundScanObservation and
         (o.status == osObserved or o.status == osDerived):
        return true
    return false
  of ssExtendedDefects:
    # The **pending** defect count is the quantity of the scope. The
    # grown defect count is a different quantity, and it never satisfies
    # this coverage.
    for o in observations:
      if o.name == PendingDefectCountObservation and
         (o.status == osObserved or o.status == osDerived):
        return true
    return false
  of ssExtendedSasPhy:
    # The counters of the PHYs are the quantity of the scope. A PHY
    # object that carries the identity of a PHY but none of its counters
    # has not obtained a counter.
    for o in observations:
      if o.status != osObserved and o.status != osDerived:
        continue
      for suffix in SasPhyCounterSuffixes:
        if o.name.endsWith(suffix):
          return true
    return false

proc failScope(result: var CollectionResult, failureObservation: string,
               scope: SmartScope, reason: string) =
  ## Record that a scope did not produce a usable response.
  ##
  ## The core scope has a mandatory observation that names the failure;
  ## an extended scope has the mandatory observation of **its** scope,
  ## and the coverage of that scope is incomplete instead.
  result.findings.add reason
  result.observations.add Observation(
    name: failureObservation, status: osUnavailable, value: "",
    unit: "state", source: "smartctl", sourceField: "process outcome",
    collectedAt: nowUtc(), reason: reason)
  if scope == ssCoreSmart:
    result.acquisition.require(SmartAcquisitionObservation)
    result.acquisition.missing(SmartAcquisitionObservation, reason)
  else:
    let mandatory = scopeMandatoryObservation(scope)
    result.acquisition.require(mandatory)
    result.acquisition.missing(mandatory, reason)

proc collectSmartScopeInner(device: DeviceRecord, paths: ToolPaths,
                             limits: ExecLimits,
                             scope: SmartScope): tuple[result: CollectionResult,
                                                     execution: ToolExecution] =
  ## Collect the SMART observations of one scope of one device.
  ##
  ## The exit status is decoded as a bitmask and is preserved as an
  ## observation of its own. A nonzero status does not discard the
  ## observations that the document contains, and it does not establish a
  ## complete acquisition either: a status that reports a failing device
  ## is a **device-reported health observation**, while a status that
  ## reports a failed command is a coverage failure.
  result.result.observations = @[]
  result.result.executions = @[]
  result.result.findings = @[]
  result.result.attributionBound = true
  result.result.acquisition = newAcquisitionResult()

  let devicePath = if device.paths.len > 0: device.paths[0] else: ""
  # The invocation is fixed by the profile of the scope. There is no way
  # to pass an arbitrary argument to the tool.
  let args = smartctlArguments(scope, devicePath,
                               isScsiTransport(device.transport))
  let request = ExecRequest(path: paths.smartctl, args: args, limits: limits)
  let exec = runTool(request)
  result.execution = ToolExecution(tool: "smartctl", outcome: exec.outcome,
    exitCode: exec.exitCode, signal: exec.signal, durationMs: exec.durationMs,
    message: exec.message, stdout: exec.stdout, stderr: exec.stderr,
    truncated: exec.stdoutTruncated or exec.stderrTruncated,
    unreaped: exec.unreaped)

  let isCore = scope == ssCoreSmart
  let failureObservation = if isCore: SmartAcquisitionObservation
                           else: ExtendedAcquisitionObservation

  # ---- the exit status is an observation in its own right ------------------
  # A status that no process produced carries no bits: it is never decoded
  # as an observed bitmask.
  let bits = decodeSmartExit(exec.exitCode)
  for o in exitBitObservations(bits, "smartctl", nowUtc()):
    result.result.observations.add o

  if exec.outcome == eoLaunchFailed or exec.outcome == eoTimedOut or
     exec.outcome == eoOutputLimit:
    let reason = "the SMART acquisition of the scope did not complete: " &
                 exec.message
    failScope(result.result, failureObservation, scope, reason)
    return

  if exec.stdoutTruncated or exec.stderrTruncated:
    let reason = "the SMART response was truncated by the configured bound"
    failScope(result.result, failureObservation, scope, reason)
    return

  if exec.unreaped:
    result.result.findings.add "the SMART tool process could not be reaped; " &
      "its state is unresolved"
    result.result.acquisition.incomplete(
      "the SMART tool process could not be reaped and its state is unresolved")

  if exec.outcome == eoSignalled:
    # A signalled execution cannot establish a complete acquisition, even
    # when the tool produced parseable output before it died.
    let reason = "the SMART tool was terminated by signal " & $exec.signal
    result.result.findings.add reason
    result.result.acquisition.incomplete(reason)

  if exec.ioFailed:
    # A failed capture is never a complete capture: the bytes that were
    # read are preserved, but the coverage of the operation is broken.
    result.result.findings.add "the capture of the SMART response failed"
    result.result.acquisition.incomplete(
      "the capture of the SMART response failed")

  let parsed = parseExternal(exec.stdout)
  if not parsed.ok:
    # The raw response is retained as evidence, but it is **not**
    # represented as successfully normalised telemetry.
    failScope(result.result, failureObservation, scope,
              "the SMART response could not be ingested: " &
              parsed.error.message)
    return

  # The tool identity comes from the document itself, so the recorded
  # version is the version that produced *this* response.
  let toolNode = member(parsed.root, "smartctl")
  if not toolNode.isNil:
    let version = member(toolNode, "version")
    if not version.isNil and version.kind == ekArray:
      var parts: seq[string] = @[]
      for v in version.items:
        if v.kind == ekNumber:
          parts.add v.str
      if parts.len > 0:
        result.execution.tool = "smartctl " & parts.join(".")
    let revision = member(toolNode, "svn_revision")
    if not revision.isNil and revision.kind == ekString:
      result.execution.tool.add " (r" & revision.str.strip() & ")"

  # ---- the identity the tool observed -------------------------------------
  # The identifiers that the tool reports are an **independent**
  # observation of the identity, and they are reconciled against the
  # identity of the selected device. A contradiction means that the
  # response describes a **different** device, so the evidence is
  # unbound. A serial number that agrees does not rescue a persistent
  # identifier that disagrees.
  for contradiction in reconcileReportedIdentity(device, parsed.root):
    result.result.findings.add contradiction.reason
    result.result.attributionBound = false
    result.result.attributionReason = contradiction.reason
    result.result.acquisition.refuseAttribution(contradiction.reason)

  # ---- the original textual output of the tool ----------------------------
  # The document keeps the lines that the tool printed. They are the
  # source of the quantities that the structured part of the document
  # does not carry.
  let outputText = originalOutputText(parsed.root)
  let originalText = if outputText.len > 0: outputText else: exec.stdout

  # ---- the capability of the device ---------------------------------------
  # An unsupported capability is only ever reported with **positive
  # evidence**: the exact line that the tool prints when the device does
  # not support the requested log. A nonzero exit status is never such
  # an evidence.
  #
  # The evidence is an **exact recognized line** of the original textual
  # output of the tool. A substring of the serialised JSON document is
  # never such an evidence: the document repeats the line of the tool
  # inside a string, and the repetition of a line is not a second
  # observation of it.
  #
  # The classification itself is applied at the **end** of the
  # acquisition: an unsupported capability never overwrites a failed
  # capture, an unresolved execution, a refused attribution, a
  # contradiction or a failed execution.
  var unsupportedEvidence = ""
  let marker = unsupportedMarker(scope)
  if not isCore and marker.len > 0 and exec.outcome == eoSucceeded:
    for line in originalOutputLines(parsed.root):
      if line.strip() == marker:
        unsupportedEvidence = marker
        break

  let normalized =
    if isCore: normalizeSmart(parsed.root, "smartctl", nowUtc(), originalText)
    else: normalizeExtended(parsed.root, scope, "smartctl", nowUtc())
  for o in normalized.observations:
    result.result.observations.add o
  for f in normalized.findings:
    result.result.findings.add f
  # A **contradictory** normalised observation - two representations of
  # the same quantity that disagree - is a coverage failure under
  # ADR-0011: the acquisition cannot claim completeness while the
  # evidence contradicts itself. The observations are still published,
  # and the reason says which quantity contradicts itself.
  for o in normalized.observations:
    if o.status == osConflicting:
      result.result.acquisition.incomplete(o.reason)

  # ---- the coverage of an extended scope -----------------------------------
  # An extended scope requests one extended quantity. A scope that
  # produced **no** observation has not obtained the quantity that it
  # requested, so it does not claim a complete coverage: the failure is
  # closed. A scope whose capability the device does not support is
  # reported as unsupported and keeps its own state.
  if not isCore and normalized.observations.len == 0 and
     result.result.acquisition.state != asUnsupported:
    let reason = "the scope produced no observation of the requested quantity"
    result.result.findings.add reason
    result.result.acquisition.incomplete(reason)

  # ---- the exit status of the process --------------------------------------
  # A nonzero status is a **bitmask**, not a Boolean. A status that carries
  # only the failing-status bit is a device-reported health observation and
  # does not break the coverage. A status that carries any other bit
  # reports that a command failed, and a failed command is a coverage
  # failure.
  if exec.outcome == eoNonZeroExit:
    # Only the bits 0 to 2 concern the **acquisition**: the command line
    # did not parse, the device could not be opened or identified, or a
    # device command failed. The bits 3 to 7 concern the **health** of
    # the device and its **history**.
    #
    # A health-only status therefore never breaks the coverage of the
    # acquisition: a failing disk is a device-reported health
    # observation, and it may accompany a complete acquisition. The raw
    # bitmask is preserved as an observation of its own.
    let acquisitionFailureBit = bits.commandLine or bits.deviceOpen or
                                bits.commandFailed
    if acquisitionFailureBit:
      let reason = "the SMART tool exited with status " & $exec.exitCode &
        ", which reports that a command failed"
      result.result.findings.add reason
      result.result.acquisition.incomplete(reason)
    else:
      # The status reports health and history only. It is recorded as
      # such, and the coverage of the acquisition is not affected.
      let healthOnly = bits.failingStatus or bits.prefailThreshold or
                       bits.historicalThreshold or bits.errorLog or
                       bits.selfTestLog
      if healthOnly:
        result.result.findings.add "the SMART tool exited with status " &
          $exec.exitCode & ", which reports the health or the history of " &
          "the device and not a failed acquisition"

  # ---- the coverage of an extended scope -----------------------------------
  # An extended scope requests exactly one quantity, and the coverage of
  # the scope is that quantity. The coverage is decided by a
  # **scope-specific predicate** and never by the length of the
  # normalised observation sequence: an unavailable, an invalid or a
  # conflicting observation of the requested quantity is not an
  # observation of it.
  #
  # A scope whose capability the device does not support is not
  # incomplete: it is unsupported, and that classification is applied at
  # the end of the acquisition.
  if not isCore and unsupportedEvidence.len == 0:
    let mandatory = scopeMandatoryObservation(scope)
    result.result.acquisition.require(mandatory)
    if scopeCoverageSatisfied(scope, normalized.observations):
      result.result.acquisition.obtained(mandatory)
    else:
      result.result.acquisition.missing(mandatory,
        "the scope did not obtain the quantity that it requested: " &
        mandatory)

  # ---- the mandatory observation ------------------------------------------
  # The mandatory health observation depends on the protocol: an ATA or
  # SCSI device reports its health through `smart_status.passed`, and an
  # NVMe namespace reports it through the critical warning of the health
  # log. The observation is **obtained** when the device reported it -
  # including when the device reported it as unhealthy. A failing disk
  # is a complete acquisition.
  #
  # An extended scope has no mandatory health observation: it asks for
  # one extended quantity, and its coverage is the outcome of its own
  # invocation.
  if isCore:
    let mandatoryHealth =
      if normalized.protocol == spNvme: NvmeHealthObservation
      else: SmartHealthObservation
    result.result.acquisition.require(mandatoryHealth)
    var healthSeen = false
    for o in normalized.observations:
      if o.name == mandatoryHealth and o.status == osObserved:
        healthSeen = true
    if healthSeen:
      result.result.acquisition.obtained(mandatoryHealth)
    else:
      result.result.acquisition.missing(mandatoryHealth,
        "the SMART response did not carry a device-reported health status")

  # ---- the exit status that the document itself carries -------------------
  # The `smartctl` document carries the exit status of the tool in its
  # `smartctl.exit_status` member.
  var embedded = ExactValue(ok: false, text: "", status: osUnavailable,
                             reason: "the document did not carry an exit status")
  let smartctlMember = member(parsed.root, "smartctl")
  if not smartctlMember.isNil:
    embedded = readExactField(smartctlMember, "exit_status")
  if embedded.ok and embedded.text != $exec.exitCode:
    let reason = "the exit status in the SMART document (" & embedded.text &
                 ") contradicts the exit status of the process (" &
                 $exec.exitCode & ")"
    result.result.findings.add reason
    result.result.observations.add Observation(
      name: "smart.exit_status_consistency", status: osObserved,
      value: "conflicting", unit: "state", source: "smartctl",
      sourceField: "smartctl_exit_status", collectedAt: nowUtc(),
      reason: "the document and the process disagree about the exit status")
    result.result.acquisition.incomplete(reason)

  # ---- the classification of an unsupported capability ----------------------
  # The classification is applied **last**, so that it never overwrites
  # a failure that the acquisition has already recorded. A scope that
  # failed a capture, whose execution is unresolved, whose attribution
  # was refused, whose observations contradict each other or whose
  # execution failed keeps that failure: an unsupported capability does
  # not hide it.
  if unsupportedEvidence.len > 0 and not result.result.acquisition.sticky:
    let reason = "the device does not support the requested observation: " &
                  unsupportedEvidence
    result.result.findings.add reason
    result.result.observations.add Observation(
      name: scopeObservationName(scope), status: osUnsupported, value: "",
      unit: "state", source: "smartctl", sourceField: "tool output",
      collectedAt: nowUtc(), reason: reason)
    result.result.acquisition.unsupported(reason)

proc collectSmartScope*(device: DeviceRecord, paths: ToolPaths,
                         limits: ExecLimits,
                         scope: SmartScope): tuple[result: CollectionResult,
                                                 execution: ToolExecution] =
  ## Collect the SMART observations of one scope of one device.
  ##
  ## Every observation that the scope produced carries the scope that
  ## produced it: the provenance of an observation is part of the
  ## observation, and two scopes that report observations of the same
  ## name are told apart by it.
  result = collectSmartScopeInner(device, paths, limits, scope)
  for o in result.result.observations.mitems:
    o.scope = scopeName(scopeOfSmart(scope))

proc collectSmart*(device: DeviceRecord, paths: ToolPaths,
                   limits: ExecLimits): tuple[result: CollectionResult,
                                             execution: ToolExecution] =
  ## Collect the core SMART observations of one device.
  collectSmartScope(device, paths, limits, ssCoreSmart)
