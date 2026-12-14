## The bounded, length-aware acquisition of one variable-length log page.
##
## ## Why acquisition is its own stage
##
## A LOG SENSE response declares, in its four-byte header, how many payload
## bytes the whole page carries. The allocation length of the command is a
## **budget**, not a promise: a device with a larger page answers with the
## prefix the allocation allowed and says in the header how much it left out.
## The device did nothing wrong, the transport did nothing wrong, and the
## response is not malformed - the acquisition asked for less than the page
## holds.
##
## This module owns the one bounded correction of that condition: it reads the
## validated header of the response it already has, computes the complete
## response length, compares it with the finite bounds below, and - when the
## length is representable and affordable - issues **one** further command
## with the discovered allocation. It never guesses a length, never narrows an
## unrepresentable one into the sixteen-bit CDB field and never retries a page
## whose length keeps changing.
##
## ## What it preserves
##
## Every command it issued keeps its own validated CDB, its own timestamp, its
## own outcome and its own raw response: an expansion is a second piece of
## evidence, not a replacement for the first. The caller receives both.
##
## ## What it never does
##
## It asks no question that is not already in the closed diagnostic
## vocabulary, builds no CDB of its own (the incumbent builder does), and
## reaches the device only through the transport it was given - which, in
## production, is the guarded transport that re-authorises every single
## command. A cancelled operation, a withdrawn authority or an exhausted
## window therefore stops the expansion exactly as it stops every other
## command.

from ironkeeper/storage/scsicdb import DiagnosticCommand, dckLogSense,
  buildDiagnostic, commandText, MaxLogSenseAllocationLength
from ironkeeper/storage/scsilog import LogHeaderLength, parseLogPage, LogPage
from ironkeeper/storage/scsicapability import DiagnosticTransport, probeCommand,
  CapabilityRecord, PageIdentity, DiagnosticOutcome, CapabilitySupport,
  doObserved, doTruncated, doRefusedByAuthority


const
  MaxAcquisitionResponseBytes* = 65536
    ## The largest complete response one acquisition may ask for.
    ##
    ## It is simultaneously the per-command transport buffer, the per-command
    ## evidence ceiling of the report and the bound of the durable receipt: a
    ## response above it could not be retained whole, and a receipt that
    ## carried a prefix while claiming completeness is exactly what this bound
    ## prevents.
  MaxAcquisitionExpansions* = 1
    ## How many length-driven expansions one logical question may take.
    ##
    ## One is enough for a page whose header declares its whole length, and
    ## one is the whole of the protection against a device that reports a
    ## different length every time it is asked: the second response is decoded
    ## as it arrived, whatever it says.

type
  AcquisitionLimit* = enum
    ## Why an acquisition stopped short of the response the page declared.
    ##
    ## This is **not** a second outcome taxonomy: the question's outcome stays
    ## the incumbent `DiagnosticOutcome`. The limit only says why an
    ## allocation-limited response was not (or could not be) expanded, so that
    ## "the page is bigger than we asked for", "the page is bigger than we may
    ## ever ask for" and "the page is bigger than we can retain" are three
    ## different statements instead of one word.
    alNone
      ## No length limit applied: the response was complete, or the transport
      ## did not complete a transfer at all.
    alHeaderUnavailable
      ## The response carried no usable page header, so no declared length
      ## could be established.
    alAllocationField
      ## The declared complete length is not representable in the sixteen-bit
      ## LOG SENSE allocation field. It is never narrowed into it.
    alPageCeiling
      ## The declared complete length exceeds the per-page acquisition
      ## ceiling.
    alEvidenceBudget
      ## The declared complete length exceeds the remaining evidence budget
      ## of the operation.
    alExpansionAlreadyIssued
      ## The one permitted expansion was already issued and the response is
      ## still incomplete. It is reported, never retried.
    alExpansionRefused
      ## The expansion command was refused at the guarded boundary: the
      ## authority was withdrawn, the operation was cancelled or the window
      ## ran out. No command reached the device.
    alExpansionFailed
      ## The expansion command was issued and did not complete a usable
      ## transfer. The first response remains the evidence that was obtained.

  AcquisitionAttempt* = object
    ## One actual transport command and everything it preserved.
    sequence*: int
      ## `1` for the planned command, `2` for the one expansion.
    allocation*: int
      ## The allocation the command asked for.
    record*: CapabilityRecord
      ## The classified record of this command.
    raw*: seq[byte]
      ## The bounded raw response of this command.

  Acquisition* = object
    ## Everything one logical question established across its commands.
    question*: string
    page*: PageIdentity
    attempts*: seq[AcquisitionAttempt]
      ## Every command issued for this question, in issue order.
    authoritative*: int
      ## The one-based sequence number of the attempt whose response is the
      ## authoritative answer of the question.
    record*: CapabilityRecord
      ## The authoritative attempt's record. It is the record the question's
      ## capability is published from, so the outer result and the nested page
      ## decoder read the same bytes.
    raw*: seq[byte]
      ## The authoritative attempt's raw response.
    declaredTotal*: int
      ## The declared complete response length (header included), or `-1`
      ## when no header established one.
    requiredAllocation*: int
      ## The allocation the header asked for, or `-1`.
    limit*: AcquisitionLimit
      ## Why the acquisition stopped short, if it did.
    limitDetail*: string
      ## The human-readable limit, or the empty string.
    expanded*: bool
      ## True when a second command was issued to complete the page.

proc limitName*(l: AcquisitionLimit): string =
  ## The stable wire name of an acquisition limit.
  case l
  of alNone: "none"
  of alHeaderUnavailable: "header_unavailable"
  of alAllocationField: "allocation_field"
  of alPageCeiling: "page_ceiling"
  of alEvidenceBudget: "evidence_budget"
  of alExpansionAlreadyIssued: "expansion_already_issued"
  of alExpansionRefused: "expansion_refused"
  of alExpansionFailed: "expansion_failed"

proc declarationOf(raw: seq[byte], page: PageIdentity):
    tuple[known: bool, total: int, detail: string] =
  ## The declared complete response length of a validated page header.
  ##
  ## The identity rules of the incumbent log-page grammar are reused, not
  ## reimplemented: a response that names a different page or subpage leaves
  ## `declaredLength` at `-1`, so it can never establish the length of the
  ## page that was asked for.
  let header: LogPage = parseLogPage(raw, page.pageCode, page.subpageCode)
  if header.declaredLength < 0:
    return (false, -1, header.problem)
  (true, LogHeaderLength + header.declaredLength, "")


proc acquire*(send: DiagnosticTransport, command: DiagnosticCommand,
              clock: proc (): string {.closure, gcsafe.},
              evidenceBudget: int,
              pageCeiling = MaxAcquisitionResponseBytes): Acquisition =
  ## Ask one planned question, and expand its allocation at most once when the
  ## validated header declares more than the response carried.
  ##
  ## The expansion is driven by the bytes the device actually returned, never
  ## by a constant: the allocation of the second command is the declared total
  ## of the first response's header. It is issued only when that total is
  ## representable in the sixteen-bit allocation field, within the per-page
  ## ceiling and within the remaining evidence budget.
  result.page = PageIdentity(pageCode: command.pageCode,
                            subpageCode: command.subpageCode)
  result.question = commandText(command)
  result.attempts = @[]
  result.authoritative = 1
  result.declaredTotal = -1
  result.requiredAllocation = -1
  result.limit = alNone

  # ---- the initial acquisition: exactly the planned command ----------------
  var probed = probeCommand(send, command, clock())
  result.attempts.add AcquisitionAttempt(sequence: 1,
    allocation: command.allocationLength, record: probed.record, raw: probed.raw)
  result.record = probed.record
  result.raw = probed.raw

  # A command that did not establish a usable page answer has no header to
  # read: a device rejection, a transport failure, a timeout, a refusal by
  # permission or by authority all leave the question as it was asked.
  if probed.record.outcome notin {doObserved, doTruncated}:
    return

  let declaration = declarationOf(probed.raw, result.page)
  if not declaration.known:
    result.limit = alHeaderUnavailable
    result.limitDetail = declaration.detail
    return
  result.declaredTotal = declaration.total

  # The response carries its whole declared payload: nothing to expand. A
  # response whose declared length is *smaller* than the bytes present is
  # also complete: the device declared what it meant to return.
  let header = parseLogPage(probed.raw, result.page.pageCode,
                            result.page.subpageCode)
  if not header.truncated:
    return
  result.requiredAllocation = declaration.total

  # ---- the finite bounds ---------------------------------------------------
  if declaration.total <= command.allocationLength:
    # A page that declares no more than the bytes present is not truncated;
    # reaching here with such a total would contradict the grammar, so the
    # acquisition refuses to narrow it rather than inventing an expansion.
    result.limit = alAllocationField
    result.limitDetail = "the declared complete response of " &
      $declaration.total & " bytes does not exceed the allocation of " &
      $command.allocationLength & " bytes"
    return
  if declaration.total > MaxLogSenseAllocationLength:
    result.limit = alAllocationField
    result.limitDetail = "the declared complete response of " &
      $declaration.total & " bytes exceeds the " &
      $MaxLogSenseAllocationLength & "-byte LOG SENSE allocation field and " &
      "cannot be requested in one command"
    return
  if declaration.total > pageCeiling:
    result.limit = alPageCeiling
    result.limitDetail = "the declared complete response of " &
      $declaration.total & " bytes exceeds the per-page acquisition ceiling " &
      "of " & $pageCeiling & " bytes"
    return
  # Both responses of one logical question are retained, so the affordability
  # of the expansion is decided against what the question has left, not against
  # the budget the first command was given: the prefix the first response
  # already occupies is charged here, exactly as the evidence writer charges it
  # afterwards. A budget that only covered the second response would admit an
  # expansion whose retained pair exceeds the operation's evidence budget.
  let retainedPrefix = min(probed.raw.len, MaxAcquisitionResponseBytes)
  let remainingBudget = evidenceBudget - retainedPrefix
  if remainingBudget < 0 or declaration.total > remainingBudget:
    result.limit = alEvidenceBudget
    result.limitDetail = "the declared complete response of " &
      $declaration.total & " bytes exceeds the evidence budget of " &
      $remainingBudget & " byte(s) that remains after the " & $retainedPrefix &
      " byte(s) the first response of this question retains"
    return

  # ---- the one permitted expansion ----------------------------------------
  # The command is the same question with the discovered allocation, built
  # through the closed builder so the execution boundary re-validates it, and
  # sent through the same transport so the guard re-authorises it.
  let expanded = DiagnosticCommand(kind: dckLogSense,
    pageCode: command.pageCode, subpageCode: command.subpageCode,
    allocationLength: declaration.total, timeoutMs: command.timeoutMs)
  let verdict = buildDiagnostic(expanded)
  if not verdict.ok:
    result.limit = alAllocationField
    result.limitDetail = "the expansion command was refused by the closed " &
      "builder: " & verdict.refusal
    return
  result.expanded = true
  var second = probeCommand(send, expanded, clock())
  result.attempts.add AcquisitionAttempt(sequence: 2,
    allocation: declaration.total, record: second.record, raw: second.raw)
  case second.record.outcome
  of doObserved, doTruncated:
    # The expansion is the authoritative answer, whatever it says. A response
    # that is *still* incomplete is reported as incomplete: the single
    # permitted expansion is spent and the page length is not chased.
    result.authoritative = 2
    result.record = second.record
    result.raw = second.raw
    let expandedHeader = parseLogPage(second.raw, result.page.pageCode,
                                      result.page.subpageCode)
    if expandedHeader.declaredLength >= 0:
      result.declaredTotal = LogHeaderLength + expandedHeader.declaredLength
    if expandedHeader.truncated or expandedHeader.malformed or
       not expandedHeader.complete:
      result.limit = alExpansionAlreadyIssued
      result.limitDetail = "the expanded acquisition of " &
        $declaration.total & " bytes is still incomplete: " &
        expandedHeader.problem & "; the single permitted length-driven " &
        "expansion was already issued, so the response is reported " &
        "incomplete rather than retried"
    else:
      result.limit = alNone
      result.limitDetail = ""
  of doRefusedByAuthority:
    # No command reached the device. The first response stays the evidence the
    # question obtained, and the refusal is stated in the limit.
    result.authoritative = 1
    result.record = probed.record
    result.raw = probed.raw
    result.limit = alExpansionRefused
    result.limitDetail = "the expansion command was refused at the guarded " &
      "boundary before it reached the device: " &
      (if second.record.evidence.len > 0: second.record.evidence
       else: second.record.detail)
  else:
    # The expansion did not complete a usable transfer. The first response is
    # the evidence that was obtained, and the failed expansion is preserved as
    # its own attempt.
    result.authoritative = 1
    result.record = probed.record
    result.raw = probed.raw
    result.limit = alExpansionFailed
    result.limitDetail = "the expansion command did not complete a usable " &
      "transfer; the response of the planned command is the evidence that " &
      "was obtained"

