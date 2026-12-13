## Historical-evidence reconciliation qualification (ACT-...-C2 F2).
##
## This is a **qualification harness**, not a production path. It exercises the
## incumbent reconciler (`reconcileRecord` -> `adoptRecoveredCheckpoint` ->
## `conservesIdentity`) against a *genuine* interrupted-attempt job directory
## produced by the predecessor C2 campaign, copied into an **isolated**
## registry. The historical authoritative evidence is never modified: every
## mutation is applied to the isolated copy only, and only after the worker has
## been observed absent.
##
## It is deliberately a test-enabled build: the negative synchronisation case
## uses the incumbent fault-injection seam of the durable publication path. The
## guard below makes a production build of this harness impossible, so the seam
## cannot enter a shipped artefact.
##
## Cases (`IRK_F2_CASE`):
##   * `positive` - exact checkpoint coverage adopted, state `recovery_required`,
##     no replay, no terminal receipt;
##   * `mismatch` - a changed worker invocation is refused and no coverage is
##     adopted;
##   * `syncfail` - a failed required synchronisation is refused and no coverage
##     is adopted.
##
## Environment:
##   IRK_F2_EVIDENCE  source job directory, read-only
##   IRK_F2_STATE     isolated registry root (removed and recreated by the harness)
##   IRK_F2_JOB       job identity
##   IRK_F2_CASE      positive | mismatch | syncfail

when not defined(ironkeeperTestSeams):
  {.error: "the F2 qualification harness is a test build; " &
           "compile it with -d:ironkeeperTestSeams".}

import std/[json, os, strutils]

import ironkeeper/service/atomic
from ironkeeper/service/jobs import pathsOf, readRecord, JobState,
  jsRecoveryRequired, jsAbandoned, jsUnresolved, stateName
from ironkeeper/service/operations import reconcileRecord
from ironkeeper/service/state import ServiceConfig, ServiceState, initState
from ironkeeper/service/units import readUnitState

const
  AdoptedCoverage = "1048576"
    ## The exact coverage the preserved checkpoint covers (`covered_bytes`).

var failures = 0

proc check(what: string, condition: bool) =
  if condition:
    echo "ok   " & what
  else:
    inc failures
    echo "FAIL " & what

proc readJson(path: string): JsonNode =
  parseFile(path)

proc copyTree(source, destination: string) =
  ## Copy every file of the evidence job directory into the isolated root,
  ## preserving the bytes (and therefore the manifest digest) exactly.
  for path in walkDirRec(source):
    let relative = path.substr(source.len + 1)
    let target = destination / relative
    createDir(parentDir(target))
    copyFile(path, target)

proc relocateBaseline(isolatedRoot, jobId: string) =
  ## Relocate ONLY the checkpoint's absolute baseline path into the isolated
  ## registry. Every identity field (job, attempt, medium, registration, boot,
  ## capacity, authority digest, worker unit/invocation/boot, pinned executable
  ## digest) is preserved verbatim, and the manifest bytes are copied unchanged,
  ## so its digest still binds.
  let paths = pathsOf(isolatedRoot, jobId)
  var checkpoint = readJson(paths.checkpoint)
  checkpoint["baseline"]["manifest"] = newJString(paths.manifest)
  writeFile(paths.checkpoint, checkpoint.pretty & "\n")

proc alterInvocation(isolatedRoot, jobId: string, suffix: string) =
  let paths = pathsOf(isolatedRoot, jobId)
  var checkpoint = readJson(paths.checkpoint)
  let original = checkpoint["worker"]["invocation_id"].getStr
  checkpoint["worker"]["invocation_id"] = newJString(original & suffix)
  writeFile(paths.checkpoint, checkpoint.pretty & "\n")
  echo "altered the isolated checkpoint worker invocation " & original &
    " -> " & original & suffix

proc clearProgress(isolatedRoot, jobId: string) =
  ## Clear the isolated copy's **mutable last-observed progress** so that any
  ## coverage adoption is observable as a change from empty to the checkpoint's
  ## coverage. This is a mutable progress value, not an identity binding: every
  ## identity field (job, attempt, medium, registration, boot, capacity,
  ## authority digest, worker unit/invocation/boot, pinned executable digest) is
  ## untouched.
  let paths = pathsOf(isolatedRoot, jobId)
  var record = readJson(paths.record)
  record["progress"]["bytes_read"] = newJString("")
  writeFile(paths.record, record.pretty & "\n")

proc prepare(isolatedRoot, evidence, jobId: string) =
  removeDir(isolatedRoot)
  createDir(isolatedRoot / "jobs" / jobId)
  copyTree(evidence, isolatedRoot / "jobs" / jobId)
  relocateBaseline(isolatedRoot, jobId)
  clearProgress(isolatedRoot, jobId)

proc observedState(isolatedRoot, jobId: string): JobState =
  readRecord(isolatedRoot, jobId).record.state

proc observedCoverage(isolatedRoot, jobId: string): string =
  readRecord(isolatedRoot, jobId).record.progressBytesRead

proc main(): int =
  let evidence = getEnv("IRK_F2_EVIDENCE")
  let isolatedRoot = getEnv("IRK_F2_STATE")
  let jobId = getEnv("IRK_F2_JOB")
  let caseName = getEnv("IRK_F2_CASE", "positive")
  if evidence.len == 0 or isolatedRoot.len == 0 or jobId.len == 0:
    echo "the harness requires IRK_F2_EVIDENCE, IRK_F2_STATE and IRK_F2_JOB"
    return 2

  # ---- the preconditions the qualification rests on ------------------------
  # The preserved record is read from the original evidence, read-only.
  let source = readRecord(evidence.parentDir.parentDir, jobId)
  doAssert source.ok, "the preserved job record is not readable: " & source.reason
  let unit = source.record.workerUnit
  let worker = readUnitState(unit)
  let active = worker.ok and worker.state.found and
               worker.state.activeState in ["active", "activating", "reloading"]
  echo "evidence worker unit " & unit & ": observed = " & $worker.ok &
    ", found = " & $worker.state.found & ", active_state = " &
    worker.state.activeState
  check("the worker of the preserved attempt is genuinely absent", not active)
  check("the preserved attempt published no terminal receipt",
        not fileExists(evidence / "terminal.json"))

  prepare(isolatedRoot, evidence, jobId)
  if caseName == "mismatch":
    alterInvocation(isolatedRoot, jobId, "-not-this-attempt")

  var state = initState(ServiceConfig(stateDirectory: isolatedRoot))
  let isolated = readRecord(isolatedRoot, jobId)
  doAssert isolated.ok, "the isolated job record is not readable: " &
    isolated.reason
  state.jobs = @[isolated.record]

  if caseName == "syncfail":
    atomic.syncFailureInjected = true

  let changed = reconcileRecord(state, 0)
  atomic.syncFailureInjected = false

  echo "case = " & caseName & ", changed = " & $changed & ", state = " &
    stateName(state.jobs[0].state)
  echo "state_reason = " & state.jobs[0].stateReason
  echo "progress_bytes_read = " & state.jobs[0].progressBytesRead
  check("the reconciliation recorded a change", changed)

  case caseName
  of "positive":
    check("the exact checkpoint coverage is adopted",
          state.jobs[0].progressBytesRead == AdoptedCoverage)
    check("the attempt is recovery_required, not a completion",
          state.jobs[0].state == jsRecoveryRequired)
    check("the reconciliation names the synchronised recovered checkpoint",
          state.jobs[0].stateReason.contains("synchronised the recovered " &
                                             "checkpoint"))
    check("no terminal receipt was created",
          not fileExists(pathsOf(isolatedRoot, jobId).terminal))
    let after = readUnitState(unit)
    check("the adoption is not a replay: no worker unit is active",
          not (after.state.found and after.state.activeState == "active"))
    check("the durable record carries recovery_required",
          observedState(isolatedRoot, jobId) == jsRecoveryRequired)
    check("the durable coverage is conserved",
          observedCoverage(isolatedRoot, jobId) == AdoptedCoverage)
    # A second reconciliation adopts the same coverage and stays
    # recovery_required: the reconciler does not resume and does not advance.
    var again = initState(ServiceConfig(stateDirectory: isolatedRoot))
    again.jobs = @[readRecord(isolatedRoot, jobId).record]
    discard reconcileRecord(again, 0)
    check("a second reconciliation does not resume or advance coverage",
          again.jobs[0].state == jsRecoveryRequired and
          again.jobs[0].progressBytesRead == AdoptedCoverage)
  of "mismatch":
    check("the mismatched worker invocation is refused",
          state.jobs[0].stateReason.contains("worker invocation") or
          state.jobs[0].stateReason.contains("does not belong"))
    check("the attempt is not a completion and its coverage is not adopted",
          state.jobs[0].state == jsAbandoned)
    check("the reconciliation states that the foreign coverage is not imported",
          state.jobs[0].stateReason.contains("coverage is not imported"))
    check("no coverage was imported from the foreign checkpoint",
          state.jobs[0].progressBytesRead.len == 0)
    check("the durable record carries abandoned",
          observedState(isolatedRoot, jobId) == jsAbandoned)
  of "syncfail":
    check("the failed required synchronisation leaves the attempt unresolved",
          state.jobs[0].state == jsUnresolved)
    check("the reconciliation names the unestablished durability",
          state.jobs[0].stateReason.contains("could not be established"))
    check("the reconciliation states that no coverage is adopted",
          state.jobs[0].stateReason.contains("no coverage is adopted"))
    check("no coverage was adopted across the failed synchronisation",
          state.jobs[0].progressBytesRead.len == 0)
    check("the durable record carries unresolved",
          observedState(isolatedRoot, jobId) == jsUnresolved)
  else:
    echo "unknown case " & caseName
    return 2

  echo "RESULT = " & (if failures == 0: "PASS" else: "FAIL")
  (if failures == 0: 0 else: 1)

when isMainModule:
  quit(main())
