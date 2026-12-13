## Tests for durable submission, exclusive custody and crash-durable checkpoints.
##
## The properties pinned here are the ones a crash would otherwise turn into a
## silent lie:
##
##   * one request identity launches one worker, and one job acquires one
##     unit - both enforced by an exclusive creation rather than a check;
##   * a checkpoint is published only when its file and its directory were
##     synchronised, and a failed synchronisation acknowledges no advancement;
##   * a checkpoint can never claim a byte that was not read, nor a next
##     offset beyond what was read;
##   * an existing authoritative terminal receipt dominates a later
##     unsuccessful publication, including a duplicate success;
##   * a worker without exclusive custody changes no authoritative state.

import std/[json, os, strutils, posix]

import testkit

from ironkeeper/service/atomic import readJsonDocument, syncFailureInjected,
  publishDurable, publishExclusive
from ironkeeper/service/checkpoint import Checkpoint, publishCheckpoint,
  readCheckpoint, checkpointDocument, parseCheckpoint
from ironkeeper/service/jobs import JobRecord, JobState, pathsOf,
  publishRecord, readRecord, readTerminal, publishTerminalOnce
from ironkeeper/service/pinning import pinExecutable, verifyPinned
from ironkeeper/service/submission import SubmissionRecord, ssPending,
  ssSubmitted, normalizedRequest, requestIdentityOf,
  publishSubmissionOnce, readSubmission, updateSubmission, requestOwner,
  claimRequest, requestIndexPath
from ironkeeper/service/worker import runWorker, publishDisposition,
  establishCustody, CustodyFileName

const
  TestJobId = "job-20260101T000000Z-0001"

proc newStateDirectory(prefix: string): string =
  result = uniqueTempDir(prefix)
  createDir(result / "jobs")

proc newRequest(): JsonNode =
  normalizedRequest("media_qualification", "8:144", "18", "sas-used-v1",
                    "uid:0 pid:1", "/etc/ironkeeper/maintenance-scope.json",
                    "a" & repeat('b', 63), "false")

proc witnessRequestIdentity(t: TestSuite) =
  ## The request identity is a digest of the normalized request, and the claim
  ## of an identity is exclusive.
  let work = newStateDirectory("irk-durable-request")
  defer: removeDir(work)
  let first = newRequest()
  let second = newRequest()
  t.checkEq("the same request has the same identity",
            requestIdentityOf(first), requestIdentityOf(second))
  var reordered = newJObject()
  for key in ["allow_wake", "authority_digest", "authority_document", "device",
              "operation", "operator", "profile", "registration",
              "schema_version"]:
    reordered[key] = first[key]
  t.checkEq("a reordered request has the same identity",
            requestIdentityOf(reordered), requestIdentityOf(first))
  var changed = newRequest()
  changed["profile"] = newJString("other-profile")
  t.check("a different request has a different identity",
          requestIdentityOf(changed) != requestIdentityOf(first))

  let identity = requestIdentityOf(first)
  let claimed = claimRequest(work, identity, TestJobId, "8:144")
  t.check("the first claim of a request identity succeeds", claimed.ok)
  let owner = requestOwner(work, identity)
  t.check("the claim names the job it was granted to", owner.ok)
  if owner.ok:
    t.checkEq("the claim names the expected job", owner.jobId, TestJobId)
  let duplicate = claimRequest(work, identity, "job-20260101T000000Z-0002",
                               "8:144")
  t.check("a second claim of the same request identity is refused",
          not duplicate.ok)
  t.check("the refused claim did not replace the first",
          fileExists(requestIndexPath(work, identity)))

proc submissionFor(jobDirectory, work: string): SubmissionRecord =
  SubmissionRecord(jobId: TestJobId,
    requestIdentity: requestIdentityOf(newRequest()), request: newRequest(),
    operation: "media_qualification", profile: "sas-used-v1",
    deviceKey: "8:144", registration: "18", operatorIdentity: "uid:0 pid:1",
    manifestPath: jobDirectory / "manifest.json",
    manifestDigest: repeat('c', 64),
    evidenceSnapshot: "inventory 2026-12-13T00:00:00Z; authority " &
      repeat('d', 64),
    authorityDocument: "/etc/ironkeeper/maintenance-scope.json",
    authorityDigest: repeat('d', 64),
    authorityExpiresAt: "2026-12-14T00:00:00Z",
    unit: "ironkeeper-job-20260101T000000Z-0001.service",
    slice: "ironkeeper-jobs.slice",
    pinnedExecutable: work / "executables" / repeat('e', 64) / "ironkeeper",
    pinnedExecutableDigest: repeat('e', 64), sourceCommit: "0" &
      repeat('f', 39), buildVariant: "production", state: ssPending,
    createdAt: "2026-12-13T00:00:00Z", updatedAt: "2026-12-13T00:00:00Z")

proc witnessSubmissionRecord(t: TestSuite) =
  ## The submission record is published once, before the unit exists, and its
  ## observed outcome is recorded afterwards.
  let work = newStateDirectory("irk-durable-submission")
  defer: removeDir(work)
  let paths = pathsOf(work, TestJobId)
  createDir(paths.root)
  var submission = submissionFor(paths.root, work)
  let published = publishSubmissionOnce(paths.root, submission)
  t.check("the submission intent is published", published.ok)
  let stored = readSubmission(paths.root)
  t.check("the submission intent is readable", stored.ok)
  if stored.ok:
    t.checkEq("the record names the job", stored.record.jobId, TestJobId)
    t.checkEq("the record names the intended unit", stored.record.unit,
              "ironkeeper-job-20260101T000000Z-0001.service")
    t.checkEq("the record names the pinned executable digest",
              stored.record.pinnedExecutableDigest, repeat('e', 64))
    t.checkEq("the record states the pending submission",
              $stored.record.state, $ssPending)
  let second = publishSubmissionOnce(paths.root, submission)
  t.check("a second submission intent for the same job is refused", not second.ok)
  submission.state = ssSubmitted
  submission.invocationId = "0123456789abcdef"
  submission.bootId = "b5665439-6b2f-461d-98ab-82d09852e409"
  submission.mainPid = 4242
  let updated = updateSubmission(paths.root, submission)
  t.check("the observed outcome is recorded durably", updated.ok)
  let afterUpdate = readSubmission(paths.root)
  t.check("the updated record is readable", afterUpdate.ok)
  if afterUpdate.ok:
    t.checkEq("the record states the acknowledged submission",
              $afterUpdate.record.state, $ssSubmitted)
    t.checkEq("the record carries the invocation identity",
              afterUpdate.record.invocationId, "0123456789abcdef")

proc checkpointFor(sequence: int, covered: string, next: string,
                   capacity: string): Checkpoint =
  Checkpoint(jobId: TestJobId, attempt: 1, sequence: sequence,
             deviceKey: "8:144", registration: "18",
             deviceBootId: "b5665439-6b2f-461d-98ab-82d09852e409",
             capacityBytes: capacity, alignmentBytes: "",
             alignmentObserved: false, coveredBytes: covered, nextOffset: next,
             complete: false, readErrors: "", manifest: "/job/manifest.json",
             manifestDigest: repeat('c', 64),
             authorityDocument: "/etc/ironkeeper/maintenance-scope.json",
             authorityDigest: repeat('d', 64),
             authorityExpiresAt: "2026-12-14T00:00:00Z",
             executablePath: "/job/executables/" & repeat('e', 64) &
               "/ironkeeper",
             executableDigest: repeat('e', 64),
             unit: "ironkeeper-job-20260101T000000Z-0001.service",
             invocationId: "0123456789abcdef",
             workerBootId: "b5665439-6b2f-461d-98ab-82d09852e409",
             workerPid: 4242, workerStartTicks: "47387653", stage: "transfer",
             startedAt: "2026-12-13T00:00:00Z",
             observedAt: "2026-12-13T00:01:00Z")

proc witnessCheckpointDurability(t: TestSuite) =
  ## A checkpoint is published only when its synchronisations succeeded, and a
  ## failed synchronisation acknowledges no advancement.
  let work = newStateDirectory("irk-durable-checkpoint")
  defer: removeDir(work)
  let path = work / "jobs" / TestJobId / "checkpoint.json"
  let first = publishCheckpoint(path, checkpointFor(1, "1048576", "1048576",
                                                    "8589934592"))
  t.check("the first checkpoint is published", first.ok)
  let readBack = readCheckpoint(path)
  t.check("the published checkpoint is readable", readBack.ok)
  if readBack.ok:
    t.checkEq("the checkpoint sequence is durable", readBack.checkpoint.sequence, 1)
    t.checkEq("the checkpoint coverage is durable",
              readBack.checkpoint.coveredBytes, "1048576")
    t.checkEq("the checkpoint names its unit", readBack.checkpoint.unit,
              "ironkeeper-job-20260101T000000Z-0001.service")
    t.checkEq("the checkpoint names the pinned executable digest",
              readBack.checkpoint.executableDigest, repeat('e', 64))
    t.check("an unobserved alignment is not reported as observed",
            not readBack.checkpoint.alignmentObserved)

  # The controlled failure seam: the required synchronisation does not
  # succeed, so the publication is refused and the durable checkpoint keeps
  # the sequence it already had.
  syncFailureInjected = true
  let refused = publishCheckpoint(path, checkpointFor(2, "2097152", "2097152",
                                                      "8589934592"))
  syncFailureInjected = false
  t.check("a checkpoint whose synchronisation failed is refused", not refused.ok)
  t.checkContains("the refusal names the synchronisation",
                  refused.reason, "synchronis")
  let afterRefusal = readCheckpoint(path)
  t.check("the previous checkpoint is still readable", afterRefusal.ok)
  if afterRefusal.ok:
    t.checkEq("the refused publication advanced no sequence",
              afterRefusal.checkpoint.sequence, 1)
    t.checkEq("the refused publication advanced no coverage",
              afterRefusal.checkpoint.coveredBytes, "1048576")

proc witnessExclusivePublicationVisibility(t: TestSuite) =
  ## `publishExclusive` publishes a **complete** document or nothing.
  ##
  ## Exclusivity alone is not atomic visibility. A destination created with
  ## `O_CREAT|O_EXCL` and then written *in place* is observable, by a reader
  ## that is simply looking, as an empty or partially written document - and
  ## because the name is published once, the truncated bytes become the
  ## immutable record and are never repaired.
  ##
  ## A reader process is started before the publication and records the size it
  ## observes at the first instant the destination name exists. The observation
  ## it must make is the complete document.
  let work = uniqueTempDir("irk-atomic-exclusive")
  defer:
    removeDir(work)
  let path = work / "custody.json"
  let observation = work / "reader-observation.txt"
  let content = "{\"payload\":\"" & repeat('x', 16 * 1024 * 1024) & "\"}"
  let pid = fork()
  if pid == 0:
    # The reader: record the size of the destination at the first instant it
    # exists, bounded so that a failed publication cannot hang the reader. The
    # observation is published as a file, so the test reads it after the reader
    # has terminated and there is no pipe to interrupt or short-read.
    var observed = -1'i64
    var spins = 0
    while spins < 400_000_000:
      if fileExists(path):
        observed = getFileSize(path)
        break
      inc spins
    try:
      writeFile(observation, $observed)
    except CatchableError, OSError:
      discard
    quit(0)
  if pid < 0:
    t.check("the observing reader could be started", false)
    return
  let published = publishExclusive(path, content)
  var status: cint = 0
  discard waitpid(pid, status, 0)
  var observed = -1'i64
  try:
    observed = parseInt(readFile(observation).strip())
  except CatchableError, OSError, ValueError:
    observed = -1
  t.check("the exclusive publication succeeded", published.ok)
  t.check("a second publisher is refused exclusively",
          not publishExclusive(path, "{\"payload\":\"second\"}").ok)
  let readBack = readFile(path)
  t.check("the published document is the complete content",
          readBack == content)
  t.check("a reader that looked while the document was being published saw " &
          "the complete document and never an empty or partial one " &
          "(observed " & $observed & " of " & $content.len & ")",
          observed == content.len.int64)

proc witnessNoUnreadClaim(t: TestSuite) =
  ## A checkpoint cannot claim an unread byte or an offset beyond what was
  ## read.
  let beyond = checkpointFor(1, "1048576", "2097152", "8589934592")
  let parsed = parseCheckpoint(beyond.checkpointDocument)
  t.check("an offset beyond the covered range is refused", not parsed.ok)
  let overCapacity = checkpointFor(1, "17179869184", "17179869184",
                                   "8589934592")
  t.check("coverage beyond the capacity is refused",
          not parseCheckpoint(overCapacity.checkpointDocument).ok)

proc witnessTerminalConservation(t: TestSuite) =
  ## An authoritative terminal receipt dominates a later unsuccessful
  ## publication, including a duplicate success.
  let work = newStateDirectory("irk-durable-terminal")
  defer: removeDir(work)
  let paths = pathsOf(work, TestJobId)
  createDir(paths.root)
  var record = JobRecord(jobId: TestJobId, state: JobState.jsRunning)
  record.createdAt = "2026-12-13T00:00:00Z"
  record.updatedAt = record.createdAt
  t.check("the job record is published", publishRecord(work, record))
  var receipt = newJObject()
  receipt["service_disposition"] = newJString("succeeded")
  let published = publishTerminalOnce(work, TestJobId, receipt)
  t.check("the authoritative receipt is published", published.ok)
  let duplicate = publishDisposition(work, TestJobId, newJObject(),
    JobState.jsSucceeded, "a duplicate success publication")
  t.check("the duplicate success publication is refused", not duplicate)
  let stored = readRecord(work, TestJobId)
  t.check("the job record is readable", stored.ok)
  if stored.ok:
    t.check("a refused duplicate does not contradict the receipt",
            stored.record.state != JobState.jsFailed)
    t.checkContains("the reason says the receipt stands",
                    stored.record.stateReason, "the published receipt stands")

proc witnessForeignCustody(t: TestSuite) =
  ## A worker that cannot establish exclusive custody changes no
  ## authoritative state and leaves the holder's custody intact.
  when defined(linux):
    let work = newStateDirectory("irk-durable-custody")
    defer: removeDir(work)
    let paths = pathsOf(work, TestJobId)
    createDir(paths.root)
    writeFile(paths.manifest, "{}\n")
    var record = JobRecord(jobId: TestJobId, state: JobState.jsAccepted)
    record.createdAt = "2026-12-13T00:00:00Z"
    record.updatedAt = record.createdAt
    t.check("the job record is published", publishRecord(work, record))
    # A custody document that names a process which is not this one.
    var foreign = newJObject()
    foreign["schema_version"] = newJInt(2)
    foreign["job_id"] = newJString(TestJobId)
    foreign["pid"] = newJInt(getCurrentProcessId() + 1)
    foreign["start_ticks"] = newJString("1")
    let custodyPath = paths.root / CustodyFileName
    writeFile(custodyPath, foreign.pretty(2) & "\n")
    let exitCode = runWorker(paths.root)
    t.check("the worker refused a job in foreign custody", exitCode != 0)
    let custody = readJsonDocument(custodyPath, 64 * 1024)
    t.check("the foreign custody is still readable", custody.ok)
    if custody.ok:
      t.checkEq("the foreign custody was not replaced",
                custody.node["pid"].getInt, getCurrentProcessId() + 1)
    let stored = readRecord(work, TestJobId)
    t.check("the job record is readable", stored.ok)
    if stored.ok:
      t.checkEq("the foreign worker changed no job state",
                $stored.record.state, $JobState.jsAccepted)
      t.check("the foreign worker published no receipt",
              not readTerminal(work, TestJobId).ok)

proc witnessPinning(t: TestSuite) =
  ## The worker executable is pinned by content and never replaced in place.
  let work = newStateDirectory("irk-durable-pinning")
  defer: removeDir(work)
  let source = work / "ironkeeper-source"
  writeFile(source, "the first build\n")
  let first = pinExecutable(work, source)
  t.check("the executable is pinned", first.ok)
  t.checkContains("the pin is content addressed", first.path, "/executables/")
  t.check("the pin is verified", verifyPinned(first.path, first.digest).ok)
  let second = pinExecutable(work, source)
  t.check("a second pin of the same bytes reuses the pin", second.ok)
  t.checkEq("the reuse names the same path", second.path, first.path)
  # An upgrade that replaces the source must not replace the pin.
  writeFile(source, "the second build\n")
  let third = pinExecutable(work, source)
  t.check("a different build is pinned under its own digest", third.ok)
  t.check("the new pin is a different path", third.path != first.path)
  t.check("the original pin still carries its own bytes",
          verifyPinned(first.path, first.digest).ok)

proc runSuite*(): int =
  var t = newTestSuite("service-durability")
  witnessRequestIdentity(t)
  witnessSubmissionRecord(t)
  witnessCheckpointDurability(t)
  witnessExclusivePublicationVisibility(t)
  witnessNoUnreadClaim(t)
  witnessTerminalConservation(t)
  witnessForeignCustody(t)
  witnessPinning(t)
  t.finish()

when isMainModule:
  quit(runSuite())


