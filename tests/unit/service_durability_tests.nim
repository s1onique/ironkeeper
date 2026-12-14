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
  directorySyncFailureInjected, publishDurable, publishExclusive
from ironkeeper/service/checkpoint import Checkpoint, publishCheckpoint,
  readCheckpoint, checkpointDocument, parseCheckpoint, conservesIdentity,
  coverageConsistent, adoptRecoveredCheckpoint, CheckpointBinding
from ironkeeper/service/jobs import JobRecord, JobState, JobPaths, pathsOf,
  publishRecord, readRecord, readTerminal, publishTerminalOnce, jsUnresolved
from ironkeeper/service/pinning import pinExecutable, verifyPinned, digestOfFile,
  pinnedExecutablePath, PinRecordFileName
from ironkeeper/service/submission import SubmissionRecord, SubmissionState,
  ssPending, ssSubmitted, ssUnresolved, ssRejected, normalizedRequest,
  requestIdentityOf, publishSubmissionOnce, readSubmission, updateSubmission,
  requestOwner, claimRequest, requestIndexPath, submissionPath
from ironkeeper/service/worker import runWorker, publishDisposition,
  establishCustody, CustodyFileName, DurableAttempt, newDurableAttempt,
  publishDurableCheckpoint, sealDurableCheckpoint, sealObservedCheckpoint
from ironkeeper/service/units import classifySubmission, usUnknown, usRejected,
  bootIdentity, UnitState, installSeamUnitObservation, clearSeamUnitObservations
from ironkeeper/service/operations import reconcileRecord, claimIsOrphaned,
  reclaimOrphanedClaim, classifyRequestClaim, RequestClaimState,
  ReclaimableClaimStates, recoverJobs
from ironkeeper/service/state import ServiceConfig, ServiceState, initState,
  attachJobs, sourceCommitIdentity, sourceQualifiedIdentity,
  validSourceCommitIdentity, statusDocument
from ironkeeper/storage/types import ExecOutcome, eoSucceeded, eoNonZeroExit,
  eoTimedOut, eoLaunchFailed
from ironkeeper/storage/attestation/surface import SurfaceProgress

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

const TestUnit = "ironkeeper-job-20260101T000000Z-0001.service"

proc evidenceOf(work, jobId: string, outcome: SubmissionState,
                acknowledged: bool): bool =
  ## The durable evidence one submission publishes, in the order `startJob`
  ## publishes it: the job record, the submission intent and the observed
  ## outcome of the submission.
  ##
  ## `outcome == ssPending` leaves the intent exactly as an interrupted
  ## control plane leaves it: published, and never updated with what systemd
  ## answered.
  var record = JobRecord(jobId: jobId, state: JobState.jsAccepted)
  record.createdAt = "2026-12-14T00:00:00Z"
  record.updatedAt = record.createdAt
  record.workerUnit = TestUnit
  if acknowledged:
    record.workerInvocationId = "0123456789abcdef"
    record.workerPid = 4242
  if not publishRecord(work, record):
    return false
  let paths = pathsOf(work, jobId)
  var submission = SubmissionRecord(jobId: jobId,
    requestIdentity: requestIdentityOf(newRequest()), request: newRequest(),
    unit: TestUnit, state: ssPending, createdAt: record.createdAt,
    updatedAt: record.createdAt)
  if not publishSubmissionOnce(paths.root, submission).ok:
    return false
  if outcome == ssPending:
    return true
  submission.state = outcome
  submission.updatedAt = "2026-12-14T00:01:00Z"
  updateSubmission(paths.root, submission).ok

proc witnessOrphanedClaimReclaim(t: TestSuite) =
  ## W3: the request-claim recovery boundary.
  ##
  ## `startJob` publishes the claim, then the job record, then the submission
  ## intent, and only then asks systemd. A control plane that dies at any of
  ## those boundaries leaves a durable state that says exactly how far it got,
  ## and **which of those states conclusively excludes a launched worker is a
  ## property of the persistence contract, not of the absence of a file**:
  ##
  ##   1. claim, no record          - the record precedes the submission;
  ##   2. record, no intent         - the intent precedes `systemd-run`;
  ##   3. refused submission, no acknowledged worker - the manager answered.
  ##
  ## Every other state is preserved, because the supervisor may still own a
  ## worker of it. The witness exercises the evidence of each boundary over the
  ## production actions (`claimRequest`, `publishRecord`,
  ## `publishSubmissionOnce`, `updateSubmission`, `classifyRequestClaim`,
  ## `reclaimOrphanedClaim`) and the production restart reconciliation
  ## (`attachJobs` + `recoverJobs`), and never over a reimplementation of them.
  let identity = requestIdentityOf(newRequest())
  let jobId = TestJobId

  # ---- 1. interrupted after the claim, before the job record ---------------
  let unpublished = newStateDirectory("irk-durable-claim-unpublished")
  defer: removeDir(unpublished)
  t.check("the request claim is published before the job record",
          claimRequest(unpublished, identity, jobId, "8:144").ok)
  let owner = requestOwner(unpublished, identity)
  t.check("the crash-window claim names the reserved job", owner.ok)
  if owner.ok:
    t.checkEq("the crash-window claim names the reserved job", owner.jobId, jobId)
  t.check("no job record exists for the interrupted claim",
          not fileExists(pathsOf(unpublished, jobId).record))
  t.check("a claim without a record is classified as unpublished",
          classifyRequestClaim(unpublished, identity, jobId).state ==
            rcsUnpublished)
  t.check("a claim without a record is reclaimable",
          claimIsOrphaned(unpublished, identity, jobId))
  t.check("the orphaned claim is reclaimed by the production action",
          reclaimOrphanedClaim(unpublished, identity, jobId))
  t.check("the reclaimed request can be re-claimed",
          claimRequest(unpublished, identity, jobId, "8:144").ok)

  # ---- 2. partial artifact publication: record, no submission intent -------
  let unsubmitted = newStateDirectory("irk-durable-claim-unsubmitted")
  defer: removeDir(unsubmitted)
  t.check("the claim of the partial publication is published",
          claimRequest(unsubmitted, identity, jobId, "8:144").ok)
  t.check("the record of the partial publication is published",
          publishRecord(unsubmitted, JobRecord(jobId: jobId,
            state: JobState.jsAccepted)))
  t.check("the partial publication published no submission intent",
          not fileExists(submissionPath(pathsOf(unsubmitted, jobId).root)))
  t.check("a job without a submission intent is classified as unsubmitted",
          classifyRequestClaim(unsubmitted, identity, jobId).state ==
            rcsUnsubmitted)
  t.check("a job without a submission intent is reclaimable",
          claimIsOrphaned(unsubmitted, identity, jobId))
  t.check("the request of the partial publication can be retried",
          reclaimOrphanedClaim(unsubmitted, identity, jobId) and
            claimRequest(unsubmitted, identity, jobId, "8:144").ok)

  # ---- 3. a rejected submission is preserved, never reclaimed --------------
  #
  # `classifySubmission` reaches `usRejected` for a **completed** client run
  # with a non-zero status. That is the client's error code: a reply lost after
  # the manager accepted the start job looks identical from the client's side.
  # The manager's side does not settle it either, because a completed transient
  # unit is garbage-collected, so a unit that does not exist **now** is not a
  # unit that never existed. Neither fact is positive evidence that no worker
  # launched, so the claim is preserved for explicit operator reconciliation.
  let refused = newStateDirectory("irk-durable-claim-refused")
  defer: removeDir(refused)
  t.check("the claim of the rejected submission is published",
          claimRequest(refused, identity, jobId, "8:144").ok)
  t.check("the rejected submission published its evidence",
          evidenceOf(refused, jobId, ssRejected, false))
  # The manager currently reports that it knows no such unit. The witness
  # supplies that observation through the seam; the classification of it is the
  # production rule, and the absence it reports is deliberately not treated as
  # positive evidence that the unit was never created.
  installSeamUnitObservation(TestUnit, UnitState(found: false), true, "")
  let rejected = classifyRequestClaim(refused, identity, jobId)
  t.check("a rejected submission with an absent transient unit is unresolved",
          rejected.state == rcsUnresolved)
  t.check("the rejected submission requires operator reconciliation",
          rejected.reason.contains("operator reconciliation"))
  t.check("a rejected submission is not reclaimable",
          not claimIsOrphaned(refused, identity, jobId) and
            not reclaimOrphanedClaim(refused, identity, jobId) and
            fileExists(requestIndexPath(refused, identity)))
  t.check("a rejected submission still refuses the identical duplicate",
          not claimRequest(refused, identity, jobId, "8:144").ok)

  # ---- 3b. an acknowledged worker identity dominates a rejection -----------
  let acknowledgedRefusal = newStateDirectory("irk-durable-claim-ack-refused")
  defer: removeDir(acknowledgedRefusal)
  t.check("the acknowledged-refusal claim is published",
          claimRequest(acknowledgedRefusal, identity, jobId, "8:144").ok)
  t.check("the acknowledged-refusal evidence is published",
          evidenceOf(acknowledgedRefusal, jobId, ssRejected, true))
  clearSeamUnitObservations()
  t.check("a refusal with an acknowledged worker is unresolved",
          classifyRequestClaim(acknowledgedRefusal, identity, jobId).state ==
            rcsUnresolved)
  t.check("an acknowledged worker dominates a refusal",
          not claimIsOrphaned(acknowledgedRefusal, identity, jobId))

  # ---- 3e. an unobservable record is not an absent record ------------------
  #
  # The record is observed with a typed filesystem observation: only `ENOENT`
  # is absence. A record path that is a symlink loop cannot be observed at all,
  # and one that holds a directory is not a document this service published.
  # Neither is evidence that the record was never written.
  proc checkRecordObject(t: TestSuite, label: string,
                         prepare: proc (path: string)) =
    let root = newStateDirectory("irk-durable-claim-record-object")
    defer: removeDir(root)
    t.check("the claim of the record-object case is published",
            claimRequest(root, identity, jobId, "8:144").ok)
    let recordPath = pathsOf(root, jobId).record
    createDir(parentDir(recordPath))
    prepare(recordPath)
    let classified = classifyRequestClaim(root, identity, jobId)
    t.check(label & " is unresolved rather than absent",
            classified.state == rcsUnresolved)
    t.check(label & " preserves the claim",
            not claimIsOrphaned(root, identity, jobId) and
              not reclaimOrphanedClaim(root, identity, jobId) and
              fileExists(requestIndexPath(root, identity)))

  checkRecordObject(t, "a record path that cannot be observed",
    proc (path: string) =
      # A link to its own name is a cycle: `stat` fails with `ELOOP`, which is
      # not `ENOENT`, so the record is unobservable rather than absent.
      discard posix.symlink(extractFilename(path).cstring, path.cstring))
  checkRecordObject(t, "a record path that holds an unexpected object",
    proc (path: string) =
      createDir(path))

  # ---- 3f. an unobservable submission intent is not an absent intent ------
  proc checkIntentObject(t: TestSuite, label: string,
                         prepare: proc (path: string)) =
    let root = newStateDirectory("irk-durable-claim-intent-object")
    defer: removeDir(root)
    t.check("the claim of the intent-object case is published",
            claimRequest(root, identity, jobId, "8:144").ok)
    t.check("the record of the intent-object case is published",
            publishRecord(root, JobRecord(jobId: jobId,
              state: JobState.jsAccepted)))
    let intentPath = submissionPath(pathsOf(root, jobId).root)
    createDir(parentDir(intentPath))
    prepare(intentPath)
    let classified = classifyRequestClaim(root, identity, jobId)
    t.check(label & " is unresolved rather than absent",
            classified.state == rcsUnresolved)
    t.check(label & " preserves the claim",
            not claimIsOrphaned(root, identity, jobId) and
              not reclaimOrphanedClaim(root, identity, jobId) and
              fileExists(requestIndexPath(root, identity)))

  checkIntentObject(t, "a submission intent that cannot be observed",
    proc (path: string) =
      # A self-referential link is unobservable (`ELOOP`), not absent.
      discard posix.symlink(extractFilename(path).cstring, path.cstring))
  checkIntentObject(t, "a submission intent that holds an unexpected object",
    proc (path: string) =
      createDir(path))

  # ---- 3g. an acknowledged worker identity outlives a missing intent ------
  #
  # The intent is published before systemd is asked, so a worker cannot exist
  # without one. A record that **names a worker** while the intent is missing is
  # therefore contradictory supervision evidence, and the missing successor does
  # not override the worker the record acknowledges.
  let acknowledgedNoIntent =
    newStateDirectory("irk-durable-claim-ack-no-intent")
  defer: removeDir(acknowledgedNoIntent)
  t.check("the acknowledged-no-intent claim is published",
          claimRequest(acknowledgedNoIntent, identity, jobId, "8:144").ok)
  var acknowledgedRecord = JobRecord(jobId: jobId, state: JobState.jsAccepted)
  acknowledgedRecord.createdAt = "2026-12-14T00:00:00Z"
  acknowledgedRecord.updatedAt = acknowledgedRecord.createdAt
  acknowledgedRecord.workerUnit = TestUnit
  acknowledgedRecord.workerInvocationId = "0123456789abcdef"
  acknowledgedRecord.workerPid = 4242
  t.check("the acknowledged record is published without an intent",
          publishRecord(acknowledgedNoIntent, acknowledgedRecord) and
            not fileExists(submissionPath(pathsOf(acknowledgedNoIntent,
                                                  jobId).root)))
  let acknowledgedNoIntentState = classifyRequestClaim(acknowledgedNoIntent,
                                                        identity, jobId)
  t.check("an acknowledged worker with no intent is unresolved",
          acknowledgedNoIntentState.state == rcsUnresolved)
  t.check("the acknowledged-worker refusal names the contradiction",
          acknowledgedNoIntentState.reason.contains("acknowledged worker"))
  t.check("an acknowledged worker with no intent preserves the claim",
          not reclaimOrphanedClaim(acknowledgedNoIntent, identity, jobId) and
            fileExists(requestIndexPath(acknowledgedNoIntent, identity)))

  # ---- 3h. surviving submission evidence outranks a missing record ---------
  #
  # The record precedes the intent, but a record can also be lost after the
  # intent was published, and the intent is a statement that the job got
  # **further** than its missing record says. A missing predecessor is only
  # conclusive while nothing that outranks it survives, so the claim is
  # preserved rather than reclaimed and re-submitted.
  let recordGone = newStateDirectory("irk-durable-claim-record-gone")
  defer: removeDir(recordGone)
  t.check("the missing-record claim is published",
          claimRequest(recordGone, identity, jobId, "8:144").ok)
  t.check("the missing-record case published a record and a submission",
          evidenceOf(recordGone, jobId, ssSubmitted, false))
  removeFile(pathsOf(recordGone, jobId).record)
  t.check("the record of the missing-record case is gone",
          not fileExists(pathsOf(recordGone, jobId).record) and
            fileExists(submissionPath(pathsOf(recordGone, jobId).root)))
  let recordMissing = classifyRequestClaim(recordGone, identity, jobId)
  t.check("a surviving submission intent preserves a missing-record claim",
          recordMissing.state == rcsUnresolved)
  t.check("the surviving submission intent is named",
          recordMissing.reason.contains("submission intent"))
  t.check("a missing record with surviving submission evidence is never " &
          "reclaimed", not claimIsOrphaned(recordGone, identity, jobId) and
            not reclaimOrphanedClaim(recordGone, identity, jobId) and
            fileExists(requestIndexPath(recordGone, identity)))

  # ---- 3i. surviving worker evidence outranks a missing intent -------------
  #
  # A worker publishes its own identity when the submission is acknowledged and
  # its custody identity before it enters admission - both **after** the intent,
  # which is published before systemd is asked. Either one surviving therefore
  # contradicts a missing intent, and the claim is preserved. The artefacts are
  # published through the same exclusive primitive their producers use; what the
  # classification reads is their presence, and that is what is under witness.
  proc checkWorkerSurvivor(t: TestSuite, label, name: string) =
    let root = newStateDirectory("irk-durable-claim-worker-survivor")
    defer: removeDir(root)
    t.check("the claim of " & label & " is published",
            claimRequest(root, identity, jobId, "8:144").ok)
    var record = JobRecord(jobId: jobId, state: JobState.jsAccepted)
    record.createdAt = "2026-12-14T00:00:00Z"
    record.updatedAt = record.createdAt
    record.workerUnit = TestUnit
    t.check("the record of " & label & " is published without an intent",
            publishRecord(root, record) and
              not fileExists(submissionPath(pathsOf(root, jobId).root)))
    t.check(label & " is published",
            publishExclusive(pathsOf(root, jobId).root / name,
                             "{\"schema_version\": 1}\n").ok)
    let classified = classifyRequestClaim(root, identity, jobId)
    t.check("a missing intent with " & label & " is unresolved",
            classified.state == rcsUnresolved)
    t.check("a missing intent with " & label & " preserves the claim",
            not claimIsOrphaned(root, identity, jobId) and
              not reclaimOrphanedClaim(root, identity, jobId) and
              fileExists(requestIndexPath(root, identity)))

  checkWorkerSurvivor(t, "a surviving custody identity", CustodyFileName)
  checkWorkerSurvivor(t, "a surviving worker identity", "worker.json")

  # ---- 3j. a completed worker's terminal receipt outranks a missing intent --
  #
  # A worker that reached a disposition published its receipt after admission,
  # so a record that is terminal while the intent is missing is contradictory
  # supervision evidence rather than an orphaned claim: the receipt proves the
  # worker ran, and the claim is preserved.
  let completedNoIntent =
    newStateDirectory("irk-durable-claim-terminal-no-intent")
  defer: removeDir(completedNoIntent)
  t.check("the completed-no-intent claim is published",
          claimRequest(completedNoIntent, identity, jobId, "8:144").ok)
  var completedRecord = JobRecord(jobId: jobId, state: JobState.jsCompleted)
  completedRecord.createdAt = "2026-12-14T00:00:00Z"
  completedRecord.updatedAt = completedRecord.createdAt
  completedRecord.terminalAt = completedRecord.createdAt
  completedRecord.workerUnit = TestUnit
  t.check("the completed record is published without an intent",
          publishRecord(completedNoIntent, completedRecord) and
            not fileExists(submissionPath(pathsOf(completedNoIntent,
                                                  jobId).root)))
  var receipt = newJObject()
  receipt["schema_version"] = newJInt(1)
  receipt["job_id"] = newJString(jobId)
  receipt["service_disposition"] = newJString("succeeded")
  t.check("the terminal receipt of the completed worker is published once",
          publishTerminalOnce(completedNoIntent, jobId, receipt).ok)
  let completedState = classifyRequestClaim(completedNoIntent, identity, jobId)
  t.check("a surviving terminal receipt preserves a missing-intent claim",
          completedState.state == rcsUnresolved)
  t.check("the surviving terminal receipt is named",
          completedState.reason.contains("terminal receipt"))
  t.check("a completed worker with surviving terminal evidence is never " &
          "reclaimed", not claimIsOrphaned(completedNoIntent, identity, jobId) and
            not reclaimOrphanedClaim(completedNoIntent, identity, jobId) and
            fileExists(requestIndexPath(completedNoIntent, identity)))

  # ---- 4. an unresolved submission is preserved, never reclaimed ----------
  #
  # The intent was published and its outcome was never observed: the client may
  # have been running when the control plane died, so a worker may exist. The
  # claim is evidence of an in-progress publisher and is preserved.
  let pending = newStateDirectory("irk-durable-claim-pending")
  defer: removeDir(pending)
  t.check("the pending claim is published",
          claimRequest(pending, identity, jobId, "8:144").ok)
  t.check("the pending submission published its intent",
          evidenceOf(pending, jobId, ssPending, false))
  t.check("a submission with no observed outcome is unresolved",
          classifyRequestClaim(pending, identity, jobId).state == rcsUnresolved)
  t.check("a pending submission is not reclaimable",
          not claimIsOrphaned(pending, identity, jobId))
  t.check("a pending submission preserves its claim",
          not reclaimOrphanedClaim(pending, identity, jobId) and
            fileExists(requestIndexPath(pending, identity)))
  t.check("a pending submission still refuses the identical duplicate",
          not claimRequest(pending, identity, jobId, "8:144").ok)

  # ---- 4b. an explicitly unresolved submission, and the restart boundary ----
  let unresolved = newStateDirectory("irk-durable-claim-unresolved")
  defer: removeDir(unresolved)
  t.check("the unresolved claim is published",
          claimRequest(unresolved, identity, jobId, "8:144").ok)
  t.check("the unresolved submission published its outcome",
          evidenceOf(unresolved, jobId, ssUnresolved, false))
  t.check("an unresolved submission is preserved",
          classifyRequestClaim(unresolved, identity, jobId).state ==
            rcsUnresolved and not claimIsOrphaned(unresolved, identity, jobId))
  var restarted = initState(ServiceConfig(stateDirectory: unresolved))
  attachJobs(restarted)
  t.check("the restart discovers the interrupted job", restarted.jobs.len == 1)
  recoverJobs(restarted)
  t.check("the restart leaves the interrupted job unresolved rather than " &
          "absent", restarted.jobs.len == 1 and
            restarted.jobs[0].state == jsUnresolved)
  t.check("the restart did not take the claim of the unresolved submission",
          fileExists(requestIndexPath(unresolved, identity)))
  t.check("the unresolved submission is still never replayed",
          not claimRequest(unresolved, identity, jobId, "8:144").ok)

  # ---- 4c. an acknowledged submission is owned, never reclaimed ------------
  let submitted = newStateDirectory("irk-durable-claim-submitted")
  defer: removeDir(submitted)
  t.check("the submitted claim is published",
          claimRequest(submitted, identity, jobId, "8:144").ok)
  t.check("the acknowledged submission published its evidence",
          evidenceOf(submitted, jobId, ssSubmitted, true))
  t.check("an acknowledged submission is owned",
          classifyRequestClaim(submitted, identity, jobId).state == rcsOwned)
  t.check("an acknowledged submission is never reclaimed",
          not reclaimOrphanedClaim(submitted, identity, jobId) and
            fileExists(requestIndexPath(submitted, identity)))

  # ---- 5. a claim another publisher replaced is never taken away -----------
  #
  # The reclaim is decided about one job and acts on one path. A claim that
  # names a different job by the time the action runs belongs to that
  # publisher, so it is left exactly as it is.
  let replaced = newStateDirectory("irk-durable-claim-replaced")
  defer: removeDir(replaced)
  let otherJob = "job-20260101T000000Z-0002"
  let replacement = "job-20260101T000000Z-0003"
  t.check("the replacing publisher's claim is published",
          claimRequest(replaced, identity, replacement, "8:144").ok)
  t.check("a reclaim decided about another job removes nothing",
          not reclaimOrphanedClaim(replaced, identity, otherJob))
  let stillOwned = requestOwner(replaced, identity)
  t.check("the claim still names the publisher that replaced it",
          stillOwned.ok and stillOwned.jobId == replacement)
  t.check("the replacement's claim was not taken away",
          fileExists(requestIndexPath(replaced, identity)))

  # ---- ENOENT is not an unreadable or unresolved claim --------------------
  let absent = newStateDirectory("irk-durable-claim-absent")
  defer: removeDir(absent)
  t.check("an unclaimed request has no index entry",
          not fileExists(requestIndexPath(absent, identity)))
  t.check("an absent claim names no owner", not requestOwner(absent, identity).ok)
  let garbage = "this is not a claim document"
  createDir(parentDir(requestIndexPath(absent, identity)))
  writeFile(requestIndexPath(absent, identity), garbage)
  t.check("an unreadable claim still exists as an entry",
          fileExists(requestIndexPath(absent, identity)))
  let unreadable = requestOwner(absent, identity)
  t.check("an unreadable claim yields no owner", not unreadable.ok)
  t.check("the unreadable claim states why it is unresolved",
          unreadable.reason.len > 0)
  t.check("an unreadable claim is not re-claimed over",
          not claimRequest(absent, identity, jobId, "8:144").ok)
  t.checkEq("the unreadable claim was left exactly as it was",
            readFile(requestIndexPath(absent, identity)), garbage)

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

proc durableRecordFor(paths: JobPaths): JobRecord =
  ## The job record the service publishes for the job a durable attempt
  ## belongs to. The worker identity fields are stated, because a record the
  ## service published always carries the boot and the pinned executable of
  ## the submission - a record without them cannot bind a checkpoint at all.
  JobRecord(jobId: TestJobId, state: JobState.jsRunning,
    deviceKey: "8:144", registration: "18", capacityBytes: "2147483648",
    authorityPath: "/etc/ironkeeper/maintenance-scope.json",
    authorityDigest: repeat('d', 64),
    workerUnit: "ironkeeper-job-20260101T000000Z-0001.service",
    workerInvocationId: "0123456789abcdef",
    workerBootId: bootIdentity(), attempt: 1,
    pinnedExecutableDigest: repeat('e', 64),
    executablePath: "/opt/irk-c2/ironkeeper", executableDigest: repeat('e', 64))

proc durableAttemptFor(work: string): DurableAttempt =
  ## The durable attempt of a real job directory, built by the production
  ## constructor the worker itself uses.
  let paths = pathsOf(work, TestJobId)
  createDir(paths.root)
  writeFile(paths.manifest, "{}\n")
  newDurableAttempt(paths.root, paths, durableRecordFor(paths))

proc finalOutcome(covered, capacity: int64, complete: bool,
                  failure: JsonNode = newJNull()): JsonNode =
  ## The outcome document the terminal receipt is built from.
  result = newJObject()
  result["coverage"] = newJObject()
  result["coverage"]["bytes_read"] = newJInt(covered)
  result["coverage"]["capacity_bytes"] = newJInt(capacity)
  result["coverage"]["complete"] = newJBool(complete)
  if failure.kind == JObject:
    result["failure"] = failure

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

proc witnessTerminalCoverageConservation(t: TestSuite) =
  ## The terminal checkpoint conserves the **final reader outcome**.
  ##
  ## The red witness of this defect is the completed fixture campaign: a
  ## completed operation left a checkpoint stating 1561329664 bytes and an
  ## immutable receipt stating 2147483648 bytes, and a cancelled one left
  ## 1048576 against 54525952. The last periodic snapshot is not the final
  ## outcome and is never published as if it were.
  let work = newStateDirectory("irk-durable-terminal-coverage")
  defer: removeDir(work)
  let attempt = durableAttemptFor(work)
  let checkpointFile = pathsOf(work, TestJobId).checkpoint
  let periodic = SurfaceProgress(bytesRead: 1561329664'u64,
    capacityBytes: 2147483648'u64, alignmentBytes: 4096,
    alignmentObserved: true, transferBytes: 1048576)
  t.check("the periodic checkpoint of the run is published",
          publishDurableCheckpoint(attempt, periodic, "transfer", false))
  let periodicRead = readCheckpoint(checkpointFile)
  t.check("the periodic checkpoint is readable", periodicRead.ok)
  if periodicRead.ok:
    t.checkEq("the periodic checkpoint covers what it observed",
              periodicRead.checkpoint.coveredBytes, "1561329664")
    t.check("a periodic checkpoint claims no completion",
            not periodicRead.checkpoint.complete)
    t.checkEq("the periodic checkpoint conserves the observed alignment",
              periodicRead.checkpoint.alignmentBytes, "4096")
  let outcome = finalOutcome(2147483648'i64, 2147483648'i64, true)
  let seal = sealDurableCheckpoint(attempt, outcome)
  t.check("the terminal checkpoint is sealed from the final outcome", seal.ok)
  t.checkEq("the terminal checkpoint conserves the final contiguous coverage",
            seal.coveredBytes, "2147483648")
  let terminalRead = readCheckpoint(checkpointFile)
  t.check("the terminal checkpoint is durable", terminalRead.ok)
  if terminalRead.ok:
    let receiptCoverage = $outcome["coverage"]["bytes_read"].getInt
    t.checkEq("the terminal checkpoint coverage equals the terminal receipt " &
              "coverage", terminalRead.checkpoint.coveredBytes, receiptCoverage)
    t.checkEq("the terminal checkpoint conserves the capacity",
              terminalRead.checkpoint.capacityBytes, "2147483648")
    t.check("the terminal checkpoint conserves the completion state",
            terminalRead.checkpoint.complete)
    t.checkEq("the terminal checkpoint names the terminal stage",
              terminalRead.checkpoint.stage, "terminal")
    t.checkEq("the terminal checkpoint names its source",
              terminalRead.checkpoint.coverageSource, "terminal_outcome")
    t.checkEq("the terminal checkpoint conserves the observed alignment",
              terminalRead.checkpoint.alignmentBytes, "4096")
    t.check("the terminal checkpoint reports the geometry as observed",
            terminalRead.checkpoint.alignmentObserved)
    t.checkEq("the job identity of the checkpoint is conserved",
              terminalRead.checkpoint.jobId, TestJobId)
    t.checkEq("the medium identity of the checkpoint is conserved",
              terminalRead.checkpoint.deviceKey, "8:144")
    t.checkEq("the registration of the checkpoint is conserved",
              terminalRead.checkpoint.registration, "18")
    t.checkEq("the authority of the checkpoint is conserved",
              terminalRead.checkpoint.authorityDigest, repeat('d', 64))
    t.checkEq("the worker unit of the checkpoint is conserved",
              terminalRead.checkpoint.unit,
              "ironkeeper-job-20260101T000000Z-0001.service")
    t.checkEq("the worker invocation of the checkpoint is conserved",
              terminalRead.checkpoint.invocationId, "0123456789abcdef")
  t.checkEq("the acknowledged durable coverage is the sealed coverage",
            attempt.acknowledgedCoverage, "2147483648")

proc witnessTerminalReadErrorEvidence(t: TestSuite) =
  ## The read-error evidence of the final outcome is conserved, and an outcome
  ## that states no coverage seals nothing.
  let work = newStateDirectory("irk-durable-terminal-errors")
  defer: removeDir(work)
  let attempt = durableAttemptFor(work)
  var failure = newJObject()
  failure["offset_bytes"] = newJInt(54525952'i64)
  failure["errno"] = newJInt(5)
  failure["reason"] = newJString("the transfer failed")
  let outcome = finalOutcome(54525952'i64, 2147483648'i64, false, failure)
  let seal = sealDurableCheckpoint(attempt, outcome)
  t.check("the terminal checkpoint of a failed read is sealed", seal.ok)
  let readBack = readCheckpoint(pathsOf(work, TestJobId).checkpoint)
  t.check("the terminal checkpoint of a failed read is durable", readBack.ok)
  if readBack.ok:
    t.checkContains("the terminal checkpoint conserves the failed offset",
                    readBack.checkpoint.readErrors, "offset_bytes=54525952")
    t.checkContains("the terminal checkpoint conserves the errno",
                    readBack.checkpoint.readErrors, "errno=5")
    t.check("the terminal checkpoint of a failed read claims no completion",
            not readBack.checkpoint.complete)
  # An outcome that states no coverage is not a final outcome, and the last
  # periodic snapshot is not a substitute for it.
  let second = newStateDirectory("irk-durable-terminal-missing")
  defer: removeDir(second)
  let blank = durableAttemptFor(second)
  let periodic = SurfaceProgress(bytesRead: 1048576'u64,
    capacityBytes: 2147483648'u64)
  t.check("the periodic checkpoint of the second attempt is published",
          publishDurableCheckpoint(blank, periodic, "transfer", false))
  let refused = sealDurableCheckpoint(blank, newJObject())
  t.check("an outcome with no coverage seals nothing", not refused.ok)
  t.checkContains("the refusal names the missing coverage", refused.reason,
                  "no contiguous coverage")
  let afterRefusal = readCheckpoint(pathsOf(second, TestJobId).checkpoint)
  t.check("the periodic snapshot is still the durable record", afterRefusal.ok)
  if afterRefusal.ok:
    t.checkEq("the terminal seal did not restate the periodic snapshot as a " &
              "final outcome", afterRefusal.checkpoint.coveredBytes, "1048576")
    t.check("no completion was published for an outcome that does not exist",
            not afterRefusal.checkpoint.complete)

proc witnessCheckpointPublicationFailure(t: TestSuite) =
  ## A publication that was not synchronised is never acknowledged as durable.
  ##
  ## Two failures are witnessed, on opposite sides of the rename: a failed
  ## **file** synchronisation publishes nothing, and a failed **directory**
  ## synchronisation happens after the destination name already exists. In both
  ## cases the attempt acknowledges no advancement, so the coverage in the
  ## durable record is never ahead of what the medium holds.
  let work = newStateDirectory("irk-durable-sync-failure")
  defer: removeDir(work)
  let attempt = durableAttemptFor(work)
  let checkpointFile = pathsOf(work, TestJobId).checkpoint
  let first = SurfaceProgress(bytesRead: 1048576'u64,
    capacityBytes: 2147483648'u64)
  t.check("the acknowledging checkpoint is published",
          publishDurableCheckpoint(attempt, first, "transfer", false))
  t.checkEq("the acknowledged coverage is the published coverage",
            attempt.acknowledgedCoverage, "1048576")
  let second = SurfaceProgress(bytesRead: 2097152'u64,
    capacityBytes: 2147483648'u64)
  syncFailureInjected = true
  let refused = publishDurableCheckpoint(attempt, second, "transfer", true)
  syncFailureInjected = false
  t.check("a checkpoint whose file synchronisation failed is not acknowledged",
          not refused)
  t.checkEq("the observed coverage moved", attempt.observedCoverage, "2097152")
  t.checkEq("the acknowledged coverage did not move",
            attempt.acknowledgedCoverage, "1048576")
  let afterFileFailure = readCheckpoint(checkpointFile)
  t.check("the previous checkpoint is still durable", afterFileFailure.ok)
  if afterFileFailure.ok:
    t.checkEq("the failed publication advanced no durable coverage",
              afterFileFailure.checkpoint.coveredBytes, "1048576")
    t.checkEq("the failed publication advanced no durable sequence",
              afterFileFailure.checkpoint.sequence, 1)
  directorySyncFailureInjected = true
  let unacknowledged = publishDurableCheckpoint(attempt, second, "transfer",
                                                true)
  directorySyncFailureInjected = false
  t.check("a checkpoint whose directory synchronisation failed is not " &
          "acknowledged", not unacknowledged)
  t.checkEq("the acknowledged coverage still did not move",
            attempt.acknowledgedCoverage, "1048576")
  t.check("the unacknowledged publication is not adopted as the durable " &
          "coverage of the attempt",
          attempt.acknowledgedCoverage != attempt.observedCoverage)
  let sealedAttempt = durableAttemptFor(work)
  directorySyncFailureInjected = true
  let terminal = sealDurableCheckpoint(sealedAttempt,
    finalOutcome(2147483648'i64, 2147483648'i64, true))
  directorySyncFailureInjected = false
  t.check("a terminal seal whose directory synchronisation failed is not " &
          "acknowledged", not terminal.ok)
  t.check("the attempt is not marked sealed", not sealedAttempt.sealed)
  t.check("the failed seal acknowledges no durable coverage",
          sealedAttempt.acknowledgedCoverage.len == 0)

proc bindingFor(manifest: string,
                attempt = 1): CheckpointBinding =
  ## The identity the durable attempt of `durableAttemptFor` really holds.
  ##
  ## The baseline digest is **measured** from the manifest the attempt froze,
  ## exactly as the worker measures it, so this binding is not a guess that
  ## happens to agree with itself.
  CheckpointBinding(jobId: TestJobId, attempt: attempt, deviceKey: "8:144",
                    registration: "18", deviceBootId: bootIdentity(),
                    capacityBytes: "2147483648", authorityDigest: repeat('d', 64),
                    manifestPath: manifest,
                    manifestDigest: digestOfFile(manifest).digest,
                    workerUnit: "ironkeeper-job-20260101T000000Z-0001.service",
                    invocationId: "0123456789abcdef",
                    workerBootId: bootIdentity(), executableDigest: repeat('e', 64))

proc witnessCheckpointIdentity(t: TestSuite) =
  ## A checkpoint that is not this job's is refused rather than imported, and
  ## **every** binding the service holds is checked - including the ones the
  ## first implementation did not check at all.
  let work = newStateDirectory("irk-durable-checkpoint-identity")
  defer: removeDir(work)
  let attempt = durableAttemptFor(work)
  t.check("the attempt publishes a checkpoint",
          publishDurableCheckpoint(attempt,
            SurfaceProgress(bytesRead: 1048576'u64,
                            capacityBytes: 2147483648'u64), "transfer", false))
  let readBack = readCheckpoint(pathsOf(work, TestJobId).checkpoint)
  t.check("the checkpoint is readable", readBack.ok)
  if not readBack.ok:
    return
  let manifest = pathsOf(work, TestJobId).manifest
  let binding = bindingFor(manifest)
  t.check("the checkpoint of this job conserves its identity",
          conservesIdentity(readBack.checkpoint, binding).ok)
  # ---- one binding at a time is contradicted --------------------------------
  proc refused(t: TestSuite, what: string, binding: CheckpointBinding) =
    let verdict = conservesIdentity(readBack.checkpoint, binding)
    t.check(what & ": " & (if verdict.ok: "accepted" else: verdict.reason),
            not verdict.ok)
  var other = binding
  other.jobId = "job-20260101T000000Z-0002"
  refused(t, "another job identity is refused", other)
  other = binding
  other.deviceKey = "8:145"
  refused(t, "another medium is refused", other)
  other = binding
  other.registration = "19"
  refused(t, "another registration is refused", other)
  other = binding
  other.deviceBootId = "another-boot"
  refused(t, "another device boot identity is refused", other)
  other = binding
  other.capacityBytes = "4294967296"
  refused(t, "another capacity is refused", other)
  other = binding
  other.authorityDigest = repeat('f', 64)
  refused(t, "another authority is refused", other)
  other = binding
  other.manifestPath = "/other/manifest.json"
  refused(t, "another baseline is refused", other)
  other = binding
  other.manifestDigest = repeat('n', 64)
  refused(t, "another baseline digest is refused", other)
  other = binding
  other.invocationId = "fedcba9876543210"
  refused(t, "the invocation of another worker is refused", other)
  other = binding
  other.workerBootId = "another-boot"
  refused(t, "the boot of another worker is refused", other)
  other = binding
  other.executableDigest = repeat('a', 64)
  refused(t, "another pinned executable is refused", other)
  other = binding
  other.attempt = 2
  refused(t, "another attempt is refused", other)
  other = binding
  other.attempt = 0
  refused(t, "a binding that states no attempt cannot confirm anything", other)
  # ---- absence is not a match ----------------------------------------------
  var missing = readBack.checkpoint
  missing.deviceKey = ""
  t.check("absence of a medium is not a match",
          not conservesIdentity(missing, binding).ok)
  var unstated = binding
  unstated.workerUnit = ""
  t.check("a binding that holds no unit cannot confirm a unit",
          not conservesIdentity(readBack.checkpoint, unstated).ok)

proc witnessJobRecordRoundtrip(t: TestSuite) =
  ## A job record survives its own serialisation in both directions.
  ##
  ## The writer publishes the pinned implementation and the claimed request
  ## identity; a reader that skipped them produced a *partial* record whose
  ## absence was indistinguishable from "this job was bound to nothing".
  let work = newStateDirectory("irk-durable-record-roundtrip")
  defer: removeDir(work)
  let pinned = "/var/lib/irk/executables/" & repeat('e', 64) & "/ironkeeper"
  var record = JobRecord(jobId: TestJobId, state: JobState.jsAccepted)
  record.operatorIdentity = "uid:0 pid:1"
  record.deviceKey = "8:144"
  record.deviceWwn = "naa.5000c50059ad07db"
  record.registration = "18"
  record.capacityBytes = "2147483648"
  record.operation = "media_qualification"
  record.profile = "sas-used-v1"
  record.authorityPath = "/etc/ironkeeper/maintenance-scope.json"
  record.authorityDigest = repeat('d', 64)
  record.authorityExpiresAt = "2026-12-14T00:00:00Z"
  record.allowWake = true
  record.sourceVersion = "0.1.0-dev"
  record.sourceCommit = repeat('c', 40)
  record.executablePath = "/usr/local/bin/ironkeeper"
  record.executableDigest = repeat('b', 64)
  record.pinnedExecutable = pinned
  record.pinnedExecutableDigest = repeat('e', 64)
  record.requestIdentity = repeat('a', 64)
  record.servicePid = 4242
  record.workerPid = 4243
  record.workerStartTicks = "47387653"
  record.workerUnit = "ironkeeper-job-20260101T000000Z-0001.service"
  record.workerInvocationId = "0123456789abcdef"
  record.workerBootId = "b5665439-6b2f-461d-98ab-82d09852e409"
  record.supervisor = "ironkeeper-service"
  record.createdAt = "2026-12-13T00:00:00Z"
  record.updatedAt = "2026-12-13T00:01:00Z"
  record.progressBytesRead = "1048576"
  t.check("the record is published", publishRecord(work, record))
  let readBack = readRecord(work, TestJobId)
  t.check("the published record is readable", readBack.ok)
  if readBack.ok:
    t.checkEq("the roundtrip conserves the pinned executable path",
              readBack.record.pinnedExecutable, pinned)
    t.checkEq("the roundtrip conserves the pinned executable digest",
              readBack.record.pinnedExecutableDigest, repeat('e', 64))
    t.checkEq("the roundtrip conserves the request identity",
              readBack.record.requestIdentity, repeat('a', 64))
    t.checkEq("the roundtrip conserves the worker unit",
              readBack.record.workerUnit,
              "ironkeeper-job-20260101T000000Z-0001.service")
    t.checkEq("the roundtrip conserves the invocation identity",
              readBack.record.workerInvocationId, "0123456789abcdef")
    t.checkEq("the roundtrip conserves the boot identity",
              readBack.record.workerBootId,
              "b5665439-6b2f-461d-98ab-82d09852e409")
    t.checkEq("the roundtrip conserves the authority digest",
              readBack.record.authorityDigest, repeat('d', 64))
    t.checkEq("the roundtrip conserves the coverage",
              readBack.record.progressBytesRead, "1048576")
    t.check("the roundtrip conserves the wake authorisation",
            readBack.record.allowWake)
    t.checkEq("the roundtrip conserves the state",
              $readBack.record.state, $JobState.jsAccepted)

proc witnessEmbeddedSourceSubject(t: TestSuite) =
  ## W4/F04: the embedded source subject and its qualification.
  ##
  ## The subject is a **build input** compiled into the executable
  ## (`CompiledSourceCommit`), never a runtime guess, and it is conserved
  ## through the surfaces that state it: the service state, the status document
  ## and the durable job record the worker is bound to.
  ##
  ## The witness compares the value against the **expected subject** - the one
  ## the caller says this binary was built from (`IRK_EXPECT_SOURCE_COMMIT`) -
  ## and not merely against the empty string. A binary that names a commit the
  ## caller did not expect fails here, which is the comparison a qualified
  ## identity needs.
  let identity = sourceCommitIdentity()
  let expected = getEnv("IRK_EXPECT_SOURCE_COMMIT")
  if expected.len > 0:
    t.check("the executable names exactly the expected source subject",
            identity == expected)
    t.check("a binary built for an expected subject is qualified",
            sourceQualifiedIdentity())
  else:
    # A binary nobody labelled is not a qualified artefact, and saying so is
    # the correct answer rather than an assumed commit.
    t.check("an unlabelled build names no commit", identity == "unknown")
    t.check("an unlabelled build is not qualified", not sourceQualifiedIdentity())
  t.check("the source subject is either absent or a full commit identity",
          identity == "unknown" or validSourceCommitIdentity(identity))
  # The shape rule, in both directions: the exact subject is accepted and every
  # near-miss a build could produce is refused.
  t.check("a full lowercase commit is a valid identity",
          validSourceCommitIdentity("e7ccfc70a32e0321bc214f666e3ddd48bd408b20"))
  t.check("an abbreviated commit is not a valid identity",
          not validSourceCommitIdentity("e7ccfc7"))
  t.check("an upper-case commit is not a valid identity",
          not validSourceCommitIdentity("E7CCFC70A32E0321BC214F666E3DDD48BD408B20"))
  t.check("the literal unknown is not a valid identity",
          not validSourceCommitIdentity("unknown"))
  t.check("an empty value is not a valid identity",
          not validSourceCommitIdentity(""))
  t.check("a commit with trailing text is not a valid identity",
          not validSourceCommitIdentity(
            "e7ccfc70a32e0321bc214f666e3ddd48bd408b20-dirty"))
  let work = newStateDirectory("irk-durable-source-subject")
  defer: removeDir(work)
  var state = initState(ServiceConfig(stateDirectory: work))
  t.checkEq("the service state carries the embedded subject",
            state.sourceCommit, identity)
  let status = statusDocument(state)
  t.checkEq("the status document publishes the embedded subject",
            status["source"]["commit"].getStr, identity)
  let paths = pathsOf(work, TestJobId)
  createDir(paths.root)
  var record = JobRecord(jobId: TestJobId, state: JobState.jsAccepted)
  record.sourceCommit = state.sourceCommit
  t.check("the job record that binds the subject is published",
          publishRecord(work, record))
  let stored = readRecord(work, TestJobId)
  t.check("the published record is readable", stored.ok)
  if stored.ok:
    t.checkEq("the job the worker is bound to carries the embedded subject",
              stored.record.sourceCommit, identity)

proc witnessAmbiguousSubmission(t: TestSuite) =
  ## A submission client that reached no conclusion is unresolved, not rejected.
  ##
  ## `systemd-run` is a client of a separate manager. A timeout, a launch
  ## failure or an interruption says nothing about what the manager decided, so
  ## none of them may be recorded as a definitive rejection: the job stays
  ## unresolved and is never resubmitted automatically.
  const unit = "ironkeeper-job-20260101T000000Z-0001.service"
  const boot = "b5665439-6b2f-461d-98ab-82d09852e409"
  for outcome in [eoTimedOut, eoLaunchFailed]:
    let classified = classifySubmission(outcome, 0, "connection reset", unit,
                                        boot)
    t.check("an unanswered submission is unresolved (" & $outcome & ")",
            classified.kind == usUnknown)
    t.checkContains("the unresolved submission names its cause",
                    classified.reason, "no conclusion")
    t.checkContains("the unresolved submission states what could not be " &
                    "established", classified.reason, "not established")
  let nonzero = classifySubmission(eoNonZeroExit, 1, "Unit already exists",
                                   unit, boot)
  t.check("a client that was itself terminated reports no manager decision",
          nonzero.kind == usUnknown)
  let refused = classifySubmission(eoSucceeded, 1, "Unit already exists", unit,
                                   boot)
  t.check("a completed client that answered non-zero carries the manager's " &
          "refusal", refused.kind == usRejected)
  let accepted = classifySubmission(eoSucceeded, 0, "", unit, boot)
  t.check("a completed client with a zero status is unresolved until the unit " &
          "is observed", accepted.kind == usUnknown)
  t.checkEq("the classification keeps the boot identity", accepted.bootId, boot)
  let work = newStateDirectory("irk-durable-ambiguous-submission")
  defer: removeDir(work)
  let paths = pathsOf(work, TestJobId)
  createDir(paths.root)
  var submission = SubmissionRecord(jobId: TestJobId, request: newRequest(),
    requestIdentity: repeat('a', 64), unit: unit, state: ssPending,
    invocationId: "", bootId: boot, createdAt: "2026-12-13T00:00:00Z",
    updatedAt: "2026-12-13T00:01:00Z")
  t.check("the unresolved intent is published",
          publishSubmissionOnce(paths.root, submission).ok)
  submission.state = ssUnresolved
  submission.updatedAt = "2026-12-13T00:02:00Z"
  t.check("the observed ambiguity is recorded durably",
          updateSubmission(paths.root, submission).ok)
  let stored = readSubmission(paths.root)
  t.check("the unresolved submission is readable", stored.ok)
  if stored.ok:
    t.checkEq("the durable submission stays unresolved",
              $stored.record.state, $ssUnresolved)
    t.check("no invocation identity was invented for an unanswered submission",
            stored.record.invocationId.len == 0)

proc witnessWorkerBinding(t: TestSuite) =
  ## A worker that cannot prove it is the submitted worker does not execute,
  ## and an authoritative receipt is never executed again.
  when defined(linux):
    let work = newStateDirectory("irk-durable-worker-binding")
    defer: removeDir(work)
    let paths = pathsOf(work, TestJobId)
    createDir(paths.root)
    writeFile(paths.manifest, "{}\n")
    var record = JobRecord(jobId: TestJobId, state: JobState.jsAccepted,
      workerUnit: "ironkeeper-job-20260101T000000Z-0001.service",
      pinnedExecutableDigest: repeat('e', 64))
    record.createdAt = "2026-12-13T00:00:00Z"
    record.updatedAt = record.createdAt
    t.check("the unit-bound record is published", publishRecord(work, record))
    let exitCode = runWorker(paths.root)
    t.checkEq("a worker outside the unit the job is bound to is refused",
              exitCode, 6)
    let stored = readRecord(work, TestJobId)
    t.check("the record is readable", stored.ok)
    if stored.ok:
      t.checkEq("the refused worker did not change the job state",
                $stored.record.state, $JobState.jsAccepted)
    t.check("the refused worker published no receipt",
            not readTerminal(work, TestJobId).ok)
    # ---- an authoritative receipt dominates the mutable record --------------
    let second = newStateDirectory("irk-durable-worker-terminal")
    defer: removeDir(second)
    let secondPaths = pathsOf(second, TestJobId)
    createDir(secondPaths.root)
    writeFile(secondPaths.manifest, "{}\n")
    var terminalRecord = JobRecord(jobId: TestJobId,
                                   state: JobState.jsSucceeded)
    terminalRecord.createdAt = "2026-12-13T00:00:00Z"
    terminalRecord.updatedAt = terminalRecord.createdAt
    t.check("the terminal record is published",
            publishRecord(second, terminalRecord))
    var receipt = newJObject()
    receipt["service_disposition"] = newJString("succeeded")
    t.check("the terminal receipt is published",
            publishTerminalOnce(second, TestJobId, receipt).ok)
    let terminalExit = runWorker(secondPaths.root)
    t.check("a job that already carries an authoritative receipt is not " &
            "executed again (" & $terminalExit & ")", terminalExit != 0)
    t.check("the authoritative receipt is still the published one",
            readTerminal(second, TestJobId).ok)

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
  # ---- an existing pin is verified, never repaired ---------------------------
  #
  # A pin whose bytes no longer match its name is a compromised implementation.
  # Replacing it would silently substitute a "fresh copy" for the thing that
  # was supposed to be immutable, so the pin is refused and the bytes stay as
  # they are for an operator to read.
  writeFile(first.path, "tampered bytes\n")
  writeFile(source, "the first build\n")
  let repair = pinExecutable(work, source)
  t.check("a pin that no longer matches its digest is refused", not repair.ok)
  t.checkContains("the refusal names the digest mismatch", repair.reason,
                  "digest")
  t.checkEq("the refused repair did not replace the pin",
            readFile(first.path), "tampered bytes\n")
  # ---- a pin whose directory synchronisation failed is not acknowledged ------
  writeFile(source, "the third build\n")
  directorySyncFailureInjected = true
  let unacknowledged = pinExecutable(work, source)
  directorySyncFailureInjected = false
  t.check("a pin whose directory synchronisation failed is not acknowledged",
          not unacknowledged.ok)
  t.check("the unacknowledged pin names the synchronisation",
          unacknowledged.reason.contains("synchronis") or
            unacknowledged.reason.contains("durably"))

proc witnessRecoveredCheckpointDurability(t: TestSuite) =
  ## A checkpoint that is **visible** is not yet a checkpoint whose coverage was
  ## acknowledged durable. The reconciliation has to establish the durability
  ## itself - the file and the containing directory - and when it cannot, the
  ## coverage is not adopted at all.
  let work = newStateDirectory("irk-durable-recovery")
  defer: removeDir(work)
  let attempt = durableAttemptFor(work)
  let path = pathsOf(work, TestJobId).checkpoint
  t.check("the attempt publishes a checkpoint",
          publishDurableCheckpoint(attempt,
            SurfaceProgress(bytesRead: 1048576'u64,
                            capacityBytes: 2147483648'u64), "transfer", false))
  # ---- the directory synchronisation of the recovery fails ------------------
  #
  # This is the state a crash after the rename leaves behind: the name exists
  # in the running kernel and its directory was never synchronised, so nothing
  # may adopt the coverage the name carries.
  directorySyncFailureInjected = true
  let unestablished = adoptRecoveredCheckpoint(path)
  directorySyncFailureInjected = false
  t.check("a recovery whose directory synchronisation fails adopts nothing",
          not unestablished.ok)
  t.checkContains("the refusal names the synchronisation",
                  unestablished.reason, "synchronis")
  # The recovered checkpoint is still **reported**, so the caller can name what
  # it refused to adopt; what it must not do is adopt it. Admission is the
  # `ok` flag, and it is false.
  t.checkEq("the refused recovery reports the coverage it did not adopt",
            unestablished.checkpoint.coveredBytes, "1048576")
  t.check("the refused recovery adopts nothing", not unestablished.ok)
  # ---- the file synchronisation of the recovery fails -----------------------
  syncFailureInjected = true
  let fileFailure = adoptRecoveredCheckpoint(path)
  syncFailureInjected = false
  t.check("a recovery whose file synchronisation fails adopts nothing",
          not fileFailure.ok)
  # ---- the reconciliation can establish the durability ---------------------
  let adopted = adoptRecoveredCheckpoint(path)
  t.check("a recovery that synchronises adopts the checkpoint", adopted.ok)
  t.checkEq("the adopted coverage is the checkpoint's own",
            adopted.checkpoint.coveredBytes, "1048576")
  t.checkContains("the durability is reported as a reconciliation observation",
                  adopted.observation, "not a retrospective")
  t.checkContains("the observation states that it is not the original " &
                  "acknowledgement", adopted.observation, "original publication")

proc witnessPinRetryCompletesPublication(t: TestSuite) =
  ## A retry after an incomplete publication **completes** it instead of
  ## acknowledging it: the existing bytes are verified, the naming record is
  ## ensured and the directory is synchronised. A pin whose naming record names
  ## another digest is never overwritten.
  let work = newStateDirectory("irk-durable-pin-retry")
  defer: removeDir(work)
  let source = work / "source-binary"
  writeFile(source, "the retried build\n")
  let digest = digestOfFile(source).digest
  let pinned = pinnedExecutablePath(work, digest)
  createDir(parentDir(pinned))
  # The visible pin of a publication that stopped after the exclusive link.
  writeFile(pinned, readFile(source))
  t.check("the interrupted publication left no naming record",
          not fileExists(parentDir(pinned) / PinRecordFileName))
  let retried = pinExecutable(work, source)
  t.check("the retry completes the pin", retried.ok)
  t.check("the retry published the naming record",
          fileExists(parentDir(pinned) / PinRecordFileName))
  t.checkEq("the retry reused the existing bytes", readFile(pinned),
            "the retried build\n")
  # ---- a retry whose synchronisation fails is not acknowledged --------------
  writeFile(source, "the fourth build\n")
  let fourthDigest = digestOfFile(source).digest
  let fourthPin = pinnedExecutablePath(work, fourthDigest)
  createDir(parentDir(fourthPin))
  writeFile(fourthPin, readFile(source))
  directorySyncFailureInjected = true
  let refused = pinExecutable(work, source)
  directorySyncFailureInjected = false
  t.check("a retry whose synchronisation fails is not acknowledged",
          not refused.ok)
  # ---- a naming record that names another digest is never overwritten ------
  let recordPath = parentDir(fourthPin) / PinRecordFileName
  let foreignRecord = "{\"schema_version\": 1, \"digest\": \"" &
    repeat('0', 64) & "\"}\n"
  writeFile(recordPath, foreignRecord)
  let mismatch = pinExecutable(work, source)
  t.check("a mismatched naming record refuses the retry", not mismatch.ok)
  t.checkContains("the refusal says the pin is never overwritten",
                  mismatch.reason, "never overwritten")
  t.checkEq("the mismatched naming record was not rewritten",
            readFile(recordPath), foreignRecord)

proc witnessRecoveryThroughReconciliation(t: TestSuite) =
  ## The **reconciliation boundary** itself, which is what a restart runs: a
  ## checkpoint that is visible but whose durability cannot be established
  ## leaves the job unresolved and imports no coverage; a checkpoint whose
  ## durability the reconciliation establishes makes the job
  ## `recovery_required`, names the conserved coverage and reports the
  ## durability as an observation of this reconciliation.
  # ---- the synchronisation fails: the job stays unresolved ------------------
  let unresolvedDir = newStateDirectory("irk-durable-reconcile-unresolved")
  defer: removeDir(unresolvedDir)
  let unresolvedPaths = pathsOf(unresolvedDir, TestJobId)
  let unresolvedAttempt = durableAttemptFor(unresolvedDir)
  t.check("the attempt publishes a checkpoint",
          publishDurableCheckpoint(unresolvedAttempt,
            SurfaceProgress(bytesRead: 1048576'u64,
                            capacityBytes: 2147483648'u64), "transfer", false))
  var unresolvedRecord = durableRecordFor(unresolvedPaths)
  unresolvedRecord.state = JobState.jsRunning
  t.check("the unresolved job record is published",
          publishRecord(unresolvedDir, unresolvedRecord))
  var unresolvedState = initState(ServiceConfig(stateDirectory: unresolvedDir))
  unresolvedState.jobs = @[readRecord(unresolvedDir, TestJobId).record]
  directorySyncFailureInjected = true
  discard reconcileRecord(unresolvedState, 0)
  directorySyncFailureInjected = false
  t.checkEq("a checkpoint whose durability cannot be established leaves the " &
            "job unresolved", unresolvedState.jobs[0].state, jsUnresolved)
  t.check("no coverage is imported from an unestablished checkpoint",
          unresolvedState.jobs[0].progressBytesRead.len == 0)
  t.checkContains("the unresolved reason names the durability",
                  unresolvedState.jobs[0].stateReason, "durability")
  # ---- the synchronisation succeeds: the coverage is conserved --------------
  let conservedDir = newStateDirectory("irk-durable-reconcile-conserved")
  defer: removeDir(conservedDir)
  let conservedPaths = pathsOf(conservedDir, TestJobId)
  let conservedAttempt = durableAttemptFor(conservedDir)
  t.check("the conserved attempt publishes a checkpoint",
          publishDurableCheckpoint(conservedAttempt,
            SurfaceProgress(bytesRead: 1048576'u64,
                            capacityBytes: 2147483648'u64), "transfer", false))
  var conservedRecord = durableRecordFor(conservedPaths)
  t.check("the conserved job record is published",
          publishRecord(conservedDir, conservedRecord))
  var conservedState = initState(ServiceConfig(stateDirectory: conservedDir))
  conservedState.jobs = @[readRecord(conservedDir, TestJobId).record]
  discard reconcileRecord(conservedState, 0)
  t.checkEq("a checkpoint whose durability the reconciliation establishes " &
            "requires recovery", conservedState.jobs[0].state,
            jsRecoveryRequired)
  t.checkEq("the conserved coverage is the checkpoint's own",
            conservedState.jobs[0].progressBytesRead, "1048576")
  t.checkContains("the durability is reported as a reconciliation observation",
                  conservedState.jobs[0].stateReason, "not a retrospective")
  t.checkContains("nothing is resumed", conservedState.jobs[0].stateReason,
                  "not resumed")

proc runSuite*(): int =
  var t = newTestSuite("service-durability")
  witnessRequestIdentity(t)
  witnessOrphanedClaimReclaim(t)
  witnessSubmissionRecord(t)
  witnessCheckpointDurability(t)
  witnessExclusivePublicationVisibility(t)
  witnessNoUnreadClaim(t)
  witnessTerminalConservation(t)
  witnessTerminalCoverageConservation(t)
  witnessTerminalReadErrorEvidence(t)
  witnessCheckpointPublicationFailure(t)
  witnessCheckpointIdentity(t)
  witnessRecoveredCheckpointDurability(t)
  witnessRecoveryThroughReconciliation(t)
  witnessPinRetryCompletesPublication(t)
  witnessJobRecordRoundtrip(t)
  witnessEmbeddedSourceSubject(t)
  witnessAmbiguousSubmission(t)
  witnessWorkerBinding(t)
  witnessForeignCustody(t)
  witnessPinning(t)
  t.finish()

when isMainModule:
  quit(runSuite())


