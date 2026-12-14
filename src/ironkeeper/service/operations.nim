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

import std/[json, os, strutils, times]

from ironkeeper/service/atomic import publishAtomic, readBounded, utcNow, textField
from ironkeeper/service/jobs import JobRecord, JobState, JobPaths,
  pathsOf, publishRecord, readTerminal, publishTerminalOnce, isTerminal,
  isActive, newJobId, stateName, parseState, readProgress
from ironkeeper/service/inventory import DeviceObservation, findDevice
from ironkeeper/service/state import ServiceState, findJob
from ironkeeper/service/workers import WorkerHandle, processAlive,
  processStartTicks
from ironkeeper/service/units import UnitSpec, SubmissionKind, submitWorker,
  stopUnit, readUnitState, unitName, bootIdentity, usSubmitted, usRejected,
  usUnknown, JobsSlice
from ironkeeper/service/worker import FixtureAuthorityEnv
from ironkeeper/service/submission import SubmissionRecord, ssPending,
  ssSubmitted, ssRejected, ssUnresolved, normalizedRequest, requestIdentityOf,
  requestOwner, claimRequest, requestIndexPath, publishSubmissionOnce,
  updateSubmission
from ironkeeper/service/pinning import pinExecutable, digestOfFile
from ironkeeper/service/disposition import classifyReceipt, mediaVerdictOf
from ironkeeper/service/checkpoint import readCheckpoint, conservesIdentity,
  adoptRecoveredCheckpoint, CheckpointBinding
from ironkeeper/storage/evidence import sha256Hex
from ironkeeper/storage/attestation/profile import SasUsedProfile
from ironkeeper/storage/safety/maintenance import MaintenanceScope,
  MaintenanceSource, observeMaintenance, isCoordinated, parseScopeDocument,
  parseInstant, scopeRoot, TestAuthorityRootEnv
from ironkeeper/storage/safety/policy import OperationType, OperationIntent,
  operationName, parseOperation, policyVersionOf, PolicyVersion,
  MediaQualificationPolicyVersion, opSurfaceRead, opMediaQualification,
  opSasDiagnostics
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
  of opSasDiagnostics:
    # The diagnostic operation is a submission the service supervises, and it
    # is bound to the three things that already existed for it: the policy
    # version the diagnostic intent is judged against, the executor the worker
    # selects from its closed table, and the guarded admission path the worker
    # re-establishes before it opens a descriptor.
    #
    # It is **not** a media qualification here, and that is a statement about
    # execution: a submission that selected a scan plan because it inherited a
    # profile rather than because it named the operation is exactly how a
    # diagnostic job becomes a surface read. The selection therefore carries
    # no media qualification, and the worker's dispatch branches on the
    # operation - never on the profile - before any surface option is built.
    #
    # The wake decision is not decided here either: `allow_wake` travelled with
    # the request and is frozen into the record and the manifest as the
    # operator's explicit decision.
    selection.policyVersion = policyVersionOf(opSasDiagnostics)
    selection.mediaQualification = false
  else:
    return (false, OperationSelection(),
      "the operation " & selection.name & " is not implemented by this " &
      "service; the surface read and the media qualification are the " &
      "operations it supervises")
  selection.intent = OperationIntent(operation: selection.operation,
                                     policyVersion: selection.policyVersion)
  (true, selection, "")


proc authorityDirectory*(): string =
  ## The directory the maintenance authority documents are read from.
  ##
  ## Production is `"/etc/ironkeeper"`, resolved from the host root. A
  ## **test-seam build** resolves it under the root named by
  ## `IRONKEEPER_TEST_AUTHORITY_ROOT`, so an operational witness can exercise
  ## the real authority path without writing the production document. The
  ## environment is consulted only in a test-seam build; a production process
  ## cannot be redirected, and `AuthorityRoot` remains the production value.
  when defined(ironkeeperTestSeams):
    let root = scopeRoot()
    if root != "/":
      return root / "etc" / "ironkeeper"
  AuthorityRoot

proc authorityPath*(reference: string):
                    tuple[ok: bool, path: string, reason: string] =
  ## The path of one maintenance authority document.
  ##
  ## The reference is a **document name** inside the authority directory.
  ## A reference that carries a separator, a parent component or an
  ## absolute prefix is refused: the control plane does not navigate the
  ## file system.
  ##
  ## The name is resolved through `authorityDirectory()`, so a document name
  ## and the directory the maintenance boundary observes are the *same*
  ## directory by construction. In a production build `authorityDirectory()` is
  ## `AuthorityRoot`, so the resolved path is unchanged; in a test-seam build
  ## the two would otherwise disagree and no submission could ever be admitted
  ## under an isolated authority.
  var name = reference
  if name.len == 0:
    name = DefaultAuthorityReference
  if name.contains('/') or name.contains('\\') or name.contains(".."):
    return (false, "", "the maintenance authority reference " & reference &
      " is not a document name inside " & AuthorityRoot)
  if not name.endsWith(".json"):
    return (false, "", "the maintenance authority reference " & reference &
      " is not a JSON document")
  (true, authorityDirectory() / name, "")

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
  let observed = observeMaintenance(MaintenanceSource(root: scopeRoot()))
  if not observed.ok:
    return (false, device, resolved.selection, MaintenanceScope(), "",
      "the maintenance authority was not observed: " &
      observed.failures.join("; "))
  if named.path != authorityDirectory() / DefaultAuthorityReference:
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
  let text = readAuthority(authorityDirectory() / DefaultAuthorityReference)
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

proc claimIsOrphaned*(stateDirectory, requestIdentity,
                      ownedJobId: string): bool =
  ## Whether a request claim names a job that published **no** durable record.
  ##
  ## The claim is taken before the job record is published, and the worker is
  ## submitted only after the record. A control plane that died between the
  ## claim and the record therefore leaves a claim naming a job whose record was
  ## never written - and, because the record precedes the submission, a job with
  ## no record is a submission for which **no worker was ever started**.
  ##
  ## The discriminator is the **existence** of the record file, not its
  ## readability: a record that exists - even one that cannot now be read - is
  ## the durable evidence that the submission was established, so its claim is
  ## never orphaned and its worker is never duplicated. Only a claim whose job
  ## has no record at all is the crash-before-publication case; it is an
  ## orphaned claim and must be reclaimed, or the valid request would be refused
  ## as "already submitted" forever (the request identity is fixed by the
  ## authorisation and the subject, so an identical retry can never mint a
  ## different identity).
  result = ownedJobId.len > 0 and requestIdentity.len > 0 and
    not fileExists(pathsOf(stateDirectory, ownedJobId).record)

proc reclaimOrphanedClaim*(stateDirectory, requestIdentity,
                           ownedJobId: string): bool =
  ## Reclaim a claim that is orphaned, and report whether it was.
  ##
  ## This is the single action `startJob` performs for a request owner whose job
  ## published no record: the orphaned claim is removed so the caller can re-take
  ## the identical request instead of refusing it forever as "already
  ## submitted". A claim whose job **did** publish a record is an established
  ## submission; it is not touched, and `false` is returned so the caller refuses
  ## the duplicate and never duplicates the worker.
  if claimIsOrphaned(stateDirectory, requestIdentity, ownedJobId):
    removeFile(requestIndexPath(stateDirectory, requestIdentity))
    return true
  false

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
  # ---- the request identity is decided before anything durable exists --------
  #
  # A request is identified by the digest of its normalized form. The duplicate
  # is answered with the job the earlier submission created, and it is answered
  # **before** any artefact is written: a refused duplicate must not leave a job
  # directory behind, because an empty reservation is a durable side effect of
  # an operation that never happened.
  let requestDocument = normalizedRequest(record.operation, record.deviceKey,
    record.registration, record.profile, operatorIdentity,
    authorityDirectory() / DefaultAuthorityReference, record.authorityDigest,
    (if allowWake: "true" else: "false"))
  let requestIdentity = requestIdentityOf(requestDocument)
  let owner = requestOwner(state.config.stateDirectory, requestIdentity)
  if owner.ok:
    # ---- an orphaned claim is not an established submission ------------------
    #
    # A claim whose job never published a durable record is the crash-before-
    # publication case: the record precedes the worker submission, so no worker
    # was ever started and the claim must be reclaimed rather than refusing the
    # valid request forever. A claim whose job **has** a record (even one that
    # cannot now be read) is an established submission and is never reclaimed,
    # so a worker is never duplicated. `reclaimOrphanedClaim` is the one place
    # this action is performed; the focused witness exercises it directly.
    if not reclaimOrphanedClaim(state.config.stateDirectory, requestIdentity,
                                owner.jobId):
      return (false, owner.jobId, "the request was already submitted as the " &
        "job " & owner.jobId & "; a request identity launches one worker",
        newJNull())
  let text = readAuthority(authorityDirectory() / DefaultAuthorityReference)
  if not text.ok:
    return (false, "", text.reason, newJNull())
  # ---- the claim precedes the artifacts --------------------------------------
  #
  # The claim is an exclusive creation, so two submissions of the same request
  # cannot both proceed. It is taken before the job artifacts exist, and it is
  # removed again whenever nothing is submitted below: a refusal never blocks an
  # authorisation that was never executed, and a refusal leaves no reservation.
  let claimed = claimRequest(state.config.stateDirectory, requestIdentity,
                             jobId, record.deviceKey)
  if not claimed.ok:
    return (false, "", "the request identity could not be claimed, so no " &
      "worker is submitted: " & claimed.reason, newJNull())
  record.requestIdentity = requestIdentity
  if not writeJobArtifacts(state, record, text.text):
    removeFile(requestIndexPath(state.config.stateDirectory, requestIdentity))
    return (false, "", "the frozen manifest of the job could not be written",
            newJNull())
  let paths = pathsOf(state.config.stateDirectory, jobId)
  # ---- the worker executable is pinned before anything is submitted ----------
  let pinned = pinExecutable(state.config.stateDirectory, state.executablePath)
  if not pinned.ok:
    removeFile(requestIndexPath(state.config.stateDirectory, requestIdentity))
    return (false, "", "the worker executable could not be pinned, so no " &
      "worker is submitted: " & pinned.reason, newJNull())
  record.pinnedExecutable = pinned.path
  record.pinnedExecutableDigest = pinned.digest
  let manifestDigest = digestOfFile(paths.manifest)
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
  # ---- the durable intent precedes the submission ----------------------------
  #
  # The record is published **before** the unit exists, and it already names
  # the unit the job intends to acquire. A control plane that dies between
  # the publication and systemd's acknowledgement therefore leaves a record
  # from which the next start can reconcile - it never leaves an anonymous
  # unit nobody planned.
  record.state = jsAccepted
  record.workerUnit = unitName(jobId)
  record.workerInvocationId = ""
  record.workerBootId = ""
  record.stateReason = "the job identity was reserved and the intended unit " &
    record.workerUnit & " was recorded; no unit has been submitted yet"
  record.updatedAt = utcNow()
  if not publishRecord(state.config.stateDirectory, record):
    removeFile(requestIndexPath(state.config.stateDirectory, requestIdentity))
    return (false, "", "the job record of " & jobId & " could not be " &
      "published, so no worker was submitted", newJNull())
  if not manifestDigest.ok:
    removeFile(requestIndexPath(state.config.stateDirectory, requestIdentity))
    return (false, "", "the frozen manifest of " & jobId & " could not be " &
      "digested, so nothing was submitted: " & manifestDigest.reason,
      newJNull())
  # ---- the submission intent is durable before systemd is asked -------------
  #
  # The record names the unit and the pinned executable **before** either
  # exists, so a control plane that dies between this publication and systemd's
  # acknowledgement leaves an intent that the next start can reconcile,
  # instead of a unit nobody planned.
  var submission = SubmissionRecord(jobId: jobId,
    requestIdentity: requestIdentity, request: requestDocument,
    operation: record.operation, profile: record.profile,
    deviceKey: record.deviceKey, registration: record.registration,
    operatorIdentity: operatorIdentity, manifestPath: paths.manifest,
    manifestDigest: manifestDigest.digest,
    evidenceSnapshot: "inventory " & state.inventory.observedAt &
      "; authority " & record.authorityDigest,
    authorityDocument: authorityDirectory() / DefaultAuthorityReference,
    authorityDigest: record.authorityDigest,
    authorityExpiresAt: record.authorityExpiresAt, unit: record.workerUnit,
    slice: JobsSlice, pinnedExecutable: pinned.path,
    pinnedExecutableDigest: pinned.digest, sourceCommit: state.sourceCommit,
    buildVariant: state.buildVariant, state: ssPending,
    createdAt: record.createdAt, updatedAt: utcNow())
  let intent = publishSubmissionOnce(paths.root, submission)
  if not intent.ok:
    removeFile(requestIndexPath(state.config.stateDirectory, requestIdentity))
    return (false, "", "the submission intent of " & jobId & " could not be " &
      "published, so nothing was submitted: " & intent.reason, newJNull())
  var spec = UnitSpec(jobId: jobId, executable: pinned.path,
                      stateDirectory: state.config.stateDirectory,
                      authorityExpiresAt: record.authorityExpiresAt)
  when defined(ironkeeperTestSeams):
    # Only a test build forwards the fixture authority, and only the entry
    # the worker itself reads. It is forwarded to the unit explicitly because
    # a transient unit does not inherit this process's environment.
    var forwarded: seq[string] = @[]
    let fixture = getEnv(FixtureAuthorityEnv)
    if fixture.len > 0:
      forwarded.add FixtureAuthorityEnv & "=" & fixture
    # The seam-gated pacing of the surface reader exists so that a fixture
    # campaign has a **deterministic restart window**. The unit inherits no
    # environment, so the value the control plane was given has to be
    # forwarded explicitly - the same rule as the fixture authority, and for
    # the same reason. A production build has no such seam at all, so the
    # shipped worker can never be slowed by an environment variable.
    let pacing = getEnv("IRONKEEPER_TEST_PACING_MICROSECONDS")
    if pacing.len > 0:
      forwarded.add "IRONKEEPER_TEST_PACING_MICROSECONDS=" & pacing
    # The operational fixture speaks through a test-build transport document
    # and records the commands it actually received. The control plane does
    # not interpret either value; it forwards them to the unit because a
    # transient unit inherits no environment. A production build has no such
    # branch and therefore no way to name a fixture transport.
    for name in ["IRONKEEPER_TEST_DIAGNOSTIC_TRANSPORT",
                 "IRONKEEPER_TEST_DIAGNOSTIC_JOURNAL",
                 "IRONKEEPER_TEST_DIAGNOSTIC_DELAY_MS"]:
      let value = getEnv(name)
      if value.len > 0:
        forwarded.add name & "=" & value
    # The worker re-establishes the maintenance authority immediately before it
    # acquires the device, so it has to observe the *same* authority directory
    # the control plane judged. Without this entry the isolated witness has its
    # worker read the production document while the control plane read the
    # invocation's own, and admission refuses for a scope mismatch that no
    # operator decision could explain. Forwarded for the same reason as the
    # entries above: a transient unit inherits no environment. The seam is
    # compiled out of a production build, which therefore cannot relocate the
    # directory its worker reads.
    let testAuthorityRoot = getEnv(TestAuthorityRootEnv)
    if testAuthorityRoot.len > 0:
      forwarded.add TestAuthorityRootEnv & "=" & testAuthorityRoot
    spec.extraEnvironment = forwarded
  let submitted = submitWorker(spec, epochTime())
  # ---- the observed outcome is durable before the job is reported -------------
  #
  # The record is updated with what systemd actually said. A submission whose
  # outcome could not be stored is not reported as a clean acceptance: the job
  # keeps the identity it has and the reconciliation classifies it.
  submission.state =
    case submitted.kind
    of usSubmitted: ssSubmitted
    of usRejected: ssRejected
    of usUnknown: ssUnresolved
  submission.invocationId = submitted.state.invocationId
  submission.bootId = submitted.bootId
  submission.mainPid = submitted.state.mainPid
  submission.updatedAt = utcNow()
  let recorded = updateSubmission(paths.root, submission)
  if not recorded.ok:
    state.supervisionFindings.add "the submission record of " & jobId &
      " could not be updated: " & recorded.reason
  case submitted.kind
  of usRejected:
    record.state = jsFailed
    record.stateReason = "the worker unit could not be submitted: " &
      submitted.reason
    record.updatedAt = utcNow()
    record.terminalAt = record.updatedAt
    discard publishRecord(state.config.stateDirectory, record)
    state.jobs.insert(record, 0)
    return (false, jobId, record.stateReason, newJNull())
  of usUnknown:
    # systemd did not refuse, and the unit's identity could not be read back.
    # The outcome is unresolved: the job is not a failure, not a success and
    # not absent. It is never resubmitted by this process.
    record.workerBootId = submitted.bootId
    record.stateReason = "the submission outcome of " & submitted.unit &
      " is unresolved: " & submitted.reason
    record.updatedAt = utcNow()
    discard publishRecord(state.config.stateDirectory, record)
    state.jobs.insert(record, 0)
    return (false, jobId, record.stateReason, newJNull())
  of usSubmitted:
    discard
  # The identity of the worker is durable before the job is reported as
  # accepted: the unit, its invocation, the boot it belongs to and the pid
  # the unit reported at the moment its entry point was executed.
  record.workerInvocationId = submitted.state.invocationId
  record.workerBootId = submitted.bootId
  record.workerPid = submitted.state.mainPid
  record.workerStartTicks =
    if submitted.state.mainPid > 0: processStartTicks(submitted.state.mainPid)
    else: ""
  record.stateReason = "the unit " & submitted.unit & " was submitted and is " &
    "supervised by systemd; admission is decided by the worker before it " &
    "acquires the device"
  record.updatedAt = utcNow()
  var identity = newJObject()
  identity["schema_version"] = newJInt(1)
  identity["unit"] = newJString(submitted.unit)
  identity["slice"] = newJString(JobsSlice)
  identity["invocation_id"] = newJString(submitted.state.invocationId)
  identity["boot_id"] = newJString(submitted.bootId)
  identity["main_pid"] = newJInt(submitted.state.mainPid)
  identity["main_pid_start_ticks"] = newJString(record.workerStartTicks)
  identity["executable"] = newJString(state.executablePath)
  identity["executable_digest"] = newJString(state.executableDigest)
  identity["supervisor"] = newJString("systemd")
  identity["submitted_at"] = newJString(utcNow())
  discard publishAtomic(paths.workerIdentity, identity.pretty(2) & "\n")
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
  if record.workerUnit.len == 0:
    return (false, stateName(record.state),
      "the job " & jobId & " has no worker unit to cancel")
  # Cancellation is delivered to the **unit**, by its identity. A historical
  # pid is never signalled: the kernel reuses numbers, and a signal to a
  # reused number would reach a stranger.
  let observed = readUnitState(record.workerUnit)
  if not observed.ok:
    return (false, stateName(record.state),
      "the state of the unit " & record.workerUnit & " could not be observed: " &
      observed.reason)
  if not observed.state.found or
     observed.state.activeState notin ["active", "activating", "reloading"]:
    return (false, stateName(record.state),
      "the unit " & record.workerUnit & " of the job " & jobId &
      " is not running: it is " & observed.state.activeState)
  if record.workerInvocationId.len > 0 and
     observed.state.invocationId.len > 0 and
     observed.state.invocationId != record.workerInvocationId:
    return (false, stateName(record.state),
      "the unit " & record.workerUnit & " now carries the invocation " &
      observed.state.invocationId & " and not the invocation " &
      record.workerInvocationId & " this job owns, so it is not signalled")
  let requested = stopUnit(record.workerUnit)
  if not requested.ok:
    return (false, stateName(record.state), requested.reason)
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

proc dispositionOf*(receipt: JsonNode): tuple[ok: bool, state: JobState,
                                               reason: string] =
  ## The job state a terminal receipt states.
  ##
  ## The receipt is the **immutable** authority for the disposition of the
  ## job, and it is read as a document rather than believed as a label: the
  ## classification of the outcome document decides the state, so a receipt
  ## published by an earlier build which recorded `failed` for a completed
  ## scan whose verdict was `INCOMPLETE` is reconciled to the state its own
  ## evidence states. A receipt that carries no verdict at all (a refusal or
  ## an execution failure assembled by a worker's exception path) states its
  ## disposition directly, and that disposition is used.
  if receipt.kind != JObject:
    return (false, jsFailed, "the terminal receipt is not an object")
  let classified = classifyReceipt(receipt)
  if mediaVerdictOf(receipt).len == 0 and
     not receipt.hasKey("service_disposition"):
    return (false, jsFailed, "the terminal receipt states no disposition")
  if mediaVerdictOf(receipt).len == 0:
    let stated = parseState(textField(receipt, "service_disposition"))
    if stated.ok:
      return (true, stated.state,
              "recovered from the disposition the receipt published")
  (true, classified.state, classified.reason)

proc checkpointBindingOf(record: JobRecord, paths: JobPaths,
                         stateDirectory: string): CheckpointBinding =
  ## The identity a recovered checkpoint has to conserve for this job.
  ##
  ## Every value is taken from what the service holds durably: the record it
  ## published, the frozen manifest on disk and the digest of the executable
  ## the job was pinned to. The manifest digest is **measured** here rather
  ## than assumed, so a manifest that was edited after the job was frozen
  ## cannot pass as the baseline the checkpoint names.
  var manifestDigest = ""
  let manifest = digestOfFile(paths.manifest)
  if manifest.ok:
    manifestDigest = manifest.digest
  CheckpointBinding(
    jobId: record.jobId,
    attempt: (if record.attempt > 0: record.attempt else: 1),
    deviceKey: record.deviceKey,
    registration: record.registration,
    deviceBootId: record.workerBootId,
    capacityBytes: record.capacityBytes,
    authorityDigest: record.authorityDigest,
    manifestPath: paths.manifest,
    manifestDigest: manifestDigest,
    workerUnit: record.workerUnit,
    invocationId: record.workerInvocationId,
    workerBootId: record.workerBootId,
    executableDigest: record.pinnedExecutableDigest)

proc reconcileRecord*(state: var ServiceState, index: int): bool =
  ## Reconcile one job against what is durable and what is running.
  ##
  ## The live worker of a job is identified by its **unit**, not by a
  ## historical pid. The unit is what systemd supervises and what outlives
  ## this process, so it is what can be asked whether the worker still runs.
  ## A job is never moved to a completion by this procedure: it is moved to
  ## the disposition its receipt publishes, or to an explicit state that says
  ## no receipt exists.
  var record = state.jobs[index]
  if isTerminal(record.state):
    return false
  var newState = record.state
  var reason = ""
  let receipt = readTerminal(state.config.stateDirectory, record.jobId)
  var workerAlive = false
  var workerStateReason = ""
  if record.workerUnit.len > 0:
    let observed = readUnitState(record.workerUnit)
    if not observed.ok:
      newState = jsUnresolved
      reason = "the supervision of the unit " & record.workerUnit &
        " is unresolved: " & observed.reason
    elif observed.state.found and
         observed.state.activeState in ["active", "activating", "reloading"]:
      let invocation = observed.state.invocationId
      if record.workerInvocationId.len == 0 and invocation.len > 0:
        # The submission was never acknowledged. The unit carries the name
        # this job reserved, and systemd refuses a second unit of that name,
        # so an active unit under it is this job's own submission.
        record.workerInvocationId = invocation
        record.workerBootId = bootIdentity()
        workerAlive = true
      elif record.workerInvocationId.len > 0 and invocation.len > 0 and
           invocation != record.workerInvocationId:
        newState = jsUnresolved
        reason = "the unit " & record.workerUnit & " carries the invocation " &
          invocation & " and not the invocation " & record.workerInvocationId &
          " this job owns, so its custody is unresolved"
      else:
        workerAlive = true
      if workerAlive:
        record.workerPid = observed.state.mainPid
        if observed.state.mainPid > 0:
          record.workerStartTicks = processStartTicks(observed.state.mainPid)
    elif record.workerInvocationId.len == 0:
      # The unit was never acknowledged and it is not there. That is not
      # absence: the submission's outcome was never established, so the job
      # stays unresolved and is never replayed.
      newState = jsUnresolved
      reason = "the submission outcome of " & record.workerUnit & " is " &
        "unresolved: the unit is not present and no acknowledgement was " &
        "published, so the job is neither absent nor failed"
    else:
      workerStateReason = "the unit " & record.workerUnit & " is " &
        observed.state.activeState & " (" & observed.state.subState & ")"
  elif record.workerPid > 0:
    # A record written before units existed is reconciled on the pid and the
    # kernel start time it recorded, and on nothing else.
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
        reason = "recovered from the published terminal receipt: " &
          disposition.reason
      else:
        newState = jsFailed
        reason = "the terminal receipt states no disposition"
    else:
      # ---- an interrupted attempt ------------------------------------------
      #
      # With no receipt, the job is not a completion and is never replayed.
      # A checkpoint whose publication the reconciliation can **make durable**
      # makes the job `recovery_required`; a checkpoint that is visible but
      # whose durability cannot be established leaves the job `unresolved`,
      # because a name in the running kernel is not coverage the medium holds.
      let paths = pathsOf(state.config.stateDirectory, record.jobId)
      if fileExists(paths.checkpoint):
        let recovered = adoptRecoveredCheckpoint(paths.checkpoint)
        if not recovered.ok:
          newState = jsUnresolved
          reason = "a checkpoint is visible for the job " & record.jobId &
            " but its durability could not be established: " & recovered.reason &
            "; the job stays unresolved, no coverage is adopted and nothing " &
            "is resumed"
        else:
          let identity = conservesIdentity(recovered.checkpoint,
                                           checkpointBindingOf(record, paths,
                                             state.config.stateDirectory))
          if identity.ok:
            newState = jsRecoveryRequired
            reason = "the attempt was interrupted with a durable checkpoint " &
              "(sequence " & $recovered.checkpoint.sequence & ", coverage " &
              recovered.checkpoint.coveredBytes & " of " &
              (if recovered.checkpoint.capacityBytes.len > 0:
                 recovered.checkpoint.capacityBytes else: "unknown") &
              " bytes, source " &
              (if recovered.checkpoint.coverageSource.len > 0:
                 recovered.checkpoint.coverageSource else: "unstated") &
              ")" & (if workerStateReason.len > 0: ": " &
                workerStateReason else: "") & "; " & recovered.observation &
              "; it is not a completion and is not resumed automatically"
            record.progressBytesRead = recovered.checkpoint.coveredBytes
          else:
            # A checkpoint exists but it is not this job's: its coverage is
            # **not** imported. Attributing another attempt's bytes to this job
            # would publish a restart boundary that this operation never
            # reached.
            newState = jsAbandoned
            reason = "a durable checkpoint exists but does not belong to this " &
              "job: " & identity.reason & "; its coverage is not imported" &
              (if workerStateReason.len > 0: ": " & workerStateReason else: "")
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
  ## Reconcile the active jobs with their units and their receipts.
  ##
  ## Nothing is reaped here, because nothing is a child of this process: the
  ## workers belong to their own units. A terminated worker's job receives the
  ## disposition its receipt publishes, and a job whose unit is still active
  ## keeps its coverage and its identity.
  for index in 0 ..< state.jobs.len:
    let record = state.jobs[index]
    if isTerminal(record.state):
      continue
    discard reconcileRecord(state, index)
  state.lastTickAt = utcNow()
