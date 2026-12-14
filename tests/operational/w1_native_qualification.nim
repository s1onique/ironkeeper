## The native residual-detector qualification of this ACT, as a runnable witness.
##
## Every fact is read from the **runtime library** and the **production
## boundary**, never from an unrelated CLI version string and never from a
## hand-written list:
##
##   * the qualified probing configuration of the linked library (version, date,
##     effective superblock and partition flags);
##   * for each required detector - `zfs_member`, `LVM2_member`,
##     `linux_raid_member` - whether the library enumerates it at all, and the
##     aliases the library publishes for it;
##   * what the descriptor-bound probe recognises on each producer-created
##     medium, and which ownership category the production mapping assigns;
##   * a **blank** medium as the negative control;
##   * the difference between a **capability** answer and a **qualification**
##     answer: with an empty authority the same blank medium must be an
##     unresolved obligation whose reason says the detector *is* enumerated but
##     not qualified, and never that the library lacks it;
##   * the qualification itself, written into an **invocation-owned** state root
##     through the incumbent machinery (`nativequal.qualifyDetector` ->
##     `metadataprobe.recordNativeDetectorWitness`), after which the same blank
##     medium re-read under the resulting record is a qualified negative.
##
## It opens media read-only, never writes a medium, and never installs a record
## into the production state root: the state root is a required argument the
## harness owns. Producer tools are not invoked here; the media are handed in.

import std/[os, strutils, posix]

import ironkeeper/storage/safety/blkidapi as blkid
import ironkeeper/storage/safety/admissionlock as admissionlock
from ironkeeper/storage/safety/admissionlock import StateRootEnv
import ironkeeper/storage/ownership/metadataprobe as metadataprobe
import ironkeeper/storage/ownership/qualificationrecord as qualificationrecord
import ironkeeper/storage/ownership/providers as providers
import ironkeeper/storage/ownership/types as owntypes
import ironkeeper/qualification/nativequal as nativequal

var failures = 0

proc check(ok: bool, what: string) =
  if ok:
    echo "ok   ", what
  else:
    echo "FAIL ", what
    inc failures

proc probePath(path: string): blkid.BlkidProbeOutcome =
  ## Probe one medium through the production descriptor-bound boundary.
  let fd = posix.open(path.cstring, O_RDONLY)
  if fd < 0:
    return blkid.BlkidProbeOutcome(outcome: blkid.bkBoundaryError,
                                   reason: "the medium could not be opened")
  result = blkid.probeDescriptor(fd)
  discard posix.close(fd)

proc describe(probe: blkid.BlkidProbeOutcome): string =
  result = "outcome=" & $probe.outcome & " matches=" & $probe.matches &
           " configured=" & (if probe.configured: "yes" else: "no") &
           " performed=" & (if probe.performed: "yes" else: "no")
  for record in probe.records:
    result.add " candidate{"
    for value in record.values:
      result.add value.name & "=" & value.text & ";"
    result.add "}"

proc typesOf(probe: blkid.BlkidProbeOutcome): seq[string] =
  result = @[]
  for record in probe.records:
    for value in record.values:
      if value.name == "TYPE" and value.text.len > 0 and value.text notin result:
        result.add value.text

proc categoryOf(probe: blkid.BlkidProbeOutcome): string =
  ## The ownership category the **production** mapping assigns to the first
  ## candidate the library published, or the empty text when there is none.
  if probe.records.len == 0:
    return ""
  $metadataprobe.classifyCandidate(probe.records[0]).category

proc obligationOutcome(contribution: ProbeContribution,
                       id: providers.ProviderId):
                         tuple[outcome: providers.ProviderOutcome,
                               reason: string] =
  for entry in contribution.providers:
    if entry.provider == id:
      return (outcome: entry.outcome, reason: entry.reason)
  (outcome: providers.poNotReported,
   reason: "the provider did not report a result")

proc residualOutcomes(probe: blkid.BlkidProbeOutcome,
                      configuration: blkid.BlkidConfiguration,
                      label: string) =
  ## Answer the three residual obligations from one acquisition and render the
  ## result, so capability and qualification are visibly different answers.
  var contribution = ProbeContribution()
  metadataprobe.addProbeEvidence(contribution, "lab-fixture", probe,
                                 configuration, "2026-12-14T00:00:00Z", "0")
  for id in [providers.pvZfsResidualLabel, providers.pvLvmResidual,
             providers.pvMdResidual]:
    let answered = obligationOutcome(contribution, id)
    echo "  ", providers.providerName(id), " outcome=", $answered.outcome,
         " reason=", answered.reason

proc firstArg(prefix: string): string =
  for index in 1 .. paramCount():
    let item = paramStr(index)
    if item.startsWith(prefix):
      return item[prefix.len .. ^1]
  ""

type WitnessSpec = object
  detector: string
  expected: string
  path: string

proc witnesses(): seq[WitnessSpec] =
  ## `--witness=detector:expected:path`, repeatable.
  result = @[]
  for index in 1 .. paramCount():
    let item = paramStr(index)
    if not item.startsWith("--witness="):
      continue
    let body = item["--witness=".len .. ^1]
    let parts = body.split(':')
    if parts.len != 3:
      echo "FAIL a witness must be detector:expected:path, got: ", body
      inc failures
      continue
    result.add WitnessSpec(detector: parts[0], expected: parts[1],
                           path: parts[2])

proc main(): int =
  let stateRoot = firstArg("--state-root=")
  let blank = firstArg("--blank=")
  if stateRoot.len == 0 or blank.len == 0:
    echo "usage: w1_native_qualification --state-root=DIR --blank=IMAGE " &
         "[--witness=detector:expected:path]..."
    return 2

  echo "== qualified probing configuration of the linked library =="
  var configuration = blkid.BlkidConfiguration()
  blkid.qualifiedConfiguration(configuration)
  echo "backend_linked=", blkid.backendLinked()
  echo "configuration_available=", configuration.available
  echo "library_version=", configuration.libraryVersion
  echo "library_date=", configuration.libraryDate
  echo "superblock_flags=", configuration.superblockFlags
  echo "partition_flags=", configuration.partitionFlags
  check(configuration.available, "the residual-signature backend is linked")
  check(configuration.libraryVersion.len > 0,
        "the runtime library publishes its version")

  echo "== A01/A02: detector capability of the linked library =="
  for detector in ["zfs_member", "LVM2_member", "linux_raid_member"]:
    let availability = blkid.detectorAvailability(detector)
    echo "detector=", detector, " linked=", availability.linked,
         " supported=", availability.supported,
         " aliases=", blkid.detectorAliases(detector).join(",")
    check(availability.linked and availability.supported,
          "the linked library enumerates a detector for " & detector)

  let required = witnesses()
  let blankProbe = probePath(blank)
  echo "blank: ", describe(blankProbe)
  check(blankProbe.outcome == blkid.bkNegative,
        "the controlled blank is a completed negative")

  echo "== A01: an empty authority must name the qualification, " &
       "never the library capability =="
  # The authority of a **fresh process** is the record of the trusted state
  # root. An empty root is therefore an empty authority, and that is the path
  # taken here: no record is installed from memory, because that interface does
  # not exist any more.
  let emptyRoot = stateRoot / "empty-authority"
  createDir(emptyRoot)
  putEnv(StateRootEnv, emptyRoot)
  metadataprobe.resetQualificationAuthorityForTest()
  check(metadataprobe.qualificationAuthority().qualifications.len == 0,
        "a fresh process with no record has qualified nothing")
  var contributionEmpty = ProbeContribution()
  metadataprobe.addProbeEvidence(contributionEmpty, "lab-fixture", blankProbe,
                                 configuration, "2026-12-14T00:00:00Z", "0")
  for id in [providers.pvZfsResidualLabel, providers.pvLvmResidual,
             providers.pvMdResidual]:
    let answered = obligationOutcome(contributionEmpty, id)
    echo "unqualified ", providers.providerName(id), " outcome=",
         $answered.outcome, " reason=", answered.reason
    check(answered.outcome == providers.poUnsupported,
          "an unqualified detector leaves " & providers.providerName(id) &
          " open")
    check(not answered.reason.contains("contains no detector") and
          not answered.reason.contains("enumerates no detector"),
          "the unqualified reason does not claim the library lacks " &
          providers.providerName(id))
    check(answered.reason.contains("does not qualify it") or
          answered.reason.contains("stays unqualified"),
          "the unqualified reason names the qualification, not the capability")

  echo "== A03: producer-created positive witnesses =="
  var specs: seq[nativequal.QualificationWitness] = @[]
  for spec in required:
    let probe = probePath(spec.path)
    echo "witness=", spec.detector, " path=", spec.path, " ", describe(probe)
    echo "  recognised=", typesOf(probe).join(",")
    echo "  category=", categoryOf(probe)
    check(spec.expected in typesOf(probe),
          "the library recognised " & spec.expected & " on " & spec.path)
    specs.add nativequal.QualificationWitness(path: spec.path,
                                              expected: spec.expected,
                                              detector: spec.detector)

  echo "== A03/A05: qualification through the incumbent machinery =="
  let outcomes = nativequal.qualifyAll(specs, stateRoot)
  for outcome in outcomes:
    echo "qualified detector=", outcome.detector, " ok=", outcome.ok,
         " digest=", outcome.digest, " reason=", outcome.reason
    check(outcome.ok, "the detector " & outcome.detector & " was qualified")

  let recordPath = qualificationrecord.qualificationRecordPath(stateRoot)
  echo "== record at ", recordPath, " =="
  if fileExists(recordPath):
    for line in readFile(recordPath).splitLines():
      echo "  ", line
  else:
    echo "  absent"
  let loaded = qualificationrecord.loadQualificationRecord(stateRoot)
  check(loaded.ok, "the persisted qualification record parses")
  if loaded.ok:
    for spec in required:
      check(metadataprobe.qualifiedByNativeWitness(spec.detector,
                                                   configuration),
            "the record qualifies " & spec.detector &
            " for this exact library configuration")

  echo "== A04: the same blank medium under the qualified record =="
  if loaded.ok:
    # The record the qualification wrote is the authority of a **fresh process**
    # pointed at the same trusted state root. It is loaded from the root, never
    # installed from a value this harness holds.
    putEnv(StateRootEnv, stateRoot)
    metadataprobe.resetQualificationAuthorityForTest()
    check(metadataprobe.qualificationAuthorityReason().len == 0,
          "the deployment record loads from the trusted state root without a " &
          "refusal")
    check(metadataprobe.qualificationAuthority().qualifications.len ==
          loaded.record.qualifications.len,
          "the loaded authority is the persisted record and not a value " &
          "installed in memory")
  let qualifiedBlank = probePath(blank)
  echo "blank: ", describe(qualifiedBlank)
  var contributionQualified = ProbeContribution()
  metadataprobe.addProbeEvidence(contributionQualified, "lab-fixture",
                                 qualifiedBlank, configuration,
                                 "2026-12-14T00:00:00Z", "0")
  for id in [providers.pvZfsResidualLabel, providers.pvLvmResidual,
             providers.pvMdResidual]:
    let answered = obligationOutcome(contributionQualified, id)
    echo "qualified ", providers.providerName(id), " outcome=",
         $answered.outcome, " reason=", answered.reason
    check(answered.outcome == providers.poComplete,
          "a qualified negative answers " & providers.providerName(id))

  echo "== summary =="
  echo "failures=", failures
  if failures == 0: 0 else: 1

when isMainModule:
  quit(main())
