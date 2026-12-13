## The worker entry point of the Ironkeeper service.
##
## A worker executes **one** job. It is started by the service as
## `ironkeeper service-worker --job <service-owned job directory>` and it
## owns nothing but that directory: it reads the frozen manifest, executes
## it through the incumbent attestation implementation (which acquires the
## guard, the admission reservation and the verified descriptor itself),
## publishes bounded progress snapshots and then publishes the terminal
## receipt **once**.
##
## No authorization travels through a command string: the worker resolves
## the subject, the registration and the maintenance authority from the
## manifest and from the host, exactly as the operator-facing run does.

import std/[json, os, strutils, times]

import ironkeeper/cli/attest as attestmod
from ironkeeper/service/atomic import publishAtomic, publishExclusive,
  readJsonDocument, syncDirectory, utcNow, textField
from ironkeeper/service/checkpoint import Checkpoint, publishCheckpoint,
  checkpointPath, CheckpointIntervalSeconds
from ironkeeper/service/pinning import digestOfFile
from ironkeeper/service/units import bootIdentity, UnitPrefix, UnitSuffix
from ironkeeper/service/jobs import JobPaths, pathsOf, readRecord,
  readTerminal, publishRecord, publishProgress, publishTerminalOnce,
  JobRecord, JobState, stateName, parseState, isTerminal
from ironkeeper/service/workers import processStartTicks
from ironkeeper/storage/attestation/surface import SurfaceProgress
from ironkeeper/storage/identity import Selector, skPath
from ironkeeper/storage/sysfs import defaultRoots
from ironkeeper/core/errors import IrkErrorImpl, EInvalidInvocation

const
  FixtureAuthorityEnv* = "IRONKEEPER_FIXTURE_AUTHORITY"
    ## The environment variable through which a **test build** may name the
    ## invocation-owned fixture of a worker. A production build does not
    ## read it at all: the field does not exist in that compilation.
  CustodyFileName* = "custody.json"
    ## The durable custody identity a worker establishes for itself inside
    ## its own job directory, **before** it enters admission.

proc jobContext(jobDirectory: string):
                tuple[ok: bool, stateDirectory: string, jobId: string,
                      paths: JobPaths, reason: string] =
  ## The durable context of the job a worker was started for.
  ##
  ## The job directory is the **only** input, and it is the directory the
  ## service created. The job identity is its own name, which is what makes
  ## a record and a receipt bindable to each other.
  if jobDirectory.len == 0 or not dirExists(jobDirectory):
    return (false, "", "", JobPaths(), "the job directory does not exist")
  let jobId = lastPathPart(jobDirectory)
  let jobsRoot = parentDir(jobDirectory)
  let stateDirectory = parentDir(jobsRoot)
  if lastPathPart(jobsRoot) != "jobs":
    return (false, "", "", JobPaths(),
      "the job directory is not inside a jobs directory")
  (true, stateDirectory, jobId, pathsOf(stateDirectory, jobId), "")

proc publishProgressSnapshot(stateDirectory, jobId: string,
                             progress: SurfaceProgress, stage: string) =
  ## Publish one bounded progress snapshot of the running scan.
  ##
  ## Every value is a **measured** value. The coverage is what the reader
  ## reported, the throughput is derived from that coverage and the elapsed
  ## time, and the remaining time is derived from the same measured
  ## throughput. A value that was not measured is published as the empty
  ## string, never as zero and never as a plausible-looking number.
  var root = newJObject()
  root["published_at"] = newJString(utcNow())
  root["stage"] = newJString(stage)
  root["bytes_read"] = newJString($progress.bytesRead)
  root["capacity_bytes"] = newJString($progress.capacityBytes)
  root["percent_basis_points"] = newJInt(progress.percentComplete * 100)
  root["elapsed_seconds"] = newJInt(progress.elapsedMs div 1000)
  root["bytes_per_second"] = newJString("")
  root["remaining_seconds"] = newJString("")
  if progress.elapsedMs > 0 and progress.bytesRead > 0:
    let bytesPerSecond = (progress.bytesRead * 1000'u64) div
      uint64(progress.elapsedMs)
    root["bytes_per_second"] = newJString($bytesPerSecond)
    if bytesPerSecond > 0 and progress.capacityBytes > progress.bytesRead:
      let remaining = (progress.capacityBytes - progress.bytesRead) div
        bytesPerSecond
      root["remaining_seconds"] = newJString($remaining)
  # The temperature of the running scan is observed on the incumbent
  # schedule and published in the receipt; the transfer boundary itself
  # carries no thermal observation, so none is claimed here.
  root["temperature_celsius"] = newJString("")
  root["temperature_status"] = newJString("observed_periodically_in_receipt")
  root["read_errors"] = newJString("")
  root["admission_state"] = newJString("decided_by_the_worker")
  root["execution_state"] = newJString("running")
  root["worker_pid"] = newJInt(getCurrentProcessId())
  discard publishProgress(stateDirectory, jobId, root)

proc publishDisposition*(stateDirectory, jobId: string, document: JsonNode,
                         disposition: JobState, reason: string): bool =
  ## Publish the terminal receipt of the job, once, and record its state.
  ##
  ## The receipt is immutable: when one already exists the second
  ## publication fails and the existing receipt stands.
  ##
  ## A **failed publication may never produce a successful job state.** The
  ## success of an operation is carried by its receipt, so a job whose
  ## receipt could not be published has no evidence of success and must not
  ## be reported as succeeded: it is reported as failed, with the publication
  ## failure as the reason. Every other disposition is still recorded, so a
  ## failed worker can never leave the job looking as though it were still
  ## running.
  var receipt = document
  if receipt.kind != JObject:
    receipt = newJObject()
  receipt["service_disposition"] = newJString(stateName(disposition))
  receipt["service_job_id"] = newJString(jobId)
  let published = publishTerminalOnce(stateDirectory, jobId, receipt)
  var record = readRecord(stateDirectory, jobId)
  if not record.ok:
    return published.ok
  var updated = record.record
  if published.ok:
    updated.state = disposition
    updated.stateReason = reason
    updated.updatedAt = utcNow()
  else:
    # ---- terminal-state conservation ---------------------------------------
    #
    # An authoritative terminal receipt that already exists **always**
    # dominates a later unsuccessful publication attempt, including a
    # duplicate success publication by an unauthorised or racing process. The
    # state the receipt publishes is the only state this job may carry, and a
    # refused second publication never rewrites it.
    let existing = readTerminal(stateDirectory, jobId)
    if existing.ok:
      updated.stateReason = "a second terminal publication was refused: " &
        published.reason & "; the published receipt stands"
    elif disposition == jsSucceeded:
      # Success without its durable receipt is not a success.
      updated.state = jsFailed
      updated.stateReason = "the operation reached a successful execution " &
        "but its terminal receipt could not be published, so the job is not " &
        "reported as succeeded: " & published.reason
      updated.updatedAt = utcNow()
    else:
      # No receipt exists at all. The job still moves to the disposition the
      # worker reached, so a failed worker can never leave the job looking as
      # though it were still running, and the reason names the missing
      # receipt.
      updated.state = disposition
      updated.stateReason = "the terminal receipt could not be published: " &
        published.reason
      updated.updatedAt = utcNow()
  if updated.updatedAt.len == 0:
    updated.updatedAt = utcNow()
  if updated.terminalAt.len == 0:
    updated.terminalAt = updated.updatedAt
  discard publishRecord(stateDirectory, updated)
  published.ok

type
  DurableAttempt* = ref object
    ## The crash-durable state of **one attempt** of one job.
    ##
    ## The live `progress.json` snapshot and this record answer two different
    ## questions: the snapshot says what the worker is doing *now*, and the
    ## checkpoint says what survived. They are therefore published on two
    ## schedules, and the checkpoint is the only one whose publication cost is
    ## paid for with synchronisation.
    jobDirectory*: string
    paths*: JobPaths
    record*: JobRecord
    manifestDigest*: string
    sequence*: int
      ## The last sequence whose publication was **acknowledged**.
    lastPublishedAt*: float
    startedAt*: string
    acknowledgedCoverage*: string
      ## The covered range of the last acknowledged checkpoint.
    observedCoverage*: string
      ## The most recent coverage the reader reported. It may be newer than
      ## `acknowledgedCoverage`, and the two are never conflated.
    lastCapacity*: string
    lastStage*: string
    failures*: int

proc newDurableAttempt*(jobDirectory: string, paths: JobPaths,
                        record: JobRecord): DurableAttempt =
  ## The durable attempt record of one worker.
  result = DurableAttempt(jobDirectory: jobDirectory, paths: paths,
                          record: record, sequence: 0, lastPublishedAt: 0.0,
                          startedAt: utcNow(), acknowledgedCoverage: "",
                          observedCoverage: "", lastCapacity: "",
                          lastStage: "", failures: 0)
  let digest = digestOfFile(paths.manifest)
  result.manifestDigest = if digest.ok: digest.digest else: ""

proc publishDurableCheckpoint*(attempt: DurableAttempt, bytesRead,
                               capacityBytes: uint64, stage: string,
                               force: bool): bool =
  ## Publish one durable checkpoint, when it is due or when it is forced.
  ##
  ## A checkpoint is due every `CheckpointIntervalSeconds` and at every
  ## terminal boundary. Its coverage is the bytes the reader **returned**;
  ## the next offset is that same offset, because the reader is sequential
  ## and its next transfer starts exactly there. A publication whose
  ## synchronisation fails is not acknowledged: the sequence is rolled back
  ## and the acknowledged coverage is left where it was.
  attempt.observedCoverage = $bytesRead
  attempt.lastCapacity = $capacityBytes
  attempt.lastStage = stage
  let now = epochTime()
  if not force and attempt.sequence > 0 and
     now - attempt.lastPublishedAt < float(CheckpointIntervalSeconds):
    return true
  inc attempt.sequence
  var checkpoint = Checkpoint(jobId: attempt.record.jobId, attempt: 1,
    sequence: attempt.sequence,
    deviceKey: attempt.record.deviceKey,
    registration: attempt.record.registration,
    deviceBootId: bootIdentity(),
    capacityBytes: $capacityBytes,
    # The transfer alignment was not reported to this consumer, so it is
    # recorded as unobserved rather than guessed from the coverage.
    alignmentBytes: "", alignmentObserved: false,
    coveredBytes: $bytesRead, nextOffset: $bytesRead,
    complete: capacityBytes > 0 and bytesRead == capacityBytes,
    readErrors: "",
    manifest: attempt.paths.manifest,
    manifestDigest: attempt.manifestDigest,
    authorityDocument: attempt.record.authorityPath,
    authorityDigest: attempt.record.authorityDigest,
    authorityExpiresAt: attempt.record.authorityExpiresAt,
    executablePath: (if attempt.record.pinnedExecutable.len > 0:
                       attempt.record.pinnedExecutable
                     else: attempt.record.executablePath),
    executableDigest: (if attempt.record.pinnedExecutableDigest.len > 0:
                         attempt.record.pinnedExecutableDigest
                       else: attempt.record.executableDigest),
    unit: attempt.record.workerUnit,
    invocationId: attempt.record.workerInvocationId,
    workerBootId: bootIdentity(),
    workerPid: getCurrentProcessId(),
    workerStartTicks: processStartTicks(getCurrentProcessId()),
    stage: stage, startedAt: attempt.startedAt, observedAt: utcNow())
  let published = publishCheckpoint(checkpointPath(attempt.jobDirectory),
                                    checkpoint)
  if not published.ok:
    dec attempt.sequence
    inc attempt.failures
    stderr.writeLine("service-worker: the durable checkpoint " &
      $checkpoint.sequence & " of the job " & attempt.record.jobId &
      " could not be published, so no advancement is acknowledged: " &
      published.reason)
    return false
  attempt.lastPublishedAt = now
  attempt.acknowledgedCoverage = checkpoint.coveredBytes
  true

proc sealDurableCheckpoint*(attempt: DurableAttempt): bool =
  ## Publish the checkpoint of the **terminal** boundary.
  ##
  ## The coverage is the last one the reader reported, never more: a terminal
  ## checkpoint that claimed a byte the reader did not return would be a
  ## completion with no evidence behind it.
  var bytes = 0'u64
  var capacity = 0'u64
  try:
    if attempt.observedCoverage.len > 0:
      bytes = parseBiggestUInt(attempt.observedCoverage).uint64
    if attempt.lastCapacity.len > 0:
      capacity = parseBiggestUInt(attempt.lastCapacity).uint64
  except ValueError:
    discard
  publishDurableCheckpoint(attempt, bytes, capacity,
                           (if attempt.lastStage.len > 0: attempt.lastStage
                            else: "terminal"), true)

proc unitBinding(): tuple[unit, invocationId, bootId: string] =
  ## The systemd identity the **kernel** reports for this process.
  ##
  ## It is not taken from a command line: `INVOCATION_ID` is placed in the
  ## environment by systemd itself when it starts a service, and the unit
  ## name is read from this process's own cgroup. A worker therefore states
  ## the unit it really belongs to, not one it was told to claim.
  let invocation = getEnv("INVOCATION_ID")
  let boot = bootIdentity()
  var unit = ""
  try:
    for line in readFile("/proc/self/cgroup").splitLines():
      let separator = line.find("::")
      if separator < 0:
        continue
      for component in line[separator + 2 .. ^1].split('/'):
        if component.startsWith(UnitPrefix) and component.endsWith(UnitSuffix):
          unit = component
  except CatchableError, OSError:
    discard
  (unit, invocation, boot)

proc establishCustody*(paths: JobPaths, record: JobRecord):
                       tuple[ok: bool, reason: string] =
  ## Establish the durable custody identity of this worker, **exclusively**.
  ##
  ## The custody document is created with `O_CREAT|O_EXCL`, so exactly one
  ## worker can create it. A worker that finds it already published adopts it
  ## only when it names **this** process (same pid, same kernel start time):
  ## that is the idempotent re-entry of one worker, not a second claim.
  ##
  ## The identity binds the job, the unit, the systemd invocation, the boot,
  ## the pid, the kernel start time and the digest of the running executable.
  ## A worker that cannot establish it has no custody to hold, and an
  ## operation without custody is not admitted: it exits without writing any
  ## authoritative state.
  result.ok = false
  let pid = getCurrentProcessId()
  let ticks = processStartTicks(pid)
  if ticks.len == 0:
    result.reason = "the kernel start time of this worker is not readable, " &
      "so its custody identity cannot be established"
    return
  if record.workerPid > 0 and record.workerPid != pid:
    result.reason = "the job " & record.jobId & " is held by the worker " &
      $record.workerPid & ", and this process is " & $pid
    return
  let binding = unitBinding()
  if record.workerInvocationId.len > 0 and binding.invocationId.len > 0 and
     record.workerInvocationId != binding.invocationId:
    result.reason = "the job " & record.jobId & " is bound to the systemd " &
      "invocation " & record.workerInvocationId & " and this process runs in " &
      binding.invocationId
    return
  let running = digestOfFile("/proc/self/exe")
  var document = newJObject()
  document["schema_version"] = newJInt(2)
  document["job_id"] = newJString(record.jobId)
  document["pid"] = newJInt(pid)
  document["start_ticks"] = newJString(ticks)
  document["unit"] = newJString(binding.unit)
  document["invocation_id"] = newJString(binding.invocationId)
  document["boot_id"] = newJString(binding.bootId)
  document["supervised_by"] = newJString(
    if binding.unit.len > 0: "systemd" else: "none")
  document["pinned_executable"] = newJString(
    if record.pinnedExecutable.len > 0: record.pinnedExecutable
    else: record.executablePath)
  document["pinned_executable_digest"] = newJString(
    if record.pinnedExecutableDigest.len > 0: record.pinnedExecutableDigest
    elif running.ok: running.digest
    else: record.executableDigest)
  document["running_executable_digest"] = newJString(
    if running.ok: running.digest else: "")
  document["source_commit"] = newJString(record.sourceCommit)
  document["manifest"] = newJString(paths.manifest)
  document["established_at"] = newJString(utcNow())
  let claimed = publishExclusive(paths.root / CustodyFileName,
                                 document.pretty(2) & "\n")
  if claimed.ok:
    result.ok = true
    return
  # The claim exists. It is adopted only by the very process it names.
  let existing = readJsonDocument(paths.root / CustodyFileName, 64 * 1024)
  if not existing.ok:
    result.reason = "the custody identity of the job " & record.jobId &
      " exists and could not be read: " & existing.reason
    return
  var heldPid = 0
  if existing.node.hasKey("pid") and existing.node["pid"].kind == JInt:
    heldPid = existing.node["pid"].getInt
  let heldTicks = textField(existing.node, "start_ticks")
  if heldPid == pid and heldTicks == ticks:
    result.ok = true
    return
  result.reason = "the custody of the job " & record.jobId & " is held by " &
    "the process " & $heldPid & " with the start time " & heldTicks &
    ", and this process is " & $pid & " with " & ticks

proc runWorker*(jobDirectory: string): int =
  ## Execute the job of one service-owned directory.
  ##
  ## The worker never resumes a terminal job: a job whose receipt exists is
  ## a job that already reached a disposition, and running it again would
  ## produce a second attestation for one authorisation.
  let context = jobContext(jobDirectory)
  if not context.ok:
    stderr.writeLine("service-worker: " & context.reason)
    return 2
  let stored = readRecord(context.stateDirectory, context.jobId)
  if not stored.ok:
    stderr.writeLine("service-worker: " & stored.reason)
    return 2
  var current = stored.record
  if isTerminal(current.state):
    stderr.writeLine("service-worker: the job " & context.jobId &
      " is already " & stateName(current.state) & " and is not re-executed")
    return 3
  if not fileExists(context.paths.manifest):
    let failure = publishDisposition(context.stateDirectory, context.jobId,
      newJObject(), jsFailed, "the frozen manifest of the job is absent")
    discard failure
    stderr.writeLine("service-worker: the frozen manifest is absent")
    return 4
  # ---- custody before admission ----------------------------------------------
  #
  # The custody identity is established **before** the job is reported as
  # running and before the guard is acquired. The service publishes the
  # record first and starts the worker second, so the record always exists
  # here; it is the worker's own durable identity that this step adds.
  let custody = establishCustody(context.paths, current)
  if not custody.ok:
    # A worker without custody writes **nothing**: no job state, no progress
    # and no receipt. Another worker's authoritative job state is not this
    # process's to change, and a duplicate publisher must not be able to
    # manufacture a disposition for a job it does not own.
    stderr.writeLine("service-worker: " & custody.reason)
    return 5
  let binding = unitBinding()
  if current.workerUnit.len == 0:
    current.workerUnit = binding.unit
  if current.workerInvocationId.len == 0:
    current.workerInvocationId = binding.invocationId
  if current.workerBootId.len == 0:
    current.workerBootId = binding.bootId
  current.state = jsRunning
  current.workerPid = getCurrentProcessId()
  current.stateReason = "the worker is executing the frozen manifest"
  current.updatedAt = utcNow()
  discard publishRecord(context.stateDirectory, current)
  # The job directory and its submission record are durable before the first
  # byte is read: the directory is synchronised here, so the checkpoint that
  # will be renamed into it cannot land in a directory entry that never
  # reached the medium.
  discard syncDirectory(context.paths.root)
  var durable = newDurableAttempt(jobDirectory, context.paths, current)

  var options = attestmod.AttestOptions(
    selector: Selector(kind: skPath, value: ""),
    profile: current.profile,
    manifest: context.paths.manifest,
    evidenceDir: jobDirectory,
    roots: defaultRoots(),
    # The operation selects the policy, and the operation is the one the
    # service recorded when it froze the manifest.
    mediaQualification: current.operation == "media_qualification",
    allowWake: current.allowWake)
  options.progressSink = proc (progress: SurfaceProgress, stage: string) =
    publishProgressSnapshot(context.stateDirectory, context.jobId, progress,
                            stage)
    # The snapshot above is for a human reading the dashboard; the checkpoint
    # below is for a restart, and it is published on its own schedule.
    discard publishDurableCheckpoint(durable, progress.bytesRead,
                                     progress.capacityBytes, stage, false)
  when defined(ironkeeperTestSeams):
    # Only a test build reads the fixture authority, and only through the
    # inherited environment of the service that started this worker. The
    # production artefact has no such field.
    options.fixtureAuthority = getEnv(FixtureAuthorityEnv)

  try:
    let result = attestmod.cmdAttestRun(options)
    let latest = readRecord(context.stateDirectory, context.jobId)
    var disposition = if result.exitCode == 0: jsSucceeded else: jsFailed
    let admission =
      if result.document.hasKey("admission_decision") and
         result.document["admission_decision"].kind == JString:
        result.document["admission_decision"].getStr
      else:
        ""
    # A decided refusal is not a failed execution: the operation was judged
    # and denied, and the denial is its terminal disposition.
    if admission in ["denied", "refused", "refusal", "not_admitted"]:
      disposition = jsRefused
    if latest.ok and
       latest.record.stateReason.contains("cancellation requested") and
       disposition == jsFailed:
      disposition = jsCancelled
    let published = publishDisposition(context.stateDirectory, context.jobId,
      result.document, disposition,
      "the worker reached the disposition " & stateName(disposition))
    if not published:
      stderr.writeLine("service-worker: the terminal receipt could not be " &
        "published")
      return 1
    if result.exitCode == 0 and disposition == jsSucceeded:
      return 0
    1
  except IrkErrorImpl as error:
    # The incumbent implementation refused the invocation itself: a manifest
    # that names another device, an absent operator authorisation or an
    # unreadable authority. The refusal is the disposition, and it is
    # published as a receipt so that the operator reads why.
    var document = newJObject()
    document["schema_version"] = newJInt(1)
    document["error"] = newJString(error.data.message)
    if error.data.detail.len > 0:
      document["error_detail"] = newJString(error.data.detail)
    let refused = error.data.kind == EInvalidInvocation
    discard publishDisposition(context.stateDirectory, context.jobId, document,
      (if refused: jsRefused else: jsFailed),
      (if refused: "the worker refused the frozen manifest: " &
         error.data.message
       else: "the worker failed: " & error.data.message))
    stderr.writeLine("service-worker: " & error.data.message)
    2
  except CatchableError as error:
    var document = newJObject()
    document["schema_version"] = newJInt(1)
    document["error"] = newJString(error.msg)
    discard publishDisposition(context.stateDirectory, context.jobId, document,
      jsFailed, "the worker failed: " & error.msg)
    stderr.writeLine("service-worker: " & error.msg)
    2
