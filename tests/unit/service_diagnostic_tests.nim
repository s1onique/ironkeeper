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
import std/posix

import testkit

import ironkeeper/json/boundedread as boundedread

from ironkeeper/service/disposition import classifyReceipt,
  DiagnosticOperationName
from ironkeeper/service/jobs import jsCompleted, jsCancelled, jsRefused,
  jsFailed, stateName
from ironkeeper/storage/diagreport import runDiagnosticComposition, toJson,
  evidenceRefOf
from ironkeeper/storage/scsicapability import cdbHex, doMalformed,
  csCommandUnsupported, csObservedSupported, csObservedUnsupported, csUnknown,
  CapabilitySupport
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
from ironkeeper/storage/scsiinfoexc import InformationalExceptionsCanonicalName
from ironkeeper/storage/scsitransport import ScsiResponse, sooCommandRefused,
  sooCompleted
from ironkeeper/service/diagnostic_io import guardedTransport
from ironkeeper/service/diagnostic_executor import runDiagnosticOperation,
  settleExecution, DiagnosticExecution, selectDeviceTransportForWitness,
  nativeTransportEntriesObserved, resetNativeTransportEntriesObserved,
  installSeamFixtureBacking, clearSeamFixtureBackings
from ironkeeper/service/diagnostic_receipt import diagnosticReceipt,
  diagnosticRefusalReceipt, DiagnosticReceiptIdentity
from ironkeeper/service/jobs import JobRecord, pathsOf, publishRecord,
  readTerminal, readProgress, jsAccepted, isTerminal
from ironkeeper/service/worker import runWorker, publishDisposition
from ironkeeper/service/state import ServiceConfig, ServiceState, initState,
  attachJobs, findJob, jobView
from ironkeeper/service/http import route
from ironkeeper/service/rpc import handleRequest
from ironkeeper/service/net import PeerIdentity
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
            "pending_defects,protocol_port," & InformationalExceptionsCanonicalName)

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
  # The advertisement lists every page this fixture device answers. A device
  # that answered a page it never advertised would contradict its own
  # enumeration, and the assessment now counts that contradiction against
  # completeness - so a fixture that claims completeness has to be
  # self-consistent to mean it.
  of "LOG SENSE 0X00/0X00": "0000000a" & "020305060d0e1015182f"
  of "LOG SENSE 0X00/0XFF":
    "40ff0016" & "0200030005000600" & "0d000e001000" & "1500150118002f00"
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

proc partialTransport(): DiagnosticTransport =
  ## A device that answers every question and answers the pending-defect
  ## page without its count parameter. Every command of the plan is issued,
  ## so the execution can complete; one measurement is absent, so the
  ## evidence of that execution is partial.
  result = proc (built: BuiltCommand, commandText: string): ScsiResponse
      {.closure, gcsafe.} =
    if commandText.toUpperAscii == "LOG SENSE 0X15/0X01":
      bodyResponse("5501" & "0008" & "0001" & "00" & "04" & "00000000",
                   built.transferLength)
    else:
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

  # AC12/AC13: the terminal receipt is built by the production builder from a
  # real execution, and the incumbent classifier decides its disposition.
  # Nothing below assembles a receipt by hand: a hand-built document would
  # prove only that the test agrees with itself.
  let identity = DiagnosticReceiptIdentity(operation: DiagnosticOperationName,
                                           jobId: "job-20261213T000000Z-0002",
                                           subject: "8:16",
                                           registration: "SYNTH0000000000000001",
                                           campaign: "witness")

  # A cancellation observed before the third question: two commands were
  # issued, and the execution is cancelled rather than completed.
  var observedCancellations = 0
  let cancelling = newOperationGuard(
    authoritative(100),
    proc (): bool =
      inc observedCancellations
      observedCancellations > 2,
    proc (): int = 600000,
    QuestionTimeoutMs)
  let cancelledActions = AskedLog(texts: @[])
  let cancelledReport = runDiagnosticComposition(
    guardedTransport(answeringTransport(cancelledActions), cancelling),
    DeviceRecord(), plan, "2026-12-13T00:00:00Z", tickingClock())
  var cancelledExecution: DiagnosticExecution
  settleExecution(cancelledExecution, cancelling, plan, cancelledReport)
  let cancelledReceipt = diagnosticReceipt(cancelledExecution, identity)
  t.checkEq("the cancelled execution asked the two questions it was allowed",
            cancelledReceipt["execution"]["questions_asked"].getInt, 2)
  t.checkEq("the cancelled execution reached the device twice",
            cancelledActions.texts.len, 2)
  t.checkEq("an observed cancellation is a cancelled execution",
            classifyReceipt(cancelledReceipt).state, jsCancelled)
  t.checkEq("the cancelled receipt names the cancellation",
            cancelledReceipt["execution"]["stop"].getStr, "gsCancelled")
  t.check("the cancelled receipt states that the roster was not exhausted",
          not cancelledReceipt["execution"]["roster_exhausted"].getBool)
  t.checkEq("the cancelled receipt keeps the identity of the job",
            cancelledReceipt["job_id"].getStr, identity.jobId)

  # AC13: the roster is exhausted and the evidence is partial. The
  # pending-defect page answers without its count, so a measurement is
  # missing, but every question of the plan was asked: the execution
  # completed and the evidence did not.
  let partialOnly = partialTransport()
  let completed = newOperationGuard(
    authoritative(100), neverCancelled, proc (): int = 600000,
    QuestionTimeoutMs)
  let completedReport = runDiagnosticComposition(
    guardedTransport(partialOnly, completed), DeviceRecord(), plan,
    "2026-12-13T00:00:00Z", tickingClock())
  var completedExecution: DiagnosticExecution
  settleExecution(completedExecution, completed, plan, completedReport)
  let completedReceipt = diagnosticReceipt(completedExecution, identity)
  t.checkEq("the exhausted roster left the evidence partial",
            completedReceipt["assessment"]["completeness"].getStr, "partial")
  t.check("the receipt states that the roster was exhausted",
          completedReceipt["execution"]["roster_exhausted"].getBool)
  t.checkEq("a completed execution with partial diagnostic evidence remains " &
            "completed", classifyReceipt(completedReceipt).state, jsCompleted)
  t.checkContains("the classification names the diagnostic completeness",
                  classifyReceipt(completedReceipt).reason, "partial")

  # The same partial evidence, with the authority withdrawn after the fourth
  # question: the execution did not exhaust its roster, so it did not
  # complete - and the reason it stopped is its own.
  let withdrawnGuard = newOperationGuard(
    authoritative(4), neverCancelled, proc (): int = 600000,
    QuestionTimeoutMs)
  let interruptedReport = runDiagnosticComposition(
    guardedTransport(partialTransport(), withdrawnGuard), DeviceRecord(), plan,
    "2026-12-13T00:00:00Z", tickingClock())
  var interruptedExecution: DiagnosticExecution
  settleExecution(interruptedExecution, withdrawnGuard, plan, interruptedReport)
  let interruptedReceipt = diagnosticReceipt(interruptedExecution, identity)
  t.checkEq("the interrupted execution asked only what it was permitted",
            interruptedReceipt["execution"]["questions_asked"].getInt, 4)
  t.checkEq("the interrupted execution did not exhaust its roster",
            interruptedReceipt["execution"]["stop"].getStr,
            "gsAuthorityWithdrawn")
  t.checkContains("the interruption keeps its exact reason",
                  interruptedReceipt["execution"]["stop_reason"].getStr,
                  "no longer covers the device")
  t.checkEq("an interrupted execution with partial evidence is not completed",
            classifyReceipt(interruptedReceipt).state, jsFailed)
  t.checkContains("the failed execution preserves its evidence",
                  interruptedReceipt["execution"]["completeness"].getStr,
                  "partial")

  # An operation whose maintenance window cannot cover one command issued
  # nothing at all, and an execution that issued no command is not a
  # completion.
  let noWindow = newOperationGuard(
    authoritative(100), neverCancelled, proc (): int = 0, QuestionTimeoutMs)
  let nothingReport = runDiagnosticComposition(
    guardedTransport(partialTransport(), noWindow), DeviceRecord(), plan,
    "2026-12-13T00:00:00Z", tickingClock())
  var nothingExecution: DiagnosticExecution
  settleExecution(nothingExecution, noWindow, plan, nothingReport)
  let nothingReceipt = diagnosticReceipt(nothingExecution, identity)
  t.checkEq("an execution that issued no command asked nothing",
            nothingReceipt["execution"]["questions_asked"].getInt, 0)
  t.checkEq("an execution that issued no command did not complete",
            classifyReceipt(nothingReceipt).state, jsFailed)

  # A receipt may state the requested operation and job while the observed
  # identity was never established. The observed fields are omitted rather
  # than filled with the requested values, and the empty report is not turned
  # into a successful completion.
  var unavailableExecution: DiagnosticExecution
  let unavailableIdentity = DiagnosticReceiptIdentity(
    operation: DiagnosticOperationName, jobId: "job-20261213T000000Z-0004")
  let unavailableReceipt = diagnosticReceipt(unavailableExecution,
                                             unavailableIdentity)
  t.checkEq("a receipt without observed identity still names the operation",
            unavailableReceipt["operation"].getStr, DiagnosticOperationName)
  t.checkEq("a receipt without observed identity still names the job",
            unavailableReceipt["job_id"].getStr, unavailableIdentity.jobId)
  t.check("a receipt without observed identity omits the observed subject",
          not unavailableReceipt.hasKey("subject_identity"))
  t.check("a receipt without observed identity omits the observed " &
          "registration", not unavailableReceipt.hasKey("registration"))
  t.check("a receipt without observed identity omits the campaign",
          not unavailableReceipt.hasKey("campaign_id"))
  t.checkEq("an execution with no report is not a successful completion",
            classifyReceipt(unavailableReceipt).state, jsFailed)

  # AC16: the served document is the published document, and it keeps the
  # diagnostic evidence. The published document here is the one the
  # production builder produced for a completed execution whose device
  # answered every page in full.
  let fullGuard = newOperationGuard(
    authoritative(100), neverCancelled, proc (): int = 600000,
    QuestionTimeoutMs)
  let fullReport = runDiagnosticComposition(
    guardedTransport(answeringTransport(AskedLog(texts: @[])), fullGuard),
    DeviceRecord(), plan, "2026-12-13T00:00:00Z", tickingClock())
  var fullExecution: DiagnosticExecution
  settleExecution(fullExecution, fullGuard, plan, fullReport)
  let served = parseJson($(diagnosticReceipt(fullExecution, identity)))
  t.checkEq("the served document keeps every command evidence row",
            served["command_evidence"].len, plan.questions.len)
  t.check("the served document keeps its observations",
          served["observations"].len > 0)
  t.checkEq("the served document keeps its decoded pending defects",
            served["pending_defects"]["count"].getStr, "0")
  t.checkEq("the served document classifies as a completion",
            classifyReceipt(served).state, jsCompleted)

  # AC15/F02: an admission refusal is a durable statement about a *named*
  # operation, and it keeps the authority's reasons as separate statements
  # rather than a joined sentence.
  let remaining = 600000
  let context = GuardContext(
    intent: OperationIntent(operation: opSasDiagnostics,
                            policyVersion: policyVersionOf(opSasDiagnostics)),
    path: "/dev/null")
  let refusedExecution = runDiagnosticOperation(context, DeviceRecord(),
    "2026-01-01T00:00:00Z", proc (): int = remaining)
  t.check("the admission authority refuses the unauthorised operation",
          refusedExecution.admissionRefused)
  t.check("the refusal keeps the authority's reasons as a list",
          refusedExecution.reasons.len > 0)
  t.checkContains("the refusal names the first reason",
                  refusedExecution.refused, refusedExecution.reasons[0])
  t.checkEq("no command is issued by a refused admission",
            refusedExecution.questionsAsked, 0)
  let refusedReceipt = diagnosticReceipt(refusedExecution, identity)
  t.checkEq("an admission refusal is a refused execution",
            classifyReceipt(refusedReceipt).state, jsRefused)
  t.checkEq("the refusal names the operation it refused",
            refusedReceipt["operation"].getStr, DiagnosticOperationName)
  t.checkEq("the refusal names the job it belongs to",
            refusedReceipt["job_id"].getStr, identity.jobId)
  t.checkEq("the refusal keeps the subject identity it established",
            refusedReceipt["subject_identity"].getStr, identity.subject)
  t.checkEq("the refusal keeps its reasons as a list, not a sentence",
            refusedReceipt["admission"]["reasons"].len,
            refusedExecution.reasons.len)
  t.checkEq("the refusal states the provider rows the boundary observed",
            refusedReceipt["admission"]["provider_rows"].len,
            refusedExecution.providerRows.len)
  # A boundary that refused before it observed any provider states that it
  # preserved none, rather than claiming an evidence table it never had.
  t.check("the refusal does not claim provider evidence it lacks",
          refusedReceipt["admission"]["preserved"].getBool ==
            (refusedExecution.providerRows.len > 0))
  # A refusal before diagnostic execution established no report, so the receipt
  # is a versioned refusal document and not a serialised zero-value report. The
  # distinction is the whole point: `schema_version` 0 with an all-zero
  # assessment would read as a completed diagnostic that found nothing.
  t.checkEq("a refusal receipt is a versioned document",
            refusedReceipt["schema_version"].getInt, 1)
  t.check("a refusal receipt publishes no report observations",
          not refusedReceipt.hasKey("observations"))
  t.check("a refusal receipt publishes no report assessment",
          not refusedReceipt.hasKey("assessment"))
  t.check("a refusal receipt publishes no report capabilities",
          not refusedReceipt.hasKey("capabilities"))
  t.check("a refusal receipt states the roster it planned",
          refusedReceipt["execution"]["planned_questions"].getInt > 0)
  t.checkEq("a refusal receipt issued no command",
            refusedReceipt["execution"]["questions_asked"].getInt, 0)
  # The refusal never reached the per-command guard, so there is no guard
  # decision to state - and in particular the guard's default `gsAuthorised`
  # ("the question may be asked") must not be published as if it were an
  # established successful decision. The absence of a decision is published as
  # an absent field, never as a sentinel that reads as permission.
  t.check("a refusal receipt states no guard decision it never took",
          not refusedReceipt["execution"].hasKey("stop"))
  t.check("a refusal receipt never publishes the guard's authorised default",
          not (refusedReceipt["execution"].hasKey("stop") and
               refusedReceipt["execution"]["stop"].getStr == $gsAuthorised))
  t.checkEq("a refusal receipt is not a completion",
            refusedReceipt["execution"]["state"].getStr, "refused")
  t.check("a refusal receipt states the admission refusal it did take",
          refusedReceipt["execution"]["admission_refused"].getBool)
  t.check("a refusal receipt is classified as a refusal by the incumbent",
          classifyReceipt(refusedReceipt).state == jsRefused)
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
  # ---- three manifests, one dispatch each --------------------------------
  #
  # Every manifest below is refused before any device is resolved and before
  # any surface option is built, and every refusal must leave one durable
  # statement naming the operation and the job.
  proc dispatch(suffix, manifestText: string): JsonNode =
    let jobId = "job-20261213T000000Z-" & suffix
    let jobPaths = pathsOf(stateDirectory, jobId)
    createDir(jobPaths.root)
    var jobRecord = JobRecord(jobId: jobId, state: jsAccepted)
    jobRecord.operation = "sas_diagnostics"
    jobRecord.profile = "sas-used-v1"
    jobRecord.supervisor = "ironkeeper-service"
    jobRecord.createdAt = "2026-12-13T00:00:00Z"
    jobRecord.updatedAt = jobRecord.createdAt
    doAssert publishRecord(stateDirectory, jobRecord)
    writeFile(jobPaths.manifest, manifestText)
    discard runWorker(jobPaths.root)
    let receipt = readTerminal(stateDirectory, jobId)
    if receipt.ok: receipt.node else: newJObject()

  # An explicit false authorisation: the diagnostic dispatch refuses it at its
  # own branch.
  let refusedFalse = dispatch("0001",
    "{\"schema_version\":1,\"subject\":\"8:16\"," &
    "\"registration\":\"SYNTH0000000000000011\",\"campaign_id\":\"witness\"," &
    "\"authorized\":\"false\"}\n")
  t.check("the dispatch published a terminal receipt for the false " &
          "authorisation", refusedFalse.len > 0)
  t.checkEq("the dispatch took the diagnostic branch",
            refusedFalse{"operation"}.getStr, "sas_diagnostics")
  t.checkContains("the refusal is the diagnostic one",
                  refusedFalse{"error"}.getStr, "diagnostic operation")
  t.checkEq("the refusal names the job it belongs to",
            refusedFalse{"job_id"}.getStr, "job-20261213T000000Z-0001")
  t.checkEq("the refusal keeps the subject the manifest established",
            refusedFalse{"subject_identity"}.getStr, "8:16")
  t.check("no surface attestation was published",
          not refusedFalse.hasKey("attestation"))
  t.check("the receipt is not a surface-read receipt",
          not refusedFalse.hasKey("surface"))
  t.checkEq("the refusal is classified as a refused execution",
            classifyReceipt(refusedFalse).state, jsRefused)

  # An absent authorisation field. The manifest names its subject and its
  # registration, so those are established and stated; the missing field is
  # a refusal, not an exception and not an implicit permission.
  let refusedAbsent = dispatch("0002",
    "{\"schema_version\":1,\"subject\":\"8:16\"," &
    "\"registration\":\"SYNTH0000000000000011\",\"campaign_id\":\"witness\"}\n")
  t.check("the dispatch published a terminal receipt for the absent " &
          "authorisation", refusedAbsent.len > 0)
  t.checkEq("the absent authorisation refuses the operation",
            classifyReceipt(refusedAbsent).state, jsRefused)
  t.checkEq("the absent authorisation keeps the subject it established",
            refusedAbsent{"subject_identity"}.getStr, "8:16")
  t.checkEq("the absent authorisation keeps the registration it established",
            refusedAbsent{"registration"}.getStr, "SYNTH0000000000000011")
  t.checkContains("the refusal names the missing authorisation",
                  refusedAbsent{"error"}.getStr, "authorisation")

  # A manifest that is not a manifest at all.
  let refusedMalformed = dispatch("0003", "{not a manifest\n")
  t.check("the malformed manifest produced a durable refusal",
          refusedMalformed.len > 0)
  t.checkEq("the malformed manifest is refused",
            classifyReceipt(refusedMalformed).state, jsRefused)
  t.checkEq("the malformed manifest refusal names the operation",
            refusedMalformed{"operation"}.getStr, "sas_diagnostics")
  t.checkEq("the malformed manifest refusal names the job",
            refusedMalformed{"job_id"}.getStr, "job-20261213T000000Z-0003")
  t.checkContains("the malformed manifest refusal says it was not readable",
                  refusedMalformed{"error"}.getStr, "not readable")

  let progress = readProgress(stateDirectory, "job-20261213T000000Z-0001")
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

proc pageBodyWithoutTemperature(text: string): string =
  ## The golden body of one planned page, with the temperature page left out
  ## of both enumerations.
  ##
  ## A device that rejects a page is consistent with itself only when it does
  ## not also advertise that page. The rejection witnesses use this fixture so
  ## that the state they measure is the rejection itself rather than the
  ## contradiction an over-advertising fixture would create.
  case text.toUpperAscii
  of "LOG SENSE 0X00/0X00": "00000009" & "020305060e1015182f"
  of "LOG SENSE 0X00/0XFF":
    "40ff0014" & "0200030005000600" & "0e0010001500150118002f00"
  else: pageBody(text)

proc pageRejectedAt(asc, ascq, cdbByte: int): ScsiResponse =
  ## A device rejection whose current fixed-format sense carries an explicit
  ## field pointer at the named CDB byte.
  ##
  ## Byte 15 carries the sense-key-specific flags - SKSV, C/D (a command
  ## field), BPV and a bit pointer that names page-code bit 3 - and bytes
  ## 16-17 carry the CDB byte the device refused, big-endian. The pointer is
  ## the difference between "the page field of this command is invalid" and
  ## "some field of this command is invalid", and the witnesses below
  ## measure exactly that.
  ScsiResponse(outcome: sooDeviceRejected, ioctlOk: true, scsiStatus: 0x02,
               hostStatus: HostStatusOk, driverStatus: DriverStatusOk,
               residual: 0, requestedLength: 1024, availableLength: -1,
               sense: interpretSense(bytesOf("700005000000000a" & "00000000" &
                 int(asc).toHex(2) & int(ascq).toHex(2) & "00" & "cb" & "00" &
                 int(cdbByte).toHex(2))))

proc evidenceIdIn(field: string): string =
  ## The `cmd-N` identity an observation's source field names, or `""`.
  let start = field.find("cmd-")
  if start < 0:
    return ""
  var stop = start + 4
  while stop < field.len and field[stop] in {'0' .. '9'}:
    inc stop
  if stop == start + 4:
    return ""
  field[start ..< stop]

proc rejectedTemperature(transport: DiagnosticTransport): CapabilitySupport =
  ## The support state a composition established for the temperature page.
  let report = runDiagnosticComposition(transport, DeviceRecord(),
                                        planQuestions(),
                                        "2026-12-13T00:00:00Z", tickingClock())
  result = csUnknown
  for record in report.capabilities:
    if record.page.pageCode == 0x0d and record.page.subpageCode == 0x00:
      result = record.support

proc capabilityWitnesses(): int =
  ## F03/F05: the unsupported-page inference and the truthfulness of the
  ## serialized document, measured through the production composition.
  var t = newTestSuite("service-diagnostic/capability")
  let plan = planQuestions()
  const instant = "2026-12-13T00:00:00Z"

  # ILLEGAL REQUEST / INVALID FIELD IN CDB with a field pointer at CDB byte 2
  # names the page code field, and that is a statement about the page.
  let pageField = proc (built: BuiltCommand, commandText: string): ScsiResponse
      {.closure, gcsafe.} =
    if commandText.toUpperAscii == "LOG SENSE 0X0D/0X00":
      pageRejectedAt(0x24, 0x00, 0x02)
    else:
      bodyResponse(pageBodyWithoutTemperature(commandText), built.transferLength)
  let specific = runDiagnosticComposition(pageField, DeviceRecord(), plan,
                                          instant, tickingClock())
  var specificSupport = csUnknown
  var specificField = ""
  for record in specific.capabilities:
    if record.page.pageCode == 0x0d and record.page.subpageCode == 0x00:
      specificSupport = record.support
      specificField = record.fieldRejected
  t.checkEq("a field pointer at the page field establishes an unsupported page",
            specificSupport, csObservedUnsupported)
  t.checkEq("the rejection records the field it named", specificField,
            "page code")
  t.checkEq("the page rejection is counted as an unsupported page",
            specific.assessment.unsupportedPages, 1)

  # The same additional sense code with no field pointer says only that some
  # field was refused. It establishes nothing about the page.
  let generic = proc (built: BuiltCommand, commandText: string): ScsiResponse
      {.closure, gcsafe.} =
    if commandText.toUpperAscii == "LOG SENSE 0X0D/0X00":
      pageRejected(0x24)
    else:
      bodyResponse(pageBodyWithoutTemperature(commandText), built.transferLength)
  let indeterminate = runDiagnosticComposition(generic, DeviceRecord(), plan,
                                               instant, tickingClock())
  var genericSupport = csObservedSupported
  var genericField = "unset"
  for record in indeterminate.capabilities:
    if record.page.pageCode == 0x0d and record.page.subpageCode == 0x00:
      genericSupport = record.support
      genericField = record.fieldRejected
  t.checkEq("an invalid-field response with no pointer establishes nothing",
            genericSupport, csUnknown)
  t.checkEq("an indeterminate rejection names no rejected field", genericField,
            "")
  t.checkEq("an indeterminate rejection is not counted as an unsupported page",
            indeterminate.assessment.unsupportedPages, 0)
  var serializedField = ""
  for capability in toJson(indeterminate)["capabilities"]:
    if capability["page"].getStr == "0x0d/0x00" and
       capability.hasKey("field_rejected"):
      serializedField = capability["field_rejected"].getStr
  t.checkEq("the serialized indeterminate rejection claims no rejected field",
            serializedField, "")

  # A pointer at another CDB byte names a field that is not the page.
  let elsewhere = proc (built: BuiltCommand, commandText: string): ScsiResponse
      {.closure, gcsafe.} =
    if commandText.toUpperAscii == "LOG SENSE 0X0D/0X00":
      pageRejectedAt(0x24, 0x00, 0x07)
    else:
      bodyResponse(pageBodyWithoutTemperature(commandText), built.transferLength)
  t.checkEq("a pointer at another CDB byte does not establish an unsupported " &
            "page", rejectedTemperature(elsewhere), csUnknown)

  # A malformed enumeration withholds complete evidence without discarding
  # the measurements that were really taken.
  let malformedEnumeration = proc (built: BuiltCommand,
                                   commandText: string): ScsiResponse
      {.closure, gcsafe.} =
    if commandText.toUpperAscii == "LOG SENSE 0X00/0X00":
      bodyResponse("01000003" & "020305", built.transferLength)
    else:
      bodyResponse(pageBody(commandText), built.transferLength)
  let malformed = runDiagnosticComposition(malformedEnumeration,
                                           DeviceRecord(), plan, instant,
                                           tickingClock())
  t.checkNe("a malformed enumeration never establishes complete evidence",
            malformed.assessment.completeness, "complete")
  t.checkEq("the malformed enumeration is accounted for in the assessment",
            malformed.assessment.enumerationProblems, 1)
  t.check("the independent measurement survives the malformed enumeration",
          malformed.temperature.current.present)
  var temperatureObserved = false
  for observation in malformed.observations:
    if observation.name == "scsi.temperature_current" and
       observation.status == osObserved:
      temperatureObserved = true
  t.check("the surviving measurement is still published as observed",
          temperatureObserved)

  # ---- traceability and command instants on a fully answered operation ----
  let document = toJson(runDiagnosticComposition(
    answeringTransport(AskedLog(texts: @[])), DeviceRecord(), plan, instant,
    tickingClock()))
  var unboundCapability = ""
  for capability in document["capabilities"]:
    let id = capability["evidence_id"].getStr
    var known = false
    for row in document["command_evidence"]:
      if row["id"].getStr == id:
        known = true
    if id.len == 0 or not known:
      unboundCapability = capability["page"].getStr
  t.checkEq("every serialized capability names its command evidence",
            unboundCapability, "")
  var mismatched = ""
  for observation in document["observations"]:
    let id = evidenceIdIn(observation["source_field"].getStr)
    var stamp = ""
    for row in document["command_evidence"]:
      if row["id"].getStr == id:
        stamp = row["timestamp"].getStr
    if id.len == 0 or stamp.len == 0 or
       observation["collected_at"].getStr != stamp:
      mismatched = observation["name"].getStr
  t.checkEq("every observation carries the instant of its own command",
            mismatched, "")

  # ---- the background-event lifetime reference ----------------------------
  let withEvent = proc (built: BuiltCommand, commandText: string): ScsiResponse
      {.closure, gcsafe.} =
    if commandText.toUpperAscii == "LOG SENSE 0X15/0X00":
      bodyResponse("1500" & "0028" & "0000" & "00" & "0c" & "00000e10" & "00" &
                   "00" & "0001" & "ffff" & "0000" & "0100" & "00" & "14" &
                   "00000e11" & "00" & "00" & "00" & "0000000000" &
                   "0000000000000000", built.transferLength)
    else:
      bodyResponse(pageBody(commandText), built.transferLength)
  let scanDocument = toJson(runDiagnosticComposition(
    withEvent, DeviceRecord(), plan, instant, tickingClock()))
  let scanEvents = scanDocument["background_scan"]["events"]
  t.checkEq("the background scan event is serialized", scanEvents.len, 1)
  let scanEvent = scanEvents[0]
  t.checkEq("the background scan event keeps its lifetime reference",
            scanEvent["accumulated_power_on_minutes"].getStr, "3601")
  t.finish()

proc receiptBoundaryWitnesses(): int =
  ## The production receipt, through the actual registry, the actual control
  ## plane and the actual read-only endpoint.
  ##
  ## Nothing here re-serializes the document to imitate a boundary: the
  ## receipt is published by the incumbent publisher, read back by the
  ## registry the service restarts from, requested over the JSON-RPC handler
  ## the socket uses, and fetched from the HTTP route the dashboard calls.
  var t = newTestSuite("service-diagnostic/receipt")
  let plan = planQuestions()
  let directory = uniqueTempDir("irk-diag-receipt")
  defer: removeDir(directory)
  createDir(directory / "jobs")
  const JobId = "job-20261213T000000Z-0100"
  let paths = pathsOf(directory, JobId)
  createDir(paths.root)
  var record = JobRecord(jobId: JobId, state: jsAccepted)
  record.operation = "sas_diagnostics"
  record.profile = "sas-used-v1"
  record.supervisor = "ironkeeper-service"
  record.createdAt = "2026-12-13T00:00:00Z"
  record.updatedAt = record.createdAt
  doAssert publishRecord(directory, record)

  # ---- a settled diagnostic execution -------------------------------------
  let identity = DiagnosticReceiptIdentity(operation: DiagnosticOperationName,
                                           jobId: JobId, subject: "8:16",
                                           registration: "SYNTH0000000000000003",
                                           campaign: "witness")
  let guard = newOperationGuard(authoritative(100), neverCancelled,
                                proc (): int = 600000, QuestionTimeoutMs)
  let report = runDiagnosticComposition(
    guardedTransport(answeringTransport(AskedLog(texts: @[])), guard),
    DeviceRecord(), plan, "2026-12-13T00:00:00Z", tickingClock())
  var execution: DiagnosticExecution
  settleExecution(execution, guard, plan, report)
  let receipt = diagnosticReceipt(execution, identity)
  let classification = classifyReceipt(receipt)
  t.checkEq("the receipt of the settled execution is a completion",
            classification.state, jsCompleted)
  t.check("the production publisher accepted the diagnostic receipt",
          publishDisposition(directory, JobId, receipt, classification.state,
                             classification.reason))
  let stored = readTerminal(directory, JobId)
  t.check("the diagnostic receipt is durable", stored.ok)

  # ---- the service restart and the registry reconciliation ----------------
  #
  # `initState` plus `attachJobs` is what a restarted service does: it reads
  # the registry from the durable directory and reconciles every job with its
  # receipt. Nothing is re-executed: the receipt on disk is the same object
  # afterwards, byte for byte, and the job stays terminal.
  var state = initState(ServiceConfig(stateDirectory: directory))
  attachJobs(state)
  let found = state.findJob(JobId)
  t.check("the restarted registry knows the diagnostic job", found.ok)
  t.check("the restarted registry keeps the job terminal",
          isTerminal(found.record.state))
  let view = state.jobView(found.record)
  t.checkEq("the restarted registry reconciles the receipt disposition",
            view["terminal"]["execution"]["disposition"].getStr,
            stateName(jsCompleted))
  t.checkContains("the restarted registry keeps the diagnostic reason",
                  view["terminal"]["execution"]["reason"].getStr,
                  "diagnostic")
  let reconciled = readTerminal(directory, JobId)
  t.check("the restart did not replay or rewrite the receipt",
          reconciled.ok and reconciled.node == stored.node)

  # ---- the control plane --------------------------------------------------
  var request = newJObject()
  request["jsonrpc"] = newJString("2.0")
  request["id"] = newJInt(17)
  request["method"] = newJString("attestation.report")
  var params = newJObject()
  params["job_id"] = newJString(JobId)
  request["params"] = params
  let answered = handleRequest(state, $request,
                               PeerIdentity(available: true, uid: 0))
  let document = parseJson(answered.body)
  t.check("the control plane returned a result and no error",
          not document.hasKey("error"))
  t.checkEq("the control plane returns the diagnostic report",
            document["result"]["operation"].getStr, DiagnosticOperationName)
  t.checkEq("the control plane keeps every command evidence row",
            document["result"]["command_evidence"].len, plan.questions.len)
  t.checkEq("the control plane keeps the execution state",
            document["result"]["execution"]["state"].getStr, "completed")
  t.check("the control plane keeps the diagnostic observations",
          document["result"]["observations"].len > 0)

  # ---- the read-only HTTP endpoint ---------------------------------------
  let served = route(state, "/api/v1/jobs/" & JobId)
  t.checkEq("the receipt endpoint answers 200", served.status, 200)
  let page = parseJson(served.body)
  t.checkEq("the receipt endpoint names the diagnostic operation",
            page["operation"].getStr, DiagnosticOperationName)
  t.checkEq("the receipt endpoint returns the report with its command evidence",
            page["terminal"]["diagnostic_report"]["command_evidence"].len,
            plan.questions.len)
  var evidenceIds = true
  for row in page["terminal"]["diagnostic_report"]["command_evidence"]:
    if row["cdb"].getStr.len == 0 or row["raw_hex"].getStr.len == 0:
      evidenceIds = false
  t.check("the receipt endpoint keeps the command bytes of every row",
          evidenceIds)
  t.checkEq("the receipt endpoint keeps the diagnostic assessment",
            page["terminal"]["diagnostic_report"]["assessment"]["completeness"]
              .getStr, "complete")
  t.finish()

proc transportContainmentWitnesses(): int =
  ## W2 (A08/A09): synthetic diagnostic fixture mode has no path to native
  ## SG_IO, and every malformed fixture input fails closed.
  ##
  ## Every negative drives the **production transport selection**
  ## (`selectDeviceTransportForWitness` -> `deviceTransport`) and then the
  ## transport it returns. The forbidden boundary is observed directly: the
  ## native SG_IO closure increments a probe when it is entered, and every
  ## synthetic-mode witness asserts the probe stayed at zero. The probe's power
  ## is shown by the final control, which turns synthetic mode off and observes
  ## the probe firing.
  var t = newTestSuite("service-diagnostic/transport")
  let plan = planQuestions()
  let first = plan.questions[0].built
  let allocation = transferLength(first)
  let commandText = "LOG SENSE 0X00/0X00"

  const EnvNames = ["IRONKEEPER_STATE_ROOT", "IRONKEEPER_FIXTURE_AUTHORITY",
                    "IRONKEEPER_TEST_DIAGNOSTIC_TRANSPORT",
                    "IRONKEEPER_TEST_DIAGNOSTIC_JOURNAL",
                    "IRONKEEPER_TEST_DIAGNOSTIC_DELAY_MS"]
  var saved: seq[string] = @[]
  for name in EnvNames:
    saved.add(if existsEnv(name): getEnv(name) else: "\x00")
  defer:
    for index, name in EnvNames:
      if saved[index] == "\x00":
        delEnv(name)
      else:
        putEnv(name, saved[index])

  let root = uniqueTempDir("irk-diag-transport")
  defer: removeDir(root)
  let journal = root / "journal.log"
  let docPath = root / "transport.json"
  let context = GuardContext(subject: "7:8", registration: "18")

  proc clearEnv() =
    for name in EnvNames:
      delEnv(name)

  proc setFixture(doc, jrn, delay, authority: string) =
    clearEnv()
    putEnv("IRONKEEPER_STATE_ROOT", root)
    if doc.len > 0:
      putEnv("IRONKEEPER_TEST_DIAGNOSTIC_TRANSPORT", doc)
    if jrn.len > 0:
      putEnv("IRONKEEPER_TEST_DIAGNOSTIC_JOURNAL", jrn)
    if delay.len > 0:
      putEnv("IRONKEEPER_TEST_DIAGNOSTIC_DELAY_MS", delay)
    putEnv("IRONKEEPER_FIXTURE_AUTHORITY", authority)

  proc writeDoc(target, subject, registration, body: string) =
    var responses = newJObject()
    responses[commandText] = %body
    let document = %*{"subject": subject, "registration": registration}
    document["responses"] = responses
    writeFile(target, $document)

  proc observe(): ScsiResponse =
    resetNativeTransportEntriesObserved()
    let transport = selectDeviceTransportForWitness(context, -1)
    transport(first, commandText)

  # --- positive: a well-formed fixture answers, native transport not entered.
  setFixture(docPath, journal, "", "loop8")
  writeDoc(docPath, "7:8", "18", "00000000")
  let good = observe()
  t.checkEq("a well-formed fixture answers the command", good.outcome,
            sooCompleted)
  t.checkEq("the well-formed fixture reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.check("the journal recorded the issued command",
          fileExists(journal) and readFile(journal).strip == commandText)

  # --- missing fixture configuration: the mode is on, the document is absent.
  setFixture("", journal, "", "loop8")
  let missing = observe()
  t.checkEq("a missing fixture document is refused", missing.outcome,
            sooCommandRefused)
  t.checkEq("the missing fixture reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the refusal says there is no document", missing.detail,
                  "no document")

  # --- wrong fixture subject.
  setFixture(docPath, journal, "", "loop8")
  writeDoc(docPath, "7:9", "18", "00000000")
  let wrongSubject = observe()
  t.checkEq("a wrong fixture subject is refused", wrongSubject.outcome,
            sooCommandRefused)
  t.checkEq("the wrong subject reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the refusal names the subject binding", wrongSubject.detail,
                  "not authorised for subject")

  # --- wrong registration.
  setFixture(docPath, journal, "", "loop8")
  writeDoc(docPath, "7:8", "19", "00000000")
  let wrongRegistration = observe()
  t.checkEq("a wrong fixture registration is refused",
            wrongRegistration.outcome, sooCommandRefused)
  t.checkEq("the wrong registration reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the refusal names the registration binding",
                  wrongRegistration.detail, "not authorised for subject")

  # --- path escape: a symlink out of the state root is refused.
  let outsideRoot = uniqueTempDir("irk-diag-transport-outside")
  defer: removeDir(outsideRoot)
  let outsideDoc = outsideRoot / "transport.json"
  writeDoc(outsideDoc, "7:8", "18", "00000000")
  let linkPath = root / "link.json"
  removeFile(linkPath)
  createSymlink(outsideDoc, linkPath)
  setFixture(linkPath, journal, "", "loop8")
  let escape = observe()
  t.checkEq("a document symlinked out of the state root is refused",
            escape.outcome, sooCommandRefused)
  t.checkEq("the path escape reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the refusal names the state-root containment", escape.detail,
                  "outside the worker state root")

  # --- malformed response document: a complete object is required.
  setFixture(docPath, journal, "", "loop8")
  writeFile(docPath, "{\"subject\":\"7:8\",\"registration\":\"18\"}\n")
  let malformed = observe()
  t.checkEq("a malformed fixture document is refused", malformed.outcome,
            sooCommandRefused)
  t.checkEq("the malformed document reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the refusal says the document is incomplete", malformed.detail,
                  "incomplete")

  # --- malformed hexadecimal literal.
  setFixture(docPath, journal, "", "loop8")
  writeDoc(docPath, "7:8", "18", "zzzz")
  let badHex = observe()
  t.checkEq("a malformed hexadecimal literal is refused", badHex.outcome,
            sooCommandRefused)
  t.checkEq("the malformed literal reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the refusal says the literal is not hexadecimal",
                  badHex.detail, "not hexadecimal data")

  # --- oversized response: larger than the validated command allocation.
  setFixture(docPath, journal, "", "loop8")
  writeDoc(docPath, "7:8", "18", repeat("00", allocation + 1))
  let oversized = observe()
  t.checkEq("an oversized response is refused", oversized.outcome,
            sooCommandRefused)
  t.checkEq("the oversized response reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the refusal says the response exceeds the allocation",
                  oversized.detail, "exceeds the validated command allocation")

  # --- excessive delay: above the enforced maximum.
  setFixture(docPath, journal, "6000", "loop8")
  writeDoc(docPath, "7:8", "18", "00000000")
  let slowDelay = observe()
  t.checkEq("an excessive configured delay is refused", slowDelay.outcome,
            sooCommandRefused)
  t.checkEq("the excessive delay reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the refusal says the delay exceeds the bound",
                  slowDelay.detail, "delay exceeds the transport bound")

  # --- missing journal: a command journal is required.
  setFixture(docPath, "", "", "loop8")
  writeDoc(docPath, "7:8", "18", "00000000")
  let noJournal = observe()
  t.checkEq("a missing journal is refused", noJournal.outcome,
            sooCommandRefused)
  t.checkEq("the missing journal reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the refusal says there is no command journal",
                  noJournal.detail, "no command journal")

  # --- unwritable journal: the journal's parent is a regular file, so the
  # containment check still resolves a path inside the state root while the
  # journal itself cannot be created. This is a deterministic writability
  # refusal that does not depend on the uid the suite happens to run under.
  let notADirectory = root / "not-a-directory"
  writeFile(notADirectory, "this path is a file, not a directory\n")
  let journalUnderFile = notADirectory / "journal.log"
  setFixture(docPath, journalUnderFile, "", "loop8")
  writeDoc(docPath, "7:8", "18", "00000000")
  let unwritable = observe()
  t.checkEq("an unwritable journal is refused", unwritable.outcome,
            sooCommandRefused)
  t.checkEq("the unwritable journal reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the refusal says the journal is not writable",
                  unwritable.detail, "journal is not writable")

  # --- no successful response when evidence publication fails at command time.
  # The journal is a valid regular file when the transport is **constructed**, and
  # it is replaced by a directory after that validation. The construction-time
  # checks therefore pass and the per-command append is what fails, so the command
  # is refused rather than reported as answered with an unrecorded issue.
  let journalSwapped = root / "journal-swapped.log"
  removeDir(journalSwapped)
  removeFile(journalSwapped)
  writeFile(journalSwapped, "")
  setFixture(docPath, journalSwapped, "", "loop8")
  writeDoc(docPath, "7:8", "18", "00000000")
  resetNativeTransportEntriesObserved()
  let swappedTransport = selectDeviceTransportForWitness(context, -1)
  removeFile(journalSwapped)
  createDir(journalSwapped)
  let publishFailed = swappedTransport(first, commandText)
  t.checkEq("a command whose journal cannot be published is refused",
            publishFailed.outcome, sooCommandRefused)
  t.checkEq("the publication failure reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the refusal says the journal could not be published",
                  publishFailed.detail, "could not be published")
  removeDir(journalSwapped)

  # --- W2: the **final component** of the journal path must not be a symlink.
  # A check that canonicalises only the journal's directory admits a journal
  # whose last component is a link: the containment test passes, and the write
  # then lands wherever the link points. Both an external and an in-root target
  # are refused, because the journal the invocation owns is the file it named.
  let outsideJournal = outsideRoot / "escaped-journal.log"
  removeFile(outsideJournal)
  writeFile(outsideJournal, "")
  let journalLink = root / "journal-link.log"
  removeFile(journalLink)
  createSymlink(outsideJournal, journalLink)
  setFixture(docPath, journalLink, "", "loop8")
  writeDoc(docPath, "7:8", "18", "00000000")
  let journalEscape = observe()
  t.checkEq("a journal symlinked out of the state root is refused",
            journalEscape.outcome, sooCommandRefused)
  t.checkEq("the journal escape reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the journal escape is refused at construction as a symlink",
                  journalEscape.detail, "symbolic link")
  t.check("the journal escape wrote nothing outside the state root",
          readFile(outsideJournal).strip.len == 0)
  let innerJournal = root / "journal-target.log"
  removeFile(innerJournal)
  writeFile(innerJournal, "")
  let innerLink = root / "journal-inner-link.log"
  removeFile(innerLink)
  createSymlink(innerJournal, innerLink)
  setFixture(docPath, innerLink, "", "loop8")
  writeDoc(docPath, "7:8", "18", "00000000")
  let innerEscape = observe()
  t.checkEq("a journal whose final component is a symlink is refused",
            innerEscape.outcome, sooCommandRefused)
  t.checkEq("the in-root journal symlink reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the in-root journal symlink is refused at construction",
                  innerEscape.detail, "symbolic link")
  t.check("the in-root journal symlink was not written through",
          readFile(innerJournal).strip.len == 0)

  # --- W2: the **actual bytes read** are bounded, not a preceding observation
  # of the file's size. The observer replaces the document with an oversized one
  # between the moment the path is named and the moment the descriptor is
  # opened, which is exactly the window a size pre-check cannot cover.
  setFixture(docPath, journal, "", "loop8")
  writeDoc(docPath, "7:8", "18", "00000000")
  let oversizedPath = docPath
  boundedread.setOpenObserver(proc (opened: string) =
    if opened == oversizedPath:
      var responses = newJObject()
      responses[commandText] = %"00000000"
      let document = %*{"subject": "7:8", "registration": "18",
                        "padding": repeat("x", 1024 * 1024 + 1024)}
      document["responses"] = responses
      writeFile(opened, $document))
  let grownDocument = observe()
  boundedread.setOpenObserver(nil)
  t.checkEq("a document that grows past the bound before the read is refused",
            grownDocument.outcome, sooCommandRefused)
  t.checkEq("the oversized actual document reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the oversized-document refusal names the size bound",
                  grownDocument.detail, "maximum size")
  writeDoc(docPath, "7:8", "18", "00000000")

  # --- W2: an unsafe fixture object is refused by **descriptor identity**. A
  # FIFO has no size, so a size observation alone would answer zero and let the
  # parse block; the opened descriptor is what the transport must verify.
  let fifoPath = root / "fixture.fifo"
  removeFile(fifoPath)
  discard posix.mkfifo(fifoPath.cstring, Mode(0o600))
  setFixture(fifoPath, journal, "", "loop8")
  let notRegular = observe()
  t.checkEq("a nonregular fixture document is refused", notRegular.outcome,
            sooCommandRefused)
  t.checkEq("the nonregular document reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the nonregular refusal names the object", notRegular.detail,
                  "regular file")
  removeFile(fifoPath)

  # --- W2/F02: a supplied backing binding must be the backing file of the
  # **selected fixture**, not merely a regular file inside the invocation root.
  # The fixture's own backing file is the observation the kernel publishes for
  # that loop device; the witness environment supplies the same observation
  # through the seam, and the reconciliation stays on the production path.
  let fixtureBacking = root / "backing.img"
  writeFile(fixtureBacking, "invocation-owned fixture bytes\n")
  let otherBacking = root / "other-backing.img"
  writeFile(otherBacking, "a different regular file of this invocation\n")
  installSeamFixtureBacking("loop8", fixtureBacking)
  proc writeBackingDoc(target, backing: string) =
    var responses = newJObject()
    responses[commandText] = %"00000000"
    let document = %*{"subject": "7:8", "registration": "18",
                      "backing": backing}
    document["responses"] = responses
    writeFile(target, $document)

  # A different **regular file** inside the invocation root is refused: it
  # exists, it is a regular file, it is contained in the state root, and it is
  # still not this fixture's backing.
  setFixture(docPath, journal, "", "loop8")
  writeBackingDoc(docPath, otherBacking)
  let wrongRegularFile = observe()
  t.checkEq("a different regular file is refused as the fixture backing",
            wrongRegularFile.outcome, sooCommandRefused)
  t.checkEq("the wrong regular file reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the wrong-regular-file refusal names the selected fixture",
                  wrongRegularFile.detail,
                  "is not the backing file of the selected fixture loop8")

  # A binding that names a directory is not a backing file, even when the
  # fixture's own observed backing is that directory: the regularity check is
  # the rule that fires.
  let backingDirectory = root / "backing-directory"
  removeDir(backingDirectory)
  createDir(backingDirectory)
  installSeamFixtureBacking("loop9", backingDirectory)
  setFixture(docPath, journal, "", "loop9")
  writeBackingDoc(docPath, backingDirectory)
  let badBinding = observe()
  t.checkEq("a backing binding that names a directory is refused",
            badBinding.outcome, sooCommandRefused)
  t.checkEq("the wrong backing binding reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the wrong-backing refusal names the binding", badBinding.detail,
                  "not a regular fixture backing file")
  removeDir(backingDirectory)

  # A backing claim with no selected fixture has nothing to be reconciled
  # against, so it is refused instead of being accepted on its own word.
  setFixture(docPath, journal, "", "")
  writeBackingDoc(docPath, fixtureBacking)
  let noFixture = observe()
  t.checkEq("a backing binding with no selected fixture is refused",
            noFixture.outcome, sooCommandRefused)
  t.checkEq("the fixture-less backing reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the fixture-less refusal names the selected fixture",
                  noFixture.detail, "names no selected fixture")

  # A selected fixture whose backing file cannot be observed cannot confirm the
  # claim, so the claim is refused rather than believed.
  setFixture(docPath, journal, "", "irk-absent-fixture")
  writeBackingDoc(docPath, fixtureBacking)
  let unobservableFixture = observe()
  t.checkEq("an unobservable fixture backing refuses the binding",
            unobservableFixture.outcome, sooCommandRefused)
  t.checkEq("the unobservable fixture reached no native transport",
            nativeTransportEntriesObserved(), 0)
  t.checkContains("the unobservable-fixture refusal names the reconciliation",
                  unobservableFixture.detail, "cannot be reconciled")

  # The fixture's own backing file is a valid binding.
  setFixture(docPath, journal, "", "loop8")
  writeBackingDoc(docPath, fixtureBacking)
  let goodBinding = observe()
  t.checkEq("the selected fixture's own backing binding answers",
            goodBinding.outcome, sooCompleted)
  t.checkEq("the valid backing binding reached no native transport",
            nativeTransportEntriesObserved(), 0)
  writeDoc(docPath, "7:8", "18", "00000000")

  # --- F02: the parent-directory substitution boundary.
  #
  # The document is opened by path after it was canonicalised, so a
  # substitution of one of its **parent directories** between the two would
  # carry the open outside the root. The invocation-root ownership contract
  # excludes that substitution, and the exclusion is observed here rather than
  # assumed:
  #
  #   * the document's own parent - the state root - is a directory owned by
  #     the invoking principal with no group or other write permission, so no
  #     other principal can add to, remove from or replace anything inside it;
  #   * the root's **entry** in its parent is protected either because that
  #     parent is not writable by other principals at all, or because it
  #     carries the sticky bit, in which case only the owner of the entry may
  #     remove or rename it - and the entry is the invocation's own.
  #
  # So every component of the document's path is either owned by the
  # invocation or protected from replacement by another principal, and a
  # substituted tree is not reachable. This is an observation of the contract
  # in this environment, not an assumption about it: a layout that did not
  # satisfy it fails the witness.
  var rootInfo: Stat
  var parentInfo: Stat
  t.check("the invocation root is observable",
          posix.lstat(root.cstring, rootInfo) == 0)
  t.check("the invocation root is a directory", S_ISDIR(rootInfo.st_mode))
  t.check("the invocation root is owned by the invoking principal",
          uint64(rootInfo.st_uid) == uint64(posix.getuid()))
  t.check("no other principal can write the invocation root",
          (uint32(rootInfo.st_mode) and uint32(S_IWGRP or S_IWOTH)) == 0)
  let parent = parentDir(root)
  t.check("the invocation root's parent is observable",
          posix.lstat(parent.cstring, parentInfo) == 0)
  t.check("the invocation root's parent is a directory",
          S_ISDIR(parentInfo.st_mode))
  let parentMode = uint32(parentInfo.st_mode)
  let parentWritableByOthers = (parentMode and uint32(S_IWGRP or S_IWOTH)) != 0
  let parentSticky = (parentMode and uint32(S_ISVTX)) != 0
  t.check("another principal cannot replace the invocation root's entry",
          not parentWritableByOthers or parentSticky)
  clearSeamFixtureBackings()

  # --- non-vacuity control: with synthetic mode off the probe fires.
  # This proves the probe observes native entry rather than always reading zero,
  # so the zero readings above are evidence and not a dead instrument.
  clearEnv()
  let nativeEntry = observe()
  t.check("with synthetic mode off the native transport is entered",
          nativeTransportEntriesObserved() > 0)
  t.check("the native attempt is not a fabricated fixture answer",
          nativeEntry.outcome != sooCompleted)
  t.finish()

const DiagnosticFixturePath = currentSourcePath().parentDir.parentDir /
  "fixtures" / "diagnostics" / "physical-diagnostic-20261214T122710Z.json"

## A complete background-scan page (declared 0x28 = 40 payload bytes) with a
## twelve-byte status parameter and one twenty-byte event parameter.
const CompleteScanResponse =
  "9500" & "0028" &
  "0000" & "03" & "0c" & "0000003c" & "00" & "00" & "0000" & "0000" & "0000" &
  "0001" & "03" & "14" & "00000078" & "30" & "03" & "11" & "00" &
  "00000000" & "0000000000000100"

proc diagnosticFixtureHex(id: string): string =
  ## The captured response bytes of one command of the physical receipt.
  let document = parseFile(DiagnosticFixturePath)
  for command in document["commands"]:
    if command["id"].getStr == id:
      return command["raw_hex"].getStr
  ""

proc expandedReceiptWitnesses(): int =
  ## W5.3 and A13: the corrected length-aware acquisition through the
  ## production receipt, the registry a restart reads, the control plane and
  ## the read-only endpoint.
  ##
  ## The background scan answers the physical capture first: a 1,024-byte
  ## response whose header declares 49,172 bytes. The production acquisition
  ## spends its one permitted expansion, the second answer is complete, and
  ## every boundary after the composition must conserve that.
  var t = newTestSuite("service-diagnostic/expanded-receipt")
  let plan = planQuestions()
  let directory = uniqueTempDir("irk-diag-expanded")
  defer: removeDir(directory)
  createDir(directory / "jobs")
  const JobId = "job-20261214T122710Z-0001"
  let paths = pathsOf(directory, JobId)
  createDir(paths.root)
  var record = JobRecord(jobId: JobId, state: jsAccepted)
  record.operation = "sas_diagnostics"
  record.profile = "sas-used-v1"
  record.supervisor = "ironkeeper-service"
  record.createdAt = "2026-12-14T12:27:10Z"
  record.updatedAt = record.createdAt
  doAssert publishRecord(directory, record)

  let identity = DiagnosticReceiptIdentity(operation: DiagnosticOperationName,
    jobId: JobId, subject: "8:16",
    registration: "SYNTH0000000000000003", campaign: "witness")
  let guard = newOperationGuard(authoritative(100), neverCancelled,
                                proc (): int = 600000, QuestionTimeoutMs)
  let base = answeringTransport(AskedLog(texts: @[]))
  let physical = diagnosticFixtureHex("cmd-10")
  var scanCommands = 0
  let expanding: DiagnosticTransport =
    proc (built: BuiltCommand, commandText: string): ScsiResponse
        {.closure, gcsafe.} =
      {.cast(gcsafe).}:
        if commandText.toUpperAscii == "LOG SENSE 0X15/0X00":
          inc scanCommands
          if scanCommands == 1:
            bodyResponse(physical, built.transferLength)
          else:
            bodyResponse(CompleteScanResponse, built.transferLength)
        else:
          base(built, commandText)
  let report = runDiagnosticComposition(
    guardedTransport(expanding, guard), DeviceRecord(), plan,
    "2026-12-14T12:27:10Z", tickingClock())
  t.checkEq("W5.3 every planned question is asked",
            report.assessment.attemptedQuestions, plan.questions.len)
  t.checkEq("W5.3 the expansion is one command beyond the plan",
            report.assessment.transportCommands, plan.questions.len + 1)
  t.checkEq("W5.3 exactly one acquisition expanded",
            report.assessment.acquisitionExpansions, 1)
  t.check("W5.3 the expanded background scan is complete",
          report.backgroundScan.eventsComplete)

  var execution: DiagnosticExecution
  settleExecution(execution, guard, plan, report)
  let receipt = diagnosticReceipt(execution, identity)
  let classification = classifyReceipt(receipt)
  t.checkEq("W5.3 the settled execution completed", classification.state,
            jsCompleted)
  t.check("W5.3 the publisher accepted the expanded receipt",
          publishDisposition(directory, JobId, receipt, classification.state,
                             classification.reason))
  let stored = readTerminal(directory, JobId)
  t.check("W5.3 the expanded receipt is durable", stored.ok)
  t.checkEq("W5.3 the receipt states the execution disposition",
            stored.node["evidence_semantics"]["execution_disposition"].getStr,
            "completed")
  t.checkEq("W5.3 the receipt keeps both commands of the question",
            stored.node["command_evidence"].len, plan.questions.len + 1)
  t.check("W5.3 the receipt keeps the complete scan",
          stored.node["background_scan"]["events_complete"].getBool)

  var state = initState(ServiceConfig(stateDirectory: directory))
  attachJobs(state)
  let found = state.findJob(JobId)
  t.check("W5.3 the restarted registry knows the job", found.ok)
  t.check("W5.3 the restarted job stays terminal",
          isTerminal(found.record.state))
  let reconciled = readTerminal(directory, JobId)
  t.check("W5.3 the restart conserved the receipt",
          reconciled.ok and reconciled.node == stored.node)

  var request = newJObject()
  request["jsonrpc"] = newJString("2.0")
  request["id"] = newJInt(23)
  request["method"] = newJString("attestation.report")
  var params = newJObject()
  params["job_id"] = newJString(JobId)
  request["params"] = params
  let answered = handleRequest(state, $request,
                               PeerIdentity(available: true, uid: 0))
  let document = parseJson(answered.body)
  t.check("A13 the control plane returned no error",
          not document.hasKey("error"))
  t.checkEq("A13 the control plane conserves both commands",
            document["result"]["command_evidence"].len,
            plan.questions.len + 1)
  t.check("A13 the control plane conserves the complete scan",
          document["result"]["background_scan"]["events_complete"].getBool)
  t.checkEq("A13 the control plane states the disposition",
            document["result"]["evidence_semantics"]["execution_disposition"]
              .getStr, "completed")

  let served = route(state, "/api/v1/jobs/" & JobId)
  t.checkEq("A13 the receipt endpoint answers 200", served.status, 200)
  let page = parseJson(served.body)
  t.checkEq("A13 the endpoint conserves both commands",
            page["terminal"]["diagnostic_report"]["command_evidence"].len,
            plan.questions.len + 1)
  let endpointReport = page["terminal"]["diagnostic_report"]
  t.check("A13 the endpoint conserves the complete scan",
          endpointReport["background_scan"]["events_complete"].getBool)
  t.checkEq("A13 the endpoint conserves the six dimensions",
            endpointReport["evidence_semantics"]["command_roster_completion"]
              .getStr, "complete")
  result = t.finish()

proc runSuite*(): int =
  result = 0
  result += planWitnesses()
  result += guardWitnesses()
  result += boundaryWitnesses()
  result += executorWitnesses()
  result += compositionWitnesses()
  result += lifecycleWitnesses()
  result += capabilityWitnesses()
  result += receiptBoundaryWitnesses()
  result += expandedReceiptWitnesses()
  result += dispatchWitnesses()
  result += transportContainmentWitnesses()

when isMainModule:
  quit(runSuite())

