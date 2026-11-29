## The advisory preflight.
##
## The preflight is **Boundary A** of the safety model: it collects the
## ownership evidence, evaluates the proposed operation against the policy
## and produces a report for the operator.
##
## The preflight is **not** an execution capability:
##
##   * it does not reserve the disk;
##   * it does not acquire a device handle;
##   * a report of an earlier invocation cannot authorise a later
##     operation, because the evidence it carries was collected at an
##     earlier moment and the ownership of a device can change;
##   * the document says so explicitly, in its `execution_authority`
##     field.
##
## The live guard is **Boundary B** and lives in `guard.nim`.

import std/[json, strutils]

from ironkeeper/storage/ownership/types import Decision, decisionName,
  OwnershipEvidence, categoryName, statusName
from ironkeeper/storage/ownership/reconcile import OwnershipReport, coverageName,
  SourceCoverage, covPartial, covUnavailable
from ironkeeper/storage/safety/policy import OperationType, OperationIntent,
  operationName, PolicyVersion, PolicyDecisionFor, isIntrusive

type
  PreflightReport* = object
    ## The outcome of one advisory preflight.
    decision*: Decision
      ## The eligibility decision.
    reasons*: seq[string]
      ## The reasons of the decision.
    blockers*: seq[string]
      ## The positive blockers that were established.
    coverage*: seq[SourceCoverage]
      ## The coverage of every ownership source.
    policyVersion*: string
      ## The policy the decision was judged against.
    operation*: OperationType
      ## The evaluated operation.
    intentPresent*: bool
      ## True when an explicit operator intent was supplied.
    executionAuthority*: bool
      ## Always false. A preflight never grants execution authority.
    evidence*: seq[OwnershipEvidence]
      ## The evidence the decision rests on.

proc newPreflightReport*(operation: OperationType, intentPresent: bool,
                          ownership: OwnershipReport,
                          identityAuthoritative: bool, identityUsable: bool,
                          registrationMatched: bool, multipathAmbiguous: bool,
                          metadataProbed: bool): PreflightReport =
  ## Evaluate one proposed operation and produce the advisory report.
  ##
  ## The decision is derived from the ownership evidence and the policy.
  ## It is never derived from the health of the device.
  result.operation = operation
  result.intentPresent = intentPresent
  result.policyVersion = PolicyVersion
  result.executionAuthority = false
  result.blockers = ownership.blockers
  result.coverage = ownership.coverage
  result.evidence = ownership.evidence

  var unresolved = 0
  for c in ownership.coverage:
    if c.status == covPartial or c.status == covUnavailable:
      inc unresolved

  let judged = PolicyDecisionFor(operation, identityAuthoritative,
                                  identityUsable, intentPresent,
                                  ownership.blockers, ownership.complete,
                                  unresolved, multipathAmbiguous,
                                  registrationMatched)
  result.decision = judged.decision
  result.reasons = judged.reasons
  if metadataProbed and result.decision == dIndeterminate:
    # A probe that was actually performed removes the "not probed"
    # reason, but it never turns a denial into an eligibility.
    var kept: seq[string] = @[]
    for r in result.reasons:
      if not r.contains("has not been probed"):
        kept.add r
    result.reasons = kept
    if kept.len == 0 and ownership.blockers.len == 0 and ownership.complete:
      result.decision = dEligible

proc ownershipDocument*(ownership: OwnershipReport,
                        collectedAt: string): JsonNode =
  ## Render the ownership document.
  result = newJObject()
  result["schema_version"] = newJInt(1)
  result["generated_at"] = newJString(collectedAt)
  result["subject"] = newJString(ownership.subjectKey)
  result["kernel_name"] = newJString(ownership.kernelName)
  result["identity_confidence"] = newJString(ownership.identityConfidence)
  result["complete"] = newJBool(ownership.complete)
  var evidenceArray = newJArray()
  for e in ownership.evidence:
    var entry = newJObject()
    entry["evidence_id"] = newJString(e.evidenceId)
    entry["subject"] = newJString(e.subject)
    entry["registration"] = newJString(e.registration)
    entry["source"] = newJString(e.source)
    entry["scope"] = newJString(e.scope)
    entry["collected_at"] = newJString(e.collectedAt)
    entry["category"] = newJString(categoryName(e.category))
    entry["status"] = newJString(statusName(e.status))
    entry["claim"] = newJString(e.claim)
    if e.reason.len > 0:
      entry["reason"] = newJString(e.reason)
    if e.relationships.len > 0:
      var rel = newJArray()
      for r in e.relationships:
        rel.add newJString(r)
      entry["relationships"] = rel
    evidenceArray.add entry
  result["evidence"] = evidenceArray
  var coverageArray = newJArray()
  for c in ownership.coverage:
    var entry = newJObject()
    entry["name"] = newJString(c.name)
    entry["status"] = newJString(coverageName(c.status))
    if c.reason.len > 0:
      entry["reason"] = newJString(c.reason)
    coverageArray.add entry
  result["coverage"] = coverageArray
  var blockerArray = newJArray()
  for b in ownership.blockers:
    blockerArray.add newJString(b)
  result["blockers"] = blockerArray
  if ownership.findings.len > 0:
    var findingArray = newJArray()
    for f in ownership.findings:
      findingArray.add newJString(f)
    result["findings"] = findingArray

proc preflightDocument*(report: PreflightReport, target: string,
                        collectedAt: string): JsonNode =
  ## Render the preflight document.
  result = newJObject()
  result["schema_version"] = newJInt(1)
  result["generated_at"] = newJString(collectedAt)
  result["target"] = newJString(target)
  result["operation"] = newJString(operationName(report.operation))
  result["policy_version"] = newJString(report.policyVersion)
  result["decision"] = newJString(decisionName(report.decision))
  var reasonArray = newJArray()
  for r in report.reasons:
    reasonArray.add newJString(r)
  result["reasons"] = reasonArray
  var blockerArray = newJArray()
  for b in report.blockers:
    blockerArray.add newJString(b)
  result["blockers"] = blockerArray
  var coverageArray = newJArray()
  for c in report.coverage:
    var entry = newJObject()
    entry["name"] = newJString(c.name)
    entry["status"] = newJString(coverageName(c.status))
    if c.reason.len > 0:
      entry["reason"] = newJString(c.reason)
    coverageArray.add entry
  result["coverage"] = coverageArray
  # The explicit statement that no execution authority was granted.
  result["execution_authority"] = newJString("not_granted")
  result["authority_note"] = newJString(
    "this report is advisory: it does not reserve the device and it cannot " &
    "authorise a later operation")
  result["intent_present"] = newJBool(report.intentPresent)
