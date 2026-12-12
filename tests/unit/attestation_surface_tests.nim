## The focused functional witnesses of the surface attestation.
##
## The suite exercises the **production** modules: the native surface
## reader, the attestation composition and the verdict rules. It never
## reimplements the logic it is testing.
##
## ## The halves are honest about which half ran
##
## The **platform-independent half** witnesses the comparison and verdict
## rules against constructed observation sets. These run everywhere.
##
## The **native half** needs a real Linux block device and runs only
## there. The device is **invocation owned**: the witness never touches a
## pre-existing runner disk. The fixture is named by
## `IRONKEEPER_TEST_BLOCK_DEVICE` and its expected facts by
## `IRONKEEPER_TEST_BLOCK_EXPECTATIONS`, the same conventions the
## incumbent device-handle witnesses use.
##
## When `IRONKEEPER_KERNEL_QUALIFICATION` is `mandatory`, a missing
## fixture **fails** the suite: a mandatory qualification never produces
## a success receipt from an unrun witness.

import std/[os, strutils, json, posix]

import testkit

from ironkeeper.storage.types import Observation, osObserved, osUnavailable,
  osConflicting
from ironkeeper.json.strictjson import parseStrict
from ironkeeper.storage.attestation.profile import sasUsedV1,
  HealthObservation, GrownDefectObservation, PendingDefectObservation,
  NonMediumErrorObservation, ReadUncorrectedObservation,
  VerifyUncorrectedObservation, TemperatureObservation, verdictName,
  DeviceVerdict
from ironkeeper.storage.attestation.compose import compareObservations,
  decideVerdict, ObservationComparison, ObservationDelta, odUnknown,
  odUnchanged, odIncreased, odReset, odIncomparable, asDiscovered, asAdmitted,
  asBaselined, asScanning, asPostcheck, asTerminal
from ironkeeper.storage.attestation.surface import SurfaceReadOutcome,
  SurfaceReadState, SurfaceCoverage, SurfaceFailure, srComplete, srFailed,
  srInterrupted, srCancelled, secIoError, secOther

proc mandatoryQualification(): bool =
  ## True when the caller demands that the native qualification actually ran.
  getEnv("IRONKEEPER_KERNEL_QUALIFICATION").toLowerAscii() == "mandatory"

proc observation(name: string, value: string,
                 status = osObserved): Observation =
  ## One observation of the constructed set.
  Observation(name: name, status: status, value: value, unit: "errors",
              source: "witness", sourceField: name, collectedAt: "now")

proc cleanBaseline(): seq[Observation] =
  ## A baseline set in which every mandatory observation was obtained.
  result = @[
    observation(HealthObservation, "PASS"),
    observation(GrownDefectObservation, "0"),
    observation(PendingDefectObservation, "0"),
    observation(NonMediumErrorObservation, "0"),
    observation(ReadUncorrectedObservation, "0"),
    observation(VerifyUncorrectedObservation, "0"),
    observation(TemperatureObservation, "32")
  ]

proc cleanFinal(): seq[Observation] =
  ## The final set that matches the baseline exactly.
  result = cleanBaseline()

proc completeOutcome(): SurfaceReadOutcome =
  ## The outcome of a surface read that covered the whole device.
  result.state = srComplete
  result.coverage = SurfaceCoverage(capacityBytes: 65536'u64, bytesRead: 65536'u64,
                                    bytesRequested: 65536'u64, complete: true,
                                    coverageBasisPoints: 10000, transfers: 1)
  result.directIo = true
  result.durationMs = 10
  result.bytesPerSecond = 6553600'u64

proc comparisonNamed(comparisons: seq[ObservationComparison],
                     name: string): ObservationComparison =
  ## The comparison of one quantity.
  for c in comparisons:
    if c.name == name:
      return c
  ObservationComparison(name: name, unit: "", baselineValue: "",
                        finalValue: "", baselineStatus: "unavailable",
                        finalStatus: "unavailable", relation: odUnknown,
                        delta: "", mandatory: false, note: "absent")

proc verdictWitnesses(t: var TestSuite) =
  ## The witnesses of the comparison rules and of the verdict rules.
  let profile = sasUsedV1()

  # ---- the unknown stays unknown --------------------------------------------
  let missingFinal = @[observation(HealthObservation, "PASS"),
                        observation(GrownDefectObservation, "0")]
  let compared = compareObservations(profile, cleanBaseline(), missingFinal)
  let missing = comparisonNamed(compared, PendingDefectObservation)
  t.check("a quantity that was not observed at both points is unknown",
          missing.relation == odUnknown)
  t.check("an unknown quantity carries no delta", missing.delta.len == 0)
  t.check("an unknown mandatory quantity stays visible",
          comparisonNamed(compared, HealthObservation).relation != odUnknown)

  # ---- a genuine zero delta is published ------------------------------------
  let same = compareObservations(profile, cleanBaseline(), cleanFinal())
  t.check("an unchanged counter is unchanged",
          comparisonNamed(same, GrownDefectObservation).relation == odUnchanged)
  t.checkEq("an unchanged counter publishes the zero delta it really has",
            comparisonNamed(same, GrownDefectObservation).delta, "0")

  # ---- a counter that decreased is a reset, never a zero delta -------------
  var resetFinal = cleanFinal()
  resetFinal[1].value = "0"
  resetFinal[2].value = "0"
  var grown = cleanBaseline()
  grown[1].value = "5"
  let reset = compareObservations(profile, grown, resetFinal)
  let resetComparison = comparisonNamed(reset, GrownDefectObservation)
  t.check("a decreased monotonic counter is a reset",
          resetComparison.relation == odReset)
  t.check("a reset counter carries no delta", resetComparison.delta.len == 0)

  # ---- a counter that grew ----------------------------------------------------
  var grownFinal = cleanFinal()
  grownFinal[1].value = "7"
  let grew = compareObservations(profile, cleanBaseline(), grownFinal)
  t.check("a counter that grew is increased",
          comparisonNamed(grew, GrownDefectObservation).relation == odIncreased)
  t.checkEq("the delta of a counter that grew is exact",
            comparisonNamed(grew, GrownDefectObservation).delta, "7")

  # ---- the verdicts ------------------------------------------------------------
  let clean = decideVerdict(profile, same, completeOutcome(), asTerminal)
  t.checkEq("a whole surface and clean observations are attested",
            verdictName(clean.verdict), "SURFACE_ATTESTED")

  let grewVerdict = decideVerdict(profile, grew, completeOutcome(), asTerminal)
  t.checkEq("a counter that grew is rejected",
            verdictName(grewVerdict.verdict), "REJECTED")

  let resetVerdict = decideVerdict(profile, reset, completeOutcome(), asTerminal)
  t.checkEq("a reset counter yields a conditional verdict",
            verdictName(resetVerdict.verdict), "CONDITIONAL")

  let incompleteVerdict = decideVerdict(profile, compared, completeOutcome(),
                                        asTerminal)
  t.checkEq("a missing mandatory observation is incomplete",
            verdictName(incompleteVerdict.verdict), "INCOMPLETE")

  # ---- a cancelled read cannot be attested -------------------------------------
  var cancelled = completeOutcome()
  cancelled.state = srCancelled
  let cancelledVerdict = decideVerdict(profile, same, cancelled, asScanning)
  t.checkEq("a cancelled read is cancelled",
            verdictName(cancelledVerdict.verdict), "CANCELLED")

  # ---- an interrupted read is incomplete ---------------------------------------
  var interrupted = completeOutcome()
  interrupted.state = srInterrupted
  interrupted.failure = SurfaceFailure(occurred: true, offsetBytes: 4096,
                                        category: secOther, errnoCode: 4,
                                        reason: "interrupted")
  let interruptedVerdict = decideVerdict(profile, same, interrupted, asScanning)
  t.checkEq("an interrupted read is incomplete",
            verdictName(interruptedVerdict.verdict), "INCOMPLETE")

  # ---- a refused operation is refused ------------------------------------------
  var refused = completeOutcome()
  refused.state = srFailed
  refused.coverage = SurfaceCoverage()
  refused.failure = SurfaceFailure(occurred: true, offsetBytes: 0,
                                    category: secOther, errnoCode: 0,
                                    reason: "the guard refused the operation")
  let refusedVerdict = decideVerdict(profile, same, refused, asAdmitted)
  t.checkEq("a guard refusal is refused",
            verdictName(refusedVerdict.verdict), "REFUSED")

  # ---- a medium read error is a rejection ---------------------------------------
  var ioError = completeOutcome()
  ioError.state = srFailed
  ioError.coverage = SurfaceCoverage(capacityBytes: 65536'u64, bytesRead: 0,
                                     bytesRequested: 65536'u64, complete: false,
                                     coverageBasisPoints: 0, transfers: 0)
  ioError.failure = SurfaceFailure(occurred: true, offsetBytes: 4096,
                                   category: secIoError, errnoCode: 5,
                                   reason: "the read failed")
  let ioVerdict = decideVerdict(profile, same, ioError, asScanning)
  t.checkEq("a medium read error rejects the device",
            verdictName(ioVerdict.verdict), "REJECTED")

  # ---- a short read is incomplete, not a rejection -------------------------------
  var shortRead = completeOutcome()
  shortRead.state = srFailed
  shortRead.coverage = SurfaceCoverage(capacityBytes: 65536'u64, bytesRead: 4096,
                                       bytesRequested: 65536'u64, complete: false,
                                       coverageBasisPoints: 625, transfers: 1)
  shortRead.failure = SurfaceFailure(occurred: true, offsetBytes: 4096,
                                     category: secOther, errnoCode: 0,
                                     reason: "the device returned fewer bytes")
  let shortVerdict = decideVerdict(profile, same, shortRead, asScanning)
  t.checkEq("a short read is incomplete",
            verdictName(shortVerdict.verdict), "INCOMPLETE")

when defined(linux):
  from ironkeeper.storage.safety.devicehandle import acquireReadOnly, close,
    isOpen, DeviceHandle, GeometryExpectation
  from ironkeeper.storage.safety.devapi import parseExactDecimal
  from ironkeeper.storage.attestation.surface import SurfaceExpectation,
    SurfaceReader, SurfaceReadOptions, readSurface, cancel

  type
    Fixture* = object
      ## The expectations of the invocation-owned fixture.
      path*: string
      backingFile*: string
      backingInode*: string
      major*: string
      minor*: string
      diskSequence*: string
      capacityBytes*: string
      logicalSectorSize*: string
      physicalSectorSize*: string

  proc blockDevicePath(): string =
    ## The invocation-owned block device of the witness.
    getEnv("IRONKEEPER_TEST_BLOCK_DEVICE")

  proc loadFixture(): tuple[ok: bool, fixture: Fixture, reason: string] =
    ## Load the expectations of the fixture from an **independent** source.
    let path = blockDevicePath()
    if path.len == 0:
      return (ok: false, fixture: Fixture(),
              reason: "no invocation-owned block device was named")
    let declarations = getEnv("IRONKEEPER_TEST_BLOCK_EXPECTATIONS")
    if declarations.len == 0:
      return (ok: false, fixture: Fixture(),
              reason: "the fixture declares no expectations")
    var text = ""
    try:
      text = readFile(declarations)
    except IOError, OSError:
      return (ok: false, fixture: Fixture(),
              reason: "the fixture expectations could not be read")
    let parsed = parseStrict(text)
    if not parsed.ok or parsed.node.kind != JObject:
      return (ok: false, fixture: Fixture(),
              reason: "the fixture expectations are not strict JSON")
    var fixture = Fixture(path: path)
    template required(name: string, field: untyped): untyped =
      let declared = parsed.node.getOrDefault(name)
      if declared.isNil or declared.kind != JString or declared.str.len == 0:
        return (ok: false, fixture: Fixture(),
                reason: "the fixture expectations omit " & name)
      field = declared.str
    required("backing_file", fixture.backingFile)
    required("backing_inode", fixture.backingInode)
    required("disk_sequence", fixture.diskSequence)
    required("capacity_bytes", fixture.capacityBytes)
    required("logical_sector_size", fixture.logicalSectorSize)
    required("physical_sector_size", fixture.physicalSectorSize)
    let number = parsed.node.getOrDefault("device_number")
    if number.isNil or number.kind != JString:
      return (ok: false, fixture: Fixture(),
              reason: "the fixture expectations omit device_number")
    let parts = number.str.split(":")
    if parts.len != 2:
      return (ok: false, fixture: Fixture(),
              reason: "the fixture names a non-canonical device number")
    fixture.major = parts[0]
    fixture.minor = parts[1]
    (ok: true, fixture: fixture, reason: "")

  proc nativeSurfaceWitnesses(t: var TestSuite) =
    ## The witnesses that need a real Linux block device.
    let loaded = loadFixture()
    if not loaded.ok:
      if mandatoryQualification():
        t.check("mandatory qualification requires an invocation-owned fixture: " &
                loaded.reason, false)
      else:
        t.check("the native surface witnesses were not executed", true)
      return
    let fixture = loaded.fixture

    # ---- the fixture is the one the invocation allocated ----------------------
    var statResult: Stat
    let backedOk = posix.stat(fixture.backingFile.cstring, statResult) == 0
    t.check("the backing file of the fixture exists", backedOk)
    if backedOk:
      t.checkEq("the backing file of the fixture is the declared one",
                $statResult.st_ino, fixture.backingInode)
    var nodeStat: Stat
    t.check("the fixture node is a block device",
            posix.stat(fixture.path.cstring, nodeStat) == 0 and
            posix.S_ISBLK(nodeStat.st_mode))

    # ---- the acquisition is read-only and verified ----------------------------
    let acquired = acquireReadOnly(fixture.path)
    t.check("the fixture is acquired read-only", acquired.ok)
    if not acquired.ok:
      if mandatoryQualification():
        t.check("mandatory qualification could not acquire the fixture: " &
                acquired.reason, false)
      return
    var handle = acquired.handle

    let capacity = parseExactDecimal(fixture.capacityBytes)
    t.check("the declared capacity parses exactly", capacity.ok)
    if not capacity.ok:
      close(handle)
      return

    let geometry = GeometryExpectation(
      capacityBytes: fixture.capacityBytes,
      logicalSectorSizeBytes: fixture.logicalSectorSize,
      physicalSectorSizeBytes: fixture.physicalSectorSize)
    let expectation = SurfaceExpectation(major: fixture.major,
      minor: fixture.minor, registration: fixture.diskSequence,
      geometry: geometry)

    # ---- 1. the exact coverage, including the final range ---------------------
    #
    # The transfer size is deliberately **not** a divisor of the capacity, so
    # that the final range is a short one and the witness exercises it.
    var reader = SurfaceReader()
    let outcome = readSurface(handle, expectation, SurfaceReadOptions(
      transferBytes: 12288, alignmentBytes: 4096), reader)
    t.check("the whole surface was read", outcome.state == srComplete)
    t.check("the coverage is complete", outcome.coverage.complete)
    t.checkEq("every addressable byte was read",
              $outcome.coverage.bytesRead, $outcome.coverage.capacityBytes)
    t.checkEq("the coverage is the exact capacity",
              $outcome.coverage.capacityBytes, $capacity.value)
    t.checkEq("the coverage is one hundred percent",
              outcome.coverage.coverageBasisPoints, 10000)
    t.check("more than one transfer was performed",
            outcome.coverage.transfers > 1)
    t.check("the capacity is not a whole number of transfers",
            outcome.coverage.capacityBytes mod 12288'u64 != 0)
    t.check("the final range was exercised",
            outcome.coverage.transfers * 12288'u64 > outcome.coverage.capacityBytes)
    t.check("no failure was recorded", not outcome.failure.occurred)
    t.check("the reader reports its progress",
            outcome.progress.len > 0)
    t.check("the reader measures a throughput",
            outcome.bytesPerSecond > 0 or outcome.durationMs == 0)

    # ---- 4. a cancellation cannot produce an attested result -------------------
    var cancelling = SurfaceReader()
    cancelling.cancelled = true
    let cancelled = readSurface(handle, expectation, SurfaceReadOptions(
      transferBytes: 12288, alignmentBytes: 4096), cancelling)
    t.check("a cancelled read is cancelled", cancelled.state == srCancelled)
    t.check("a cancelled read is not complete", not cancelled.coverage.complete)
    t.check("a cancelled read read nothing", cancelled.coverage.bytesRead == 0)
    let cancelledDecision = decideVerdict(sasUsedV1(),
      compareObservations(sasUsedV1(), cleanBaseline(), cleanFinal()),
      cancelled, asScanning)
    t.checkEq("a cancelled read cannot be attested",
              verdictName(cancelledDecision.verdict), "CANCELLED")

    # ---- 6. an identity change stops the qualification ------------------------
    #
    # The revalidation refuses the subject: the reader has to stop, and the
    # coverage it reports is the coverage it really achieved.
    var revalidating = SurfaceReader()
    revalidating.revalidate = proc(): tuple[ok: bool, reason: string] =
      (ok: false, reason: "the registration of the subject changed")
    let stopped = readSurface(handle, expectation, SurfaceReadOptions(
      transferBytes: 12288, alignmentBytes: 4096), revalidating)
    t.check("an identity change stops the read",
            stopped.state == srCancelled)
    t.check("the stopped read is not complete", not stopped.coverage.complete)
    t.check("the stopped read records the revocation",
            stopped.revalidationFailure.len > 0)

    # ---- a mismatched geometry is refused before anything is read --------------
    let wrongGeometry = GeometryExpectation(
      capacityBytes: $((capacity.value + 4096'u64)),
      logicalSectorSizeBytes: fixture.logicalSectorSize,
      physicalSectorSizeBytes: fixture.physicalSectorSize)
    let mismatched = SurfaceExpectation(major: fixture.major,
      minor: fixture.minor, registration: fixture.diskSequence,
      geometry: wrongGeometry)
    let refused = readSurface(handle, mismatched, SurfaceReadOptions(), reader)
    t.check("a mismatched capacity is refused", refused.state == srFailed)
    t.check("the refusal reads nothing", refused.coverage.bytesRead == 0)
    t.check("the refusal explains the mismatch",
            refused.failure.reason.contains("capacity"))

    # ---- a mismatched registration is refused -----------------------------------
    let wrongRegistration = SurfaceExpectation(major: fixture.major,
      minor: fixture.minor, registration: "999999", geometry: geometry)
    let refusedIdentity = readSurface(handle, wrongRegistration,
                                      SurfaceReadOptions(), reader)
    t.check("a mismatched registration is refused",
            refusedIdentity.state == srFailed)
    t.check("the identity refusal reads nothing",
            refusedIdentity.coverage.bytesRead == 0)

    # ---- a closed handle is refused ---------------------------------------------
    close(handle)
    let closed = readSurface(handle, expectation, SurfaceReadOptions(), reader)
    t.check("a closed handle is refused", closed.state == srFailed)
    t.check("the closed-handle refusal reads nothing",
            closed.coverage.bytesRead == 0)

  proc supervisorCancellationWitnesses(t: var TestSuite) =
    ## The witnesses of the **supervisor cancellation** boundary.
    ##
    ## The correction connects the live cancellation state of the
    ## supervisor to the running operation. The reader consults it at
    ## every transfer boundary, so a supervisor that revokes the run stops
    ## the scan **while it is in flight**, and the coverage that the
    ## receipt carries is the last valid progress.
    ##
    ## The witness uses the **production reader** and the invocation-owned
    ## fixture: it never reimplements the boundary it is testing.
    let loaded = loadFixture()
    if not loaded.ok:
      if mandatoryQualification():
        t.check("mandatory qualification requires an invocation-owned fixture: " &
                loaded.reason, false)
      else:
        t.check("the supervisor cancellation witnesses were not executed", true)
      return
    let fixture = loaded.fixture
    let acquired = acquireReadOnly(fixture.path)
    t.check("the fixture is acquired read-only", acquired.ok)
    if not acquired.ok:
      if mandatoryQualification():
        t.check("mandatory qualification could not acquire the fixture: " &
                acquired.reason, false)
      return
    var handle = acquired.handle
    let capacity = parseExactDecimal(fixture.capacityBytes)
    if not capacity.ok:
      close(handle)
      return
    let geometry = GeometryExpectation(
      capacityBytes: fixture.capacityBytes,
      logicalSectorSizeBytes: fixture.logicalSectorSize,
      physicalSectorSizeBytes: fixture.physicalSectorSize)
    let expectation = SurfaceExpectation(major: fixture.major,
      minor: fixture.minor, registration: fixture.diskSequence,
      geometry: geometry)

    # ---- the supervisor revokes the run while the read is in flight ----------
    #
    # The callback is consulted at the transfer boundary, so it is
    # consulted **during** the read. It reports the cancellation after the
    # first transfer, which is what a supervisor that revokes the run
    # shortly after it started looks like.
    var transfers = 0
    var live = SurfaceReader()
    live.isCancelled = proc(): bool =
      inc transfers
      transfers > 1
    let revoked = readSurface(handle, expectation, SurfaceReadOptions(
      transferBytes: 12288, alignmentBytes: 4096), live)
    t.check("a revoked run is cancelled", revoked.state == srCancelled)
    t.check("a revoked run is not complete", not revoked.coverage.complete)
    t.check("the supervisor callback was consulted during the read",
            transfers > 1)
    t.check("a revoked run preserves the last valid progress",
            revoked.coverage.bytesRead > 0 or revoked.coverage.transfers == 0)
    t.check("a revoked run read less than the whole surface",
            revoked.coverage.bytesRead < revoked.coverage.capacityBytes)
    let revokedDecision = decideVerdict(sasUsedV1(),
      compareObservations(sasUsedV1(), cleanBaseline(), cleanFinal()),
      revoked, asScanning)
    t.checkEq("a revoked run cannot be attested",
              verdictName(revokedDecision.verdict), "CANCELLED")

    # ---- a supervisor that never revokes the run lets it finish ----------------
    var never = SurfaceReader()
    never.isCancelled = proc(): bool = false
    let complete = readSurface(handle, expectation, SurfaceReadOptions(
      transferBytes: 12288, alignmentBytes: 4096), never)
    t.check("a run that is never revoked completes",
            complete.state == srComplete)
    t.check("a run that is never revoked reads the whole surface",
            complete.coverage.complete)
    close(handle)

  proc finalRevalidationWitnesses(t: var TestSuite) =
    ## The witnesses of the **final revalidation** boundary.
    ##
    ## The correction revalidates the identity and the maintenance
    ## authority **after** the final telemetry was acquired and **before**
    ## the operation can complete successfully. A revalidation that fails
    ## has to stop the read, and the coverage it reports is the coverage it
    ## really achieved.
    let loaded = loadFixture()
    if not loaded.ok:
      if mandatoryQualification():
        t.check("mandatory qualification requires an invocation-owned fixture: " &
                loaded.reason, false)
      else:
        t.check("the final revalidation witnesses were not executed", true)
      return
    let fixture = loaded.fixture
    let acquired = acquireReadOnly(fixture.path)
    if not acquired.ok:
      if mandatoryQualification():
        t.check("mandatory qualification could not acquire the fixture: " &
                acquired.reason, false)
      return
    var handle = acquired.handle
    let capacity = parseExactDecimal(fixture.capacityBytes)
    if not capacity.ok:
      close(handle)
      return
    let geometry = GeometryExpectation(
      capacityBytes: fixture.capacityBytes,
      logicalSectorSizeBytes: fixture.logicalSectorSize,
      physicalSectorSizeBytes: fixture.physicalSectorSize)
    let expectation = SurfaceExpectation(major: fixture.major,
      minor: fixture.minor, registration: fixture.diskSequence,
      geometry: geometry)

    # ---- a maintenance authority that lapsed stops the read --------------------
    var lapsed = SurfaceReader()
    lapsed.revalidate = proc(): tuple[ok: bool, reason: string] =
      (ok: false,
       reason: "the maintenance authority is no longer established")
    let stopped = readSurface(handle, expectation, SurfaceReadOptions(
      transferBytes: 12288, alignmentBytes: 4096), lapsed)
    t.check("a lapsed authority stops the read", stopped.state == srCancelled)
    t.check("a lapsed authority is not complete", not stopped.coverage.complete)
    t.check("a lapsed authority records the revocation",
            stopped.revalidationFailure.len > 0)
    t.check("a lapsed authority reads less than the whole surface",
            stopped.coverage.bytesRead < stopped.coverage.capacityBytes)
    close(handle)

proc runSuite*(): int =
  ## Run the focused witnesses of the surface attestation.
  var t = newTestSuite("attestation-surface")
  verdictWitnesses(t)
  when not defined(linux):
    if mandatoryQualification():
      t.check("mandatory kernel qualification needs a Linux runner", false)
    else:
      t.check("the native surface witnesses need Linux", true)
  else:
    nativeSurfaceWitnesses(t)
    supervisorCancellationWitnesses(t)
    finalRevalidationWitnesses(t)
  return t.finish()

when isMainModule:
  quit(runSuite())
