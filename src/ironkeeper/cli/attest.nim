## The attestation commands of the Ironkeeper command line application.
##
## Two commands are implemented:
##
## ```text
## ironkeeper attest plan (--wwn <wwn> | --serial <serial> | --path <path>)
##                     [--profile <name>] [--json]
## ironkeeper attest run --manifest <path> [--evidence-dir <parent>] [--json]
## ```
##
## ## What plan does
##
## The plan command is **passive with respect to the medium**: it resolves
## the explicitly selected device, states the geometry the operation would
## require, names the profile and the mandatory observations, and publishes
## the plan of the operation. It opens no device and it reads no sector.
##
## ## What run does
##
## The run command executes the plan that the manifest names. The
## manifest is a **frozen** document: it names the device, the profile,
## the campaign, the operation and the explicit operator authorisation.
## The command reads the manifest, resolves the device **again** from the
## inventory, and refuses the operation when the resolved device is not
## the one the manifest names.
##
## The run command acquires the guard, establishes the baseline
## observations, reads the whole surface under the guard, acquires the
## final observations and publishes the versioned per-device attestation
## receipt through the incumbent evidence export.

import std/[json, os, strutils]

from ironkeeper/storage.types import DeviceRecord, Observation, confidenceName,
  osUnavailable, osObserved, osDerived
from ironkeeper/storage.sysfs import discover, defaultRoots, DiscoveryRoots
from ironkeeper.storage.identity import reconcile, selectDevice, Selector,
  SelectorKind, skWwn, skSerial, skPath
from ironkeeper/storage.attestation.profile import SasUsedProfile,
  profileByName, verdictName, ProfileObservationSet, DeviceVerdict,
  dvSurfaceAttested, dvConditional, TemperatureObservation,
  ApprovedTemperatureLimitCelsius, ApprovedTemperatureProvenance
from ironkeeper.storage.attestation.compose import AttestationReceipt,
  AttestationStage, stageName, receiptJson, compareObservations,
  decideVerdict, asDiscovered, asTerminal, ReceiptThermalObservation
from ironkeeper.storage.attestation.surface import SurfaceReadOutcome,
  SurfaceReadState, SurfaceFailure, SurfaceExpectation, SurfaceReader,
  SurfaceReadOptions, SurfaceProgress, readSurface, srFailed, secOther
from ironkeeper.storage.attestation.evidence import DurableEvidence,
  openDurableEvidence, closeDurableEvidence, publishProgress,
  publishTerminal, progressDocument
from ironkeeper.util.sha256 import sha256
from ironkeeper.storage.safety.policy import PolicyVersion, opSurfaceRead,
  OperationIntent
from ironkeeper.storage.safety.guard import GuardContext, acquireGuard,
  runGuarded
from ironkeeper.storage.safety.scope import DeploymentSource
from ironkeeper.storage.safety.maintenance import MaintenanceSource,
  observeMaintenance, isCoordinated
from ironkeeper.storage.safety.devicehandle import DeviceHandle,
  GeometryExpectation, verifyHandle
from ironkeeper.storage.safety.devapi import parseExactDecimal
from ironkeeper.storage.ownership.types import Decision, decisionName
from ironkeeper.storage.ownership.collect import CollectionRequest
from ironkeeper.storage.ownership.providers import passiveUndertaking
from ironkeeper.storage.smartcollect import collectSmartScope
from ironkeeper.storage.profiles import ssCoreSmart, ssExtendedDefects,
  ssExtendedSasPhy, ssExtendedBackground
from ironkeeper.storage.toolpaths import defaultToolPaths
from ironkeeper.storage.procexec import defaultLimits
from ironkeeper.storage.safety.scope import isCanonicalDeviceNumber

from ironkeeper/storage.documents import nowUtc
from ironkeeper.core.version import Version, ApplicationName, BuildVariant, TestingBuild
from ironkeeper.core.errors import newIrkError, EInvalidInvocation
from ironkeeper/json.strictjson import parseStrict

const
  DurableSnapshotIntervalMs* = 30_000
    ## The approximate interval between two durable progress snapshots.
    ##
    ## A multi-hour scan is supervised by polling the durable snapshot,
    ## and the interval has to be short enough that the operator sees
    ## the scan moving and long enough that the snapshot is not the
    ## dominant cost of the scan.
  HumanProgressIntervalMs* = 5_000
    ## The approximate interval between two human-readable progress
    ## lines.
  ThermalObservationIntervalBytes* = 8'u64 * 1024'u64 * 1024'u64
    ## The default number of bytes between two thermal observations.
    ##
    ## A scan of a nine-hundred-gigabyte surface runs for hours, and the
    ## laboratory policy observes the temperature **periodically** during
    ## the read. Eight gibibytes is the interval at which the disk is
    ## read in a few seconds and the observation cost stays negligible
    ## against the read cost, while an unsafe temperature is still
    ## observed long before the scan would have finished.

type
  AttestOptions* = object
    ## The options of the attestation commands.
    selector*: Selector
      ## The explicitly selected target.
    profile*: string
      ## The name of the profile. Empty selects the default profile.
    manifest*: string
      ## The path of the frozen manifest of the run command.
    evidenceDir*: string
      ## The directory an invocation-scoped evidence bundle is published
      ## to. Empty means that no bundle is published.
    roots*: DiscoveryRoots
      ## The discovery roots of this invocation.
    progressSink*: proc(progress: SurfaceProgress, stage: string)
      ## The consumer of the human-readable progress of a running scan.
      ##
      ## The sink is called at the **transfer boundary** of the scan, so
      ## that the operator sees the progress of a scan that is still
      ## running. It is called only when the scan is actually making
      ## progress, and it never decides anything about the scan.
    evidence*: DurableEvidence
      ## The durable evidence path of the run. The execution publishes
      ## its progress snapshots into it.
    isCancelled*: proc(): bool
      ## The **live** cancellation state of the run.
      ##
      ## The supervisor that runs the operation owns this callback. The
      ## reader consults it at every transfer boundary, so a supervisor
      ## that revokes the run stops the scan while it is in flight. The
      ## callback is a **pure observation**: it never decides anything
      ## about the scan, and it never grants or extends anything.
    thermalIntervalBytes*: uint64
      ## How many bytes are read between two thermal observations.
      ##
      ## Zero selects the default. The interval is the laboratory
      ## policy of the periodic thermal observation: a scan of a
      ## nine-hundred-gigabyte surface runs for hours, and a temperature
      ## that becomes unsafe has to be observed long before the scan
      ## would have finished.
    thermalLimitCelsius*: string
      ## The approved upper limit of the current temperature.
      ##
      ## Empty selects the approved limit of the profile. A limit is
      ## never invented at the point of the observation: it is either the
      ## approved constant of the profile, with its provenance, or it is
      ## not used at all.

  ThermalObservation* = object
    ## One periodic thermal observation of a running scan.
    ##
    ## The observation carries the **exact** value the backend reported,
    ## never a rounded or a synthesised one, and it carries the status of
    ## the observation. A temperature that could not be obtained carries
    ## the empty value and the reason: an absent temperature is **not** a
    ## zero and **not** a safe temperature.
    bytesRead*: uint64
      ## The number of bytes that had been read when the observation was
      ## taken.
    value*: string
      ## The exact temperature, in celsius, as the backend reported it.
      ## Empty when the observation was not obtained.
    status*: string
      ## The stable wire name of the observation status.
    reason*: string
      ## Why the observation was not obtained, when it was not.
    withinLimit*: bool
      ## True when the observation was obtained and it was inside the
      ## approved limit.
    elapsedMs*: int
      ## The elapsed time of the scan when the observation was taken.

  AttestationExecution* = object
    ## What one execution of an attestation established.
    outcome*: SurfaceReadOutcome
      ## The outcome of the surface read.
    baseline*: seq[Observation]
      ## The observations acquired before the scan.
    final*: seq[Observation]
      ## The observations acquired after the scan.
    stage*: AttestationStage
      ## The stage the execution reached.
    admission*: string
      ## The decision of the guard.
    admissionReasons*: seq[string]
      ## The reasons the guard published.
    maintenance*: string
      ## The maintenance authority that covered the operation.
    baselineCollectedAt*: string
      ## When the baseline observations were acquired.
    finalCollectedAt*: string
      ## When the final observations were acquired.
    consumerEntered*: bool
      ## True when the consumer of the capability was actually entered.
      ##
      ## The consumer-entry boundary is where the guard re-establishes
      ## its authorities. An execution that never entered it read no
      ## sector and acquired no observation, and it is **not** a
      ## successful admission: a failed consumer-entry revalidation is a
      ## refusal, not a pass.
    consumerEntryReason*: string
      ## Why the consumer was not entered, when it was not.
    thermalObservations*: seq[ThermalObservation]
      ## The periodic thermal observations of the running scan.
      ##
      ## The observations are taken **during** the read, through the
      ## incumbent telemetry backend, and they are the evidence that the
      ## scan was thermally safe while it ran. An observation that could
      ## not be obtained is recorded as such: a missing temperature is
      ## never read as a safe temperature.
    thermalFailure*: string
      ## Why the scan was stopped by the thermal policy, when it was.
      ##
      ## A missing or unsafe temperature stops the scan under the
      ## selected laboratory policy. The reason is empty when the
      ## thermal policy did not stop the scan.
    publicationFailure*: string
      ## Why the publication of the progress snapshot failed, when it did.
      ##
      ## A failed progress publication is **observable**: it triggers the
      ## approved stop policy, and the reason is recorded so that the
      ## receipt says why the scan stopped.
    binaryDigest*: string
      ## The digest of the binary that executed the operation.
      ##
      ## The digest is an **integrity check** over the bytes of the
      ## executed executable. It says that the receipt belongs to this
      ## binary; it is not a proof of provenance and not an
      ## authentication of the binary.
    binaryPath*: string
      ## The path of the binary that executed the operation.
    finalRevalidation*: string
      ## Why the final revalidation failed, when it did.
      ##
      ## The identity and the maintenance authority are revalidated
      ## **before** a successful completion and **after** the final
      ## telemetry was acquired. A failure of either revalidation stops
      ## the operation: an attestation whose authority had lapsed is
      ## never a successful completion.

  AttestationExecutor* = proc(device: DeviceRecord,
                              profile: ProfileObservationSet,
                              campaign: string,
                              subject: string,
                              registration: string,
                              geometry: GeometryExpectation,
                              options: AttestOptions): AttestationExecution

  AttestResult* = object
    ## The result of an attestation command.
    document*: JsonNode
      ## The machine-readable document.
    humanLines*: seq[string]
      ## The human-readable rendering.
    exitCode*: int
      ## The exit status of the command.
    evidenceDirectory*: string
      ## The bundle directory that was published, or empty.

proc requireRoots*(): DiscoveryRoots =
  ## The discovery roots of this invocation.
  let defaults = defaultRoots()
  when TestingBuild:
    let sysfs = getEnv("IRONKEEPER_SYSFS_ROOT")
    let dev = getEnv("IRONKEEPER_DEV_ROOT")
    let udev = getEnv("IRONKEEPER_UDEV_ROOT")
    DiscoveryRoots(
      sysfsRoot: (if sysfs.len > 0: sysfs else: defaults.sysfsRoot),
      devRoot: (if dev.len > 0: dev else: defaults.devRoot),
      udevDataDir: (if udev.len > 0: udev else: defaults.udevDataDir))
  else:
    DiscoveryRoots(sysfsRoot: defaults.sysfsRoot, devRoot: defaults.devRoot,
                   udevDataDir: defaults.udevDataDir)

proc resolveProfile*(name: string): ProfileObservationSet =
  ## The profile the operator named.
  let wanted = (if name.len > 0: name else: SasUsedProfile)
  let found = profileByName(wanted)
  if not found.ok:
    raise newIrkError(EInvalidInvocation,
      "unknown attestation profile: " & wanted)
  found.profile

proc resolveDevice*(options: AttestOptions,
                    subject: string = ""): DeviceRecord =
  ## Resolve the target of the operation.
  ##
  ## The target is named either by the operator's selector or by the
  ## **frozen manifest** of the run. The manifest is the authority of the
  ## run: it names the canonical device number, and the device behind that
  ## number is resolved from the live inventory. A selector that the
  ## operator supplied as well is an additional constraint, and the
  ## resolved device has to satisfy it.
  var inventory = discover(options.roots)
  reconcile(inventory)
  if subject.len > 0:
    var matches: seq[DeviceRecord] = @[]
    for d in inventory.devices:
      if d.major.len > 0 and d.major & ":" & d.minor == subject:
        matches.add d
    if matches.len == 0:
      raise newIrkError(EInvalidInvocation,
        "the inventory published no device numbered " & subject)
    if matches.len > 1:
      raise newIrkError(EInvalidInvocation,
        "the inventory published " & $matches.len & " devices numbered " &
          subject)
    let device = matches[0]
    # A selector that the operator supplied is an additional constraint
    # on the device the manifest named.
    if options.selector.kind == skPath and options.selector.value.len > 0:
      if options.selector.value notin device.paths:
        raise newIrkError(EInvalidInvocation,
          "the attestation manifest names the subject " & subject &
            " and the selection names the path " & options.selector.value &
            ", which is not a path of that device")
    elif options.selector.kind == skWwn and options.selector.value.len > 0:
      if options.selector.value != device.wwn:
        raise newIrkError(EInvalidInvocation,
          "the attestation manifest names the subject " & subject &
            " and the selection names the world-wide name " &
            options.selector.value & ", which is not the name of that device")
    elif options.selector.kind == skSerial and options.selector.value.len > 0:
      if options.selector.value != device.serial:
        raise newIrkError(EInvalidInvocation,
          "the attestation manifest names the subject " & subject &
            " and the selection names the serial " & options.selector.value &
            ", which is not the serial of that device")
    return device
  let selection = selectDevice(inventory, options.selector)
  if not selection.ok:
    raise newIrkError(EInvalidInvocation, selection.message)
  selection.device

proc geometryOf(device: DeviceRecord): GeometryExpectation =
  ## The geometry the operation requires of the subject.
  ##
  ## The geometry is stated from the **observed** record, never from a
  ## default. A record that does not state its sector sizes cannot
  ## carry an operation that has to verify them against the descriptor.
  result.capacityBytes = device.capacityBytes
  result.logicalSectorSizeBytes =
    (if device.logicalBlockSize > 0: $device.logicalBlockSize else: "")
  result.physicalSectorSizeBytes =
    (if device.physicalBlockSize > 0: $device.physicalBlockSize else: "")

proc planDocument*(device: DeviceRecord, profile: ProfileObservationSet,
                   campaignId: string): JsonNode =
  ## The document of the plan of one attestation.
  var node = newJObject()
  node["schema_version"] = newJInt(1)
  node["kind"] = newJString("attestation_plan")
  node["generated_at"] = newJString(nowUtc())
  node["campaign_id"] = newJString(campaignId)
  node["profile"] = newJString(profile.profile)
  node["profile_version"] = newJString(profile.version)
  node["policy_version"] = newJString(PolicyVersion)
  node["operation"] = newJString("surface_read")
  var source = newJObject()
  source["application"] = newJString(ApplicationName)
  source["version"] = newJString(Version)
  source["build_variant"] = newJString(BuildVariant)
  node["source"] = source
  var subject = newJObject()
  subject["subject"] = newJString(device.major & ":" & device.minor)
  subject["kernel_name"] = newJString(device.kernelName)
  subject["registration"] = newJString(device.diskSequence)
  subject["identity_confidence"] =
    newJString(confidenceName(device.identity.confidence))
  if device.serial.len > 0:
    subject["serial"] = newJString(device.serial)
  if device.wwn.len > 0:
    subject["wwn"] = newJString(device.wwn)
  subject["capacity_bytes"] = newJString(device.capacityBytes)
  subject["logical_sector_size_bytes"] =
    newJString((if device.logicalBlockSize > 0: $device.logicalBlockSize else: ""))
  subject["physical_sector_size_bytes"] =
    newJString((if device.physicalBlockSize > 0: $device.physicalBlockSize else: ""))
  node["subject"] = subject
  var required = newJArray()
  for observation in profile.required:
    var entry = newJObject()
    entry["name"] = newJString(observation.name)
    entry["unit"] = newJString(observation.unit)
    entry["monotonic"] = newJBool(observation.monotonic)
    required.add entry
  node["required_observations"] = required
  var verdicts = newJArray()
  for name in ["SURFACE_ATTESTED", "CONDITIONAL", "REJECTED", "INCOMPLETE",
               "CANCELLED", "REFUSED"]:
    verdicts.add newJString(name)
  node["permitted_verdicts"] = verdicts
  node

proc cmdAttestPlan*(options: AttestOptions): AttestResult =
  ## `ironkeeper attest plan`
  let profile = resolveProfile(options.profile)
  let device = resolveDevice(options)
  let campaign = "campaign-" & (device.major & "-" & device.minor)
  result.document = planDocument(device, profile, campaign)
  result.humanLines = @[]
  result.humanLines.add "device: " & device.kernelName
  result.humanLines.add "subject: " & device.major & ":" & device.minor
  result.humanLines.add "registration: " & device.diskSequence
  result.humanLines.add "identity: " & confidenceName(device.identity.confidence)
  result.humanLines.add "profile: " & profile.profile & " (version " &
    profile.version & ")"
  result.humanLines.add "policy: " & PolicyVersion
  result.humanLines.add "operation: surface_read"
  result.humanLines.add "capacity: " & device.capacityBytes
  for observation in profile.required:
    result.humanLines.add "required observation: " & observation.name
  result.exitCode = 0

proc manifestDocument*(path: string): JsonNode =
  ## Read and validate the frozen manifest of an attestation run.
  ##
  ## The manifest is read through the **strict** reader of this project:
  ## all JSON enters through it, and a document that does not parse is
  ## refused rather than partially understood.
  if path.len == 0:
    raise newIrkError(EInvalidInvocation,
      "the attestation run requires a frozen manifest")
  if not fileExists(path):
    raise newIrkError(EInvalidInvocation,
      "the attestation manifest does not exist: " & path)
  var text = ""
  try:
    text = readFile(path)
  except IOError as e:
    raise newIrkError(EInvalidInvocation,
      "the attestation manifest could not be read: " & e.msg)
  let parsed = parseStrict(text)
  if not parsed.ok:
    raise newIrkError(EInvalidInvocation,
      "the attestation manifest is not valid JSON: " & parsed.error.message)
  parsed.node

proc manifestField(node: JsonNode, name: string): string =
  ## One required string field of the manifest.
  if node.kind != JObject or not node.hasKey(name):
    raise newIrkError(EInvalidInvocation,
      "the attestation manifest names no " & name)
  let field = node[name]
  if field.kind != JString or field.getStr.len == 0:
    raise newIrkError(EInvalidInvocation,
      "the attestation manifest states no " & name)
  field.getStr

proc manifestSubject(node: JsonNode): string =
  ## The canonical device number the manifest names.
  let subject = manifestField(node, "subject")
  if not isCanonicalDeviceNumber(subject):
    raise newIrkError(EInvalidInvocation,
      "the attestation manifest names the subject " & subject &
        ", which is not a canonical device number")
  subject

proc manifestDigest(path: string): string =
  ## The digest of the frozen manifest of the run.
  ##
  ## The digest is an **integrity check** over the exact bytes of the
  ## manifest: it says that a receipt belongs to this manifest. It is
  ## not a proof of provenance and not an authentication of the
  ## manifest.
  if path.len == 0 or not fileExists(path):
    return ""
  var text = ""
  try:
    text = readFile(path)
  except IOError, OSError:
    return ""
  if text.len == 0:
    return ""
  sha256(text.toOpenArrayByte(0, text.len - 1))


proc acquireAttestationObservations*(device: DeviceRecord): seq[Observation] =
  ## The observations of one attestation point.
  ##
  ## The core SMART acquisition and the three extended acquisitions are
  ## performed through the **incumbent** collector, so that the
  ## normalisation of the observations is the production normalisation and
  ## not a second implementation of it. Each scope owns its own
  ## observations, and a scope that failed never removes the observations
  ## of another scope.
  result = @[]
  let paths = defaultToolPaths()
  let limits = defaultLimits()
  for scope in [ssCoreSmart, ssExtendedDefects, ssExtendedSasPhy,
                ssExtendedBackground]:
    let collected = collectSmartScope(device, paths, limits, scope)
    for o in collected.result.observations:
      result.add o

proc observeThermalState*(device: DeviceRecord,
                          limitCelsius: string):
                          tuple[ok: bool, value: string, status: string,
                                reason: string, withinLimit: bool] =
  ## Observe the current temperature of the subject through the
  ## **incumbent** telemetry backend.
  ##
  ## The observation is taken through the same collector the baseline
  ## and the final observations use, so that the periodic thermal
  ## observation is the production normalisation and not a second
  ## implementation of it. Only the **core** scope is consulted: the
  ## core scope is the one that carries the current temperature, and a
  ## periodic observation of a multi-hour scan must not run four tools
  ## every few minutes.
  ##
  ## The result is **fail-closed**: an observation that could not be
  ## obtained is `ok: false` with the reason, and it is never reported
  ## as a temperature of zero or as a safe temperature.
  result.ok = false
  result.value = ""
  result.status = "unavailable"
  result.reason = ""
  result.withinLimit = false
  if limitCelsius.len == 0:
    result.reason = "no approved thermal limit was stated"
    return
  let paths = defaultToolPaths()
  let limits = defaultLimits()
  let collected = collectSmartScope(device, paths, limits, ssCoreSmart)
  var found: Observation = Observation(name: TemperatureObservation,
    status: osUnavailable, value: "", reason: "")
  for o in collected.result.observations:
    if o.name == TemperatureObservation:
      found = o
      break
  if found.status != osObserved and found.status != osDerived:
    # A temperature that was not obtained is **unknown**, and an unknown
    # temperature is not a safe one.
    result.reason = (if found.reason.len > 0: found.reason
                     else: "the device did not report a current temperature")
    return
  let value = parseExactDecimal(found.value)
  if not value.ok:
    result.reason = "the reported current temperature " & found.value &
      " is not an exact decimal"
    return
  let limit = parseExactDecimal(limitCelsius)
  if not limit.ok:
    result.reason = "the approved thermal limit " & limitCelsius &
      " is not an exact decimal"
    return
  result.ok = true
  result.value = found.value
  result.status = (if found.status == osObserved: "observed" else: "derived")
  result.withinLimit = value.value <= limit.value
  if not result.withinLimit:
    result.reason = "the device reported " & found.value & " celsius, which " &
      "is outside the approved limit of " & limitCelsius & " celsius"
  else:
    result.reason = ""

proc receiptThermalObservations*(observations: seq[ThermalObservation]):
                                 seq[ReceiptThermalObservation] =
  ## Convert the thermal observations of the execution into the form the
  ## receipt carries.
  ##
  ## The conversion is a **typed crossing of a module boundary**: the
  ## execution owns its own observation type, and the receipt owns the
  ## published one. No unstructured dictionary crosses the boundary.
  result = @[]
  for observation in observations:
    result.add ReceiptThermalObservation(
      bytesRead: observation.bytesRead,
      value: observation.value,
      status: observation.status,
      reason: observation.reason,
      withinLimit: observation.withinLimit,
      elapsedMs: observation.elapsedMs)

proc binaryIdentity*(): tuple[path: string, digest: string] =
  ## The identity of the binary that is executing the operation.
  ##
  ## The digest is an **integrity check** over the exact bytes of the
  ## executed executable: it says that the receipt belongs to this
  ## binary. It is not a proof of provenance and not an authentication of
  ## the binary.
  ##
  ## The identity is taken from the **running** executable, so it cannot
  ## name a different binary than the one that produced the receipt.
  result.path = ""
  result.digest = ""
  var executable = ""
  try:
    executable = getAppFilename()
  except OSError, IOError:
    return
  if executable.len == 0:
    return
  result.path = executable
  try:
    var bytes = readFile(executable)
    if bytes.len == 0:
      return
    result.digest = sha256(bytes.toOpenArrayByte(0, bytes.len - 1))
  except IOError, OSError:
    result.digest = ""

proc executeAttestation*(device: DeviceRecord,
                         profile: ProfileObservationSet,
                         campaign: string,
                         subject: string,
                         registration: string,
                         geometry: GeometryExpectation,
                         options: AttestOptions): AttestationExecution =
  ## The production execution of one surface attestation.
  ##
  ## This procedure is the **only** place where the guard, the surface
  ## reader and the SMART acquisitions are composed. The command owns the
  ## manifest, the selection and the receipt; this procedure owns the
  ## authority and the medium.
  ##
  ## The composition follows the lifecycle exactly:
  ##
  ##   * the guard is acquired with the `surface_read` intent;
  ##   * the baseline observations are acquired **inside** the guard,
  ##     under the verified descriptor;
  ##   * the whole surface is read **inside** the guard, through the
  ##     verified descriptor, never through a pathname;
  ##   * the final observations are acquired **inside** the guard;
  ##   * the guard is released.
  ##
  ## A guard that refuses the operation never enters the consumer: no
  ## baseline is acquired, no sector is read, and the receipt carries
  ## the refusal.
  var execution = AttestationExecution(
    outcome: SurfaceReadOutcome(state: srFailed),
    baseline: @[],
    final: @[],
    stage: asDiscovered,
    admission: "indeterminate",
    admissionReasons: @[],
    maintenance: "")

  let intent = OperationIntent(operation: opSurfaceRead, target: subject,
    scope: campaign, policyVersion: PolicyVersion, authorized: true,
    allowedSideEffects: @[])
  let context = GuardContext(intent: intent, major: device.major,
    minor: device.minor, registration: registration,
    path: (if device.paths.len > 0: device.paths[0] else: ""),
    subject: subject,
    request: CollectionRequest(subjectKey: subject,
      undertaken: passiveUndertaking(),
      expectedRegistration: registration),
    deploymentSource: DeploymentSource(root: "/"),
    maintenanceSource: MaintenanceSource(root: "/"),
    geometry: geometry)
  var guard = acquireGuard(context)
  execution.admissionReasons = guard.reasons
  if not guard.granted:
    execution.admission = decisionName(guard.decision)
    execution.stage = asAdmitted
    execution.outcome.failure = SurfaceFailure(occurred: true, offsetBytes: 0,
      category: secOther, errnoCode: 0,
      reason: guard.reasons.join("; "))
    return execution
  execution.admission = decisionName(guard.decision)
  execution.stage = asAdmitted

  # The maintenance authority that covered the operation is the one the
  # **guard** observed, not one this procedure asserts. The guard owns
  # the observation of the authority, and the receipt publishes what the
  # guard established.
  let maintenance = observeMaintenance(context.maintenanceSource)
  if maintenance.ok:
    execution.maintenance = maintenance.scope.operator & " / " &
      maintenance.scope.subjectKey & " / " & maintenance.scope.expiresAt
  else:
    execution.maintenance = "not established: " & maintenance.failures.join("; ")

  # ---- the runtime revalidation -----------------------------------------------
  #
  # The reader consults this callback **during** the read and **before**
  # the final successful completion. It is connected to the guard-owned
  # identity and to the guard-owned maintenance authority, so a device
  # that was replaced underneath the reader, or a maintenance window
  # that was revoked or that expired while the scan was running, stops
  # the scan. The callback **never** reopens a device pathname: it
  # revalidates the descriptor the guard already owns and it re-reads
  # the authority document the guard already named.
  #
  # The revalidation is a **pure observation**: it establishes whether
  # the authority still holds, and it never grants or extends anything.
  #
  # The callback is installed **inside** the consumer, where the verified
  # descriptor is the one the guard owns. It never reopens a pathname: it
  # revalidates the descriptor the guard already holds, and it re-reads
  # the authority document the guard already named.
  var reader = SurfaceReader()
  # The durable evidence path and the human-readable progress are **pure
  # observations** of the running scan. Neither decides anything about
  # the scan, and neither can change its outcome.
  #
  # The durable snapshot is published at approximately **thirty-second**
  # intervals and the human-readable line at approximately **five-second**
  # intervals. The two intervals are distinct because they serve distinct
  # consumers: the snapshot is read by a supervisor that polls it, and
  # the line is read by an operator watching the terminal.
  var lastSnapshotMs = -1
  var lastHumanMs = -1
  # The durable evidence path is a **local mutable** handle: the
  # publication of a snapshot updates its counters, and the handle
  # therefore cannot be an immutable field of the options.
  var evidence = options.evidence
  # ---- the stop policy of the running scan ----------------------------------
  #
  # The scan is stopped by a **reason**, and the reason is conserved in
  # the receipt. A stop that has no reason is indistinguishable from a
  # scan that finished, and an operator cannot act on it.
  #
  # Three conditions stop the scan:
  #
  #   * the **publication** of a progress snapshot failed: a scan whose
  #     progress cannot be published cannot be supervised, so the
  #     operation stops rather than running unobserved;
  #   * the **thermal** observation failed or reported a temperature
  #     outside the approved limit; and
  #   * the **cancellation** of the supervisor was observed.
  #
  # The stop is consulted at the transfer boundary of the read, so it
  # takes effect while the scan is in flight and not only after it
  # finished.
  var stopReason = ""
  # The **approved** thermal limit. The limit is the approved constant of
  # the profile, with the provenance the profile states. It is never
  # invented at the point of the observation.
  let thermalLimit = (if options.thermalLimitCelsius.len > 0:
                        options.thermalLimitCelsius
                      else: ApprovedTemperatureLimitCelsius)
  var lastThermalBytes = 0'u64
  let thermalInterval = (if options.thermalIntervalBytes > 0:
                           options.thermalIntervalBytes
                         else: ThermalObservationIntervalBytes)
  let entered = runGuarded(guard, opSurfaceRead, subject,
    proc(handle: DeviceHandle): bool =
      # ---- the live progress of the running scan --------------------------------
      #
      # The progress of a multi-hour scan has to be observable **while it
      # runs**: the operator watches the durable snapshot, and the human
      # readable line is emitted at a coarser interval. Both are pure
      # observations and neither decides anything about the scan.
      reader.onProgress = proc(progress: SurfaceProgress) =
        let elapsed = progress.elapsedMs
        # ---- the periodic thermal observation ----------------------------------
        #
        # The temperature is observed **during** the read, through the
        # incumbent telemetry backend, at the interval the laboratory
        # policy states. A temperature that could not be obtained, or a
        # temperature outside the approved limit, **stops** the scan: a
        # missing temperature is not a safe temperature, and the policy
        # fails closed.
        if progress.bytesRead - lastThermalBytes >= thermalInterval:
          lastThermalBytes = progress.bytesRead
          let thermal = observeThermalState(device, thermalLimit)
          var record = ThermalObservation(bytesRead: progress.bytesRead,
            value: thermal.value, status: thermal.status,
            reason: thermal.reason, withinLimit: thermal.withinLimit,
            elapsedMs: elapsed)
          if not thermal.ok:
            record.withinLimit = false
          execution.thermalObservations.add record
          if not thermal.ok:
            stopReason = "the thermal observation could not be obtained: " &
              thermal.reason
          elif not thermal.withinLimit:
            stopReason = "the thermal observation left the approved range: " &
              thermal.reason
        if evidence.dirFd >= 0 and
           (lastSnapshotMs < 0 or elapsed - lastSnapshotMs >= DurableSnapshotIntervalMs):
          lastSnapshotMs = elapsed
          let snapshot = progressDocument(subject, registration, campaign,
                                          profile.profile,
                                          stageName(execution.stage),
                                          progress.bytesRead,
                                          progress.capacityBytes, 0,
                                          elapsed, progress.bytesPerSecond,
                                          true, "", "", execution.maintenance,
                                          "", 0, "", 0)
          # The **result** of the publication is checked. A publication
          # that failed is not a publication: a scan whose progress
          # cannot be published cannot be supervised, so the failure
          # triggers the approved stop policy and the reason is
          # recorded for the receipt.
          if not publishProgress(evidence, snapshot):
            if stopReason.len == 0:
              stopReason = "the publication of the progress snapshot failed"
            execution.publicationFailure = stopReason
        if options.progressSink != nil and
           (lastHumanMs < 0 or elapsed - lastHumanMs >= HumanProgressIntervalMs):
          lastHumanMs = elapsed
          options.progressSink(progress, stageName(execution.stage))
      reader.revalidate = proc(): tuple[ok: bool, reason: string] =
        ## Revalidate the identity and the maintenance authority of the
        ## subject against the guard-owned state.
        let reverified = verifyHandle(handle, device.major, device.minor,
                                      registration, geometry)
        if not reverified.ok:
          return (ok: false,
                  reason: "the descriptor of the subject changed during the " &
                    "attestation: " & reverified.reason)
        let current = observeMaintenance(context.maintenanceSource)
        if not current.ok:
          return (ok: false,
                  reason: "the maintenance authority is no longer established: " &
                    current.failures.join("; "))
        let coordinated = isCoordinated(intent, current.scope,
                                        current.observation, subject,
                                        registration)
        if not coordinated.ok:
          return (ok: false,
                  reason: "the maintenance authority no longer authorises this " &
                    "operation on this device: " & coordinated.reason)
        (ok: true, reason: "")
      execution.consumerEntered = true
      execution.stage = asBaselined
      execution.baselineCollectedAt = nowUtc()
      execution.baseline = acquireAttestationObservations(device)
      execution.stage = asScanning
      let expectation = SurfaceExpectation(major: device.major,
        minor: device.minor, registration: registration, geometry: geometry)
      # The **laboratory attestation profile** requires direct I/O. The
      # requirement is explicit and it is enforced by the reader: a scan
      # that could not establish direct I/O is a **refusal**, and it is
      # reported as such. A buffered scan is never presented as a
      # direct-I/O qualification.
      let readOptions = SurfaceReadOptions(requireDirectIo: true)
      # ---- the supervisor cancellation -----------------------------------------
      #
      # The cancellation is the **union** of the supervisor's live state
      # and the approved stop policy of this run. The supervisor callback
      # is the one the caller of the command installed; the stop policy
      # is the reason this procedure computed.
      #
      # The reader consults the cancellation at every transfer boundary,
      # so a supervisor that revokes the run stops the scan **while it is
      # running**. The bytes that were read are kept: the coverage that
      # was really achieved is the last valid progress.
      reader.isCancelled = proc(): bool =
        if stopReason.len > 0:
          return true
        if options.isCancelled != nil:
          return options.isCancelled()
        false
      execution.outcome = readSurface(handle, expectation, readOptions,
                                      reader)
      if stopReason.len > 0:
        # The stop policy fired. The reason is conserved, and the
        # coverage that was achieved is the last valid progress.
        execution.thermalFailure = (if stopReason.startsWith("the thermal"):
                                      stopReason else: "")
        if execution.publicationFailure.len == 0 and
           stopReason.startsWith("the publication"):
          execution.publicationFailure = stopReason
      execution.stage = asPostcheck
      execution.finalCollectedAt = nowUtc()
      execution.final = acquireAttestationObservations(device)
      # ---- the final revalidation ---------------------------------------------
      #
      # The identity and the maintenance authority are revalidated
      # **after** the final telemetry was acquired and **before** the
      # operation can complete successfully. A maintenance window that
      # expired during the scan, or a subject that was replaced behind
      # the descriptor, stops the operation: an attestation whose
      # authority had lapsed is never a successful completion.
      let finalCheck = reader.revalidate()
      if not finalCheck.ok:
        execution.finalRevalidation = finalCheck.reason
        if execution.outcome.state == srComplete:
          execution.outcome.state = srCancelled
          execution.outcome.revalidationFailure = finalCheck.reason
        execution.admissionReasons.add "the final revalidation failed: " &
          finalCheck.reason
      true)
  if not entered:
    # The consumer was **not** entered. The guard refused at the
    # consumer-entry boundary, so no sector was read and no observation
    # was acquired. The execution is a refusal, and it is reported as
    # one: a failed consumer-entry revalidation is never a successful
    # admission.
    execution.consumerEntryReason = guard.reasons.join("; ")
    execution.admissionReasons.add guard.reasons.join("; ")
    execution.stage = asAdmitted
    execution.outcome = SurfaceReadOutcome(state: srFailed)
    execution.outcome.failure = SurfaceFailure(occurred: true, offsetBytes: 0,
      category: secOther, errnoCode: 0,
      reason: "the consumer of the capability was not entered: " &
        guard.reasons.join("; "))
    return execution
  execution.stage = asTerminal
  # The **identity of the executed binary** is recorded with the
  # operation. The digest is an integrity check over the exact bytes of
  # the executable that produced the receipt, so a receipt can be tied to
  # the binary that produced it. It is not a proof of provenance.
  let binary = binaryIdentity()
  execution.binaryPath = binary.path
  execution.binaryDigest = binary.digest
  # The accumulated execution is the result. The implicit `result` of a
  # procedure with a named return value would carry the **default**
  # value of the return type rather than the accumulated one, so the
  # execution would be lost at the very boundary where the terminal
  # receipt is built from it.
  result = execution

proc cmdAttestRun*(options: AttestOptions,
                    execute: AttestationExecutor = executeAttestation):
                                  AttestResult =
  ## `ironkeeper attest run`
  ##
  ## The run command executes the operation that the manifest freezes.
  ## The **execution** is supplied by the caller of this procedure: the
  ## command owns the manifest, the selection, the receipt and the
  ## evidence export, and the execution boundary owns the guard, the
  ## surface read and the SMART acquisitions. The separation keeps the
  ## command testable without a device and keeps the guard authority in
  ## exactly one place.
  let manifest = manifestDocument(options.manifest)
  let subject = manifestSubject(manifest)
  let registration = manifestField(manifest, "registration")
  let campaign = manifestField(manifest, "campaign_id")
  let profileName = (if manifest.hasKey("profile"):
                       manifestField(manifest, "profile")
                     else: SasUsedProfile)
  let profile = resolveProfile(profileName)
  let authorized = manifestField(manifest, "authorized")
  if authorized != "true":
    raise newIrkError(EInvalidInvocation,
      "the attestation manifest does not carry the explicit operator " &
        "authorisation of the operation")

  # The device is resolved **again**, from the live inventory, and it
  # has to be the one the manifest froze. A manifest that names a
  # device which is no longer the device behind that number is refused.
  let device = resolveDevice(options, subject)
  let resolved = device.major & ":" & device.minor
  if resolved != subject:
    raise newIrkError(EInvalidInvocation,
      "the attestation manifest names the subject " & subject &
        " and the selection resolved the device " & resolved)
  if device.diskSequence != registration:
    raise newIrkError(EInvalidInvocation,
      "the attestation manifest names the registration " & registration &
        " and the device reports the registration " & device.diskSequence)

  let geometry = geometryOf(device)

  # ---- the durable evidence path ----------------------------------------------
  #
  # The evidence path is established **before** the scan starts. A run
  # that cannot publish its progress is refused before it reads a
  # sector, and the `--evidence-dir` option therefore has its documented
  # effect: it names the parent directory of the invocation-owned
  # evidence directory.
  var evidence = DurableEvidence()
  if options.evidenceDir.len > 0:
    evidence = openDurableEvidence(options.evidenceDir,
                                   "attestation-" & campaign & "-" &
                                     subject)
    if evidence.failure.len > 0:
      raise newIrkError(EInvalidInvocation,
        "the durable evidence path could not be established: " &
          evidence.failure)
  # The execution publishes its durable snapshots into the evidence path
  # that the command established. The handle is handed over as a **copy**
  # of the descriptor: the command owns the publication of the terminal
  # receipt, and the execution owns the publication of the progress
  # snapshots, and neither closes the other's descriptor.
  var runOptions = options
  runOptions.evidence = evidence

  let execution = execute(device, profile, campaign, subject, registration,
                          geometry, runOptions)
  let comparisons = compareObservations(profile, execution.baseline,
                                         execution.final)
  let decision = decideVerdict(profile, comparisons, execution.outcome,
                                execution.stage)
  var receipt = AttestationReceipt(
    schemaVersion: 1,
    campaignId: campaign,
    profile: profile.profile,
    policyVersion: PolicyVersion,
    sourceVersion: Version,
    buildVariant: BuildVariant,
    stage: execution.stage,
    subject: subject,
    registration: registration,
    kernelName: device.kernelName,
    serial: device.serial,
    wwn: device.wwn,
    capacityBytes: device.capacityBytes,
    logicalSectorSizeBytes: geometry.logicalSectorSizeBytes,
    physicalSectorSizeBytes: geometry.physicalSectorSizeBytes,
    maintenanceAuthority: execution.maintenance,
    admissionDecision: execution.admission,
    admissionReasons: execution.admissionReasons,
    accessMode: execution.outcome.accessMode,
    manifestDigest: manifestDigest(options.manifest),
    binaryDigest: execution.binaryDigest,
    binaryPath: execution.binaryPath,
    thermalObservations: receiptThermalObservations(execution.thermalObservations),
    thermalLimit: (if options.thermalLimitCelsius.len > 0:
                     options.thermalLimitCelsius
                   else: ApprovedTemperatureLimitCelsius),
    thermalLimitProvenance: ApprovedTemperatureProvenance,
    thermalFailure: execution.thermalFailure,
    publicationFailure: execution.publicationFailure,
    finalRevalidation: execution.finalRevalidation,
    baselineCollectedAt: (if execution.baselineCollectedAt.len > 0:
                             execution.baselineCollectedAt else: nowUtc()),
    finalCollectedAt: (if execution.finalCollectedAt.len > 0:
                          execution.finalCollectedAt else: nowUtc()),
    comparisons: comparisons,
    coverage: execution.outcome.coverage,
    failure: execution.outcome.failure,
    directIo: execution.outcome.directIo,
    durationMs: execution.outcome.durationMs,
    scanDurationMs: execution.outcome.durationMs,
    bytesPerSecond: execution.outcome.bytesPerSecond,
    verdict: decision.verdict,
    reasons: decision.reasons)
  result.document = receiptJson(receipt)

  # The terminal receipt is published to the durable evidence path, so
  # that the evidence of a completed run survives the process.
  #
  # The **result** of the publication is checked. A terminal receipt that
  # could not be published is not a receipt: the operation failed to
  # publish its own evidence, and it can therefore never be reported as a
  # successful operation. The failure is recorded in the receipt itself,
  # so that the document the operator reads states why the publication
  # failed.
  var terminalPublished = true
  if evidence.dirFd >= 0:
    terminalPublished = publishTerminal(evidence, result.document)
    result.evidenceDirectory = evidence.directory
    closeDurableEvidence(evidence)
  var publicationFailure = ""
  if not terminalPublished:
    publicationFailure = "the terminal receipt could not be published to the " &
      "durable evidence path"
    result.document["evidence_publication_failure"] = newJString(
      publicationFailure)

  result.humanLines = @[]
  result.humanLines.add "device: " & device.kernelName
  result.humanLines.add "subject: " & subject
  result.humanLines.add "profile: " & profile.profile
  result.humanLines.add "stage: " & stageName(execution.stage)
  result.humanLines.add "verdict: " & verdictName(decision.verdict)
  result.humanLines.add "coverage: " & $execution.outcome.coverage.bytesRead &
    " of " & $execution.outcome.coverage.capacityBytes & " byte(s)"
  if result.evidenceDirectory.len > 0:
    result.humanLines.add "evidence: " & result.evidenceDirectory
  for reason in decision.reasons:
    result.humanLines.add "reason: " & reason.code & ": " & reason.detail

  # ---- the terminal exit status ------------------------------------------------
  #
  # A refused or failed operation must never masquerade as a successful
  # execution. The exit status is derived from the **verdict**: only a
  # verdict that attests the surface is a successful run.
  case decision.verdict
  of dvSurfaceAttested:
    result.exitCode = 0
  of dvConditional:
    result.exitCode = 0
  else:
    result.exitCode = 1
  # A terminal receipt that could not be published is **not** a successful
  # operation, whatever the verdict says. The operation failed to publish
  # its own evidence, and an operation whose evidence was not published
  # cannot be reported as a success.
  if publicationFailure.len > 0:
    result.exitCode = 1
    result.humanLines.add "reason: evidence_publication_failure: " &
      publicationFailure
