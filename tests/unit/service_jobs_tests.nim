## Tests for the durable side of the service worker boundary.
##
## Two properties of the service are load-bearing and are pinned here
## without a device, without a worker process and without a service:
##
##   * **A failed terminal publication may not produce a successful job
##     state.** Success is carried by the durable receipt, so a job whose
##     receipt could not be published has no evidence of success and must
##     not be reported as one.
##   * **The worker establishes its custody identity before admission.**
##     The custody document names the job, the pid and the kernel start
##     time, and a job whose record already names a different worker is not
##     executed at all.
##
## The witnesses are written against the production procedures (`runWorker`,
## `publishRecord`, `publishDisposition`, `pathsOf`), not against a
## reimplementation of them.

import std/[json, os, strutils]

import testkit

from ironkeeper/service/atomic import readJsonDocument
from ironkeeper/service/jobs import JobRecord, JobState, JobPaths, pathsOf,
  publishRecord, readRecord, readTerminal
from ironkeeper/service/worker import runWorker, publishDisposition,
  CustodyFileName
from ironkeeper/service/executor import selectExecutor
from ironkeeper/storage/safety/policy import opSasDiagnostics

const
  TestJobId = "job-20260101T000000Z-0001"

proc newStateDirectory(prefix: string): string =
  ## A state directory with the shape the service produces.
  result = uniqueTempDir(prefix)
  createDir(result / "jobs")

proc seedRecord(stateDirectory: string, state: JobState,
                workerPid: int): JobPaths =
  ## Publish one job record, so that a disposition has something to record.
  result = pathsOf(stateDirectory, TestJobId)
  createDir(result.root)
  var record = JobRecord(jobId: TestJobId, state: state)
  record.operation = "media_qualification"
  record.profile = "sas-used-v1"
  record.supervisor = "ironkeeper-service"
  record.workerPid = workerPid
  record.createdAt = "2026-01-01T00:00:00Z"
  record.updatedAt = record.createdAt
  doAssert publishRecord(stateDirectory, record)

proc witnessTerminalPublication(): int =
  ## A successful execution whose receipt cannot be published is a failure.
  var t = newTestSuite("service-jobs/terminal-publication")
  let work = newStateDirectory("irk-service-jobs-terminal")
  defer: removeDir(work)

  let paths = seedRecord(work, jsRunning, 4242)

  # The first publication succeeds: the receipt exists and the job carries
  # the disposition the worker reached.
  let published = publishDisposition(work, TestJobId,
    newJObject(), jsSucceeded, "the worker reached the disposition succeeded")
  t.check("the first terminal receipt is published", published)
  let first = readRecord(work, TestJobId)
  t.check("the record is readable", first.ok)
  if first.ok:
    t.checkEq("a published success is recorded as succeeded",
              first.record.state, jsSucceeded)
  t.check("the receipt is durable", readTerminal(work, TestJobId).ok)

  # A second publication is refused, because a terminal receipt is
  # immutable, and the record keeps the state its receipt publishes.
  let second = publishDisposition(work, TestJobId,
    newJObject(), jsCancelled, "a second publication")
  t.check("a second terminal receipt is refused", not second)
  let after = readRecord(work, TestJobId)
  t.check("the record is still readable", after.ok)
  if after.ok:
    t.checkEq("a refused publication does not rewrite the state",
              after.record.state, jsSucceeded)

  # A receipt claimed by another publisher cannot be replaced. A successful
  # execution in that situation has no evidence of success, so it must not
  # be recorded as a success.
  let blockedDir = newStateDirectory("irk-service-jobs-claimed")
  defer: removeDir(blockedDir)
  let blockedPaths = seedRecord(blockedDir, jsRunning, 4242)
  writeFile(blockedPaths.terminal & ".claim", "")
  let blocked = publishDisposition(blockedDir, TestJobId,
    newJObject(), jsSucceeded, "the worker reached the disposition succeeded")
  t.check("the blocked publication is reported", not blocked)
  let blockedRecord = readRecord(blockedDir, TestJobId)
  t.check("the blocked record is readable", blockedRecord.ok)
  if blockedRecord.ok:
    t.checkEq("an unpublished success is recorded as failed",
              blockedRecord.record.state, jsFailed)
    t.checkContains("the reason names the publication failure",
                    blockedRecord.record.stateReason,
                    "terminal receipt could not be published")
  t.check("no receipt was published",
          not readTerminal(blockedDir, TestJobId).ok)
  t.finish()

proc witnessCustodyOnLinux(): int =
  ## The custody identity is the pid **and** the kernel start time, which is
  ## read from `/proc`; the service is a Linux service, so this witness is
  ## measured where the product runs.
  var t = newTestSuite("service-jobs/custody")
  let work = newStateDirectory("irk-service-jobs-custody")
  defer: removeDir(work)

  let paths = seedRecord(work, jsAccepted, 0)
  writeFile(paths.manifest, "{}\n")

  let exitCode = runWorker(paths.root)
  t.check("the worker refused the empty manifest", exitCode != 0)

  let custodyPath = paths.root / CustodyFileName
  t.check("the custody identity was published before admission",
          fileExists(custodyPath))
  let custody = readJsonDocument(custodyPath, 128 * 1024)
  t.check("the custody identity is readable", custody.ok)
  if custody.ok:
    t.checkEq("the custody names its job", custody.node["job_id"].getStr,
              TestJobId)
    t.checkEq("the custody names this process",
              custody.node["pid"].getInt, getCurrentProcessId())
    t.check("the custody names a kernel start time",
            custody.node["start_ticks"].getStr.len > 0)
    t.checkContains("the custody names the frozen manifest",
                    custody.node["manifest"].getStr, "manifest.json")

  let stored = readRecord(work, TestJobId)
  t.check("the record is readable", stored.ok)
  if stored.ok:
    t.check("the job is not reported as a success",
            stored.record.state != jsSucceeded)
    t.checkEq("the job records the pid that holds it",
              stored.record.workerPid, getCurrentProcessId())

  # ---- a job held by another worker is not executed ---------------------------
  #
  # The record names a worker that is not this process, so this process has
  # no custody of the job and must not enter admission for it.
  #
  # The conservation witness below is **byte-level**: a foreign worker leaves
  # the authoritative job record exactly as it found it. An earlier version of
  # this witness asserted that the record's own reason string named the holder,
  # which is the opposite of the contract the durability work established: a
  # worker without custody writes nothing into another worker's job, and the
  # refusal it reports is its own diagnostic on stderr, not a state change it
  # imposes on the job. The assertion was therefore replaced, not relaxed: it
  # now pins the stronger property that no byte of the record moves.
  let foreignDir = newStateDirectory("irk-service-jobs-foreign")
  defer: removeDir(foreignDir)
  let foreignPaths = seedRecord(foreignDir, jsAccepted,
                                getCurrentProcessId() + 1)
  writeFile(foreignPaths.manifest, "{}\n")
  let recordBefore = readFile(foreignPaths.record)
  let foreignExit = runWorker(foreignPaths.root)
  t.check("the worker refused a job held by another worker", foreignExit != 0)
  t.check("no custody was claimed for a foreign job",
          not fileExists(foreignPaths.root / CustodyFileName))
  t.check("no terminal receipt was published for a foreign job",
          not readTerminal(foreignDir, TestJobId).ok)
  t.checkEq("a foreign worker changes no byte of the job record",
            readFile(foreignPaths.record), recordBefore)
  let foreignStored = readRecord(foreignDir, TestJobId)
  t.check("the foreign record is readable", foreignStored.ok)
  if foreignStored.ok:
    t.checkNe("the foreign job is not reported as a success",
              $foreignStored.record.state, $jsSucceeded)
    t.checkEq("the foreign job keeps the state it had", foreignStored.record.state,
              jsAccepted)
  t.finish()

proc witnessCustodyBeforeAdmission(): int =
  ## The worker's custody identity is durable before admission is entered,
  ## and a job another worker holds is never executed.
  ##
  ## The frozen manifest of the witness job is empty, so the incumbent
  ## implementation refuses the invocation before it can open anything.
  ## What the witness measures is what the worker established **before**
  ## that refusal.
  when defined(linux):
    result = witnessCustodyOnLinux()
  else:
    # The kernel start time lives in /proc, so a host without it cannot
    # produce a custody identity at all. The service is a Linux service, so
    # the witness is measured where the product runs rather than being
    # approximated here.
    echo "skip service-jobs/custody (the kernel start time requires /proc)"
    result = 0

proc witnessExecutorSeparation(): int =
  ## A diagnostic job cannot enter the surface reader.
  ##
  ## The worker chooses its executor from a closed table before it opens
  ## anything, so the question "which code runs this job" is answered by the
  ## build rather than by the durable record. The two executable operations
  ## are named; the diagnostic operation is admitted by the vocabulary but has
  ## no executor here, and a name that is not in the vocabulary at all is
  ## refused by the same call. The two refusals carry different reasons, so a
  ## receipt can say which question failed.
  var t = newTestSuite("service-jobs/executor-separation")

  let surface = selectExecutor("surface_read")
  t.check("the surface read has an executor", surface.ok)
  t.check("the surface read is not a media qualification",
          not surface.mediaQualification)
  t.check("an admitted executor carries no refusal reason",
          surface.reason.len == 0)

  let qualification = selectExecutor("media_qualification")
  t.check("the media qualification has an executor", qualification.ok)
  t.check("the media qualification is a media qualification",
          qualification.mediaQualification)

  # The hazard this pins: a diagnostic job recorded durably must not be run
  # by the surface-read executor. The operation now has its own executor, and
  # the selection says so: it is neither a surface read nor a media
  # qualification, so the worker takes the diagnostic branch before the
  # surface options are built and cannot reach `cmdAttestRun`.
  let diagnostic = selectExecutor("sas_diagnostics")
  t.check("the diagnostic operation selects an executor", diagnostic.ok)
  t.check("the diagnostic executor is not a media qualification",
          not diagnostic.mediaQualification)
  t.checkEq("the diagnostic executor is the diagnostic operation",
            diagnostic.operation, opSasDiagnostics)
  t.check("an admitted executor carries no refusal reason",
          diagnostic.reason.len == 0)

  # A name the vocabulary does admit, but which this build cannot execute, is
  # refused at the second question with a different reason, so the branch is
  # live rather than decorative.
  let unexecutable = selectExecutor("smart_short_self_test")
  t.check("an admitted but unexecutable operation is refused",
          not unexecutable.ok)
  t.checkContains("the refusal names the missing executor",
                  unexecutable.reason, "no executor in this build")

  # An unknown name is refused for the other reason: the vocabulary is
  # closed, so a name that is not an operation cannot select an executor.
  let unknown = selectExecutor("surface_read_extra")
  t.check("an unknown operation is refused", not unknown.ok)
  t.checkContains("the unknown refusal names the closed vocabulary",
                  unknown.reason, "closed operation vocabulary")
  let empty = selectExecutor("")
  t.check("an empty operation name is refused", not empty.ok)
  t.finish()

proc runSuite*(): int =
  result = 0
  result += witnessTerminalPublication()
  result += witnessExecutorSeparation()
  result += witnessCustodyBeforeAdmission()

when isMainModule:
  quit(runSuite())
