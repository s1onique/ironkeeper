## The job operations of the Ironkeeper service.
##
## This module is the seam where a **request** becomes a **submission**. It
## reconciles the identity, validates the operation, validates the
## operator's maintenance authority, reserves a job identity, freezes the
## manifest and starts a worker. It never acquires a device: the worker
## re-establishes every authority itself, immediately before it opens the
## device, so an RPC acceptance is a submission and never an admission.
##
## Cancellation reaches the worker as a signal, and the receipt the worker
## publishes keeps the coverage it really achieved. Restart recovery
## classifies what was left behind; it never resumes a physical scan.

import std/[json, os, strutils]

from ironkeeper/service/atomic import publishAtomic, readBounded, utcNow, textField
from ironkeeper/service/jobs import JobRecord, JobState,
  pathsOf, publishRecord, readTerminal, publishTerminalOnce, isTerminal,
  isActive, newJobId, stateName, parseState, readProgress
from ironkeeper/service/inventory import DeviceObservation, findDevice
from ironkeeper/service/state import ServiceState, findJob
from ironkeeper/service/workers import WorkerHandle, spawnWorker,
  terminateWorker, reapWorker, processAlive
from ironkeeper/storage/evidence import sha256Hex
from ironkeeper/storage/attestation/profile import SasUsedProfile
from ironkeeper/storage/safety/maintenance import MaintenanceScope,
  MaintenanceSource, observeMaintenance, isCoordinated, parseScopeDocument,
  parseInstant
from ironkeeper/storage/safety/policy import OperationType, OperationIntent,
  operationName, parseOperation, PolicyVersion,
  MediaQualificationPolicyVersion, opSurfaceRead, opMediaQualification
from ironkeeper/json/strictjson import parseStrict

const
  AuthorityRoot* = "/etc/ironkeeper"
    ## The directory the maintenance authority documents are read from.
    ##
    ## A caller names a **document inside this directory**, never a path of
    ## its own: the control plane has no file-system navigation, so a
    ## request cannot make the service read an arbitrary host file.
  DefaultAuthorityReference* = "maintenance-scope.json"
  SinglePhysicalScanReason* = "a physical operation is already active: " &
    "this build permits one physical scan at a time, because concurrent " &
    "maintenance authority over several devices has not been demonstrated " &
    "to be safe"

type
  OperationSelection* = object
    ## The operation and the policy it is judged against.
    operation*: OperationType
    intent*: OperationIntent
    policyVersion*: string
    name*: string
    mediaQualification*: bool

  PrepareOutcome* = object
    ## What a preparation established.
    ok*: bool
    jobId*: string
    reason*: string
    plan*: JsonNode

proc resolveOperation*(name: string):
                       tuple[ok: bool, selection: OperationSelection,
                             reason: string] =
  ## The operation a name denotes, and the policy it is judged against.
  ##
  ## The operation selects the policy: there is no value of a name and no
  ## flag that names one policy while the operation is judged against the
  ## other.
  let parsed = parseOperation(name)
  if not parsed.ok:
    return (false, OperationSelection(),
      "the operation " & name & " is not in the closed operation vocabulary")
  var selection = OperationSelection(operation: parsed.operation,
                                     name: operationName(parsed.operation))
  case parsed.operation
  of opMediaQualification:
    selection.policyVersion = MediaQualificationPolicyVersion
    selection.mediaQualification = true
  of opSurfaceRead:
    selection.policyVersion = PolicyVersion
    selection.mediaQualification = false
  else:
    return (false, OperationSelection(),
      "the operation " & selection.name & " is not implemented by this " &
      "service; the surface read and the media qualification are the " &
      "operations it supervises")
  selection.intent = OperationIntent(operation: selection.operation,
                                     policyVersion: selection.policyVersion)
  (true, selection, "")

proc authorityPath*(reference: string):
                    tuple[ok: bool, path: string, reason: string] =
  ## The path of one maintenance authority document.
  ##
  ## The reference is a **document name** inside the authority directory.
  ## A reference that carries a separator, a parent component or an
  ## absolute prefix is refused: the control plane does not navigate the
  ## file system.
  var name = reference
  if name.len == 0:
    name = DefaultAuthorityReference
  if name.contains('/') or name.contains('\\') or name.contains(".."):
    return (false, "", "the maintenance authority reference " & reference &
      " is not a document name inside " & AuthorityRoot)
  if not name.endsWith(".json"):
    return (false, "", "the maintenance authority reference " & reference &
      " is not a JSON document")
  (true, AuthorityRoot / name, "")

proc readAuthority*(path: string):
                    tuple[ok: bool, scope: MaintenanceScope, text: string,
                          reason: string] =
  ## Read and validate one maintenance authority document.
  ##
  ## The document enters through the strict reader and is validated against
  ## its whole contract by the incumbent maintenance module. An absent,
  ## malformed or partial document yields no authority at all.
  let read = readBounded(path, 256 * 1024)
  if not read.ok:
    return (false, MaintenanceScope(), "", read.reason)
  let parsed = parseStrict(read.text)
  if not parsed.ok:
    return (false, MaintenanceScope(), "",
      "the maintenance authority was rejected by the strict reader: " &
        parsed.error.message)
  let document = parseScopeDocument(parsed.node)
  if not document.ok:
    return (false, MaintenanceScope(), "", document.failures.join("; "))
  (true, document.scope, read.text, "")

proc buildManifest*(record: JobRecord): JsonNode =
  ## The frozen manifest the worker executes.
  ##
  ## The manifest names the subject by its **canonical device number**, the
  ## registration the device reported at acceptance, the operation, the
  ## profile and the explicit operator authorisation. It carries no path, no
  ## command and no executable: the worker resolves everything else itself
  ## through the incumbent implementation.
  var root = newJObject()
  root["schema_version"] = newJInt(1)
  root["subject"] = newJString(record.deviceKey)
  root["registration"] = newJString(record.registration)
  root["campaign_id"] = newJString(record.jobId)
  root["profile"] = newJString(record.profile)
  root["authorized"] = newJString("true")
  root["operation"] = newJString(record.operation)
  root["policy_version"] = newJString(record.policyVersion)
  root["operator"] = newJString(record.operatorIdentity)
  root["authority_digest"] = newJString(record.authorityDigest)
  root["wwn"] = newJString(record.deviceWwn)
  root["serial"] = newJString(record.deviceSerial)
  root

proc baseRecord*(state: ServiceState, jobId, operatorIdentity: string,
                 device: DeviceObservation, selection: OperationSelection,
                 authorityReference: string, scope: MaintenanceScope,
                 authorityDigest, profile: string, allowWake: bool): JobRecord =
  ## The record of a job that has passed the submission checks.
  result = JobRecord(jobId: jobId, state: jsPrepared)
  result.operatorIdentity = operatorIdentity
  result.deviceKey = device.key
  result.deviceWwn = device.wwn
  result.deviceSerial = device.serial
  result.deviceModel = device.model
  result.registration = device.registration
  result.capacityBytes = device.capacityBytes
  result.operation = selection.name
  result.policyVersion = selection.policyVersion
  result.profile = (if profile.len > 0: profile else: SasUsedProfile)
  result.authorityPath = authorityReference
  result.authorityDigest = authorityDigest
  result.authorityOperator = scope.operator
  result.authorityExpiresAt = scope.expiresAt
  result.allowWake = allowWake
  result.sourceVersion = state.sourceVersion
  result.sourceCommit = state.sourceCommit
  result.executablePath = state.executablePath
  result.executableDigest = state.executableDigest
  result.servicePid = getCurrentProcessId()
  result.supervisor = "ironkeeper-service"
  result.createdAt = utcNow()
  result.updatedAt = result.createdAt

proc reconcileSubmission*(state: var ServiceState, deviceSelector,
                          operationName, profile, authorityReference: string,
                          allowWake: bool):
                          tuple[ok: bool, device: DeviceObservation,
                                selection: OperationSelection,
                                scope: MaintenanceScope, digest: string,
                                reason: string] =
  ## The checks a submission must pass before an identity is reserved.
  ##
  ## Nothing here is a decision about the device: the identity is
  ## reconciled, the operation is validated against the closed vocabulary,
  ## the operator's authority is validated at **this** instant, and the
  ## authority has to cover exactly the device, the registration, the
  ## operation and the policy the submission names.
  if state.inventory.observedAt.len == 0:
    return (false, DeviceObservation(), OperationSelection(),
      MaintenanceScope(), "", "the inventory has never been observed, so no " &
      "device identity can be reconciled")
  let found = findDevice(state.inventory, deviceSelector)
  if not found.ok:
    return (false, DeviceObservation(), OperationSelection(),
      MaintenanceScope(), "", found.reason)
  var device = found.device
  if device.key.len == 0 or device.registration.len == 0:
    return (false, device, OperationSelection(), MaintenanceScope(), "",
      "the device " & device.kernelName & " does not publish a canonical " &
      "device number and a registration identity, so a window cannot be " &
      "bound to it")
  let resolved = resolveOperation(operationName)
  if not resolved.ok:
    return (false, device, OperationSelection(), MaintenanceScope(), "",
      resolved.reason)
  # The authority is read through the incumbent maintenance boundary, which
  # reads its own document and its own instant. A reference to a different
  # document is refused rather than re-implemented here: the clock that
  # judges a window belongs to the module that owns the authority.
  let named = authorityPath(authorityReference)
  if not named.ok:
    return (false, device, resolved.selection, MaintenanceScope(), "",
      named.reason)
  let observed = observeMaintenance(MaintenanceSource(root: "/"))
  if not observed.ok:
    return (false, device, resolved.selection, MaintenanceScope(), "",
      "the maintenance authority was not observed: " &
      observed.failures.join("; "))
  if named.path != AuthorityRoot / DefaultAuthorityReference:
    return (false, device, resolved.selection, MaintenanceScope(), "",
      "the service evaluates the maintenance authority document " &
      DefaultAuthorityReference & " through the incumbent authority " &
      "boundary; the reference " & authorityReference & " names another " &
      "document, which this build does not evaluate")
  let coordinated = isCoordinated(resolved.selection.intent, observed.scope,
                                  observed.observation, device.key,
                                  device.registration)
  if not coordinated.ok:
    return (false, device, resolved.selection, observed.scope, "",
      coordinated.reason)
  let text = readAuthority(named.path)
  if not text.ok:
    return (false, device, resolved.selection, observed.scope, "",
      text.reason)
  (true, device, resolved.selection, observed.scope,
   sha256Hex(text.text), "")

proc planDocument*(record: JobRecord, scope: MaintenanceScope): JsonNode =
  ## The maintenance plan presented to the operator.
  var root = newJObject()
  root["schema_version"] = newJInt(1)
  root["job_id"] = newJString(record.jobId)
  root["device"] = newJObject()
  root["device"]["key"] = newJString(record.deviceKey)
  root["device"]["wwn"] = newJString(record.deviceWwn)
  root["device"]["serial"] = newJString(record.deviceSerial)
  root["device"]["model"] = newJString(record.deviceModel)
  root["device"]["registration"] = newJString(record.registration)
  root["device"]["capacity_bytes"] = newJString(record.capacityBytes)
  root["operation"] = newJString(record.operation)
  root["policy_version"] = newJString(record.policyVersion)
  root["profile"] = newJString(record.profile)
  root["authority"] = newJObject()
  root["authority"]["document"] = newJString(record.authorityPath)
  root["authority"]["digest"] = newJString(record.authorityDigest)
  root["authority"]["operator"] = newJString(scope.operator)
  root["authority"]["reason"] = newJString(scope.reason)
  root["authority"]["starts_at"] = newJString(scope.startsAt)
  root["authority"]["expires_at"] = newJString(scope.expiresAt)
  root["source_commit"] = newJString(record.sourceCommit)
  root["executable_digest"] = newJString(record.executableDigest)
  root["note"] = newJString("submission is not admission: the worker " &
    "re-establishes the identity, the authority and the ownership evidence " &
    "immediately before it acquires the device")
  root

proc writeJobArtifacts(state: ServiceState, record: JobRecord,
                       authorityText: string): bool =
  ## Write the frozen manifest and the authority snapshot of one job.
  ##
  ## The operator's own authority document is **never** written to: the
  ## snapshot is a copy inside the job directory, so two jobs cannot
  ## overwrite each other's authorisation.
  let paths = pathsOf(state.config.stateDirectory, record.jobId)
  if not publishAtomic(paths.manifest, record.buildManifest.pretty(2) & "\n"):
    return false
  publishAtomic(paths.authority, authorityText)

proc prepareJob*(state: var ServiceState, operatorIdentity, deviceSelector,
                 operationName, profile, authorityReference: string,
                 allowWake: bool): PrepareOutcome =
  ## Prepare one job without starting anything.
  ##
  ## The identity, the policy and the operator's authority are reconciled,
  ## the frozen manifest is written and the plan is returned. Nothing opens
  ## a device, so a preparation can never wake a sleeping disk.
  let checks = reconcileSubmission(state, deviceSelector, operationName,
                                   profile, authorityReference, allowWake)
  if not checks.ok:
    return PrepareOutcome(ok: false, reason: checks.reason)
  inc state.jobSequence
  let jobId = newJobId(state.jobSequence)
  var record = baseRecord(state, jobId, operatorIdentity, checks.device,
                          checks.selection, authorityReference, checks.scope,
                          checks.digest, profile, allowWake)
  let text = readAuthority(AuthorityRoot / DefaultAuthorityReference)
  if not text.ok:
    return PrepareOutcome(ok: false, reason: text.reason)
  if not writeJobArtifacts(state, record, text.text):
    return PrepareOutcome(ok: false,
      reason: "the frozen manifest of the job could not be written")
  record.stateReason = "prepared only; no worker was started"
  if not publishRecord(state.config.stateDirectory, record):
    return PrepareOutcome(ok: false,
      reason: "the job record could not be published")
  state.jobs.insert(record, 0)
  PrepareOutcome(ok: true, jobId: jobId,
                 plan: planDocument(record, checks.scope))

proc startJob*(state: var ServiceState, operatorIdentity, deviceSelector,
               operationName, profile, authorityReference: string,
               allowWake: bool): tuple[ok: bool, jobId: string,
                                       reason: string, plan: JsonNode] =
  ## Submit one job to a service-owned worker.
  ##
  ## Acceptance is **submission**, not admission: the worker re-establishes
  ## the identity, the authority and the ownership evidence immediately
  ## before it acquires the device, and the guard's eventual decision is
  ## published in the job status.
  for record in state.jobs:
    if isActive(record.state):
      return (false, "", SinglePhysicalScanReason &
        " (the job " & record.jobId & " is " & stateName(record.state) & ")",
        newJNull())
  let checks = reconcileSubmission(state, deviceSelector, operationName,
                                   profile, authorityReference, allowWake)
  if not checks.ok:
    return (false, "", checks.reason, newJNull())
  inc state.jobSequence
  let jobId = newJobId(state.jobSequence)
  var record = baseRecord(state, jobId, operatorIdentity, checks.device,
                          checks.selection, authorityReference, checks.scope,
                          checks.digest, profile, allowWake)
  let text = readAuthority(AuthorityRoot / DefaultAuthorityReference)
  if not text.ok:
    return (false, "", text.reason, newJNull())
  if not writeJobArtifacts(state, record, text.text):
    return (false, "", "the frozen manifest of the job could not be written",
            newJNull())
  let paths = pathsOf(state.config.stateDirectory, jobId)
  # ---- the durable record precedes the worker ---------------------------------
  #
  # The record is published **before** the worker exists. The worker's only
  # input is its job directory, and its first durable act is to read the
  # record of that directory: a worker spawned first would open a job
  # directory whose record has not been published yet, refuse, and leave a
  # job that never reached a disposition. Publication order is therefore part
  # of the contract, not an implementation detail.
  #
  # A record that cannot be published suspends the reservation: nothing was
  # started, so there is no job to supervise and no state to invent.
  record.state = jsAccepted
  record.stateReason = "the job identity was reserved; no worker has been " &
    "started yet"
  record.updatedAt = utcNow()
  if not publishRecord(state.config.stateDirectory, record):
    return (false, "", "the job record of " & jobId & " could not be " &
      "published, so no worker was started", newJNull())
  let spawned = spawnWorker(state.executablePath, paths.root,
                            paths.stdoutLog, paths.stderrLog)
  if not spawned.ok:
    record.state = jsFailed
    record.stateReason = "the worker could not be started: " & spawned.reason
    record.updatedAt = utcNow()
    record.terminalAt = record.updatedAt
    discard publishRecord(state.config.stateDirectory, record)
    state.jobs.insert(record, 0)
    return (false, jobId, record.stateReason, newJNull())
  # The identity of the worker is durable before the job is reported as
  # accepted: the record names the pid **and** the kernel start time, because
  # a pid alone is not an identity.
  var identity = newJObject()
  identity["schema_version"] = newJInt(1)
  identity["pid"] = newJInt(spawned.worker.pid)
  identity["start_ticks"] = newJString(spawned.worker.startTicks)
  identity["executable"] = newJString(state.executablePath)
  identity["executable_digest"] = newJString(state.executableDigest)
  identity["supervisor"] = newJString("ironkeeper-service")
  identity["started_at"] = newJString(utcNow())
  discard publishAtomic(paths.workerIdentity, identity.pretty(2) & "\n")
  record.workerPid = spawned.worker.pid
  record.workerStartTicks = spawned.worker.startTicks
  record.stateReason = "the worker was started; admission is decided by the " &
    "worker before it acquires the device"
  record.updatedAt = utcNow()
  discard publishRecord(state.config.stateDirectory, record)
  state.jobs.insert(record, 0)
  (true, jobId, "", planDocument(record, checks.scope))

proc cancelJob*(state: var ServiceState, jobId, operatorIdentity: string):
                tuple[ok: bool, state: string, reason: string] =
  ## Ask the worker of one job to stop.
  ##
  ## The request reaches the **worker**, not the job record: the service
  ## sends the signal, and the reader stops at its next transfer boundary
  ## and keeps the coverage it really achieved. The state of the job is
  ## changed only by the terminal receipt the worker publishes, or by the
  ## supervision when the worker is gone without one.
  let found = state.findJob(jobId)
  if not found.ok:
    return (false, "", "no job " & jobId & " is registered")
  var record = found.record
  if isTerminal(record.state):
    return (false, stateName(record.state),
      "the job " & jobId & " is already terminal; its receipt is immutable")
  if record.workerPid <= 0:
    return (false, stateName(record.state),
      "the job " & jobId & " has no worker to cancel")
  let alive = processAlive(record.workerPid, record.workerStartTicks)
  if not alive.ok or not alive.alive:
    return (false, stateName(record.state),
      "the worker of the job " & jobId & " is not running: " & alive.reason)
  let requested = terminateWorker(WorkerHandle(pid: record.workerPid,
    startTicks: record.workerStartTicks))
  if not requested:
    return (false, stateName(record.state),
      "the cancellation could not be delivered to the worker of " & jobId)
  record.stateReason = "cancellation requested by " & operatorIdentity &
    "; the worker stops at its next transfer boundary and the receipt keeps " &
    "the coverage it achieved"
  record.updatedAt = utcNow()
  for index in 0 ..< state.jobs.len:
    if state.jobs[index].jobId == jobId:
      state.jobs[index] = record
      break
  discard publishRecord(state.config.stateDirectory, record)
  (true, stateName(record.state), "")

proc dispositionOf(receipt: JsonNode): tuple[ok: bool, state: JobState] =
  ## The job state a terminal receipt states.
  ##
  ## The worker records the disposition it reached in the receipt itself, so
  ## a restart reads the disposition that was **published**, not one that is
  ## inferred from an exit status the service no longer has.
  if receipt.kind != JObject or not receipt.hasKey("service_disposition"):
    return (false, jsFailed)
  parseState(textField(receipt, "service_disposition"))

proc reconcileRecord(state: var ServiceState, index: int): bool =
  ## Reconcile one job against what is durable and what is running.
  ##
  ## A job is never moved to a completion by this procedure. It is moved to
  ## the disposition its receipt publishes, or to an explicit `abandoned` /
  ## `unresolved` state that says no receipt exists.
  var record = state.jobs[index]
  if isTerminal(record.state):
    return false
  var newState = record.state
  var reason = ""
  let receipt = readTerminal(state.config.stateDirectory, record.jobId)
  var workerAlive = false
  var workerStateReason = ""
  if record.workerPid > 0:
    let alive = processAlive(record.workerPid, record.workerStartTicks)
    if not alive.ok:
      newState = jsUnresolved
      reason = "custody unresolved: " & alive.reason
    elif alive.alive:
      workerAlive = true
    else:
      workerStateReason = alive.reason
  if not workerAlive and reason.len == 0:
    if receipt.ok:
      let disposition = dispositionOf(receipt.node)
      if disposition.ok:
        newState = disposition.state
        reason = "recovered from the published terminal receipt"
      else:
        newState = jsFailed
        reason = "the terminal receipt states no disposition"
    else:
      newState = jsAbandoned
      reason = "no worker of this job remains and no terminal receipt was " &
        "published" & (if workerStateReason.len > 0: ": " &
          workerStateReason else: "") & "; the job is not a completion and " &
        "is not resumed"
  elif workerAlive:
    # A live worker whose progress was published is running. A live worker
    # that published nothing is still accepted: it may be in admission.
    let progress = readProgress(state.config.stateDirectory, record.jobId)
    if progress.ok and progress.progress.bytesRead.len > 0:
      newState = jsRunning
      reason = "the worker is alive and published coverage"
      record.progressBytesRead = progress.progress.bytesRead
    else:
      newState = record.state
      if newState == jsPrepared:
        newState = jsAccepted
      reason = "the worker is alive and has published no coverage yet"
  if newState == record.state and reason.len == 0:
    return false
  record.state = newState
  record.stateReason = reason
  record.updatedAt = utcNow()
  if isTerminal(newState) and record.terminalAt.len == 0:
    record.terminalAt = record.updatedAt
  state.jobs[index] = record
  discard publishRecord(state.config.stateDirectory, record)
  true

proc recoverJobs*(state: var ServiceState) =
  ## Classify every job that was left behind by a previous service.
  ##
  ## The recovery **never** resumes an operation and never starts a worker.
  ## A worker that is still alive keeps its custody and is reported as
  ## unresolved, so a new operation cannot claim the same device while a
  ## previous capability may still be held.
  state.supervisionFindings = @[]
  for index in 0 ..< state.jobs.len:
    discard reconcileRecord(state, index)
  for record in state.jobs:
    if record.state == jsUnresolved:
      state.supervisionFindings.add "the job " & record.jobId & " has " &
        "unresolved custody: " & record.stateReason

proc superviseJobs*(state: var ServiceState) =
  ## Reconcile the active jobs with their workers and their receipts.
  ##
  ## A worker that has terminated is reaped here, so the service never
  ## leaves an unreaped child behind, and a terminated worker's job receives
  ## the disposition its receipt publishes.
  for index in 0 ..< state.jobs.len:
    let record = state.jobs[index]
    if isTerminal(record.state):
      continue
    if record.workerPid > 0:
      let reaped = reapWorker(WorkerHandle(pid: record.workerPid,
                                           startTicks: record.workerStartTicks))
      discard reaped
    discard reconcileRecord(state, index)
  state.lastTickAt = utcNow()
