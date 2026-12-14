##!-- The terminal receipt of one diagnostic operation.
##
## One receipt has one builder. The worker publishes the receipt of a
## diagnostic job, and the witnesses that decide whether that receipt is
## truthful call this same builder: a test that assembles an
## "equivalent" document by hand proves only that the test agrees with
## itself.
##
## The receipt has two parts, and confusing them is the defect this module
## exists to prevent. The *report* is what the operation established about
## the medium: the observations, the measurements, the command evidence and
## the completeness of that evidence. The *execution* block is what happened
## to the execution: whether it exhausted the roster it planned, whether it
## was interrupted, cancelled or refused before it started.
##
## Evidence completeness never decides execution completion. An operation
## that asked every question it planned completed, even when a page answered
## nothing usable and the diagnostic completeness is `partial`. An operation
## that was stopped by a withdrawn authority or an expiring maintenance
## window did not exhaust its roster, so it did not complete - and it keeps
## the exact reason it stopped instead of a paraphrase of it.
##
## The state stated here is read by the incumbent classifier in
## `service/disposition`: this module states what happened to the execution,
## the classifier decides the terminal disposition. There is no second
## classifier here.

import std/json
import std/strutils

import ironkeeper/storage/diagreport
from ironkeeper/storage/ownership/providers import ProviderResult,
  providerName, outcomeName

import ironkeeper/service/diagnostic_guard
import ironkeeper/service/diagnostic_executor

type
  DiagnosticReceiptIdentity* = object
    ## The identity the receipt can state about the operation.
    ##
    ## The fields are the facts an operation establishes in order: the
    ## operation and the job identity exist before anything is read, the
    ## subject and the registration are established when the manifest is read
    ## and the device is resolved, and the campaign is the manifest's own. A
    ## field that has not been established stays empty and is **omitted**
    ## from the receipt: an invented subject is worse than an absent one,
    ## because it reads as an observation.
    operation*: string
    jobId*: string
    subject*: string
    registration*: string
    campaign*: string

func executionStateOf*(execution: DiagnosticExecution): string =
  ## What happened to the execution, in the vocabulary the incumbent
  ## classifier recognises.
  ##
  ## The mapping is exhaustive over the ways an execution can end, and it is
  ## the only place that maps a guard stop to a receipt state:
  ##
  ## * `refused` - the admission authority, the plan or the capability
  ##   refused the operation before a question could be asked. No command was
  ##   issued and this is not an observation of the medium.
  ## * `cancelled` - a cancellation was observed before the next question.
  ## * `completed` - the roster was exhausted. This is a fact about the
  ##   execution and not about the evidence: a completed execution may carry
  ##   partial diagnostic evidence.
  ## * `failed` - the roster was not exhausted and no further question was
  ##   permitted: the authority was withdrawn, the window ran out, or nothing
  ##   was asked at all. The exact reason travels in `stop_reason` beside it.
  if execution.admissionRefused:
    return "refused"
  if execution.refused.len > 0 and execution.questionsAsked == 0:
    return "refused"
  if execution.stop == gsCancelled:
    return "cancelled"
  if execution.stop == gsComplete:
    return "completed"
  "failed"

func admissionDocument(reasons: openArray[string],
                       providerRows: openArray[ProviderResult]): JsonNode =
  ## The admission evidence of the boundary the guard evaluated.
  ##
  ## A refusal is never published as a joined sentence: the authority's own
  ## reasons stay separate statements, and the provider table the guard
  ## observed is preserved row by row beside them.
  result = newJObject()
  var stated = newJArray()
  for reason in reasons:
    stated.add newJString(reason)
  result["reasons"] = stated
  var providers = newJArray()
  for row in providerRows:
    var item = newJObject()
    item["provider"] = newJString(providerName(row.provider))
    item["outcome"] = newJString(outcomeName(row.outcome))
    item["reason"] = newJString(row.reason)
    item["source"] = newJString(row.source)
    providers.add item
  result["provider_rows"] = providers
  result["preserved"] = newJBool(providerRows.len > 0)

proc identityOf(identity: DiagnosticReceiptIdentity, receipt: var JsonNode) =
  ## The identity the receipt established, and only that.
  receipt["operation"] = newJString(identity.operation)
  if identity.jobId.len > 0:
    receipt["job_id"] = newJString(identity.jobId)
  if identity.subject.len > 0:
    # The report's own `subject` is the decoded identity document; the
    # receipt's line-level identity is a separate statement and must not
    # overwrite it with a string.
    receipt["subject_identity"] = newJString(identity.subject)
  if identity.registration.len > 0:
    receipt["registration"] = newJString(identity.registration)
  if identity.campaign.len > 0:
    receipt["campaign_id"] = newJString(identity.campaign)

proc diagnosticReceipt*(execution: DiagnosticExecution,
                        identity: DiagnosticReceiptIdentity): JsonNode =
  ## The terminal receipt of an operation.
  ##
  ## The report is the operation's own document; the execution block and the
  ## admission evidence are added beside it. Nothing the operation
  ## established is discarded on a refusal or an interruption: the report of
  ## a stopped operation is the evidence of the questions that were answered.
  ##
  ## ## A refusal that established no report publishes no report
  ##
  ## An operation refused before a single question was asked established
  ## **nothing** about the medium. Serialising its zero-value report would
  ## publish a `schema_version` of `0` and an `assessment` whose every
  ## quantity is `0`, which reads as a completed diagnostic with no findings -
  ## the exact inversion of what happened. That receipt is therefore built the
  ## same way the refusal receipt is: a versioned document that names the
  ## requested identity, the planned roster it never issued, the guard decision
  ## it actually took, and the admission evidence - and no observations, no
  ## assessment and no completeness, because there were none.
  ##
  ## The distinction the two documents draw is the distinction the contract
  ## requires: planned commands are stated, issued commands are `0`, answered
  ## commands are absent rather than zero, and the guard decision is the one
  ## observed rather than an enum default.
  if execution.questionsAsked == 0 and execution.stop != gsComplete:
    result = newJObject()
    result["schema_version"] = newJInt(1)
    identityOf(identity, result)
    if execution.refused.len > 0:
      result["error"] = newJString(execution.refused)
    var refused = newJObject()
    refused["schema_version"] = newJInt(1)
    refused["state"] = newJString(executionStateOf(execution))
    refused["admission_refused"] = newJBool(execution.admissionRefused)
    # The `stop` field states the per-command guard's decision, and only when the
    # guard actually took one. A refusal that never entered the guard leaves the
    # enum at its default `gsAuthorised`, which reads as "the question may be
    # asked" - the exact success the admission authority did not grant. Stating
    # it would publish a guard decision the guard never made, so it is omitted.
    # A guard that genuinely stopped before the first question (a cancelled or
    # window-exhausted execution) still states its real decision here.
    if execution.stop != gsAuthorised:
      refused["stop"] = newJString($execution.stop)
    refused["roster_exhausted"] = newJBool(false)
    refused["questions_asked"] = newJInt(0)
    refused["planned_questions"] = newJInt(execution.plan.len)
    if execution.stopReason.len > 0:
      refused["stop_reason"] = newJString(execution.stopReason)
    if execution.refused.len > 0:
      refused["reason"] = newJString(execution.refused)
    result["execution"] = refused
    var intended = newJArray()
    for name in execution.plan:
      intended.add newJString(name)
    result["plan"] = intended
    result["admission"] = admissionDocument(execution.reasons,
                                            execution.providerRows)
    return

  result = toJson(execution.report)
  identityOf(identity, result)

  var stated = newJObject()
  stated["schema_version"] = newJInt(1)
  stated["state"] = newJString(executionStateOf(execution))
  stated["admission_refused"] = newJBool(execution.admissionRefused)
  stated["stop"] = newJString($execution.stop)
  stated["roster_exhausted"] = newJBool(execution.stop == gsComplete)
  stated["questions_asked"] = newJInt(execution.questionsAsked)
  stated["planned_questions"] = newJInt(execution.plan.len)
  stated["completeness"] = newJString(execution.report.assessment.completeness)
  if execution.stopReason.len > 0:
    stated["stop_reason"] = newJString(execution.stopReason)
  if execution.refused.len > 0:
    stated["reason"] = newJString(execution.refused)
  result["execution"] = stated

  var planned = newJArray()
  for name in execution.plan:
    planned.add newJString(name)
  result["plan"] = planned
  if execution.refused.len > 0:
    result["error"] = newJString(execution.refused)
  result["admission"] = admissionDocument(execution.reasons,
                                          execution.providerRows)

  # The report states the six dimensions with the execution disposition left
  # `null`, because the composition cannot know it. The receipt knows it, so it
  # states the block again with the value in place: the two documents agree on
  # every dimension and differ only by the one fact the report could not have.
  result["evidence_semantics"] =
    evidenceSemantics(execution.report, executionStateOf(execution))

proc diagnosticRefusalReceipt*(identity: DiagnosticReceiptIdentity,
                               reason: string,
                               reasons: seq[string] = @[],
                               providerRows: seq[ProviderResult] = @[]): JsonNode =
  ## The receipt of an operation that never reached the executor.
  ##
  ## A manifest that cannot be read, an absent or false operator
  ## authorisation, a subject the inventory no longer resolves: each of them
  ## ends the operation before the admission authority is consulted, and each
  ## of them must still leave a durable statement of what was refused, for
  ## which job, and about which subject - where the subject was established
  ## at all. The execution block states the refusal, so the incumbent
  ## classifier decides the disposition by the same rule it applies to an
  ## admission refusal.
  result = newJObject()
  result["schema_version"] = newJInt(1)
  identityOf(identity, result)
  result["error"] = newJString(reason)

  var stated = newJObject()
  stated["schema_version"] = newJInt(1)
  stated["state"] = newJString("refused")
  stated["admission_refused"] = newJBool(true)
  # This operation never reached the executor, so no per-command guard was even
  # constructed and there is no guard decision to state. Emitting the enum's
  # default `gsAuthorised` here would claim the guard authorised a command it
  # was never asked about - the exact success that did not happen - so no `stop`
  # is stated at all: the absent decision is absent, not a sentinel.
  stated["roster_exhausted"] = newJBool(false)
  stated["questions_asked"] = newJInt(0)
  # No roster is stated: this execution never reached the plan, and a roster
  # it did not consider is not a fact about it.
  if reasons.len > 0:
    stated["reason"] = newJString(reasons.join("; "))
  result["execution"] = stated
  result["admission"] = admissionDocument(reasons, providerRows)
