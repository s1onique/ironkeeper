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
from ironkeeper/storage/scsilog import parseLogPage, LogPage
from ironkeeper/storage/scsidefects import decodeBackgroundScan
from ironkeeper/storage/scsiltl import decodeSelfTestHistory,
  selfTestSlotStateName, selfTestResultClassName, selfTestResultClass,
  strcCompleted, strcFailed, strcAborted, strcInProgress, strcReserved,
  strcUnknown, stsUnused, stsEstablished, stsMalformed
from ironkeeper/storage/scsiinfoexc import decodeInformationalExceptions,
  InformationalExceptionsCanonicalName, InformationalExceptionsLegacyName,
  informationalExceptionsPageName, informationalExceptionsAscText
from ironkeeper/storage/scsitransport import ScsiResponse, sooCompleted,
  sooDeviceRejected, sooTransportFailed, sooCommandRefused, ScsiStatusGood,
  HostStatusOk, DriverStatusOk
from ironkeeper/storage/diagreport import runDiagnosticComposition, toJson,
  DiagnosticQuestion, DiagnosticQuestionSet, hexOf
from ironkeeper/storage/types import DeviceRecord, osObserved
from ironkeeper/service/diagnostic_plan import planQuestions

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

proc runSuite*(): int =
  ## Run every acquisition and decoding witness of the correction.
  var t = newTestSuite("scsi_diagnostic_correction")
  acquireWitnesses(t)
  decodingWitnesses(t)
  t.finish()

when isMainModule:
  quit runSuite()




