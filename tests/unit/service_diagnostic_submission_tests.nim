## The operational entry witness of the `sas_diagnostics` submission.
##
## ## Why this module exists
##
## The diagnostic executor, its protocol corrections, its receipt composition
## and its report exposure were qualified in the predecessor work, and none of
## that is re-tested here. What was never qualified is that the operation is
## **reachable**: the deployed service answered a real `attestation.start` for
## `sas_diagnostics` with
##
##   "the operation sas_diagnostics is not implemented by this service; the
##    surface read and the media qualification are the operations it supervises"
##
## because `service/operations.nim:resolveOperation` had no branch for
## `opSasDiagnostics`. The refusal happened before the maintenance authority was
## read, so it named no authority, no device and no evidence: it was an
## omission of the *submission* path, not a decision of the policy.
##
## ## What is exercised
##
## The regression input is the **captured** request document of the refused
## commissioning attempt, read from the preserved evidence bundle rather than
## retyped, so the witness cannot drift away from what the service actually
## refused. It is submitted through the service's own JSON-RPC entry
## (`handleRequest`), which is the same function the control socket calls: the
## request decoding, the closed method vocabulary, the operator identity, the
## device reconciliation, the operation resolver and the maintenance admission
## are all the production ones. The only substitution is the passive inventory,
## which is an observation the service normally reads from sysfs.
##
## A refusal is therefore allowed to be an **admission** refusal - no device, no
## authority, a window that does not cover this operation. What is not allowed,
## and what this witness fails on, is a refusal that says the operation is not
## part of the service at all, that the name is outside the vocabulary, or that
## the build has no executor for it. Those three are the ways an operation can
## silently stop being itself.

import std/[json, os, strutils]

import testkit

from ironkeeper/service/state import ServiceConfig, ServiceState, initState
from ironkeeper/service/inventory import InventorySnapshot, DeviceObservation
from ironkeeper/service/net import PeerIdentity
from ironkeeper/service/rpc import handleRequest
from ironkeeper/service/operations import resolveOperation, baseRecord, buildManifest
from ironkeeper/service/executor import selectExecutor
from ironkeeper/storage/safety/policy import opSasDiagnostics, policyVersionOf,
  PolicyVersion
from ironkeeper/storage/safety/maintenance import MaintenanceScope
from ironkeeper/storage/safety/preflight import newPreflightReport,
  preflightDocument
from ironkeeper/storage/ownership/reconcile import OwnershipReport
from ironkeeper/contracts/schemaregistry import schemaText
from ironkeeper/contracts/validator import newValidator, validateAgainst

const
  ## The evidence bundle of the refused commissioning attempt. The request
  ## document is read from it, so the witness runs on the document the deployed
  ## service answered and not on a paraphrase of it.
  EvidenceBundle = "ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-CAPABILITIES-01"
  CapturedRequestName = "submission-request.json"
  CapturedOperation = "sas_diagnostics"
  CapturedDevice = "naa.5000c50059ad07db"

  ## The refusals that mean the operation stopped being itself. None of them is
  ## a policy decision about this device: each is a statement that the service
  ## does not know the operation, so each is a failure of integration.
  ResolverOmission = "is not implemented by this service"
  VocabularyRefusal = "is not in the closed operation vocabulary"
  ExecutorRefusal = "has no executor in this build"

  ## The words a refusal about this submission carries, and therefore the
  ## evidence that the operation reached the admission the service owns.
  AdmissionRefusals = ["maintenance authority", "maintenance scope",
                       "no physical device matches", "authority"]

  FixtureObservedAt = "2026-12-14T01:00:00Z"

proc repositoryRoot(): string =
  ## The root of the working tree this suite was compiled from.
  currentSourcePath().parentDir().parentDir().parentDir()

proc capturedRequestPath(): string =
  ## The preserved request document of the refused commissioning attempt.
  repositoryRoot() / ".factory" / "evidence" / EvidenceBundle /
    CapturedRequestName

proc fixtureInventory(): InventorySnapshot =
  ## The passive observation the submission is reconciled against.
  ##
  ## The device is the subject of the refused commissioning attempt. The
  ## observation is synthetic and carries no measurement: it states the
  ## identity the service would have read from sysfs, and nothing about the
  ## medium.
  InventorySnapshot(observedAt: FixtureObservedAt, complete: true,
    devices: @[DeviceObservation(key: "8:144", kernelName: "sdf",
      vendor: "IBM-ESXS", wwn: CapturedDevice,
      serial: "6XS362L10000B2399EB6", model: "ST9900805SS",
      protocol: "sas", capacityBytes: "900185481216", registration: "18",
      identityConfidence: "high", usage: "no_mount_observed",
      observedAt: FixtureObservedAt)])

proc newFixtureState(root: string): ServiceState =
  ## A service state whose durable directory is private to this suite.
  ##
  ## Only the observation is substituted. The configuration, the executable
  ## identity, the source identity and the job registry are the production
  ## ones, so a submission made against this state takes the production path.
  result = initState(ServiceConfig(stateDirectory: root / "state",
    socketPath: root / "control.sock", httpPort: 0, refreshSeconds: 5,
    controlSocketMode: 0o600))
  createDir(result.config.stateDirectory)
  result.inventory = fixtureInventory()


proc submitCaptured(state: var ServiceState): string =
  ## Submit the captured request through the service's own RPC entry.
  ##
  ## The peer is root, which is the identity the investigated submission used
  ## and the only identity a submission is accepted from by a default
  ## configuration.
  let captured =
    try:
      readFile(capturedRequestPath())
    except CatchableError:
      ""
  if captured.len == 0:
    # A witness that cannot read its regression input has established nothing.
    return ""
  let peer = PeerIdentity(available: true, uid: 0, gid: 0, pid: 1)
  handleRequest(state, captured, peer).body

proc refusalData(body: string): string =
  ## The `data` member of an error response, empty for any other document.
  try:
    let document = parseJson(body)
    if document.kind == JObject and document.hasKey("error") and
       document["error"].kind == JObject and
       document["error"].hasKey("data") and
       document["error"]["data"].kind == JString:
      return document["error"]["data"].getStr
  except CatchableError:
    return ""
  ""

proc witnessCapturedSubmissionReachesAdmission(t: TestSuite) =
  ## The captured request is submitted and must not be answered with an
  ## integration refusal.
  let root = uniqueTempDir("irk-diag-submission")
  defer: removeDir(root)
  let captured = capturedRequestPath()
  t.check("the preserved regression request exists at " & captured,
          fileExists(captured))
  var state = newFixtureState(root)
  let body = submitCaptured(state)
  t.check("the captured regression request submits through the service " &
          "entry; response: " & body, body.len > 0)
  if body.len == 0:
    return
  let data = refusalData(body)
  t.check("the diagnostic operation is not reported as unimplemented; " &
          "response: " & body, not data.contains(ResolverOmission))
  t.check("the diagnostic operation is inside the closed operation " &
          "vocabulary; response: " & body, not data.contains(VocabularyRefusal))
  t.check("the diagnostic operation has an executor in this build; " &
          "response: " & body, not data.contains(ExecutorRefusal))
  let accepted = body.contains("\"job_id\"")
  var admitted = false
  for refusal in AdmissionRefusals:
    if data.contains(refusal):
      admitted = true
  t.check("the diagnostic submission reached the admission the service owns " &
          "(an accepted job or a refusal about the device, the authority or " &
          "the window); response: " & body, accepted or admitted)
  if accepted:
    t.check("an accepted diagnostic submission carries no refusal; " &
            "response: " & body, data.len == 0)

proc witnessPreflightAcceptsTheOperation(t: TestSuite) =
  ## The advisory preflight can describe the diagnostic operation.
  ##
  ## The preflight grants nothing: it is the document an operator reads before
  ## deciding. What it must not do is fail to describe an operation the service
  ## supervises, because then the operator's only affordable check rejects the
  ## very operation the submission accepts.
  let ownership = OwnershipReport(subjectKey: "8:144", kernelName: "sdf",
    identityConfidence: "high", registration: "18",
    collectedAt: FixtureObservedAt, complete: false)
  let report = newPreflightReport(opSasDiagnostics, true, ownership,
    identityAuthoritative = true, identityUsable = true,
    registrationMatched = true, multipathAmbiguous = false,
    metadataProbed = false)
  let document = preflightDocument(report, "8:144", FixtureObservedAt)
  t.checkEq("the preflight states the diagnostic operation",
            document["operation"].getStr, CapturedOperation)
  t.checkEq("the preflight states the policy the operation is judged against",
            document["policy_version"].getStr, policyVersionOf(opSasDiagnostics))
  t.checkEq("the diagnostic preflight grants no execution authority",
            document["execution_authority"].getStr, "not_granted")
  let v = newValidator()
  let schema = parseJson(schemaText("preflight"))
  let outcome = v.validateAgainst(document, schema)
  t.check("the diagnostic preflight document validates against the preflight " &
          "schema", outcome.ok)
  for issue in outcome.issues:
    echo "    ", issue.keywordLocation, ": ", issue.message
  # The operation is added to the vocabulary of the document, not to its
  # authority: a name the policy cannot judge is still refused.
  var unknown = document
  unknown["operation"] = newJString("sas_diagnostics_v2")
  t.check("a name outside the closed vocabulary is still rejected",
          not v.validateAgainst(unknown, schema).ok)

proc witnessFrozenIdentity(t: TestSuite) =
  ## The operation keeps its own identity from the resolver to the manifest.
  ##
  ## Every value asserted here is produced by the function the submission path
  ## calls, so the witness cannot agree with a private copy of the rule.
  let resolved = resolveOperation(CapturedOperation)
  t.check("the diagnostic operation resolves; reason: " & resolved.reason,
          resolved.ok)
  if not resolved.ok:
    return
  t.checkEq("the resolved name is the operation that was submitted",
            resolved.selection.name, CapturedOperation)
  t.checkEq("the operation is judged against its established policy version",
            resolved.selection.policyVersion, policyVersionOf(opSasDiagnostics))
  t.checkEq("the diagnostic policy version is the ownership policy",
            resolved.selection.policyVersion, PolicyVersion)
  t.check("the diagnostic operation is not a media qualification",
          not resolved.selection.mediaQualification)
  let executor = selectExecutor(resolved.selection.name)
  t.check("the recorded operation selects the diagnostic executor; " &
          "reason: " & executor.reason, executor.ok)
  if executor.ok:
    t.checkEq("the selected executor is the diagnostic one",
              executor.operation, opSasDiagnostics)
    t.check("the diagnostic executor is not a media qualification",
            not executor.mediaQualification)

  let root = uniqueTempDir("irk-diag-identity")
  defer: removeDir(root)
  let state = newFixtureState(root)
  let device = fixtureInventory().devices[0]
  let scope = MaintenanceScope(operator: "operator", reason: "diagnostic",
    startsAt: "2026-12-14T00:00:00Z", expiresAt: "2026-12-14T00:10:00Z",
    exclusionMechanism: "kernel-exclusive-claim")
  let record = baseRecord(state, "job-20261214T010000Z-0001", "uid:0 pid:1",
    device, resolved.selection, "maintenance-scope.json", scope,
    "836885a41af43ff7705c18218898b14ffb9e83638312ebeabe8cc50a59ccd1a7",
    "sas-used-v1", true)
  t.checkEq("the job record carries the diagnostic operation",
            record.operation, CapturedOperation)
  t.checkEq("the job record carries the diagnostic policy version",
            record.policyVersion, policyVersionOf(opSasDiagnostics))
  t.check("the job record carries the explicit wake decision", record.allowWake)
  let manifest = buildManifest(record)
  t.checkEq("the frozen manifest carries the diagnostic operation",
            manifest["operation"].getStr, CapturedOperation)
  t.checkEq("the frozen manifest carries the diagnostic policy version",
            manifest["policy_version"].getStr, policyVersionOf(opSasDiagnostics))
  t.checkEq("the frozen manifest carries the canonical subject",
            manifest["subject"].getStr, "8:144")
  t.checkEq("the frozen manifest carries the registration",
            manifest["registration"].getStr, "18")
  t.checkEq("the frozen manifest carries the explicit authorisation",
            manifest["authorized"].getStr, "true")



proc runSuite*(): int =
  let t = newTestSuite("service-diagnostic-submission")
  witnessCapturedSubmissionReachesAdmission(t)
  witnessPreflightAcceptsTheOperation(t)
  witnessFrozenIdentity(t)
  t.finish()
