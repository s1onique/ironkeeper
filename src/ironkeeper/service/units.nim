## The systemd worker-unit adapter of the Ironkeeper service.
##
## ## Why this boundary exists
##
## A storage operation must outlive the control plane that submitted it. A
## `fork`/`setsid` child does not: it stays in the service's own cgroup, so
## stopping or restarting the control plane kills it, and a control-plane
## crash takes the worker's supervision with it.
##
## The worker is therefore submitted as an **independent transient systemd
## service**, `ironkeeper-job-<job>.service`, into the dedicated
## `ironkeeper-jobs.slice`. The control plane owns the *submission* and the
## *evidence*; systemd owns the *supervision*.
##
## ## What this module refuses to do
##
##   * It never evaluates a shell. `systemd-run` and `systemctl` are invoked
##     through the bounded execution boundary with an **argument vector**.
##   * It never accepts a caller-chosen unit name, property, command,
##     executable path or file-system path. The unit name is derived from a
##     validated job identity, the executable is the one the service already
##     recorded, and the job directory is derived from the validated state
##     directory and job identity.
##   * It never declares a dependency on the control plane. There is no
##     `PartOf=`, no `BindsTo=` and no `Requires=`, so nothing propagates a
##     control-plane stop, restart or crash to a worker.
##
## ## The hardening is explicit, not inherited
##
## A transient unit does not inherit the control plane's service properties.
## Every containment setting the worker needs is therefore written out here:
## losing the control-plane's `[Service]` section must not silently remove
## the worker's hardening. What is deliberately *absent* is as important as
## what is present, and both are documented in `fixedProperties`.

import std/[os, posix, strutils]

from ironkeeper/storage/procexec import ExecRequest, ExecLimits, ExecResult,
  runTool
from ironkeeper/storage/types import ExecOutcome, eoSucceeded
from ironkeeper/storage/safety/admissionlock import AdmissionLockDirectory,
  StateRootEnv

const
  SystemdRunPath* = "/usr/bin/systemd-run"
    ## The absolute path of `systemd-run`. There is no `PATH` search.
  SystemctlPath* = "/usr/bin/systemctl"
    ## The absolute path of `systemctl`. There is no `PATH` search.
  JobsSlice* = "ironkeeper-jobs.slice"
    ## The dedicated slice every worker unit belongs to.
  UnitPrefix* = "ironkeeper-job-"
    ## The prefix of one worker unit.
  UnitSuffix* = ".service"
  BootIdPath* = "/proc/sys/kernel/random/boot_id"
    ## The boot identity the worker unit is reconciled under.
  MaxUnitNameLength* = 200
  SubmissionPollAttempts* = 50
    ## How often the unit's identity is read back after a submission.
  SubmissionPollMicroseconds* = 20_000
    ## The pause between two read-backs (20 ms, so at most one second).
  ReservationRoot* = "/run/ironkeeper"
    ## The runtime namespace the admission reservation lives in **when the
    ## state root is the default one**.
    ##
    ## The reservation is a lock file inside `AdmissionLockDirectory`, created
    ## and held by the worker that takes it (ADR-0006). The directory is
    ## relative to the invocation's trusted state root, so the unit reopens the
    ## root the worker will actually resolve, not this constant. The constant
    ## exists so that the two derivations can be asserted to agree.
    ##
    ## The two constants are asserted to agree, so the runtime namespace the
    ## reservation uses cannot drift away from the namespace the unit names.

static:
  doAssert AdmissionLockDirectory.startsWith("run/ironkeeper"),
    "the admission reservation moved out of " & ReservationRoot

type
  UnitSpec* = object
    ## Everything one worker unit is allowed to be.
    ##
    ## Each field is either derived from the validated job identity or read
    ## from the service's own validated configuration. None of them is a
    ## caller-provided value.
    jobId*: string
      ## The validated job identity, e.g. `job-20260101T000000Z-0001`.
    executable*: string
      ## The absolute path of the worker executable.
    stateDirectory*: string
      ## The absolute state directory the worker may write.
    authorityExpiresAt*: string
      ## The instant the maintenance authority expires. The unit's own
      ## `RuntimeMaxSec` is derived from it, so a worker can never outlive
      ## the authority it was admitted under.
    extraEnvironment*: seq[string]
      ## Additional `NAME=VALUE` entries for the unit's environment.
      ##
      ## A production submission passes none. The only producer of an entry
      ## is the test-build fixture seam, which is compiled out of the
      ## production artefact.

  UnitState* = object
    ## What systemd reports about one unit.
    loadState*: string
    activeState*: string
    subState*: string
    invocationId*: string
    mainPid*: int
    found*: bool
      ## True when the unit is loaded (existing, even if inactive).

  SubmissionKind* = enum
    ## The classified outcome of one submission.
    usSubmitted
      ## systemd accepted the unit and its identity was read back.
    usRejected
      ## systemd refused the submission. Nothing was started.
    usUnknown
      ## systemd-run returned without an error, but the unit's identity
      ## could not be read back. The outcome is **unresolved**: it may not
      ## be retried and may not be assumed absent.

  SubmissionOutcome* = object
    ## The result of submitting one worker unit.
    kind*: SubmissionKind
    unit*: string
    state*: UnitState
    bootId*: string
    reason*: string


# ---- identity -----------------------------------------------------------------

proc validJobIdentity*(jobId: string): tuple[ok: bool, reason: string] =
  ## Whether a value is one of the job identities this service creates.
  ##
  ## The grammar is closed: `job-`, eight digits, `T`, six digits, `Z`, `-`
  ## and at least four digits. A value outside it is refused, so a unit name
  ## can never be built from an arbitrary string.
  const Stamp = {'0' .. '9'}
  if jobId.len < 4 + 8 + 1 + 6 + 1 + 1 + 4:
    return (false, "the job identity " & jobId &
      " is too short to be a job identity")
  if not jobId.startsWith("job-"):
    return (false, "the job identity " & jobId & " does not start with `job-`")
  let rest = jobId[4 .. ^1]
  if rest.find('T') != 8:
    return (false, "the job identity " & jobId & " does not carry a stamp")
  for index in 0 ..< 8:
    if rest[index] notin Stamp:
      return (false, "the job identity " & jobId & " is not a stamped name")
  let afterStamp = rest[9 .. ^1]
  if afterStamp.len < 6 + 1 + 1 + 4:
    return (false, "the job identity " & jobId & " carries no sequence")
  for index in 0 ..< 6:
    if afterStamp[index] notin Stamp:
      return (false, "the job identity " & jobId & " is not a stamped name")
  if afterStamp[6] != 'Z' or afterStamp[7] != '-':
    return (false, "the job identity " & jobId & " is not a stamped name")
  for index in 8 ..< afterStamp.len:
    if afterStamp[index] notin Stamp:
      return (false, "the job identity " & jobId & " is not a stamped name")
  (true, "")

proc unitName*(jobId: string): string =
  ## The systemd unit of one job.
  ##
  ## The job **directory** carries the `job-` prefix and the **unit** carries
  ## the `ironkeeper-job-` prefix, so the two live in distinct namespaces.
  ## The mapping is a total function of the validated job identity, and it is
  ## persisted with the job as well, so reconciliation never has to guess it.
  let stem = if jobId.startsWith("job-"): jobId[4 .. ^1] else: jobId
  UnitPrefix & stem & UnitSuffix

proc validAbsolutePath*(path: string): bool =
  ## Whether a value is an absolute path this adapter may name.
  ##
  ## A path with a parent component, a NUL, a newline or another control
  ## character is refused: such a value cannot be an unambiguous argument of
  ## `systemd-run`, and accepting one would let a value escape the place it
  ## was meant to name.
  if path.len == 0 or path.len > 4096:
    return false
  if path[0] != '/':
    return false
  for character in path:
    if ord(character) < 0x20 or ord(character) == 0x7F:
      return false
  for component in path.split('/'):
    if component == "..":
      return false
  true

proc remainingAuthoritySeconds*(expiresAt: string, now: float): int =
  ## The whole seconds left before the maintenance authority expires.
  ##
  ## The instant is the RFC 3339 UTC stamp the authority document carries.
  ## A value that cannot be read yields `-1`, which the adapter refuses: an
  ## unbounded unit is not a unit that respects an authority.
  if expiresAt.len < 20 or expiresAt[10] != 'T' or expiresAt[^1] != 'Z':
    return -1
  try:
    let year = parseInt(expiresAt[0 .. 3])
    let month = parseInt(expiresAt[5 .. 6])
    let day = parseInt(expiresAt[8 .. 9])
    let hour = parseInt(expiresAt[11 .. 12])
    let minute = parseInt(expiresAt[14 .. 15])
    let second = parseInt(expiresAt[17 .. 18])
    if month < 1 or month > 12 or day < 1 or day > 31 or hour > 23 or
       minute > 59 or second > 60:
      return -1
    # A civil date to a day number, exactly as the calendar defines it, so
    # that the arithmetic stays integer arithmetic.
    var y = year
    var m = month
    if m <= 2:
      y = y - 1
      m = m + 12
    let era = (if y >= 0: y else: y - 399) div 400
    let yearOfEra = y - era * 400
    let dayOfYear = (153 * (m - 3) + 2) div 5 + day - 1
    let dayOfEra = yearOfEra * 365 + yearOfEra div 4 - yearOfEra div 100 +
      dayOfYear
    let days = era * 146097 + dayOfEra - 719468
    let stamp = days.int64 * 86400'i64 + hour.int64 * 3600'i64 +
      minute.int64 * 60'i64 + second.int64
    let remaining = stamp - int64(now)
    if remaining <= 0:
      return 0
    if remaining > int64(high(int32)):
      return -1
    int(remaining)
  except ValueError:
    -1


# ---- the unit contract --------------------------------------------------------

proc reservationRoot*(spec: UnitSpec): string =
  ## The directory the worker's admission reservation will live in.
  ##
  ## It is derived from the trusted state root the unit is given, because the
  ## worker resolves `AdmissionLockDirectory` against that root. Naming the
  ## derived directory keeps the unit's writable set and the reservation in
  ## one namespace even when a deployment has moved the state root.
  spec.stateDirectory / AdmissionLockDirectory

proc fixedProperties*(spec: UnitSpec, runtimeMaxSeconds: int): seq[string] =
  ## The properties of one worker unit.
  ##
  ## Every property is written out. A transient unit inherits **nothing**
  ## from the control plane's `[Service]` section, so hardening that was
  ## implicit would silently disappear. The list is therefore explicit about
  ## what the worker is allowed to do, and the comments below are the reason
  ## for each entry.
  ##
  ## Deliberately **absent**, for the same reasons as the control plane:
  ##
  ##   * `PrivateDevices=` - it would hide `/dev` and invalidate the device
  ##     the worker has to open and read;
  ##   * `ProcSubset=` - the guard reads mounts and process state from
  ##     `/proc`;
  ##   * `CapabilityBoundingSet=` - capping capabilities would change what
  ##     admission can prove about the descriptor it acquired;
  ##   * `ProtectProc=` - the ownership providers enumerate the processes of
  ##     the host, which a restricted `/proc` would hide;
  ##   * `PartOf=` / `BindsTo=` / `Requires=` on the control plane - the
  ##     whole point of the unit is that the control plane's lifecycle does
  ##     not reach the worker.
  result = @[
    # `Type=exec` makes the unit active only after the entry point has been
    # executed, and it publishes `MainPID` at that moment, so the identity
    # the control plane reads back is the process that really runs the job.
    "--property=Type=exec",
    # A worker is never restarted by anybody. Restarting a reader would
    # resume a physical scan nobody authorised to resume.
    "--property=Restart=no",
    # A stop is a cancellation: SIGTERM reaches the main process, which
    # observes it at its next transfer boundary, and the whole group is
    # killed only if it does not answer in time.
    "--property=KillMode=mixed",
    "--property=KillSignal=SIGTERM",
    "--property=TimeoutStopSec=30s",
    "--property=SendSIGKILL=yes",
    # The worker cannot outlive the maintenance authority it was admitted
    # under, even if its own observation of the authority were to fail.
    "--property=RuntimeMaxSec=" & $runtimeMaxSeconds & "s",
    # One service account boundary, exactly as the control plane has.
    "--property=User=root",
    "--property=Group=root",
    "--property=UMask=0077",
    "--property=WorkingDirectory=" & spec.stateDirectory,
    "--property=NoNewPrivileges=yes",
    # The worker writes its own job directory and nothing else.
    "--property=ProtectSystem=strict",
    "--property=ProtectHome=yes",
    # Deliberately absent here, exactly as in the control plane's unit:
    # PrivateTmp= and PrivateDevices=. A private /tmp is a private mount
    # namespace, and the admission guard reads the mount namespaces of the
    # host to decide whether the subject has a live consumer; a worker that
    # hides them reports a restricted view of the host and is refused for a
    # containment reason while the device itself is unowned. The worker's
    # own write containment is `ProtectSystem=strict` with `ReadWritePaths`,
    # which does not hide the host's mounts.
    "--property=ProtectClock=yes",
    "--property=ProtectHostname=yes",
    "--property=ProtectKernelLogs=yes",
    "--property=ProtectKernelModules=yes",
    "--property=ProtectControlGroups=yes",
    "--property=RestrictRealtime=yes",
    "--property=RestrictSUIDSGID=yes",
    "--property=LockPersonality=yes",
    "--property=MemoryDenyWriteExecute=no",
    "--property=SystemCallArchitectures=native",
    # AF_UNIX for the guard's own sockets, AF_INET for nothing the worker
    # needs but for parity with the control plane's contract, AF_NETLINK for
    # udev/libblkid device queries.
    "--property=RestrictAddressFamilies=AF_UNIX AF_INET AF_NETLINK",
    "--property=ReadWritePaths=" & spec.stateDirectory,
    # The admission reservation lives inside the trusted state root, and the
    # worker resolves that path against its own environment. A transient unit
    # inherits nothing, so both halves are named explicitly here and in the
    # argument vector: a worker that fell back to a different state root would
    # reserve a lock in a namespace this unit did not reopen, and a
    # reservation it cannot take is a device it cannot be admitted for.
    "--property=ReadWritePaths=" & reservationRoot(spec),
    # The journal is the durable log of the unit; the terminal receipt is
    # the durable evidence, and it is written by the worker into its job
    # directory. Nothing a worker prints can be lost with the control plane.
    "--property=StandardOutput=journal",
    "--property=StandardError=journal",
    "--property=SyslogIdentifier=" & UnitPrefix & "worker",
  ]

proc submissionArguments*(spec: UnitSpec, runtimeMaxSeconds: int): seq[string] =
  ## The argument vector of one `systemd-run` submission.
  ##
  ## The vector is structured: the unit name, the slice, the properties, the
  ## environment and the command are separate arguments, so no value is ever
  ## re-parsed by a shell.
  result = @[
    "--unit=" & unitName(spec.jobId),
    "--slice=" & JobsSlice,
    "--description=Ironkeeper job " & spec.jobId,
    "--quiet",
  ]
  for property in fixedProperties(spec, runtimeMaxSeconds):
    result.add property
  # The trusted state root the control plane resolved is named explicitly,
  # because a transient unit inherits no environment. Without it the worker
  # falls back to the default root, reserves its lock in a namespace the unit
  # did not reopen, and refuses the device for a containment reason.
  result.add "--setenv=" & StateRootEnv & "=" & spec.stateDirectory
  for entry in spec.extraEnvironment:
    result.add "--setenv=" & entry
  result.add "--"
  result.add spec.executable
  result.add "service-worker"
  result.add "--job"
  result.add spec.stateDirectory / "jobs" / spec.jobId

proc validEnvironmentEntry*(entry: string): bool =
  ## Whether a value is a `NAME=VALUE` entry with a conventional name.
  let separator = entry.find('=')
  if separator <= 0:
    return false
  for character in entry[0 ..< separator]:
    if character notin {'A' .. 'Z', '0' .. '9', '_'}:
      return false
  if entry[0] in {'0' .. '9'}:
    return false
  if entry.len > 4096:
    return false
  for character in entry:
    if ord(character) < 0x20 or ord(character) == 0x7F:
      return false
  true

# ---- observing systemd --------------------------------------------------------

proc bootIdentity*(): string =
  ## The identity of the current boot.
  ##
  ## A pid, an invocation id and a unit name mean nothing across a reboot, so
  ## every reconciliation is bound to the boot it was observed on. A boot
  ## identity that cannot be read is the empty string, which no caller may
  ## treat as a match.
  try:
    readFile(BootIdPath).strip()
  except CatchableError, OSError:
    ""

proc parseUnitState*(text: string): UnitState =
  ## Parse the `key=value` properties `systemctl show` prints.
  ##
  ## The parse is driven by the property names systemd itself prints, so it
  ## does not depend on the order of the properties or on a locale: the
  ## boundary runs `systemctl` with `LC_ALL=C`.
  result = UnitState(loadState: "", activeState: "", subState: "",
                     invocationId: "", mainPid: 0, found: false)
  for line in text.splitLines():
    let separator = line.find('=')
    if separator <= 0:
      continue
    let key = line[0 ..< separator]
    let value = line[separator + 1 .. ^1]
    case key
    of "LoadState": result.loadState = value
    of "ActiveState": result.activeState = value
    of "SubState": result.subState = value
    of "InvocationID": result.invocationId = value
    of "MainPID":
      try:
        result.mainPid = parseInt(value)
      except ValueError:
        result.mainPid = 0
    else: discard
  result.found = result.loadState.len > 0 and result.loadState != "not-found" and
    result.loadState != "masked"

when defined(ironkeeperTestSeams):
  var seamUnitObservations: seq[tuple[unit: string, state: UnitState,
                                      ok: bool, reason: string]] = @[]
    ## Unit observations a witness supplied for its own fixture job identities.
    ## It substitutes **where** the observation of a unit comes from, never what
    ## it means: the classification of the resulting state stays on the
    ## production path. A production build contains no such registry, so
    ## `readUnitState` always asks systemd there.

  proc installSeamUnitObservation*(unit: string, state: UnitState, ok: bool,
                                   reason: string) =
    ## Record what systemd would report about one unit for a witness.
    ##
    ## A later installation for the same unit **replaces** the earlier one: a
    ## witness that reconfigures the manager's answer for a unit is describing
    ## one observation at a time, not accumulating contradictory ones.
    var replaced = false
    for entry in seamUnitObservations.mitems:
      if entry.unit == unit:
        entry = (unit: unit, state: state, ok: ok, reason: reason)
        replaced = true
    if not replaced:
      seamUnitObservations.add (unit: unit, state: state, ok: ok, reason: reason)

  proc clearSeamUnitObservations*() =
    ## Forget every installed unit observation.
    seamUnitObservations = @[]

proc readUnitState*(unit: string):
                    tuple[ok: bool, state: UnitState, reason: string] =
  ## What systemd reports about one unit.
  ##
  ## A unit systemd says it does not know is reported as **absent**, which is
  ## a fact. A `systemctl` that failed for any other reason is reported as a
  ## failure, which is not the same thing and is never rendered as absence.
  when defined(ironkeeperTestSeams):
    for entry in seamUnitObservations:
      if entry.unit == unit:
        return (entry.ok, entry.state, entry.reason)
  if not unit.startsWith(UnitPrefix) or not unit.endsWith(UnitSuffix) or
     unit.len > MaxUnitNameLength:
    return (false, UnitState(), "the unit identity " & unit &
      " is not a worker unit identity")
  let executed = runTool(ExecRequest(path: SystemctlPath,
    args: @["show", unit, "--no-pager"],
    limits: ExecLimits(deadlineMs: 15000, maxStdoutBytes: 256 * 1024,
                       maxStderrBytes: 256 * 1024),
    env: @[]))
  if executed.outcome == eoSucceeded and executed.exitCode == 0:
    return (true, parseUnitState(executed.stdout), "")
  let state = parseUnitState(executed.stdout)
  if executed.stderr.contains("could not be found") or
     executed.stderr.contains("not loaded") or state.loadState == "not-found":
    return (true, state, "")
  (false, state, "the state of the unit " & unit & " could not be observed: " &
    executed.stderr.strip())

# ---- submission ---------------------------------------------------------------

proc classifySubmission*(outcome: ExecOutcome, exitCode: int, stderr: string,
                         unit: string, bootId: string): SubmissionOutcome =
  ## The classification of one finished submission-client run.
  ##
  ## `systemd-run` is a **client** and the manager is a separate process. A
  ## client that timed out, could not be started or was interrupted reports
  ## nothing about what the manager decided: the unit may be running, may have
  ## been refused, or may never have existed. Treating that as a rejection
  ## would let a timed-out submission look like a definitive refusal, which is
  ## a claim about the manager this process never observed.
  ##
  ## So a **non-completed** client run is `usUnknown` (the caller records it as
  ## unresolved and never resubmits), and only a **completed** run with a
  ## non-zero status carries the manager's own refusal.
  result = SubmissionOutcome(kind: usUnknown, unit: unit, bootId: bootId)
  if outcome != eoSucceeded:
    result.reason = "the submission client of the unit " & unit &
      " reached no conclusion (" & $outcome & ")" &
      (if stderr.strip().len > 0: ": " & stderr.strip() else: "") &
      ", so the manager-side outcome is not established"
    return
  if exitCode != 0:
    result.kind = usRejected
    result.reason = "systemd refused the unit " & unit & ": " & stderr.strip()
    return
  result.reason = "the unit " & unit & " was accepted but its identity was " &
    "not observable"

proc submitWorker*(spec: UnitSpec, now: float): SubmissionOutcome =
  ## Submit one worker unit.
  ##
  ## The submission is **not** a retry loop and never replays: systemd
  ## refuses a unit name that already exists, so the same job identity cannot
  ## acquire a second unit by accident. A `systemd-run` that returns without
  ## an error but whose unit cannot be observed is classified `usUnknown`: the
  ## caller must record it as unresolved rather than as absent.
  result = SubmissionOutcome(kind: usUnknown, unit: unitName(spec.jobId))
  let validated = validJobIdentity(spec.jobId)
  if not validated.ok:
    result.kind = usRejected
    result.reason = validated.reason
    return
  if not validAbsolutePath(spec.executable) or not fileExists(spec.executable):
    result.kind = usRejected
    result.reason = "the worker executable " & spec.executable &
      " is not an available absolute path"
    return
  if not validAbsolutePath(spec.stateDirectory):
    result.kind = usRejected
    result.reason = "the state directory " & spec.stateDirectory &
      " is not an absolute path"
    return
  for entry in spec.extraEnvironment:
    if not validEnvironmentEntry(entry):
      result.kind = usRejected
      result.reason = "the environment entry is not a NAME=VALUE entry"
      return
  let remaining = remainingAuthoritySeconds(spec.authorityExpiresAt, now)
  if remaining < 0:
    result.kind = usRejected
    result.reason = "the maintenance authority expiry " &
      spec.authorityExpiresAt & " is not a readable instant, so no bounded " &
      "unit can be submitted"
    return
  if remaining == 0:
    result.kind = usRejected
    result.reason = "the maintenance authority expired at " &
      spec.authorityExpiresAt & ", so no worker is submitted"
    return
  result.bootId = bootIdentity()
  let executed = runTool(ExecRequest(path: SystemdRunPath,
    args: submissionArguments(spec, remaining),
    limits: ExecLimits(deadlineMs: 30000, maxStdoutBytes: 256 * 1024,
                       maxStderrBytes: 256 * 1024),
    env: @[]))
  # ---- an unanswered submission is not a refused one -------------------------
  #
  # `systemd-run` is a **client**. If it times out, cannot be started, or is
  # interrupted, then this process never learned what the manager decided: the
  # unit may be running, it may have been rejected, and it may not exist. That
  # is `usUnknown`, and the caller records it as unresolved. Only a completed
  # client that returned a non-zero status carries the manager's own refusal.
  if executed.outcome != eoSucceeded or executed.exitCode != 0:
    let classified = classifySubmission(executed.outcome, executed.exitCode,
                                        executed.stderr, result.unit,
                                        result.bootId)
    result.kind = classified.kind
    result.reason = classified.reason
    return
  # The unit was accepted. Its identity is read back, because a unit that was
  # accepted is not yet a unit whose process is known.
  var lastReason = "the unit " & result.unit & " was accepted but its " &
    "identity was not observable"
  for attempt in 0 ..< SubmissionPollAttempts:
    let observed = readUnitState(result.unit)
    if observed.ok and observed.state.found and
       observed.state.invocationId.len > 0:
      result.kind = usSubmitted
      result.state = observed.state
      result.reason = ""
      return
    if not observed.ok:
      lastReason = observed.reason
    discard usleep(Useconds(SubmissionPollMicroseconds))
  result.kind = usUnknown
  result.reason = lastReason

proc stopUnit*(unit: string): tuple[ok: bool, reason: string] =
  ## Stop one worker unit.
  ##
  ## The stop is delivered to **systemd**, by unit identity, so a historical
  ## pid is never signalled and a reused pid can never be hit. `KillMode=mixed`
  ## turns the stop into the cancellation the worker already understands.
  if not unit.startsWith(UnitPrefix) or not unit.endsWith(UnitSuffix) or
     unit.len > MaxUnitNameLength:
    return (false, "the unit identity " & unit & " is not a worker unit " &
      "identity")
  let executed = runTool(ExecRequest(path: SystemctlPath,
    args: @["stop", unit],
    limits: ExecLimits(deadlineMs: 35000, maxStdoutBytes: 64 * 1024,
                       maxStderrBytes: 256 * 1024),
    env: @[]))
  if executed.outcome != eoSucceeded or executed.exitCode != 0:
    return (false, "the unit " & unit & " could not be stopped: " &
      executed.stderr.strip())
  (true, "")

