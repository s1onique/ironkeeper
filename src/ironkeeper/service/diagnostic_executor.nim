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

import ironkeeper/json/boundedread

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
  # The question count is the **logical** question count the assessment derived
  # from the plan and the capability records, not the number of transport
  # commands the guard permitted: a length-driven expansion spends one further
  # command on a question the plan already named, so the guard's command count
  # is not a count of questions.
  execution.questionsAsked = report.assessment.attemptedQuestions
  execution.plan = @[]
  for plannedQuestion in planned.questions:
    execution.plan.add plannedQuestion.name
  # The roster is exhausted exactly when every planned logical question was
  # attempted and the guard never stopped the operation. Completion is derived
  # from the authoritative logical-question accounting, never from a command
  # count that an expansion can inflate.
  if guard.stop == gsAuthorised and
     report.assessment.attemptedQuestions >= planned.questions.len and
     report.assessment.unattemptedQuestions == 0:
    finished(guard)
  execution.stop = guard.stop
  execution.stopReason = guard.reason
  # A stopped operation did not ask the whole plan, so its execution did not
  # complete - whatever evidence it did collect.
  execution.ok = not stopped(guard)

when defined(ironkeeperTestSeams):
  import std/posix

  from ironkeeper/storage/fsauth import OCloseOnExec, ONoFollow

  const
    FixtureTransportEnv = "IRONKEEPER_TEST_DIAGNOSTIC_TRANSPORT"
    FixtureJournalEnv = "IRONKEEPER_TEST_DIAGNOSTIC_JOURNAL"
    FixtureDelayEnv = "IRONKEEPER_TEST_DIAGNOSTIC_DELAY_MS"
    FixtureAuthorityEnv = "IRONKEEPER_FIXTURE_AUTHORITY"
      ## The invocation-owned fixture identity a test-build worker was given.
      ## This is the same variable `worker.nim` installs as the fixture
      ## authority, and its presence is what places the worker in **synthetic
      ## diagnostic fixture mode**. In that mode there is no path back to
      ## native SG_IO: the fixture transport is the only transport, and a
      ## missing or invalid document is a refusal.
    MaxFixtureResponseBytes = 65536
      ## The largest fixture response this transport will decode. A literal
      ## above it is refused rather than truncated: a truncated answer would be
      ## a different medium answer.
    MaxFixtureDocumentBytes = 1024 * 1024
      ## The largest fixture transport document that will be parsed. A larger
      ## document is refused before it is read, so a fixture cannot force an
      ## unbounded parse into worker memory.
    MaxFixtureDelayMs = 5000
      ## The largest delay a fixture may inject between commands. It is
      ## bounded so a fixture document cannot hold the worker indefinitely,
      ## and a configured delay above it is refused rather than clamped.

  var nativeTransportEntries = 0
    ## A witness-visible count of how many times the **native SG_IO closure was
    ## actually entered** by this test build. A synthetic-mode witness drives
    ## the transport it was given and asserts that this stayed at zero: the
    ## observation is of the forbidden boundary itself, not an inference from a
    ## missing journal. It exists only in the test build and is compiled out of
    ## production.

  proc nativeTransportEntriesObserved*(): int =
    ## What the forbidden-boundary probe has observed so far.
    nativeTransportEntries

  proc resetNativeTransportEntriesObserved*() =
    ## Reset the probe before one witness drives the transport selection.
    nativeTransportEntries = 0

  proc canonicalFixturePath(path: string): string =
    ## The canonical form of `path` - symlinks and `..` resolved - or the empty
    ## string when it cannot be resolved (it does not exist). The empty string
    ## is what the containment check refuses, so a document that is not there is
    ## a refusal and never an invitation to read something else.
    if path.len == 0:
      return ""
    var buffer: array[4096, char]
    let resolved = posix.realpath(path.cstring, cast[cstring](addr buffer[0]))
    if resolved.isNil:
      return ""
    $resolved

  proc withinStateRoot(candidate, canonicalRoot: string): bool =
    ## Whether `candidate` is the canonical state root or lies inside it. Both
    ## arguments are already canonical, so a symlink escape or a `..` component
    ## cannot satisfy the test by being written as a prefix.
    candidate == canonicalRoot or candidate.startsWith(canonicalRoot & "/")

  var seamFixtureBackings: seq[tuple[fixture: string, backing: string]] = @[]
    ## The fixture-to-backing-file observations the witness environment
    ## supplied. It is empty in a production build and in every build that has
    ## not installed one, so the production observation is the kernel's own
    ## (`/sys/block/<fixture>/loop/backing_file`).
    ##
    ## The seam substitutes **where the observation comes from**, never what it
    ## means: the reconciliation of the document's claim against it stays on the
    ## production path below.

  proc installSeamFixtureBacking*(fixture, backing: string) =
    ## Record the backing file of one fixture loop device for a witness.
    seamFixtureBackings.add (fixture: fixture, backing: backing)

  proc clearSeamFixtureBackings*() =
    ## Forget every installed fixture backing observation.
    seamFixtureBackings = @[]

  proc fixtureBackingFile(fixture: string):
      tuple[ok: bool, reason: string, backing: string] =
    ## The backing file of the **selected** fixture, as observed.
    ##
    ## The identity a synthetic-mode worker was given
    ## (`IRONKEEPER_FIXTURE_AUTHORITY`) names a loop device, and the incumbent
    ## mechanism for its backing file is the kernel's own publication at
    ## `/sys/block/<name>/loop/backing_file` - the same observation
    ## `inventory.fixtureBackedLoop` makes. A fixture identity that is not a
    ## plain device name, and a fixture whose backing file cannot be read, are
    ## both refusals: a backing claim that cannot be reconciled with the
    ## fixture it names is not reconciled.
    result = (ok: false, reason: "", backing: "")
    if fixture.len == 0 or fixture.contains('/') or fixture.contains(".."):
      result.reason = "the selected fixture identity is not a loop device name"
      return
    for entry in seamFixtureBackings:
      if entry.fixture == fixture:
        result = (ok: true, reason: "", backing: entry.backing)
        return
    try:
      let backing = readFile("/sys/block/" & fixture &
                             "/loop/backing_file").strip
      if backing.len == 0:
        result.reason = "the selected fixture " & fixture &
          " publishes no backing file"
        return
      result = (ok: true, reason: "", backing: backing)
    except CatchableError, OSError:
      result.reason = "the backing file of the selected fixture " & fixture &
        " could not be observed"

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

  proc writablePath(path: string): bool =
    ## Whether `path` can be written **as observed**: an existing file must
    ## itself be writable, and a file that does not exist must be creatable in a
    ## writable directory. This is a read-only observation - it never creates or
    ## truncates anything - so a configured-but-unwritable journal is refused
    ## without being touched.
    if fileExists(path):
      return posix.access(path.cstring, W_OK) == 0
    let directory = parentDir(path)
    directory.len > 0 and dirExists(directory) and
      posix.access(directory.cstring, W_OK) == 0

  proc journalRefusal(journal, canonicalRoot: string): string =
    ## Why `journal` may not be written, or "" when it may.
    ##
    ## Two observations are made, and both are needed:
    ##
    ##   * the **directory** the journal lives in must resolve inside the trusted
    ##     state root - the only check a journal that does not exist yet can be
    ##     checked against;
    ##   * the journal's own **final component** is inspected with `lstat`. A
    ##     symlink is refused even when it points inside the root, because the
    ##     journal of an invocation is the file it named, and resolving the last
    ##     component is exactly how a journal escapes a root whose directory
    ##     canonicalises cleanly. Anything that is not a regular file is refused
    ##     for the same reason.
    let directory = canonicalFixturePath(parentDir(journal))
    if directory.len == 0 or not withinStateRoot(directory, canonicalRoot):
      return "the fixture journal is outside the worker state root"
    var information: Stat
    if posix.lstat(journal.cstring, information) == 0:
      if S_ISLNK(information.st_mode):
        return "the fixture journal is a symbolic link, and the journal of an " &
          "invocation is the file it named"
      if not S_ISREG(information.st_mode):
        return "the fixture journal is not a regular file"
      let canonicalJournal = canonicalFixturePath(journal)
      if canonicalJournal.len == 0 or
         not withinStateRoot(canonicalJournal, canonicalRoot):
        return "the fixture journal is outside the worker state root"
    if not writablePath(journal):
      return "the fixture journal is not writable"
    ""

  proc appendJournalLine(journal, line: string): string =
    ## Append one line to the journal, returning "" on success.
    ##
    ## The descriptor is opened `O_NOFOLLOW`, so a symlink planted in the last
    ## component **after** the construction-time check cannot redirect the write,
    ## and the opened descriptor is verified with `fstat` before a byte is
    ## written: the file written to is the file that was verified, whatever the
    ## pathname means by then.
    let raw = posix.open(journal.cstring,
      O_WRONLY or O_APPEND or O_CREAT or ONoFollow() or OCloseOnExec(),
      Mode(0o600))
    if raw < 0:
      return "the fixture journal could not be opened: " &
        osErrorMsg(osLastError())
    var information: Stat
    if posix.fstat(raw, information) != 0 or not S_ISREG(information.st_mode):
      discard posix.close(raw)
      return "the fixture journal is not a regular file"
    let payload = line & "\n"
    var written = 0
    while written < payload.len:
      let chunk = posix.write(raw, unsafeAddr payload[written],
                              payload.len - written)
      if chunk <= 0:
        discard posix.close(raw)
        return "the fixture journal could not be written"
      written += chunk
    discard posix.close(raw)
    ""

  proc readFixtureDocument(path: string): tuple[ok: bool, text: string,
                                                reason: string] =
    ## Read the fixture document through the bounded, descriptor-verified reader.
    ##
    ## The bound is applied to the **bytes actually read**, not to a size
    ## observed before the open: a document that grows between the observation
    ## and the read is still bounded, and a FIFO or a device is refused by the
    ## identity of the opened descriptor rather than by its reported size.
    let opened = boundedread.openDocument(path)
    if not opened.ok:
      if opened.failure == boundedread.ofNotRegularFile:
        return (ok: false, text: "", reason: "the fixture transport document " &
          "is not a regular file")
      return (ok: false, text: "", reason: "the fixture transport document " &
        "could not be opened: " & opened.message)
    let read = boundedread.readDocument(opened.descriptor,
                                        MaxFixtureDocumentBytes)
    boundedread.closeDocument(opened.descriptor)
    if not read.ok:
      if read.failure == boundedread.rfTooLarge:
        return (ok: false, text: "", reason: "the fixture transport document " &
          "exceeds the maximum size of " & $MaxFixtureDocumentBytes & " bytes")
      return (ok: false, text: "", reason: "the fixture transport document " &
        "could not be read: " & read.message)
    (ok: true, text: read.text, reason: "")

  proc fixtureTransport(context: GuardContext,
                        path: string): DiagnosticTransport =
    ## A test-build transport over an independently supplied fixture document.
    ##
    ## This transport is the **only** transport a synthetic-mode worker may use.
    ## Every defect below is a refusal that reaches no device and, in
    ## particular, never falls back to the native descriptor:
    ##
    ##   * the document, the journal and any named backing file must be
    ##     canonicalised and contained in the trusted invocation state root, so a
    ##     symlink or a `..` cannot carry the read outside it;
    ##   * the document must be a bounded, complete object bound to the exact
    ##     subject and registration of the operation;
    ##   * the command journal is required and must be writable, because a
    ##     command whose own record of issue was lost cannot be counted;
    ##   * the response literal is decoded strictly, is bounded, and may not
    ##     exceed the validated command allocation;
    ##   * the configured delay is bounded and enforced, so a fixture can neither
    ##     hold the worker indefinitely nor answer with a delay it did not name.
    let stateRoot = getEnv("IRONKEEPER_STATE_ROOT")
    if stateRoot.len == 0:
      return fixtureRefusal("the synthetic fixture transport has no trusted " &
        "state root")
    let canonicalRoot = canonicalFixturePath(stateRoot)
    if canonicalRoot.len == 0:
      return fixtureRefusal("the synthetic fixture transport state root could " &
        "not be resolved")
    if path.len == 0:
      return fixtureRefusal("the synthetic fixture transport has no document")
    let canonicalDocument = canonicalFixturePath(path)
    if canonicalDocument.len == 0:
      return fixtureRefusal("the fixture transport document could not be " &
        "resolved")
    if not withinStateRoot(canonicalDocument, canonicalRoot):
      return fixtureRefusal("the fixture transport is outside the worker " &
        "state root")
    let read = readFixtureDocument(canonicalDocument)
    if not read.ok:
      return fixtureRefusal(read.reason)
    var document: JsonNode
    try:
      document = parseJson(read.text)
    except CatchableError as failure:
      return fixtureRefusal("the fixture transport could not be read: " &
        failure.msg)
    if document.kind != JObject or not document.hasKey("subject") or
       not document.hasKey("registration") or not document.hasKey("responses"):
      return fixtureRefusal("the fixture transport document is incomplete")
    let subjectNode = document["subject"]
    let registrationNode = document["registration"]
    let responses = document["responses"]
    if subjectNode.kind != JString or registrationNode.kind != JString or
       responses.kind != JObject:
      return fixtureRefusal("the fixture transport document is incomplete")
    let subject = subjectNode.getStr
    let registration = registrationNode.getStr
    if subject.len == 0 or registration.len == 0:
      return fixtureRefusal("the fixture transport document is incomplete")
    # A fixture may model a **variable-length** device: a page whose whole
    # answer is larger than the allocation the validated command asked for is
    # then answered with the allocation prefix, exactly as a device with a
    # larger page answers. The declaration is explicit because the default rule
    # is the opposite one - a literal larger than the allocation contradicts
    # the command it answers - and a witness must not be able to break that
    # rule silently.
    var allocationLimited = false
    if document.hasKey("allocation_limited"):
      let limitedNode = document["allocation_limited"]
      if limitedNode.kind != JBool:
        return fixtureRefusal(
          "the fixture transport allocation_limited flag is not a boolean")
      allocationLimited = limitedNode.getBool
    # An invocation-owned loop/backing-file identity, when the document names
    # one, must be the backing file it claims to be: it must resolve inside the
    # same trusted state root, it must be a **regular file** as decided by the
    # identity of the opened descriptor, and - the reconciliation this branch
    # exists for - it must be the backing file of the **selected fixture**, as
    # the kernel publishes it. A binding that names a directory, a device,
    # another file of this invocation, or another invocation's file is not this
    # fixture's backing.
    if document.hasKey("backing"):
      let backingNode = document["backing"]
      if backingNode.kind != JString or backingNode.getStr.len == 0:
        return fixtureRefusal("the fixture transport backing binding is invalid")
      let canonicalBacking = canonicalFixturePath(backingNode.getStr)
      if canonicalBacking.len == 0 or
         not withinStateRoot(canonicalBacking, canonicalRoot):
        return fixtureRefusal("the fixture transport backing binding is " &
          "outside the worker state root")
      if context.subject != subject or context.registration != registration:
        return fixtureRefusal("the fixture transport backing binding does not " &
          "correspond to the operation subject " & context.subject &
          " registration " & context.registration)
      # The **selected fixture** is the identity the worker was given. Without
      # it, a backing claim has nothing to be reconciled against, so it is
      # refused rather than accepted on its own word.
      let fixture = getEnv(FixtureAuthorityEnv)
      if fixture.len == 0:
        return fixtureRefusal("the fixture transport backing binding names no " &
          "selected fixture")
      let actual = fixtureBackingFile(fixture)
      if not actual.ok:
        return fixtureRefusal("the fixture transport backing binding cannot be " &
          "reconciled with the selected fixture " & fixture & ": " &
          actual.reason)
      let canonicalActual = canonicalFixturePath(actual.backing)
      if canonicalActual.len == 0 or
         not withinStateRoot(canonicalActual, canonicalRoot):
        return fixtureRefusal("the fixture transport backing binding is " &
          "outside the worker state root")
      if canonicalBacking != canonicalActual:
        return fixtureRefusal("the fixture transport backing binding " &
          canonicalBacking & " is not the backing file of the selected " &
          "fixture " & fixture)
      let binding = boundedread.openDocument(canonicalActual)
      if not binding.ok:
        return fixtureRefusal("the fixture transport backing binding is not a " &
          "regular fixture backing file")
      boundedread.closeDocument(binding.descriptor)

    let journal = getEnv(FixtureJournalEnv)
    if journal.len == 0:
      return fixtureRefusal("the synthetic fixture transport has no command " &
        "journal")
    let journalProblem = journalRefusal(journal, canonicalRoot)
    if journalProblem.len > 0:
      return fixtureRefusal(journalProblem)
    var delayMs = 0
    let delayText = getEnv(FixtureDelayEnv)
    if delayText.len > 0:
      try:
        delayMs = parseInt(delayText)
      except ValueError:
        return fixtureRefusal("the fixture delay is not a number: " & delayText)
      if delayMs < 0 or delayMs > MaxFixtureDelayMs:
        return fixtureRefusal("the fixture delay exceeds the transport bound")
    let matches = context.subject == subject and
                  context.registration == registration
    result = proc (built: BuiltCommand, commandText: string): ScsiResponse
        {.closure, gcsafe.} =
      if not matches:
        return refusedResponse(built, "the fixture transport is not " &
          "authorised for subject " & context.subject & " registration " &
          context.registration)
      let journalFailure = appendJournalLine(journal, commandText)
      if journalFailure.len > 0:
        # Journal publication is part of the witness, not a courtesy: a command
        # that was issued but not journaled cannot be counted, so the transport
        # fails the command. Reporting the command as answered while its own
        # record of issue was lost would make the roster comparison meaningless.
        return refusedResponse(built,
          "the fixture journal could not be published: " & journalFailure)
      let key = commandText.toUpperAscii
      if not responses.hasKey(key):
        return refusedResponse(built, "the fixture transport has no response " &
          "for " & commandText)
      let literal = responses[key]
      if literal.kind != JString:
        return refusedResponse(built, "the fixture response for " & commandText &
          " is not a hexadecimal literal")
      var data: seq[byte] = @[]
      if not fixtureBytes(literal.getStr, data):
        # The literal is not hexadecimal data within the bound. That is a
        # defect of the witness, and it is reported as a refusal so it can
        # never be read as a medium that returned nothing.
        return refusedResponse(built, "the fixture response for " & commandText &
          " is not hexadecimal data within the transport bound")
      if data.len > built.transferLength:
        if allocationLimited:
          # The fixture models a device whose page is larger than the
          # allocation: the validated command asked for a prefix, and the
          # prefix is what the device transfers. No byte beyond the allocation
          # is returned, so the transfer is a short one of this command rather
          # than an answer to a command that was never issued.
          data.setLen(built.transferLength)
        else:
          # A response larger than the allocation the validated command asked
          # for is not a short or long transfer of that command: it is a
          # witness that contradicts the command it answers.
          return refusedResponse(built, "the fixture response for " & commandText &
            " exceeds the validated command allocation")
      if delayMs > 0:
        sleep(delayMs)
      result = ScsiResponse(outcome: sooCompleted, ioctlOk: true,
        scsiStatus: ScsiStatusGood, hostStatus: HostStatusOk,
        driverStatus: DriverStatusOk, requestedLength: built.transferLength,
        availableLength: data.len, residual: built.transferLength - data.len,
        data: data)

proc syntheticFixtureModeActive(): bool =
  ## Whether this build is a **synthetic diagnostic fixture** worker.
  ##
  ## In a test build the mode is entered when the worker was given a fixture
  ## authority or a diagnostic transport document. Once entered there is no
  ## path back to native SG_IO: the transport is chosen once, here, and a
  ## missing or invalid document becomes a refusal rather than the physical
  ## descriptor. A production build is never in this mode (the branch does not
  ## exist), so its behaviour is unchanged.
  when defined(ironkeeperTestSeams):
    result = getEnv(FixtureAuthorityEnv).len > 0 or
             getEnv(FixtureTransportEnv).len > 0
  else:
    result = false

proc deviceTransport(context: GuardContext, fd: cint): DiagnosticTransport =
  ## The inner transport of the executor.
  ##
  ## In a production build this is the SG_IO transport over the descriptor the
  ## admission capability owns. In a test build in synthetic fixture mode it is
  ## the fixture transport, and it is the **only** transport in that mode: a
  ## missing or invalid fixture document is a refusal that reaches no device,
  ## never a fallback to the physical descriptor. The guard, the capability and
  ## the receipt publisher are unchanged in both cases.
  if syntheticFixtureModeActive():
    when defined(ironkeeperTestSeams):
      return fixtureTransport(context, getEnv(FixtureTransportEnv))
  result = proc (built: BuiltCommand, commandText: string): ScsiResponse
      {.closure, gcsafe.} =
    when defined(ironkeeperTestSeams):
      # The forbidden-boundary probe. A synthetic-mode witness drives the
      # transport it was given and asserts this stayed at zero, which observes
      # native entry directly instead of inferring it from a missing journal.
      {.cast(gcsafe).}:
        inc nativeTransportEntries
    execute(fd, built, commandText)

when defined(ironkeeperTestSeams):
  proc selectDeviceTransportForWitness*(context: GuardContext,
                                        fd: cint): DiagnosticTransport =
    ## The production transport selection, exposed only to the test build so a
    ## witness drives the same choice the executor makes.
    deviceTransport(context, fd)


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
