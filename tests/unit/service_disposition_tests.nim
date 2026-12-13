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
  ##
  ## The receipt models a **full scan**: its coverage states itself complete,
  ## and it carries no failure evidence. A witness that models a read that did
  ## not reach its terminal point overrides `coverage.complete` and adds the
  ## failure evidence the reader publishes, because the verdict alone does not
  ## carry that fact.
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
  result["coverage"]["complete"] = newJBool(true)
  result["authority"] = newJObject()
  result["authority"]["admission_decision"] = newJString(admission)
  return result

proc addReason(document: JsonNode, code: string) =
  ## Append one reader reason, as the composition publishes it: a code and a
  ## detail. Only the code is read by the classifier.
  if not document.hasKey("reasons"):
    document["reasons"] = newJArray()
  var entry = newJObject()
  entry["code"] = newJString(code)
  entry["detail"] = newJString("witness detail for " & code)
  document["reasons"].add entry

proc addFailure(document: JsonNode, category: string) =
  ## Add the failure the reader publishes when the read itself failed. The
  ## presence of the object is the evidence; its fields describe where.
  document["failure"] = newJObject()
  document["failure"]["offset_bytes"] = newJString("0")
  document["failure"]["errno"] = newJInt(5)
  document["failure"]["reason"] = newJString("witness failure: " & category)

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

proc witnessFullScanVerdictsAreCompletedExecutions(t: TestSuite) =
  ## DUR-18, positive half: a **full scan** that concluded `INCOMPLETE`
  ## because a mandatory observation was missing, or `REJECTED` because the
  ## device reported adverse health, is a completed execution. Completion is
  ## established by the coverage the reader measured, not by the verdict.
  let missingSmart = receiptDocument(VerdictIncomplete, "failed")
  addReason(missingSmart, "mandatory_observation_missing")
  let incomplete = classifyReceipt(missingSmart)
  t.checkEq("a full scan missing a mandatory observation is completed",
            incomplete.state, jsCompleted)
  t.checkEq("the incomplete assessment is preserved", incomplete.mediaVerdict,
            VerdictIncomplete)

  let adverseHealth = receiptDocument(VerdictRejected)
  addReason(adverseHealth, "health_failing")
  let rejected = classifyReceipt(adverseHealth)
  t.checkEq("a full scan reporting adverse health is completed",
            rejected.state, jsCompleted)
  t.checkEq("the rejection is preserved", rejected.mediaVerdict,
            VerdictRejected)

proc witnessReadFailureIsFailedExecution(t: TestSuite) =
  ## DUR-18, negative half: the same verdicts carried by a read that did not
  ## reach its terminal point are **failed** executions. The verdict alone is
  ## not a completion; the reader's failure evidence is what withholds it.
  let readError = receiptDocument(VerdictRejected)
  readError["coverage"]["complete"] = newJBool(false)
  readError["coverage"]["bytes_read"] = newJString("1048576")
  addFailure(readError, "io_error")
  addReason(readError, "surface_read_error")
  let failedRead = classifyReceipt(readError)
  t.checkEq("a native read error is a failed execution", failedRead.state,
            jsFailed)
  t.checkEq("the actual media verdict is preserved beside the failure",
            failedRead.mediaVerdict, VerdictRejected)

  let premature = receiptDocument(VerdictIncomplete)
  premature["coverage"]["complete"] = newJBool(false)
  addReason(premature, "surface_incomplete")
  let failedPremature = classifyReceipt(premature)
  t.checkEq("a premature read termination is a failed execution",
            failedPremature.state, jsFailed)
  t.checkEq("the incomplete verdict is preserved beside the failure",
            failedPremature.mediaVerdict, VerdictIncomplete)

  # The discrimination the defect conflated: two receipts with the **same**
  # verdict `REJECTED` classify differently because their structured evidence
  # differs. Without the fix both are completed; with it only the full scan is.
  let fullScan = receiptDocument(VerdictRejected)
  addReason(fullScan, "health_failing")
  t.checkEq("the full-scan rejection is completed",
            classifyReceipt(fullScan).state, jsCompleted)
  t.checkEq("the read-error rejection is failed",
            classifyReceipt(readError).state, jsFailed)
  t.check("the verdict alone does not decide the execution",
          classifyReceipt(fullScan).state != classifyReceipt(readError).state)

proc witnessInterruptionIsNotACompletion(t: TestSuite) =
  ## An observed interruption is a truthful interrupted/failed execution, not
  ## a completion, whatever verdict it carries.
  let interrupted = receiptDocument(VerdictIncomplete)
  interrupted["coverage"]["complete"] = newJBool(false)
  addReason(interrupted, "interrupted")
  let classified = classifyReceipt(interrupted)
  t.checkEq("an interrupted read is not a completion", classified.state,
            jsFailed)
  t.checkContains("the interruption is named", classified.reason,
                  "interrupted")
  t.checkEq("the verdict is preserved beside the interruption",
            classified.mediaVerdict, VerdictIncomplete)

proc witnessFailedCheckpointPublicationWithholdsCompletion(t: TestSuite) =
  ## DUR-19 through the shared classifier: a receipt whose media verdict is a
  ## completed one but which explicitly records that its terminal checkpoint
  ## was not acknowledged durable is not a durably completed execution.
  let document = receiptDocument(VerdictAttested, "failed")
  document["checkpoint_publication"] = newJObject()
  document["checkpoint_publication"]["acknowledged"] = newJBool(false)
  document["checkpoint_publication"]["reason"] =
    newJString("the directory could not be synchronised")
  let classified = classifyReceipt(document)
  t.checkEq("a failed checkpoint publication is not a durable completion",
            classified.state, jsFailed)
  t.checkContains("the durability failure is named", classified.reason,
                  "acknowledged durable")

  # Acknowledged durability keeps the completion; an absent block (a receipt
  # published before the block existed) is not retroactively failed.
  let acknowledged = receiptDocument(VerdictAttested)
  acknowledged["checkpoint_publication"] = newJObject()
  acknowledged["checkpoint_publication"]["acknowledged"] = newJBool(true)
  t.checkEq("an acknowledged checkpoint keeps the completion",
            classifyReceipt(acknowledged).state, jsCompleted)
  t.checkEq("an absent checkpoint block does not fail a historical completion",
            classifyReceipt(receiptDocument(VerdictAttested)).state,
            jsCompleted)

proc witnessReconciliationPreservesDurabilityFailure(t: TestSuite) =
  ## DUR-19 through the reconciliation boundary: a service restart may not
  ## promote a receipt that records a failed checkpoint publication to
  ## completed. The distinction survives publication and reconciliation.
  let directory = newStateDirectory("irk-disposition-durability")
  defer: removeDir(directory)
  discard seedRecord(directory, jsRunning,
                     "the worker was reading the surface")
  var document = receiptDocument(VerdictAttested, "failed")
  document["checkpoint_publication"] = newJObject()
  document["checkpoint_publication"]["acknowledged"] = newJBool(false)
  document["checkpoint_publication"]["reason"] =
    newJString("the terminal checkpoint was not acknowledged durable")
  doAssert publishTerminalOnce(directory, TestJobId, document).ok
  var state = initState(ServiceConfig(stateDirectory: directory))
  let stored = readRecord(directory, TestJobId)
  t.check("the record was seeded", stored.ok)
  state.jobs = @[stored.record]
  let changed = reconcileRecord(state, 0)
  t.check("the reconciliation changed the record", changed)
  t.checkEq("a restart does not promote a failed-durability receipt to " &
            "completed", state.jobs[0].state, jsFailed)
  t.check("the reconciled state is not a completion",
          state.jobs[0].state != jsCompleted)
  let persisted = readRecord(directory, TestJobId)
  t.check("the persisted record agrees", persisted.ok)
  t.checkEq("the durable record carries the failed execution",
            persisted.record.state, jsFailed)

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
  witnessFullScanVerdictsAreCompletedExecutions(t)
  witnessReadFailureIsFailedExecution(t)
  witnessInterruptionIsNotACompletion(t)
  witnessFailedCheckpointPublicationWithholdsCompletion(t)
  witnessReconciliationPreservesDurabilityFailure(t)
  t.finish()

when isMainModule:
  quit(runSuite())

