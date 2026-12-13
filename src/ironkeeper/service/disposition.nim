## The one deterministic mapping from an operation outcome to a service state.
##
## The service state answers **what happened to the execution**. The receipt's
## verdict answers **what was concluded about the medium**. The two are
## different facts, and this module is the only place that relates them:
##
##   * a scan that read the surface and concluded `INCOMPLETE` because a
##     mandatory observation was unavailable is a **completed** execution with
##     an incomplete media assessment - it is not a failed execution;
##   * a completed scan that concluded `REJECTED` is a **completed** execution
##     whose verdict is a rejection - the rejection is never approval;
##   * a read the reader actually cancelled is a **cancelled** execution;
##   * a cancellation *request* is not an observation and proves nothing;
##   * an admission refusal is a **refused** execution;
##   * a native read failure is a **failed** execution.
##
## The mapping reads the **immutable receipt document**, never the CLI exit
## code and never a substring of a mutable record's `state_reason`: the exit
## code of an attestation is non-zero for a completed scan whose verdict is
## `INCOMPLETE`, and a record's reason string is prose that a later writer may
## replace.

import std/[json, strutils]

from ironkeeper/service/jobs import JobState, jsCompleted, jsCancelled,
  jsRefused, jsFailed, parseState, stateName

const
  VerdictAttested* = "SURFACE_ATTESTED"
  VerdictConditional* = "CONDITIONAL"
  VerdictRejected* = "REJECTED"
  VerdictIncomplete* = "INCOMPLETE"
  VerdictCancelled* = "CANCELLED"
  VerdictRefused* = "REFUSED"
    ## The verdicts the attestation composition publishes.

  CompletedVerdicts* = [VerdictAttested, VerdictConditional, VerdictRejected,
                        VerdictIncomplete]
    ## Every verdict a **completed** execution can carry. The surface was
    ## read to its terminal point and the receipt states what was concluded;
    ## nothing here is an execution failure and nothing here is approval.

  RefusalDecisions* = ["denied", "refused", "refusal", "not_admitted"]
    ## The admission decisions that are a decided refusal rather than a
    ## failure to execute.

  ReadFailureReasonCodes* = ["surface_read_error", "surface_incomplete",
                             "coverage_incomplete"]
    ## The reason codes the reader's outcome publishes when the surface read
    ## did not reach its terminal point. Each one denotes a **failed**
    ## execution, whatever the media verdict beside it says.

  DiagnosticOperationName* = "sas_diagnostics"
    ## The operation name a diagnostic receipt carries. The receipt of a
    ## diagnostic operation is a **document shape** the incumbent classifier
    ## recognises, not a second classification: it states its execution in an
    ## `execution` block instead of a surface verdict and a coverage.

  InterruptionReasonCodes* = ["interrupted"]
    ## The reason codes the reader's outcome publishes when the read was
    ## interrupted by a signal. An interruption is not a completion.

type
  ReceiptClassification* = object
    ## The service state an outcome document denotes, and why.
    state*: JobState
    mediaVerdict*: string
      ## The verdict the receipt carries, verbatim. Empty when the document
      ## states none, which is never read as a verdict of its own.
    reason*: string

func textField(node: JsonNode, key: string): string =
  if node.kind == JObject and node.hasKey(key) and
     node[key].kind == JString:
    return node[key].getStr
  ""

func mediaVerdictOf*(document: JsonNode): string =
  ## The media verdict the document carries, verbatim, or the empty string.
  ##
  ## A document without a verdict has no verdict. Absence is not a verdict,
  ## and it is certainly not `SURFACE_ATTESTED`.
  textField(document, "verdict")

func admissionDecisionOf*(document: JsonNode): string =
  ## The admission decision the document carries, verbatim, or the empty
  ## string. The composition publishes it under `authority`; a document that
  ## a refusal path assembled may carry it at the top level.
  let top = textField(document, "admission_decision")
  if top.len > 0:
    return top
  if document.kind == JObject and document.hasKey("authority"):
    return textField(document["authority"], "admission_decision")
  ""

func optionalBoolField(node: JsonNode, key: string):
                        tuple[present: bool, value: bool] =
  ## A boolean field, and whether the document states it at all.
  ##
  ## The two are distinct: an absent flag is not `false`, and a reader that
  ## collapses them reports an unstated durability as a stated failure.
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JBool:
    return (true, node[key].getBool)
  (false, false)

func reasonCodes(document: JsonNode): seq[string] =
  ## The reason **codes** the reader's outcome carries.
  ##
  ## Only the stable code is read; the detail beside it is prose and is not
  ## interpreted. A document without reasons has no codes.
  result = @[]
  if document.kind == JObject and document.hasKey("reasons") and
     document["reasons"].kind == JArray:
    for entry in document["reasons"]:
      let code = textField(entry, "code")
      if code.len > 0:
        result.add code

func carriesFailureEvidence(document: JsonNode): bool =
  ## Whether the outcome carries structured evidence that the read itself did
  ## not complete.
  ##
  ## The reader publishes a `failure` object only when a read failure
  ## occurred, so its presence is a failure the reader observed. A reason code
  ## that names a read failure is the same evidence in a second place. Either
  ## one is enough to refuse a completion.
  if document.kind == JObject and document.hasKey("failure") and
     document["failure"].kind == JObject:
    return true
  for code in reasonCodes(document):
    if code in ReadFailureReasonCodes:
      return true
  false

func carriesInterruptionEvidence(document: JsonNode): bool =
  ## Whether the outcome states that the read was interrupted.
  for code in reasonCodes(document):
    if code in InterruptionReasonCodes:
      return true
  false

func surfaceReadToTerminalPoint(document: JsonNode): bool =
  ## Whether the outcome establishes that the surface was read to its
  ## terminal point.
  ##
  ## The verdict is **not** the evidence: the same verdict is published by a
  ## full scan and by an abandoned one, so a recognised verdict cannot stand
  ## in for the coverage the reader measured. A completion therefore requires
  ## a coverage that states itself complete and no failure evidence at all;
  ## the absence of a coverage is not evidence of completion.
  if carriesFailureEvidence(document) or
     carriesInterruptionEvidence(document):
    return false
  if document.kind == JObject and document.hasKey("coverage") and
     document["coverage"].kind == JObject:
    let complete = optionalBoolField(document["coverage"], "complete")
    return complete.present and complete.value
  false

func checkpointPublicationFailure(document: JsonNode): string

func diagnosticExecutionOf(document: JsonNode):
    tuple[present: bool, state: string, stop: string, reason: string,
          admissionRefused: bool, completeness: string] =
  ## The `execution` block of a diagnostic receipt.
  ##
  ## The block states what happened to the operation, separately from what
  ## the diagnostic document established about the medium. `present` is false
  ## when the document carries no such block, and an absent block is never
  ## read as any state at all.
  result.present = false
  if document.kind != JObject:
    return
  if textField(document, "operation") != DiagnosticOperationName:
    return
  if not document.hasKey("execution") or document["execution"].kind != JObject:
    return
  let executionBlock = document["execution"]
  result.present = true
  result.state = textField(executionBlock, "state")
  result.stop = textField(executionBlock, "stop")
  result.reason = textField(executionBlock, "stop_reason")
  let refused = optionalBoolField(executionBlock, "admission_refused")
  result.admissionRefused = refused.present and refused.value
  if document.hasKey("assessment") and document["assessment"].kind == JObject:
    result.completeness = textField(document["assessment"], "completeness")

func classifyDiagnosticReceipt(document: JsonNode,
                              outcome: var ReceiptClassification): bool =
  ## Whether the document is a diagnostic receipt, and the state it denotes.
  ##
  ## The rules are the same rules the surface receipts obey, applied to the
  ## shape a diagnostic operation publishes: a decided refusal is a refusal,
  ## an observed cancellation is a cancellation, a failed execution is a
  ## failure, and an execution that ran - with complete **or** partial
  ## diagnostic evidence - is a completion whose diagnostic completeness is
  ## carried in the reason.
  let execution = diagnosticExecutionOf(document)
  if not execution.present:
    return false
  result = true
  # ---- dismissed durability ------------------------------------------------
  #
  # A receipt that records that its own publication was not acknowledged is
  # not a durable completion, whatever else it states.
  let durabilityFailure = checkpointPublicationFailure(document)
  if durabilityFailure.len > 0:
    outcome.state = jsFailed
    outcome.reason = "the diagnostic receipt was not acknowledged durable (" &
      durabilityFailure & "), so it is not a durable completion"
    return
  if execution.admissionRefused or execution.state == "refused":
    outcome.state = jsRefused
    outcome.reason = "the admission authority refused the diagnostic " &
      "operation" &
      (if execution.reason.len > 0: ": " & execution.reason else: "") &
      "; no command was issued and this is not an observation of the medium"
    return
  if execution.state == "cancelled":
    outcome.state = jsCancelled
    outcome.reason = "the diagnostic operation observed the cancellation" &
      (if execution.reason.len > 0: ": " & execution.reason else: "") &
      "; the questions that were answered are preserved as evidence, and " &
      "the operation is not a failed execution"
    return
  if execution.state == "failed":
    outcome.state = jsFailed
    outcome.reason = "the diagnostic execution did not reach its terminal " &
      "point" &
      (if execution.reason.len > 0: ": " & execution.reason else: "")
    return
  if execution.state in ["completed", "partial"]:
    outcome.state = jsCompleted
    outcome.reason = "the diagnostic execution reached its terminal point " &
      "with the diagnostic completeness " &
      (if execution.completeness.len > 0: execution.completeness
       else: "unstated") &
      "; a diagnostic operation establishes no surface coverage and no media " &
      "acceptance"
    return
  # A diagnostic receipt whose execution block states no recognised state has
  # not said what happened, and that is not a completion.
  outcome.state = jsFailed
  outcome.reason = "the diagnostic receipt states no recognised execution " &
    "state" &
    (if execution.state.len > 0: " (it states \"" & execution.state & "\")"
     else: "") & ", so it is not a completion"

func checkpointPublicationFailure(document: JsonNode): string =
  ## The reason an acknowledged-durability publication failed, or the empty
  ## string.
  ##
  ## The worker publishes `checkpoint_publication` beside the outcome. A
  ## receipt that explicitly records that its terminal checkpoint was **not**
  ## acknowledged durable is not a durable completion, whatever media verdict
  ## it carries. An absent block states nothing and is never read as a
  ## failure: only an explicit `acknowledged: false` withholds a completion,
  ## so a receipt published before the block existed is not retroactively
  ## failed.
  if document.kind != JObject or
     not document.hasKey("checkpoint_publication"):
    return ""
  let publication = document["checkpoint_publication"]
  if publication.kind != JObject:
    return ""
  let acknowledged = optionalBoolField(publication, "acknowledged")
  if acknowledged.present and not acknowledged.value:
    let detail = textField(publication, "reason")
    return (if detail.len > 0: detail
            else: "the terminal checkpoint was not acknowledged durable")
  ""

func classifyReceipt*(document: JsonNode): ReceiptClassification =
  ## The service state the outcome document denotes, and why.
  ##
  ## The order of the rules is the order of precedence, and every rule reads
  ## the document. Nothing is inferred from an exit status, and nothing is
  ## inferred from the prose of a mutable job record.
  result.mediaVerdict = mediaVerdictOf(document)
  let admission = admissionDecisionOf(document)

  # ---- a diagnostic receipt -------------------------------------------------
  #
  # A diagnostic operation publishes a report with an `execution` block
  # rather than a surface verdict and a coverage. The incumbent classifier
  # recognises that shape here - there is no second classifier beside it -
  # and applies the same precedence: a decided refusal, then an observed
  # cancellation, then the execution's own recorded state. A diagnostic
  # receipt carries no media verdict, so the surface rules below never see it.
  if classifyDiagnosticReceipt(document, result):
    return

  # An admission refusal is a decided denial, judged before a verdict: a
  # refusal carries no coverage, and its verdict is a property of the
  # decision rather than of the medium.
  if admission in RefusalDecisions or result.mediaVerdict == VerdictRefused:
    result.state = jsRefused
    result.reason = "the admission of the operation was refused (" &
      (if admission.len > 0: admission else: VerdictRefused) &
      "); no sector was read and this is not a media assessment"
    return

  # A cancellation the reader **observed** is a cancelled execution. It is
  # judged before the completed verdicts because a cancelled read did not
  # reach a terminal assessment, and the retained coverage is not a verdict.
  if result.mediaVerdict == VerdictCancelled:
    result.state = jsCancelled
    result.reason = "the reader observed the cancellation and the receipt " &
      "states the verdict CANCELLED"
    return

  # A recognised media verdict states what was concluded about the medium. It
  # does **not** state what happened to the execution, so the execution is
  # decided from the structured evidence beside it: the coverage contract, the
  # failure the reader recorded and the durability it acknowledged.
  if result.mediaVerdict in CompletedVerdicts:
    # ---- acknowledged durability -------------------------------------------
    #
    # An explicit failed terminal-checkpoint publication withholds a durable
    # completion across a restart. The media verdict may well be a completed
    # one, but a receipt that says its own coverage was never made durable is
    # not evidence of a durable completion, and a restart may not promote it.
    let durabilityFailure = checkpointPublicationFailure(document)
    if durabilityFailure.len > 0:
      result.state = jsFailed
      result.reason = "the execution reached the media verdict " &
        result.mediaVerdict & " but its terminal checkpoint was not " &
        "acknowledged durable (" & durabilityFailure & "), so it is not a " &
        "durable completion and is not reported as one"
      return
    # ---- the execution outcome ---------------------------------------------
    #
    # The verdict is not the execution. A full scan that concluded
    # `INCOMPLETE` because a mandatory observation was missing, or `REJECTED`
    # because the device reported adverse health, is a **completed**
    # execution. A native read error or a premature end of the read is a
    # **failed** execution that happens to carry the same shape of verdict.
    # The difference is the coverage the reader measured and the failure it
    # recorded, never the verdict alone.
    if not surfaceReadToTerminalPoint(document):
      result.state = jsFailed
      if carriesInterruptionEvidence(document):
        result.reason = "the read was interrupted, so the execution did not " &
          "reach its terminal point; the media verdict " &
          result.mediaVerdict & " is preserved but is not a completion"
      elif carriesFailureEvidence(document):
        result.reason = "the read did not reach the terminal point it " &
          "reports, so the execution failed; the media verdict " &
          result.mediaVerdict & " is preserved and is not a completion"
      else:
        result.reason = "the outcome does not establish that the surface was " &
          "read to its terminal point, so the execution is not a completion " &
          "and its media verdict " & result.mediaVerdict & " is preserved"
      return
    result.state = jsCompleted
    result.reason = "the execution completed with the media verdict " &
      result.mediaVerdict &
      (if result.mediaVerdict == VerdictIncomplete:
         " (the media assessment is incomplete; the execution is not)"
       elif result.mediaVerdict == VerdictRejected:
         " (the medium was rejected; a rejection is not approval of storage " &
         "admission)"
       else: "")
    return

  # ---- no recognised verdict is not a completion ---------------------------
  #
  # A document that states no recognised verdict reached no terminal
  # conclusion that can be published as a completion. Its state is the
  # failure, and any disposition the document itself states is conserved in
  # the reason rather than believed.
  let stated = textField(document, "service_disposition")
  result.state = jsFailed
  if result.mediaVerdict.len > 0:
    result.reason = "the outcome states the unrecognised verdict " &
      result.mediaVerdict & ", so it is not a completion"
  elif stated.len > 0:
    result.reason = "the outcome states no media verdict (its recorded " &
      "disposition was " & stated & "), so it is not a completion"
  else:
    result.reason = "the outcome states no media verdict, so it is not a " &
      "completion"

func exitStatusFor*(state: JobState): int =
  ## The exit status the worker reports for a published state.
  ##
  ## The status follows the state; the state never follows the status. A
  ## completed or cancelled execution published its receipt, so the worker
  ## exits zero; a refusal and a failure do not claim success.
  case state
  of jsCompleted, jsCancelled: 0
  of jsRefused: 3
  else: 1
