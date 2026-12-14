##!-- The authorised executor of one diagnostic operation.
##
## The executor is the only place where a diagnostic question becomes a
## command on a device. It enters the incumbent admission authority rather
## than reimplementing it: `acquireGuard` decides whether the operation may
## touch the unit at all, and it publishes a capability that carries the
## verified descriptor, the bound identity and the admission reservation.
##
## Between the admission and the first command, and again before every later
## command, the operation is revalidated through
## `revalidateCapability` - the same three observations the surface-read path
## performs between its own stages - and the guarded transport turns a refusal
## into a transport refusal that no decoder can read as an observation.
##
## The report is a pure function of the responses. The executor decides
## nothing about the medium: it asks the planned questions, preserves what
## came back and returns the report, so that a second reader can recompute the
## same verdict from the same evidence.

import std/[json, os, strutils]

import ironkeeper/storage/types
import ironkeeper/storage/diagreport
import ironkeeper/storage/scsicapability
import ironkeeper/storage/scsicdb
import ironkeeper/storage/scsitransport
import ironkeeper/storage/safety/guard
from ironkeeper/storage/ownership/providers import ProviderResult, providerName,
  outcomeName

import ironkeeper/service/diagnostic_guard
import ironkeeper/service/diagnostic_io
import ironkeeper/service/diagnostic_plan

type
  DiagnosticExecution* = object
    ## What one diagnostic operation established.
    ##
    ## An execution that was refused or stopped is not a report about the
    ## unit: `ok` says whether the plan was asked in full, and the report is
    ## returned either way, because the questions that were answered are
    ## evidence of what the device said up to that point.
    ##
    ## `ok` is the **execution** completion, and it is not the completeness of
    ## the evidence in `report`. An operation that asked every question it
    ## planned exhausted its roster and therefore completed, even when a page
    ## answered nothing usable and the diagnostic completeness is `partial`:
    ## the device was asked everything and answered as it answered. The two
    ## facts are reported separately and neither is derived from the other.
    ok*: bool
    admissionRefused*: bool
      ## True when the incumbent admission authority refused the operation.
      ## No descriptor was held and no command was issued.
    refused*: string
      ## Why the operation could not run, when it could not.
    reasons*: seq[string]
      ## The admission authority's own reasons, kept as separate statements.
      ## A refusal is published from this list and never from a joined
      ## string: a reader must still be able to name the obligations that
      ## were unresolved.
    providerRows*: seq[ProviderResult]
      ## The per-provider outcome table of the admission boundary the guard
      ## evaluated. It is preserved on every path, so that a refusal carries
      ## the provider evidence the incumbent guard observed rather than a
      ## paraphrase of it.
    plan*: seq[string]
      ## The questions the operation planned, in order.
    report*: DiagnosticReport
    questionsAsked*: int
    stop*: GuardStop
    stopReason*: string

proc settleExecution*(execution: var DiagnosticExecution,
                      guard: OperationGuard, planned: DiagnosticPlan,
                      report: DiagnosticReport) =
  ## Record what a finished composition established.
  ##
  ## This is the one place that says what an execution that ran did: the
  ## roster it planned, the questions the guard permitted, whether the roster
  ## was exhausted, and - when it was not - the exact reason it stopped. The
  ## executor and the witnesses that decide whether an execution completed
  ## call the same procedure, so a witness cannot disagree with production
  ## about what "completed" means.
  ##
  ## The roster is exhausted exactly when the guard permitted every planned
  ## question. The composition asks one command per planned question, in the
  ## order of the plan, so a permitted question is an issued command and a
  ## question the guard refused never became one. Completion is recorded from
  ## the guard's count and **not** from the report's assessment: how much the
  ## device answered is the completeness of the evidence, and it decides
  ## nothing about whether every question was asked.
  execution.report = report
  execution.questionsAsked = guard.asked
  execution.plan = @[]
  for plannedQuestion in planned.questions:
    execution.plan.add plannedQuestion.name
  if guard.stop == gsAuthorised and guard.asked == planned.questions.len:
    finished(guard)
  execution.stop = guard.stop
  execution.stopReason = guard.reason
  # A stopped operation did not ask the whole plan, so its execution did not
  # complete - whatever evidence it did collect.
  execution.ok = not stopped(guard)

when defined(ironkeeperTestSeams):
  const
    FixtureTransportEnv = "IRONKEEPER_TEST_DIAGNOSTIC_TRANSPORT"
    FixtureJournalEnv = "IRONKEEPER_TEST_DIAGNOSTIC_JOURNAL"
    FixtureDelayEnv = "IRONKEEPER_TEST_DIAGNOSTIC_DELAY_MS"
    MaxFixtureResponseBytes = 65536
      ## The largest fixture response this transport will decode. A literal
      ## above it is refused rather than truncated: a truncated answer would be
      ## a different medium answer.
    MaxFixtureDelayMs = 5000
      ## The largest delay a fixture may inject between commands. It is
      ## bounded so a fixture document cannot hold the worker indefinitely.

  proc fixtureBytes(text: string, decoded: var seq[byte]): bool =
    ## Decode one fixture response literal.
    ##
    ## A malformed literal is a **refusal** and not an empty answer. The two
    ## are different facts: an empty answer says the medium returned nothing,
    ## a malformed literal says the witness itself is broken. Promoting the
    ## second to the first would report a fixture defect as a medium
    ## observation, which is exactly what this boundary must never do.
    decoded = @[]
    if text.len mod 2 != 0:
      return false
    if text.len div 2 > MaxFixtureResponseBytes:
      return false
    var index = 0
    while index + 1 < text.len:
      try:
        decoded.add byte(parseHexInt(text[index .. index + 1]))
      except ValueError:
        decoded = @[]
        return false
      index += 2
    true

  proc fixtureRefusal(detail: string): DiagnosticTransport =
    ## A fixture transport that refuses every command. It is used when the
    ## fixture document cannot be trusted or does not name this subject.
    result = proc (built: BuiltCommand, commandText: string): ScsiResponse
        {.closure, gcsafe.} =
      refusedResponse(built, detail)

  proc fixtureTransport(context: GuardContext,
                        path: string): DiagnosticTransport =
    ## A test-build transport over an independently supplied fixture document.
    ##
    ## The document is bound to the exact subject and registration of the
    ## operation. A mismatch refuses every command; it never falls back to the
    ## physical descriptor. The transport records the commands it actually
    ## received, so the operational witness can compare the intended roster
    ## with the issued roster.
    let stateRoot = getEnv("IRONKEEPER_STATE_ROOT")
    if stateRoot.len > 0 and not path.startsWith(stateRoot & "/"):
      return fixtureRefusal("the fixture transport is outside the worker " &
        "state root")
    var document: JsonNode
    try:
      document = parseFile(path)
    except CatchableError as failure:
      return fixtureRefusal("the fixture transport could not be read: " &
        failure.msg)
    if document.kind != JObject or not document.hasKey("subject") or
       not document.hasKey("registration") or not document.hasKey("responses"):
      return fixtureRefusal("the fixture transport document is incomplete")
    let subject = document["subject"].getStr
    let registration = document["registration"].getStr
    let responses = document["responses"]
    if subject.len == 0 or registration.len == 0 or
       responses.kind != JObject:
      return fixtureRefusal("the fixture transport document is incomplete")
    let journal = getEnv(FixtureJournalEnv)
    var delayMs = 0
    try:
      delayMs = parseInt(getEnv(FixtureDelayEnv))
    except ValueError:
      delayMs = 0
    let matches = context.subject == subject and
                  context.registration == registration
    result = proc (built: BuiltCommand, commandText: string): ScsiResponse
        {.closure, gcsafe.} =
      if not matches:
        return refusedResponse(built, "the fixture transport is not " &
          "authorised for subject " & context.subject & " registration " &
          context.registration)
      if journal.len > 0:
        try:
          var handle = open(journal, fmAppend)
          try:
            handle.writeLine(commandText)
          finally:
            handle.close()
        except CatchableError as failure:
          # Journal publication is part of the witness, not a courtesy: a
          # command that was issued but not journaled cannot be counted, so the
          # transport fails the command. Reporting the command as answered
          # while its own record of issue was lost would make the roster
          # comparison meaningless.
          return refusedResponse(built,
            "the fixture journal could not be published: " & failure.msg)
      let key = commandText.toUpperAscii
      if not responses.hasKey(key):
        return refusedResponse(built, "the fixture transport has no response " &
          "for " & commandText)
      if delayMs > 0:
        sleep(delayMs)
      var data: seq[byte] = @[]
      if not fixtureBytes(responses[key].getStr, data):
        # The literal is not hexadecimal data within the bound. That is a
        # defect of the witness, and it is reported as a refusal so it can
        # never be read as a medium that returned nothing.
        return refusedResponse(built, "the fixture response for " & commandText &
          " is not hexadecimal data within the transport bound")
      result = ScsiResponse(outcome: sooCompleted, ioctlOk: true,
        scsiStatus: ScsiStatusGood, hostStatus: HostStatusOk,
        driverStatus: DriverStatusOk, requestedLength: built.transferLength,
        availableLength: data.len, residual: built.transferLength - data.len,
        data: data)

proc deviceTransport(context: GuardContext, fd: cint): DiagnosticTransport =
  ## The inner transport of the executor.
  ##
  ## In a production build this is the SG_IO transport over the descriptor the
  ## admission capability owns. In a test build, and only when the fixture
  ## environment names a document, it is the fixture transport. The guard,
  ## the capability and the receipt publisher are unchanged in both cases.
  when defined(ironkeeperTestSeams):
    let fixture = getEnv(FixtureTransportEnv)
    if fixture.len > 0:
      return fixtureTransport(context, fixture)
  result = proc (built: BuiltCommand, commandText: string): ScsiResponse
      {.closure, gcsafe.} =
    execute(fd, built, commandText)

proc runDiagnosticOperation*(context: GuardContext, device: DeviceRecord,
                             timestamp: string,
                             remainingMs: proc (): int {.closure, gcsafe.},
                             cancelled: proc (): bool
                               {.closure, gcsafe.} = nil,
                             clock: proc (): string
                               {.closure, gcsafe.} = nil):
    DiagnosticExecution =
  ## Ask the diagnostic question plan under the incumbent admission authority.
  result.stop = gsAuthorised

  let plan = planQuestions()
  result.plan = @[]
  for planned in plan.questions:
    result.plan.add planned.name
  if not executable(plan):
    result.refused = "the diagnostic question plan is not expressible: " &
      plan.refused.join("; ")
    return
  if remainingMs.isNil:
    result.refused = "the operation was given no maintenance-window observation"
    return

  let admission = acquireGuard(context)
  # The provider table of the boundary the guard evaluated is preserved
  # whatever the decision was: a refusal that reports only that it *was* a
  # refusal withholds the evidence of why.
  result.providerRows = admission.providerRows
  if not admission.granted:
    result.admissionRefused = true
    result.reasons = admission.reasons
    result.refused = if admission.reasons.len > 0:
                       admission.reasons.join("; ")
                     else:
                       "the admission authority refused the operation"
    return

  let capability = admission.capability
  # The capability is single use, and it owns the descriptor: the executor
  # closes it on every path, including the paths that return early.
  defer: closeCapability(capability)

  let fd = descriptorOf(capability)
  if fd < 0:
    result.refused = "the authorised capability carries no usable descriptor"
    return

  let neverCancelled: proc (): bool {.closure, gcsafe.} =
    proc (): bool {.closure, gcsafe.} = false
  let operationGuard = newOperationGuard(
    revalidate = proc (): string {.closure, gcsafe.} =
      # `revalidateCapability` re-inspects the descriptor and re-reads the
      # maintenance document. It touches no global GC state, but the safety
      # module does not carry the annotation, so the escape is asserted here -
      # at the one place that uses it - instead of annotating the module that
      # gates every guarded operation.
      {.cast(gcsafe).}:
        let current = revalidateCapability(capability)
        if current.ok: "" else: current.reason,
    cancelled = (if cancelled.isNil: neverCancelled else: cancelled),
    remainingMs = remainingMs,
    questionTimeoutMs = QuestionTimeoutMs)

  let onDevice = deviceTransport(context, fd)

  # One authoritative composition performs the acquisition, the decoding, the
  # observation emission and the assessment, and it returns the finalized
  # report. The executor does not re-run any of those stages afterwards.
  let report = runDiagnosticComposition(
    guardedTransport(onDevice, operationGuard), device, plan, timestamp, clock)
  result.report = report
  result.questionsAsked = operationGuard.asked
  settleExecution(result, operationGuard, plan, report)
