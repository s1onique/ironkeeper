## Witnesses for the service side of the diagnostic operation.
##
## The executor does not exist yet, so these pin the two seams it will be
## built from: the question plan (what one operation asks) and the per-command
## guard (whether the next question may be asked at all). Both are production
## procedures; nothing here reimplements them.
##
## The guard witness is the one that matters: an operation whose authority was
## withdrawn must ask **nothing**, and it must stop before the first command
## rather than after it.

import std/strutils

import testkit

from ironkeeper/service/diagnostic_plan import planQuestions, executable,
  totalAllocation, EnumerationAllocation, SubpageEnumerationAllocation,
  PendingDefectAllocation, BackgroundScanAllocation, QuestionTimeoutMs
from ironkeeper/service/diagnostic_guard import newOperationGuard, mayAsk,
  finished, stopped, GuardStop, WindowMarginMs
from ironkeeper/storage/scsicdb import commandLength, transferLength, BuiltCommand
from ironkeeper/storage/scsicapability import DiagnosticTransport
from ironkeeper/storage/scsitransport import ScsiResponse, sooCommandRefused,
  sooCompleted
from ironkeeper/service/diagnostic_io import guardedTransport
from ironkeeper/service/diagnostic_executor import runDiagnosticOperation
from ironkeeper/storage/safety/guard import GuardContext
from ironkeeper/storage/safety/policy import OperationIntent, policyVersionOf,
  opSasDiagnostics
from ironkeeper/storage/types import DeviceRecord

proc planWitnesses(): int =
  ## The plan is a fixed, bounded list of read-only questions.
  var t = newTestSuite("service-diagnostic/plan")
  let plan = planQuestions()

  t.checkEq("the plan carries seven questions", plan.questions.len, 7)
  t.check("every planned question is expressible", executable(plan))
  t.checkEq("no question of the plan was refused", plan.refused.len, 0)

  var names: seq[string] = @[]
  for planned in plan.questions:
    names.add planned.name
  t.checkEq("the plan asks the questions in the recorded order",
            names.join(","),
            "supported_pages,supported_subpages,temperature,error_counters," &
            "self_test_results,pending_defects,background_scan")

  # Every question is a ten-byte LOG SENSE with a positive allocation: the
  # plan cannot smuggle a different command family into the operation.
  var allLogSense = true
  var allPositive = true
  for planned in plan.questions:
    if planned.built.commandLength != 10:
      allLogSense = false
    if planned.built.transferLength <= 0:
      allPositive = false
  t.check("every planned command is a ten-byte LOG SENSE", allLogSense)
  t.check("every planned command asks for a positive allocation", allPositive)

  # The byte budget the executor bounds against the maintenance window.
  let expected = EnumerationAllocation + SubpageEnumerationAllocation +
    2 * 256 + 1024 + PendingDefectAllocation + BackgroundScanAllocation
  t.checkEq("the plan totals the allocations it asks for",
            totalAllocation(plan), expected)
  t.finish()

proc authoritative(limit: int): proc (): string {.closure, gcsafe.} =
  ## An authority observation that reports a withdrawal once more than
  ## `limit` questions have been permitted.
  var calls = 0
  result = proc (): string {.closure, gcsafe.} =
    inc calls
    if calls > limit: "the maintenance authority no longer covers the device"
    else: ""

proc neverCancelled(): bool = false

proc guardWitnesses(): int =
  ## The guard stops the operation before the question it may not ask.
  var t = newTestSuite("service-diagnostic/guard")
  let plan = planQuestions()

  # A fully authorised operation asks every question of the plan.
  var window = 600000
  let permitted = newOperationGuard(
    authoritative(100), neverCancelled, proc (): int = window,
    QuestionTimeoutMs)
  var asked = 0
  for planned in plan.questions:
    if mayAsk(permitted, planned.name):
      inc asked
  finished(permitted)
  t.checkEq("an authorised operation asks every question", asked, 7)
  t.checkEq("the guard counts the questions it permitted", permitted.asked, 7)
  t.check("a completed operation is not reported as stopped",
          not stopped(permitted))
  t.checkEq("a completed operation is complete", permitted.stop, gsComplete)

  # The authority was withdrawn before the first question: nothing is asked.
  let unauthorised = newOperationGuard(
    authoritative(0), neverCancelled, proc (): int = 600000,
    QuestionTimeoutMs)
  t.check("a withdrawn authority permits no question",
          not mayAsk(unauthorised, "supported_pages"))
  t.checkEq("a withdrawn authority asks nothing", unauthorised.asked, 0)
  t.checkEq("the stop names the withdrawn authority",
            unauthorised.stop, gsAuthorityWithdrawn)
  t.checkContains("the reason is the authority verdict",
                  unauthorised.reason, "no longer covers the device")
  t.check("the operation is reported as stopped", stopped(unauthorised))

  # A cancellation observed before the third question stops the operation at
  # the second, so the receipt can say exactly how far it got.
  var askedBeforeCancel = 0
  let cancelled = newOperationGuard(
    authoritative(100),
    proc (): bool = askedBeforeCancel >= 2,
    proc (): int = 600000,
    QuestionTimeoutMs)
  for planned in plan.questions:
    if mayAsk(cancelled, planned.name):
      inc askedBeforeCancel
  t.checkEq("a cancelled operation stops at the observed question",
            askedBeforeCancel, 2)
  t.checkEq("the stop names the cancellation", cancelled.stop, gsCancelled)
  t.checkContains("the reason names the question that was not asked",
                  cancelled.reason, "temperature")

  # A window that cannot cover one deadline with the margin refuses the
  # command instead of issuing one that would be reported as a timeout.
  let shortWindow = newOperationGuard(
    authoritative(100), neverCancelled,
    proc (): int = QuestionTimeoutMs + WindowMarginMs - 1,
    QuestionTimeoutMs)
  t.check("an exhausted window permits no question",
          not mayAsk(shortWindow, "supported_pages"))
  t.checkEq("an exhausted window asks nothing", shortWindow.asked, 0)
  t.checkEq("the stop names the window", shortWindow.stop, gsWindowExhausted)

  # The margin is the difference between "the operation is ending" and "the
  # command timed out", so exactly covering the deadline is not enough.
  let exactWindow = newOperationGuard(
    authoritative(100), neverCancelled,
    proc (): int = QuestionTimeoutMs + WindowMarginMs,
    QuestionTimeoutMs)
  t.check("a window that exactly covers deadline and margin permits one",
          mayAsk(exactWindow, "supported_pages"))
  t.finish()

proc boundaryWitnesses(): int =
  ## An operation that may not ask a question does not reach the device.
  ##
  ## This is the witness that decides whether the guard is decoration: the
  ## inner transport counts the commands that actually reached it, so a
  ## refusal that still executed the command would be visible here.
  var t = newTestSuite("service-diagnostic/boundary")
  let plan = planQuestions()
  let first = plan.questions[0].built

  var reached = 0
  let device: DiagnosticTransport =
    proc (built: BuiltCommand, commandText: string): ScsiResponse
        {.closure, gcsafe.} =
      inc reached
      result = ScsiResponse(outcome: sooCompleted, ioctlOk: true,
                            availableLength: 0, data: newSeq[byte](0))

  # A withdrawn authority: the command is refused at the boundary and the
  # response cannot be mistaken for an observation.
  let unauthorised = newOperationGuard(
    authoritative(0), neverCancelled, proc (): int = 600000,
    QuestionTimeoutMs)
  let refused = guardedTransport(device, unauthorised)(first, "4d0040...")
  t.checkEq("no command reaches the device without authority", reached, 0)
  t.checkEq("the refusal is a transport refusal", refused.outcome,
            sooCommandRefused)
  t.check("the refusal is not an ioctl result", not refused.ioctlOk)
  t.checkEq("the refusal reports no available length", refused.availableLength,
            -1)
  t.checkEq("the refusal preserves no bytes", refused.data.len, 0)
  t.checkContains("the refusal carries the guard reason", refused.detail,
                  "no longer covers the device")
  t.checkEq("the refusal still names what was asked for",
            refused.requestedLength, transferLength(first))

  # An authorised operation reaches the device with every question.
  let permitted = newOperationGuard(
    authoritative(100), neverCancelled, proc (): int = 600000,
    QuestionTimeoutMs)
  let send = guardedTransport(device, permitted)
  for planned in plan.questions:
    discard send(planned.built, planned.name)
  t.checkEq("an authorised operation issues every question", reached, 7)
  t.checkEq("the guard permitted every question", permitted.asked, 7)

  # A cancellation observed after two questions stops the third at the
  # boundary: the device sees exactly two commands.
  var issued = 0
  let cancelling = newOperationGuard(
    authoritative(100),
    proc (): bool = issued >= 2,
    proc (): int = 600000,
    QuestionTimeoutMs)
  let stopped = guardedTransport(device, cancelling)
  for planned in plan.questions:
    let response = stopped(planned.built, planned.name)
    if response.outcome != sooCommandRefused:
      inc issued
  t.checkEq("a cancelled operation issues only the questions it was allowed",
            issued, 2)
  t.checkEq("the device saw only the permitted commands", reached, 9)
  t.finish()

proc executorWitnesses(): int =
  ## The executor enters the incumbent admission authority, and a refused
  ## admission asks nothing at all.
  ##
  ## The intent below carries no operator authorisation, so the guard refuses
  ## it before any descriptor is acquired. What the witness measures is the
  ## consequence: the executor reports the admission refusal, names its
  ## reason, and issues no command - there is no device, no descriptor and no
  ## transport in this witness, and none is needed.
  var t = newTestSuite("service-diagnostic/executor")
  var remaining = 600000
  let context = GuardContext(
    intent: OperationIntent(operation: opSasDiagnostics,
                            policyVersion: policyVersionOf(opSasDiagnostics)),
    path: "/dev/null")

  let refused = runDiagnosticOperation(context, DeviceRecord(),
    "2026-01-01T00:00:00Z", proc (): int = remaining)
  t.check("an unauthorised diagnostic is refused by the admission authority",
          refused.admissionRefused)
  t.check("the refusal is not an execution", not refused.ok)
  t.check("the refusal carries a reason", refused.refused.len > 0)
  t.checkEq("no question was asked", refused.questionsAsked, 0)
  t.checkEq("the refusal carries no stop of a run that never started",
            refused.stop, gsAuthorised)

  # An operation with no maintenance-window observation cannot be bounded, so
  # it is refused before the admission authority is even consulted.
  let unbounded = runDiagnosticOperation(context, DeviceRecord(),
    "2026-01-01T00:00:00Z", nil)
  t.check("an unbounded operation is refused", not unbounded.ok)
  t.checkContains("the refusal names the missing window", unbounded.refused,
                  "maintenance-window observation")
  t.finish()

proc runSuite*(): int =
  result = 0
  result += planWitnesses()
  result += guardWitnesses()
  result += boundaryWitnesses()
  result += executorWitnesses()



when isMainModule:
  quit(runSuite())

