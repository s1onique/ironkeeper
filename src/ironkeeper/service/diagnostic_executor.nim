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

import std/strutils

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

  let onDevice: DiagnosticTransport =
    proc (built: BuiltCommand, commandText: string): ScsiResponse
        {.closure, gcsafe.} =
      execute(fd, built, commandText)

  # One authoritative composition performs the acquisition, the decoding, the
  # observation emission and the assessment, and it returns the finalized
  # report. The executor does not re-run any of those stages afterwards.
  let report = runDiagnosticComposition(
    guardedTransport(onDevice, operationGuard), device, plan, timestamp, clock)
  result.report = report
  result.questionsAsked = operationGuard.asked
  result.stop = operationGuard.stop
  result.stopReason = operationGuard.reason
  # A stopped operation did not ask the whole plan, so its report is not a
  # complete observation of the unit. The report is still returned: the
  # questions that were answered are evidence, and discarding them would throw
  # away an observation that was really made.
  result.ok = not stopped(operationGuard)
