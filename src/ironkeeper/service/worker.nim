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

import std/[json, os, strutils]

import ironkeeper/cli/attest as attestmod
from ironkeeper/service/atomic import publishAtomic, utcNow, textField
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
  elif disposition == jsSucceeded:
    # Success without its durable receipt is not a success.
    updated.state = jsFailed
    updated.stateReason = "the operation reached a successful execution but " &
      "its terminal receipt could not be published, so the job is not " &
      "reported as succeeded: " & published.reason
  elif readTerminal(stateDirectory, jobId).ok:
    # A receipt that already exists is immutable, and the state it publishes
    # is the only state this job may carry. A refused second publication does
    # not rewrite it.
    updated.stateReason = "a second terminal publication was refused: " &
      published.reason
  else:
    # No receipt exists at all. The job is still moved to the disposition the
    # worker reached, so a failed worker can never leave the job looking as
    # though it were still running, and the reason names the missing receipt.
    updated.state = disposition
    updated.stateReason = "the terminal receipt could not be published: " &
      published.reason
  updated.updatedAt = utcNow()
  if updated.terminalAt.len == 0:
    updated.terminalAt = updated.updatedAt
  discard publishRecord(stateDirectory, updated)
  published.ok

proc establishCustody(paths: JobPaths, record: JobRecord):
                     tuple[ok: bool, reason: string] =
  ## Establish the durable custody identity of this worker.
  ##
  ## A worker acts on a device, so the durable record of **which process**
  ## owns the job has to exist before admission is entered. The identity is
  ## the pid **and** the kernel start time of that pid: a pid alone is not an
  ## identity, because the kernel reuses numbers.
  ##
  ## The custody document is written into the job directory the worker was
  ## started for, and it is written **before** the guard is acquired. A worker
  ## that cannot establish its own identity - because the kernel start time is
  ## unreadable, because the job directory already names a different worker,
  ## or because the document cannot be published - does not enter admission.
  ## It has no custody to hold, and an operation without custody is not
  ## admitted.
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
  var document = newJObject()
  document["schema_version"] = newJInt(1)
  document["job_id"] = newJString(record.jobId)
  document["pid"] = newJInt(pid)
  document["start_ticks"] = newJString(ticks)
  document["supervisor"] = newJString(record.supervisor)
  document["executable"] = newJString(record.executablePath)
  document["executable_digest"] = newJString(record.executableDigest)
  document["source_commit"] = newJString(record.sourceCommit)
  document["manifest"] = newJString(paths.manifest)
  document["established_at"] = newJString(utcNow())
  if not publishAtomic(paths.root / CustodyFileName,
                       document.pretty(2) & "\n"):
    result.reason = "the custody identity of this worker could not be " &
      "published, so no admission is attempted"
    return
  result.ok = true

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
    discard publishDisposition(context.stateDirectory, context.jobId,
      newJObject(), jsFailed, "no custody was established: " & custody.reason)
    stderr.writeLine("service-worker: " & custody.reason)
    return 5
  current.state = jsRunning
  current.workerPid = getCurrentProcessId()
  current.stateReason = "the worker is executing the frozen manifest"
  current.updatedAt = utcNow()
  discard publishRecord(context.stateDirectory, current)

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
