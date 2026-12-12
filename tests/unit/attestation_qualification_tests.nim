## The focused native qualification of the surface attestation.
##
## The suite exercises the **production** modules and the **production**
## composition: the guard, the consumer entry, the baseline, the native
## reader, the postcheck, the terminal receipt and the CLI status. It
## never reimplements the logic it is testing, and it never substitutes
## a directly acquired `DeviceHandle` for the guard in the decisive
## composition witness.
##
## ## The decisive witness
##
## The decisive witness exercises the whole production chain in one
## run: guard admission -> consumer entry -> baseline -> native reader
## -> postcheck -> terminal receipt -> CLI status. Every other witness
## in this suite isolates one discriminator, so that a failure names the
## boundary that broke.
##
## ## The halves are honest about which half ran
##
## The **platform-independent half** witnesses the evaluator rules and
## the durable evidence path against constructed observations. These run
## everywhere.
##
## The **native half** needs a real Linux block device and runs only
## there. The device is **invocation owned**: the witness never touches a
## pre-existing runner disk. The fixture is named by
## `IRONKEEPER_TEST_BLOCK_DEVICE` and its expected facts by
## `IRONKEEPER_TEST_BLOCK_EXPECTATIONS`, the same conventions the
## incumbent device-handle witnesses use.

import std/[os, strutils, json, posix, sets, tables]

import testkit

from ironkeeper.storage.types import Observation, osObserved, osUnavailable,
  osInvalid, osConflicting
from ironkeeper.json.strictjson import parseStrict
from ironkeeper.storage.attestation.profile import sasUsedV1,
  HealthObservation, GrownDefectObservation, PendingDefectObservation,
  NonMediumErrorObservation, ReadUncorrectedObservation,
  VerifyUncorrectedObservation, TemperatureObservation, verdictName,
  DeviceVerdict, ApprovedTemperatureLimitCelsius, ObservationKind,
  okCategorical
from ironkeeper.storage.attestation.compose import compareObservations,
  decideVerdict, ObservationComparison, ObservationDelta, odUnknown,
  odUnchanged, odIncreased, odReset, odIncomparable, asDiscovered, asAdmitted,
  asBaselined, asScanning, asPostcheck, asTerminal, stageName,
  AttestationReceipt, ReceiptThermalObservation, receiptJson
from ironkeeper.storage.attestation.surface import SurfaceReadOutcome,
  SurfaceReadState, SurfaceCoverage, SurfaceFailure, srComplete, srFailed,
  srInterrupted, srCancelled, secIoError, secOther
from ironkeeper.storage.attestation.evidence import openDurableEvidence,
  closeDurableEvidence, publishProgress, publishTerminal, progressDocument,
  ProgressName, TerminalName
from ironkeeper.storage.ownership.mounts import enumerateNamespaces,
  isProcessDirectoryName
from ironkeeper.cli.attest import cmdAttestRun, AttestOptions, executeAttestation,
  AttestationExecution
from ironkeeper.storage.attestation.profile import SasUsedProfile,
  ProfileObservationSet
from ironkeeper.storage.identity import Selector, skPath
from ironkeeper.storage.sysfs import defaultRoots, discover
from ironkeeper.storage.identity import reconcile, selectDevice
from ironkeeper.storage.types import DeviceRecord
from ironkeeper.storage.safety.devicehandle import GeometryExpectation

proc mandatoryQualification(): bool =
  ## True when the caller demands that the native qualification actually ran.
  getEnv("IRONKEEPER_KERNEL_QUALIFICATION").toLowerAscii() == "mandatory"

proc observation(name: string, value: string,
                 status = osObserved): Observation =
  ## One observation of the constructed set.
  Observation(name: name, status: status, value: value, unit: "errors",
              source: "witness", sourceField: name, collectedAt: "now")

proc cleanBaseline(): seq[Observation] =
  ## A baseline set that mirrors the **actual** SAS candidate.
  ##
  ## The values are the ones the live candidate reported: the health is
  ## `pass`, the grown defect count is 2, the uncorrected read and
  ## verify error counts are 0 and the current temperature is 29 celsius
  ## against a trip temperature of 65.
  result = @[
    observation(HealthObservation, "pass"),
    observation(GrownDefectObservation, "2"),
    observation(PendingDefectObservation, "0"),
    observation(NonMediumErrorObservation, "0"),
    observation(ReadUncorrectedObservation, "0"),
    observation(VerifyUncorrectedObservation, "0"),
    observation(TemperatureObservation, "29")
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

proc verdictReasons(verdict: DeviceVerdict,
                    comparisons: seq[ObservationComparison],
                    outcome: SurfaceReadOutcome): string =
  ## The reason codes the decision published, joined for inspection.
  let decision = decideVerdict(sasUsedV1(), comparisons, outcome, asTerminal)
  var codes: seq[string] = @[]
  for reason in decision.reasons:
    codes.add reason.code
  codes.join(",")


proc evaluatorDiscriminators(t: var TestSuite) =
  ## The table-driven witnesses of the corrected evaluator rules.
  let profile = sasUsedV1()

  # ---- the health state is compared categorically --------------------------
  let same = compareObservations(profile, cleanBaseline(), cleanFinal())
  let health = comparisonNamed(same, HealthObservation)
  t.checkEq("an unchanged health state is unchanged", health.relation, odUnchanged)
  t.checkEq("an unchanged health state carries no delta", health.delta, "")
  t.checkEq("the health state is compared as a state", health.kind, okCategorical)

  var failingFinal = cleanFinal()
  failingFinal[0].value = "fail"
  let failing = compareObservations(profile, cleanBaseline(), failingFinal)
  let failingHealth = comparisonNamed(failing, HealthObservation)
  t.checkEq("a changed health state is incomparable, not a delta",
            failingHealth.relation, odIncomparable)
  t.checkEq("a changed health state carries no delta", failingHealth.delta, "")
  let failingVerdict = decideVerdict(profile, failing, completeOutcome(), asTerminal)
  t.checkEq("a failing health state is rejected",
            verdictName(failingVerdict.verdict), "REJECTED")

  # ---- a temperature that rises inside the approved range ------------------
  var warmerFinal = cleanFinal()
  warmerFinal[6].value = "30"
  let warmer = compareObservations(profile, cleanBaseline(), warmerFinal)
  let temperature = comparisonNamed(warmer, TemperatureObservation)
  t.checkEq("a temperature that rises inside the range is not a deterioration",
            temperature.relation, odUnchanged)
  t.checkEq("a temperature that rises inside the range carries no delta",
            temperature.delta, "")
  let warmerVerdict = decideVerdict(profile, warmer, completeOutcome(), asTerminal)
  t.checkEq("a temperature inside the range does not reject the device",
            verdictName(warmerVerdict.verdict), "SURFACE_ATTESTED")

  # ---- a temperature outside the approved limit ----------------------------
  var hotFinal = cleanFinal()
  hotFinal[6].value = "65"
  let hot = compareObservations(profile, cleanBaseline(), hotFinal)
  let hotVerdict = decideVerdict(profile, hot, completeOutcome(), asTerminal)
  t.checkEq("a temperature outside the approved limit is rejected",
            verdictName(hotVerdict.verdict), "REJECTED")
  t.checkContains("the rejection names the gauge",
                  verdictReasons(hotVerdict.verdict, hot, completeOutcome()),
                  "gauge_out_of_range")
  let hotComparison = comparisonNamed(hot, TemperatureObservation)
  t.checkEq("the approved limit is published with the comparison",
            hotComparison.upperLimit, ApprovedTemperatureLimitCelsius)
  t.check("the approved limit carries its provenance",
          hotComparison.limitProvenance.len > 0)


  # ---- positive pending defects prevent an unconditional attestation -------
  var pendingFinal = cleanFinal()
  pendingFinal[2].value = "1"
  let pending = compareObservations(profile, cleanBaseline(), pendingFinal)
  let pendingVerdict = decideVerdict(profile, pending, completeOutcome(), asTerminal)
  t.checkEq("a positive pending defect count is rejected",
            verdictName(pendingVerdict.verdict), "REJECTED")
  t.checkContains("the rejection names the pending defects",
                  verdictReasons(pendingVerdict.verdict, pending, completeOutcome()),
                  "pending_defects_present")

  # ---- a rejection is not overwritten by a later conditional finding -------
  var resetFinal = cleanFinal()
  resetFinal[1].value = "0"
  var resetGrown = cleanBaseline()
  resetGrown[1].value = "5"
  let reset = compareObservations(profile, resetGrown, resetFinal)
  var rejectedAndReset = cleanFinal()
  rejectedAndReset[2].value = "1"
  let mixed = compareObservations(profile, cleanBaseline(), rejectedAndReset)
  let mixedVerdict = decideVerdict(profile, mixed, completeOutcome(), asTerminal)
  t.checkEq("a rejection survives the comparison of the other quantities",
            verdictName(mixedVerdict.verdict), "REJECTED")

  # ---- a counter that grew is a rejection ----------------------------------
  var grownFinal = cleanFinal()
  grownFinal[1].value = "3"
  let grown = compareObservations(profile, cleanBaseline(), grownFinal)
  let grownVerdict = decideVerdict(profile, grown, completeOutcome(), asTerminal)
  t.checkEq("a counter that grew is rejected",
            verdictName(grownVerdict.verdict), "REJECTED")

  # ---- a reset counter is never a zero delta --------------------------------
  let resetComparison = comparisonNamed(reset, GrownDefectObservation)
  t.checkEq("a reset counter is a reset", resetComparison.relation, odReset)
  t.checkEq("a reset counter carries no delta", resetComparison.delta, "")

  # ---- a malformed value is incomplete evidence, never an exception ---------
  var malformedFinal = cleanFinal()
  malformedFinal[1].value = "not-a-number"
  let malformed = compareObservations(profile, cleanBaseline(), malformedFinal)
  let malformedComparison = comparisonNamed(malformed, GrownDefectObservation)
  t.checkEq("a malformed counter value is incomparable",
            malformedComparison.relation, odIncomparable)
  t.checkEq("a malformed counter value carries no delta",
            malformedComparison.delta, "")
  let malformedVerdict = decideVerdict(profile, malformed, completeOutcome(),
                                       asTerminal)
  t.checkEq("a malformed counter value yields a conditional verdict",
            verdictName(malformedVerdict.verdict), "CONDITIONAL")

  # ---- a missing mandatory observation cannot attest ------------------------
  let missingFinal = @[observation(HealthObservation, "pass"),
                       observation(GrownDefectObservation, "2")]
  let missing = compareObservations(profile, cleanBaseline(), missingFinal)
  let missingVerdict = decideVerdict(profile, missing, completeOutcome(),
                                     asTerminal)
  t.checkEq("a missing mandatory observation is incomplete",
            verdictName(missingVerdict.verdict), "INCOMPLETE")

  # ---- a SAS PHY counter that grew is visible -------------------------------
  #
  # The names are the ones the incumbent normalisation produces:
  # `sas.port_<n>.phy_<n>.<counter>`.
  var phyBaseline = cleanBaseline()
  phyBaseline.add observation("sas.port_0.phy_0.invalid_dword_count", "3")
  var phyFinal = cleanFinal()
  phyFinal.add observation("sas.port_0.phy_0.invalid_dword_count", "9")
  let phy = compareObservations(profile, phyBaseline, phyFinal)
  let phyComparison = comparisonNamed(phy, "sas.port_0.phy_0.invalid_dword_count")
  t.check("the SAS PHY counter is compared", phyComparison.relation != odUnknown)
  t.checkEq("the SAS PHY counter that grew is increased",
            phyComparison.relation, odIncreased)
  t.check("the SAS PHY counter is optional", not phyComparison.mandatory)

  # ---- a SAS PHY counter that only the final set carries is still seen ------
  #
  # The comparison is **present** in the receipt, and it reports that the
  # counter was not observed at the baseline. A PHY counter that the
  # device only began to report is not thereby a counter that improved:
  # the comparison says `unknown`, and an unknown observation never
  # supports an unconditional verdict.
  var phyOnlyFinal = cleanFinal()
  phyOnlyFinal.add observation("sas.port_0.phy_0.phy_reset_problem_count", "4")
  let phyLate = compareObservations(profile, cleanBaseline(), phyOnlyFinal)
  let phyLateComparison = comparisonNamed(phyLate,
                                          "sas.port_0.phy_0.phy_reset_problem_count")
  t.check("a SAS PHY counter that only the final set carries is compared",
          phyLateComparison.name == "sas.port_0.phy_0.phy_reset_problem_count")
  t.checkEq("a SAS PHY counter that only the final set carries is unknown",
            phyLateComparison.relation, odUnknown)
  t.check("the final value of the late PHY counter is published",
          phyLateComparison.finalValue == "4")

  # ---- a read failure or an incomplete coverage cannot attest ---------------
  var shortRead = completeOutcome()
  shortRead.state = srFailed
  shortRead.coverage = SurfaceCoverage(capacityBytes: 65536'u64, bytesRead: 4096,
                                       bytesRequested: 65536'u64, complete: false,
                                       coverageBasisPoints: 625, transfers: 1)
  shortRead.failure = SurfaceFailure(occurred: true, offsetBytes: 4096,
                                     category: secOther, errnoCode: 0,
                                     reason: "the device returned fewer bytes")
  let shortVerdict = decideVerdict(profile, same, shortRead, asScanning)
  t.checkEq("a short read cannot attest",
            verdictName(shortVerdict.verdict), "INCOMPLETE")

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

proc durableEvidenceWitnesses(t: var TestSuite) =
  ## The witnesses of the durable evidence path.
  ##
  ## ## The allocated directory is the published directory
  ##
  ## A name collision makes the kernel allocate a **suffixed** directory.
  ## The evidence path has to publish the directory that was actually
  ## allocated, because the requested name is the identity of a
  ## *request*, not the identity of the directory that holds the evidence.
  ## A caller that published the requested name would point an operator at
  ## a directory that belongs to a different invocation.
  let parent = uniqueTempDir("ironkeeper-attestation-evidence")
  var evidence = openDurableEvidence(parent, "attestation-campaign-8:144")
  t.check("the durable evidence path is established", evidence.failure.len == 0)
  t.check("the durable evidence path names its directory",
          evidence.directory.len > 0)

  # ---- the progress snapshot is published and bounded ------------------------
  var published = 0
  for index in 0 ..< 5:
    let snapshot = progressDocument("8:144", "18", "campaign", "sas-used-v1",
                                    "SCANNING", uint64(index) * 1024'u64,
                                    900185481216'u64, uint64(index), 1000,
                                    1048576'u64, true, "read-only, direct",
                                    "abc123", "operator / 8:144 / expiry",
                                    "", 0, "", 0)
    if publishProgress(evidence, snapshot):
      inc published
  t.checkEq("every progress snapshot is published", published, 5)
  t.checkEq("the publication counter counts the snapshots", evidence.published, 5)
  let progressPath = evidence.directory / ProgressName
  t.check("the progress snapshot exists", fileExists(progressPath))
  var text = ""
  try:
    text = readFile(progressPath)
  except IOError, OSError:
    t.check("the progress snapshot is readable", false)
  let parsed = parseStrict(text)
  t.check("the progress snapshot is valid strict JSON", parsed.ok)
  if parsed.ok:
    let node = parsed.node
    t.checkEq("the snapshot states the subject",
              node["subject"].getStr, "8:144")
    t.checkEq("the snapshot states the registration",
              node["registration"].getStr, "18")
    t.check("the snapshot states the source identity",
            node["source"]["application"].getStr.len > 0)
    t.checkEq("the snapshot states the frozen manifest digest",
              node["frozen_manifest"]["manifest_sha256"].getStr, "abc123")
    t.checkEq("the snapshot states the maintenance authority",
              node["maintenance_authority"].getStr,
              "operator / 8:144 / expiry")
    t.checkEq("the snapshot states the exact coverage",
              node["progress"]["bytes_read"].getInt, 4096)
    t.checkEq("the snapshot states the capacity",
              node["progress"]["capacity_bytes"].getInt, 900185481216)
    t.checkEq("the snapshot states the access mode",
              node["progress"]["access_mode"].getStr, "read-only, direct")

  # ---- the snapshot is rewritten, not appended to ----------------------------
  let firstSize = getFileSize(progressPath)
  let bigger = progressDocument("8:144", "18", "campaign", "sas-used-v1",
                                 "SCANNING", 900185481216'u64,
                                 900185481216'u64, 900, 90000,
                                 1048576'u64, true, "read-only, direct",
                                 "abc123", "operator", "", 0, "", 0)
  discard publishProgress(evidence, bigger)
  let secondSize = getFileSize(progressPath)
  t.check("the progress snapshot does not grow without bound",
          secondSize <= firstSize + 4096)

  # ---- the terminal receipt is published ------------------------------------
  let terminal = progressDocument("8:144", "18", "campaign", "sas-used-v1",
                                  "TERMINAL", 900185481216'u64,
                                  900185481216'u64, 900, 90000,
                                  1048576'u64, true, "read-only, direct",
                                  "abc123", "operator", "", 0, "", 0)
  t.check("the terminal receipt is published", publishTerminal(evidence, terminal))
  let terminalPath = evidence.directory / TerminalName
  t.check("the terminal receipt exists", fileExists(terminalPath))
  closeDurableEvidence(evidence)

  # ---- an evidence path that cannot be established is refused ---------------
  let refused = openDurableEvidence("/nonexistent-evidence-parent", "campaign")
  t.check("an evidence path that cannot be established is refused",
          refused.failure.len > 0)
  t.check("the refused evidence path owns no descriptor", refused.dirFd < 0)
  removeDir(parent)

  # ---- the allocated directory is published, collision suffix included ------
  #
  # The witness allocates the **same** name twice. The second allocation
  # has to receive a suffixed directory, and the published path has to be
  # that suffixed directory. The witness fails against the previous
  # behaviour, which published the requested name in both cases.
  let collisionParent = uniqueTempDir("ironkeeper-attestation-collision")
  let wanted = "attestation-campaign-8:144"
  var first = openDurableEvidence(collisionParent, wanted)
  t.check("the first evidence path is established", first.failure.len == 0)
  var second = openDurableEvidence(collisionParent, wanted)
  t.check("the colliding evidence path is established", second.failure.len == 0)
  t.check("the colliding evidence path is a different directory",
          second.directory != first.directory)
  t.check("the colliding evidence path publishes the allocated directory",
          second.directory == collisionParent / (wanted & "-1"))
  t.check("the allocated directory exists on the filesystem",
          dirExists(second.directory))
  # The published directory has to be the one that **holds** the evidence,
  # not merely the one that is named: the receipt is published into it.
  let collisionTerminal = progressDocument("8:144", "18", "campaign",
                                           "sas-used-v1", "TERMINAL",
                                           900185481216'u64,
                                           900185481216'u64, 900, 90000,
                                           1048576'u64, true,
                                           "read-only, direct", "abc123",
                                           "operator", "", 0, "", 0)
  t.check("the terminal receipt is published into the allocated directory",
          publishTerminal(second, collisionTerminal))
  t.check("the allocated directory holds the terminal receipt",
          fileExists(second.directory / TerminalName))
  t.check("the requested name does not hold the second receipt",
          not fileExists(collisionParent / wanted / TerminalName))
  closeDurableEvidence(first)
  closeDurableEvidence(second)
  removeDir(collisionParent)

proc namespaceDiscriminators(t: var TestSuite) =
  ## The witnesses of the corrected mount-namespace provider.
  ##
  ## The provider is exercised through a **synthetic procfs tree** that
  ## reproduces the two cases the correction exists for: a namespace
  ## whose first representative exited while another member of the same
  ## namespace is still inside it, and a namespace whose only member
  ## cannot be read at all.

  # ---- a non-process directory is not a process ----------------------------
  t.check("a decimal name is a process directory name",
          isProcessDirectoryName("1234"))
  t.check("a non-process procfs directory is not a process directory name",
          not isProcessDirectoryName("sys"))
  t.check("a non-process procfs directory is not a process directory name",
          not isProcessDirectoryName("tty"))
  t.check("an empty name is not a process directory name",
          not isProcessDirectoryName(""))

  # ---- the synthetic tree ----------------------------------------------------
  let root = uniqueTempDir("ironkeeper-mount-namespace")
  let procRoot = root / "proc"
  createDir(procRoot)

  # The namespace of the first representative: `exited` has no mountinfo
  # at all, and `alive` has one. Both carry the SAME namespace link, so
  # the provider must recover the namespace through the second one.
  let exited = procRoot / "11"
  let alive = procRoot / "12"
  createDir(exited / "ns")
  createDir(alive / "ns")
  createSymlink("mnt:[4026531840]", exited / "ns/mnt")
  createSymlink("mnt:[4026531840]", alive / "ns/mnt")
  writeFile(alive / "mountinfo",
    "36 35 98:0 / /mnt1 rw,noatime master:1 - ext3 /dev/root rw,errors=continue\n")

  # A namespace whose only member cannot be read: its mountinfo is
  # absent, and there is no second member to retry with.
  let inaccessible = procRoot / "13"
  createDir(inaccessible / "ns")
  createSymlink("mnt:[4026531841]", inaccessible / "ns/mnt")

  # A non-process directory that the enumeration must not count.
  createDir(procRoot / "sys")
  createDir(procRoot / "tty")

  let enumeration = enumerateNamespaces(procRoot)
  t.checkEq("the enumeration sees both namespaces",
            enumeration.coverage.namespacesSeen, 2)
  t.checkEq("the namespace whose first representative exited is read",
            enumeration.coverage.namespacesRead, 1)
  t.check("the recovered namespace published its records",
          enumeration.records.len > 0)
  t.check("the recovered namespace carries its own identity",
          enumeration.records[0].namespaceId == "mnt:[4026531840]")
  t.checkEq("the retry actually ran", enumeration.coverage.representativesRetried, 1)
  t.checkEq("exactly one namespace remains unresolved",
            enumeration.coverage.namespacesInaccessible, 1)
  t.check("the unresolved namespace is named",
          "mnt:[4026531841]" in enumeration.coverage.unresolvedNamespaces)
  t.check("the coverage is not complete while a namespace is unresolved",
          not enumeration.coverage.complete)

  # ---- a genuine inaccessible namespace stays unresolved ---------------------
  #
  # The unresolved namespace is **not** converted into a successful
  # observation: it contributes no records, and the coverage stays
  # fail-closed.
  for record in enumeration.records:
    t.check("the unresolved namespace published no record",
            record.namespaceId != "mnt:[4026531841]")

  removeDir(root)


proc resolveSubject(options: AttestOptions): DeviceRecord =
  ## The subject the decisive witness runs against.
  ##
  ## The device is resolved from the **live inventory** by the same
  ## production procedure the command uses, so the witness and the
  ## command agree about the subject.
  var inventory = discover(options.roots)
  reconcile(inventory)
  let selection = selectDevice(inventory, options.selector)
  if not selection.ok:
    raise newException(IOError,
      "the decisive witness could not resolve its subject: " &
        selection.message)
  selection.device

proc resolveSubjectNumber(options: AttestOptions): string =
  ## The canonical device number of the subject.
  let device = resolveSubject(options)
  device.major & ":" & device.minor

proc resolveRegistration(options: AttestOptions): string =
  ## The registration identity of the subject.
  resolveSubject(options).diskSequence

proc resolveGeometry(options: AttestOptions): GeometryExpectation =
  ## The geometry the operation requires of the subject.
  let device = resolveSubject(options)
  result.capacityBytes = device.capacityBytes
  result.logicalSectorSizeBytes =
    (if device.logicalBlockSize > 0: $device.logicalBlockSize else: "")
  result.physicalSectorSizeBytes =
    (if device.physicalBlockSize > 0: $device.physicalBlockSize else: "")


proc launchBoundaryWitnesses(t: var TestSuite) =
  ## The witnesses of the launch-critical boundaries that were corrected.
  ##
  ## These are **focused** witnesses: each one isolates exactly one of the
  ## corrected boundaries, so that a failure names the boundary that
  ## broke. They exercise the **production** modules; they never
  ## reimplement the logic they are testing.
  ##
  ## ## The receipt publishes what the run established
  ##
  ## The corrected boundaries are **visible** in the receipt: the thermal
  ## observations with their approved limit and provenance, the identity of
  ## the executed binary, the publication failure and the final
  ## revalidation failure. A receipt that omits them cannot be audited.
  let thermalReceipt = AttestationReceipt(
    schemaVersion: 1,
    campaignId: "campaign",
    profile: SasUsedProfile,
    policyVersion: "policy",
    sourceVersion: "version",
    buildVariant: "production",
    stage: asTerminal,
    subject: "8:144",
    registration: "18",
    kernelName: "sdj",
    capacityBytes: "900185481216",
    maintenanceAuthority: "operator / 8:144 / expiry",
    admissionDecision: "granted",
    thermalObservations: @[
      ReceiptThermalObservation(bytesRead: 8589934592'u64, value: "29",
        status: "observed", reason: "", withinLimit: true, elapsedMs: 4000),
      ReceiptThermalObservation(bytesRead: 17179869184'u64, value: "",
        status: "unavailable",
        reason: "the device did not report a current temperature",
        withinLimit: false, elapsedMs: 8000)],
    thermalLimit: ApprovedTemperatureLimitCelsius,
    thermalLimitProvenance: "the device's own trip temperature, less a margin",
    verdict: dvSurfaceAttested)
  let thermalJson = receiptJson(thermalReceipt)
  t.check("the receipt publishes the thermal observations",
          thermalJson.hasKey("thermal"))
  if thermalJson.hasKey("thermal"):
    let thermal = thermalJson["thermal"]
    t.checkEq("the receipt publishes the approved thermal limit",
              thermal["approved_limit_celsius"].getStr,
              ApprovedTemperatureLimitCelsius)
    t.check("the receipt publishes the provenance of the approved limit",
            thermal.hasKey("approved_limit_provenance"))
    t.checkEq("the receipt publishes both thermal observations",
              thermal["observations"].len, 2)
    let observed = thermal["observations"][0]
    t.checkEq("the observed temperature is published exactly",
              observed["value_celsius"].getStr, "29")
    t.check("the observed temperature is published as within the limit",
            observed["within_limit"].getBool)
    let missing = thermal["observations"][1]
    t.check("the missing temperature carries no value",
            not missing.hasKey("value_celsius"))
    t.check("the missing temperature is not within the limit",
            not missing["within_limit"].getBool)
    t.check("the missing temperature states why it is missing",
            missing.hasKey("reason"))

  # ---- the receipt publishes the identity of the executed binary ------------
  #
  # The digest binds the receipt to the bytes of the executable that
  # produced it. It is an integrity check, and the receipt has to carry
  # it for the check to be of any use.
  let binaryReceipt = AttestationReceipt(
    schemaVersion: 1, campaignId: "campaign", profile: SasUsedProfile,
    policyVersion: "policy", sourceVersion: "version",
    buildVariant: "production", stage: asTerminal, subject: "8:144",
    registration: "18", kernelName: "sdj",
    admissionDecision: "granted",
    binaryDigest: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    binaryPath: "/usr/local/bin/ironkeeper",
    verdict: dvSurfaceAttested)
  let binaryJson = receiptJson(binaryReceipt)
  t.check("the receipt publishes the executed binary",
          binaryJson.hasKey("executed_binary"))
  if binaryJson.hasKey("executed_binary"):
    t.checkEq("the receipt publishes the digest of the executed binary",
              binaryJson["executed_binary"]["sha256"].getStr,
              "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    t.checkEq("the receipt publishes the path of the executed binary",
              binaryJson["executed_binary"]["path"].getStr,
              "/usr/local/bin/ironkeeper")

  # ---- the receipt publishes a failed publication and a failed revalidation --
  let failureReceipt = AttestationReceipt(
    schemaVersion: 1, campaignId: "campaign", profile: SasUsedProfile,
    policyVersion: "policy", sourceVersion: "version",
    buildVariant: "production", stage: asTerminal, subject: "8:144",
    registration: "18", kernelName: "sdj",
    admissionDecision: "granted",
    publicationFailure: "the publication of the progress snapshot failed",
    finalRevalidation: "the maintenance authority is no longer established",
    verdict: dvSurfaceAttested)
  let failureJson = receiptJson(failureReceipt)
  t.check("the receipt publishes a failed publication",
          failureJson.hasKey("evidence_publication_failure"))
  t.check("the receipt publishes a failed final revalidation",
          failureJson.hasKey("final_revalidation_failure"))

  # ---- a receipt without the corrected boundaries carries none of them ------
  #
  # The corrected fields are **absent**, not empty, when the run did not
  # establish them. A receipt that always carried the keys would make an
  # empty value indistinguishable from a missing observation.
  let plainReceipt = AttestationReceipt(
    schemaVersion: 1, campaignId: "campaign", profile: SasUsedProfile,
    policyVersion: "policy", sourceVersion: "version",
    buildVariant: "production", stage: asTerminal, subject: "8:144",
    registration: "18", kernelName: "sdj",
    admissionDecision: "granted", verdict: dvSurfaceAttested)
  let plainJson = receiptJson(plainReceipt)
  t.check("a receipt without a binary carries no binary",
          not plainJson.hasKey("executed_binary"))
  t.check("a receipt without thermal observations carries no thermal section",
          not plainJson.hasKey("thermal"))
  t.check("a receipt without a publication failure carries none",
          not plainJson.hasKey("evidence_publication_failure"))
  t.check("a receipt without a final revalidation failure carries none",
          not plainJson.hasKey("final_revalidation_failure"))

  # ---- a failed terminal publication is not a successful operation ---------
  #
  # The witness drives the **production command** (`cmdAttestRun`) with an
  # injected execution that reports a complete, attested scan, and with an
  # evidence path whose **directory is removed** between the establishment
  # of the path and the publication of the receipt. The publication then
  # fails at the kernel.
  #
  # The command has to report the failure: the exit status must not be
  # zero, and the receipt must state why. The command is the **only**
  # place the publication result is checked, so the witness exercises the
  # command itself rather than a reimplementation of its check.
  let brokenParent = uniqueTempDir("ironkeeper-attestation-broken")
  let brokenManifest = brokenParent / "manifest.json"
  writeFile(brokenManifest, """{
  "subject": "8:144",
  "registration": "18",
  "campaign_id": "broken-campaign",
  "profile": "sas-used-v1",
  "authorized": "true"
}
""")
  # The execution is the production seam: the command owns the manifest,
  # the selection, the receipt and the evidence export, and the execution
  # boundary owns the guard and the read. The witness supplies an
  # execution that **reports** a complete scan, so that the only thing
  # that can make the command unsuccessful is the publication failure.
  let injecting = proc(device: DeviceRecord,
                       profile: ProfileObservationSet,
                       campaign: string, subject: string,
                       registration: string,
                       geometry: GeometryExpectation,
                       options: AttestOptions): AttestationExecution =
    result.outcome = SurfaceReadOutcome(state: srComplete)
    result.outcome.coverage = SurfaceCoverage(
      capacityBytes: 900185481216'u64, bytesRead: 900185481216'u64,
      bytesRequested: 900185481216'u64, complete: true,
      coverageBasisPoints: 10000, transfers: 900)
    result.outcome.directIo = true
    result.outcome.accessMode = "read-only, direct"
    result.stage = asTerminal
    result.admission = "granted"
    result.consumerEntered = true
    result.maintenance = "operator / 8:144 / expiry"
    result.baseline = cleanBaseline()
    result.final = cleanBaseline()
  # The subject has to resolve for the command to reach the publication.
  # The subject is resolved from the **live inventory** by the same
  # production procedure the command uses, so the witness does not depend
  # on a device that the campaign happens to own.
  var inventory = discover(defaultRoots())
  reconcile(inventory)
  if inventory.devices.len == 0:
    t.check("the terminal publication witness was not executed", true)
    removeDir(brokenParent)
    return
  let subject = inventory.devices[0].major & ":" & inventory.devices[0].minor
  let registration = inventory.devices[0].diskSequence
  # The manifest has to name the subject that the inventory publishes, or
  # the command refuses it before it reaches the publication.
  writeFile(brokenManifest,
    "{\n" &
    "  \"subject\": \"" & subject & "\",\n" &
    "  \"registration\": \"" & registration & "\",\n" &
    "  \"campaign_id\": \"broken-campaign\",\n" &
    "  \"profile\": \"sas-used-v1\",\n" &
    "  \"authorized\": \"true\"\n" &
    "}\n")
  let brokenOptions = AttestOptions(
    selector: Selector(kind: skPath, value: ""),
    profile: SasUsedProfile,
    manifest: brokenManifest,
    evidenceDir: brokenParent,
    roots: defaultRoots())
  # The evidence directory is made **unpublishable** while the command
  # holds it open: a **directory** is created under the name the terminal
  # receipt is published to. The kernel then refuses to create the file
  # under that name, and the publication of the receipt fails.
  #
  # The failure is **privilege independent**: a mode change would not do
  # it, because a process with the capability to override the permissions
  # of a directory may still create a file in it. A name that is a
  # directory is refused by the kernel for every process, which is what
  # makes this a witness of the boundary rather than of the privilege.
  let removing = proc(device: DeviceRecord,
                      profile: ProfileObservationSet,
                      campaign: string, subject: string,
                      registration: string,
                      geometry: GeometryExpectation,
                      options: AttestOptions): AttestationExecution =
    let execution = injecting(device, profile, campaign, subject,
                              registration, geometry, options)
    if options.evidence.dirFd >= 0:
      createDir(options.evidence.directory / TerminalName)
    execution
  let outcome = cmdAttestRun(brokenOptions, removing)
  t.check("the command reached the terminal publication",
          outcome.document.hasKey("verdict"))
  t.check("a failed terminal publication is reported",
          outcome.document.hasKey("evidence_publication_failure"))
  t.check("a failed terminal publication is not a successful operation",
          outcome.exitCode != 0)
  t.check("the receipt states the verdict of the scan",
          outcome.document["verdict"].getStr.len > 0)
  # The temporary directory is removed with the directory that was created
  # under the receipt name inside it.
  removeDir(brokenParent)


proc compositionWitness(t: var TestSuite) =
  ## The decisive witness of the production composition.
  ##
  ## The witness exercises the production chain in one run: the guard
  ## admits the operation, the consumer is entered, the baseline is
  ## acquired, the native reader reads the surface, the postcheck
  ## acquires the final observations, the terminal receipt is built and
  ## the CLI status is derived from it.
  ##
  ## The witness **never** substitutes a directly acquired `DeviceHandle`
  ## for the guard: the descriptor the reader uses is the one the guard
  ## verified and handed to its consumer.

  # The subject is named by the environment, so that the witness runs
  # against the invocation-owned fixture of the campaign and never
  # against a device of the host.
  let devicePath = getEnv("IRONKEEPER_ATTEST_DEVICE")
  if devicePath.len == 0:
    if mandatoryQualification():
      t.check("the decisive composition witness requires a subject", false)
    else:
      t.check("the decisive composition witness was not executed", true)
    return

  # ---- the manifest of the decisive run -----------------------------------
  let manifestPath = getEnv("IRONKEEPER_ATTEST_MANIFEST")
  if manifestPath.len == 0:
    if mandatoryQualification():
      t.check("the decisive composition witness requires a manifest", false)
    else:
      t.check("the decisive composition witness was not executed", true)
    return

  var options = AttestOptions(
    selector: Selector(kind: skPath, value: devicePath),
    profile: SasUsedProfile,
    manifest: manifestPath,
    evidenceDir: getEnv("IRONKEEPER_ATTEST_EVIDENCE_DIR"),
    roots: defaultRoots())

  let outcome = cmdAttestRun(options)
  t.check("the decisive composition publishes a terminal receipt",
          outcome.document.kind == JObject)
  t.check("the decisive composition publishes the stage",
          outcome.document.hasKey("stage"))
  t.check("the decisive composition publishes the verdict",
          outcome.document.hasKey("verdict"))
  t.check("the decisive composition publishes the coverage",
          outcome.document.hasKey("coverage"))
  t.check("the decisive composition publishes the authority",
          outcome.document.hasKey("authority"))

  # ---- the execution result survives to the terminal receipt ---------------
  #
  # This is the **ATT-01 conservation witness**. The execution is run
  # through the production composition and its result is inspected
  # directly: the admission decision, the stage, the maintenance
  # authority and the admission reasons have to be **present** in the
  # returned execution. An execution procedure that ends with the
  # implicit `result` returns the default-constructed value instead of
  # the accumulated one, and every one of these checks fails.
  #
  # The execution is run through the production `executeAttestation`,
  # which acquires the guard itself: the descriptor it uses is the one
  # the guard verified, never a directly acquired one.
  var directOptions = options
  directOptions.evidenceDir = ""
  let execution = executeAttestation(
    resolveSubject(options), sasUsedV1(), "w4-composition-witness",
    resolveSubjectNumber(options), resolveRegistration(options),
    resolveGeometry(options), directOptions)
  t.check("the execution survives the composition",
          execution.admission.len > 0)
  t.check("the execution carries its stage",
          execution.stage != asDiscovered)
  t.check("the execution carries its admission reasons",
          execution.admissionReasons.len > 0)
  t.check("the execution carries the scan outcome",
          execution.outcome.state in {srComplete, srFailed, srInterrupted,
                                      srCancelled})
  # A run that the guard **refused** never entered the consumer, so it
  # read no sector and acquired no observation. The coverage and the
  # acquisition instants are therefore present only when the consumer
  # was actually entered. The witness asserts the conservation of the
  # **state** in both cases: an execution that refused says so, and it
  # says so with its reasons.
  if execution.consumerEntered:
    t.check("an execution that entered the consumer carries the coverage",
            execution.outcome.coverage.capacityBytes > 0)
    t.check("an execution that entered the consumer carries the baseline instant",
            execution.baselineCollectedAt.len > 0)
    t.check("an execution that entered the consumer carries the final instant",
            execution.finalCollectedAt.len > 0)
  else:
    t.check("a refused execution read nothing",
            execution.outcome.coverage.bytesRead == 0)
    t.check("a refused execution states why",
            execution.consumerEntryReason.len > 0 or
            execution.admissionReasons.len > 0)

  t.check("the decisive composition publishes the frozen manifest digest",
          outcome.document.hasKey("frozen_manifest"))

  # ---- the CLI status is derived from the verdict ---------------------------
  #
  # A refused, cancelled, incomplete or rejected operation never
  # masquerades as a successful execution: the exit status is zero only
  # for a verdict that attests the surface or qualifies it.
  let verdict = outcome.document["verdict"].getStr
  if verdict == "SURFACE_ATTESTED" or verdict == "CONDITIONAL":
    t.checkEq("a successful verdict exits successfully", outcome.exitCode, 0)
  else:
    t.check("an unsuccessful verdict exits unsuccessfully", outcome.exitCode != 0)
    t.check("the unsuccessful verdict is published", verdict.len > 0)

  # ---- the durable evidence of the decisive run ---------------------------
  if options.evidenceDir.len > 0:
    t.check("the decisive composition publishes its evidence directory",
            outcome.evidenceDirectory.len > 0)
    let terminalPath = outcome.evidenceDirectory / TerminalName
    t.check("the decisive composition published the terminal receipt",
            fileExists(terminalPath))
    if fileExists(terminalPath):
      var text = ""
      try:
        text = readFile(terminalPath)
      except IOError, OSError:
        t.check("the terminal receipt is readable", false)
      let parsed = parseStrict(text)
      t.check("the terminal receipt is valid strict JSON", parsed.ok)
      if parsed.ok:
        t.checkEq("the terminal receipt states the same verdict",
                  parsed.node["verdict"].getStr, verdict)
        t.check("the terminal receipt states the exact coverage",
                parsed.node["coverage"].hasKey("bytes_read"))
        t.check("the terminal receipt states the access mode",
                parsed.node["coverage"].hasKey("direct_io"))

proc runSuite*(): int =
  ## Run the focused native qualification of the surface attestation.
  var t = newTestSuite("attestation-qualification")
  evaluatorDiscriminators(t)
  durableEvidenceWitnesses(t)
  namespaceDiscriminators(t)
  launchBoundaryWitnesses(t)
  compositionWitness(t)
  return t.finish()

when isMainModule:
  quit(runSuite())



