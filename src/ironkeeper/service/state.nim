## The shared runtime state of the Ironkeeper service.
##
## The state is the **observation** the two surfaces read: the
## configuration, the last passive inventory, the job registry and the
## identity of the running artefact. It owns no writer of its own: the
## daemon refreshes the inventory and the registry, the operations module
## changes a job, and the surfaces only read.
##
## The module owns no device and no socket.

import std/[json, os, strutils, times, algorithm]

from ironkeeper/core/version import Version, BuildVariant
from ironkeeper/service/atomic import utcNow
from ironkeeper/service/inventory import InventorySnapshot,
  observeInventory, deviceDocument, DeviceObservation
from ironkeeper/service/jobs import JobRecord, JobState, stateName,
  isTerminal, readProgress, readTerminal, listJobIds, readRecord, recordJson

from ironkeeper/storage/sysfs import DiscoveryRoots
from ironkeeper/storage/evidence import sha256Hex

const
  DefaultHttpAddress* = "127.0.0.1"
    ## The dashboard is bound to the loopback address and is never widened
    ## by configuration, so it cannot become a network service by accident.
  DefaultHttpPort* = 9187
  DefaultRefreshSeconds* = 60
    ## How often the passive inventory is refreshed.
  DefaultRequestDeadlineSeconds* = 15
    ## How long one control connection may stay incomplete.
  MaxConnections* = 24
    ## The bounded number of simultaneously open connections.
  MaxRequestBytes* = 64 * 1024
    ## The bounded size of one request.
  MinControlSocketMode* = 0o600

type
  ServiceConfig* = object
    ## The configuration of one service process.
    configPath*: string
    stateDirectory*: string
    socketPath*: string
    httpAddress*: string
    httpPort*: int
    refreshSeconds*: int
    controlSocketMode*: int
    allowedUids*: seq[uint32]
      ## The peer identities that may submit an operation. Empty means
      ## **root only**: an operation requires a privileged caller, and a
      ## caller the service cannot place is refused.

  ServiceState* = object
    ## Everything the surfaces read.
    config*: ServiceConfig
    startedAt*: float
    startedAtUtc*: string
    inventory*: InventorySnapshot
    inventoryFailure*: string
    jobs*: seq[JobRecord]
      ## The registry, newest first.
    jobSequence*: int
    sourceVersion*: string
    sourceCommit*: string
    buildVariant*: string
    executablePath*: string
    executableDigest*: string
    executableFailure*: string
    role*: string
      ## `service` or `worker`.
    shutdownRequested*: bool
    lastTickAt*: string
    supervisionFindings*: seq[string]

when defined(ironkeeperSourceCommit):
  const CompiledSourceCommit {.strdefine: "ironkeeperSourceCommit".} = ""
else:
  const CompiledSourceCommit = "unknown"

proc sourceCommitIdentity*(): string =
  ## The source commit the executable was built from.
  ##
  ## The value is a **build input**, not a runtime observation: it is
  ## compiled in by the build. A build that was not given one says so
  ## instead of guessing a commit.
  if CompiledSourceCommit.len > 0:
    CompiledSourceCommit
  else:
    "unknown"

proc executableIdentity*(): tuple[path: string, digest: string,
                                  failure: string] =
  ## The identity of the running executable.
  ##
  ## The digest is computed over the bytes of the executable that is
  ## actually running. It is an **integrity check** that binds a receipt to
  ## an artefact; it is not proof of provenance and not an authentication.
  var path = ""
  try:
    path = expandSymlink("/proc/self/exe")
  except CatchableError, OSError:
    path = ""
  if path.len == 0:
    return ("", "", "the path of the running executable is not available")
  try:
    if getFileSize(path) > 512 * 1024 * 1024:
      return (path, "", "the executable is larger than the digest bound")
    let bytes = readFile(path)
    return (path, sha256Hex(bytes), "")
  except CatchableError, OSError:
    return (path, "", "the executable could not be read for its digest")

proc initState*(config: ServiceConfig): ServiceState =
  ## Build the initial state of a service process.
  result = ServiceState(config: config, startedAt: epochTime(),
                        startedAtUtc: utcNow())
  result.sourceVersion = Version
  result.sourceCommit = sourceCommitIdentity()
  result.buildVariant = BuildVariant
  result.role = "service"
  let identity = executableIdentity()
  result.executablePath = identity.path
  result.executableDigest = identity.digest
  result.executableFailure = identity.failure
  result.jobs = @[]
  result.supervisionFindings = @[]

proc refreshInventory*(state: var ServiceState, roots: DiscoveryRoots) =
  ## Refresh the passive inventory.
  ##
  ## The refresh opens no device: it reads sysfs, devtmpfs, the udev
  ## records and the mount table. A failed refresh keeps the previous
  ## observation and records the failure, so the dashboard never presents a
  ## stale observation as a current one.
  try:
    state.inventory = observeInventory(roots)
    state.inventoryFailure = ""
  except CatchableError, OSError:
    state.inventoryFailure = "the passive inventory refresh failed; the " &
      "previous observation is preserved and is not presented as current"

proc attachJobs*(state: var ServiceState) =
  ## Load the registry from the durable state directory.
  state.jobs = @[]
  for jobId in listJobIds(state.config.stateDirectory):
    let record = readRecord(state.config.stateDirectory, jobId)
    if record.ok:
      state.jobs.add record.record
  var ordered = state.jobs
  ordered.sort(proc (a, b: JobRecord): int = cmp(b.jobId, a.jobId))
  state.jobs = ordered

proc findJob*(state: ServiceState, jobId: string):
              tuple[ok: bool, record: JobRecord] =
  ## One job of the registry.
  for record in state.jobs:
    if record.jobId == jobId:
      return (true, record)
  (false, JobRecord())

proc jobView*(state: ServiceState, record: JobRecord): JsonNode =
  ## One job as the surfaces publish it.
  ##
  ## The view carries the **published** progress snapshot and the
  ## **terminal** summary when they exist. A value that was never observed
  ## is the empty string, which the dashboard renders as unavailable: it is
  ## never replaced by zero.
  var root = record.recordJson
  root.delete("schema_version")
  var progress = newJObject()
  let published = readProgress(state.config.stateDirectory, record.jobId)
  if published.ok:
    progress["published_at"] = newJString(published.progress.publishedAt)
    progress["stage"] = newJString(published.progress.stage)
    progress["bytes_read"] = newJString(published.progress.bytesRead)
    progress["capacity_bytes"] = newJString(published.progress.capacityBytes)
    progress["percent_basis_points"] =
      newJInt(published.progress.percentBasisPoints)
    progress["bytes_per_second"] =
      newJString(published.progress.throughputBytesPerSecond)
    progress["elapsed_seconds"] = newJInt(published.progress.elapsedSeconds)
    progress["remaining_seconds"] =
      newJString(published.progress.remainingSeconds)
    progress["temperature_celsius"] =
      newJString(published.progress.temperature)
    progress["temperature_status"] =
      newJString(published.progress.temperatureStatus)
    progress["read_errors"] = newJString(published.progress.readErrors)
    progress["admission_state"] = newJString(published.progress.admissionState)
    progress["execution_state"] = newJString(published.progress.executionState)
    progress["reason"] = newJString(published.progress.reason)
    root["progress_published"] = newJBool(true)
  else:
    root["progress_published"] = newJBool(false)
  root["progress"] = progress
  var terminal = newJObject()
  let receipt = readTerminal(state.config.stateDirectory, record.jobId)
  if receipt.ok and receipt.node.kind == JObject:
    for key in ["verdict", "stage", "admission_decision", "policy_version",
                "coverage", "reasons", "failure", "thermal_failure",
                "final_revalidation", "evidence_publication_failure"]:
      if receipt.node.hasKey(key):
        terminal[key] = receipt.node[key]
    terminal["published"] = newJBool(true)
  else:
    terminal["published"] = newJBool(false)
    if receipt.reason.len > 0:
      terminal["reason"] = newJString(receipt.reason)
  root["terminal"] = terminal
  root

proc jobsDocument*(state: ServiceState): JsonNode =
  ## The whole registry as the surfaces publish it.
  var root = newJObject()
  root["schema_version"] = newJInt(1)
  root["observed_at"] = newJString(utcNow())
  var jobs = newJArray()
  for record in state.jobs:
    jobs.add state.jobView(record)
  root["jobs"] = jobs
  root

proc statusDocument*(state: ServiceState): JsonNode =
  ## The status of the service.
  var root = newJObject()
  root["schema_version"] = newJInt(1)
  root["status"] = newJString(if state.shutdownRequested: "stopping"
                              else: "running")
  root["role"] = newJString(state.role)
  root["observed_at"] = newJString(utcNow())
  root["started_at"] = newJString(state.startedAtUtc)
  root["uptime_seconds"] = newJInt(epochTime().int64 - state.startedAt.int64)
  root["source"] = newJObject()
  root["source"]["version"] = newJString(state.sourceVersion)
  root["source"]["commit"] = newJString(state.sourceCommit)
  root["source"]["build_variant"] = newJString(state.buildVariant)
  root["executable"] = newJObject()
  root["executable"]["path"] = newJString(state.executablePath)
  root["executable"]["digest"] = newJString(state.executableDigest)
  root["executable"]["failure"] = newJString(state.executableFailure)
  root["paths"] = newJObject()
  root["paths"]["state_directory"] = newJString(state.config.stateDirectory)
  root["paths"]["control_socket"] = newJString(state.config.socketPath)
  root["paths"]["config"] = newJString(state.config.configPath)
  root["paths"]["dashboard"] = newJString(state.config.httpAddress & ":" &
                                          $state.config.httpPort)
  root["inventory_complete"] = newJBool(state.inventory.complete)
  root["inventory_observed_at"] = newJString(state.inventory.observedAt)
  root["inventory_failure"] = newJString(state.inventoryFailure)
  root["device_count"] = newJInt(state.inventory.devices.len)
  var active = 0
  for record in state.jobs:
    if not isTerminal(record.state):
      inc active
  root["job_count"] = newJInt(state.jobs.len)
  root["active_job_count"] = newJInt(active)
  var findings = newJArray()
  for finding in state.supervisionFindings:
    findings.add newJString(finding)
  root["findings"] = findings
  root

proc devicesDocument*(state: ServiceState): JsonNode =
  ## The inventory as the surfaces publish it.
  var root = newJObject()
  root["schema_version"] = newJInt(1)
  root["observed_at"] = newJString(state.inventory.observedAt)
  root["complete"] = newJBool(state.inventory.complete)
  root["failure"] = newJString(state.inventoryFailure)
  var devices = newJArray()
  for observation in state.inventory.devices:
    var document = deviceDocument(observation)
    # The operation currently running on this device is the operation of the
    # job that owns it, if a job owns it. It is read from the registry, so
    # the dashboard never invents an operation.
    document["operation"] = newJString("")
    for record in state.jobs:
      if not isTerminal(record.state) and record.deviceKey == observation.key:
        document["operation"] = newJString(record.operation)
        document["job_id"] = newJString(record.jobId)
        var eligibility = newJObject()
        eligibility["state"] = newJString("submitted")
        eligibility["reason"] =
          newJString("the worker decides admission before it acquires the " &
                     "device; acceptance is submission, not admission")
        document["eligibility"] = eligibility
    devices.add document
  root["devices"] = devices
  var findings = newJArray()
  for finding in state.inventory.findings:
    findings.add newJString(finding)
  root["findings"] = findings
  root
