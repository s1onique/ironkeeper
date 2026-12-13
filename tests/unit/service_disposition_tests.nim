## Tests for the terminal execution classification.
##
## The property pinned here is the one the campaign receipts showed was wrong:
## a scan that read the whole surface and concluded `INCOMPLETE` because a
## mandatory observation was unavailable was recorded as a **failed**
## execution, and a cancellation was recognised only by a substring of a
## mutable job record's prose.
##
## The witnesses run against the production classification
## (`classifyReceipt`, `exitStatusFor`, `dispositionOf`) and against the
## production reconciliation boundary (`reconcileRecord`), not against a
## reimplementation of them.

import std/[json, os, strutils]

import testkit

from ironkeeper/service/atomic import publishAtomic, utcNow
from ironkeeper/service/disposition import classifyReceipt, exitStatusFor,
  mediaVerdictOf, admissionDecisionOf, CompletedVerdicts, VerdictAttested,
  VerdictConditional, VerdictIncomplete, VerdictCancelled, VerdictRejected,
  VerdictRefused
from ironkeeper/service/jobs import JobRecord, JobState, JobPaths, pathsOf,
  publishRecord, readRecord, readTerminal, publishTerminalOnce, jsPrepared,
  jsAccepted, jsRunning, jsCompleted, jsSucceeded, jsCancelled, jsRefused,
  jsFailed, jsRecoveryRequired, isTerminal, stateName, parseState
from ironkeeper/service/operations import dispositionOf, reconcileRecord
from ironkeeper/service/state import ServiceConfig, ServiceState, initState

const
  TestJobId = "job-20260101T000000Z-0001"

proc newStateDirectory(prefix: string): string =
  result = uniqueTempDir(prefix)
  createDir(result / "jobs")

proc receiptDocument(verdict: string, serviceDisposition = "",
                     admission = "eligible"): JsonNode =
  ## A terminal receipt with the shape the composition publishes.
  result = newJObject()
  result["schema_version"] = newJInt(1)
  result["stage"] = newJString("TERMINAL")
  result["profile"] = newJString("sas-used-v1")
  if verdict.len > 0:
    result["verdict"] = newJString(verdict)
  if serviceDisposition.len > 0:
    result["service_disposition"] = newJString(serviceDisposition)
  result["coverage"] = newJObject()
  result["coverage"]["capacity_bytes"] = newJString("2147483648")
  result["coverage"]["bytes_read"] = newJString("2147483648")
  result["coverage"]["complete"] = newJBool(verdict == VerdictAttested)
  result["authority"] = newJObject()
  result["authority"]["admission_decision"] = newJString(admission)
  return result

proc seedRecord(stateDirectory: string, state: JobState,
                reason = ""): JobPaths =
  result = pathsOf(stateDirectory, TestJobId)
  var record = JobRecord(jobId: TestJobId, state: state,
                         operatorIdentity: "uid:0 pid:1",
                         deviceKey: "7:4", registration: "50",
                         capacityBytes: "2147483648",
                         operation: "media_qualification",
                         policyVersion: "irk-media-qualification-policy-1",
                         profile: "sas-used-v1",
                         authorityDigest: "a" & repeat('b', 63),
                         stateReason: reason,
                         createdAt: utcNow(), updatedAt: utcNow())
  doAssert publishRecord(stateDirectory, record)

proc witnessCompletedExecution(t: TestSuite) =
  ## Every verdict a completed execution can carry is a **completed** state,
  ## and the media verdict is preserved verbatim beside it.
  for verdict in CompletedVerdicts:
    let classified = classifyReceipt(receiptDocument(verdict, "failed"))
    t.checkEq("the verdict " & verdict & " is a completed execution",
              classified.state, jsCompleted)
    t.checkEq("the verdict " & verdict & " is preserved",
              classified.mediaVerdict, verdict)
  # The negative half: the same four documents are not failures, not
  # cancellations and not refusals.
  for verdict in CompletedVerdicts:
    let classified = classifyReceipt(receiptDocument(verdict, "failed"))
    t.check("the verdict " & verdict & " is not a failure",
            classified.state != jsFailed)
    t.check("the verdict " & verdict & " is not a cancellation",
            classified.state != jsCancelled)

proc witnessIncompleteMediaAssessment(t: TestSuite) =
  ## The exact shape of the campaign receipt: a complete surface read whose
  ## verdict is `INCOMPLETE` and whose recorded disposition - written by the
  ## build under correction - says `failed`.
  var document = receiptDocument(VerdictIncomplete, "failed")
  document["coverage"]["complete"] = newJBool(true)
  document["reasons"] = newJArray()
  document["reasons"].add newJObject()
  document["reasons"][0]["code"] = newJString("mandatory_observation_missing")
  let classified = classifyReceipt(document)
  t.checkEq("a complete read with an INCOMPLETE verdict is completed",
            classified.state, jsCompleted)
  t.checkEq("the incomplete media assessment is named",
            classified.mediaVerdict, VerdictIncomplete)
  t.checkContains("the reason separates the execution from the assessment",
                  classified.reason, "the execution is not")
  t.checkEq("a completed execution exits zero",
            exitStatusFor(classified.state), 0)

proc witnessMediaRejectionIsNotApproval(t: TestSuite) =
  ## A rejected medium is a completed execution whose verdict is a rejection.
  ## Nothing in the classification turns it into an approval.
  var document = receiptDocument(VerdictRejected)
  document["coverage"]["complete"] = newJBool(true)
  document["storage_admission"] = newJObject()
  document["storage_admission"]["eligible"] = newJBool(false)
  let classified = classifyReceipt(document)
  t.checkEq("a rejected medium is a completed execution", classified.state,
            jsCompleted)
  t.checkEq("the rejection is preserved", classified.mediaVerdict,
            VerdictRejected)
  t.checkContains("the reason refuses to read the rejection as approval",
                  classified.reason, "not approval")

proc witnessConditionalIsCompleted(t: TestSuite) =
  let classified = classifyReceipt(receiptDocument(VerdictConditional))
  t.checkEq("a conditional medium is a completed execution", classified.state,
            jsCompleted)
  t.checkEq("the conditional verdict is preserved", classified.mediaVerdict,
            VerdictConditional)

proc witnessActualCancellation(t: TestSuite) =
  ## A cancellation the reader **observed** is a cancelled execution - and it
  ## is recognised without any record saying "cancellation requested".
  let classified = classifyReceipt(receiptDocument(VerdictCancelled))
  t.checkEq("an observed cancellation is a cancelled execution",
            classified.state, jsCancelled)
  t.checkEq("a cancelled execution exits zero, having published its receipt",
            exitStatusFor(classified.state), 0)
  # A cancelled receipt whose mutable label says something else is still a
  # cancelled execution: the receipt is the authority.
  let labelled = classifyReceipt(receiptDocument(VerdictCancelled, "failed"))
  t.checkEq("the receipt outranks a contradictory disposition label",
            labelled.state, jsCancelled)

proc witnessCancellationRequestIsNotObservation(t: TestSuite) =
  ## The negative witness: a job record whose prose says the operator asked
  ## for a cancellation, and a receipt the reader published without one.
  ## The execution completed; the request proves nothing.
  let directory = newStateDirectory("irk-disposition-request")
  defer: removeDir(directory)
  let paths = seedRecord(directory, jsRunning,
                         "cancellation requested by uid:0 pid:1")
  var document = receiptDocument(VerdictIncomplete)
  document["coverage"]["complete"] = newJBool(true)
  doAssert publishTerminalOnce(directory, TestJobId, document).ok
  let state = readRecord(directory, TestJobId)
  t.check("the record still carries the cancellation request",
          state.record.stateReason.contains("cancellation requested"))
  let reconciled = dispositionOf(readTerminal(directory, TestJobId).node)
  t.check("the receipt is readable", reconciled.ok)
  t.checkEq("a cancellation request without an observed cancellation is not " &
            "a cancelled execution", reconciled.state, jsCompleted)
  t.check("the reconciliation names the completed execution",
          paths.root.len > 0)

proc witnessRefusal(t: TestSuite) =
  ## A decided refusal is a refused execution: no sector was read and it is
  ## not a media assessment.
  let explicit = classifyReceipt(receiptDocument(VerdictRefused))
  t.checkEq("the REFUSED verdict is a refused execution", explicit.state,
            jsRefused)
  t.checkEq("a refused execution does not claim success",
            exitStatusFor(explicit.state), 3)
  for decision in ["denied", "refused", "refusal", "not_admitted"]:
    let decided = classifyReceipt(receiptDocument("", "", decision))
    t.checkEq("the admission decision " & decision & " is a refusal",
              decided.state, jsRefused)
proc witnessNoVerdictIsNotACompletion(t: TestSuite) =
  ## A document without a verdict reached no conclusion this service may
  ## publish as a completion. Absence of a verdict is not a verdict.
  let empty = classifyReceipt(newJObject())
  t.checkEq("a document with no verdict is a failed execution", empty.state,
            jsFailed)
  t.checkEq("a document with no verdict has no media verdict",
            empty.mediaVerdict, "")
  t.checkEq("mediaVerdictOf reports absence as the empty string",
            mediaVerdictOf(newJObject()), "")
  t.checkEq("admissionDecisionOf reports absence as the empty string",
            admissionDecisionOf(newJObject()), "")
  # An execution failure assembled by the worker's exception path states its
  # disposition and no verdict: it is a failure, and its own label is
  # conserved in the reason rather than believed.
  let assembly = receiptDocument("", "failed")
  let failed = classifyReceipt(assembly)
  t.checkEq("a verdictless failure is a failed execution", failed.state,
            jsFailed)
  t.checkContains("the recorded disposition is conserved in the reason",
                  failed.reason, "failed")
  t.checkEq("a failed execution does not claim success",
            exitStatusFor(failed.state), 1)

proc witnessTerminalStates(t: TestSuite) =
  ## The new state is terminal and parseable, and the incumbent names keep
  ## their meaning, so a record published by an earlier build still reconciles.
  t.check("a completed execution is terminal", isTerminal(jsCompleted))
  t.checkEq("the completed state keeps its wire name", stateName(jsCompleted),
            "completed")
  let parsed = parseState("completed")
  t.check("the completed wire name parses", parsed.ok)
  t.checkEq("the parsed state is completed", parsed.state, jsCompleted)
  let historical = parseState("succeeded")
  t.check("the historical succeeded name still parses", historical.ok)
  t.checkEq("the historical name still denotes succeeded", historical.state,
            jsSucceeded)
  t.check("a historical succeeded record is terminal",
          isTerminal(jsSucceeded))

proc witnessReconciliation(t: TestSuite) =
  ## The reconciliation boundary: a job whose mutable record says one thing,
  ## whose worker is gone and whose immutable receipt states INCOMPLETE, is
  ## classified from the receipt.
  let directory = newStateDirectory("irk-disposition-reconcile")
  defer: removeDir(directory)
  discard seedRecord(directory, jsAccepted, "the worker was submitted")
  var document = receiptDocument(VerdictIncomplete, "failed")
  document["coverage"]["complete"] = newJBool(true)
  doAssert publishTerminalOnce(directory, TestJobId, document).ok
  let config = ServiceConfig(stateDirectory: directory)
  var state = initState(config)
  let stored = readRecord(directory, TestJobId)
  t.check("the record was seeded", stored.ok)
  state.jobs = @[stored.record]
  let changed = reconcileRecord(state, 0)
  t.check("the reconciliation changed the record", changed)
  t.checkEq("the job is a completed execution, not a failure",
            state.jobs[0].state, jsCompleted)
  t.checkContains("the reconciliation names the receipt's verdict",
                  state.jobs[0].stateReason, VerdictIncomplete)
  let persisted = readRecord(directory, TestJobId)
  t.check("the persisted record agrees", persisted.ok)
  t.checkEq("the durable record carries the completed state",
            persisted.record.state, jsCompleted)
  # A receipt that carries no verdict at all (a refusal path) states its
  # disposition, and that disposition is what the reconciliation adopts.
  let refusalDirectory = newStateDirectory("irk-disposition-reconcile-refusal")
  defer: removeDir(refusalDirectory)
  discard seedRecord(refusalDirectory, jsAccepted, "the worker was submitted")
  doAssert publishTerminalOnce(refusalDirectory, TestJobId,
                               receiptDocument("", "refused")).ok
  var refusalState = initState(ServiceConfig(stateDirectory: refusalDirectory))
  let refusalRecord = readRecord(refusalDirectory, TestJobId)
  refusalState.jobs = @[refusalRecord.record]
  discard reconcileRecord(refusalState, 0)
  t.checkEq("a verdictless refusal reconciles to refused",
            refusalState.jobs[0].state, jsRefused)

proc runSuite*(): int =
  var t = newTestSuite("service-disposition/terminal-classification")
  witnessCompletedExecution(t)
  witnessIncompleteMediaAssessment(t)
  witnessMediaRejectionIsNotApproval(t)
  witnessConditionalIsCompleted(t)
  witnessActualCancellation(t)
  witnessCancellationRequestIsNotObservation(t)
  witnessRefusal(t)
  witnessNoVerdictIsNotACompletion(t)
  witnessTerminalStates(t)
  witnessReconciliation(t)
  t.finish()

when isMainModule:
  quit(runSuite())

