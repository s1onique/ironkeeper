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

func classifyReceipt*(document: JsonNode): ReceiptClassification =
  ## The service state the outcome document denotes, and why.
  ##
  ## The order of the rules is the order of precedence, and every rule reads
  ## the document. Nothing is inferred from an exit status, and nothing is
  ## inferred from the prose of a mutable job record.
  result.mediaVerdict = mediaVerdictOf(document)
  let admission = admissionDecisionOf(document)

  # An admission refusal is a decided denial, judged before a verdict: a
  # refusal carries no coverage, and its verdict is a property of the
  # decision rather than of the medium.
  if admission in RefusalDecisions or result.mediaVerdict == VerdictRefused:
    result.state = jsRefused
    result.reason = "the admission of the operation was refused (" &
      (if admission.len > 0: admission else: VerdictRefused) &
      "); no sector was read and this is not a media assessment"
    return

  case result.mediaVerdict
  of VerdictCancelled:
    result.state = jsCancelled
    result.reason = "the reader observed the cancellation and the receipt " &
      "states the verdict CANCELLED"
  of VerdictAttested, VerdictConditional, VerdictRejected, VerdictIncomplete:
    result.state = jsCompleted
    result.reason = "the execution completed with the media verdict " &
      result.mediaVerdict &
      (if result.mediaVerdict == VerdictIncomplete:
         " (the media assessment is incomplete; the execution is not)"
       elif result.mediaVerdict == VerdictRejected:
         " (the medium was rejected; a rejection is not approval of storage " &
         "admission)"
       else: "")
  else:
    # ---- no verdict is not a completion -------------------------------------
    #
    # A document that states no verdict reached no terminal conclusion that
    # can be published as a completion. Its state is the failure, and any
    # disposition the document itself states is conserved in the reason
    # rather than believed.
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
