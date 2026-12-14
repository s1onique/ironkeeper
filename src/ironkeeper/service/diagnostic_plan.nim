##!-- The bounded question plan of one diagnostic operation.
##
## A diagnostic operation is not an open-ended conversation with a device: it
## is a fixed, finite list of read-only questions, each with its own
## allocation and timeout. This module owns that list. It is deliberately
## separate from the executor, because the list is a property of the protocol
## (which pages answer which question) while the executor is a property of the
## service (who is allowed to ask them, and under whose custody).
##
## Nothing here opens a device, and nothing here decides whether a question
## may be asked. Each entry is built through the same closed builder the
## transport uses, so a question that the execution boundary would refuse is
## refused here, where it can still be reported as a question that was not
## asked.

import ironkeeper/storage/scsicdb
from ironkeeper/storage/diagreport import DiagnosticQuestion, DiagnosticQuestionSet
from ironkeeper/storage/scsicapability import PageIdentity
from ironkeeper/storage/scsiinfoexc import InformationalExceptionsCanonicalName

type
  PlannedQuestion* = DiagnosticQuestion
    ## One question of the plan, with the page it addresses, the command it
    ## produced and the allocation and deadline it carries.
  DiagnosticPlan* = DiagnosticQuestionSet
    ## The questions one diagnostic operation asks, in order.
    ##
    ## There is exactly one plan, and it is the same type the composition
    ## executes. It determines the commands, their order, their allocations,
    ## the timeout budget, the evidence roster, the completeness assessment
    ## and the witnesses that exercise them: a second list would let the
    ## operation ask questions its report does not account for, or claim a
    ## coverage it never asked.

const
  ## The allocation of the ordinary supported-page enumeration. A page header
  ## is four bytes and a page list is one byte per page, so this covers every
  ## page a device can advertise.
  EnumerationAllocation* = 252
  ## The allocation of the supported-subpage enumeration, which is a list of
  ## page and subpage pairs.
  SubpageEnumerationAllocation* = 1020
  ## The allocation of the pending-defect page: a header, a defect count and
  ## a bounded defect list.
  PendingDefectAllocation* = 1024
  ## The allocation of the background-scan results page.
  BackgroundScanAllocation* = 1024
  ## The allocation of a numeric page, which is a handful of parameters.
  NumericPageAllocation* = 256
  ## The allocation of the self-test results page: a header and twenty
  ## sixteen-byte entries.
  SelfTestAllocation* = 1024
  ## The timeout of one diagnostic command. A LOG SENSE is answered from the
  ## device cache, so a question that has not been answered in this window has
  ## not been answered at all.
  QuestionTimeoutMs* = 10000

proc question(name: string, page, subpage, allocation: int):
              PlannedQuestion =
  ## Build one question through the closed builder.
  ##
  ## The page, the command and the deadline are carried beside the validated
  ## bytes, so that the composition, the report and the receipt all name the
  ## same question rather than reconstructing it from a label.
  result.name = name
  result.page = PageIdentity(pageCode: page, subpageCode: subpage)
  result.command = DiagnosticCommand(kind: dckLogSense, pageCode: page,
                                     subpageCode: subpage,
                                     allocationLength: allocation,
                                     timeoutMs: QuestionTimeoutMs)
  let verdict = buildDiagnostic(result.command)
  if verdict.ok:
    result.built = verdict.command
  else:
    result.refusal = verdict.refusal

proc planQuestions*(): DiagnosticPlan =
  ## The question plan of one diagnostic operation.
  ##
  ## The order matters for the report and not for the device: the
  ## enumeration comes first, because a support statement is cheaper to read
  ## than a refusal, and the pages that carry media evidence come last, so
  ## that a truncated run still answers the questions that decide whether the
  ## operation can say anything at all.
  ##
  ## The thirteen questions are the diagnostic coverage of the ACT: both
  ## supported-pages enumerations, the three error-counter directions, the
  ## non-medium error page, temperature, lifetime cycles, self-test history,
  ## both background-media pages, the protocol-specific port page and the
  ## vendor page the original campaign targeted. Nothing here leaves the
  ## coverage of the operation to a second list of candidate pages.
  result.questions = @[
    question("supported_pages", 0x00, 0x00, EnumerationAllocation),
    question("supported_subpages", 0x00, 0xff, SubpageEnumerationAllocation),
    question("write_error_counters", 0x02, 0x00, NumericPageAllocation),
    question("read_error_counters", 0x03, 0x00, NumericPageAllocation),
    question("verify_error_counters", 0x05, 0x00, NumericPageAllocation),
    question("non_medium_errors", 0x06, 0x00, NumericPageAllocation),
    question("temperature", 0x0d, 0x00, NumericPageAllocation),
    question("lifetime_cycles", 0x0e, 0x00, NumericPageAllocation),
    question("self_test_results", 0x10, 0x00, SelfTestAllocation),
    question("background_scan", 0x15, 0x00, BackgroundScanAllocation),
    question("pending_defects", 0x15, 0x01, PendingDefectAllocation),
    question("protocol_port", 0x18, 0x00, BackgroundScanAllocation),
    # The standard informational-exceptions page. Its canonical designation
    # replaced the historical `vendor_page_2f`; the plan names it once, so the
    # page is still one logical question and never a second one.
    question(InformationalExceptionsCanonicalName, 0x2f, 0x00,
             BackgroundScanAllocation)]

  for planned in result.questions:
    if planned.refusal.len > 0:
      result.refused.add planned.name & ": " & planned.refusal

proc executable*(plan: DiagnosticPlan): bool =
  ## True when every question of the plan is expressible.
  ##
  ## A plan with one refused question is not executable as a whole: running
  ## the remaining questions would produce a report whose coverage does not
  ## match the plan, and the completeness rules would have to guess which
  ## hole was intended.
  result = plan.refused.len == 0 and plan.questions.len > 0
  if result:
    for planned in plan.questions:
      if planned.built.commandLength == 0:
        result = false

proc totalAllocation*(plan: DiagnosticPlan): int =
  ## The bytes the plan asks the device to return, in total.
  ##
  ## The executor bounds an operation by its deadline and by this number: a
  ## plan that asks for more than the device can answer within the window is
  ## a plan that would be cancelled halfway.
  for planned in plan.questions:
    result += planned.built.transferLength
