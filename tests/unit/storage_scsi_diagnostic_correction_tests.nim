## Focused witnesses for the SAS diagnostic evidence correction.
##
## ## What this file proves
##
## Each witness exercises a **production** seam - the bounded acquisition, a
## page decoder, or the whole composition - over the bytes the first physical
## diagnostic receipt actually captured, or over a synthetic response whose
## layout is written out by hand. No witness reimplements the logic it tests.
##
## The physical oracle is
## `tests/fixtures/diagnostics/physical-diagnostic-20261214T122710Z.json`,
## whose provenance is the historical terminal receipt of job
## `job-20261214T122710Z-0001` (digest recorded in the ACT evidence).
##
## The witness names carry the ACT identifiers (A01, D01, ...) so that a
## reader can join this file to the acceptance conditions without a second
## document.

import std/[json, os, strutils]

import testkit

from ironkeeper/storage/scsicdb import DiagnosticCommand, dckLogSense,
  BuiltCommand, transferLength
from ironkeeper/storage/scsicapability import DiagnosticTransport, PageIdentity,
  doObserved, doTruncated, doMalformed, doUnavailable, doTransportFailed,
  doDeviceRejected, doRefusedByAuthority
from ironkeeper/storage/scsiacquisition import acquire, AcquisitionLimit,
  limitName
from ironkeeper/storage/scsilog import parseLogPage, LogPage, MaxLogParameters
from ironkeeper/storage/scsidefects import decodeBackgroundScan
from ironkeeper/storage/scsiltl import decodeSelfTestHistory,
  selfTestSlotStateName, selfTestResultClassName, selfTestResultClass,
  strcCompleted, strcFailed, strcAborted, strcInProgress, strcReserved,
  strcUnknown, stsUnused, stsEstablished, stsMalformed, stsDuplicate
from ironkeeper/storage/scsiinfoexc import decodeInformationalExceptions,
  InformationalExceptionsCanonicalName, InformationalExceptionsLegacyName,
  informationalExceptionsPageName, informationalExceptionsAscText,
  informationalExceptionsTemperatureText
from ironkeeper/storage/scsitransport import ScsiResponse, sooCompleted,
  sooDeviceRejected, sooTransportFailed, sooCommandRefused, ScsiStatusGood,
  HostStatusOk, DriverStatusOk
from ironkeeper/storage/diagreport import runDiagnosticComposition, toJson,
  DiagnosticQuestion, DiagnosticQuestionSet, hexOf, DiagnosticReport,
  MaxDiagnosticCommands
from ironkeeper/storage/types import DeviceRecord, osObserved, osUnavailable,
  osInvalid, Observation, ObservationStatus, statusName
from ironkeeper/service/diagnostic_plan import planQuestions, QuestionTimeoutMs
from ironkeeper/service/diagnostic_guard import newOperationGuard, gsComplete
from ironkeeper/service/diagnostic_executor import settleExecution,
  DiagnosticExecution
from ironkeeper/storage/reinterpret import reinterpretReceipt,
  ReinterpretationProvenance

const FixturePath = currentSourcePath().parentDir.parentDir.parentDir /
  "tests" / "fixtures" / "diagnostics" / "physical-diagnostic-20261214T122710Z.json"

const EvidenceBudget = 4 * 1024 * 1024
  ## The operation evidence budget the composition uses, stated here so a
  ## witness that must exceed it says by how much.

proc bytesOf(hex: string): seq[byte] =
  result = @[]
  var i = 0
  while i + 1 < hex.len:
    result.add byte(parseHexInt(hex[i .. i + 1]))
    i += 2

proc fixture(): JsonNode = parseFile(FixturePath)

proc captured(id: string): seq[byte] =
  ## The response bytes the historical receipt preserved for one command.
  let document = fixture()
  for command in document["commands"]:
    if command["id"].getStr == id:
      return bytesOf(command["raw_hex"].getStr)
  @[]

proc completed(data: seq[byte], requested: int): ScsiResponse =
  ScsiResponse(outcome: sooCompleted, ioctlOk: true,
    scsiStatus: ScsiStatusGood, hostStatus: HostStatusOk,
    driverStatus: DriverStatusOk, residual: requested - data.len,
    requestedLength: requested, availableLength: data.len, data: data)

proc refused(): ScsiResponse =
  ScsiResponse(outcome: sooCommandRefused, ioctlOk: false, ioctlErrno: 1,
    residual: 0, requestedLength: 0, availableLength: 0)

proc transportFailed(): ScsiResponse =
  ScsiResponse(outcome: sooTransportFailed, ioctlOk: false, ioctlErrno: 5,
    residual: 0, requestedLength: 1024, availableLength: -1)

proc rejected(): ScsiResponse =
  ScsiResponse(outcome: sooDeviceRejected, ioctlOk: true, scsiStatus: 0x02,
    hostStatus: HostStatusOk, driverStatus: DriverStatusOk, residual: 0,
    requestedLength: 1024, availableLength: -1)

proc clock(): string = "2026-12-14T00:00:00Z"

proc device(): DeviceRecord
  ## The device identity the composition is bound to (body below).

proc scan(page, subpage, allocation: int): DiagnosticCommand =
  DiagnosticCommand(kind: dckLogSense, pageCode: page, subpageCode: subpage,
                    allocationLength: allocation, timeoutMs: 10000)

## A **complete** background-scan page: a twelve-byte status parameter with
## no scans active and one twenty-byte event parameter. Its declared length
## (0x28) matches its bytes, so a decoder cannot call it truncated.
const CompleteScanPage =
  "9500" & "0028" &
  "0000" & "03" & "0c" & "0000003c" & "00" & "00" & "0000" & "0000" & "0000" &
  "0001" & "03" & "14" & "00000078" & "30" & "03" & "11" & "00" &
  "00000000" & "0000000000000100"

proc acquireWitnesses(t: TestSuite) =
  ## A01-A12: the bounded, length-aware acquisition.
  let question = scan(0x15, 0x00, 1024)

  # A01/A02: the physical response declares the length and the expansion asks
  # for exactly that length. The value is read from the header, never supplied.
  var calls = 0
  let expanding = proc (built: BuiltCommand, text: string): ScsiResponse =
    inc calls
    if calls == 1: completed(captured("cmd-10"), built.transferLength)
    else: completed(bytesOf(CompleteScanPage), built.transferLength)
  let first = acquire(expanding, question, clock, EvidenceBudget)
  t.checkEq("A01 the physical response establishes the required allocation",
            first.requiredAllocation, 49172)
  t.checkEq("A01 the declared length is the header payload plus the header",
            first.requiredAllocation - 4, 49168)
  t.checkEq("A02 the acquisition issues two commands", first.attempts.len, 2)
  let expansionAllocation =
    if first.attempts.len > 1: first.attempts[1].allocation else: -1
  t.checkEq("A02 the expansion asks for the validated allocation",
            expansionAllocation, 49172)
  t.check("A02 the expansion was actually issued", first.expanded)
  t.checkEq("A02 the expansion is the authoritative answer", first.authoritative, 2)

  # A03: the complete follow-up produces a complete event roster.
  let scanResult = decodeBackgroundScan(parseLogPage(first.raw, 0x15, 0x00))
  t.check("A03 the complete follow-up yields a complete event roster",
          scanResult.eventsComplete)
  t.checkEq("A03 the complete follow-up carries its event", scanResult.events.len, 1)
  t.checkEq("A03 the complete follow-up is observed", scanResult.outcome, doObserved)

  # A04: a second response that is *still* truncated stays incomplete and is
  # never retried: exactly two commands, and the limit names the spent
  # expansion.
  var retried = 0
  let stillTruncated = proc (built: BuiltCommand, text: string): ScsiResponse =
    inc retried
    completed(captured("cmd-10"), built.transferLength)
  let second = acquire(stillTruncated, question, clock, EvidenceBudget)
  t.checkEq("A04 a second truncated response issues exactly two commands",
            retried, 2)
  t.checkEq("A04 the spent expansion is named", second.limit,
            alExpansionAlreadyIssued)
  t.checkEq("A04 the acquisition keeps both attempts", second.attempts.len, 2)
  t.check("A04 the still-truncated page is not complete",
          not decodeBackgroundScan(parseLogPage(second.raw, 0x15, 0x00)).eventsComplete)

  # A05: an unrepresentable declared length is refused, never narrowed.
  let overflowing = proc (built: BuiltCommand, text: string): ScsiResponse =
    completed(bytesOf("9500" & "ffff"), built.transferLength)
  let oversized = acquire(overflowing, question, clock, EvidenceBudget)
  t.checkEq("A05 the unrepresentable length is stated in full",
            oversized.requiredAllocation, 65539)
  t.checkEq("A05 the unrepresentable length is an allocation-field limit",
            oversized.limit, alAllocationField)
  t.checkEq("A05 no command is issued for an unrepresentable length",
            oversized.attempts.len, 1)
  t.check("A05 the acquisition did not expand", not oversized.expanded)

  # A06: an answer about another page is not this page's answer.
  let foreign = proc (built: BuiltCommand, text: string): ScsiResponse =
    completed(bytesOf("1c00" & "0008" & "0000" & "03" & "04" & "00000000"),
              built.transferLength)
  let wrongPage = acquire(foreign, question, clock, EvidenceBudget)
  t.checkEq("A06 a foreign page is refused by the record",
            wrongPage.record.outcome, doMalformed)
  t.check("A06 a foreign page expands nothing", not wrongPage.expanded)
  t.checkEq("A06 the acquisition keeps only the asked command",
            wrongPage.attempts.len, 1)
  t.checkEq("A06 a foreign page is not decoded as the requested page",
            decodeBackgroundScan(parseLogPage(wrongPage.raw, 0x15, 0x00)).outcome,
            doMalformed)

  # A07: allocation truncation and a malformed complete response differ.
  let limited: LogPage = parseLogPage(captured("cmd-10"), 0x15, 0x00)
  t.check("A07 the allocation-limited response is truncated", limited.truncated)
  t.check("A07 the allocation-limited response is not malformed",
          not limited.malformed)
  t.check("A07 the truncated parameter run is named",
          limited.incompleteParameters > 0)
  let broken: LogPage = parseLogPage(
    bytesOf("9500" & "0008" & "0000" & "03" & "0c" & "00000000"), 0x15, 0x00)
  t.check("A07 the malformed complete response is malformed", broken.malformed)
  t.check("A07 the malformed complete response is not truncated",
          not broken.truncated)

  # A08: a transport failure establishes no successful observation.
  let failing = proc (built: BuiltCommand, text: string): ScsiResponse =
    transportFailed()
  let failed = acquire(failing, question, clock, EvidenceBudget)
  t.checkEq("A08 a transport failure is the question's outcome",
            failed.record.outcome, doTransportFailed)
  t.checkEq("A08 a transport failure preserves no response bytes",
            failed.raw.len, 0)
  t.check("A08 a transport failure expands nothing", not failed.expanded)

  # A09/A10: a refusal at the guarded boundary between the attempts issues no
  # further command. Cancellation and withdrawn authority arrive as the same
  # refusal, so one closure pins both: the first response stays authoritative
  # and exactly one transfer completed.
  var transfers = 0
  var attempted = 0
  let cancelling = proc (built: BuiltCommand, text: string): ScsiResponse =
    inc attempted
    if attempted == 1:
      inc transfers
      completed(captured("cmd-10"), built.transferLength)
    else:
      refused()
  let cancelled = acquire(cancelling, question, clock, EvidenceBudget)
  t.checkEq("A09 the refusal is recorded as a refusal", cancelled.limit,
            alExpansionRefused)
  t.checkEq("A09 the first response stays authoritative",
            cancelled.authoritative, 1)
  t.checkEq("A09 exactly one transfer reached the device", transfers, 1)
  let refusedOutcome =
    if cancelled.attempts.len > 1: cancelled.attempts[1].record.outcome
    else: doObserved
  let refusedBytes =
    if cancelled.attempts.len > 1: cancelled.attempts[1].raw.len else: -1
  t.checkEq("A09 the refusal keeps a second attempt row",
            cancelled.attempts.len, 2)
  t.checkEq("A09 the refused attempt kept no device response",
            refusedOutcome, doRefusedByAuthority)
  t.checkEq("A10 the withdrawn authority leaves no completed expansion",
            refusedBytes, 0)

  # A11: an evidence budget smaller than the declared response is a named
  # limit, and the page stays incomplete rather than becoming a complete
  # receipt.
  var budgeted = 0
  let bounded = proc (built: BuiltCommand, text: string): ScsiResponse =
    inc budgeted
    completed(captured("cmd-10"), built.transferLength)
  let unaffordable = acquire(bounded, question, clock, 2048)
  t.checkEq("A11 the evidence budget is a named limit", unaffordable.limit,
            alEvidenceBudget)
  t.checkEq("A11 no expansion is issued beyond the budget", budgeted, 1)
  t.check("A11 the budget-limited page is not complete",
          not decodeBackgroundScan(parseLogPage(unaffordable.raw, 0x15, 0x00)).eventsComplete)

  # A12: one logical question answered by two commands is still one question.
  var sequenced = 0
  let twoCommands = proc (built: BuiltCommand, text: string): ScsiResponse =
    inc sequenced
    if sequenced == 1: completed(captured("cmd-10"), built.transferLength)
    else: completed(bytesOf(CompleteScanPage), built.transferLength)
  let plan = DiagnosticQuestionSet(questions: @[
    DiagnosticQuestion(name: "background_scan",
      page: PageIdentity(pageCode: 0x15, subpageCode: 0x00),
      command: scan(0x15, 0x00, 1024))])
  let report = runDiagnosticComposition(twoCommands, device(), plan, clock())
  t.checkEq("A12 one question is planned", report.assessment.plannedQuestions, 1)
  t.checkEq("A12 one question is attempted", report.assessment.attemptedQuestions, 1)
  t.checkEq("A12 one question is answered", report.assessment.answeredQuestions, 1)
  t.checkEq("A12 two transport commands were issued",
            report.assessment.transportCommands, 2)
  t.checkEq("A12 one expansion is counted", report.assessment.acquisitionExpansions, 1)
  t.checkEq("A12 both commands are recorded", report.commandEvidence.len, 2)
  let secondQuestion =
    if report.commandEvidence.len > 1: report.commandEvidence[1].question
    else: ""
  let secondAttempt =
    if report.commandEvidence.len > 1: report.commandEvidence[1].attempt else: -1
  t.checkEq("A12 both commands carry the same question name",
            secondQuestion, report.commandEvidence[0].question)
  t.checkEq("A12 the commands carry distinct attempts",
            report.commandEvidence[0].attempt, 1)
  t.checkEq("A12 the expansion is the second attempt", secondAttempt, 2)
  t.check("A12 the completed expansion is a complete roster",
          report.backgroundScan.eventsComplete)

proc device(): DeviceRecord =
  DeviceRecord(kernelName: "sdj", major: "8", minor: "144", vendor: "SEAGATE",
    model: "ST4000NM0023", serial: "Z1Z00000", firmware: "0004",
    wwn: "0x5000c50000000000", capacityBytes: "4000000000000")

proc selfTestSlot(code, codeByte, segment, poh: int, lba: string): string =
  ## One twenty-byte self-test parameter, written out from its fields.
  (code shr 8).toHex(2) & (code and 0xff).toHex(2) & "00" & "10" &
    codeByte.toHex(2) & segment.toHex(2) & (poh shr 8).toHex(2) &
    (poh and 0xff).toHex(2) & lba & "00" & "00" & "00" & "00"

proc selfTestPage(slots: seq[string]): seq[byte] =
  ## A self-test page declaring twenty slots: the given payloads first, then
  ## genuinely unused slots (their own parameter codes, all-zero payloads).
  result = bytesOf("1000" & "0190")
  for slot in slots:
    result.add bytesOf(slot)
  var code = 1 + slots.len
  while result.len + 20 <= 404:
    result.add bytesOf(selfTestSlot(code, 0, 0, 0, "0000000000000000"))
    inc code

const AllOnes = "ffffffffffffffff"

proc decodingWitnesses(t: TestSuite) =
  ## D01-D10: the corrected page decoders.

  # D01: the physical self-test page is one test and nineteen unused slots.
  let history = decodeSelfTestHistory(captured("cmd-9"))
  t.checkEq("D01 the physical page represents twenty slots", history.slots.len, 20)
  t.checkEq("D01 the physical page establishes one test", history.established, 1)
  t.checkEq("D01 the physical page leaves nineteen slots unused",
            history.unusedSlots, 19)
  t.checkEq("D01 only established tests are entries", history.entries.len, 1)
  t.checkEq("D01 the established test is the background extended test",
            history.entries[0].testName, "background_long")
  t.checkEq("D01 the established test completed", history.entries[0].resultClass,
            strcCompleted)
  t.checkEq("D01 the established test keeps its power-on hours",
            history.entries[0].powerOnHours, "34063")

  # D02: a test at hour zero, or one still running, is a test.
  let atZero = decodeSelfTestHistory(selfTestPage(@[
    selfTestSlot(1, 0x00, 0, 0, AllOnes)]))
  t.checkEq("D02 a completed test at hour zero is established",
            atZero.established, 1)
  t.checkEq("D02 a completed test at hour zero keeps its zero hours",
            atZero.entries[0].powerOnHours, "0")
  t.checkEq("D02 a completed test at hour zero is not an unused slot",
            atZero.slots[0].state, stsEstablished)
  let running = decodeSelfTestHistory(selfTestPage(@[
    selfTestSlot(1, 0x0f, 0, 0, AllOnes)]))
  t.check("D02 an in-progress test is in progress", running.entries[0].inProgress)
  t.checkEq("D02 an in-progress test is established", running.established, 1)
  t.checkEq("D02 an in-progress test has its own result class",
            running.entries[0].resultClass, strcInProgress)

  # D03: an all-unused page produces no successful test observation at all.
  let allUnused = selfTestPage(@[])
  let unused = decodeSelfTestHistory(allUnused)
  t.checkEq("D03 an all-unused page establishes nothing", unused.established, 0)
  t.checkEq("D03 an all-unused page is twenty unused slots", unused.unusedSlots, 20)
  let unusedTransport: DiagnosticTransport =
    proc (built: BuiltCommand, text: string): ScsiResponse =
      completed(allUnused, built.transferLength)
  let unusedPlan = DiagnosticQuestionSet(questions: @[
    DiagnosticQuestion(name: "self_test_results",
      page: PageIdentity(pageCode: 0x10, subpageCode: 0x00),
      command: scan(0x10, 0x00, 1024))])
  let unusedReport = runDiagnosticComposition(unusedTransport, device(),
                                              unusedPlan, clock())
  var roster = -1
  var perSlot = 0
  for observation in unusedReport.observations:
    if observation.name == "scsi.self_test_entries":
      roster = parseInt(observation.value)
    elif observation.name.startsWith("scsi.self_test"):
      inc perSlot
  t.checkEq("D03 unused slots emit no per-slot observation", perSlot, 0)
  t.checkEq("D03 the roster observation establishes no test", roster, 0)
  t.checkEq("D03 the unused report establishes no test",
            unusedReport.selfTestHistory.established, 0)

  # D04: failed, aborted, reserved, unknown and malformed stay distinct.
  t.checkEq("D04 a failed result is failed", selfTestResultClass(0x05), strcFailed)
  t.checkEq("D04 an aborted result is aborted", selfTestResultClass(0x02),
            strcAborted)
  t.checkEq("D04 a reserved result is reserved", selfTestResultClass(0x09),
            strcReserved)
  t.checkEq("D04 an undefined result code is unknown", selfTestResultClass(0x20),
            strcUnknown)
  t.check("D04 the five classes are distinct",
          strcCompleted != strcFailed and strcFailed != strcAborted and
          strcAborted != strcReserved and strcReserved != strcUnknown)
  let malformedSlot = decodeSelfTestHistory(selfTestPage(@[
    "0001000c" & "000000000000000000000000"]))
  t.check("D04 a parameter of the wrong length is malformed",
          malformedSlot.outcome == doMalformed)
  t.checkEq("D04 a malformed slot establishes no test",
            malformedSlot.established, 0)

  # D05: the page has one canonical identity and stays readable by its legacy
  # name, and the plan still asks it exactly once.
  let planned = planQuestions()
  var canonical = 0
  var legacy = 0
  for question in planned.questions:
    if question.name == InformationalExceptionsCanonicalName: inc canonical
    if question.name == InformationalExceptionsLegacyName: inc legacy
  t.checkEq("D05 the plan asks the informational-exceptions page once",
            canonical, 1)
  t.checkEq("D05 the plan uses no legacy alias", legacy, 0)
  t.checkEq("D05 the legacy designation resolves to the canonical one",
            informationalExceptionsPageName(InformationalExceptionsLegacyName),
            InformationalExceptionsCanonicalName)

  # D06: the physical informational-exceptions page.
  let judgement = decodeInformationalExceptions(captured("cmd-13"))
  t.checkEq("D06 the physical page is observed", judgement.outcome, doObserved)
  t.checkEq("D06 the physical page reports ASC 0x00", judgement.asc, 0x00)
  t.checkEq("D06 the physical page reports ASCQ 0x00", judgement.ascq, 0x00)
  t.checkEq("D06 the physical page reports 29 degrees", judgement.temperature, "29")
  t.checkEq("D06 the physical page reports the celsius unit",
            judgement.temperatureUnit, "celsius")
  t.check("D06 the physical page reports no informational exception",
          judgement.noExceptionReported)
  t.check("D06 no informational exception is not a reported exception",
          not judgement.reportedException)
  t.checkEq("D06 the physical page carries one parameter",
            judgement.preservedParameters.len, 1)

  # D06 (composition): the same page through the production composition, so the
  # correction is witnessed where a report is actually built and not only at
  # the decoder the composition calls.
  let ieTransport: DiagnosticTransport =
    proc (built: BuiltCommand, text: string): ScsiResponse =
      completed(captured("cmd-13"), built.transferLength)
  let iePlan = DiagnosticQuestionSet(questions: @[
    DiagnosticQuestion(name: InformationalExceptionsCanonicalName,
      page: PageIdentity(pageCode: 0x2f, subpageCode: 0x00),
      command: scan(0x2f, 0x00, 1024))])
  let ieReport = runDiagnosticComposition(ieTransport, device(), iePlan, clock())
  t.checkEq("D06 the composition decodes the ASC",
            ieReport.informationalExceptions.asc, 0x00)
  t.checkEq("D06 the composition decodes the ASCQ",
            ieReport.informationalExceptions.ascq, 0x00)
  t.checkEq("D06 the composition decodes the temperature",
            ieReport.informationalExceptions.temperature, "29")
  let ieJson = toJson(ieReport)["informational_exceptions"]
  t.checkEq("D06 the composition publishes the canonical page name",
            ieJson["page"].getStr, InformationalExceptionsCanonicalName)
  t.checkEq("D06 the composition publishes the temperature",
            ieJson["temperature"].getStr, "29")

  # D07: a missing field invents nothing, and a vendor parameter is preserved
  # without being interpreted.
  let shortParameter = decodeInformationalExceptions(
    bytesOf("af000006" & "00000302" & "0000"))
  t.checkEq("D07 a two-byte parameter establishes no temperature",
            shortParameter.temperature, "")
  t.checkEq("D07 a two-byte parameter still carries its ASC", shortParameter.asc, 0)
  let vendor = decodeInformationalExceptions(
    bytesOf("af000014" & "00000308" & "00001d4443000000" & "80010304deadbeef"))
  t.checkEq("D07 the uncertain vendor parameter is preserved",
            vendor.preservedParameters.len, 2)
  t.checkEq("D07 the vendor payload is preserved verbatim",
            hexOf(vendor.preservedParameters[1].data), "deadbeef")
  t.checkEq("D07 the vendor payload invents no temperature",
            vendor.temperature, "29")
  t.checkEq("D07 the vendor payload invents no ASC", vendor.asc, 0x00)

  # D08: a nonzero informational exception is never normal.
  let exception = decodeInformationalExceptions(
    bytesOf("af00000c" & "00000308" & "03111e0000000000"))
  t.check("D08 a nonzero exception is reported", exception.reportedException)
  t.check("D08 a nonzero exception is not normal",
          not exception.noExceptionReported)
  t.checkEq("D08 a nonzero exception keeps its ASC", exception.asc, 0x03)
  t.checkEq("D08 a nonzero exception keeps its ASCQ", exception.ascq, 0x11)

  # D09/D10: the historical unsupported subpage and the partial event history,
  # through the whole composition.
  let historyTransport: DiagnosticTransport =
    proc (built: BuiltCommand, text: string): ScsiResponse =
      if text.contains("0x15/0x01"): rejected()
      else: completed(captured("cmd-10"), built.transferLength)
  let historyPlan = DiagnosticQuestionSet(questions: @[
    DiagnosticQuestion(name: "background_scan",
      page: PageIdentity(pageCode: 0x15, subpageCode: 0x00),
      command: scan(0x15, 0x00, 1024)),
    DiagnosticQuestion(name: "pending_defects",
      page: PageIdentity(pageCode: 0x15, subpageCode: 0x01),
      command: scan(0x15, 0x01, 1024))])
  let historical = runDiagnosticComposition(historyTransport, device(),
                                            historyPlan, clock())

  t.check("D09 the pending-defect count was not observed",
          not historical.pendingDefects.countObserved)
  t.checkEq("D09 the pending-defect count is not zero", historical.pendingDefects.count,
            "")
  t.checkEq("D09 the device rejection is the recorded outcome",
            historical.pendingDefects.outcome, doDeviceRejected)
  t.checkEq("D09 the assessment states the same outcome",
            historical.assessment.pendingDefects, "device_rejected")

  t.checkEq("D10 the historical events are preserved",
            historical.backgroundScan.events.len, 41)
  t.check("D10 the historical events remain incomplete",
          not historical.backgroundScan.eventsComplete)
  # The physical capture's first preserved event names block 1424034; the
  # composition must carry that address through, not replace it with a tally.
  t.checkEq("D10 the first event keeps its LBA",
            historical.backgroundScan.events[0].lba, "1424034")
  var namedIncomplete = false
  for limitation in historical.limitations:
    if limitation.contains("background_scan") and
       limitation.contains("incomplete"):
      namedIncomplete = true
  t.check("D10 the incomplete history is stated as a limitation", namedIncomplete)

## ---- the realistic large response -------------------------------------------
##
## A background-scan page is variable-length: its status parameter plus one
## twenty-byte event per scanned block. A realistic roster is therefore much
## larger than a hand-written two-parameter page, and the parser's parameter
## bound has to admit it. The page below is protocol-correct and complete: a
## four-byte header declaring 49,168 payload bytes, the twelve-byte status
## parameter, and 2,048 ordinary twenty-byte event parameters, each with its
## own parameter code. Its total is 49,172 bytes - exactly the declared length
## of the physical capture's header, and the allocation its expansion asked
## for.

const LargeEventCount = 2048
  ## The realistic event roster of the large page.

const LargeDeclaredTotal = 49172
  ## Four header bytes plus the 49,168 bytes the page declares.

proc largeEventPayload(index, minutes: int): seq[byte] =
  ## One ordinary twenty-byte event payload, written out field by field: the
  ## accumulated power-on minutes, the reassignment status and sense key, the
  ## ASC, the ASCQ, four reserved bytes and the eight-byte LBA of the event.
  result = @[]
  result.add byte((minutes shr 24) and 0xff)
  result.add byte((minutes shr 16) and 0xff)
  result.add byte((minutes shr 8) and 0xff)
  result.add byte(minutes and 0xff)
  result.add 0x51'u8           # reassignment status 5, sense key 1
  result.add 0x17'u8           # ASC
  result.add 0x01'u8           # ASCQ
  result.add 0x30'u8           # reserved
  result.add 0x00'u8
  result.add 0x00'u8
  result.add 0x00'u8
  result.add 0x00'u8
  var lba = uint64(index) * 8'u64 + 0x1000'u64
  var shift = 56
  while shift >= 0:
    result.add byte((lba shr uint64(shift)) and 0xff'u64)
    shift -= 8

proc expectedLba(index: int): string =
  $(uint64(index) * 8'u64 + 0x1000'u64)

proc largeScanPage(): seq[byte] =
  ## The realistic complete background-scan page of exactly 49,172 bytes.
  var payload: seq[byte] = @[]
  # The status parameter: accumulated power-on minutes 3,600, status 0,
  # one scan performed, no progress, no medium scan performed.
  payload.add bytesOf("0000" & "03" & "0c" & "00000e10" & "00" & "00" &
                      "0001" & "ffff" & "0000")
  for index in 1 .. LargeEventCount:
    let event = largeEventPayload(index, 3600 + index)
    payload.add byte((index shr 8) and 0xff)
    payload.add byte(index and 0xff)
    payload.add 0x03'u8
    payload.add byte(event.len)
    payload.add event
  result = @[0x15'u8, 0x00'u8, byte((payload.len shr 8) and 0xff),
             byte(payload.len and 0xff)]
  result.add payload

## ---- observation truthfulness at the composition boundary -------------------
##
## The informational-exceptions observations are published by the production
## composition, not by the decoder alone, so every witness below drives
## `runDiagnosticComposition` and reads the observation the report actually
## carries. The rule the file pins: a field the page did not establish is never
## published as an observed value, and a value the page did establish - a zero
## among them - is never published as unavailable.

proc findObservation(observations: seq[Observation], name: string):
    tuple[found: bool, status: ObservationStatus, value: string] =
  ## The observation with the given name, exactly as the report published it.
  for observation in observations:
    if observation.name == name:
      return (true, observation.status, observation.value)
  (false, osUnavailable, "")

proc expectObservation(t: TestSuite, label, name: string,
                       report: DiagnosticReport,
                       expectedStatus: ObservationStatus,
                       expectedValue: string) =
  ## Assert one published observation's presence, status and value.
  let found = findObservation(report.observations, name)
  t.check(label & " is published", found.found)
  t.checkEq(label & " status is " & statusName(expectedStatus),
            statusName(found.status), statusName(expectedStatus))
  t.checkEq(label & " value", found.value, expectedValue)

proc checkNoFabricatedValues(t: TestSuite, label: string,
                             report: DiagnosticReport) =
  ## Every observed observation carries a value, and no informational-exception
  ## field that is unavailable or invalid carries one: absence is never a zero
  ## and never an observed empty string.
  var observedEmpty = 0
  var unavailableCarrier = 0
  for observation in report.observations:
    if observation.status == osObserved and observation.value.len == 0:
      inc observedEmpty
    elif observation.status in {osUnavailable, osInvalid} and
         observation.name.startsWith("scsi.informational") and
         observation.value.len > 0:
      inc unavailableCarrier
  t.checkEq(label & " publishes no observed empty value", observedEmpty, 0)
  t.checkEq(label & " carries no value for an unavailable field",
            unavailableCarrier, 0)

proc ieComposition(response: ScsiResponse): DiagnosticReport =
  ## The production composition of one informational-exceptions question,
  ## answered by exactly the given transport response.
  let transport: DiagnosticTransport =
    proc (built: BuiltCommand, text: string): ScsiResponse = response
  let plan = DiagnosticQuestionSet(questions: @[
    DiagnosticQuestion(name: InformationalExceptionsCanonicalName,
      page: PageIdentity(pageCode: 0x2f, subpageCode: 0x00),
      command: scan(0x2f, 0x00, 1024))])
  runDiagnosticComposition(transport, device(), plan, clock())

proc unattemptedInfoReport(): DiagnosticReport =
  ## A plan whose informational-exceptions question lies beyond the command
  ## bound, so the composition never attempts it at all.
  var questions: seq[DiagnosticQuestion] = @[]
  for index in 1 .. MaxDiagnosticCommands:
    questions.add DiagnosticQuestion(name: "write_errors",
      page: PageIdentity(pageCode: 0x02, subpageCode: 0x00),
      command: scan(0x02, 0x00, 1024))
  questions.add DiagnosticQuestion(name: InformationalExceptionsCanonicalName,
    page: PageIdentity(pageCode: 0x2f, subpageCode: 0x00),
    command: scan(0x2f, 0x00, 1024))
  let transport: DiagnosticTransport =
    proc (built: BuiltCommand, text: string): ScsiResponse =
      completed(bytesOf("0200" & "0008" & "0000" & "00" & "04" & "0000002a"),
                built.transferLength)
  runDiagnosticComposition(transport, device(),
                           DiagnosticQuestionSet(questions: questions), clock())

proc selfTestPageOf(slots: seq[string]): seq[byte] =
  ## A self-test page carrying exactly the given twenty-byte slot literals and
  ## nothing else, so a witness controls the slot identities.
  result = bytesOf("1000" & (20 * slots.len).toHex(4))
  for slot in slots:
    result.add bytesOf(slot)

const AscName = "scsi.informational_exception_asc"
const AscqName = "scsi.informational_exception_ascq"
const InfoTemperatureName = "scsi.informational_exceptions_temperature"

proc observationWitnesses(t: TestSuite) =
  ## E01-E10: informational-exceptions presence and status at the production
  ## composition boundary. F01-F03: the duplicate self-test identity.
  #
  # E01: a page that was never attempted.
  let unattempted = unattemptedInfoReport()
  expectObservation(t, "E01 the unattempted ASC", AscName, unattempted,
                    osUnavailable, "")
  expectObservation(t, "E01 the unattempted ASCQ", AscqName, unattempted,
                    osUnavailable, "")
  expectObservation(t, "E01 the unattempted temperature", InfoTemperatureName,
                    unattempted, osUnavailable, "")
  checkNoFabricatedValues(t, "E01", unattempted)

  # E02: a page refused at the guarded boundary.
  let refusal = ieComposition(refused())
  expectObservation(t, "E02 the refused ASC", AscName, refusal, osUnavailable, "")
  expectObservation(t, "E02 the refused ASCQ", AscqName, refusal,
                    osUnavailable, "")
  expectObservation(t, "E02 the refused temperature", InfoTemperatureName,
                    refusal, osUnavailable, "")
  checkNoFabricatedValues(t, "E02", refusal)

  # E03: a page the device rejected.
  let rejection = ieComposition(rejected())
  expectObservation(t, "E03 the rejected ASC", AscName, rejection,
                    osUnavailable, "")
  expectObservation(t, "E03 the rejected temperature", InfoTemperatureName,
                    rejection, osUnavailable, "")
  checkNoFabricatedValues(t, "E03", rejection)

  # E04: a page whose transfer failed.
  let failure = ieComposition(transportFailed())
  expectObservation(t, "E04 the failed-transfer ASC", AscName, failure,
                    osUnavailable, "")
  expectObservation(t, "E04 the failed-transfer temperature",
                    InfoTemperatureName, failure, osUnavailable, "")
  checkNoFabricatedValues(t, "E04", failure)

  # E05: an answered page that carries no parameter 0x0000 at all.
  let missing = ieComposition(completed(bytesOf("2f00" & "0000"), 1024))
  expectObservation(t, "E05 the missing-parameter ASC", AscName, missing,
                    osUnavailable, "")
  expectObservation(t, "E05 the missing-parameter ASCQ", AscqName, missing,
                    osUnavailable, "")
  expectObservation(t, "E05 the missing-parameter temperature",
                    InfoTemperatureName, missing, osUnavailable, "")
  checkNoFabricatedValues(t, "E05", missing)

  # E06: a parameter that carries the ASC only.
  let ascOnly = ieComposition(
    completed(bytesOf("af00" & "0005" & "0000" & "03" & "01" & "03"), 1024))
  expectObservation(t, "E06 the ASC-only ASC", AscName, ascOnly, osObserved,
                    "0x03")
  expectObservation(t, "E06 the ASC-only ASCQ", AscqName, ascOnly,
                    osUnavailable, "")
  expectObservation(t, "E06 the ASC-only temperature", InfoTemperatureName,
                    ascOnly, osUnavailable, "")
  checkNoFabricatedValues(t, "E06", ascOnly)

  # E07: a parameter that carries ASC and ASCQ but no temperature at all.
  let noTemperature = ieComposition(
    completed(bytesOf("af00" & "0006" & "0000" & "03" & "02" & "0311"), 1024))
  expectObservation(t, "E07 the ASC/ASCQ ASC", AscName, noTemperature,
                    osObserved, "0x03")
  expectObservation(t, "E07 the ASC/ASCQ ASCQ", AscqName, noTemperature,
                    osObserved, "0x11")
  expectObservation(t, "E07 the ASC/ASCQ temperature", InfoTemperatureName,
                    noTemperature, osUnavailable, "")
  checkNoFabricatedValues(t, "E07", noTemperature)

  # E08: the zero temperature encoding. The standard gives 0x00 to the
  # saturated "at or below zero degrees Celsius" reading, not to an absence, so
  # the ASC and ASCQ are established and the temperature is an observation with
  # a lower bound rather than a missing field.
  let saturatedZero = ieComposition(
    completed(bytesOf("af00" & "0007" & "0000" & "03" & "03" & "031100"), 1024))
  expectObservation(t, "E08 the saturated-zero ASC", AscName, saturatedZero,
                    osObserved, "0x03")
  expectObservation(t, "E08 the saturated-zero ASCQ", AscqName, saturatedZero,
                    osObserved, "0x11")
  expectObservation(t, "E08 the saturated-zero temperature",
                    InfoTemperatureName, saturatedZero, osObserved, "0")
  checkNoFabricatedValues(t, "E08", saturatedZero)
  let saturatedJson = toJson(saturatedZero)["observations"]
  var saturatedTemperatureStatus = ""
  for observation in saturatedJson:
    if observation["name"].getStr == InfoTemperatureName:
      saturatedTemperatureStatus = observation["status"].getStr
  t.checkEq("E08 the document publishes the saturated zero as observed",
            saturatedTemperatureStatus, statusName(osObserved))

  # E09: a valid zero-valued ASC/ASCQ is an observation, not an absence. The
  # same page reports the zero temperature sentinel, so the pair is observed
  # while the temperature is not - the two facts are independent.
  let zeros = ieComposition(
    completed(bytesOf("af00" & "0008" & "0000" & "03" & "04" & "00000000"), 1024))
  expectObservation(t, "E09 the zero ASC", AscName, zeros, osObserved, "0x00")
  expectObservation(t, "E09 the zero ASCQ", AscqName, zeros, osObserved, "0x00")
  expectObservation(t, "E09 the saturated-zero page temperature",
                    InfoTemperatureName, zeros, osObserved, "0")
  checkNoFabricatedValues(t, "E09", zeros)

  # E10: the physical page's measured temperature is observed, and its zero
  # ASC/ASCQ stay observed zeroes.
  let physical = ieComposition(completed(captured("cmd-13"), 1024))
  expectObservation(t, "E10 the physical ASC", AscName, physical, osObserved,
                    "0x00")
  expectObservation(t, "E10 the physical ASCQ", AscqName, physical, osObserved,
                    "0x00")
  expectObservation(t, "E10 the physical temperature", InfoTemperatureName,
                    physical, osObserved, "29")
  checkNoFabricatedValues(t, "E10", physical)

  # F01-F03: one slot identity published twice. The code is the identity of the
  # slot, so an unused slot does not excuse a repetition and neither does an
  # established one: in every combination neither occurrence is the answer.
  let unusedSlot = selfTestSlot(1, 0, 0, 0, "0000000000000000")
  let establishedSlot = selfTestSlot(1, 0x00, 0, 42, AllOnes)
  let unusedPair = decodeSelfTestHistory(selfTestPageOf(@[unusedSlot,
                                                           unusedSlot]))
  t.checkEq("F01 an unused/unused repetition allocates two slots",
            unusedPair.slots.len, 2)
  t.checkEq("F01 the first unused repetition is a duplicate",
            unusedPair.slots[0].state, stsDuplicate)
  t.checkEq("F01 the second unused repetition is a duplicate",
            unusedPair.slots[1].state, stsDuplicate)
  t.checkEq("F01 the unused repetition establishes no test",
            unusedPair.established, 0)
  t.checkEq("F01 the repetition leaves no unused slot", unusedPair.unusedSlots, 0)
  t.check("F01 the repetition is not a complete roster", not unusedPair.complete)

  let unusedEstablished = decodeSelfTestHistory(selfTestPageOf(@[
    unusedSlot, establishedSlot]))
  t.checkEq("F02 an unused/established repetition is a duplicate",
            unusedEstablished.slots[0].state, stsDuplicate)
  t.checkEq("F02 the established repetition is a duplicate",
            unusedEstablished.slots[1].state, stsDuplicate)
  t.checkEq("F02 the repetition establishes no test",
            unusedEstablished.established, 0)
  t.checkEq("F02 the repetition publishes no entry", unusedEstablished.entries.len,
            0)
  t.checkEq("F02 the repetition leaves no unused slot",
            unusedEstablished.unusedSlots, 0)
  t.check("F02 the repetition is not a complete roster",
          not unusedEstablished.complete)
  t.check("F02 the repetition is reported as such",
          unusedEstablished.detail.contains("repeat a parameter code"))

  let establishedUnused = decodeSelfTestHistory(selfTestPageOf(@[
    establishedSlot, unusedSlot]))
  t.checkEq("F03 an established/unused repetition is a duplicate",
            establishedUnused.slots[0].state, stsDuplicate)
  t.checkEq("F03 the trailing unused repetition is a duplicate",
            establishedUnused.slots[1].state, stsDuplicate)
  t.checkEq("F03 the repetition demotes the established test",
            establishedUnused.established, 0)
  t.checkEq("F03 the repetition publishes no entry",
            establishedUnused.entries.len, 0)
  t.check("F03 the repetition is not a complete roster",
          not establishedUnused.complete)

  # F02 (composition): the roster observation is invalid with no value, and no
  # per-slot observation is published for a slot that established nothing.
  let duplicateTransport: DiagnosticTransport =
    proc (built: BuiltCommand, text: string): ScsiResponse =
      completed(selfTestPageOf(@[unusedSlot, establishedSlot]),
                built.transferLength)
  let duplicatePlan = DiagnosticQuestionSet(questions: @[
    DiagnosticQuestion(name: "self_test_results",
      page: PageIdentity(pageCode: 0x10, subpageCode: 0x00),
      command: scan(0x10, 0x00, 1024))])
  let duplicateReport = runDiagnosticComposition(duplicateTransport, device(),
                                                 duplicatePlan, clock())
  var perSlot = 0
  for observation in duplicateReport.observations:
    if observation.name.startsWith("scsi.self_test_") and
       observation.name != "scsi.self_test_entries":
      inc perSlot
  let roster = findObservation(duplicateReport.observations,
                               "scsi.self_test_entries")
  t.checkEq("F02 the composition publishes no per-slot result", perSlot, 0)
  t.checkEq("F02 the composition roster is invalid",
            statusName(roster.status), statusName(osInvalid))
  t.checkEq("F02 the composition roster carries no count", roster.value, "")

proc largeResponseWitnesses(t: TestSuite) =
  ## L01-L07: the realistic 49,172-byte page through the production seams.
  let page = largeScanPage()
  t.checkEq("L01 the realistic page is 49,172 bytes", page.len,
            LargeDeclaredTotal)

  # L02: the page grammar parses the whole roster. The parameter bound is
  # explicit and finite, and it admits the realistic roster.
  let parsed = parseLogPage(page, 0x15, 0x00)
  t.check("L02 the realistic page is complete", parsed.complete)
  t.check("L02 the realistic page is not truncated", not parsed.truncated)
  t.check("L02 the realistic page is not malformed", not parsed.malformed)
  t.checkEq("L02 the realistic page carries its whole roster",
            parsed.parameters.len, LargeEventCount + 1)
  t.checkEq("L02 the declared length is the header payload",
            parsed.declaredLength, 49168)
  t.checkEq("L02 the available length is the header payload",
            parsed.availableLength, 49168)

  # L03: the decoder conserves every event, in order, with its own address.
  let scanResult = decodeBackgroundScan(parsed)
  t.check("L03 the realistic page establishes its status",
          scanResult.statusPresent)
  t.checkEq("L03 the realistic page carries every event",
            scanResult.events.len, LargeEventCount)
  t.check("L03 the realistic page is a complete roster",
          scanResult.eventsComplete)
  t.checkEq("L03 the realistic page is observed", scanResult.outcome, doObserved)
  var conserved = true
  var seen: seq[string] = @[]
  var allDistinct = true
  for index in 0 ..< scanResult.events.len:
    let event = scanResult.events[index]
    if event.index != index + 1 or event.lba != expectedLba(index + 1) or
       event.accumulatedPowerOnMinutes != $(3600 + index + 1):
      conserved = false
      break
    if event.lba in seen:
      allDistinct = false
    else:
      seen.add event.lba
  t.check("L03 every event keeps its code, hours and address in order",
          conserved)
  t.checkEq("L03 the roster counts every event once", seen.len, LargeEventCount)
  t.check("L03 no event address is duplicated", allDistinct)

  # L04: the bounded acquisition acquires the whole page. The planned command
  # is answered with the physical capture's 1,024-byte prefix, and the one
  # permitted expansion is answered with the realistic page.
  let question = scan(0x15, 0x00, 1024)
  var issued = 0
  var allocations: seq[int] = @[]
  let realistic = proc (built: BuiltCommand, text: string): ScsiResponse =
    inc issued
    allocations.add built.transferLength
    if issued == 1: completed(captured("cmd-10"), built.transferLength)
    else: completed(page, built.transferLength)
  let acquired = acquire(realistic, question, clock, EvidenceBudget)
  t.checkEq("L04 the realistic page takes the one permitted expansion",
            issued, 2)
  t.checkEq("L04 the expansion asks for the declared allocation",
            (if allocations.len > 1: allocations[1] else: -1), LargeDeclaredTotal)
  t.checkEq("L04 the expansion is the authoritative answer",
            acquired.authoritative, 2)
  t.checkEq("L04 the acquisition states no limit", acquired.limit, alNone)
  t.checkEq("L04 the acquired response is the whole page", acquired.raw.len,
            LargeDeclaredTotal)
  t.check("L04 the acquired page is a complete roster",
          decodeBackgroundScan(parseLogPage(acquired.raw, 0x15, 0x00)).eventsComplete)

  # L05: the whole composition conserves the roster and retains the whole
  # response as command evidence.
  var composed = 0
  let compositionTransport: DiagnosticTransport =
    proc (built: BuiltCommand, text: string): ScsiResponse =
      inc composed
      if composed == 1: completed(captured("cmd-10"), built.transferLength)
      else: completed(page, built.transferLength)
  let plan = DiagnosticQuestionSet(questions: @[
    DiagnosticQuestion(name: "background_scan",
      page: PageIdentity(pageCode: 0x15, subpageCode: 0x00),
      command: scan(0x15, 0x00, 1024))])
  let report = runDiagnosticComposition(compositionTransport, device(), plan,
                                        clock())
  t.checkEq("L05 the composition conserves every event",
            report.backgroundScan.events.len, LargeEventCount)
  t.check("L05 the composition reports a complete roster",
          report.backgroundScan.eventsComplete)
  t.checkEq("L05 the composition counts two transport commands",
            report.assessment.transportCommands, 2)
  t.checkEq("L05 the composition counts one expansion",
            report.assessment.acquisitionExpansions, 1)
  t.checkEq("L05 the composition answers its only question",
            report.assessment.answeredQuestions, 1)
  t.checkEq("L05 both commands keep their evidence", report.commandEvidence.len, 2)
  let retained =
    if report.commandEvidence.len > 1: report.commandEvidence[1]
    else: report.commandEvidence[0]
  t.checkEq("L05 the expansion evidence keeps every response byte",
            retained.rawLength, LargeDeclaredTotal)
  t.checkEq("L05 the preserved bytes are the whole response",
            retained.availableLength, LargeDeclaredTotal)
  t.check("L05 the expansion evidence is not truncated", not retained.truncated)
  t.checkEq("L05 the expansion evidence preserves the whole literal",
            retained.rawHex.len, LargeDeclaredTotal * 2)

  # L06: the published document conserves the roster member for member.
  let document = toJson(report)
  let published = document["background_scan"]["events"]
  t.checkEq("L06 the document publishes every event", published.len,
            LargeEventCount)
  var publishedConserved = true
  for index in 0 ..< published.len:
    if published[index]["lba"].getStr != expectedLba(index + 1):
      publishedConserved = false
      break
  t.check("L06 the document keeps every event address in order",
          publishedConserved)
  t.check("L06 the document states the event roster is complete",
          document["background_scan"]["events_complete"].getBool)

  # L07: the bound is explicit and finite, and no admissible response can
  # reach it. The declared page length is a sixteen-bit field, so the largest
  # admissible parameter count is 65,535 div 4 = 16,383 minimal parameters; the
  # bound must exceed that, or a protocol-correct page would be refused. The
  # extreme admissible page is parsed here and is complete.
  t.check("L07 the parameter bound is finite", MaxLogParameters > 0)
  t.check("L07 the bound exceeds the largest admissible parameter count",
          MaxLogParameters > (65535 div 4))
  let maximal = 65532 div 4          # 16,383 minimal parameters in 65,532 bytes
  var maximalPayload: seq[byte] = @[]
  for code in 1 .. maximal:
    maximalPayload.add byte((code shr 8) and 0xff)
    maximalPayload.add byte(code and 0xff)
    maximalPayload.add 0x03'u8
    maximalPayload.add 0x00'u8
  var extreme = @[0x15'u8, 0x00'u8,
                  byte((maximalPayload.len shr 8) and 0xff),
                  byte(maximalPayload.len and 0xff)]
  extreme.add maximalPayload
  let bounded = parseLogPage(extreme, 0x15, 0x00)
  t.check("L07 the largest admissible page is complete", bounded.complete)
  t.checkEq("L07 the largest admissible page parses every parameter",
            bounded.parameters.len, maximal)
  t.checkEq("L07 the largest admissible page declares the parsed payload",
            bounded.declaredLength, maximal * 4)
  # The realistic roster is larger than the retirement bound of the incumbent
  # parser, so the corrected bound is what admits it: a witness of the
  # correction itself, not of the arithmetic alone.
  t.check("L07 the realistic roster exceeds the retired 512-parameter bound",
          parsed.parameters.len > 512)

proc accountingWitnesses(t: TestSuite) =
  ## G01-G05: the accounting of one operation, at the production seams.
  # G01: both responses of one logical question are charged to the retention
  # budget. The pair is 1,024 + 49,172 = 50,196 bytes, so a budget that covers
  # only the expansion must refuse it.
  let pairQuestion = scan(0x15, 0x00, 1024)
  var tightIssued = 0
  let tightTransport = proc (built: BuiltCommand, text: string): ScsiResponse =
    inc tightIssued
    if tightIssued == 1: completed(captured("cmd-10"), built.transferLength)
    else: completed(largeScanPage(), built.transferLength)
  let tight = acquire(tightTransport, pairQuestion, clock, 50195)
  t.checkEq("G01 a budget covering only the expansion refuses it",
            tight.limit, alEvidenceBudget)
  t.checkEq("G01 the refused expansion reached no transport", tightIssued, 1)
  t.checkEq("G01 the first response remains the evidence", tight.attempts.len, 1)
  var exactIssued = 0
  let exactTransport = proc (built: BuiltCommand, text: string): ScsiResponse =
    inc exactIssued
    if exactIssued == 1: completed(captured("cmd-10"), built.transferLength)
    else: completed(largeScanPage(), built.transferLength)
  let exact = acquire(exactTransport, pairQuestion, clock, 50196)
  t.checkEq("G01 a budget covering both responses issues the expansion",
            exact.limit, alNone)
  t.checkEq("G01 both commands were issued", exactIssued, 2)

  # G02: an expansion the guarded boundary refused is not an issued expansion.
  let singlePlan = DiagnosticQuestionSet(questions: @[
    DiagnosticQuestion(name: "background_scan",
      page: PageIdentity(pageCode: 0x15, subpageCode: 0x00),
      command: scan(0x15, 0x00, 1024))])
  var refusedAttempts = 0
  let refusing = proc (built: BuiltCommand, text: string): ScsiResponse =
    inc refusedAttempts
    if refusedAttempts == 1: completed(captured("cmd-10"), built.transferLength)
    else: refused()
  let refusalReport = runDiagnosticComposition(refusing, device(), singlePlan,
                                               clock())
  t.checkEq("G02 a refused expansion is not an issued expansion",
            refusalReport.assessment.acquisitionExpansions, 0)
  t.checkEq("G02 the refused expansion is counted as refused",
            refusalReport.assessment.refusedExpansions, 1)
  t.checkEq("G02 the refused expansion is not a transport command",
            refusalReport.assessment.transportCommands, 1)
  t.checkEq("G02 the refused expansion leaves one question attempted",
            refusalReport.assessment.attemptedQuestions, 1)

  # G03: an issued expansion is counted as issued, and only as issued.
  var issuedAttempts = 0
  let expanding = proc (built: BuiltCommand, text: string): ScsiResponse =
    inc issuedAttempts
    if issuedAttempts == 1: completed(captured("cmd-10"), built.transferLength)
    else: completed(largeScanPage(), built.transferLength)
  let expandedReport = runDiagnosticComposition(expanding, device(), singlePlan,
                                                clock())
  t.checkEq("G03 an issued expansion is counted",
            expandedReport.assessment.acquisitionExpansions, 1)
  t.checkEq("G03 an issued expansion is not counted as refused",
            expandedReport.assessment.refusedExpansions, 0)
  t.checkEq("G03 the expansion is one further transport command",
            expandedReport.assessment.transportCommands, 2)
  t.checkEq("G03 the expansion answers the same one question",
            expandedReport.assessment.attemptedQuestions, 1)

  # G04: roster completion is derived from the logical-question accounting. The
  # roster is one question that cost two transport commands, so the execution
  # completed and its question count is the question count, not the command
  # count.
  let settledGuard = newOperationGuard(
    proc (): string = "", proc (): bool = false, proc (): int = 600000,
    QuestionTimeoutMs)
  var execution: DiagnosticExecution
  settleExecution(execution, settledGuard, singlePlan, expandedReport)
  t.checkEq("G04 the fully attempted roster completes", execution.stop, gsComplete)
  t.checkEq("G04 the question count is the logical question count",
            execution.questionsAsked, 1)
  t.checkEq("G04 the same roster cost two transport commands",
            expandedReport.assessment.transportCommands, 2)
  t.checkEq("G04 no question was left unattempted",
            expandedReport.assessment.unattemptedQuestions, 0)

  # G05: the offline reinterpretation separates the limitations it inherited
  # from the historical operation from the limits of the current reading, and
  # it does not modify the receipt it reads.
  let syntheticReceipt = parseJson("""{
    "schema_version": 1,
    "job_id": "job-synthetic",
    "operation": "sas_diagnostics",
    "limitations": ["a historical acquisition limitation"],
    "command_evidence": []
  }""")
  let derived = reinterpretReceipt(syntheticReceipt,
    ReinterpretationProvenance(receiptPath: "synthetic-receipt.json",
                               receiptDigest: "digest-of-the-input",
                               interpretationTimestamp: "2026-12-14T00:00:00Z"))
  # Under the corrected contract the receipt's own recorded limitation is
  # **historical-decoder provenance**, kept verbatim under
  # `historical_decoder_limitations`; it is not silently dropped and it is not
  # presented as a current inability. The acquisition limitation - here, that the
  # receipt carries no command evidence - is derived into its own list.
  t.checkEq("G05 the receipt's own recorded limitation is retained under " &
    "historical provenance",
    derived["historical_decoder_limitations"][0].getStr,
    "a historical acquisition limitation")
  var acquisitionNamesNoEvidence = false
  for limitation in derived["acquisition_limitations"]:
    if limitation.getStr.contains("carries no command evidence"):
      acquisitionNamesNoEvidence = true
  t.check("G05 the acquisition limitation is derived into its own list",
          acquisitionNamesNoEvidence)
  t.checkEq("G05 the inherited compatibility union is acquisition plus " &
    "historical provenance",
    derived["inherited_limitations"].len,
    derived["acquisition_limitations"].len +
      derived["historical_decoder_limitations"].len)
  t.checkEq("G05 the decoder limitations are a separate list",
    derived["decoder_limitations"].len, 5)
  t.checkEq("G05 the compatibility remainder is acquisition plus decoder",
    derived["remaining_limitations"].len,
    derived["acquisition_limitations"].len +
      derived["decoder_limitations"].len)
  var inheritedNamesDecoder = false
  for limitation in derived["inherited_limitations"]:
    if limitation.getStr.contains("informational-exceptions reading"):
      inheritedNamesDecoder = true
  t.check("G05 no decoder limitation is attributed to history",
          not inheritedNamesDecoder)
  t.checkEq("G05 the input receipt is not modified",
            syntheticReceipt["limitations"].len, 1)
  t.check("G05 a receipt without preserved self-test bytes carries no counts",
          not derived["correction"].hasKey("self_test_established_corrected"))

## ---- informational-exceptions protocol semantics -----------------------------
##
## The oracle for this group is external: Seagate SCSI Commands Reference Manual,
## Revision J, document 100293068, section 5.2.12, Table 312, page 338, read
## together with smartmontools scsiCheckIE(). Neither the decoder nor an earlier
## expectation of this file supplied these values.
##
## Table 312 says of the temperature byte: "Temperatures equal to or less than
## zero degrees Celsius shall be indicated by a value of zero", and "If the
## device server is unable to detect a valid temperature ... the value returned
## shall be FFh". It says of the ASC: "If the INFORMATIONAL EXCEPTION
## ADDITIONAL SENSE CODE field contains zero, no informational exception
## condition is pending and contents of the ... QUALIFIER field are
## unspecified."
##
## Unattempted, guard-refused, device-rejected and transport-failed commands are
## witnessed by E01-E04 and are deliberately not repeated here.

proc informationalExceptionsProtocolWitnesses(t: TestSuite) =
  # T01: an absent temperature field. The parameter establishes ASC and ASCQ and
  # carries no third data byte, so no reading exists and no encoding is kept.
  let absent = decodeInformationalExceptions(
    bytesOf("2f00" & "0006" & "0000" & "00" & "02" & "0000"))
  t.checkEq("T01 an absent temperature establishes no reading",
            absent.temperature, "")
  t.checkEq("T01 an absent temperature keeps no encoding",
            absent.temperatureRawEncoding, -1)
  t.check("T01 an absent temperature is not the unavailable sentinel",
          not absent.temperatureUnavailableSentinel)
  t.checkEq("T01 an absent field has no display text",
            informationalExceptionsTemperatureText(absent), "")

  # T02: the saturated zero encoding is an observation bounded above by zero,
  # published as such and never as an absence.
  let saturated = decodeInformationalExceptions(
    bytesOf("2f00" & "0008" & "0000" & "00" & "04" & "00000000"))
  t.checkEq("T02 the saturated zero is an observed reading",
            saturated.temperature, "0")
  t.checkEq("T02 the saturated zero keeps its raw encoding",
            saturated.temperatureRawEncoding, 0x00)
  t.check("T02 the saturated zero is marked at or below zero",
          saturated.temperatureAtOrBelowZero)
  t.check("T02 the saturated zero is not the sentinel",
          not saturated.temperatureUnavailableSentinel)
  t.checkEq("T02 the saturated zero is displayed as a bound",
            informationalExceptionsTemperatureText(saturated), "≤ 0")

  # T03: an ordinary positive reading, exact.
  let ordinary = decodeInformationalExceptions(
    bytesOf("2f00" & "0008" & "0000" & "00" & "04" & "00002100"))
  t.checkEq("T03 0x21 is 33 degrees", ordinary.temperature, "33")
  t.check("T03 an ordinary reading is not bounded at zero",
          not ordinary.temperatureAtOrBelowZero)
  t.checkEq("T03 an ordinary reading is displayed exactly",
            informationalExceptionsTemperatureText(ordinary), "33")

  # T04: the highest non-sentinel encoding stays an exact observation. A
  # plausibility filter that discarded it would delete valid evidence.
  let highest = decodeInformationalExceptions(
    bytesOf("2f00" & "0008" & "0000" & "00" & "04" & "0000fe00"))
  t.checkEq("T04 the highest non-sentinel encoding is 254",
            highest.temperature, "254")
  t.check("T04 the highest non-sentinel encoding is not the sentinel",
          not highest.temperatureUnavailableSentinel)
  t.checkEq("T04 the highest non-sentinel encoding keeps its raw value",
            highest.temperatureRawEncoding, 0xfe)

  # T05: the unavailable sentinel states that the device could not detect a
  # valid temperature, so no measurement exists - and the raw encoding is kept
  # so a reader can see which byte produced the absence.
  let sentinelBytes = bytesOf("2f00000800000004" & "0000ff00")
  let sentinel = decodeInformationalExceptions(sentinelBytes)
  t.checkEq("T05 the sentinel establishes no reading", sentinel.temperature,
            "")
  t.check("T05 the sentinel is marked unavailable",
          sentinel.temperatureUnavailableSentinel)
  t.checkEq("T05 the sentinel keeps its raw encoding",
            sentinel.temperatureRawEncoding, 0xff)
  t.checkEq("T05 the sentinel has no display text",
            informationalExceptionsTemperatureText(sentinel), "")
  let sentinelReport = ieComposition(completed(sentinelBytes, 1024))
  expectObservation(t, "T05 the sentinel temperature observation",
                    InfoTemperatureName, sentinelReport, osUnavailable, "")
  checkNoFabricatedValues(t, "T05", sentinelReport)

  # T06: a malformed parameter is not promoted to a page because one field can
  # be decoded.
  let malformed = decodeInformationalExceptions(
    bytesOf("2f00" & "0006" & "0000" & "00" & "3f" & "0000"))
  t.checkEq("T06 a parameter that runs past the page is malformed",
            malformed.outcome, doMalformed)
  t.checkEq("T06 a malformed parameter establishes no ASC", malformed.asc, -1)
  t.checkEq("T06 a malformed parameter establishes no temperature",
            malformed.temperature, "")

  # T07: a truncated response is truncated, and the fields its bytes do
  # establish are still established: structure and interpretation stay separate.
  let truncated = decodeInformationalExceptions(
    bytesOf("2f00" & "0010" & "0000" & "00" & "04" & "00001d00"))
  t.checkEq("T07 a short response is truncated", truncated.outcome, doTruncated)
  t.checkEq("T07 a truncated response still establishes its temperature",
            truncated.temperature, "29")

  # X01: an observed zero ASC with a zero qualifier reports no exception.
  let zeroZero = decodeInformationalExceptions(
    bytesOf("2f00" & "0008" & "0000" & "00" & "04" & "00001d00"))
  t.check("X01 00/00 reports no exception", zeroZero.noExceptionReported)
  t.check("X01 00/00 reports no exception condition",
          not zeroZero.reportedException)

  # X02: a zero ASC decides the question on its own. Table 312 states that when
  # the ASC is zero the qualifier's contents are unspecified, so a nonzero
  # qualifier beside a zero ASC is preserved and is NOT an exception.
  let zeroSeventeen = decodeInformationalExceptions(
    bytesOf("2f00" & "0008" & "0000" & "00" & "04" & "00171d00"))
  t.check("X02 00/17 reports no exception", zeroSeventeen.noExceptionReported)
  t.check("X02 00/17 is not a reported exception",
          not zeroSeventeen.reportedException)
  t.checkEq("X02 00/17 keeps the raw qualifier", zeroSeventeen.ascq, 0x17)
  t.check("X02 the qualifier beside a zero ASC has no specified meaning",
          not zeroSeventeen.ascqMeaningEstablished)

  # X03: a nonzero ASC is an informational exception, with its qualifier.
  let fiveDZeroZero = decodeInformationalExceptions(
    bytesOf("2f00" & "0008" & "0000" & "00" & "04" & "5d001d00"))
  t.check("X03 5D/00 reports an exception", fiveDZeroZero.reportedException)
  t.check("X03 5D/00 is not a normal page",
          not fiveDZeroZero.noExceptionReported)
  t.check("X03 5D/00 carries a qualified condition",
          fiveDZeroZero.ascqMeaningEstablished)

  let fiveDTen = decodeInformationalExceptions(
    bytesOf("2f00" & "0008" & "0000" & "00" & "04" & "5d101d00"))
  t.check("X04 5D/10 reports an exception", fiveDTen.reportedException)
  t.checkEq("X04 5D/10 keeps its qualifier", fiveDTen.ascq, 0x10)
  t.check("X04 5D/10 carries a qualified condition",
          fiveDTen.ascqMeaningEstablished)

  # X05: no ASC at all. The exception status is indeterminate and neither claim
  # is made.
  let noAsc = decodeInformationalExceptions(
    bytesOf("2f00" & "0004" & "0000" & "00" & "00"))
  t.checkEq("X05 a parameter without data establishes no ASC", noAsc.asc, -1)
  t.check("X05 an absent ASC claims no exception absence",
          not noAsc.noExceptionReported)
  t.check("X05 an absent ASC claims no exception",
          not noAsc.reportedException)

  # X06: a nonzero ASC with no qualifier. The condition is reported; the absent
  # qualifier is not invented.
  let noQualifier = decodeInformationalExceptions(
    bytesOf("2f00" & "0005" & "0000" & "00" & "01" & "03"))
  t.check("X06 an ASC without a qualifier still reports the exception",
          noQualifier.reportedException)
  t.checkEq("X06 an absent qualifier stays absent", noQualifier.ascq, -1)
  t.check("X06 an absent qualifier is not invented",
          not noQualifier.ascqMeaningEstablished)

  # X07: the parameter that carries these fields is absent altogether. The page
  # is unavailable, which is not the same as a page reporting nothing.
  let noParameter = decodeInformationalExceptions(bytesOf("2f000000"))
  t.checkEq("X07 a page without parameter 0x0000 is unavailable",
            noParameter.outcome, doUnavailable)
  t.check("X07 an unavailable parameter claims no exception absence",
          not noParameter.noExceptionReported)

## ---- evidence-derived offline reinterpretation -------------------------------
##
## `reinterpretReceipt` is a pure function over a parsed receipt, so everything it
## publishes about history must come from that receipt. The rule these witnesses
## pin: an inherited limitation is stated only when the input evidence
## establishes it, a complete acquired roster is not called incomplete, a missing
## log is not a log containing zero events, and an unavailable count is never a
## zero count.

proc syntheticDecoderCommit(): string =
  ## A full forty-hexadecimal-character decoder implementation identity, the
  ## shape a real reading carries. It is synthetic but well-formed, so the
  ## provenance witness exercises the established-commit branch.
  "0123456789abcdef0123456789abcdef01234567"

proc provenance(): ReinterpretationProvenance =
  ## A provenance whose interpretation instant is **later** than the source
  ## acquisition (the historical receipt was observed at 2026-12-14T12:27:10Z),
  ## so it never claims a reading produced before the bytes it reads. The
  ## decoder commit binds the reading to a full implementation identity.
  ReinterpretationProvenance(receiptPath: "synthetic-receipt.json",
                             receiptDigest: "digest-of-the-input",
                             interpretationTimestamp: "2026-12-14T21:00:00Z",
                             decoderImplementationCommit: syntheticDecoderCommit(),
                             reproducibilityTimestamp: "")

proc unestablishedProvenance(): ReinterpretationProvenance =
  ## A provenance that establishes neither the interpretation instant nor the
  ## decoder commit, so the document must say so rather than invent either.
  ReinterpretationProvenance(receiptPath: "synthetic-receipt.json",
                             receiptDigest: "digest-of-the-input",
                             interpretationTimestamp: "",
                             decoderImplementationCommit: "",
                             reproducibilityTimestamp: "")

proc capturedHex(id: string): string =
  ## The response bytes the historical receipt preserved for one command, as the
  ## hexadecimal text a receipt carries.
  let document = fixture()
  for command in document["commands"]:
    if command["id"].getStr == id:
      return command["raw_hex"].getStr
  ""

proc evidenceRow(command, outcome, support, rawHex: string): JsonNode =
  ## One command-evidence row with the fields a receipt actually carries.
  result = %*{"id": "cmd-x", "command": command, "outcome": outcome,
              "support": support}
  if rawHex.len > 0:
    result["raw_hex"] = %newJString(rawHex)

proc receiptWith(rows: seq[JsonNode]): JsonNode =
  ## A receipt carrying exactly the given command-evidence rows.
  result = %*{"schema_version": 1, "job_id": "job-synthetic",
              "operation": "sas_diagnostics"}
  var evidence = newJArray()
  for row in rows:
    evidence.add row
  result["command_evidence"] = evidence

proc inheritedText(document: JsonNode): string =
  ## Every inherited limitation joined, so a witness can assert about the whole
  ## list without depending on its order.
  var parts: seq[string] = @[]
  for limitation in document["inherited_limitations"]:
    parts.add limitation.getStr
  parts.join("\n")

proc joinedArray(array: JsonNode): string =
  ## A JSON array of strings joined into one text, so a witness can assert on a
  ## named limitation list without depending on its order.
  var parts: seq[string] = @[]
  if array.kind == JArray:
    for item in array:
      parts.add item.getStr
  parts.join("\n")

proc reinterpretationWitnesses(t: TestSuite) =
  # U01: the historical physical evidence. The bytes are the ones the fixture
  # preserved and the outcomes and support are the ones the receipt recorded, so
  # this is the reading of that operation rather than of a device it does not
  # describe.
  let physical = reinterpretReceipt(receiptWith(@[
    evidenceRow("LOG SENSE 0x15/0x00", "truncated", "observed_supported",
                capturedHex("cmd-10")),
    evidenceRow("LOG SENSE 0x15/0x01", "device_rejected", "observed_unsupported",
                ""),
    evidenceRow("LOG SENSE 0x2F/0x00", "observed", "observed_supported",
                capturedHex("cmd-13"))]), provenance())
  let physicalInherited = inheritedText(physical)
  let physicalScan = physical["corrected_observations"]["background_scan"]
  t.checkEq("U01 the acquired bytes are stated",
            physicalScan["captured_bytes"].getInt, 1024)
  t.checkEq("U01 the declared total is stated",
            physicalScan["declared_total_bytes"].getInt, 49172)
  t.checkEq("U01 the unretrieved bytes are stated",
            physicalScan["unretrieved_bytes"].getInt, 48148)
  t.checkEq("U01 the acquired roster is the 41 preserved events",
            physicalScan["events"].getInt, 41)
  t.check("U01 the acquired roster is not complete",
          not physicalScan["events_complete"].getBool)
  t.check("U01 the prefix statement is inherited from the evidence",
          physicalInherited.contains("retrieved a prefix"))
  t.check("U01 the unsupported capability is stated as unsupported",
          physicalInherited.contains("conclusively rejected") and
            physicalInherited.contains("unsupported"))
  t.checkEq("U01 an unavailable count is never a zero count",
            physical["corrected_observations"]["pending_defects"]["count"].getStr,
            "")
  t.check("U01 the unavailable count is not observed",
          not physical["corrected_observations"]["pending_defects"]["count_observed"].getBool)
  let physicalInfo = physical["corrected_observations"]["informational_exceptions"]
  t.checkEq("U01 the physical page reports ASC 0x00", physicalInfo["asc"].getStr,
            "0x00")
  t.checkEq("U01 the physical page reports raw ASCQ 0x00",
            physicalInfo["ascq"].getStr, "0x00")
  t.checkEq("U01 the physical page reports 29 degrees",
            physicalInfo["temperature"].getStr, "29")
  t.check("U01 the physical page reports no informational exception",
          physicalInfo["no_exception_reported"].getBool)
  t.checkEq("U01 the document is explicitly offline",
            physical["origin"].getStr, "offline_reinterpretation")

  # U02: a receipt with no command evidence acquires no device-specific claim.
  let empty = reinterpretReceipt(parseJson("{}"), provenance())
  t.checkEq("U02 an empty receipt inherits no device-specific limitation",
            empty["inherited_limitations"].len, 1)
  let emptyInherited = inheritedText(empty)
  t.check("U02 the empty receipt states only that it carries no evidence",
          emptyInherited.contains("carries no command evidence"))
  for forbidden in ["conclusively rejected", "retrieved a prefix",
                    "remains incomplete", "unsupported"]:
    t.check("U02 an empty receipt does not claim " & forbidden,
            not emptyInherited.contains(forbidden))

  # U03: a supported pending-defect measurement publishes the observed count and
  # inherits no pending-defect limitation.
  let supported = reinterpretReceipt(receiptWith(@[
    evidenceRow("LOG SENSE 0x15/0x01", "observed", "observed_supported",
                "1501" & "0008" & "0000" & "00" & "04" & "0000002a")]),
    provenance())
  t.check("U03 the supported measurement publishes an observed count",
          supported["corrected_observations"]["pending_defects"]["count_observed"].getBool)
  t.checkEq("U03 the observed count is the actual count",
            supported["corrected_observations"]["pending_defects"]["count"].getStr,
            "42")
  t.check("U03 a supported measurement inherits no pending-defect limitation",
          not inheritedText(supported).contains("pending-defect"))

  # U04: an inconclusive transport failure. The acquisition failed, so support is
  # unknown - which is not a statement that the capability is unsupported.
  let failed = reinterpretReceipt(receiptWith(@[
    evidenceRow("LOG SENSE 0x15/0x01", "transport_failed", "unknown", "")]),
    provenance())
  let failedInherited = inheritedText(failed)
  t.check("U04 a failed acquisition is reported as a failure",
          failedInherited.contains("acquisition failed"))
  t.check("U04 a failed acquisition leaves support unknown",
          failedInherited.contains("unknown"))
  t.check("U04 a failed acquisition does not claim unsupported",
          not failedInherited.contains("conclusively rejected"))
  t.checkEq("U04 a failed acquisition publishes no count",
            failed["corrected_observations"]["pending_defects"]["count"].getStr, "")

  # U05: a conclusive subpage rejection is an unsupported capability, and the
  # statement carries the provenance of the command that established it.
  let unsupported = reinterpretReceipt(receiptWith(@[
    evidenceRow("LOG SENSE 0x15/0x01", "device_rejected", "observed_unsupported",
                "")]), provenance())
  let unsupportedInherited = inheritedText(unsupported)
  t.check("U05 a conclusive rejection is stated as unsupported",
          unsupportedInherited.contains("conclusively rejected"))
  t.check("U05 the unsupported statement carries its source command",
          unsupportedInherited.contains("cmd-x"))
  t.checkEq("U05 an unsupported capability has no zero count",
            unsupported["corrected_observations"]["pending_defects"]["count"].getStr,
            "")
  let indeterminate = reinterpretReceipt(receiptWith(@[
    evidenceRow("LOG SENSE 0x15/0x01", "device_rejected", "advertised", "")]),
    provenance())
  t.check("U05 an inconclusive rejection leaves support indeterminate",
          inheritedText(indeterminate).contains("indeterminate"))

  # U06: a complete acquired roster is never called incomplete.
  let complete = reinterpretReceipt(receiptWith(@[
    evidenceRow("LOG SENSE 0x15/0x00", "observed", "observed_supported",
                CompleteScanPage)]), provenance())
  let completeInherited = inheritedText(complete)
  t.check("U06 a complete roster is not described as a prefix",
          not completeInherited.contains("retrieved a prefix"))
  t.check("U06 a complete roster carries no incompleteness claim",
          not completeInherited.contains("remains incomplete"))
  t.checkEq("U06 a complete roster retrieved every declared byte",
            complete["corrected_observations"]["background_scan"]["unretrieved_bytes"].getInt,
            0)

  # U07: the truncated roster is described as a prefix, with the arithmetic the
  # evidence makes unavoidable (witnessed through U01's scan document above).
  t.check("U07 the prefix statement states the unretrieved bytes",
          physicalInherited.contains("never retrieved"))
  t.check("U07 the prefix statement does not invent a lifetime claim",
          not physicalInherited.contains("recorded no further events"))

  # U08: no background-scan evidence at all. A missing log is not a log that
  # contains zero events.
  let noScan = reinterpretReceipt(receiptWith(@[
    evidenceRow("LOG SENSE 0x2F/0x00", "observed", "observed_supported",
                capturedHex("cmd-13"))]), provenance())
  let noScanInherited = inheritedText(noScan)
  t.check("U08 a missing log is reported as no evidence",
          noScanInherited.contains("carries no background-scan evidence"))
  t.check("U08 a missing log makes no zero-event claim",
          not noScanInherited.contains("zero events"))
  t.checkEq("U08 a missing log is unavailable",
            noScan["corrected_observations"]["background_scan"]["outcome"].getStr,
            "unavailable")

proc infoJsonOf(hex: string): JsonNode =
  ## The serialized informational-exceptions node of a production composition
  ## that received exactly these response bytes. It exercises `toJson`, the
  ## serializer the durable receipt and `attestation.report` carry.
  toJson(ieComposition(completed(bytesOf(hex), 1024)))["informational_exceptions"]

proc protocolSemanticsTemperatureWitnesses(t: TestSuite) =
  ## R01: the corrected temperature semantics survive the **production**
  ## serializer `toJson`, not only the internal decoder object.
  # Saturated zero: raw 0x00 is a bound at or below zero, never an exact 0 C.
  let saturated = infoJsonOf("2f00" & "0008" & "0000" & "00" & "04" & "00000000")
  t.checkEq("R01 the serialized saturated zero keeps its raw encoding",
            saturated["temperature_raw_encoding"].getInt, 0x00)
  t.check("R01 the serialized saturated zero is at or below zero",
          saturated["temperature_at_or_below_zero"].getBool)
  t.check("R01 the serialized saturated zero is not the sentinel",
          not saturated["temperature_unavailable"].getBool)
  t.checkEq("R01 the serialized saturated zero carries the bounded text",
            saturated["temperature"].getStr, "0")
  # Unavailable sentinel: raw 0xFF establishes no measurement at all.
  let sentinel = infoJsonOf("2f00000800000004" & "0000ff00")
  t.checkEq("R01 the serialized sentinel keeps its raw encoding",
            sentinel["temperature_raw_encoding"].getInt, 0xff)
  t.check("R01 the serialized sentinel is unavailable",
          sentinel["temperature_unavailable"].getBool)
  t.check("R01 the serialized sentinel is not at or below zero",
          not sentinel["temperature_at_or_below_zero"].getBool)
  t.checkEq("R01 the serialized sentinel establishes no reading",
            sentinel["temperature"].getStr, "")

proc protocolSemanticsQualifierWitnesses(t: TestSuite) =
  ## R01: the ordinary/missing temperature and the ASC/ASCQ qualifier decision
  ## survive `toJson`, and the offline `reinterpretReceipt` publishes the same
  ## four fields for the same captured bytes.
  # Ordinary reading: 0x21 is exactly 33 C and neither bound nor sentinel.
  let ordinary = infoJsonOf("2f00" & "0008" & "0000" & "00" & "04" & "00002100")
  t.checkEq("R01 the serialized ordinary reading keeps its raw encoding",
            ordinary["temperature_raw_encoding"].getInt, 0x21)
  t.checkEq("R01 the serialized ordinary reading carries its value",
            ordinary["temperature"].getStr, "33")
  t.check("R01 the serialized ordinary reading is not a bound",
          not ordinary["temperature_at_or_below_zero"].getBool)
  t.check("R01 the serialized ordinary reading is not the sentinel",
          not ordinary["temperature_unavailable"].getBool)
  # Missing temperature: no encoding kept, no reading invented.
  let missing = infoJsonOf("2f00" & "0006" & "0000" & "00" & "02" & "0000")
  t.checkEq("R01 the serialized missing temperature keeps no encoding",
            missing["temperature_raw_encoding"].getInt, -1)
  t.check("R01 the serialized missing temperature is not the sentinel",
          not missing["temperature_unavailable"].getBool)
  t.checkEq("R01 the serialized missing temperature establishes no reading",
            missing["temperature"].getStr, "")
  # ASC zero with a nonzero ASCQ: qualifier preserved, no meaning, no exception.
  let zeroSeventeen = infoJsonOf("2f00" & "0008" & "0000" & "00" & "04" & "00171d00")
  t.checkEq("R01 the serialized 00/17 publishes the raw qualifier",
            zeroSeventeen["ascq"].getStr, "0x17")
  t.check("R01 the serialized 00/17 establishes no qualifier meaning",
          not zeroSeventeen["ascq_meaning_established"].getBool)
  t.check("R01 the serialized 00/17 reports no exception",
          zeroSeventeen["no_exception_reported"].getBool and
            not zeroSeventeen["reported_exception"].getBool)
  # Nonzero ASC with qualifier: exception reported, qualifier meaning set.
  let fiveDTen = infoJsonOf("2f00" & "0008" & "0000" & "00" & "04" & "5d101d00")
  t.checkEq("R01 the serialized 5D/10 publishes the raw qualifier",
            fiveDTen["ascq"].getStr, "0x10")
  t.check("R01 the serialized 5D/10 establishes the qualifier meaning",
          fiveDTen["ascq_meaning_established"].getBool)
  t.check("R01 the serialized 5D/10 reports the exception",
          fiveDTen["reported_exception"].getBool)
  # Missing qualifier: absent and not invented, exception still reported.
  let noQualifier = infoJsonOf("2f00" & "0005" & "0000" & "00" & "01" & "03")
  t.checkEq("R01 the serialized missing qualifier stays absent",
            noQualifier["ascq"].getStr, "")
  t.check("R01 the serialized missing qualifier establishes no meaning",
          not noQualifier["ascq_meaning_established"].getBool)
  t.check("R01 the serialized missing qualifier still reports the exception",
          noQualifier["reported_exception"].getBool)
  # The offline reinterpretation publishes the same four fields.
  let derived = reinterpretReceipt(receiptWith(@[
    evidenceRow("LOG SENSE 0x2F/0x00", "observed", "observed_supported",
                "2f00" & "0008" & "0000" & "00" & "04" & "00000000")]),
    provenance())["corrected_observations"]["informational_exceptions"]
  t.checkEq("R01 the offline report publishes the raw encoding",
            derived["temperature_raw_encoding"].getInt, 0x00)
  t.check("R01 the offline report publishes the at-or-below-zero bound",
          derived["temperature_at_or_below_zero"].getBool)
  t.check("R01 the offline report publishes the sentinel decision",
          not derived["temperature_unavailable"].getBool)
  t.check("R01 the offline report publishes the qualifier decision",
          not derived["ascq_meaning_established"].getBool)

proc historicalProvenanceWitnesses(t: TestSuite) =
  ## R04 + R06: the derived document keeps the historical-decoder limitation
  ## under **historical provenance** (never as a current inability when the
  ## correction now succeeds), and carries the actual interpretation instant, the
  ## decoder identity, the full decoder implementation commit and an explicit
  ## offline origin.
  # A receipt carrying the exact old-decoder statement the C2 decoder superseded,
  # plus a page 0x2F response the corrected reading now decodes.
  var receipt = receiptWith(@[
    evidenceRow("LOG SENSE 0x2F/0x00", "observed", "observed_supported",
                capturedHex("cmd-13"))])
  var historicalLimits = newJArray()
  historicalLimits.add newJString("this decoder does not read the informational " &
    "exceptions log page, so no informational-exception observation is claimed " &
    "by this document")
  receipt["limitations"] = historicalLimits
  let derived = reinterpretReceipt(receipt, provenance())
  # R04: the historical statement is retained under historical provenance.
  t.check("R04 the historical-decoder limitation is retained under historical " &
    "provenance",
    joinedArray(derived["historical_decoder_limitations"]).contains(
      "does not read the informational exceptions log page"))
  # R04: it is NOT presented as a current inability: neither the current decoder
  # list nor the compatibility remainder names the page as unread.
  t.check("R04 the current decoder list does not claim the page is unread",
    not joinedArray(derived["decoder_limitations"]).contains(
      "does not read the informational exceptions log page"))
  t.check("R04 the compatibility remainder does not claim the page is unread",
    not joinedArray(derived["remaining_limitations"]).contains(
      "does not read the informational exceptions log page"))
  t.check("R04 the inherited compatibility union still carries it under " &
    "historical provenance",
    joinedArray(derived["inherited_limitations"]).contains(
      "does not read the informational exceptions log page"))
  # R04: the corrected reading in fact decodes the page the old decoder could not.
  t.checkEq("R04 the corrected reading decodes page 0x2F",
    derived["corrected_observations"]["informational_exceptions"]["outcome"].getStr,
    "observed")
  # R06: decoder identity, actual interpretation instant, commit and origin.
  let decoder = derived["decoder"]
  t.checkEq("R06 the decoder identity is published",
    decoder["identity"].getStr, "irk-scsi-diagnostic-offline-v1")
  t.check("R06 the actual interpretation instant is established",
    decoder["interpretation_timestamp_established"].getBool)
  t.checkEq("R06 the actual interpretation instant is the one supplied",
    decoder["interpretation_timestamp"].getStr, "2026-12-14T21:00:00Z")
  t.check("R06 the interpretation instant is not earlier than the acquisition " &
    "it reads (2026-12-14T12:27:10Z)",
    decoder["interpretation_timestamp"].getStr > "2026-12-14T12:27:10Z")
  t.check("R06 the decoder implementation commit is established",
    decoder["implementation_commit_established"].getBool)
  t.checkEq("R06 the decoder implementation commit is the full identity",
    decoder["implementation_commit"].getStr, syntheticDecoderCommit())
  t.checkEq("R06 the origin is an explicit offline reinterpretation",
    derived["origin"].getStr, "offline_reinterpretation")
  t.check("R06 the offline flag is set", derived["offline"].getBool)
  t.checkEq("R06 the original job identity is published",
    derived["original"]["job_id"].getStr, "job-synthetic")
  t.checkEq("R06 the original receipt digest is published",
    derived["original"]["receipt_sha256"].getStr, "digest-of-the-input")
  # R06: a provenance that establishes nothing invents neither an instant nor a
  # commit.
  let unestablished = reinterpretReceipt(receipt, unestablishedProvenance())
  t.check("R06 an unestablished instant is not claimed",
    not unestablished["decoder"]["interpretation_timestamp_established"].getBool)
  t.checkEq("R06 an unestablished instant stays empty",
    unestablished["decoder"]["interpretation_timestamp"].getStr, "")
  t.check("R06 an unestablished instant states why none is shown",
    unestablished["decoder"].hasKey("interpretation_timestamp_note"))
  t.check("R06 an unestablished commit is not claimed",
    not unestablished["decoder"]["implementation_commit_established"].getBool)

proc runSuite*(): int =
  ## Run every acquisition and decoding witness of the correction.
  var t = newTestSuite("scsi_diagnostic_correction")
  acquireWitnesses(t)
  decodingWitnesses(t)
  observationWitnesses(t)
  accountingWitnesses(t)
  largeResponseWitnesses(t)
  informationalExceptionsProtocolWitnesses(t)
  reinterpretationWitnesses(t)
  protocolSemanticsTemperatureWitnesses(t)
  protocolSemanticsQualifierWitnesses(t)
  historicalProvenanceWitnesses(t)
  t.finish()



when isMainModule:
  quit runSuite()
