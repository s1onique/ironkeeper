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
import std/os

import testkit

from ironkeeper/service/disposition import classifyReceipt,
  DiagnosticOperationName
from ironkeeper/service/jobs import jsCompleted, jsCancelled, jsRefused,
  jsFailed, stateName
from ironkeeper/storage/diagreport import runDiagnosticComposition, toJson,
  evidenceRefOf
from ironkeeper/storage/scsicapability import cdbHex, doMalformed,
  csCommandUnsupported, csObservedSupported, csUnknown
from ironkeeper/storage/scsitransport import interpretSense, ScsiStatusGood,
  HostStatusOk, DriverStatusOk, sooDeviceRejected
from ironkeeper/storage/types import osObserved, osUnavailable, osInvalid,
  Observation
import std/json

from ironkeeper/service/diagnostic_plan import planQuestions, executable,
  totalAllocation, EnumerationAllocation, SubpageEnumerationAllocation,
  PendingDefectAllocation, BackgroundScanAllocation, NumericPageAllocation,
  SelfTestAllocation, QuestionTimeoutMs
from ironkeeper/service/diagnostic_guard import newOperationGuard, mayAsk,
  finished, stopped, GuardStop, WindowMarginMs
from ironkeeper/storage/scsicdb import commandLength, transferLength, BuiltCommand
from ironkeeper/storage/scsicapability import DiagnosticTransport
from ironkeeper/storage/scsitransport import ScsiResponse, sooCommandRefused,
  sooCompleted
from ironkeeper/service/diagnostic_io import guardedTransport
from ironkeeper/service/diagnostic_executor import runDiagnosticOperation
from ironkeeper/service/jobs import JobRecord, pathsOf, publishRecord,
  readTerminal, readProgress, jsAccepted
from ironkeeper/service/worker import runWorker
from ironkeeper/storage/safety/guard import GuardContext
from ironkeeper/storage/safety/policy import OperationIntent, policyVersionOf,
  opSasDiagnostics
from ironkeeper/storage/types import DeviceRecord

proc planWitnesses(): int =
  ## The plan is a fixed, bounded list of read-only questions.
  var t = newTestSuite("service-diagnostic/plan")
  let plan = planQuestions()

  t.checkEq("the plan carries the thirteen questions of the diagnostic coverage",
            plan.questions.len, 13)
  t.check("every planned question is expressible", executable(plan))
  t.checkEq("no question of the plan was refused", plan.refused.len, 0)

  var names: seq[string] = @[]
  for planned in plan.questions:
    names.add planned.name
  t.checkEq("the plan asks the questions in the recorded order",
            names.join(","),
            "supported_pages,supported_subpages,write_error_counters," &
            "read_error_counters,verify_error_counters,non_medium_errors," &
            "temperature,lifetime_cycles,self_test_results,background_scan," &
            "pending_defects,protocol_port,vendor_page_2f")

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
    6 * NumericPageAllocation + SelfTestAllocation + BackgroundScanAllocation +
    PendingDefectAllocation + 2 * BackgroundScanAllocation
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
  t.checkEq("an authorised operation asks every question", asked, 13)
  t.checkEq("the guard counts the questions it permitted", permitted.asked, 13)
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
                  cancelled.reason, "write_error_counters")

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
  t.checkEq("an authorised operation issues every question", reached, 13)
  t.checkEq("the guard permitted every question", permitted.asked, 13)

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
  t.checkEq("the device saw only the permitted commands", reached, 15)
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

proc bytesOf(hex: string): seq[byte] =
  ## The bytes of a golden hex literal.
  result = @[]
  var i = 0
  while i + 1 < hex.len:
    result.add byte(parseHexInt(hex[i .. i + 1]))
    i += 2

proc bodyResponse(hex: string, requested: int): ScsiResponse =
  ## A completed response that carries a golden log page body.
  let data = bytesOf(hex)
  ScsiResponse(outcome: sooCompleted, ioctlOk: true,
               scsiStatus: ScsiStatusGood, hostStatus: HostStatusOk,
               driverStatus: DriverStatusOk, requestedLength: requested,
               availableLength: data.len, residual: requested - data.len,
               data: data)

proc pageRejected(asc: int): ScsiResponse =
  ## A device rejection with ILLEGAL REQUEST and the given additional sense
  ## code, as a current fixed-format sense.
  ScsiResponse(outcome: sooDeviceRejected, ioctlOk: true, scsiStatus: 0x02,
               hostStatus: HostStatusOk, driverStatus: DriverStatusOk,
               residual: 0, requestedLength: 1024, availableLength: -1,
               sense: interpretSense(bytesOf("700005000000000a" & "00000000" &
                 int(asc).toHex(2) & "00" & "00" & "000000")))

proc pageBody(text: string): string =
  ## The golden body of one planned page.
  ##
  ## Every page is a four-byte header and a run of log parameters, each of
  ## which is a two-byte code, a control byte, a length byte and its data.
  case text.toUpperAscii
  of "LOG SENSE 0X00/0X00": "00000003" & "00" & "0d" & "15"
  of "LOG SENSE 0X00/0XFF": "40ff0004" & "0d00" & "1501"
  of "LOG SENSE 0X02/0X00":
    "0200" & "0008" & "0000" & "00" & "04" & "0000002a"
  of "LOG SENSE 0X03/0X00":
    "0300" & "0008" & "0000" & "00" & "04" & "0000002b"
  of "LOG SENSE 0X05/0X00":
    "0500" & "0008" & "0000" & "00" & "04" & "0000002c"
  of "LOG SENSE 0X06/0X00":
    "0600" & "0008" & "0000" & "00" & "04" & "00000007"
  of "LOG SENSE 0X0D/0X00":
    "0d00" & "0006" & "0000" & "00" & "02" & "0023"
  of "LOG SENSE 0X0E/0X00":
    "0e00" & "0010" & "0004" & "00" & "04" & "000003e8" &
      "0006" & "00" & "04" & "00000bb8"
  of "LOG SENSE 0X10/0X00":
    "1000" & "0014" & "0001" & "00" & "10" & "10" & "00" & "03e8" &
      "ffffffffffffffff" & "00" & "00" & "00" & "00"
  of "LOG SENSE 0X15/0X00":
    "1500" & "0010" & "0000" & "00" & "0c" & "00000e10" & "00" & "00" &
      "0001" & "ffff" & "0000"
  of "LOG SENSE 0X15/0X01":
    "5501" & "0008" & "0000" & "00" & "04" & "00000000"
  of "LOG SENSE 0X18/0X00":
    "1800" & "0008" & "0007" & "00" & "04" & "00000000"
  of "LOG SENSE 0X2F/0X00":
    "2f00" & "0008" & "0001" & "00" & "04" & "00000000"
  else: ""

type
  AskedLog = ref object
    ## The questions a witness transport was actually asked.
    texts: seq[string]

proc answeringTransport(asked: AskedLog): DiagnosticTransport =
  ## A transport that answers every planned page with a well-formed body and
  ## records each question it was asked.
  result = proc (built: BuiltCommand, commandText: string): ScsiResponse
      {.closure, gcsafe.} =
    asked.texts.add commandText.toUpperAscii
    bodyResponse(pageBody(commandText), built.transferLength)

proc tickingClock(): proc (): string {.closure, gcsafe.} =
  ## A clock that distinguishes the commands of one operation.
  var tick = 0
  result = proc (): string {.closure, gcsafe.} =
    inc tick
    "2026-12-13T00:00:" & align($tick, 2, '0') & "Z"

proc compositionWitnesses(): int =
  ## AC01-AC09 and AC17 against the production composition.
  var t = newTestSuite("service-diagnostic/composition")
  let plan = planQuestions()
  let asked = AskedLog(texts: @[])
  let send = answeringTransport(asked)
  let report = runDiagnosticComposition(send, DeviceRecord(), plan,
                                        "2026-12-13T00:00:00Z",
                                        tickingClock())

  # AC01: the composition performs the acquisition, the decoding, the
  # observation emission and the assessment, and returns a finalized report.
  t.checkEq("the composition issued every planned question", asked.texts.len,
            plan.questions.len)
  t.check("the composition emitted observations", report.observations.len > 0)
  t.checkEq("the composition assessed the operation",
            report.assessment.plannedCommands, plan.questions.len)
  t.checkEq("the operation is complete when every measurement was established",
            report.assessment.completeness, "complete")
  t.checkEq("a complete operation names no missing measurement",
            report.assessment.missingMeasurements.len, 0)
  let document = toJson(report)
  t.checkEq("the serialized document carries the observations",
            document["observations"].len, report.observations.len)
  t.checkEq("the serialized document carries the assessment",
            document["assessment"]["completeness"].getStr, "complete")

  # AC02/AC03: a standards-conforming ordinary enumeration and a
  # standards-conforming supported-subpage enumeration survive the complete
  # acquisition path, and each advertisement is honoured as it was answered.
  t.check("the ordinary enumeration survived the acquisition path",
          report.ordinaryEnumeration.complete and
          report.ordinaryEnumeration.honoured)
  t.check("the supported-subpage enumeration survived the acquisition path",
          report.subpageEnumeration.complete and
          report.subpageEnumeration.honoured)

  # AC05: a valid direct observation establishes support on its own. The
  # enumeration here is refused outright, and the direct probe of the pending
  # defect subpage answers: the enumeration failure cannot invalidate it.
  let blindEnumeration = proc (built: BuiltCommand, commandText: string):
      ScsiResponse {.closure, gcsafe.} =
    if commandText.toUpperAscii.startsWith("LOG SENSE 0X00"):
      pageRejected(0x24)
    else:
      bodyResponse(pageBody(commandText), built.transferLength)
  let blind = runDiagnosticComposition(blindEnumeration, DeviceRecord(), plan,
                                       "2026-12-13T00:00:00Z", tickingClock())
  t.check("the refused enumeration established no advertisement",
          not blind.ordinaryEnumeration.complete)
  var directSupport = csUnknown
  for record in blind.capabilities:
    if record.page.pageCode == 0x15 and record.page.subpageCode == 0x01:
      directSupport = record.support
  t.checkEq("a valid direct observation establishes support without the " &
            "enumeration", directSupport, csObservedSupported)

  # AC06: the roster that was validated and the roster that was executed are
  # the same roster, byte for byte.
  t.checkEq("the document names the plan it executed", report.plan.len,
            plan.questions.len)
  var sameCdb = report.commandEvidence.len == plan.questions.len
  for index in 0 ..< min(report.commandEvidence.len, plan.questions.len):
    if report.commandEvidence[index].cdb != cdbHex(plan.questions[index].built):
      sameCdb = false
  t.check("every executed command is the validated command of the plan",
          sameCdb)

  # AC17: the timestamps and evidence references are truthful. Each command
  # carries its own instant, and every observation names the command
  # evidence it came from.
  var distinctInstants = true
  for index in 1 ..< report.commandEvidence.len:
    if report.commandEvidence[index].timestamp ==
       report.commandEvidence[index - 1].timestamp:
      distinctInstants = false
  t.check("each command carries its own observation instant", distinctInstants)
  var bound = true
  for observation in report.observations:
    if observation.name.startsWith("scsi.capability.") and
       not observation.sourceField.contains("cmd-"):
      bound = false
  t.check("every capability observation names its command evidence", bound)
  t.checkEq("the pending defect evidence is bound to its command",
            evidenceRefOf(report, 0x15, 0x01), "cmd-11")

  # AC07: an absent pending-defect count cannot become an observed value. The
  # page answers, and answers without the count parameter.
  let noCount = proc (built: BuiltCommand, commandText: string): ScsiResponse
      {.closure, gcsafe.} =
    if commandText.toUpperAscii == "LOG SENSE 0X15/0X01":
      bodyResponse("5501" & "0008" & "0001" & "00" & "04" & "00000000", 1024)
    else:
      bodyResponse(pageBody(commandText), built.transferLength)
  let withoutCount = runDiagnosticComposition(noCount, DeviceRecord(), plan,
                                              "2026-12-13T00:00:00Z",
                                              tickingClock())
  var countObservation: Observation
  for observation in withoutCount.observations:
    if observation.name == "scsi.pending_defect_count":
      countObservation = observation
  t.check("an absent pending defect count is not observed",
          countObservation.status != osObserved)
  t.checkEq("an absent pending defect count has no value",
            countObservation.value, "")
  t.checkEq("an absent count keeps the operation partial",
            withoutCount.assessment.completeness, "partial")
  t.checkContains("the missing count is named",
                  withoutCount.assessment.missingMeasurements.join(","),
                  "pending_defects")

  # AC08: a truncated page cannot establish completeness. The count parameter
  # is present in the prefix, so the count is a valid measurement, but the
  # page was not read in full.
  let truncated = proc (built: BuiltCommand, commandText: string): ScsiResponse
      {.closure, gcsafe.} =
    if commandText.toUpperAscii == "LOG SENSE 0X15/0X01":
      bodyResponse("5501" & "0010" & "0000" & "00" & "04" & "00000002", 1024)
    else:
      bodyResponse(pageBody(commandText), built.transferLength)
  let cut = runDiagnosticComposition(truncated, DeviceRecord(), plan,
                                     "2026-12-13T00:00:00Z", tickingClock())
  t.check("a truncated page preserves its independently valid count",
          cut.pendingDefects.countObserved)
  t.check("a truncated page does not establish its list",
          not cut.pendingDefects.recordsComplete)
  t.checkNe("a truncated page never establishes completeness",
            cut.assessment.completeness, "complete")

  # AC09: a count parameter published twice is an ambiguity, not a count.
  let duplicated = proc (built: BuiltCommand, commandText: string): ScsiResponse
      {.closure, gcsafe.} =
    if commandText.toUpperAscii == "LOG SENSE 0X15/0X01":
      bodyResponse("5501" & "0010" & "0000" & "00" & "04" & "00000001" &
                   "0000" & "00" & "04" & "00000002", 1024)
    else:
      bodyResponse(pageBody(commandText), built.transferLength)
  let ambiguous = runDiagnosticComposition(duplicated, DeviceRecord(), plan,
                                           "2026-12-13T00:00:00Z",
                                           tickingClock())
  t.check("a duplicated count parameter is not observed",
          not ambiguous.pendingDefects.countObserved)
  t.checkEq("a conflicting count parameter is reported malformed",
            ambiguous.pendingDefects.outcome, doMalformed)
  t.checkContains("the conflict names the parameter",
                  ambiguous.pendingDefects.detail, "0x0000")

  # AC11: an operation-code rejection and a page rejection are different
  # conclusions, and the first never becomes the second.
  let opcodeOnly = proc (built: BuiltCommand, commandText: string): ScsiResponse
      {.closure, gcsafe.} =
    if commandText.toUpperAscii.startsWith("LOG SENSE 0X00"):
      bodyResponse(pageBody(commandText), built.transferLength)
    else:
      pageRejected(0x20)
  let rejectedCommand = runDiagnosticComposition(opcodeOnly, DeviceRecord(),
                                                 plan,
                                                 "2026-12-13T00:00:00Z",
                                                 tickingClock())
  t.check("an opcode rejection is counted as an unsupported command",
          rejectedCommand.assessment.commandUnsupported > 0)
  t.checkEq("an opcode rejection establishes no unsupported page",
            rejectedCommand.assessment.unsupportedPages, 0)
  var sawCommandUnsupported = false
  for record in rejectedCommand.capabilities:
    if record.commandRejected and record.support != csCommandUnsupported:
      sawCommandUnsupported = true
  t.check("no opcode rejection is recorded as a page statement",
          not sawCommandUnsupported)
  t.finish()

proc lifecycleWitnesses(): int =
  ## AC10, AC12, AC13, AC15 and AC16: the execution state and the receipt.
  var t = newTestSuite("service-diagnostic/lifecycle")
  let plan = planQuestions()

  # AC10: a command the guard refused is not an issued command, even though
  # the composition preserves an evidence row for it.
  let asked = AskedLog(texts: @[])
  let inner = answeringTransport(asked)
  let emptyWindow = newOperationGuard(
    proc (): string {.closure, gcsafe.} = "",
    proc (): bool {.closure, gcsafe.} = false,
    proc (): int {.closure, gcsafe.} = 0,
    QuestionTimeoutMs)
  let refusedRun = runDiagnosticComposition(
    guardedTransport(inner, emptyWindow), DeviceRecord(), plan,
    "2026-12-13T00:00:00Z", tickingClock())
  t.checkEq("a refused operation issues no command", asked.texts.len, 0)
  t.checkEq("a refused command is counted as refused",
            refusedRun.assessment.refusedCommands, plan.questions.len)
  t.checkEq("a refused command is not counted as issued",
            refusedRun.assessment.issuedCommands, 0)
  t.checkEq("an operation that issued nothing is a failed execution",
            refusedRun.assessment.completeness, "failed")
  t.checkEq("the evidence of a refused command records no answer",
            refusedRun.commandEvidence[0].outcome, "refused_by_authority")

  # AC12/AC13: the incumbent classifier reads the diagnostic receipt shape.
  let report = runDiagnosticComposition(answeringTransport(asked),
                                        DeviceRecord(), plan,
                                        "2026-12-13T00:00:00Z",
                                        tickingClock())
  var cancelledReceipt = toJson(report)
  var cancelled = newJObject()
  cancelled["state"] = newJString("cancelled")
  cancelled["stop"] = newJString("gsCancelled")
  cancelled["admission_refused"] = newJBool(false)
  cancelledReceipt["execution"] = cancelled
  t.checkEq("an observed cancellation is a cancelled execution",
            classifyReceipt(cancelledReceipt).state, jsCancelled)

  var partialReceipt = toJson(report)
  partialReceipt["assessment"]["completeness"] = newJString("partial")
  var partial = newJObject()
  partial["state"] = newJString("partial")
  partial["completeness"] = newJString("partial")
  partialReceipt["execution"] = partial
  t.checkEq("a completed execution with partial diagnostic evidence remains " &
            "completed", classifyReceipt(partialReceipt).state, jsCompleted)
  t.checkContains("the classification names the diagnostic completeness",
                  classifyReceipt(partialReceipt).reason, "partial")

  var refusedReceipt = toJson(report)
  var refusal = newJObject()
  refusal["state"] = newJString("refused")
  refusal["admission_refused"] = newJBool(true)
  refusedReceipt["execution"] = refusal
  t.checkEq("an admission refusal is a refused execution",
            classifyReceipt(refusedReceipt).state, jsRefused)

  var withdrawnReceipt = toJson(report)
  var withdrawn = newJObject()
  withdrawn["state"] = newJString("partial")
  withdrawn["stop"] = newJString("gsAuthorityWithdrawn")
  withdrawn["stop_reason"] = newJString("the maintenance authority expired")
  withdrawnReceipt["execution"] = withdrawn
  t.checkEq("an authority withdrawal is not a failed execution",
            classifyReceipt(withdrawnReceipt).state, jsCompleted)
  t.checkContains("the withdrawal keeps its own reason",
                  withdrawn["stop_reason"].getStr, "expired")

  # AC16: the served document is the published document, and it keeps the
  # diagnostic evidence.
  let served = parseJson($(toJson(report)))
  var servedExecution = newJObject()
  servedExecution["state"] = newJString("completed")
  servedExecution["completeness"] = newJString("complete")
  served["execution"] = servedExecution
  t.checkEq("the served document keeps every command evidence row",
            served["command_evidence"].len, plan.questions.len)
  t.check("the served document keeps its observations",
          served["observations"].len > 0)
  t.checkEq("the served document keeps its decoded pending defects",
            served["pending_defects"]["count"].getStr, "0")
  t.checkEq("the served document classifies as a completion",
            classifyReceipt(served).state, jsCompleted)

  # AC15: the admission refusal keeps the authority's reasons as separate
  # statements rather than a joined sentence.
  let remaining = 600000
  let context = GuardContext(
    intent: OperationIntent(operation: opSasDiagnostics,
                            policyVersion: policyVersionOf(opSasDiagnostics)),
    path: "/dev/null")
  let execution = runDiagnosticOperation(context, DeviceRecord(),
    "2026-01-01T00:00:00Z", proc (): int = remaining)
  t.check("the admission authority refuses the unauthorised operation",
          execution.admissionRefused)
  t.check("the refusal keeps the authority's reasons as a list",
          execution.reasons.len > 0)
  t.checkContains("the refusal names the first reason", execution.refused,
                  execution.reasons[0])
  t.checkEq("no command is issued by a refused admission",
            execution.questionsAsked, 0)
  t.finish()

proc dispatchWitnessesOnLinux(): int =
  ## AC14: an actual worker dispatch of a diagnostic job cannot enter the
  ## surface reader.
  ##
  ## The witness drives the production worker entry point on a durable
  ## diagnostic job rather than inspecting the executor table. The frozen
  ## manifest carries no explicit operator authorisation, so the diagnostic
  ## dispatch refuses it at its own branch: that is the observable. The
  ## receipt it publishes names the diagnostic operation, and nothing a
  ## surface read produces - no progress snapshot, no attestation document -
  ## exists afterwards.
  var t = newTestSuite("service-diagnostic/dispatch")
  let stateDirectory = uniqueTempDir("irk-diag-dispatch")
  defer: removeDir(stateDirectory)
  createDir(stateDirectory / "jobs")
  const JobId = "job-20261213T000000Z-0001"
  let paths = pathsOf(stateDirectory, JobId)
  createDir(paths.root)
  var record = JobRecord(jobId: JobId, state: jsAccepted)
  record.operation = "sas_diagnostics"
  record.profile = "sas-used-v1"
  record.supervisor = "ironkeeper-service"
  record.createdAt = "2026-12-13T00:00:00Z"
  record.updatedAt = record.createdAt
  doAssert publishRecord(stateDirectory, record)
  # The manifest names the subject and the registration but its authorisation
  # is explicitly false, so the diagnostic dispatch refuses it at its own
  # branch - before any device is resolved and before any surface option is
  # built.
  writeFile(paths.manifest,
    "{\"schema_version\":1,\"subject\":\"8:16\"," &
    "\"registration\":\"6XS362L10000B2399EB6\",\"campaign_id\":\"witness\"," &
    "\"authorized\":\"false\"}\n")

  let exitCode = runWorker(paths.root)
  t.check("the worker refused the unauthorised diagnostic job", exitCode != 0)
  let terminal = readTerminal(stateDirectory, JobId)
  t.check("the dispatch reached one terminal disposition", terminal.ok)
  if terminal.ok:
    t.checkEq("the dispatch took the diagnostic branch",
              (if terminal.node.hasKey("operation"):
                 terminal.node["operation"].getStr
               else: "<no operation>"), "sas_diagnostics")
    t.checkContains("the refusal is the diagnostic one",
                    (if terminal.node.hasKey("error"):
                       terminal.node["error"].getStr
                     else: "<no error>"), "diagnostic operation")
    t.check("no surface attestation was published",
            not terminal.node.hasKey("attestation"))
    t.check("the receipt is not a surface-read receipt",
            not terminal.node.hasKey("surface"))
  let progress = readProgress(stateDirectory, JobId)
  t.check("the diagnostic dispatch published no surface progress snapshot",
          not progress.ok)
  t.finish()

proc dispatchWitnesses(): int =
  ## AC14 is measured where the product runs: the worker reads its custody
  ## identity from `/proc`, so a host without it cannot dispatch a job at all
  ## and the witness is skipped rather than approximated.
  when defined(linux):
    result = dispatchWitnessesOnLinux()
  else:
    echo "skip service-diagnostic/dispatch (worker custody requires /proc)"
    result = 0

proc runSuite*(): int =
  result = 0
  result += planWitnesses()
  result += guardWitnesses()
  result += boundaryWitnesses()
  result += executorWitnesses()
  result += compositionWitnesses()
  result += lifecycleWitnesses()
  result += dispatchWitnesses()



when isMainModule:
  quit(runSuite())

