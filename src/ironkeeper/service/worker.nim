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
  checkpointPath, publicationDigest, CheckpointIntervalSeconds
from ironkeeper/service/pinning import digestOfFile
from ironkeeper/service/units import bootIdentity, UnitPrefix, UnitSuffix
from ironkeeper/service/jobs import JobPaths, pathsOf, readRecord,
  readTerminal, publishRecord, publishProgress, publishTerminalOnce,
  JobRecord, JobState, stateName, parseState, isTerminal
from ironkeeper/service/submission import readSubmission
from ironkeeper/service/disposition import classifyReceipt, exitStatusFor
from ironkeeper/service/executor import selectExecutor
from ironkeeper/service/diagnostic_executor import runDiagnosticOperation
from ironkeeper/service/diagnostic_receipt import DiagnosticReceiptIdentity,
  diagnosticReceipt, diagnosticRefusalReceipt
from ironkeeper/storage/safety/policy import opSasDiagnostics, OperationIntent,
  policyVersionOf
from ironkeeper/storage/safety/guard import GuardContext
from ironkeeper/storage/safety/scope import DeploymentSource
from ironkeeper/storage/safety/maintenance import MaintenanceSource,
  observeMaintenance, parseInstant, scopeRoot
from ironkeeper/storage/ownership/collect import CollectionRequest
from ironkeeper/storage/ownership/metadataprobe import ProbeRequest
from ironkeeper/storage/ownership/providers import passiveUndertaking,
  pvResidualSignature
from ironkeeper/storage/types import DeviceRecord

import std/times
from ironkeeper/service/workers import processStartTicks
from ironkeeper/service/progressmath import basisPoints, humanDuration
from ironkeeper/storage/attestation/surface import SurfaceProgress
from ironkeeper/storage/identity import Selector, skPath
when defined(ironkeeperTestSeams):
  from ironkeeper/storage/identity import installFixtureAuthority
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
  # The percentage is exact basis points of **these two counts**. The
  # reader's whole-percent field is not published in its place: a whole
  # percent loses the hundredths a card and an operation are compared on.
  let coverage = basisPoints(progress.bytesRead, progress.capacityBytes)
  root["percent_available"] = newJBool(coverage.ok)
  root["percent_source"] = newJString("bytes_read/capacity_bytes")
  if coverage.ok:
    root["percent_basis_points"] = newJInt(coverage.basisPoints)
  else:
    root["percent_reason"] = newJString(coverage.reason)
  root["elapsed_seconds"] = newJInt(progress.elapsedMs div 1000)
  root["elapsed_human"] = newJString(humanDuration(progress.elapsedMs div 1000))
  root["bytes_per_second"] = newJString("")
  root["remaining_seconds"] = newJString("")
  root["remaining_available"] = newJBool(false)
  if progress.elapsedMs > 0 and progress.bytesRead > 0:
    let bytesPerSecond = (progress.bytesRead * 1000'u64) div
      uint64(progress.elapsedMs)
    root["bytes_per_second"] = newJString($bytesPerSecond)
    if bytesPerSecond > 0 and progress.capacityBytes > progress.bytesRead:
      let remaining = (progress.capacityBytes - progress.bytesRead) div
        bytesPerSecond
      if remaining <= uint64(high(int)):
        root["remaining_seconds"] = newJString($remaining)
        root["remaining_available"] = newJBool(true)
        root["remaining_human"] = newJString(humanDuration(int(remaining)))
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
    elif disposition in {jsSucceeded, jsCompleted}:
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
    acknowledgedPublication*: string
      ## The identity of the **exact publication** of the last acknowledged
      ## checkpoint. It is the digest of the bytes that were synchronised, so a
      ## terminal acknowledgement that names it names one publication and not
      ## any checkpoint that happens to cover the same range.
    observedCoverage*: string
      ## The most recent coverage the reader reported. It may be newer than
      ## `acknowledgedCoverage`, and the two are never conflated.
    lastCapacity*: string
    lastStage*: string
    observedAlignment*: string
      ## The transfer alignment the reader reported, or the empty string when
      ## it reported none. Empty is not zero.
    observedAlignmentObserved*: bool
    observedTransfer*: string
      ## The size of one transfer the reader reported, or the empty string.
    sealed*: bool
      ## True only when a **terminal** checkpoint was acknowledged durable.
    sealedSource*: string
      ## Where the sealed coverage came from: `terminal_outcome` when the final
      ## reader outcome stated it, `last_observed_progress` when the run
      ## produced no outcome at all and only an observation exists.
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

proc publishAttemptCheckpoint(attempt: DurableAttempt, coveredBytes,
                              capacityBytes: uint64, alignmentBytes: int,
                              alignmentObserved: bool, transferBytes: int,
                              readErrors, stage, coverageSource: string,
                              complete: bool): tuple[ok: bool, reason: string] =
  ## Publish one checkpoint of this attempt and acknowledge it only when the
  ## durable publication succeeded.
  ##
  ## The sequence is advanced **before** the publication and rolled back when
  ## it is not acknowledged, so the durable record never carries a sequence
  ## whose content was not published. `acknowledgedCoverage` moves only on an
  ## acknowledged publication: observed coverage and acknowledged durable
  ## coverage are two different facts and are never conflated.
  inc attempt.sequence
  var alignmentText = ""
  if alignmentObserved:
    alignmentText = $alignmentBytes
  var transferText = ""
  if transferBytes > 0:
    transferText = $transferBytes
  let checkpoint = Checkpoint(jobId: attempt.record.jobId, attempt: 1,
    sequence: attempt.sequence,
    deviceKey: attempt.record.deviceKey,
    registration: attempt.record.registration,
    deviceBootId: bootIdentity(),
    capacityBytes: $capacityBytes,
    alignmentBytes: alignmentText,
    alignmentObserved: alignmentObserved and alignmentBytes > 0,
    coveredBytes: $coveredBytes, nextOffset: $coveredBytes,
    complete: complete,
    readErrors: readErrors,
    coverageSource: coverageSource,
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
    return (false, published.reason)
  attempt.lastPublishedAt = epochTime()
  attempt.acknowledgedCoverage = checkpoint.coveredBytes
  attempt.acknowledgedPublication = publicationDigest(checkpoint)
  attempt.lastStage = stage
  (true, "")

proc publishDurableCheckpoint*(attempt: DurableAttempt, progress: SurfaceProgress,
                               stage: string, force: bool): bool =
  ## Publish one durable checkpoint, when it is due or when it is forced.
  ##
  ## A checkpoint is due every `CheckpointIntervalSeconds` and at every
  ## terminal boundary. Its coverage is the bytes the reader **returned**;
  ## the next offset is that same offset, because the reader is sequential
  ## and its next transfer starts exactly there. The transfer geometry is the
  ## geometry the reader reported, or it is recorded as unobserved. A
  ## publication whose synchronisation fails is not acknowledged: the
  ## sequence is rolled back and the acknowledged coverage is left where it
  ## was.
  ##
  ## A periodic checkpoint never claims completion: completion is the word of
  ## the **final reader outcome** alone, and it is sealed by
  ## `sealDurableCheckpoint`.
  attempt.observedCoverage = $progress.bytesRead
  attempt.lastCapacity = $progress.capacityBytes
  attempt.observedAlignmentObserved = progress.alignmentObserved
  attempt.observedAlignment = (if progress.alignmentObserved:
                                 $progress.alignmentBytes
                               else: "")
  attempt.observedTransfer = (if progress.transferBytes > 0:
                                $progress.transferBytes
                              else: "")
  let now = epochTime()
  if not force and attempt.sequence > 0 and
     now - attempt.lastPublishedAt < float(CheckpointIntervalSeconds):
    return true
  attempt.publishAttemptCheckpoint(progress.bytesRead, progress.capacityBytes,
    progress.alignmentBytes, progress.alignmentObserved,
    progress.transferBytes, "", stage, "periodic_progress", false).ok

proc numericTextOf(node: JsonNode, key: string): string =
  ## One numeric member of a document as text, or the empty string.
  ##
  ## A coverage value the outcome publishes as a number and one it publishes as
  ## a decimal string are the same observation; a value that is absent, or is
  ## anything else, is an observation that was not made.
  if node.kind != JObject or not node.hasKey(key):
    return ""
  let value = node[key]
  case value.kind
  of JInt: $value.getInt
  of JString:
    let text = value.getStr
    try:
      discard parseBiggestUInt(text)
      text
    except ValueError:
      ""
  else: ""

proc readErrorEvidence(failure: JsonNode): string =
  ## The read-error evidence of a failed attempt as one bounded statement.
  ##
  ## The offset, the `errno` and the reason are what the reader reported; a
  ## field it did not report is omitted rather than published as zero, because
  ## an `errno` of zero is `ESUCCESS` and would state that nothing failed.
  var parts: seq[string] = @[]
  if failure.kind == JObject:
    if failure.hasKey("offset_bytes") and failure["offset_bytes"].kind == JInt:
      parts.add "offset_bytes=" & $failure["offset_bytes"].getInt
    if failure.hasKey("errno") and failure["errno"].kind == JInt:
      parts.add "errno=" & $failure["errno"].getInt
    if failure.hasKey("category") and failure["category"].kind == JString:
      parts.add "category=" & failure["category"].getStr
    let reason = textField(failure, "reason")
    if reason.len > 0:
      parts.add "reason=" & reason
  parts.join("; ")

proc alignmentValue(attempt: DurableAttempt): int =
  ## The alignment the reader reported, or zero when it reported none.
  if not attempt.observedAlignmentObserved or attempt.observedAlignment.len == 0:
    return 0
  try:
    parseInt(attempt.observedAlignment)
  except ValueError:
    0

proc transferValue(attempt: DurableAttempt): int =
  ## The transfer size the reader reported, or zero when it reported none.
  if attempt.observedTransfer.len == 0:
    return 0
  try:
    parseInt(attempt.observedTransfer)
  except ValueError:
    0

proc sealDurableCheckpoint*(attempt: DurableAttempt, outcome: JsonNode):
                            tuple[ok: bool, coveredBytes, reason: string] =
  ## Seal the checkpoint of the **actual final reader outcome**.
  ##
  ## ## The defect this closes
  ##
  ## The terminal checkpoint used to be the last *periodic* snapshot, and no
  ## terminal seal was ever published at all. A scan that reached the end of a
  ## 2 GiB subject left a checkpoint stating the coverage of its last periodic
  ## snapshot (1561329664 bytes) while its immutable receipt stated the final
  ## contiguous coverage (2147483648 bytes). The two documents disagreed about
  ## how far the same attempt read, and the restart record was the wrong one.
  ##
  ## ## What is sealed now
  ##
  ## The coverage, the capacity, the completion state and the read-error
  ## evidence are taken from the **outcome document the terminal receipt is
  ## built from** - the same observation at the same instant - so the terminal
  ## checkpoint and the terminal receipt cannot disagree. The transfer geometry
  ## is the geometry the reader actually reported during the run.
  ##
  ## An outcome that states no contiguous coverage seals **nothing** and says
  ## why: the last periodic snapshot is not a substitute for a final outcome,
  ## and sealing it would publish a completion whose evidence does not exist.
  if attempt.sealed:
    return (true, attempt.acknowledgedCoverage, "")
  var covered = ""
  var capacity = ""
  var complete = false
  if outcome.kind == JObject and outcome.hasKey("coverage") and
     outcome["coverage"].kind == JObject:
    covered = numericTextOf(outcome["coverage"], "bytes_read")
    capacity = numericTextOf(outcome["coverage"], "capacity_bytes")
    if outcome["coverage"].hasKey("complete") and
       outcome["coverage"]["complete"].kind == JBool:
      complete = outcome["coverage"]["complete"].getBool
  if covered.len == 0:
    return (false, "", "the final reader outcome states no contiguous coverage, " &
      "so no terminal checkpoint is sealed from it")
  var coveredBytes = 0'u64
  var capacityBytes = 0'u64
  try:
    coveredBytes = parseBiggestUInt(covered).uint64
    if capacity.len > 0:
      capacityBytes = parseBiggestUInt(capacity).uint64
  except ValueError:
    return (false, "", "the final reader outcome carries a non-numeric extent")
  if capacityBytes > 0 and coveredBytes > capacityBytes:
    return (false, "", "the final reader outcome claims more coverage than the " &
      "capacity it states")
  var errors = ""
  if outcome.hasKey("failure") and outcome["failure"].kind == JObject:
    errors = readErrorEvidence(outcome["failure"])
  let published = attempt.publishAttemptCheckpoint(coveredBytes, capacityBytes,
    attempt.alignmentValue(), attempt.observedAlignmentObserved,
    attempt.transferValue(), errors, "terminal", "terminal_outcome", complete)
  if not published.ok:
    return (false, "", published.reason)
  attempt.observedCoverage = covered
  attempt.lastCapacity = capacity
  attempt.sealed = true
  attempt.sealedSource = "terminal_outcome"
  (true, covered, "")

proc sealObservedCheckpoint*(attempt: DurableAttempt, stage: string): bool =
  ## Seal the checkpoint of an attempt that produced **no outcome at all**.
  ##
  ## A refusal or an exception before the reader produced an outcome leaves no
  ## final coverage to conserve. In that one case the last observed coverage
  ## *is* the final truth, and the checkpoint says so: its `coverage_source` is
  ## `last_observed_progress`, it never claims completion, and it carries the
  ## terminal stage so that a reader can see what stopped the attempt.
  ##
  ## Nothing is published when nothing was observed: an attempt that read no
  ## byte has no coverage, and a fabricated zero would be a claim about the
  ## medium rather than about the work.
  if attempt.sealed:
    return true
  if attempt.observedCoverage.len == 0:
    return false
  var coveredBytes = 0'u64
  var capacityBytes = 0'u64
  try:
    coveredBytes = parseBiggestUInt(attempt.observedCoverage).uint64
    if attempt.lastCapacity.len > 0:
      capacityBytes = parseBiggestUInt(attempt.lastCapacity).uint64
  except ValueError:
    return false
  let published = attempt.publishAttemptCheckpoint(coveredBytes, capacityBytes,
    attempt.alignmentValue(), attempt.observedAlignmentObserved,
    attempt.transferValue(), "", stage, "last_observed_progress", false)
  if not published.ok:
    return false
  attempt.sealed = true
  attempt.sealedSource = "last_observed_progress"
  true

proc workerBinding(stateDirectory: string, paths: JobPaths, record: JobRecord,
                   binding: tuple[unit, invocationId, bootId: string]):
                  tuple[ok: bool, reason: string] =
  ## Whether this process is the worker the service submitted for this job.
  ##
  ## ## Why a custody claim is not enough
  ##
  ## Custody proves that exactly **one** process holds the job. It says nothing
  ## about whether that process is the one the service meant to run: a stale
  ## worker, a hand-run binary, or a build that was replaced under a job's feet
  ## can hold custody of a job it was never submitted for. The binding below is
  ## the identity the submission recorded - unit, invocation, boot, pinned
  ## executable, job and durable submission - checked against what the kernel
  ## reports about **this** process before admission is entered.
  ##
  ## A missing identity is not a successful match. A worker that cannot show
  ## that it is the submitted worker does not run the operation.
  if readTerminal(stateDirectory, record.jobId).ok:
    return (false, "the job " & record.jobId & " already carries an " &
      "immutable terminal receipt, so this worker must not execute it")
  if isTerminal(record.state):
    return (false, "the job " & record.jobId & " is " &
      stateName(record.state) & ", and a terminal job is not executed again")
  if record.workerUnit.len == 0:
    when defined(ironkeeperTestSeams):
      # A record with no unit identity is not a service submission. Only a
      # test-enabled build may run it, and only as the hand-run witness path:
      # the production artefact has no such branch and refuses below.
      return (true, "")
    else:
      return (false, "the job " & record.jobId & " names no supervising unit, " &
        "so this process cannot prove it is the worker the service submitted")
  if binding.unit.len == 0 or binding.unit != record.workerUnit:
    return (false, "the job " & record.jobId & " is bound to the unit " &
      record.workerUnit & " and this process runs in \"" & binding.unit & "\"")
  let submission = readSubmission(paths.root)
  if not submission.ok:
    return (false, "the durable submission of the job " & record.jobId &
      " is not readable: " & submission.reason)
  if submission.record.jobId != record.jobId:
    return (false, "the durable submission names the job " &
      submission.record.jobId & " and not " & record.jobId)
  if binding.invocationId.len == 0:
    return (false, "this process shows no systemd invocation identity, so it " &
      "cannot be the worker the submission started")
  if record.workerInvocationId.len > 0 and
     record.workerInvocationId != binding.invocationId:
    return (false, "the job " & record.jobId & " is bound to the systemd " &
      "invocation " & record.workerInvocationId & " and this process runs in " &
      binding.invocationId)
  if submission.record.invocationId.len > 0 and
     submission.record.invocationId != binding.invocationId:
    return (false, "the durable submission names the invocation " &
      submission.record.invocationId & " and this process runs in " &
      binding.invocationId)
  if record.workerBootId.len > 0 and record.workerBootId != binding.bootId:
    return (false, "the job " & record.jobId & " is bound to the boot " &
      record.workerBootId & " and this host booted as " & binding.bootId)
  if submission.record.bootId.len > 0 and
     submission.record.bootId != binding.bootId:
    return (false, "the durable submission was made on the boot " &
      submission.record.bootId & " and this host booted as " & binding.bootId)
  # ---- the pinned executable ------------------------------------------------
  #
  # The job is bound to an implementation by content. The digest of the
  # executable this process is actually running has to be that digest, or the
  # checkpoint the worker writes would belong to a build the job never named.
  if record.pinnedExecutableDigest.len == 0:
    return (false, "the job " & record.jobId & " names no pinned executable " &
      "digest, so the implementation it is bound to is unknown")
  if submission.record.pinnedExecutableDigest.len == 0:
    return (false, "the durable submission of the job " & record.jobId &
      " names no pinned executable digest")
  if submission.record.pinnedExecutableDigest != record.pinnedExecutableDigest:
    return (false, "the durable submission pins the executable " &
      submission.record.pinnedExecutableDigest & " and the job record pins " &
      record.pinnedExecutableDigest)
  let running = digestOfFile("/proc/self/exe")
  if not running.ok:
    return (false, "the executable this process runs could not be identified: " &
      running.reason)
  if running.digest != record.pinnedExecutableDigest:
    return (false, "this process runs the executable " & running.digest &
      " and the job " & record.jobId & " is bound to " &
      record.pinnedExecutableDigest)
  (true, "")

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

proc refuseDiagnostic(stateDirectory, jobId: string,
                      identity: DiagnosticReceiptIdentity,
                      reason: string): int =
  ## Publish the durable refusal of a diagnostic job that never reached the
  ## executor.
  ##
  ## This is deliberately a top-level procedure rather than a nested closure.
  ## The receipt identity is a value the dispatch establishes and later hands
  ## to the receipt builder; keeping it in a closure environment lets a later
  ## nested closure move that environment and leave the identity fields
  ## uninitialised. Passing the identity explicitly keeps its provenance in
  ## the dispatch that established it.
  let refusal = diagnosticRefusalReceipt(identity, reason)
  let classification = classifyReceipt(refusal)
  discard publishDisposition(stateDirectory, jobId, refusal,
    classification.state, classification.reason)
  stderr.writeLine("service-worker: " & reason)
  exitStatusFor(classification.state)


proc runDiagnosticDispatch(stateDirectory, jobId: string, paths: JobPaths,
                           current: JobRecord, jobDirectory: string): int =
  ## Execute one diagnostic job under the incumbent admission authority.
  ##
  ## The job record was re-read at the custody boundary, so the operation it
  ## carries is the frozen one. The manifest names the subject, the
  ## registration and the operator authorisation, and the device is resolved
  ## again from the live inventory: a manifest that names a device which is no
  ## longer that device is refused.
  ##
  ## The dispatch belongs here rather than in a second module because the
  ## worker owns the custody identity and the terminal receipt: a diagnostic
  ## executor in its own module would have to re-enter both, and the receipt
  ## would then have two publishers.
  ##
  ## The receipt identity is established before the first validation: the
  ## operation and the job are known the moment the dispatch is entered, so a
  ## refusal of a malformed manifest still publishes a durable refusal that
  ## names them. The subject, the registration and the campaign join the
  ## identity as they are established, and never before.
  var identity = DiagnosticReceiptIdentity(operation: current.operation,
                                           jobId: jobId)

  let options = attestmod.AttestOptions(
    selector: Selector(kind: skPath, value: ""),
    profile: current.profile,
    manifest: paths.manifest,
    evidenceDir: jobDirectory,
    roots: defaultRoots(),
    mediaQualification: false,
    allowWake: current.allowWake)
  when defined(ironkeeperTestSeams):
    # A test build may exercise this composition over the one
    # invocation-owned fixture the service was given, exactly as the surface
    # path does through `options.fixtureAuthority`. The seam is named here
    # because the diagnostic dispatch does not build the surface options, and
    # a fixture authority that were not named would leave the admission
    # composition reading the host for a subject the host does not have. The
    # branch is compiled out of a production build, which therefore has no way
    # to name a fixture at all.
    let fixture = getEnv(FixtureAuthorityEnv)
    if fixture.len > 0:
      installFixtureAuthority(fixture)

  var manifest: JsonNode
  try:
    manifest = attestmod.manifestDocument(options.manifest)
  except CatchableError as failure:
    return refuseDiagnostic(stateDirectory, jobId, identity, "the manifest of the job is not readable: " & failure.msg)
  # Each field is read on its own, so that a manifest which names its subject
  # but not its registration - or not its authorisation - is refused with the
  # identity it did establish rather than with a stack trace. A required
  # field that is absent is a refusal, not an exception: the job still has to
  # end in a durable statement of why it did not run.
  var subject = ""
  try:
    subject = attestmod.manifestSubject(manifest)
  except CatchableError as failure:
    return refuseDiagnostic(stateDirectory, jobId, identity, "the manifest names no subject: " & failure.msg)
  # The subject is established, so every later refusal can state it.
  identity.subject = subject
  var registration = ""
  try:
    registration = attestmod.manifestField(manifest, "registration")
  except CatchableError as failure:
    return refuseDiagnostic(stateDirectory, jobId, identity, "the manifest names no registration: " & failure.msg)
  identity.registration = registration
  var campaign = ""
  try:
    campaign = attestmod.manifestField(manifest, "campaign_id")
  except CatchableError as failure:
    return refuseDiagnostic(stateDirectory, jobId, identity, "the manifest names no campaign: " & failure.msg)
  identity.campaign = campaign
  var authorized = ""
  try:
    authorized = attestmod.manifestField(manifest, "authorized")
  except CatchableError:
    # An absent authorisation is not an authorisation. The operation is
    # refused as decisively as an explicit false, and the refusal states the
    # field rather than an exception message, because the operator has to be
    # able to see which field is missing.
    authorized = ""
  if authorized != "true":
    return refuseDiagnostic(stateDirectory, jobId, identity, "the manifest does not carry the explicit operator " &
                  "authorisation of the diagnostic operation")

  var device: DeviceRecord
  try:
    device = attestmod.resolveDevice(options, subject)
  except CatchableError as failure:
    return refuseDiagnostic(stateDirectory, jobId, identity, "the subject of the job could not be resolved: " &
                  failure.msg)
  if device.major & ":" & device.minor != subject:
    return refuseDiagnostic(stateDirectory, jobId, identity, "the manifest names the subject " & subject & " and the " &
                  "selection resolved the device " & device.major & ":" &
                  device.minor)
  if device.diskSequence != registration:
    return refuseDiagnostic(stateDirectory, jobId, identity, "the manifest names the registration " & registration &
                  " and the device reports the registration " &
                  device.diskSequence)

  var undertaken = passiveUndertaking()
  undertaken.add pvResidualSignature
  # The maintenance authority is re-observed from the deployment root, exactly
  # as the surface path observes it, and the remaining window is measured from
  # the document's own expiry rather than from a deadline the caller invented.
  let authoritySource = MaintenanceSource(root: scopeRoot())
  let guardContext = GuardContext(
    intent: OperationIntent(operation: opSasDiagnostics, target: subject,
      scope: campaign, policyVersion: policyVersionOf(opSasDiagnostics),
      authorized: true, allowedSideEffects: @[]),
    major: device.major, minor: device.minor, registration: registration,
    path: (if device.paths.len > 0: device.paths[0] else: ""),
    subject: subject,
    request: CollectionRequest(subjectKey: subject, undertaken: undertaken,
      expectedRegistration: registration,
      probe: ProbeRequest(requested: true,
                          wakeAuthorized: current.allowWake)),
    deploymentSource: DeploymentSource(root: "/"),
    maintenanceSource: authoritySource,
    geometry: attestmod.geometryOf(device))

  let remainingMs = proc (): int {.closure, gcsafe.} =
    {.cast(gcsafe).}:
      let observed = observeMaintenance(authoritySource)
      if not observed.ok:
        return 0
      let expires = parseInstant(observed.scope.expiresAt)
      if not expires.ok:
        return 0
      let leftSeconds = times.toUnix(expires.at) -
                        times.toUnix(times.getTime())
      if leftSeconds <= 0: 0 else: int(leftSeconds * 1000)

  # The supervisor's cancellation is the one the surface path uses: the same
  # handler, the same flag and the same observation at every command boundary.
  # A cancelled operation stops before its next question and says which one it
  # did not ask.
  discard attestmod.installSupervisorCancellation()
  let cancelled = proc (): bool {.closure, gcsafe.} =
    {.cast(gcsafe).}:
      attestmod.supervisorCancelRequested()

  # The clock is the production clock: every command of the operation is
  # stamped with the instant it was observed, not with the instant the
  # operation started.
  let clock = proc (): string {.closure, gcsafe.} =
    {.cast(gcsafe).}:
      times.now().utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")

  let execution = runDiagnosticOperation(guardContext, device,
    clock(), remainingMs, cancelled, clock)

  # The receipt is built by the module that owns its shape, from the report
  # the operation produced and the identity this dispatch established. The
  # execution block states what happened to the execution, separately from
  # what the report established about the medium, and the identity of the
  # job is stated beside it - so a refusal, an interruption and a completion
  # are all publishable statements about a named operation.
  let receipt = diagnosticReceipt(execution, identity)

  # ---- the one deterministic classification ---------------------------------
  #
  # The receipt is classified by the incumbent machinery, which recognises
  # the diagnostic receipt shape: an execution that ran with partial
  # diagnostic evidence is a completion, an observed cancellation is a
  # cancellation and a refused admission is a refusal. Nothing here decides a
  # state beside the classifier.
  let classification = classifyReceipt(receipt)
  let published = publishDisposition(stateDirectory, jobId, receipt,
    classification.state, classification.reason)
  if not published:
    # A receipt that could not be published established no durable
    # disposition: the completion is withheld and the worker says so.
    stderr.writeLine("service-worker: the diagnostic terminal receipt could " &
      "not be published, so no durable disposition is claimed")
    return 1
  if classification.state in {jsFailed, jsRefused}:
    stderr.writeLine("service-worker: " & classification.reason)
  exitStatusFor(classification.state)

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
  # ---- the identity gate runs before custody is acquired ---------------------
  #
  # Custody is an exclusive claim on the job, so it is taken only by a process
  # that has already proved it **is** the worker this job's durable submission
  # names: the unit, the invocation, the boot and the pinned executable. A
  # worker that proves nothing must leave the job record, the terminal receipt
  # and the custody record exactly as it found them, which is only possible if
  # the proof is demanded first.
  let binding = unitBinding()
  let bound = workerBinding(context.stateDirectory, context.paths, current,
                            binding)
  if not bound.ok:
    stderr.writeLine("service-worker: " & bound.reason)
    return 6
  # ---- the authoritative state is revalidated at the custody boundary --------
  #
  # The record read above may already be stale: the control plane reconciles
  # the registry while a worker starts, and a job that reached a disposition
  # in between must not be executed by this process. The record is therefore
  # re-read here, from the durable registry, and only its content is adopted.
  let revalidated = readRecord(context.stateDirectory, context.jobId)
  if not revalidated.ok:
    stderr.writeLine("service-worker: the authoritative job record of " &
      context.jobId & " could not be re-read at the custody boundary: " &
      revalidated.reason)
    return 7
  if isTerminal(revalidated.record.state):
    stderr.writeLine("service-worker: the job " & context.jobId &
      " reached the disposition " & stateName(revalidated.record.state) &
      " before custody was acquired, so it is not executed")
    return 3
  current = revalidated.record
  let custody = establishCustody(context.paths, current)
  if not custody.ok:
    # A worker without custody writes **nothing**: no job state, no progress
    # and no receipt. Another worker's authoritative job state is not this
    # process's to change, and a duplicate publisher must not be able to
    # manufacture a disposition for a job it does not own.
    stderr.writeLine("service-worker: " & custody.reason)
    return 5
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

  # ---- the executor is selected by the recorded operation -------------------
  #
  # The job record was re-read at the custody boundary, so the operation it
  # carries is the frozen one - but it is still a string from a durable
  # record, and the worker does not act on a string it has not resolved
  # against the closed executor table. A name with no executor is refused
  # here, before a descriptor is opened: a diagnostic operation must never be
  # executed as a surface read, and an unknown name must never be executed at
  # all.
  let executor = selectExecutor(current.operation)
  if not executor.ok:
    var refusal = newJObject()
    refusal["schema_version"] = newJInt(1)
    refusal["operation"] = newJString(current.operation)
    refusal["error"] = newJString(executor.reason)
    discard publishDisposition(context.stateDirectory, context.jobId, refusal,
      jsRefused, "the worker refused the operation " & current.operation &
      ": " & executor.reason)
    stderr.writeLine("service-worker: " & executor.reason)
    return exitStatusFor(jsRefused)

  # The diagnostic operation has its own executor. It asks the closed question
  # plan under the incumbent admission authority and it never reaches
  # `attestmod.cmdAttestRun` or the surface reader: the branch is taken before
  # the surface options are built, so a diagnostic job cannot be executed as a
  # surface read.
  if executor.operation == opSasDiagnostics:
    return runDiagnosticDispatch(context.stateDirectory, context.jobId,
                                 context.paths, current, jobDirectory)

  var options = attestmod.AttestOptions(
    selector: Selector(kind: skPath, value: ""),
    profile: current.profile,
    manifest: context.paths.manifest,
    evidenceDir: jobDirectory,
    roots: defaultRoots(),
    # The operation selects the policy, and the executor was chosen from the
    # closed table above: only a surface read or a media qualification reaches
    # the incumbent scan implementation.
    mediaQualification: executor.mediaQualification,
    allowWake: current.allowWake)
  options.progressSink = proc (progress: SurfaceProgress, stage: string) =
    publishProgressSnapshot(context.stateDirectory, context.jobId, progress,
                            stage)
    # The snapshot above is for a human reading the dashboard; the checkpoint
    # below is for a restart, and it is published on its own schedule.
    discard publishDurableCheckpoint(durable, progress, stage, false)
  when defined(ironkeeperTestSeams):
    # Only a test build reads the fixture authority, and only through the
    # inherited environment of the service that started this worker. The
    # production artefact has no such field.
    options.fixtureAuthority = getEnv(FixtureAuthorityEnv)

  try:
    let result = attestmod.cmdAttestRun(options)
    # ---- the one deterministic classification --------------------------------
    #
    # The service state is read from the **outcome document**, not from the
    # exit status and not from a substring of any record's prose. The exit
    # status of a completed scan whose verdict is `INCOMPLETE` is non-zero,
    # so deriving the state from it would report a completed operation as a
    # failed one; a cancellation *request* that the reader never observed
    # leaves no `CANCELLED` verdict, so inferring cancellation from a record's
    # reason would publish a cancellation that never happened.
    let classification = classifyReceipt(result.document)
    var disposition = classification.state
    # ---- the terminal checkpoint is the final reader outcome ------------------
    #
    # The seal is published from the **same outcome document** the receipt is
    # built from, so the two cannot disagree about where the attempt ended. A
    # periodic snapshot is never a substitute for it: when the outcome states
    # no coverage, nothing is sealed and the receipt says so.
    let seal = sealDurableCheckpoint(durable, result.document)
    var document = result.document
    if document.kind != JObject:
      document = newJObject()
    var checkpointNode = newJObject()
    checkpointNode["acknowledged"] = newJBool(seal.ok)
    checkpointNode["coverage_source"] =
      newJString(if seal.ok: durable.sealedSource else: "not_sealed")
    checkpointNode["covered_bytes"] = newJString(if seal.ok: seal.coveredBytes
                                                 else: "")
    # ---- the identity of the publication that was acknowledged --------------
    #
    # The coverage alone does not identify a publication: two checkpoints can
    # cover the same number of bytes. The receipt therefore names the exact
    # bytes whose synchronisation it acknowledged, and a reader accepts the
    # acknowledgement only for the checkpoint carrying that identity.
    checkpointNode["publication_digest"] =
      newJString(if seal.ok: durable.acknowledgedPublication else: "")
    if not seal.ok:
      checkpointNode["reason"] = newJString(seal.reason)
    document["checkpoint_publication"] = checkpointNode
    var reason = classification.reason
    if not seal.ok:
      # An unacknowledged terminal checkpoint is not a durable completion. A
      # completion is withheld; every other disposition keeps its own name and
      # carries the publication failure beside it.
      reason = reason & "; the terminal checkpoint was not acknowledged " &
        "durable: " & seal.reason
      if disposition == jsCompleted:
        disposition = jsFailed
    let published = publishDisposition(context.stateDirectory, context.jobId,
      document, disposition, reason)
    if not published:
      stderr.writeLine("service-worker: the terminal receipt could not be " &
        "published")
      return 1
    exitStatusFor(disposition)
  except IrkErrorImpl as error:
    # The incumbent implementation refused the invocation itself: a manifest
    # that names another device, an absent operator authorisation or an
    # unreadable authority. The refusal is the disposition, and it is
    # published as a receipt so that the operator reads why.
    discard sealObservedCheckpoint(durable, "terminal:refused")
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
    discard sealObservedCheckpoint(durable, "terminal:failed")
    var document = newJObject()
    document["schema_version"] = newJInt(1)
    document["error"] = newJString(error.msg)
    discard publishDisposition(context.stateDirectory, context.jobId, document,
      jsFailed, "the worker failed: " & error.msg)
    stderr.writeLine("service-worker: " & error.msg)
    2
