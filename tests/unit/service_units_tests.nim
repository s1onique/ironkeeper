## Tests for the systemd worker-unit adapter.
##
## The adapter is the boundary at which a **request** becomes a systemd
## **unit**, so the properties pinned here are the ones a mistake would
## silently remove:
##
##   * the unit identity is derived from a job identity that must satisfy a
##     closed grammar, so an arbitrary string can never become a unit name;
##   * the argument vector is structured - the executable, the entry point
##     and the job directory are separate arguments, and no shell exists
##     between the adapter and systemd;
##   * the worker unit declares no dependency on the control plane and keeps
##     its own explicit containment, because a transient unit inherits
##     nothing from the control plane's `[Service]` section;
##   * the unit's lifetime is bounded by the remaining maintenance authority.

import std/[os, strutils]

import testkit

from ironkeeper/service/units import UnitSpec, JobsSlice, UnitPrefix,
  UnitSuffix, reservationRoot, validJobIdentity, unitName, validAbsolutePath,
  remainingAuthoritySeconds, fixedProperties, submissionArguments,
  validEnvironmentEntry, parseUnitState, readUnitState, stopUnit, submitWorker,
  usRejected
from ironkeeper/storage/safety/admissionlock import StateRootEnv

const
  JobId = "job-20260101T000000Z-0001"
  UnitOfJob = "ironkeeper-job-20260101T000000Z-0001.service"
  StateDirectory = "/var/lib/ironkeeper"

proc specFor(jobId: string): UnitSpec =
  UnitSpec(jobId: jobId, executable: "/usr/bin/true",
           stateDirectory: StateDirectory,
           authorityExpiresAt: "2026-12-14T00:00:00Z")

proc witnessIdentity(t: TestSuite) =
  ## The unit identity is a total function of a validated job identity, and
  ## the grammar is closed.
  t.checkEq("the unit of a job is derived from it", unitName(JobId), UnitOfJob)
  t.check("the unit carries the worker prefix",
          unitName(JobId).startsWith(UnitPrefix))
  t.check("the unit carries the service suffix",
          unitName(JobId).endsWith(UnitSuffix))
  t.check("a well-formed job identity is accepted", validJobIdentity(JobId).ok)
  for refused in ["", "job-", "job-20260101T000000Z",
                  "job-2026010XT000000Z-0001", "job-20260101T000000Z-001",
                  "job-20260101t000000Z-0001", "job-20260101T000000Z-0001 ",
                  "../../etc/passwd", "job-20260101T000000Z-0001;reboot"]:
    t.check("the identity `" & refused & "` is refused",
            not validJobIdentity(refused).ok)

proc witnessArguments(t: TestSuite) =
  ## The submission is a structured argument vector for systemd-run.
  let spec = specFor(JobId)
  let args = submissionArguments(spec, 3600)
  t.check("the unit is named by the vector", args[0] == "--unit=" & UnitOfJob)
  t.check("the unit is placed in the worker slice",
          args[1] == "--slice=" & JobsSlice)
  t.check("the vector separates the command from the properties",
          "--" in args)
  # Everything after `--` is the command: the executable, the entry point and
  # the job directory are three arguments, not one string a shell would parse.
  let separator = args.find("--")
  t.checkEq("the command carries the executable, the entry point and the job",
            args.len - separator, 5)
  t.checkEq("the executable is its own argument", args[separator + 1],
            spec.executable)
  t.checkEq("the entry point is the service worker", args[separator + 2],
            "service-worker")
  t.checkEq("the job directory is derived from the state directory",
            args[^1], StateDirectory / "jobs" / JobId)


proc witnessContainment(t: TestSuite) =
  ## The worker unit keeps its own containment and declares no dependency on
  ## the control plane.
  let properties = fixedProperties(specFor(JobId), 3600)
  let joined = properties.join("\n")
  t.check("no unit is ever restarted", "--property=Restart=no" in properties)
  t.check("a stop is a cancellation",
          "--property=KillMode=mixed" in properties)
  t.check("the unit cannot outlive its authority",
          "--property=RuntimeMaxSec=3600s" in properties)
  t.check("privilege escalation is refused",
          "--property=NoNewPrivileges=yes" in properties)
  t.check("the file system is read-only except the state directory",
          "--property=ProtectSystem=strict" in properties)
  t.check("the state directory is the only writable path",
          "--property=ReadWritePaths=" & StateDirectory in properties)
  let reservationPath = "--property=ReadWritePaths=" &
    reservationRoot(specFor(JobId))
  t.check("the admission reservation namespace is writable",
          reservationPath in properties)
  let stateRootEntry = "--setenv=" & StateRootEnv & "=" & StateDirectory
  t.check("the worker is told the state root it shares with this unit",
          stateRootEntry in submissionArguments(specFor(JobId), 3600))
  t.check("the device tree is not hidden",
          not joined.contains("PrivateDevices="))
  t.check("the process tree stays observable",
          not joined.contains("ProcSubset=") and
          not joined.contains("ProtectProc="))
  t.check("the capabilities stay observable",
          not joined.contains("CapabilityBoundingSet="))
  # A dependency on the control plane would propagate its stop and restart to
  # the worker, which is the exact failure this boundary exists to remove.
  for dependency in ["PartOf=", "BindsTo=", "Requires="]:
    t.check("the unit declares no `" & dependency & "`",
            not joined.contains(dependency))

proc witnessAuthorityLifetime(t: TestSuite) =
  ## The unit's lifetime is the remaining authority lifetime, in whole
  ## seconds of exact integer arithmetic.
  # 2026-12-13T23:00:00Z, one hour before the authority expires
  let now = 1797202800.0
  t.checkEq("an hour of authority is an hour of runtime",
            remainingAuthoritySeconds("2026-12-14T00:00:00Z", now), 3600)
  t.checkEq("an expired authority has no remaining lifetime",
            remainingAuthoritySeconds("2026-12-14T00:00:00Z", now + 3600.0), 0)
  t.checkEq("an unreadable instant is refused",
            remainingAuthoritySeconds("not-an-instant", now), -1)
  t.checkEq("a non-UTC stamp is refused",
            remainingAuthoritySeconds("2026-12-14T00:00:00+03:00", now), -1)

proc witnessPathsAndEnvironment(t: TestSuite) =
  ## No caller-provided path or environment value is rendered into the vector
  ## unless it has the documented shape.
  t.check("an absolute state path is accepted", validAbsolutePath(StateDirectory))
  t.check("a relative path is refused", not validAbsolutePath("var/lib"))
  t.check("a parent component is refused",
          not validAbsolutePath("/var/lib/../../etc"))
  t.check("an empty path is refused", not validAbsolutePath(""))
  t.check("a newline in a path is refused",
          not validAbsolutePath("/var/lib/ironkeeper\nRestart=always"))
  t.check("a conventional environment entry is accepted",
          validEnvironmentEntry("IRONKEEPER_FIXTURE_AUTHORITY=loop5"))
  t.check("a lower-case name is refused", not validEnvironmentEntry("lower=1"))
  t.check("a name starting with a digit is refused",
          not validEnvironmentEntry("1ABC=1"))
  t.check("an entry without a separator is refused",
          not validEnvironmentEntry("NOEQUALS"))

proc witnessObservations(t: TestSuite) =
  ## What systemd reports is parsed by property name, and an absent unit is a
  ## fact rather than a failure.
  let observed = parseUnitState("LoadState=loaded\nActiveState=active\n" &
    "SubState=running\nInvocationID=deadbeef\nMainPID=4242\n")
  t.check("a loaded unit is found", observed.found)
  t.checkEq("the invocation identity is read", observed.invocationId,
            "deadbeef")
  t.checkEq("the main pid is read", observed.mainPid, 4242)
  t.checkEq("the active state is read", observed.activeState, "active")
  let absent = parseUnitState("LoadState=not-found\nActiveState=inactive\n" &
    "InvocationID=\nMainPID=0\n")
  t.check("an unknown unit is absent", not absent.found)
  when defined(linux):
    # The adapter refuses a value that is not a worker unit identity before it
    # executes anything, so a caller cannot name a unit of its own.
    t.check("a foreign unit identity is refused",
            not readUnitState("ssh.service").ok)
    t.check("a foreign unit is never stopped", not stopUnit("ssh.service").ok)

proc witnessRefusal(t: TestSuite) =
  ## An invalid job identity never reaches systemd at all.
  let outcome = submitWorker(specFor("../../etc/passwd"), 1796702800.0)
  t.checkEq("an unvalidated identity is rejected without submission",
            $outcome.kind, $usRejected)
  t.check("the refusal names the identity",
          outcome.reason.contains("job identity"))

proc runSuite*(): int =
  var t = newTestSuite("service-units")
  witnessIdentity(t)
  witnessArguments(t)
  witnessContainment(t)
  witnessAuthorityLifetime(t)
  witnessPathsAndEnvironment(t)
  witnessObservations(t)
  witnessRefusal(t)
  t.finish()

when isMainModule:
  quit(runSuite())

