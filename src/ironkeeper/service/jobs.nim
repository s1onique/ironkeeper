## The persistent job registry of the Ironkeeper service.
##
## A job is the durable record of **one requested operation**. It binds
## the request to the evidence that identifies it: the stable device
## identity, the registration the device reported when the job was
## accepted, the operation and the policy it is judged against, the
## operator who asked for it, the maintenance authority it relies on, the
## source and executable identity of the service, and the identity of the
## supervisor and the worker that own it.
##
## Three properties are load-bearing:
##
##   * **A job state is never invented.** The registry stores what was
##     observed. An execution state is not an assessment verdict, and
##     neither is a device lifecycle state.
##   * **A terminal receipt is immutable.** It is published once, with an
##     exclusive create; a later attempt fails and the existing receipt
##     stands.
##   * **An interrupted job is classified, not resumed.** A job whose
##     worker is gone is `abandoned` or `unresolved`; it is never turned
##     into a completion and never restarted.
##
## The module owns the record and its persistence. It opens no device and
## runs no command.

import std/[json, os, posix, strutils, times, algorithm]

from ironkeeper/service/atomic import ensureDirectory, publishAtomic,
  readBounded, readJsonDocument, textField, ProgressLimitBytes

const
  JobRecordLimitBytes* = 128 * 1024
    ## The largest job record the registry will read back.
  TerminalReceiptLimitBytes* = 4 * 1024 * 1024
    ## The largest terminal receipt the registry will read back.
  JobDirectoryPrefix* = "job-"
    ## The prefix of every job directory, so that a directory the service
    ## did not create is never read as a job.

type
  JobState* = enum
    ## The durable state of one job.
    jsPrepared = "prepared"
      ## Identity, policy and authority were reconciled and the frozen
      ## manifest was written. No worker was started.
    jsAccepted = "accepted"
      ## The service reserved the identity and submitted a worker.
      ## Acceptance is **submission**, not admission.
    jsRunning = "running"
      ## The worker is alive and has published progress.
    jsRefused = "refused"
      ## The worker performed the admission checks and was refused.
    jsSucceeded = "succeeded"
      ## The operation reached a successful terminal verdict.
      ##
      ## **Historical.** A record or receipt published before execution state
      ## and media verdict were separated may carry this name; nothing in this
      ## implementation publishes it any more, because "the execution worked"
      ## and "the medium is healthy" are different facts and this name states
      ## only the first. A record carrying it stays terminal and is never
      ## rewritten.
    jsCompleted = "completed"
      ## The execution reached its terminal point and published its immutable
      ## receipt. What was **concluded about the medium** is carried by the
      ## receipt's verdict, not by this state: a completed scan may be
      ## `SURFACE_ATTESTED`, `CONDITIONAL`, `REJECTED` or `INCOMPLETE`, and an
      ## `INCOMPLETE` assessment is not a failed execution.
    jsFailed = "failed"
      ## The worker failed, or the operation reached a negative verdict.
      ## A failed execution is not a confirmed unhealthy disk.
    jsCancelled = "cancelled"
      ## The operator cancelled the job. The coverage really achieved is
      ## retained.
    jsAbandoned = "abandoned"
      ## No worker of this job remains and no terminal receipt exists.
    jsUnresolved = "unresolved"
      ## Custody could not be resolved.
    jsRecoveryRequired = "recovery_required"
      ## The operation was interrupted with a valid durable checkpoint and
      ## no terminal receipt. It is **not** a completion, not a failure and
      ## not a success: it is an interruption whose coverage is preserved and
      ## which may only be continued by a separately authorised recovery.
      ## Nothing resumes it automatically.

  JobRecord* = object
    ## The durable record of one job.
    jobId*: string
    state*: JobState
    operatorIdentity*: string
    deviceKey*: string
      ## The canonical device number `major:minor` at acceptance.
    deviceWwn*: string
    deviceSerial*: string
    deviceModel*: string
    registration*: string
      ## The registration (`diskseq`) the device reported at acceptance.
    capacityBytes*: string
    operation*: string
    policyVersion*: string
    profile*: string
    attempt*: int
      ## The attempt of this job the durable artefacts belong to.
      ##
      ## The service never re-attempts a job automatically, so a job has
      ## exactly one attempt; the field is what a recovered checkpoint is
      ## bound to. A record published before the field existed reads back as
      ## attempt `1`, which is the attempt such a job really had.
    authorityPath*: string
    authorityDigest*: string
      ## The SHA-256 of the authority document at acceptance. A digest is
      ## an integrity check, not proof of provenance.
    authorityOperator*: string
    authorityExpiresAt*: string
    allowWake*: bool
    sourceVersion*: string
    sourceCommit*: string
    executablePath*: string
    executableDigest*: string
    requestIdentity*: string
      ## The digest of the normalized request, claimed once in the request
      ## index. A second submission of the same request is refused.
    pinnedExecutable*: string
      ## The content-addressed worker executable this job is bound to.
    pinnedExecutableDigest*: string
    servicePid*: int
    workerPid*: int
      ## Zero when no worker was started.
    workerStartTicks*: string
      ## The kernel start time of the worker, used to distinguish it from
      ## an unrelated process that later received the same pid.
    workerUnit*: string
      ## The systemd unit that supervises the worker, when one was submitted.
      ##
      ## The unit, not the pid, is the supervision identity: a worker outlives
      ## the control plane that submitted it, so its pid is a historical
      ## observation while its unit identity is what can be reconciled.
    workerInvocationId*: string
      ## The systemd invocation identity of that unit.
    workerBootId*: string
      ## The boot identity the unit was submitted on. A unit name and an
      ## invocation identity mean nothing across a reboot.
    supervisor*: string
    stateReason*: string
    createdAt*: string
    updatedAt*: string
    terminalAt*: string
    progressBytesRead*: string
      ## The last published coverage, as the worker reported it.

  JobPaths* = object
    ## The durable locations of one job.
    root*: string
    record*: string
      ## `job.json`
    manifest*: string
      ## `manifest.json`, the frozen manifest handed to the worker.
    authority*: string
      ## `authority.json`, the authority snapshot of the job.
    progress*: string
      ## `progress.json`, published by the worker.
    terminal*: string
      ## `terminal.json`, published once by the worker.
    workerIdentity*: string
      ## `worker.json`, published when a worker is submitted.
    submission*: string
      ## `submission.json`, the durable submission intent of the job.
    checkpoint*: string
      ## `checkpoint.json`, the crash-durable checkpoint of the attempt.
    stdoutLog*: string
    stderrLog*: string

  JobProgress* = object
    ## One bounded progress snapshot of a running operation.
    publishedAt*: string
    stage*: string
    bytesRead*: string
    capacityBytes*: string
    percentBasisPoints*: int
    throughputBytesPerSecond*: string
    elapsedSeconds*: int
    remainingSeconds*: string
      ## Empty when it cannot be derived from measured throughput.
    temperature*: string
      ## Empty when the observation was not obtained.
    temperatureStatus*: string
    readErrors*: string
    admissionState*: string
    executionState*: string
    workerPid*: int
    reason*: string

func pathsOf*(stateDirectory, jobId: string): JobPaths =
  ## The durable locations of one job.
  let root = stateDirectory / "jobs" / jobId
  JobPaths(root: root,
           record: root / "job.json",
           manifest: root / "manifest.json",
           authority: root / "authority.json",
           progress: root / "progress.json",
           terminal: root / "terminal.json",
           workerIdentity: root / "worker.json",
           submission: root / "submission.json",
           checkpoint: root / "checkpoint.json",
           stdoutLog: root / "worker.stdout.log",
           stderrLog: root / "worker.stderr.log")

func stateName*(state: JobState): string =
  ## The stable wire name of a job state.
  $state

proc parseState*(text: string): tuple[ok: bool, state: JobState] =
  ## The job state a wire name denotes.
  for state in JobState:
    if stateName(state) == text:
      return (true, state)
  (false, jsPrepared)

func isTerminal*(state: JobState): bool =
  ## True when the state admits no further execution of the job.
  state in {jsRefused, jsSucceeded, jsCompleted, jsFailed, jsCancelled,
            jsAbandoned, jsUnresolved}

func isActive*(state: JobState): bool =
  ## True when the state owns a running worker.
  state in {jsAccepted, jsRunning}

proc recordJson*(record: JobRecord): JsonNode =
  ## The durable document of a job record.
  var root = newJObject()
  root["schema_version"] = newJInt(1)
  root["job_id"] = newJString(record.jobId)
  root["state"] = newJString(stateName(record.state))
  root["state_reason"] = newJString(record.stateReason)
  root["operator"] = newJString(record.operatorIdentity)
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
  root["attempt"] = newJInt(if record.attempt > 0: record.attempt else: 1)
  root["authority"] = newJObject()
  root["authority"]["path"] = newJString(record.authorityPath)
  root["authority"]["digest"] = newJString(record.authorityDigest)
  root["authority"]["operator"] = newJString(record.authorityOperator)
  root["authority"]["expires_at"] = newJString(record.authorityExpiresAt)
  root["allow_wake"] = newJBool(record.allowWake)
  root["source"] = newJObject()
  root["source"]["version"] = newJString(record.sourceVersion)
  root["source"]["commit"] = newJString(record.sourceCommit)
  root["executable"] = newJObject()
  root["executable"]["path"] = newJString(record.executablePath)
  root["executable"]["digest"] = newJString(record.executableDigest)
  root["pinned_executable"] = newJObject()
  root["pinned_executable"]["path"] = newJString(record.pinnedExecutable)
  root["pinned_executable"]["digest"] =
    newJString(record.pinnedExecutableDigest)
  root["request_identity"] = newJString(record.requestIdentity)
  root["supervision"] = newJObject()
  root["supervision"]["service_pid"] = newJInt(record.servicePid)
  root["supervision"]["worker_pid"] = newJInt(record.workerPid)
  root["supervision"]["worker_start_ticks"] = newJString(record.workerStartTicks)
  root["supervision"]["supervisor"] = newJString(record.supervisor)
  root["supervision"]["unit"] = newJString(record.workerUnit)
  root["supervision"]["invocation_id"] = newJString(record.workerInvocationId)
  root["supervision"]["boot_id"] = newJString(record.workerBootId)
  root["created_at"] = newJString(record.createdAt)
  root["updated_at"] = newJString(record.updatedAt)
  root["terminal_at"] = newJString(record.terminalAt)
  root["progress"] = newJObject()
  root["progress"]["bytes_read"] = newJString(record.progressBytesRead)
  root

proc recordFromJson*(node: JsonNode): tuple[ok: bool, record: JobRecord,
                                             reason: string] =
  ## Read a job record back from its durable document.
  ##
  ## A record that does not carry the identity of its job is refused: a
  ## registry entry without an identity cannot be bound to anything, and
  ## reading it as an empty record would invent a job.
  if node.kind != JObject:
    return (false, JobRecord(), "the job record is not a JSON object")
  let jobId = textField(node, "job_id")
  if jobId.len == 0:
    return (false, JobRecord(), "the job record names no job identity")
  let parsedState = parseState(textField(node, "state"))
  if not parsedState.ok:
    return (false, JobRecord(),
      "the job record states the unknown state " & textField(node, "state"))
  var record = JobRecord(jobId: jobId, state: parsedState.state)
  record.stateReason = textField(node, "state_reason")
  record.operatorIdentity = textField(node, "operator")
  if node.hasKey("device") and node["device"].kind == JObject:
    let device = node["device"]
    record.deviceKey = textField(device, "key")
    record.deviceWwn = textField(device, "wwn")
    record.deviceSerial = textField(device, "serial")
    record.deviceModel = textField(device, "model")
    record.registration = textField(device, "registration")
    record.capacityBytes = textField(device, "capacity_bytes")
  record.operation = textField(node, "operation")
  record.policyVersion = textField(node, "policy_version")
  record.profile = textField(node, "profile")
  # A record published before the attempt was stated is the job's attempt 1:
  # the service never re-attempts a job, so that is the attempt it had.
  record.attempt = 1
  if node.hasKey("attempt") and node["attempt"].kind == JInt and
     node["attempt"].getInt > 0:
    record.attempt = node["attempt"].getInt
  if node.hasKey("authority") and node["authority"].kind == JObject:
    let authority = node["authority"]
    record.authorityPath = textField(authority, "path")
    record.authorityDigest = textField(authority, "digest")
    record.authorityOperator = textField(authority, "operator")
    record.authorityExpiresAt = textField(authority, "expires_at")
  if node.hasKey("allow_wake") and node["allow_wake"].kind == JBool:
    record.allowWake = node["allow_wake"].getBool
  if node.hasKey("source") and node["source"].kind == JObject:
    record.sourceVersion = textField(node["source"], "version")
    record.sourceCommit = textField(node["source"], "commit")
  if node.hasKey("executable") and node["executable"].kind == JObject:
    record.executablePath = textField(node["executable"], "path")
    record.executableDigest = textField(node["executable"], "digest")
  # ---- the binding of the job to its implementation and its request ----------
  #
  # Both members are written by `recordJson`, and a reader that skipped them
  # lost the two identities a worker is admitted against: the content-addressed
  # executable the job is bound to, and the digest of the normalized request
  # that was claimed once. Losing them silently reduced the durable record to a
  # partial one, so the roundtrip has to be complete in both directions.
  if node.hasKey("pinned_executable") and
     node["pinned_executable"].kind == JObject:
    record.pinnedExecutable = textField(node["pinned_executable"], "path")
    record.pinnedExecutableDigest =
      textField(node["pinned_executable"], "digest")
  record.requestIdentity = textField(node, "request_identity")
  if node.hasKey("supervision") and node["supervision"].kind == JObject:
    let supervision = node["supervision"]
    if supervision.hasKey("service_pid") and
       supervision["service_pid"].kind == JInt:
      record.servicePid = supervision["service_pid"].getInt
    if supervision.hasKey("worker_pid") and
       supervision["worker_pid"].kind == JInt:
      record.workerPid = supervision["worker_pid"].getInt
    record.workerStartTicks = textField(supervision, "worker_start_ticks")
    record.supervisor = textField(supervision, "supervisor")
    record.workerUnit = textField(supervision, "unit")
    record.workerInvocationId = textField(supervision, "invocation_id")
    record.workerBootId = textField(supervision, "boot_id")
  record.createdAt = textField(node, "created_at")
  record.updatedAt = textField(node, "updated_at")
  record.terminalAt = textField(node, "terminal_at")
  if node.hasKey("progress") and node["progress"].kind == JObject:
    record.progressBytesRead = textField(node["progress"], "bytes_read")
  (true, record, "")

proc publishRecord*(stateDirectory: string, record: JobRecord): bool =
  ## Publish the durable record of one job atomically.
  ensureDirectory(pathsOf(stateDirectory, record.jobId).root) and
    publishAtomic(pathsOf(stateDirectory, record.jobId).record,
                  record.recordJson.pretty(2) & "\n")

proc readRecord*(stateDirectory, jobId: string):
                tuple[ok: bool, record: JobRecord, reason: string] =
  ## Read the durable record of one job.
  if jobId.len == 0 or not jobId.startsWith(JobDirectoryPrefix):
    return (false, JobRecord(), "the job identity is not a job identity")
  let read = readJsonDocument(pathsOf(stateDirectory, jobId).record,
                              JobRecordLimitBytes)
  if not read.ok:
    return (false, JobRecord(), read.reason)
  let parsed = recordFromJson(read.node)
  if not parsed.ok:
    return (false, JobRecord(), parsed.reason)
  if parsed.record.jobId != jobId:
    return (false, JobRecord(), "the record of the job " & jobId &
      " names the job " & parsed.record.jobId)
  (true, parsed.record, "")

proc listJobIds*(stateDirectory: string): seq[string] =
  ## Every job identity the registry holds, oldest name first.
  result = @[]
  let jobsDirectory = stateDirectory / "jobs"
  if not dirExists(jobsDirectory):
    return
  try:
    for kind, path in walkDir(jobsDirectory, relative = true):
      if kind != pcDir:
        continue
      if not path.startsWith(JobDirectoryPrefix):
        continue
      if fileExists(jobsDirectory / path / "job.json"):
        result.add path
  except CatchableError, OSError:
    discard
  result.sort()

proc publishProgress*(stateDirectory: string, jobId: string,
                      progress: JsonNode): bool =
  ## Publish one progress snapshot atomically.
  ##
  ## The snapshot is the **actual** coverage the reader reported. A scan
  ## that has read nothing publishes nothing, so a dashboard cannot show
  ## progress that did not happen.
  if jobId.len == 0:
    return false
  publishAtomic(pathsOf(stateDirectory, jobId).progress,
                progress.pretty(2) & "\n")

proc readProgress*(stateDirectory, jobId: string):
                   tuple[ok: bool, progress: JobProgress, reason: string] =
  ## Read the last published progress snapshot of one job.
  ##
  ## The snapshot is read under `ProgressLimitBytes`, the same bound that
  ## makes it a snapshot rather than a log: a document larger than that is
  ## refused, not truncated, because a truncated progress record would
  ## report coverage that was never published.
  let read = readJsonDocument(pathsOf(stateDirectory, jobId).progress,
                              ProgressLimitBytes)
  if not read.ok:
    return (false, JobProgress(), read.reason)
  let node = read.node
  var progress = JobProgress()
  progress.publishedAt = textField(node, "published_at")
  progress.stage = textField(node, "stage")
  progress.bytesRead = textField(node, "bytes_read")
  progress.capacityBytes = textField(node, "capacity_bytes")
  if node.hasKey("percent_basis_points") and
     node["percent_basis_points"].kind == JInt:
    progress.percentBasisPoints = node["percent_basis_points"].getInt
  progress.throughputBytesPerSecond = textField(node, "bytes_per_second")
  if node.hasKey("elapsed_seconds") and node["elapsed_seconds"].kind == JInt:
    progress.elapsedSeconds = node["elapsed_seconds"].getInt
  progress.remainingSeconds = textField(node, "remaining_seconds")
  progress.temperature = textField(node, "temperature_celsius")
  progress.temperatureStatus = textField(node, "temperature_status")
  progress.readErrors = textField(node, "read_errors")
  progress.admissionState = textField(node, "admission_state")
  progress.executionState = textField(node, "execution_state")
  if node.hasKey("worker_pid") and node["worker_pid"].kind == JInt:
    progress.workerPid = node["worker_pid"].getInt
  progress.reason = textField(node, "reason")
  (true, progress, "")

proc publishTerminalOnce*(stateDirectory, jobId: string, document: JsonNode):
                          tuple[ok: bool, reason: string] =
  ## Publish the terminal receipt of one job **once**.
  ##
  ## The receipt is immutable: a second attempt to publish one for the same
  ## job fails and leaves the first receipt in place, so a failed worker can
  ## never replace the receipt of a job that already reached a terminal
  ## disposition.
  ##
  ## Exclusivity is the kernel's, not a check-then-act. `rename` replaces its
  ## destination, so two publishers that both passed a `fileExists` test
  ## would both "succeed" and the later one would silently overwrite the
  ## earlier receipt. The claim file below is created with `O_CREAT|O_EXCL`,
  ## so exactly one publisher can reach the rename; every other one is told
  ## that the receipt is claimed and immutable. The content itself is still
  ## published by write-then-rename, so a reader never sees half a receipt.
  let paths = pathsOf(stateDirectory, jobId)
  if not ensureDirectory(paths.root):
    return (false, "the job directory could not be created")
  if fileExists(paths.terminal):
    return (false, "the terminal receipt of the job " & jobId &
      " already exists and is immutable")
  let claimPath = paths.terminal & ".claim"
  let claimFd = posix.open(claimPath.cstring,
                           O_WRONLY or O_CREAT or O_EXCL,
                           Mode(S_IRUSR or S_IWUSR))
  if claimFd < 0:
    return (false, "the terminal receipt of the job " & jobId &
      " is claimed by another publisher and is immutable")
  discard posix.close(claimFd)
  let temporary = paths.terminal & ".tmp." & $getCurrentProcessId()
  var file: File
  if not open(file, temporary, fmWrite):
    return (false, "the terminal receipt could not be written")
  try:
    file.write(document.pretty(2) & "\n")
    file.flushFile()
  finally:
    file.close()
  try:
    moveFile(temporary, paths.terminal)
  except CatchableError, OSError:
    try:
      removeFile(temporary)
    except CatchableError, OSError:
      discard
    return (false, "the terminal receipt could not be published")
  (true, "")

proc readTerminal*(stateDirectory, jobId: string):
                   tuple[ok: bool, node: JsonNode, reason: string] =
  ## Read the terminal receipt of one job, when one was published.
  readJsonDocument(pathsOf(stateDirectory, jobId).terminal,
                   TerminalReceiptLimitBytes)

proc newJobId*(sequence: int): string =
  ## A fresh job identity.
  ##
  ## The identity is derived from the instant and a sequence number, so
  ## that two jobs accepted in the same second have distinct identities
  ## and a reader can order them without reading their content.
  let stamp = getTime().utc.format("yyyyMMdd'T'HHmmss'Z'")
  JobDirectoryPrefix & stamp & "-" & align($sequence, 4, '0')
