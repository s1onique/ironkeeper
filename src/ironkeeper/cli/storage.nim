## The storage commands of the Ironkeeper command line application.
##
## Two commands are implemented:
##
## ```text
## ironkeeper inventory list [--transport <name>] [--json]
## ironkeeper device inspect --wwn <wwn> | --serial <serial> | --path <path>
##                     [--smart] [--smart-extended] [--capacity] [--allow-wake]
##                     [--evidence-dir <parent>] [--json]
## ```
##
## The passive command never opens a physical device and never runs an
## observation tool. The active command requires an **explicitly selected**
## target and an explicit `--allow-wake`, because a read-only SMART
## acquisition may wake a sleeping device.
##
## The active command acquires **independent scopes**: the core SMART
## acquisition, the optional extended SMART observations and the SCSI
## capacity acquisition. Every scope owns its own evidence, and the
## completeness of the collection is derived from the scopes that were
## actually requested.
##
## The CLI never prints an admission verdict and never prints `PASS`.

import std/[json, strutils, os]

from ironkeeper/storage/types import DeviceRecord, Inventory, Observation,
  dcPhysical, osObserved, osDerived, statusName, confidenceName, transportName
from ironkeeper/storage/sysfs import discover, defaultRoots, DiscoveryRoots
from ironkeeper/core/version import TestingBuild, BuildVariant
from ironkeeper/storage/identity import reconcile, selectDevice, Selector,
  SelectorKind, skWwn, skSerial, skPath
from ironkeeper/storage/collection import CollectionResult, ToolExecution
from ironkeeper/storage/acquisition import AcquisitionResult, newAcquisitionResult,
  asIncomplete, completenessName, completenessReason, isComplete,
  refuseAttribution, incomplete, AcquisitionGroup, newAcquisitionGroup
from ironkeeper/storage.profiles import AcquisitionScope, acsCoreSmart,
  acsCapacity, scopeName, scopeOfSmart, extendedSmartScopes, isScsiTransport
from ironkeeper/core/errors import newIrkError, EInvalidInvocation
import ironkeeper/storage/procexec as procexec
from ironkeeper/storage/procexec import ExecLimits
from ironkeeper/storage/toolpaths import defaultToolPaths
from ironkeeper/storage.scopeexecution import runScope, continuationAllowed,
  refuse, ScopeExecution
from ironkeeper/storage.documents import inventoryDocument, deviceJson,
  observationJson, executionJson, acquisitionGroupJson, nowUtc
from ironkeeper/storage/evidence import EvidenceArtifact, writeBundle
from ironkeeper/contracts/validator import newValidator, validateAgainst
from ironkeeper/contracts/schemaregistry import schemaText

type
  InventoryOptions* = object
    ## The options of `ironkeeper inventory list`.
    transport*: string
    roots*: DiscoveryRoots

  InspectOptions* = object
    ## The options of `ironkeeper device inspect`.
    selector*: Selector
    smart*: bool
    smartExtended*: bool
      ## True when the extended SMART observations were requested.
      ##
      ## The extended observations are a part of the SMART acquisition:
      ## they are never requested on their own.
    capacity*: bool
    allowWake*: bool
    evidenceDir*: string
    roots*: DiscoveryRoots
    limits*: ExecLimits

  StorageResult* = object
    ## The result of a storage command.
    document*: JsonNode
    humanLines*: seq[string]
    exitCode*: int
    evidenceDirectory*: string

const
  SysfsRootEnv* = "IRONKEEPER_SYSFS_ROOT"
    ## The environment variable through which the test harness points the
    ## discovery at a synthetic sysfs tree.
  DevRootEnv* = "IRONKEEPER_DEV_ROOT"
    ## The environment variable through which the test harness points the
    ## discovery at a synthetic device tree.
  UdevRootEnv* = "IRONKEEPER_UDEV_ROOT"
    ## The environment variable through which the test harness points the
    ## discovery at synthetic udev records.

proc requireRoots*(): DiscoveryRoots =
  ## The discovery roots of this invocation.
  ##
  ## The defaults are the real roots of a Linux host. A **test-enabled**
  ## build overrides them through the documented environment variables, so
  ## that the production code path can be exercised without a storage
  ## device. A production build does not read those variables at all: the
  ## discovery roots of a shipped binary are the real roots, and an
  ## environment variable cannot redirect them.
  let defaults = defaultRoots()
  when TestingBuild:
    let sysfs = getEnv(SysfsRootEnv)
    let dev = getEnv(DevRootEnv)
    let udev = getEnv(UdevRootEnv)
    DiscoveryRoots(
      sysfsRoot: (if sysfs.len > 0: sysfs else: defaults.sysfsRoot),
      devRoot: (if dev.len > 0: dev else: defaults.devRoot),
      udevDataDir: (if udev.len > 0: udev else: defaults.udevDataDir))
  else:
    DiscoveryRoots(sysfsRoot: defaults.sysfsRoot, devRoot: defaults.devRoot,
                   udevDataDir: defaults.udevDataDir)

proc defaultLimits*(): ExecLimits =
  ## The default execution bounds of this invocation.
  procexec.defaultLimits()

proc formatBytes(text: string): string =
  ## Render a byte count for the human-readable output.
  if text.len == 0:
    return "-"
  try:
    let value = parseBiggestInt(text)
    if value >= 1024 * 1024 * 1024:
      return $(value div (1024 * 1024 * 1024)) & " GiB"
    if value >= 1024 * 1024:
      return $(value div (1024 * 1024)) & " MiB"
    return $value & " B"
  except ValueError:
    text

proc humanInventory*(inventory: Inventory): seq[string] =
  ## Render the inventory as a compact table.
  result = @[]
  result.add "DEVICE  TRANSPORT  MODEL                     SERIAL              CAPACITY     WWN                 IDENTITY"
  for d in inventory.devices:
    if d.deviceClass != dcPhysical:
      continue
    let model = if d.model.len > 0: d.model else: "-"
    let serial = if d.serial.len > 0: d.serial else: "-"
    let wwn = if d.wwn.len > 0: d.wwn else: "-"
    result.add d.kernelName & "      " & transportName(d.transport) &
      "        " & model & "  " & serial & "  " & formatBytes(d.capacityBytes) &
      "  " & wwn & "  " & confidenceName(d.identity.confidence)
  if not inventory.complete:
    result.add "the inventory is incomplete; see the findings"

proc contractIssue(schemaName: string, document: JsonNode): string =
  ## The reason why a document does not satisfy its contract, or the
  ## empty string when it does.
  ##
  ## The documents that the application publishes are validated against
  ## the repository contracts **at the production boundary**, before they
  ## are written. A document that does not satisfy its contract is never
  ## published.
  let validator = newValidator()
  let schema = parseJson(schemaText(schemaName))
  let outcome = validateAgainst(validator, document, schema)
  if outcome.ok:
    return ""
  if outcome.error != nil:
    return outcome.error.msg
  if outcome.issues.len > 0:
    return outcome.issues[0].message
  "the document does not satisfy the " & schemaName & " contract"

proc cmdInventoryList*(options: InventoryOptions): StorageResult =
  ## `ironkeeper inventory list`
  var inventory = discover(options.roots)
  reconcile(inventory)
  if options.transport.len > 0:
    var filtered: seq[DeviceRecord] = @[]
    for d in inventory.devices:
      if transportName(d.transport) == options.transport:
        filtered.add d
    inventory.devices = filtered
  result.document = inventoryDocument(inventory)
  let issue = contractIssue("inventory", result.document)
  if issue.len > 0:
    raise newException(ValueError,
      "the inventory document does not satisfy its contract: " & issue)
  result.humanLines = humanInventory(inventory)
  result.exitCode = 0

proc mergeAcquisition(target: var AcquisitionResult, source: AcquisitionResult) =
  ## Merge the coverage of one scope into the coverage of the whole
  ## collection.
  ##
  ## The merged coverage is incomplete when **any** of the merged scopes
  ## is incomplete. A scope that was not requested is never merged: an
  ## operation that was not requested is not a failed operation.
  if not isComplete(source):
    target.state = asIncomplete
  for m in source.mandatory:
    var found = false
    for i in 0 ..< target.mandatory.len:
      if target.mandatory[i].name == m.name:
        found = true
        if not m.obtained:
          target.mandatory[i].obtained = false
          target.mandatory[i].reason = m.reason
        break
    if not found:
      target.mandatory.add m
  for r in source.reasons:
    if r notin target.reasons:
      target.reasons.add r

proc requestedScopes*(options: InspectOptions): seq[AcquisitionScope] =
  ## The scopes that the operator requested.
  ##
  ## The extended SMART observations are a part of the SMART
  ## acquisition: they are never requested on their own.
  result = @[]
  if options.smart:
    result.add acsCoreSmart
    if options.smartExtended:
      for s in extendedSmartScopes():
        result.add scopeOfSmart(s)
  if options.capacity:
    result.add acsCapacity

proc allScopes*(): seq[AcquisitionScope] =
  ## Every scope that Ironkeeper supports, in the order of the
  ## acquisition.
  result = @[acsCoreSmart]
  for s in extendedSmartScopes():
    result.add scopeOfSmart(s)
  result.add acsCapacity

proc cmdDeviceInspect*(options: InspectOptions): StorageResult =
  ## `ironkeeper device inspect`
  ##
  ## The passive part always runs. The active part runs only when it was
  ## explicitly requested, and only against an unambiguous target.
  ##
  ## Every scope is acquired independently: the scope owns its
  ## observations, its evidence and its completeness. A scope that was
  ## not requested is reported as such and is never a failed scope.
  var inventory = discover(options.roots)
  reconcile(inventory)

  let selection = selectDevice(inventory, options.selector)
  if not selection.ok:
    raise newException(ValueError, selection.message)

  let device = selection.device

  # The extended observations are the extended log pages of a SAS or a
  # SCSI device. The option is refused **before** any backend
  # invocation when the selected device cannot provide them: an ATA or
  # an NVMe device keeps its ordinary core behaviour, and the refusal
  # never reaches a tool.
  if options.smartExtended and not isScsiTransport(device.transport):
    raise newIrkError(EInvalidInvocation,
      "the extended SMART observations require a SAS or a SCSI device; " &
      "the transport of " & device.kernelName & " is " &
      transportName(device.transport))

  var observations: seq[Observation] = @[]
  var executions: seq[ToolExecution] = @[]
  var findings: seq[string] = @[]
  var artifacts: seq[EvidenceArtifact] = @[]
  var groups: seq[AcquisitionGroup] = @[]
  var attributionBound = true
  var attributionReason = ""
  var acquisition = newAcquisitionResult()
  # The **single** continuation condition of this collection. Every
  # condition that prevents a further active command refuses it, so that
  # no later backend invocation can follow a refused attribution.
  var continuation = continuationAllowed()

  let paths = defaultToolPaths()
  let requested = requestedScopes(options)

  for scope in allScopes():
    let isRequested = scope in requested
    var scopeResult: ScopeExecution
    if isRequested and continuation.allowed:
      scopeResult = runScope(device, options.roots, paths, options.limits,
                             scope, true, continuation)
    elif isRequested:
      # The continuation was refused: the scope is **not** invoked, and
      # the reason of the refusal is the reason of the scope.
      scopeResult = ScopeExecution(
        group: newAcquisitionGroup(scopeName(scope)),
        attributionBound: false, attributionReason: continuation.reason)
      scopeResult.group.requested = true
      scopeResult.group.state = asIncomplete
      scopeResult.group.reasons.add continuation.reason
      scopeResult.group.attribution = "refused"
      scopeResult.findings.add continuation.reason
      scopeResult.acquisition.incomplete(continuation.reason)
    else:
      scopeResult = ScopeExecution(group: newAcquisitionGroup(scopeName(scope)))
      scopeResult.attributionBound = true
    for o in scopeResult.observations:
      observations.add o
    for f in scopeResult.findings:
      findings.add f
    for e in scopeResult.executions:
      executions.add e
    for a in scopeResult.artifacts:
      artifacts.add a
    if scopeResult.group.requested and not scopeResult.attributionBound:
      attributionBound = false
      if scopeResult.attributionReason.len > 0:
        attributionReason = scopeResult.attributionReason
    groups.add scopeResult.group
    if scopeResult.group.requested:
      mergeAcquisition(acquisition, scopeResult.acquisition)

  # ---- the document --------------------------------------------------------
  var document = newJObject()
  document["schema_version"] = newJInt(1)
  document["generated_at"] = newJString(nowUtc())
  document["device"] = deviceJson(device, withSchemaVersion = false)
  var observationArray = newJArray()
  for o in observations:
    observationArray.add observationJson(o)
  document["observations"] = observationArray
  var executionArray = newJArray()
  for e in executions:
    executionArray.add executionJson(e.tool, e.outcome, e.exitCode, e.signal,
                                      e.durationMs, e.message)
  document["executions"] = executionArray
  var groupArray = newJArray()
  for g in groups:
    groupArray.add acquisitionGroupJson(g)
  document["acquisition_groups"] = groupArray
  var attribution = newJObject()
  attribution["status"] = newJString(if attributionBound: "bound" else: "refused")
  if attributionReason.len > 0:
    attribution["reason"] = newJString(attributionReason)
  document["attribution"] = attribution
  var completeness = newJObject()
  completeness["status"] = newJString(completenessName(acquisition.state))
  let completenessText = completenessReason(acquisition)
  if completenessText.len > 0:
    completeness["reason"] = newJString(completenessText)
  document["completeness"] = completeness
  if findings.len > 0:
    var findingArray = newJArray()
    for f in findings:
      findingArray.add newJString(f)
    document["findings"] = findingArray

  result.document = document
  # The observation document is validated against its contract **before**
  # it is published, so that an invalid document never reaches the
  # operator or the evidence bundle.
  let issue = contractIssue("observation", document)
  if issue.len > 0:
    raise newException(ValueError,
      "the observation document does not satisfy its contract: " & issue)
  # The exit status follows the authoritative completeness, not the mere
  # presence of an execution record.
  result.exitCode = (if isComplete(acquisition): 0 else: 3)

  result.humanLines = @[]
  result.humanLines.add "device: " & device.kernelName
  result.humanLines.add "transport: " & transportName(device.transport)
  result.humanLines.add "model: " & (if device.model.len > 0: device.model else: "-")
  result.humanLines.add "serial: " & (if device.serial.len > 0: device.serial else: "-")
  result.humanLines.add "wwn: " & (if device.wwn.len > 0: device.wwn else: "-")
  result.humanLines.add "capacity: " & formatBytes(device.capacityBytes)
  result.humanLines.add "identity: " & confidenceName(device.identity.confidence)
  result.humanLines.add "completeness: " & completenessName(acquisition.state)
  if completenessText.len > 0:
    result.humanLines.add "completeness reason: " & completenessText
  for g in groups:
    if not g.requested:
      continue
    result.humanLines.add "acquisition " & g.scope & ": " &
      completenessName(g.state) &
      (if g.command.len > 0: " (" & g.command & ")" else: "") &
      (if g.observationCount > 0: ", " & $g.observationCount & " observations" else: "")
  for o in observations:
    if o.status == osObserved or o.status == osDerived:
      result.humanLines.add o.name & ": " & o.value &
        (if o.unit.len > 0: " " & o.unit else: "")
    else:
      result.humanLines.add o.name & ": " & statusName(o.status) &
        (if o.reason.len > 0: " (" & o.reason & ")" else: "")
  for f in findings:
    result.humanLines.add "finding: " & f

  # ---- the evidence bundle -------------------------------------------------
  if options.evidenceDir.len > 0:
    artifacts.add EvidenceArtifact(name: "observation.json",
      content: document.pretty(2) & "\n", kind: "normalized_document")
    let bundle = writeBundle(options.evidenceDir, nowUtc(), device, artifacts,
                              document, attributionBound, attributionReason,
                              completenessName(acquisition.state),
                              completenessText)
    result.evidenceDirectory = bundle.directory
    result.humanLines.add "evidence: " & bundle.directory
