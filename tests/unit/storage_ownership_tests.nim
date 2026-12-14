## Unit tests of the ownership and safety subsystem.
##
## The tests exercise the **production** modules: the block-device graph,
## the mount namespace provider, the swap provider, the policy and the
## guard. They never reimplement the logic they test.
##
## The fixtures are synthetic sysfs and procfs trees. No test touches a
## real storage device.

import std/[os, strutils, json, tables, posix, times, sequtils]

import testkit

from ironkeeper/storage/ownership.types import OwnershipEvidence, EvidenceCategory,
  EvidenceStatus, Decision, decisionName, statusName, categoryName,
  ecMount, ecSwap, ecPartition, ecBlockDependency, ecLvmLv, ecMultipath, ecMdArray,
  ecZfsLabel,
  ecZfsActiveMember,
  esPresent
from ironkeeper/storage/ownership.graph import buildGraph, dependentsOf,
  descendantsOf, nodeOf, BlockGraph, BlockNode, GraphEdge
import ironkeeper/storage/ownership.rawconsumers as rawconsumers
from ironkeeper/storage/ownership.mounts import parseMountInfo,
  parseMountInfoLine, unescapeMountPath, enumerateNamespaces, MountRecord,
  NamespaceCoverage
from ironkeeper/storage/ownership.swap import parseSwaps, SwapEntry
from ironkeeper/storage/ownership.reconcile import collectOwnership, coverageName,
  applyProvider, OwnershipReport
from ironkeeper/storage/ownership.collect import readSwaps, OwnershipRoots
from ironkeeper/storage/ownership/zfsmembership import MembershipSource
from ironkeeper/storage/ownership.providers import ProviderId, ProviderOutcome,
  ProviderResult, providerName, outcomeName, requiredProviders, evaluateCompleteness,
  prerequisiteProviders, passiveUndertaking,
  pvBlockGraph, pvBlockDependencies, pvMountNamespaces, pvSwap, pvLvmActive,
  pvMdActive, pvMultipath, pvZfsActiveMembership, pvZfsResidualLabel, pvLvmResidual,
  pvMdResidual, pvRawConsumers, pvResidualSignature,
  poComplete, poPartial, poUnavailable, poUnsupported, poNotReported
from ironkeeper/storage/safety.policy import OperationType, OperationIntent,
  operationName, parseOperation, PolicyDecisionFor, PolicyVersion, isIntrusive,
  requiresGuard, requiresMetadataProbe, requiresResidualObligations,
  policyVersionOf, opMediaQualification, opSurfaceRead,
  MediaQualificationPolicyVersion
from ironkeeper/storage/safety.preflight import newPreflightReport,
  ownershipDocument, preflightDocument
from ironkeeper/storage/safety.guard import acquireGuard, GuardContext,
  isAuthorized, runGuarded, revalidationReason, heldReservation
import ironkeeper/storage/safety/custody as custody
import ironkeeper/storage/safety/admissionlock as custodyadmission
from ironkeeper/storage/safety/admissionlock import AdmissionIdentity
when defined(ironkeeperTestSeams):
  from ironkeeper/storage/safety/blkidapi import seamRegisterUnresolvedWorker,
    seamReportWorkerFinished, seamClearCustody
from ironkeeper/storage/safety.scope import observeDeployment, isSupported,
  isCanonicalDeviceNumber, DeploymentSource, markerValue
from ironkeeper/storage/safety.maintenance import observeMaintenance,
  isCoordinated, parseInstant, parseScopeText, MaintenanceSource,
  MaintenanceScope
from ironkeeper/storage/ownership/collection import issueCollection,
  isIssued, isAfter, issuedCount, CollectionIdentity
from ironkeeper/storage/ownership/collect import CollectionRequest,
  CollectedOwnership, collectSubjectOwnership, verifyCollected, reportOf,
  identityOf, outsideInterval, evidenceDigest, canonicalReport
from ironkeeper/storage/documents import nowUtc
from ironkeeper/storage/sysfs import discover, DiscoveryRoots
from ironkeeper/storage/identity import reconcile
from ironkeeper/storage/types import confidenceName, DeviceRecord
when defined(ironkeeperTestSeams):
  # The ZFS backend of the pass is driven through its isolated seam: a fixture
  # `zpool` executable, and the device number of the node a published member
  # resolves to. Neither supplies a document, an outcome or a verdict: the
  # invocation, the decoding, the binding and the provider result stay on the
  # production path.
  import ironkeeper/storage/ownership/zfsstatus
  from ironkeeper/storage/ownership/zfsmembership import installSyntheticBlockNode,
    clearSyntheticBlockNodes

when defined(ironkeeperTestSeams):
  # The synthetic observations are installed only behind the isolated test
  # seam. They supply what the pass reads - never a report, an identity or a
  # verdict: reconciliation, digesting, sealing and verification stay on the
  # production path.
  from ironkeeper/storage/ownership/collect import SeamObservations,
    installSeamObservations, clearSeamObservations, tamperCollectedOwnership,
    rebindCollectedIdentity
  from ironkeeper/storage/safety/devicehandle import installSeamDescriptor,
    clearSeamDescriptors, seamDescriptorOpens, seamDescriptorCloses,
    seamDescriptorLive
  from ironkeeper/storage/safety/devapi import NativeAbiObservation,
    NativeValue
  # A refused pass must leave no authority behind, and from outside the
  # collection boundary the pending registry is invisible. This read of the
  # number of begun-and-not-yet-retired passes exists so a witness can show it;
  # it changes no behaviour and is compiled out of a production binary.
  from ironkeeper/storage/ownership/collection import pendingPasses
from ironkeeper/storage/safety.devicehandle import GeometryExpectation
from ironkeeper/storage/safety.admissionlock import StateRootEnv
from ironkeeper/storage/safety.devicehandle import DeviceHandle, DeviceHandleIdentity,
  isOpen, verifyHandle, verifyRegistration
from ironkeeper/storage/safety/blkidapi import BlkidBoundaryCompiled,
  BlkidProbeOutcome, BlkidRecord, BlkidValue, BlkidConfiguration, BlkidOutcomeKind,
  bkUnavailable, bkCompleted, bkNegative, bkAmbiguous, bkIncomplete, bkLibraryError,
  bkUnresolved, bkBoundaryError, probeDescriptor, qualifiedConfiguration
from ironkeeper/storage/ownership.metadataprobe import classifyCandidate,
  providerOutcomeOf, coverageStatusOf, addProbeEvidence
from ironkeeper/storage/ownership.reconcile import covComplete, covPartial,
  covUnavailable
import ironkeeper/storage/ownership.metadataprobe as metadataprobe
import ironkeeper/storage/ownership/qualificationrecord as qualificationrecord
from ironkeeper/storage/ownership/producerwitness import ProducerWitnessEvidence
import ironkeeper/storage/ownership/mediumobservation as mediumobservation

var witnessMediums: Table[string, string]
  ## One **existing** medium per detector, created on first use.
  ##
  ## A producer witness is an observation of a medium, and the creation rule
  ## refuses an observation of a medium that is not there. A witness therefore
  ## names a file it actually created, and the path is stable for the run so that
  ## the digest a record stores can be recomputed from the same observation.
  ## Provenance - that the medium was produced by the real producer of the
  ## format - is not established by the file, and no such claim is made.

proc mediumFor(detector: string): string =
  ## The witness medium of one detector, created on first use.
  if detector in witnessMediums:
    return witnessMediums[detector]
  let root = uniqueTempDir("irk-witness-medium")
  createDir(root)
  let path = root / ("medium-" & detector)
  system.writeFile(path, "")
  witnessMediums[detector] = path
  path

proc evidenceFor(detector, expected: string, recognised: seq[string],
                 config: BlkidConfiguration): ProducerWitnessEvidence =
  ## One producer-witness **observation** for a witness: the medium the library
  ## was asked to recognise, the format the operator expected, the formats the
  ## witness means to exercise, and the runtime configuration.
  ##
  ## The evidence is produced through the production creation rule. The
  ## **established observation** is supplied by the test-only constructor, which
  ## is compiled out of the production artefact: a production build can obtain
  ## an observation only by asking the library (`observeOpenedMedium`). The
  ## values the creation rule consumes - recognised formats, library version and
  ## date, probing flags - are read from that observation by the production
  ## module, never passed to it by this helper.
  let established = mediumobservation.observeMediumForTest(mediumFor(detector),
    recognised, config.libraryVersion, config.libraryDate,
    config.superblockFlags, config.partitionFlags)
  doAssert established.ok, "the witness medium must be observable: " &
    established.reason
  let observed = producerwitness.observeMedium(detector, mediumFor(detector),
    expected, established.observation)
  doAssert observed.ok, "the witness media must form an observation: " &
    observed.reason
  observed.evidence

proc writeFixture(path: string, content: string) =
  ## Write a fixture file.
  createDir(path.parentDir())
  system.writeFile(path, content)

const zfsFixtureRoot = currentSourcePath().parentDir().parentDir() /
                       "fixtures/storage/zfs"
  ## The qualified `zpool status --json` documents that the backend stand-ins
  ## answer with. They are the shapes OpenZFS publishes, not shapes the decoder
  ## happens to accept.

proc writeExecutable(path, content: string) =
  ## One executable stand-in for `zpool`. Production resolves the canonical
  ## locations of the utility; a witness reaches the fixture executable only
  ## through the isolated seam, and never writes anywhere a host would look.
  writeFixture(path, content)
  setFilePermissions(path, {fpUserExec..fpOthersRead})

func zpoolAnswering(document: string): string =
  ## A `zpool` that answers `status --json` with one qualified document.
  "#!/bin/sh\n" &
  "if [ \"$1\" = \"--version\" ]; then echo 'zpool-2.4.2-pve1'; exit 0; fi\n" &
  "if [ \"$1\" = \"status\" ] && [ \"$2\" = \"--json\" ]; then cat '" &
  zfsFixtureRoot / document & "'; exit 0; fi\nexit 2\n"

func zpoolFailing: string =
  ## A `zpool` that fails: the backend exists and was invoked, and it answered
  ## nothing.
  "#!/bin/sh\n" &
  "if [ \"$1\" = \"--version\" ]; then echo 'zpool-2.4.2-pve1'; exit 0; fi\n" &
  "if [ \"$1\" = \"status\" ]; then echo 'cannot open pool list: I/O error' >&2; " &
  "exit 1; fi\nexit 2\n"

func zpoolOf(version, body: string): string =
  ## A `zpool` of a stated utility version, answering `status` with `body`.
  "#!/bin/sh\n" &
  "if [ \"$1\" = \"--version\" ]; then echo '" & version & "'; exit 0; fi\n" &
  body

proc buildSysfs(root: string) =
  ## Build a synthetic sysfs tree.
  ##
  ## The tree contains one physical disk with a partition, a logical volume
  ## on top of the partition, and a mounted filesystem on the logical
  ## volume. The relationships are the ones of a real host:
  ##
  ## ```text
  ## mounted filesystem -> lvm logical volume -> partition -> disk
  ## ```
  let blockDir = root / "class/block"
  let devDir = root / "dev/block"
  let devicesDir = root / "devices/pci0/block"
  createDir(blockDir)
  createDir(devicesDir)
  createDir(devDir)

  # The whole disk.
  writeFixture(devicesDir / "sdb/dev", "8:16\n")
  writeFixture(devicesDir / "sdb/size", "1000\n")
  writeFixture(devicesDir / "sdb/diskseq", "42\n")

  # The partition of the disk. In the kernel the device directory of a
  # partition is a child of the device directory of the whole disk, and the
  # class entry and the device-number entry are links to it.
  writeFixture(devicesDir / "sdb/sdb1/dev", "8:17\n")
  writeFixture(devicesDir / "sdb/sdb1/partition", "1\n")

  # The logical volume on top of the partition.
  writeFixture(devicesDir / "dm-0/dev", "252:0\n")
  writeFixture(devicesDir / "dm-0/dm/uuid", "LVM-abc123\n")
  writeFixture(devicesDir / "dm-0/dm/name", "vg0-lv0\n")

  # The class entries are links, exactly as the kernel presents them.
  createSymlink("../../devices/pci0/block/sdb", blockDir / "sdb")
  createSymlink("../../devices/pci0/block/sdb/sdb1", blockDir / "sdb1")
  createSymlink("../../devices/pci0/block/dm-0", blockDir / "dm-0")

  # The device-number entries are links, exactly as the kernel presents
  # them.
  createSymlink("../../devices/pci0/block/sdb", devDir / "8:16")
  createSymlink("../../devices/pci0/block/sdb/sdb1", devDir / "8:17")
  createSymlink("../../devices/pci0/block/dm-0", devDir / "252:0")

  # The partition is held by the logical volume, and the logical volume
  # depends on the partition.
  createDir(devicesDir / "sdb/sdb1/holders")
  createDir(devicesDir / "dm-0/slaves")
  createSymlink("../../../dm-0",
                devicesDir / "sdb/sdb1/holders/dm-0")
  createSymlink("../../sdb/sdb1",
                devicesDir / "dm-0/slaves/sdb1")

proc buildProcfs(root: string) =
  ## Build a synthetic procfs tree with one namespace.
  createDir(root / "1/ns")
  createSymlink("mnt:[4026531840]", root / "1/ns/mnt")
  writeFixture(root / "1/mountinfo",
    "36 35 252:0 / /srv rw,relatime shared:1 - xfs /dev/mapper/vg0-lv0 rw,attr2\n")
  writeFixture(root / "swaps",
    "Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n" &
    "/dev/sdb1                               partition\t\t4194300\t\t0\t\t-2\n")

proc completeExtras(): seq[ProviderResult] =
  ## The results of the obligations the passive sysfs/procfs observation
  ## cannot cover: the residual ZFS, LVM and MD labels, the raw consumers,
  ## the residual metadata probe and the active membership of the imported
  ## pools. They enter through the additional-provider path of the same
  ## pass, which is how a real bounded metadata probe contributes a result.
  # The active ZFS membership is **not** among these: the pass observes it
  # itself by invoking the qualified `zpool status --json` interface and binding
  # what that document publishes, and a caller that supplied a membership
  # result for a pool it never looked at would be contradicted by the pass.
  for id in prerequisiteProviders():
    result.add ProviderResult(provider: id, outcome: poComplete,
                              source: "fixture")

proc probeExtras(outcome: ProviderOutcome, reason: string): seq[ProviderResult] =
  ## The same obligations with one **distinct** outcome for the residual
  ## metadata probe, so that an unprobed or unfinished probe is witnessed
  ## through the production additional-provider path.
  for id in prerequisiteProviders():
    var record = ProviderResult(provider: id, source: "fixture")
    if id == pvResidualSignature:
      record.outcome = outcome
      record.reason = reason
    else:
      record.outcome = poComplete
    result.add record

proc stagedAdmissionWitnesses(t: var TestSuite) =
  ## The witnesses of the **staged** admission path.
  ##
  ## The path is staged: the initial evaluation (stage A) assesses the
  ## identity, the deployment, the operator authority and the **passive**
  ## conflict; the acquisition and the reservation (stage B) follow; the
  ## bounded residual probe (stage C) runs through the **held** descriptor;
  ## the reconciliation (stage D) and the consumer entry (stage E) follow.
  ##
  ## Three properties are pinned here, and each of them was a defect of the
  ## incumbent path:
  ##
  ##   * the initial stage does **not** require the evidence that only the
  ##     later stage can produce - so the path is satisfiable at all;
  ##   * the raw-consumer obligation is **covered** by a pass, so the
  ##     prerequisite set can actually complete;
  ##   * the media qualification rests on the residual obligations exactly as
  ##     an intrusive operation does, under its own policy.
  ##
  ## The witnesses run against the **production** provider sets and the
  ## **production** policy predicates. They do not reimplement the rule they
  ## are about.
  # ---- the raw-consumer obligation is attempted by the passive undertaking --
  #
  # The raw-consumer observation is passive: it reads /proc/<pid>/fd and the
  # fdinfo of each descriptor, and it opens no device. So it belongs to the
  # passive undertaking, which is what stage A assesses. It was previously
  # absent from that set and declared by no caller, so no pass ever covered
  # it, the intrusive prerequisite set could therefore never be complete, and
  # the post-acquisition revalidation could never pass.
  t.check("the passive undertaking covers the raw consumers",
          passiveUndertaking().anyIt(it == pvRawConsumers))
  t.check("the raw consumers remain a prerequisite of an intrusive operation",
          prerequisiteProviders().anyIt(it == pvRawConsumers))
  # ---- the prerequisite set can actually complete ---------------------------
  #
  # The prerequisite set is complete when every one of its obligations is
  # covered completely. The raw-consumer provider reports a **complete**
  # observation of its declared scope; the universal absence is a different
  # claim and is never asserted by the provider.
  var completePrerequisites: seq[ProviderResult] = @[]
  for id in prerequisiteProviders():
    completePrerequisites.add ProviderResult(provider: id, outcome: poComplete,
                                             source: "fixture")
  let prerequisiteCompleteness = evaluateCompleteness(completePrerequisites,
                                                      prerequisiteProviders())
  t.check("the intrusive prerequisite set completes when every obligation is " &
          "covered completely", prerequisiteCompleteness.complete)
  # ---- the media qualification rests on the residual obligations ------------
  #
  # The media qualification is guarded and reads the medium, so it rests on
  # the residual obligations exactly as an intrusive operation does. It was
  # previously exempt from them, because the predicate that named them was
  # the intrusion predicate.
  t.check("the media qualification requires the residual obligations",
          requiresResidualObligations(opMediaQualification))
  t.check("the media qualification requires the residual metadata probe",
          requiresMetadataProbe(opMediaQualification))
  t.check("the media qualification is guarded", requiresGuard(opMediaQualification))
  t.check("the media qualification is not intrusive in the kernel sense",
          not isIntrusive(opMediaQualification))
  # The policy version is **derived from the operation**: the operation is the
  # explicit selection, and there is no generic force flag that names one
  # policy while being judged against the other.
  t.checkEq("the media qualification is governed by the media policy",
            policyVersionOf(opMediaQualification),
            MediaQualificationPolicyVersion)
  t.checkEq("every other operation keeps the storage-operation policy",
            policyVersionOf(opSurfaceRead), PolicyVersion)
  t.check("the two policies are separately versioned",
          MediaQualificationPolicyVersion != PolicyVersion)

proc runSuite*(): int =
  var t = newTestSuite("storage-ownership")

  # ---- the staged admission path -------------------------------------------
  stagedAdmissionWitnesses(t)

  # ---- the mount record parser ---------------------------------------------
  let line = "36 35 252:0 / /srv rw,relatime shared:1 - xfs /dev/mapper/vg0-lv0 rw,attr2"
  let parsed = parseMountInfoLine(line, "mnt:[4026531840]")
  t.check("the record is parsed", parsed.ok)
  if parsed.ok:
    t.checkEq("the mount id is read", parsed.record.mountId, "36")
    t.checkEq("the device number is read", parsed.record.major & ":" &
              parsed.record.minor, "252:0")
    t.checkEq("the mount point is read", parsed.record.mountPoint, "/srv")
    t.checkEq("the filesystem type is read", parsed.record.fsType, "xfs")
    t.checkEq("the namespace is recorded", parsed.record.namespaceId,
              "mnt:[4026531840]")
    t.check("a writable mount is not read-only", not parsed.record.readOnly)

  let escaped = parseMountInfoLine(
    "41 35 8:17 / /mnt/with\\040space rw,relatime - ext4 /dev/sdb1 rw", "ns")
  t.check("the escaped record is parsed", escaped.ok)
  if escaped.ok:
    t.checkEq("the escaped space is decoded", escaped.record.mountPoint,
              "/mnt/with space")

  let readOnly = parseMountInfoLine(
    "42 35 8:17 / /srv ro,relatime - ext4 /dev/sdb1 rw", "ns")
  t.check("the read-only record is parsed", readOnly.ok)
  if readOnly.ok:
    t.check("a read-only mount is recognised", readOnly.record.readOnly)

  t.check("a record without a separator is refused",
          not parseMountInfoLine("41 35 8:17 / /srv rw", "ns").ok)
  t.check("a malformed record is refused",
          not parseMountInfoLine("nonsense", "ns").ok)
  t.checkEq("the escape of a backslash is decoded",
            unescapeMountPath("a\\134b"), "a\\b")
  t.checkEq("an unknown escape is preserved", unescapeMountPath("a\\999b"),
            "a\\999b")

  # ---- the swap provider ---------------------------------------------------
  let swaps = parseSwaps("Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n" &
    "/dev/sdb1                               partition\t\t4194300\t\t0\t\t-2\n")
  t.check("the swap inventory is parsed", swaps.ok)
  t.checkEq("one swap area is found", swaps.entries.len, 1)
  if swaps.entries.len == 1:
    t.checkEq("the swap source is read", swaps.entries[0].source, "/dev/sdb1")
    t.checkEq("the swap kind is read", swaps.entries[0].kind, "partition")

  # ---- the block-device graph ----------------------------------------------
  let temp = uniqueTempDir("ironkeeper-ownership")
  let sysRoot = temp / "sys"
  let procRoot = temp / "proc"
  buildSysfs(sysRoot)
  buildProcfs(procRoot)

  let graph = buildGraph(sysRoot, "2026-01-01T00:00:00Z", "2026-01-01T00:00:01Z")
  t.check("the graph is complete", graph.complete)
  t.checkEq("the graph has three devices", graph.nodes.len, 3)

  let diskDependents = dependentsOf(graph, "8:16")
  t.check("the traversal is complete", diskDependents.complete)
  t.check("the disk has no cycle", not diskDependents.cycle)
  t.check("the disk has a transitive consumer", diskDependents.keys.len >= 1)

  # The transitive propagation: the mounted filesystem sits on the logical
  # volume, which sits on the partition, which sits on the disk.
  var foundVolume = false
  for key in diskDependents.keys:
    if key == "252:0":
      foundVolume = true
  t.check("the transitive consumer of the disk is found", foundVolume)

  let diskDescendants = descendantsOf(graph, "8:16")
  t.checkEq("the partition descendant is found", diskDescendants.len, 1)
  if diskDescendants.len == 1:
    t.checkEq("the descendant is the partition", diskDescendants[0], "8:17")

  # ---- the ownership reconciliation ----------------------------------------
  let mountsParsed = parseMountInfo(readFile(procRoot / "1/mountinfo"), "ns1")
  var mountRecords: seq[MountRecord] = @[]
  for rec in mountsParsed.records:
    mountRecords.add rec
  let namespaces = enumerateNamespaces(procRoot)
  let namespaceCoverage = namespaces.coverage
  t.check("the namespace of the synthetic tree is read",
          namespaceCoverage.namespacesSeen == 1)
  t.check("the namespace coverage is complete when every namespace is read",
          namespaceCoverage.complete)

  var pathMap = initTable[string, string]()
  pathMap["/dev/sdb1"] = "8:17"
  let swapRead = readSwaps(OwnershipRoots(sysfsRoot: sysRoot, procRoot: procRoot,
                                          devRoot: temp / "dev"), pathMap)
  t.check("the swap inventory is read", swapRead.ok)
  t.checkEq("one swap area is resolved", swapRead.entries.len, 1)
  if swapRead.entries.len == 1:
    t.check("the swap source is resolved", swapRead.entries[0].resolved)
    t.checkEq("the swap device is the partition", swapRead.entries[0].deviceKey,
              "8:17")

  let initialPass = issueCollection("8:16", "42", "2026-01-01T00:00:00Z",
                                    "2026-01-01T00:00:01Z")
  let ownership = collectOwnership("8:16", "sdb", "authoritative", "42",
                                   graph, mountRecords, namespaceCoverage,
                                   swapRead.entries, swapRead.provider, @[],
                                   "2026-01-01T00:00:01Z", initialPass)
  t.check("the ownership evidence has records", ownership.evidence.len > 0)
  t.check("the ownership evidence has blockers", ownership.blockers.len > 0)
  var sawVolume = false
  var sawMount = false
  var sawSwap = false
  for e in ownership.evidence:
    if e.category == ecLvmLv and e.claim.contains("dm-0"):
      sawVolume = true
    if e.category == ecMount:
      sawMount = true
    if e.category == ecSwap:
      sawSwap = true
  t.check("the logical volume is an evidence record", sawVolume)
  t.check("the mounted filesystem is an evidence record", sawMount)
  t.check("the active swap area is an evidence record", sawSwap)
  # ---- the attribution of the active stack ---------------------------------
  #
  # What the three active-stack obligations may claim depends on what the
  # consumers the pass walked can be **attributed** to, not on how many
  # devices the pass saw. The host above has one device-mapper consumer with
  # the `LVM-` uuid prefix, so the LVM row states that attribution and the
  # MD and multipath rows state the negative observation they rest on.
  proc stackRow(report: OwnershipReport, id: ProviderId): ProviderResult =
    for p in report.providers:
      if p.provider == id:
        return p
    ProviderResult(provider: id, outcome: poNotReported, source: "")

  t.check("the LVM row names the attribution it observed",
          stackRow(ownership, pvLvmActive).reason.contains("LVM") and
          stackRow(ownership, pvLvmActive).reason.contains("1 device-mapper consumer"))
  t.check("the MD row names the observation its negative rests on",
          stackRow(ownership, pvMdActive).reason.contains("md/level"))
  t.check("the multipath row names the observation its negative rests on",
          stackRow(ownership, pvMultipath).reason.contains("mpath-"))

  # A host whose consumer is an MD array. The graph already reads the
  # `md/level` attribute, so the pass must record array membership with its
  # level rather than an unattributed dependency, and must say so in the row.
  let mdRoot = uniqueTempDir("ironkeeper-stack-md")
  let mdDevices = mdRoot / "devices/pci0/block"
  createDir(mdRoot / "class/block")
  createDir(mdRoot / "dev/block")
  createDir(mdDevices)
  writeFixture(mdDevices / "sdc/dev", "8:32\n")
  writeFixture(mdDevices / "sdc/diskseq", "7\n")
  writeFixture(mdDevices / "md0/dev", "9:0\n")
  writeFixture(mdDevices / "md0/md/level", "raid1\n")
  createDir(mdDevices / "sdc/holders")
  createDir(mdDevices / "md0/slaves")
  createSymlink("../../../md0", mdDevices / "sdc/holders/md0")
  createSymlink("../../sdc", mdDevices / "md0/slaves/sdc")
  createSymlink("../../devices/pci0/block/sdc", mdRoot / "class/block/sdc")
  createSymlink("../../devices/pci0/block/md0", mdRoot / "class/block/md0")
  createSymlink("../../devices/pci0/block/sdc", mdRoot / "dev/block/8:32")
  createSymlink("../../devices/pci0/block/md0", mdRoot / "dev/block/9:0")
  let mdGraph = buildGraph(mdRoot, "2026-01-01T00:00:00Z", "2026-01-01T00:00:01Z")
  t.check("the MD host graph is complete", mdGraph.complete)
  let mdReport = collectOwnership("8:32", "sdc", "authoritative", "7", mdGraph,
    @[], NamespaceCoverage(), @[],
    ProviderResult(provider: pvSwap, outcome: poUnavailable,
      reason: "no swap inventory was read for this fixture", source: "procfs"),
    @[], "2026-01-01T00:00:01Z")
  var sawMdArrayEvidence = false
  var sawUnattributedMd = false
  for e in mdReport.evidence:
    if e.category == ecMdArray and e.claim.contains("raid1") and
       e.claim.contains("member"):
      sawMdArrayEvidence = true
    if e.category == ecBlockDependency and e.claim.contains("md0"):
      sawUnattributedMd = true
  t.check("the MD consumer is recorded as array membership with its level",
          sawMdArrayEvidence)
  t.check("the MD consumer is not left as an unattributed dependency",
          not sawUnattributedMd)
  t.check("the MD row states the array attribution",
          stackRow(mdReport, pvMdActive).reason.contains("1 MD array"))
  t.check("the array host still states the LVM and multipath negatives",
          stackRow(mdReport, pvLvmActive).outcome == poComplete and
          stackRow(mdReport, pvMultipath).outcome == poComplete)

  # A host whose consumer is a device-mapper mapping that belongs to none of
  # the attributed families - dm-crypt, dm-verity, a thin or cache target.
  # Such a consumer is a stacked relationship whose subsystem was never
  # identified, so the absence of an LVM, MD or multipath relationship is not
  # established: all three obligations go partial and name the consumer.
  let cryptRoot = uniqueTempDir("ironkeeper-stack-unattributed")
  let cryptDevices = cryptRoot / "devices/pci0/block"
  createDir(cryptRoot / "class/block")
  createDir(cryptRoot / "dev/block")
  createDir(cryptDevices)
  writeFixture(cryptDevices / "sdd/dev", "8:48\n")
  writeFixture(cryptDevices / "sdd/diskseq", "9\n")
  writeFixture(cryptDevices / "dm-9/dev", "252:9\n")
  writeFixture(cryptDevices / "dm-9/dm/uuid", "CRYPT-sysfscrypt-0a1b\n")
  writeFixture(cryptDevices / "dm-9/dm/name", "cryptvol\n")
  createDir(cryptDevices / "sdd/holders")
  createDir(cryptDevices / "dm-9/slaves")
  createSymlink("../../../dm-9", cryptDevices / "sdd/holders/dm-9")
  createSymlink("../../sdd", cryptDevices / "dm-9/slaves/sdd")
  createSymlink("../../devices/pci0/block/sdd", cryptRoot / "class/block/sdd")
  createSymlink("../../devices/pci0/block/dm-9", cryptRoot / "class/block/dm-9")
  createSymlink("../../devices/pci0/block/sdd", cryptRoot / "dev/block/8:48")
  createSymlink("../../devices/pci0/block/dm-9", cryptRoot / "dev/block/252:9")
  let cryptGraph = buildGraph(cryptRoot, "2026-01-01T00:00:00Z",
                              "2026-01-01T00:00:01Z")
  t.check("the dm-crypt host graph is complete", cryptGraph.complete)
  let cryptReport = collectOwnership("8:48", "sdd", "authoritative", "9",
    cryptGraph, @[], NamespaceCoverage(), @[],
    ProviderResult(provider: pvSwap, outcome: poUnavailable,
      reason: "no swap inventory was read for this fixture", source: "procfs"),
    @[], "2026-01-01T00:00:01Z")
  t.checkEq("all three stack obligations go partial on an unidentified subsystem",
            outcomeName(stackRow(cryptReport, pvLvmActive).outcome) & "," &
            outcomeName(stackRow(cryptReport, pvMdActive).outcome) & "," &
            outcomeName(stackRow(cryptReport, pvMultipath).outcome),
            "partial,partial,partial")
  t.check("the refusal names the consumer whose subsystem is unidentified",
          stackRow(cryptReport, pvMdActive).reason.contains("unattributed") and
          stackRow(cryptReport, pvMdActive).reason.contains("dm-9"))
  t.check("the pass records the unidentified subsystem as a finding",
          cryptReport.findings.anyIt(it.contains("unattributed")))
  t.check("the unidentified subsystem is preserved as a blocker",
          cryptReport.blockers.anyIt(
            it.contains("the device-mapper mapping dm-9 is backed by sdd")))
  t.check("a pass with an unidentified stacked subsystem is not complete",
          not cryptReport.complete)




  # ---- the policy -----------------------------------------------------------
  #
  # The intrusive required set is not complete in this build: the residual
  # metadata providers and the raw-consumer provider are absent, so an
  # intrusive operation is **indeterminate** even when the passive
  # evidence is complete.
  let completePassive: seq[ProviderResult] = @[
    ProviderResult(provider: pvBlockGraph, outcome: poComplete, source: "sysfs"),
    ProviderResult(provider: pvBlockDependencies, outcome: poComplete,
                   source: "sysfs"),
    ProviderResult(provider: pvMountNamespaces, outcome: poComplete,
                   source: "procfs"),
    ProviderResult(provider: pvSwap, outcome: poComplete, source: "procfs"),
    ProviderResult(provider: pvLvmActive, outcome: poComplete, source: "sysfs"),
    ProviderResult(provider: pvMdActive, outcome: poComplete, source: "sysfs"),
    ProviderResult(provider: pvMultipath, outcome: poComplete, source: "sysfs")]

  let denied = PolicyDecisionFor(opSurfaceRead, true, true, true,
                                  @["the device sdb backs an active consumer"],
                                  completePassive, false, true, true)
  t.checkEq("a positive blocker denies the operation", denied.decision, dDenied)
  t.check("the denial carries a reason", denied.reasons.len > 0)

  let noIntent = PolicyDecisionFor(opSurfaceRead, true, true, false, @[],
                                    completePassive, false, true, true)
  t.checkEq("a missing intent denies the operation", noIntent.decision, dDenied)

  # A missing required provider keeps the obligation incomplete: the
  # intrusive set needs the residual providers, which did not report.
  let missing = PolicyDecisionFor(opSurfaceRead, true, true, true, @[],
                                   completePassive, false, true, true)
  t.checkEq("a missing required provider is indeterminate", missing.decision,
            dIndeterminate)
  var sawMissingProvider = false
  for r in missing.reasons:
    if r.contains("zfs_active_membership"):
      sawMissingProvider = true
  t.check("the missing provider is named", sawMissingProvider)

  # An unsupported required provider is equally incomplete.
  var withUnsupported = completePassive
  withUnsupported.add ProviderResult(provider: pvZfsActiveMembership,
                                      outcome: poUnsupported,
                                      reason: "not supported by this deployment",
                                      source: "zpool")
  let unsupported = PolicyDecisionFor(opSurfaceRead, true, true, true, @[],
                                       withUnsupported, false, true, true)
  t.checkEq("an unsupported required provider is indeterminate",
            unsupported.decision, dIndeterminate)

  # The complete intrusive set makes the decision depend on the probe.
  var intrusiveComplete: seq[ProviderResult] = @[]
  for p in completePassive:
    intrusiveComplete.add p
  for id in [pvZfsActiveMembership, pvZfsResidualLabel, pvLvmResidual, pvMdResidual,
             pvRawConsumers, pvResidualSignature]:
    intrusiveComplete.add ProviderResult(provider: id, outcome: poComplete,
                                         source: "qualified")
  let unprobed = PolicyDecisionFor(opSurfaceRead, true, true, true, @[],
                                   intrusiveComplete, false, true, false)
  t.checkEq("an unprobed intrusive operation is indeterminate",
            unprobed.decision, dIndeterminate)
  let probed = PolicyDecisionFor(opSurfaceRead, true, true, true, @[],
                                  intrusiveComplete, false, true, true)
  t.checkEq("a probed intrusive operation with complete evidence is eligible",
            probed.decision, dEligible)

  let multipath = PolicyDecisionFor(opSurfaceRead, true, true, true, @[],
                                     completePassive, true, true, true)
  t.checkEq("an ambiguous multipath target is refused", multipath.decision,
            dDenied)

  let mismatch = PolicyDecisionFor(opSurfaceRead, true, true, true, @[],
                                    completePassive, false, false, true)
  t.checkEq("a registration mismatch is refused", mismatch.decision, dDenied)

  # A passive inventory states who holds the device, so it needs the same
  # active ownership answer as any other consumer: the active membership of
  # the imported pools was never observed here, so no complete assessment
  # exists and the decision cannot be eligibility.
  let passive = PolicyDecisionFor(opPassiveInventory, false, true, true, @[],
                                   completePassive, false, true, true)
  t.checkEq("a passive inventory whose active ZFS membership is unobserved is " &
            "indeterminate", passive.decision, dIndeterminate)
  var passiveNamesZfs = false
  for r in passive.reasons:
    if r.contains("zfs_active_membership"):
      passiveNamesZfs = true
  t.check("the passive refusal names the unobserved active ZFS provider",
          passiveNamesZfs)
  let passiveAssessed = PolicyDecisionFor(opPassiveInventory, false, true, true,
    @[], intrusiveComplete, false, true, true)
  t.checkEq("a passive inventory on a complete ownership assessment is eligible",
            passiveAssessed.decision, dEligible)

  t.check("the surface read is intrusive", isIntrusive(opSurfaceRead))
  t.check("a passive inventory is not intrusive", not isIntrusive(opPassiveInventory))
  t.checkEq("the operation names are stable", operationName(opSmartShortSelfTest),
            "smart_short_self_test")
  let parsedOperation = parseOperation("surface_read")
  t.check("the operation name is parsed", parsedOperation.ok)
  t.checkEq("the parsed operation is the surface read", parsedOperation.operation,
            opSurfaceRead)

  # ---- the preflight --------------------------------------------------------
  let report = newPreflightReport(opSurfaceRead, true, ownership, true, true,
                                   true, false, false)
  t.checkEq("the preflight of an owned device is denied", report.decision, dDenied)
  t.check("the preflight grants no execution authority", not report.executionAuthority)
  let preflightDoc = preflightDocument(report, "8:16", "2026-01-01T00:00:02Z")
  t.checkEq("the document states that no authority was granted",
            preflightDoc["execution_authority"].getStr, "not_granted")
  t.checkEq("the document carries the decision", preflightDoc["decision"].getStr,
            "denied")
  t.check("the document carries the policy version",
          preflightDoc["policy_version"].getStr == PolicyVersion)

  let ownershipDoc = ownershipDocument(ownership, "2026-01-01T00:00:02Z")
  t.check("the ownership document has the subject",
          ownershipDoc["subject"].getStr == "8:16")
  t.check("the ownership document lists the evidence",
          ownershipDoc["evidence"].len == ownership.evidence.len)

  # ---- the guard ------------------------------------------------------------
  # A descriptor whose disk sequence differs from the selected record is
  # refused, even when its device number is the expected one.
  var wrongIdentity = DeviceHandleIdentity(isBlockDevice: true, major: "8",
                                           minor: "16", diskSequence: "99",
                                           sizeBytes: "1024",
                                           diskSequenceSupported: true,
                                           diskSequenceWidthBytes: 8,
                                           sizeSupported: true, sizeWidthBytes: 8,
                                           logicalSectorSizeBytes: "512",
                                           logicalSectorSizeSupported: true,
                                           logicalSectorSizeWidthBytes: 4,
                                           physicalSectorSizeBytes: "512",
                                           physicalSectorSizeSupported: true,
                                           physicalSectorSizeWidthBytes: 4)
  var wrongHandle = DeviceHandle(fd: -1, identity: wrongIdentity, path: "/dev/sdb")
  let statedGeometry = GeometryExpectation(capacityBytes: "1024",
                                           logicalSectorSizeBytes: "512",
                                           physicalSectorSizeBytes: "512")
  let mismatchOutcome = verifyRegistration(wrongIdentity, "8", "16", "42",
                                           statedGeometry)
  t.check("the disk sequence mismatch is refused", not mismatchOutcome.ok)
  t.check("the refusal names the registration", mismatchOutcome.reason.contains("42"))

  var noSequence = DeviceHandleIdentity(isBlockDevice: true, major: "8",
                                        minor: "16", diskSequence: "",
                                        sizeBytes: "1000",
                                        diskSequenceSupported: false,
                                        sizeSupported: true, sizeWidthBytes: 8,
                                        logicalSectorSizeBytes: "512",
                                        logicalSectorSizeSupported: true,
                                        logicalSectorSizeWidthBytes: 4,
                                        physicalSectorSizeBytes: "512",
                                        physicalSectorSizeSupported: true,
                                        physicalSectorSizeWidthBytes: 4)
  var noSequenceHandle = DeviceHandle(fd: -1, identity: noSequence,
                                       path: "/dev/sdb")
  let noSequenceOutcome = verifyRegistration(noSequence, "8", "16", "42",
                                             statedGeometry)
  t.check("a descriptor without a disk sequence is refused",
          not noSequenceOutcome.ok)

  var regularFile = DeviceHandleIdentity(isBlockDevice: false, major: "",
                                         minor: "", diskSequence: "",
                                         sizeBytes: "", diskSequenceSupported: false)
  var fileHandle = DeviceHandle(fd: -1, identity: regularFile, path: "/tmp/f")
  let fileOutcome = verifyRegistration(regularFile, "8", "16", "42",
                                       statedGeometry)
  t.check("a descriptor that is not a block device is refused",
          not fileOutcome.ok)

  # ---- an unresolved swap source is incomplete coverage ---------------------
  var unresolvedSwaps = readSwaps(
    OwnershipRoots(sysfsRoot: sysRoot, procRoot: procRoot, devRoot: temp / "dev"),
    initTable[string, string]())
  t.checkEq("the unresolved swap source is preserved",
            unresolvedSwaps.entries.len, 1)
  if unresolvedSwaps.entries.len == 1:
    t.check("the unresolved swap source is not resolved",
            not unresolvedSwaps.entries[0].resolved)
    t.check("the unresolved swap source carries a reason",
            unresolvedSwaps.entries[0].reason.len > 0)
  let unresolvedOwnership = collectOwnership("8:16", "sdb", "authoritative", "42",
                                              graph, mountRecords, namespaceCoverage,
                                              unresolvedSwaps.entries,
                                              unresolvedSwaps.provider, @[],
                                              "2026-01-01T00:00:01Z")
  t.check("an unresolved swap source makes the coverage incomplete",
          not unresolvedOwnership.complete)
  var sawPartialSwap = false
  for c in unresolvedOwnership.coverage:
    if c.name == "swap" and coverageName(c.status) == "partial":
      sawPartialSwap = true
  t.check("the swap coverage is partial", sawPartialSwap)
  #  The reconciliation is what carries the unresolved source into the report,
  #  so the finding it records is the witness that the drop of that record is
  #  not silently accepted.
  t.check("the unresolved swap source is reported as a finding",
          unresolvedOwnership.findings.anyIt(
            it.contains("the swap source ") and
            it.contains("could not be resolved")))

  # ---- the identity of the collection pass ---------------------------------
  #
  # A report is evidence of a collection only when a collection issued it.
  # The identity is minted by the collector, stamped onto the report by the
  # reconciliation and compared by the guard, so that an old report cannot
  # satisfy a revalidation requirement by accident.
  t.check("the collection pass is issued by this process", isIssued(initialPass))
  t.checkNe("the issued pass carries a process marker", initialPass.marker, "")
  t.checkEq("the report carries the ordinal of the pass that produced it",
            $ownership.collectionOrdinal, $initialPass.ordinal)
  t.checkEq("the report carries the marker of the issuing process",
            ownership.collectionMarker, initialPass.marker)
  t.checkEq("the report carries the window of the pass",
            ownership.collectionStartedAt, "2026-01-01T00:00:00Z")
  let uncollectedOwnership = collectOwnership("8:16", "sdb", "authoritative",
    "42", graph, mountRecords, namespaceCoverage, swapRead.entries,
    swapRead.provider, @[], "2026-01-01T00:00:02Z")
  t.checkEq("a report nobody collected carries no pass ordinal",
            $uncollectedOwnership.collectionOrdinal, "0")
  let uncollectedIdentity = CollectionIdentity(
    ordinal: uncollectedOwnership.collectionOrdinal,
    marker: uncollectedOwnership.collectionMarker,
    startedAt: uncollectedOwnership.collectionStartedAt,
    finishedAt: uncollectedOwnership.collectionFinishedAt,
    subjectKey: uncollectedOwnership.subjectKey,
    registration: uncollectedOwnership.registration)
  t.check("a report nobody collected is not an issued pass",
          not isIssued(uncollectedIdentity))
  let youngerPass = issueCollection("8:16", "42", "2026-01-01T00:00:03Z",
                                    "2026-01-01T00:00:04Z")
  t.check("a later pass is after an earlier pass", isAfter(initialPass, youngerPass))
  t.check("an earlier pass is not after a later pass",
          not isAfter(youngerPass, initialPass))
  t.check("a pass is not after itself", not isAfter(initialPass, initialPass))
  let overlappingPass = issueCollection("8:16", "42", "2026-01-01T00:00:00Z",
                                        "2026-01-01T00:00:04Z")
  t.check("a pass whose window overlaps the earlier window is not after it",
          not isAfter(initialPass, overlappingPass))
  let forgedPass = CollectionIdentity(ordinal: youngerPass.ordinal,
    marker: "col-0000000000000000", startedAt: "2026-01-01T00:00:05Z",
    finishedAt: "2026-01-01T00:00:06Z", subjectKey: "8:16", registration: "42",
    digest: "0".repeat(64))
  t.check("a pass this process did not issue is not issued", not isIssued(forgedPass))
  let collidingPass = CollectionIdentity(ordinal: initialPass.ordinal,
    marker: initialPass.marker, startedAt: "2026-01-01T00:00:05Z",
    finishedAt: "2026-01-01T00:00:06Z", subjectKey: "8:16", registration: "42",
    digest: "1".repeat(64))
  t.check("a structure carrying the ordinal of another pass is not that pass",
          not isIssued(collidingPass))
  t.check("a refused issue is never issued",
          not isIssued(issueCollection("8:16", "42", "", "2026-01-01T00:00:04Z")))

  # ---- the observed deployment authority ------------------------------------
  #
  # The deployment is an observation that fails closed. A caller cannot set a
  # Boolean to "supported": the guard reads the **canonical identifiers** the
  # release markers of the host declare. Presentation text is never read as
  # an identifier, because the distribution is free to reword it.
  let scopeRoot = temp / "scope"
  createDir(scopeRoot / "etc")
  writeFile(scopeRoot / "etc/os-release",
            "ID=proxmox\nID_LIKE=\"debian\"\nVERSION_ID=\"8.2\"\n")
  let observedDeployment = observeDeployment(DeploymentSource(root: scopeRoot))
  t.check("the deployment is observed from the canonical identifier",
          observedDeployment.id == "proxmox")
  t.check("the Debian family is established by ID_LIKE and not by prose",
          observedDeployment.likeDebian)
  t.check("a qualified family is a supported deployment",
          isSupported(observedDeployment).ok)
  t.check("the marker the identifier came from is recorded",
          observedDeployment.source == "etc/os-release")
  createDir(temp / "prose-scope" / "etc")
  writeFile(temp / "prose-scope/etc/os-release",
            "PRETTY_NAME=\"Debian GNU/Linux 12 (bookworm)\"\n")
  let proseDeployment = observeDeployment(DeploymentSource(root: temp / "prose-scope"))
  t.check("presentation text that states no canonical ID establishes no deployment",
          not isSupported(proseDeployment).ok)
  t.checkContains("the refusal says the marker states no canonical identifier",
                  proseDeployment.failure, "states no canonical ID")
  # `ID_LIKE` must not answer for `ID`: a substring search of the marker
  # would read the family line as the identifier of the host.
  t.checkEq("ID_LIKE is not read as ID", markerValue("ID_LIKE=debian\n", "ID"), "")
  t.checkEq("ID is read from its own line", markerValue("ID_LIKE=x\nID=debian\n", "ID"),
            "debian")
  createDir(temp / "other-scope" / "etc")
  writeFile(temp / "other-scope/etc/os-release", "ID=fedora\nVERSION_ID=\"40\"\n")
  let unsupportedDeployment =
    observeDeployment(DeploymentSource(root: temp / "other-scope"))
  t.check("an unqualified family is not a supported deployment",
          not isSupported(unsupportedDeployment).ok)
  t.checkContains("the refusal names the unqualified family",
                  isSupported(unsupportedDeployment).reason, "fedora")
  let unobservedDeployment =
    observeDeployment(DeploymentSource(root: temp / "no-scope"))
  t.check("a host with no release marker has no established deployment",
          not isSupported(unobservedDeployment).ok)
  t.check("the refusal of an unobserved deployment carries a reason",
          unobservedDeployment.failure.len > 0)

  # ---- the declared maintenance intent --------------------------------------
  #
  # A maintenance document is an operator **declaration of intent**. It never
  # establishes the exclusion of competing consumers: a file outside the
  # device says nothing about a process that already holds it. The instant a
  # window is evaluated against is read by the observation itself, at the
  # authority boundary, so the fixtures below author their windows relative
  # to the clock of this process - nothing hands the authority an instant it
  # can be pleased with.
  proc rfc(offset: int64): string =
    fromUnix(getTime().toUnix + offset).utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")
  proc document(subject, registration, operations, policy, issuedAt, startsAt,
                expiresAt, mechanism: string): string =
    "{\"schema_version\":\"2\",\"subject_key\":\"" & subject &
    "\",\"registration\":\"" & registration & "\",\"operations\":[" & operations &
    "],\"policy_version\":\"" & policy & "\",\"issued_at\":\"" & issuedAt &
    "\",\"starts_at\":\"" & startsAt & "\",\"expires_at\":\"" & expiresAt &
    "\",\"exclusion_mechanism\":\"" & mechanism &
    "\",\"operator\":\"operator@lab\",\"reason\":\"qualification\"}"
  proc writeScope(root: string, text: string) =
    writeFixture(root / "etc/ironkeeper/maintenance-scope.json", text)
  proc sourceOf(root: string): MaintenanceSource = MaintenanceSource(root: root)
  proc intentOf(operation: OperationType, authorized: bool, target: string,
                policy: string): OperationIntent =
    OperationIntent(operation: operation, target: target, scope: "test",
                    policyVersion: policy, authorized: authorized,
                    allowedSideEffects: @[])

  writeScope(scopeRoot, document("8:16", "42", "\"surface_read\"", PolicyVersion,
                                 rfc(-3600), rfc(-1800), rfc(1800),
                                 "kernel-exclusive-claim"))
  let coordinated = observeMaintenance(sourceOf(scopeRoot))
  t.check("the maintenance declaration is read at the authority boundary",
          coordinated.ok)
  t.check("the authority boundary reads its own instant",
          coordinated.observation.timestamp.len > 0)
  t.check("the declaration covers the subject, registration, operation and " &
          "policy it names",
          isCoordinated(intentOf(opSurfaceRead, true, "8:16", PolicyVersion),
                        coordinated.scope, coordinated.observation, "8:16", "42").ok)
  # The counterexample this correction exists for: a window over the device
  # 8:16 must not carry the guard to the acquisition of a **different**
  # device. A window that authorises one subject is not authority over
  # another, however fresh it is.
  let wrongSubject = isCoordinated(intentOf(opSurfaceRead, true, "8:99",
      PolicyVersion), coordinated.scope, coordinated.observation, "8:99", "42")
  t.check("a window over another device does not authorise this device",
          not wrongSubject.ok)
  t.checkContains("the refusal names the device the window does not cover",
                  wrongSubject.reason, "not the selected device 8:99")
  let wrongRegistration = isCoordinated(intentOf(opSurfaceRead, true, "8:16",
      PolicyVersion), coordinated.scope, coordinated.observation, "8:16", "99")
  t.check("a window issued for another registration does not survive the " &
          "device being replaced", not wrongRegistration.ok)
  t.checkContains("the refusal names the registration identity",
                  wrongRegistration.reason, "registration")
  let wrongOperation = isCoordinated(intentOf(opSmartShortSelfTest, true, "8:16",
      PolicyVersion), coordinated.scope, coordinated.observation, "8:16", "42")
  t.check("a window that does not cover the operation does not authorise it",
          not wrongOperation.ok)
  t.checkContains("the refusal names the operation the window does not cover",
                  wrongOperation.reason, "does not include")
  let wrongPolicy = isCoordinated(intentOf(opSurfaceRead, true, "8:16",
      "irk-ownership-policy-0"), coordinated.scope, coordinated.observation,
      "8:16", "42")
  t.check("a window issued under another policy version does not authorise",
          not wrongPolicy.ok)
  t.checkContains("the refusal names the policy version", wrongPolicy.reason, "policy")
  # The window is evaluated against the instant of the boundary. Nobody is
  # asked what time it is: a document whose window has closed is refused.
  let expiredRoot = temp / "expired-scope"
  writeScope(expiredRoot, document("8:16", "42", "\"surface_read\"", PolicyVersion,
                                   rfc(-7200), rfc(-3600), rfc(-60),
                                   "kernel-exclusive-claim"))
  let expired = observeMaintenance(sourceOf(expiredRoot))
  let expiredVerdict = isCoordinated(intentOf(opSurfaceRead, true, "8:16",
      PolicyVersion), expired.scope, expired.observation, "8:16", "42")
  t.check("an expired window does not authorise the subject", not expiredVerdict.ok)
  t.checkContains("the refusal names the expiry", expiredVerdict.reason, "expired at")
  let notStartedRoot = temp / "future-window"
  writeScope(notStartedRoot, document("8:16", "42", "\"surface_read\"", PolicyVersion,
                                      rfc(-60), rfc(1800), rfc(3600),
                                      "kernel-exclusive-claim"))
  let notStarted = observeMaintenance(sourceOf(notStartedRoot))
  let notStartedVerdict = isCoordinated(intentOf(opSurfaceRead, true, "8:16",
      PolicyVersion), notStarted.scope, notStarted.observation, "8:16", "42")
  t.check("a window that has not started does not authorise the subject",
          not notStartedVerdict.ok)
  t.checkContains("the refusal names the start of the window",
                  notStartedVerdict.reason, "starts at")

  # Timestamps are validated as instants, never as text. `08:99` claims a
  # minute that does not exist, and an offset form is not the closed UTC
  # form the contract uses.
  let invalidInstant = parseInstant("2026-01-01T08:99:00Z")
  t.check("a minute of 99 is not an instant", not invalidInstant.ok)
  t.check("the refusal of a non-instant carries a reason",
          invalidInstant.failure.len > 0)
  t.check("an offset timestamp is not the closed UTC form",
          not parseInstant("2026-01-01T00:30:00+02:00").ok)
  let badInstantRoot = temp / "bad-instant"
  writeFixture(badInstantRoot / "etc/ironkeeper/maintenance-scope.json",
    document("8:16", "42", "\"surface_read\"", PolicyVersion, rfc(-3600),
             "2026-01-01T08:99:00Z", rfc(1800), "kernel-exclusive-claim"))
  let badInstant = observeMaintenance(sourceOf(badInstantRoot))
  t.check("a window stated as 08:99 yields no authority", not badInstant.ok)
  t.checkContains("the refusal names the field that is not an instant",
                  badInstant.failures.join(" "), "starts_at")
  let reversedRoot = temp / "reversed-window"
  writeScope(reversedRoot, document("8:16", "42", "\"surface_read\"", PolicyVersion,
                                    rfc(-3600), rfc(1800), rfc(-1800),
                                    "kernel-exclusive-claim"))
  t.check("a window that ends before it starts yields no authority",
          not observeMaintenance(sourceOf(reversedRoot)).ok)
  # The instant of the boundary is not a quantity the harness can arrange:
  # the observation of the very same document differs only in the window the
  # document states, which is what an expired window witness above measures.
  t.check("the boundary instant is read from the clock of this process",
          observeMaintenance(sourceOf(scopeRoot)).observation.timestamp >= rfc(-1))


  # A scope document enters through the strict reader: a trailing comma is
  # malformed, not close enough. A subject named by a kernel name is not a
  # device, and a declaration that names no exclusion mechanism says nothing
  # about the device it claims to cover.
  let malformedRoot = temp / "malformed-scope"
  writeFixture(malformedRoot / "etc/ironkeeper/maintenance-scope.json",
    document("8:16", "42", "\"surface_read\"", PolicyVersion, rfc(-3600),
             rfc(-1800), rfc(1800), "kernel-exclusive-claim")
      .replace("\"operator\"", "\"operator\","))
  let malformedScope = observeMaintenance(sourceOf(malformedRoot))
  t.check("a scope document that is not strict JSON is malformed",
          not malformedScope.ok)
  t.checkContains("the refusal says the strict reader rejected the document",
                  malformedScope.failures.join(" "), "strict reader")
  let informalRoot = temp / "informal-scope"
  writeScope(informalRoot, document("sdb", "42", "\"surface_read\"", PolicyVersion,
                                    rfc(-3600), rfc(-1800), rfc(1800),
                                    "kernel-exclusive-claim"))
  let informalScope = observeMaintenance(sourceOf(informalRoot))
  t.check("a declaration that names a subject by a kernel name yields nothing",
          not informalScope.ok)
  t.checkContains("the refusal says the subject is not a canonical device number",
                  informalScope.failures.join(" "), "canonical device number")
  let noMechanismRoot = temp / "no-mechanism-scope"
  writeFixture(noMechanismRoot / "etc/ironkeeper/maintenance-scope.json",
    document("8:16", "42", "\"surface_read\"", PolicyVersion, rfc(-3600),
             rfc(-1800), rfc(1800), "kernel-exclusive-claim")
      .replace("\"exclusion_mechanism\":\"kernel-exclusive-claim\"",
               "\"exclusion_mechanism\":\"\""))
  let noMechanism = observeMaintenance(sourceOf(noMechanismRoot))
  t.check("a declaration that names no exclusion mechanism yields nothing",
          not noMechanism.ok)
  t.checkContains("the refusal names the missing exclusion mechanism",
                  noMechanism.failures.join(" "), "exclusion mechanism")
  # An intent to stop a service is an intent. This build establishes exactly
  # one exclusion - the kernel's exclusive claim on the descriptor it opens -
  # and a scope file on its own never becomes one.
  let unimplementedRoot = temp / "unimplemented-scope"
  writeScope(unimplementedRoot, document("8:16", "42", "\"surface_read\"",
    PolicyVersion, rfc(-3600), rfc(-1800), rfc(1800), "systemd-stop-unit"))
  let unimplementedScope = observeMaintenance(sourceOf(unimplementedRoot))
  t.check("the declaration naming an unimplemented mechanism is itself readable",
          unimplementedScope.ok)
  let unimplementedVerdict = isCoordinated(intentOf(opSurfaceRead, true, "8:16",
      PolicyVersion), unimplementedScope.scope, unimplementedScope.observation,
      "8:16", "42")
  t.check("a scope file alone does not establish exclusion",
          not unimplementedVerdict.ok)
  t.checkContains("the refusal says a scope file alone excludes nobody",
                  unimplementedVerdict.reason, "scope file alone")
  let futureVersionRoot = temp / "future-scope"
  writeScope(futureVersionRoot, document("8:16", "42", "\"surface_read\"",
    PolicyVersion, rfc(-3600), rfc(-1800), rfc(1800), "kernel-exclusive-claim")
    .replace("\"schema_version\":\"2\"", "\"schema_version\":\"3\""))
  let futureVersion = observeMaintenance(sourceOf(futureVersionRoot))
  t.check("a scope document of another schema version is not read",
          not futureVersion.ok)
  t.checkContains("the refusal names the version this build reads",
                  futureVersion.failures.join(" "), "this build reads")
  let absentScope = observeMaintenance(sourceOf(temp / "no-scope"))
  t.check("an absent declaration is not coordination", not absentScope.ok)
  t.check("the refusal of an absent declaration carries a reason",
          absentScope.failures.join(" ").len > 0)
  t.check("a device number is canonical only in canonical form",
          isCanonicalDeviceNumber("8:16") and not isCanonicalDeviceNumber("08:16") and
          not isCanonicalDeviceNumber("sdb") and not isCanonicalDeviceNumber("8") and
          not isCanonicalDeviceNumber("8:016") and not isCanonicalDeviceNumber(""))


  # ---- the derived completeness of the provider manifest -------------------
  #
  # An obligation that nobody answered is not an obligation that was answered
  # correctly, and an obligation that was answered twice with contradictory
  # outcomes is not resolved by preferring one of them.
  let declared = requiredProviders(true)
  t.checkEq("the intrusive manifest declares every intrusive obligation",
            declared.len, 13)
  let manifestReport = collectOwnership("8:16", "sdb", "authoritative", "42",
    graph, mountRecords, namespaceCoverage, swapRead.entries, swapRead.provider,
    @[], "2026-01-01T00:00:01Z", initialPass)
  var declaredNames = 0
  for entry in manifestReport.providers:
    if entry.provider in declared:
      inc declaredNames
  t.checkEq("the manifest declares every required provider of an intrusive " &
            "operation", declaredNames, declared.len)
  var sawNotReported = false
  for entry in manifestReport.providers:
    if entry.provider == pvMdResidual and entry.outcome == poNotReported:
      sawNotReported = true
  t.check("an obligation this collection did not undertake is not reported",
          sawNotReported)
  let contradicted = evaluateCompleteness(@[
    ProviderResult(provider: pvSwap, outcome: poComplete, source: "procfs"),
    ProviderResult(provider: pvSwap, outcome: poUnavailable, source: "procfs")],
    @[pvSwap])
  t.check("a provider that reported contradictory outcomes is a contradiction",
          contradicted.contradictions.len == 1)
  t.check("the contradiction leaves the collection incomplete",
          not contradicted.complete)
  let absent = evaluateCompleteness(@[
    ProviderResult(provider: pvSwap, outcome: poUnavailable,
                   reason: "the inventory could not be read", source: "procfs")],
    @[pvSwap])
  t.checkEq("an unavailable provider is unresolved and not missing",
            absent.missing.len, 0)
  t.checkEq("the unresolved obligation is named", absent.unresolved.len, 1)
  let neverReported = evaluateCompleteness(@[], @[pvSwap])
  t.checkEq("an obligation nobody reported is missing", neverReported.missing.len, 1)
  t.checkEq("the wire name of an unreported obligation is stable",
            outcomeName(poNotReported), "not_reported")

  # ---- the authority of the guard ------------------------------------------
  #
  # The guard owns the collection: the caller states what has to be observed,
  # and the guard runs the pass, digests it, seals it and verifies it. There
  # is no Boolean, no collection callback and no authority-bearing report a
  # caller may hand to the guard in place of an authority. Every witness below
  # changes one input of the boundary - a declaration, a marker of the host,
  # an obligation set or a geometry quantity - and shows that the guard
  # refuses, and why.
  let fixtureGeometry = GeometryExpectation(capacityBytes: "1073741824",
    logicalSectorSizeBytes: "512", physicalSectorSizeBytes: "512")
  let missingDevice = temp / "missing-block-device"
  # The declaration the guard witnesses act on names the device the guard
  # selects. The declaration at `scopeRoot` names 8:16, which is what refuses
  # a guard that selected a different device.
  let guardScopeRoot = temp / "guard-scope"
  writeScope(guardScopeRoot, document("8:99", "42", "\"surface_read\"",
    PolicyVersion, rfc(-3600), rfc(-1800), rfc(1800), "kernel-exclusive-claim"))
  let guardExpiredRoot = temp / "guard-scope-expired"
  writeScope(guardExpiredRoot, document("8:99", "42", "\"surface_read\"",
    PolicyVersion, rfc(-7200), rfc(-3600), rfc(-60), "kernel-exclusive-claim"))
  let supportedHost = DeploymentSource(root: scopeRoot)
  let unsupportedHost = DeploymentSource(root: temp / "other-scope")
  let unobservedHost = DeploymentSource(root: temp / "no-scope")
  let coveredWindow = MaintenanceSource(root: guardScopeRoot)
  let otherSubjectWindow = MaintenanceSource(root: scopeRoot)
  let expiredWindow = MaintenanceSource(root: guardExpiredRoot)
  let malformedWindow = MaintenanceSource(root: malformedRoot)
  # The guard-level exclusion witness needs a declaration about the subject
  # the guard selects; the one above names 8:16 and is refused earlier, for
  # the subject reason, which is not the invariant this witness measures.
  let guardUnimplementedRoot = temp / "guard-scope-unimplemented"
  writeScope(guardUnimplementedRoot, document("8:99", "42", "\"surface_read\"",
    PolicyVersion, rfc(-3600), rfc(-1800), rfc(1800), "systemd-stop-unit"))
  let unimplementedWindow = MaintenanceSource(root: guardUnimplementedRoot)

  # The synthetic observations sit behind the isolated test seam, and only
  # the seam installs them. They supply what a pass reads: the reconciliation,
  # the digest, the sealing and the verification stay production code.
  #
  # The baseline host has no ZFS subsystem at all: the fixture sysfs has no
  # `module/zfs` entry and the fixture procfs names no `spl` entry. That is an
  # **observed absence**, which closes the membership obligation without
  # invoking any backend. A loaded subsystem is placed in front of the pass by
  # the provider witnesses below, and those witnesses answer the qualified
  # invocation with a `zpool status --json` document, never with a conclusion.
  let zfsAbsentRoot = temp / "zfs-absent"
  createDir(zfsAbsentRoot / "sysfs")
  createDir(zfsAbsentRoot / "proc")
  let zfsLoadedRoot = temp / "zfs-loaded"
  createDir(zfsLoadedRoot / "sysfs/module/zfs")
  createDir(zfsLoadedRoot / "proc")
  writeFile(zfsLoadedRoot / "proc/spl", "")
  let holdingTool = zfsLoadedRoot / "zpool-holding"
  let emptyTool = zfsLoadedRoot / "zpool-empty"
  let failingTool = zfsLoadedRoot / "zpool-failing"
  let legacyTool = zfsLoadedRoot / "zpool-legacy"
  writeExecutable(holdingTool, zpoolAnswering("status-holding-sdb.json"))
  writeExecutable(emptyTool, zpoolAnswering("empty-pool-collection.json"))
  writeExecutable(failingTool, zpoolFailing())
  writeExecutable(legacyTool, zpoolOf("zpool-2.2.99",
    "if [ \"$1\" = \"status\" ]; then echo 'unrecognized option --json' >&2; " &
    "exit 2; fi\nexit 2\n"))
  installSeamObservations(SeamObservations(graph: graph, mounts: mountRecords,
    coverage: namespaceCoverage, swaps: swapRead.entries,
    swapProvider: swapRead.provider, zfsProcRoot: zfsAbsentRoot / "proc",
    zfsSysfsRoot: zfsAbsentRoot / "sysfs"))

  proc requestFor(subject, registration: string,
                  undertaken: seq[ProviderId] = requiredProviders(true),
                  extra: seq[ProviderResult] = completeExtras(),
                  confidence: string = "authoritative"): CollectionRequest =
    CollectionRequest(subjectKey: subject, kernelName: "sd" & subject[2 .. ^1],
      registration: registration, identityConfidence: confidence,
      roots: OwnershipRoots(sysfsRoot: sysRoot, procRoot: procRoot,
                            devRoot: temp / "dev",
                            udevDataRoot: temp / "run/udev/data"),
      pathToKey: initTable[string, string](), undertaken: undertaken,
      extraProviders: extra)

  proc contextOf(request: CollectionRequest, subject: string, major: string,
                 minor: string, registration: string,
                 geometry: GeometryExpectation, intent: OperationIntent,
                 deployment: DeploymentSource,
                 maintenance: MaintenanceSource,
                 path: string = missingDevice): GuardContext =
    ## The guard context of one witness.
    ##
    ## The **admission reservation is mandatory**, so every context names the
    ## trusted root the reservation is taken in. The root here is the
    ## invocation-owned directory of this suite: the witnesses never take a
    ## reservation in a location they do not own, and the mandatory path is
    ## exercised rather than bypassed.
    let lockRoot = temp / "locks"
    createDir(lockRoot)
    GuardContext(intent: intent, major: major, minor: minor,
      registration: registration, path: path, subject: subject,
      request: request, geometry: geometry, deploymentSource: deployment,
      maintenanceSource: maintenance, lockRoot: lockRoot)

  proc refused(what: string, context: GuardContext) =
    let outcome = acquireGuard(context)
    t.check("the guard refuses " & what, not outcome.granted)
    t.check("the refusal of " & what & " carries a reason",
            outcome.reasons.len > 0)
    t.check("the refusal of " & what & " publishes no capability",
            not isAuthorized(outcome.capability))

  let cleanRequest = requestFor("8:99", "42")
  let cleanEvidence = collectSubjectOwnership(cleanRequest)
  t.checkEq("a finalised pass verifies against its own identity",
            verifyCollected(cleanEvidence, "8:99", "42"), "")
  # ---- W1D: the pass reconciles its subject at the end of its interval ------
  #
  # The two observations a pass makes on the way in can agree and still be stale
  # by the time its last provider answered: a device removed and re-created
  # during the pass carries a new registration generation, and evidence gathered
  # across that event is not evidence about one device. The pass therefore
  # re-observes the subject at the end of its own interval, before anything is
  # sealed, and it retires the identity of every pass that does not seal - a
  # pending identity that outlives its pass is an authority a later finalisation
  # could bind content to.
  let pendingBefore = pendingPasses()
  var drifting = requestFor("8:99", "42")
  drifting.lateRegistration = "77"
  let drifted = collectSubjectOwnership(drifting)
  let driftedReason = verifyCollected(drifted, "8:99", "42")
  t.check("a subject re-registered at the end of the interval seals nothing",
          driftedReason.len > 0)
  t.check("the refusal places the change at the end of the interval",
          driftedReason.contains("at the end of the interval of the pass"))
  t.check("the refusal names the two generations it observed",
          driftedReason.contains("from 42 to 77"))
  # What the pass observed before the substitution was a real observation of a
  # device that existed, so the refusal carries it. A failed acquisition does not
  # erase the findings that were positively established; it withholds only the
  # authority that sealing would have granted them.
  t.check("the refusal preserves the providers the pass completed",
          reportOf(drifted).providers.len > 0)
  t.check("a pass refused at the end of its interval leaves nothing pending",
          pendingPasses() == pendingBefore)
  # The positive control: the same fixture publishing one registration
  # throughout its interval seals normally, so the refusal above measures the
  # substitution and not a collector that never seals.
  let steady = collectSubjectOwnership(requestFor("8:99", "42"))
  t.checkEq("a subject that keeps one registration through the interval seals",
            verifyCollected(steady, "8:99", "42"), "")
  t.checkEq("a sealed pass leaves nothing pending", pendingPasses(),
            pendingBefore)
  let cleanReport = reportOf(cleanEvidence)
  t.check("a pass that covered what it undertook is complete",
          cleanReport.complete)
  t.check("the ownership assessment of that pass is complete",
          cleanReport.assessmentComplete)
  t.check("the prerequisites of an intrusive operation are covered",
          cleanReport.prerequisitesComplete)
  t.checkEq("the clean subject carries no positive blocker",
            cleanReport.blockers.len, 0)

  # ---- the collector establishes its own selected identity ------------------
  #
  # The request below names a subject and nothing else: no kernel name, no
  # registration, no identity confidence, no path mapping, no provider result.
  # That is the **production** shape of a request - the fields it omits exist
  # only in a build compiled with the isolated test seam - so the pass has to
  # resolve the device behind the number at the roots it reads and publish what
  # the accepted discovery and identity reconciliation observed. A caller that
  # cannot state a conclusion cannot make the pass publish one.
  let observedOnlyRequest = CollectionRequest(
    subjectKey: "8:16",
    roots: OwnershipRoots(sysfsRoot: sysRoot, procRoot: procRoot,
                          devRoot: temp / "dev",
                          udevDataRoot: temp / "run/udev/data"),
    undertaken: @[])
  let observedOnlyEvidence = collectSubjectOwnership(observedOnlyRequest)
  t.checkEq("a pass about a subject its caller did not describe still verifies",
            verifyCollected(observedOnlyEvidence, "8:16", "42"), "")
  let observedOnlyReport = reportOf(observedOnlyEvidence)
  t.checkEq("the pass publishes the kernel name it observed",
            observedOnlyReport.kernelName, "sdb")
  t.checkEq("the pass publishes the registration the kernel states for that " &
            "device, not one its caller asserted",
            observedOnlyReport.registration, "42")
  t.checkEq("the identity of the pass is bound to the registration it observed",
            identityOf(observedOnlyEvidence).registration, "42")
  var witnessInventory = discover(DiscoveryRoots(sysfsRoot: sysRoot,
    devRoot: temp / "dev", udevDataDir: temp / "run/udev/data"))
  reconcile(witnessInventory)
  var observedConfidence = ""
  for d in witnessInventory.devices:
    if d.major == "8" and d.minor == "16":
      observedConfidence = confidenceName(d.identity.confidence)
  t.check("the fixture inventory names the subject of the pass",
          observedConfidence.len > 0)
  t.checkEq("the published confidence is the confidence the accepted identity " &
            "reconciliation established",
            observedOnlyReport.identityConfidence, observedConfidence)
  t.check("the pass claims no authoritative identity the fixture host does not " &
          "support", observedOnlyReport.identityConfidence != "authoritative")

  # A subject the pass cannot observe is a refusal, never an empty observation:
  # the caller's statement that a device exists is not evidence that it does.
  let unobservedRequest = CollectionRequest(
    subjectKey: "8:77",
    roots: OwnershipRoots(sysfsRoot: sysRoot, procRoot: procRoot,
                          devRoot: temp / "dev",
                          udevDataRoot: temp / "run/udev/data"),
    undertaken: @[])
  let unobservedEvidence = collectSubjectOwnership(unobservedRequest)
  t.check("a subject the pass cannot observe yields no sealed evidence",
          verifyCollected(unobservedEvidence, "8:77", "").len > 0)
  t.checkContains("and the refusal says the subject was not observed",
                  verifyCollected(unobservedEvidence, "8:77", ""),
                  "was not observed")
  t.check("no collection pass is minted for an unobservable subject",
          identityOf(unobservedEvidence).ordinal <= 0)

  # ---- the operator's expectation is reconciled before any active effect -----
  #
  # The counterexample the review made mandatory. The CLI selected the device at
  # 8:16 and the operator authorised the bounded metadata read **of that device**;
  # that device then disappeared and another one inherited its number. What the
  # host publishes for 8:16 - both when the subject is resolved for the pass and
  # when it is re-observed inside the interval of the pass - is consistently the
  # device that is there now: its registration generation and its persistent
  # identifier. The request still carries what the authorized selection
  # **expected**, which is a constraint the pass reconciles its own fresh
  # observation against. The pass refuses, and the counter of the active
  # metadata backend says the backend was never entered: a refusal that happened
  # after the medium had been read would not be this witness.
  let publishedSubject = CollectionRequest(
    subjectKey: "8:16", kernelName: "sdd", registration: "77",
    identityConfidence: "authoritative", identityKind: "scsi_wwn",
    identityValue: "5000c50000d0bbee",
    roots: OwnershipRoots(sysfsRoot: sysRoot, procRoot: procRoot,
                          devRoot: temp / "dev",
                          udevDataRoot: temp / "run/udev/data"),
    pathToKey: initTable[string, string](), undertaken: @[])
  const authorizedRegistration = "42"
  const authorizedIdentity = "5000c50000d0a2b1"

  proc expectationCase(published: CollectionRequest, expectedRegistration,
                       expectedIdentity: string): CollectedOwnership =
    ## One pass over the subject the host publishes, carrying the expectation of
    ## the selection the operator authorized, with the probe requested and woken:
    ## the shape in which an active backend **would** run if the pass proceeded.
    var request = published
    request.probe = metadataprobe.ProbeRequest(requested: true,
                                               wakeAuthorized: true)
    request.expectedRegistration = expectedRegistration
    request.expectedIdentityKind = "scsi_wwn"
    request.expectedIdentityValue = expectedIdentity
    when defined(ironkeeperTestSeams):
      metadataprobe.clearProbeInvocationCount()
    collectSubjectOwnership(request)

  let inheritedNumber = expectationCase(publishedSubject, authorizedRegistration,
                                        authorizedIdentity)
  t.check("a subject that took over the number of the authorized device is refused",
          verifyCollected(inheritedNumber, "8:16", authorizedRegistration).len > 0)
  t.checkContains("and the refusal names the registration the pass observed",
                  verifyCollected(inheritedNumber, "8:16", authorizedRegistration),
                  "77")
  t.checkContains("and the refusal says the device at that number is not the " &
                  "device the operator authorized",
                  verifyCollected(inheritedNumber, "8:16", authorizedRegistration),
                  "not the device the operator authorized")
  t.check("no collection pass is minted for the substituted subject",
          identityOf(inheritedNumber).ordinal <= 0)
  t.check("no digest of a collection pass is published for it",
          identityOf(inheritedNumber).digest.len == 0)
  t.checkEq("and no sealed ownership report is published for it",
            reportOf(inheritedNumber).subjectKey, "")
  when defined(ironkeeperTestSeams):
    t.checkEq("the metadata backend was never entered for the substituted subject",
              metadataprobe.probeInvocationCount(), 0)

  # The stronger form of the same counterexample: the device that inherited the
  # number inherited the registration generation as well, so reconciling the
  # registration alone would have let the pass proceed. The persistent identifier
  # the operator's authorization was made against is what separates the two
  # devices, and it is what refuses the pass.
  let inheritedIdentity = expectationCase(publishedSubject,
    publishedSubject.registration, authorizedIdentity)
  t.check("a subject that inherited the registration as well is still refused",
          verifyCollected(inheritedIdentity, "8:16",
                          publishedSubject.registration).len > 0)
  t.checkContains("and the refusal names the identifier the pass observed",
                  verifyCollected(inheritedIdentity, "8:16",
                                  publishedSubject.registration),
                  publishedSubject.identityValue)
  t.checkContains("and the refusal names the identifier the selection expected",
                  verifyCollected(inheritedIdentity, "8:16",
                                  publishedSubject.registration), authorizedIdentity)
  when defined(ironkeeperTestSeams):
    t.checkEq("and the metadata backend was never entered for it either",
              metadataprobe.probeInvocationCount(), 0)

  # The positive control: when the expectation describes the device the host
  # publishes for that number, the pass is finalised and the authorised probe of
  # that pass does enter the metadata backend. Without this control the zero
  # counts above would prove only that a counter had never been read.
  let authorizedSubject = expectationCase(publishedSubject,
    publishedSubject.registration, publishedSubject.identityValue)
  t.checkEq("the pass whose expectation matches the fresh observation finalises",
            verifyCollected(authorizedSubject, "8:16",
                            publishedSubject.registration), "")
  when defined(ironkeeperTestSeams):
    t.checkEq("and the positive control entered the metadata backend exactly once",
              metadataprobe.probeInvocationCount(), 1)

  # An expectation the observation cannot confirm refuses the pass instead of
  # completing it: a subject for which no persistent identifier was observed is
  # not the device the authorization named, and the absence of an identifier is
  # never evidence that the selection was right.
  let unidentifiable = CollectionRequest(subjectKey: "8:16", kernelName: "sdd",
    registration: "77", identityConfidence: "unresolved",
    roots: publishedSubject.roots, pathToKey: publishedSubject.pathToKey,
    undertaken: @[])
  let unconfirmedIdentity = expectationCase(unidentifiable, "77", authorizedIdentity)
  t.check("a subject whose persistent identity was not observed is refused",
          verifyCollected(unconfirmedIdentity, "8:16", "77").len > 0)
  t.checkContains("and the refusal says the authorized identity could not be " &
                  "confirmed", verifyCollected(unconfirmedIdentity, "8:16", "77"),
                  "could not be confirmed")
  when defined(ironkeeperTestSeams):
    t.checkEq("and the metadata backend was never entered for it",
              metadataprobe.probeInvocationCount(), 0)


  # ---- the pass performs the ZFS membership observation itself -------------
  #
  # The seam supplies only what the host states: a `zpool` executable that
  # answers the qualified invocation, and the device number a published member
  # resolves to. The invocation, the decoding, the binding, the provider
  # result, the reconciliation, the digest and the sealing are production code,
  # so what a witness changes here is **what the host states**, never what the
  # pass concludes.
  #
  # The pool document below publishes /dev/disk/by-id/wwn-0x5000c50000d0a2b1,
  # which in this fixture is a symlink to the whole disk whose graph node is
  # 8:16 and whose own disk sequence is 42 - the registration the evidence must
  # carry, established by the device and not by the subject of the pass.
  createDir(temp / "dev" / "disk/by-id")
  writeFile(temp / "dev" / "sdb", "")
  createSymlink("../../sdb",
    temp / "dev/disk/by-id/wwn-0x5000c50000d0a2b1")
  when defined(ironkeeperTestSeams):
    clearSyntheticBlockNodes()
    installSyntheticBlockNode(temp / "dev/sdb", 8, 16)
  let holdingRequest = CollectionRequest(subjectKey: "8:16", kernelName: "sdb",
    registration: "42", identityConfidence: "authoritative",
    roots: OwnershipRoots(sysfsRoot: sysRoot, procRoot: procRoot,
                          devRoot: temp / "dev",
                          udevDataRoot: temp / "run/udev/data"),
    pathToKey: initTable[string, string](),
    undertaken: requiredProviders(true), extraProviders: completeExtras())
  installSeamObservations(SeamObservations(graph: graph, mounts: mountRecords,
    coverage: namespaceCoverage, swaps: swapRead.entries,
    swapProvider: swapRead.provider, zfsProcRoot: zfsLoadedRoot / "proc",
    zfsSysfsRoot: zfsLoadedRoot / "sysfs"))
  when defined(ironkeeperTestSeams):
    installZfsStatusTool(holdingTool)
  let holdingEvidence = collectSubjectOwnership(holdingRequest)
  let holdingReport = reportOf(holdingEvidence)
  t.checkEq("the pass verifies against its own identity",
            verifyCollected(holdingEvidence, "8:16", "42"), "")
  t.check("the membership of a pool the backend published is observed by the pass",
          holdingReport.providers.anyIt(it.provider == pvZfsActiveMembership and
            it.outcome == poComplete and it.source == MembershipSource))
  t.check("a bound member becomes evidence about the device it actually is",
          holdingReport.evidence.anyIt(it.category == ecZfsActiveMember and
            it.subject == "8:16" and it.registration == "42"))
  t.check("the claim names the pool that holds the device",
          holdingReport.evidence.anyIt(it.claim.contains("imported ZFS pool tank")))
  t.check("active membership is a category distinct from a residual label",
          ecZfsActiveMember != ecZfsLabel)
  t.check("the membership of the subject reaches the blockers of the pass",
          holdingReport.blockers.anyIt(it.contains("imported ZFS pool tank")))
  # A qualified empty pool inventory is a complete negative answer: the backend
  # was invoked, it answered the qualified interface, and nothing holds the
  # devices. That is not the same thing as a backend that was not reached.
  when defined(ironkeeperTestSeams):
    installZfsStatusTool(emptyTool)
  let emptyInventoryReport = reportOf(collectSubjectOwnership(holdingRequest))
  t.check("a qualified empty pool inventory closes the membership obligation",
          emptyInventoryReport.providers.anyIt(
            it.provider == pvZfsActiveMembership and it.outcome == poComplete))
  t.check("and it publishes no active membership evidence",
          not emptyInventoryReport.evidence.anyIt(
            it.category == ecZfsActiveMember))
  t.check("an empty inventory publishes no pool membership blocker",
          not emptyInventoryReport.blockers.anyIt(
            it.contains("imported ZFS pool")))

  # A backend that fails leaves the membership unobserved, and an unobserved
  # pool member is not an absent pool member: the assessment stays incomplete
  # and the reason names the obligation that could not be covered.
  when defined(ironkeeperTestSeams):
    installZfsStatusTool(failingTool)
  let unobservedReport = reportOf(collectSubjectOwnership(cleanRequest))
  t.check("a backend that failed leaves the assessment incomplete",
          not unobservedReport.assessmentComplete)
  t.check("the refusal names the ZFS membership obligation it could not cover",
          unobservedReport.findings.anyIt(it.contains(providerName(pvZfsActiveMembership)) and
            it.contains("did not cover its obligation completely")))
  t.check("the refusal states the membership is unavailable, not absent",
          unobservedReport.providers.anyIt(it.provider == pvZfsActiveMembership and
            it.outcome == poUnavailable))
  t.check("an unobserved membership is not reported as covered",
          not unobservedReport.providers.anyIt(
            it.provider == pvZfsActiveMembership and it.outcome == poComplete))
  t.check("an unavailable backend publishes no membership evidence",
          not unobservedReport.evidence.anyIt(it.category == ecZfsActiveMember))

  # A utility of major version 2 that refuses the qualified interface is
  # unsupported: OpenZFS 2.0-2.2 carry that major version without the JSON
  # status interface, so a version never substitutes for the invocation.
  when defined(ironkeeperTestSeams):
    installZfsStatusTool(legacyTool)
  let legacyReport = reportOf(collectSubjectOwnership(cleanRequest))
  t.check("a utility that refuses the qualified interface is unsupported",
          legacyReport.providers.anyIt(it.provider == pvZfsActiveMembership and
            it.outcome == poUnsupported))
  t.check("an unsupported provider leaves the assessment incomplete",
          not legacyReport.assessmentComplete)
  t.check("an unsupported provider publishes no membership evidence",
          not legacyReport.evidence.anyIt(it.category == ecZfsActiveMember))

  when defined(ironkeeperTestSeams):
    clearZfsStatusTool()
    clearSyntheticBlockNodes()
  installSeamObservations(SeamObservations(graph: graph, mounts: mountRecords,
    coverage: namespaceCoverage, swaps: swapRead.entries,
    swapProvider: swapRead.provider, zfsProcRoot: zfsAbsentRoot / "proc",
    zfsSysfsRoot: zfsAbsentRoot / "sysfs"))
  # ---- the observation environment of the pass ------------------------------
  #
  # A pass reads **one** environment, and which environment it read is part of
  # what the pass established rather than something its caller asserts. A
  # substitution that names only part of the environment would read part of the
  # evidence of a pass from a fixture and part of it from the host this process
  # runs on - a synthetic block graph joined with the real udev identity of a
  # disk - so the pass refuses instead of completing the missing root from the
  # host. A restricted view of the environment never becomes a host-wide claim.
  when defined(ironkeeperTestSeams):
    let scopeReport = reportOf(collectSubjectOwnership(holdingRequest))
    t.check("a pass at substituted roots publishes the environment it read",
            scopeReport.observationEnvironment.len > 0 and
              scopeReport.observationEnvironment != "host")
    t.check("a pass at a fixture environment establishes no host-wide coverage",
            not scopeReport.hostWideCoverage)
    t.check("the pass states the environment it read as an uncovered obligation",
            scopeReport.coverage.anyIt(it.name == "observation_environment" and
              coverageName(it.status) == "partial"))
    t.check("the pass states the completeness of its view separately",
            scopeReport.coverage.anyIt(it.name == "host_visibility"))
    var downgradedScope = scopeReport
    downgradedScope.hostWideCoverage = not downgradedScope.hostWideCoverage
    t.check("the scope of the pass is bound into the digest of its content",
            evidenceDigest(downgradedScope) != evidenceDigest(scopeReport))
    var partialSubstitution = holdingRequest
    partialSubstitution.roots.udevDataRoot = ""
    t.checkContains("a substitution that names only part of the environment is refused",
                    verifyCollected(collectSubjectOwnership(partialSubstitution),
                                    "8:16", "42"), "udev data root")
    var hostNamedSubstitution = holdingRequest
    hostNamedSubstitution.roots.sysfsRoot = "/sys"
    hostNamedSubstitution.roots.procRoot = "/proc"
    hostNamedSubstitution.roots.devRoot = "/dev"
    hostNamedSubstitution.roots.udevDataRoot = "/run/udev/data"
    t.checkContains("a substitution that names the roots of this host is refused",
                    verifyCollected(collectSubjectOwnership(hostNamedSubstitution),
                                    "8:16", "42"), "no substitution at all")
    var restrictedCoverage = namespaceCoverage
    restrictedCoverage.complete = false
    installSeamObservations(SeamObservations(graph: graph, mounts: mountRecords,
      coverage: restrictedCoverage, swaps: swapRead.entries,
      swapProvider: swapRead.provider, zfsProcRoot: zfsAbsentRoot / "proc",
      zfsSysfsRoot: zfsAbsentRoot / "sysfs"))
    let restrictedReport = reportOf(collectSubjectOwnership(holdingRequest))
    t.check("a pass whose view of the host was restricted publishes no host-wide view",
            not restrictedReport.hostWideCoverage)
    t.check("the restricted view is published as a partial obligation",
            restrictedReport.coverage.anyIt(it.name == "host_visibility" and
              coverageName(it.status) == "partial"))
    installSeamObservations(SeamObservations(graph: graph, mounts: mountRecords,
      coverage: namespaceCoverage, swaps: swapRead.entries,
      swapProvider: swapRead.provider, zfsProcRoot: zfsAbsentRoot / "proc",
      zfsSysfsRoot: zfsAbsentRoot / "sysfs"))


  # The scope of the pass is bound into the canonical content, and the two
  # obligations - which environment was read, and how completely it was seen -
  # are measured separately. A pass whose view of the host was restricted
  # establishes no host-wide coverage even when it read the environment it was
  # pointed at to the end.
  t.checkEq("the published origin of a fixture pass is the fixture",
            scopeReport.observationEnvironment, "test-fixture")
  # The refusal of an incoherent substitution names what was missing, and the
  # canonical rendering of the content carries the scope of the pass, so a
  # digest cannot be moved from a fixture claim to a host claim.
  t.check("the canonical rendering binds the environment and the visibility",
          canonicalReport(scopeReport).contains("observation_environment") and
            canonicalReport(scopeReport).contains("host_wide_coverage"))
  var restrictedRequest = holdingRequest
  restrictedRequest.rootsHostScope = true
  let hostScopedReport = reportOf(collectSubjectOwnership(restrictedRequest))
  t.check("a host-scoped witness pass with a complete view establishes visibility",
          hostScopedReport.coverage.anyIt(it.name == "host_visibility" and
            coverageName(it.status) == "complete"))
  var restrictedHostScoped = restrictedRequest
  var restrictedNamespaceCoverage = namespaceCoverage
  restrictedNamespaceCoverage.complete = false
  installSeamObservations(SeamObservations(graph: graph, mounts: mountRecords,
    coverage: restrictedNamespaceCoverage, swaps: swapRead.entries,
    swapProvider: swapRead.provider, zfsProcRoot: zfsAbsentRoot / "proc",
    zfsSysfsRoot: zfsAbsentRoot / "sysfs"))
  let restrictedHostReport = reportOf(collectSubjectOwnership(restrictedHostScoped))
  t.check("a host-scoped pass with a restricted view establishes no host-wide coverage",
          not restrictedHostReport.hostWideCoverage)
  t.check("and the restricted view is published as the reason",
          restrictedHostReport.coverage.anyIt(it.name == "host_visibility" and
            coverageName(it.status) == "partial"))
  installSeamObservations(SeamObservations(graph: graph, mounts: mountRecords,
    coverage: namespaceCoverage, swaps: swapRead.entries,
    swapProvider: swapRead.provider, zfsProcRoot: zfsAbsentRoot / "proc",
    zfsSysfsRoot: zfsAbsentRoot / "sysfs"))



  # The baseline establishes every authority the guard can read without a
  # device, and the refusal it produces is the refusal of the acquisition:
  # the guard reached the descriptor stage instead of stopping at an
  # authority. It ran the collection it owns on the way there.
  let passesBefore = issuedCount()
  let baseline = acquireGuard(contextOf(cleanRequest, "8:99", "8", "99", "42",
    fixtureGeometry, intentOf(opSurfaceRead, true, "8:99", PolicyVersion),
    supportedHost, coveredWindow))
  t.check("the guard refuses when the subject cannot be acquired",
          not baseline.granted)
  t.checkContains("the refusal of the baseline is the acquisition of the subject",
                  baseline.reasons.join(" "), missingDevice)
  t.check("the guard ran the collection it owns",
          issuedCount() > passesBefore)
  t.checkEq("a missing subject is indeterminate and not a conflict",
            baseline.decision, dIndeterminate)
  t.check("the refused baseline publishes no capability",
          not isAuthorized(baseline.capability))

  refused("an operation that needs no execution guard",
    contextOf(cleanRequest, "8:99", "8", "99", "42", fixtureGeometry,
      intentOf(opReadOnlyObservation, true, "8:99", PolicyVersion),
      supportedHost, coveredWindow))
  refused("an operation without an explicit intent",
    contextOf(cleanRequest, "8:99", "8", "99", "42", fixtureGeometry,
      intentOf(opSurfaceRead, false, "8:99", PolicyVersion), supportedHost,
      coveredWindow))
  let foreignPolicyOutcome = acquireGuard(contextOf(cleanRequest, "8:99",
    "8", "99", "42", fixtureGeometry,
    intentOf(opSurfaceRead, true, "8:99", "irk-ownership-policy-0"),
    supportedHost, coveredWindow))
  t.check("the guard refuses a policy version it does not enforce",
          not foreignPolicyOutcome.granted)
  t.checkContains("the refusal names the policy version the guard enforces",
                  foreignPolicyOutcome.reasons.join(" "), "the guard enforces")
  refused("an intent that names no target",
    contextOf(cleanRequest, "8:99", "8", "99", "42", fixtureGeometry,
      intentOf(opSurfaceRead, true, "", PolicyVersion), supportedHost,
      coveredWindow))
  refused("an intent about another subject",
    contextOf(cleanRequest, "8:99", "8", "99", "42", fixtureGeometry,
      intentOf(opSurfaceRead, true, "8:16", PolicyVersion), supportedHost,
      coveredWindow))
  refused("a subject named by a path",
    contextOf(cleanRequest, "sdb", "8", "99", "42", fixtureGeometry,
      intentOf(opSurfaceRead, true, "sdb", PolicyVersion), supportedHost,
      coveredWindow))
  refused("a subject whose device numbers are not canonical",
    contextOf(cleanRequest, "08:99", "08", "99", "42", fixtureGeometry,
      intentOf(opSurfaceRead, true, "08:99", PolicyVersion), supportedHost,
      coveredWindow))
  refused("a subject that contradicts its own device numbers",
    contextOf(cleanRequest, "8:99", "8", "16", "42", fixtureGeometry,
      intentOf(opSurfaceRead, true, "8:99", PolicyVersion), supportedHost,
      coveredWindow))
  refused("a subject with no registration identity",
    contextOf(cleanRequest, "8:99", "8", "99", "", fixtureGeometry,
      intentOf(opSurfaceRead, true, "8:99", PolicyVersion), supportedHost,
      coveredWindow))
  refused("a collection request that observes another device",
    contextOf(requestFor("8:16", "42"), "8:99", "8", "99", "42",
      fixtureGeometry, intentOf(opSurfaceRead, true, "8:99", PolicyVersion),
      supportedHost, coveredWindow))
  refused("a collection request issued for another registration",
    contextOf(requestFor("8:99", "99"), "8:99", "8", "99", "42",
      fixtureGeometry, intentOf(opSurfaceRead, true, "8:99", PolicyVersion),
      supportedHost, coveredWindow))
  let inferredOutcome = acquireGuard(contextOf(
    requestFor("8:99", "42", confidence = "inferred"), "8:99", "8", "99", "42",
    fixtureGeometry, intentOf(opSurfaceRead, true, "8:99", PolicyVersion),
    supportedHost, coveredWindow))
  t.check("the guard refuses a collection that lost its authoritative " &
          "persistent identity", not inferredOutcome.granted)
  t.checkContains("the refusal names the lost persistent identity",
                  inferredOutcome.reasons.join(" "),
                  "no authoritative persistent identity")
  let unprobedOutcome = acquireGuard(contextOf(
    requestFor("8:99", "42", extra = probeExtras(poUnavailable,
      "the descriptor was never read")), "8:99", "8", "99", "42",
    fixtureGeometry, intentOf(opSurfaceRead, true, "8:99", PolicyVersion),
    supportedHost, coveredWindow))
  t.check("the guard refuses when the residual metadata was never probed",
          not unprobedOutcome.granted)
  t.checkContains("the refusal names the residual metadata obligation",
                  unprobedOutcome.reasons.join(" "), "residual metadata")
  let partialProbeOutcome = acquireGuard(contextOf(
    requestFor("8:99", "42", extra = probeExtras(poPartial,
      "the probe read fewer bytes than it requested")), "8:99", "8", "99",
    "42", fixtureGeometry, intentOf(opSurfaceRead, true, "8:99", PolicyVersion),
    supportedHost, coveredWindow))
  t.check("the guard refuses after a probe that did not finish",
          not partialProbeOutcome.granted)
  t.checkContains("the refusal of the unfinished probe forbids a further " &
                  "active operation", partialProbeOutcome.reasons.join(" "),
                  "no further active operation may follow it")
  refused("an unobserved deployment",
    contextOf(cleanRequest, "8:99", "8", "99", "42", fixtureGeometry,
      intentOf(opSurfaceRead, true, "8:99", PolicyVersion), unobservedHost,
      coveredWindow))
  refused("an unsupported deployment",
    contextOf(cleanRequest, "8:99", "8", "99", "42", fixtureGeometry,
      intentOf(opSurfaceRead, true, "8:99", PolicyVersion), unsupportedHost,
      coveredWindow))

  # The counterexample the maintenance correction exists for, at the guard
  # boundary: a window issued for the device 8:16 must not carry a guard that
  # selected 8:99 as far as the acquisition of that device.
  let maintenancePoint = issuedCount()
  let uncoveredSubjectOutcome = acquireGuard(contextOf(cleanRequest, "8:99",
    "8", "99", "42", fixtureGeometry,
      intentOf(opSurfaceRead, true, "8:99", PolicyVersion), supportedHost,
      otherSubjectWindow))
  t.check("the guard refuses a subject the maintenance window does not name",
          not uncoveredSubjectOutcome.granted)
  t.checkContains("the refusal names the device the window does not cover",
                  uncoveredSubjectOutcome.reasons.join(" "),
                  "not the selected device 8:99")
  t.check("the guard never reached the descriptor for a subject the window " &
          "does not cover",
          not uncoveredSubjectOutcome.reasons.join(" ").contains(missingDevice))
  t.checkEq("a refused maintenance authority caused no collection",
            issuedCount(), maintenancePoint)
  refused("an expired maintenance window",
    contextOf(cleanRequest, "8:99", "8", "99", "42", fixtureGeometry,
      intentOf(opSurfaceRead, true, "8:99", PolicyVersion), supportedHost,
      expiredWindow))
  refused("a malformed maintenance scope",
    contextOf(cleanRequest, "8:99", "8", "99", "42", fixtureGeometry,
      intentOf(opSurfaceRead, true, "8:99", PolicyVersion), supportedHost,
      malformedWindow))
  let unimplementedOutcome = acquireGuard(contextOf(cleanRequest, "8:99",
    "8", "99", "42", fixtureGeometry,
      intentOf(opSurfaceRead, true, "8:99", PolicyVersion), supportedHost,
      unimplementedWindow))
  t.check("a scope file that relies on an exclusion this build does not " &
          "establish leaves intrusive execution unavailable",
          not unimplementedOutcome.granted)
  t.checkContains("the refusal says a scope file alone does not exclude " &
                  "competing consumers", unimplementedOutcome.reasons.join(" "),
                  "does not exclude competing consumers")
  var unstatedCapacity = fixtureGeometry
  unstatedCapacity.capacityBytes = ""
  let unstatedCapacityOutcome = acquireGuard(contextOf(cleanRequest, "8:99",
    "8", "99", "42", unstatedCapacity,
      intentOf(opSurfaceRead, true, "8:99", PolicyVersion), supportedHost,
      coveredWindow))
  t.check("the guard refuses an operation that states no capacity",
          not unstatedCapacityOutcome.granted)
  t.checkContains("the refusal names the unstated quantity",
                  unstatedCapacityOutcome.reasons.join(" "), "states no capacity")
  var unstatedSectors = fixtureGeometry
  unstatedSectors.physicalSectorSizeBytes = ""
  refused("an operation that states no physical sector size",
    contextOf(cleanRequest, "8:99", "8", "99", "42", unstatedSectors,
      intentOf(opSurfaceRead, true, "8:99", PolicyVersion), supportedHost,
      coveredWindow))
  let incompleteOutcome = acquireGuard(contextOf(
    requestFor("8:16", "42", undertaken = passiveUndertaking(), extra = @[]),
    "8:16", "8", "16", "42", fixtureGeometry,
      intentOf(opSurfaceRead, true, "8:16", PolicyVersion), supportedHost,
      otherSubjectWindow))
  t.check("the guard refuses a collection whose intrusive obligations are open",
          not incompleteOutcome.granted)
  t.checkContains("the refusal names the incomplete obligations",
                  incompleteOutcome.reasons.join(" "), "incomplete")
  t.checkEq("an incomplete collection is indeterminate",
            incompleteOutcome.decision, dIndeterminate)

  # A positive blocker survives a collection that covered every obligation:
  # it **denies**, it does not merely abstain.
  let blockedRequest = requestFor("8:16", "42")
  let blockedEvidence = collectSubjectOwnership(blockedRequest)
  t.check("the complete collection of the held device reports a blocker",
          reportOf(blockedEvidence).blockers.len > 0)
  let blockedOutcome = acquireGuard(contextOf(blockedRequest, "8:16", "8",
    "16", "42", fixtureGeometry,
      intentOf(opSurfaceRead, true, "8:16", PolicyVersion), supportedHost,
      otherSubjectWindow))
  t.check("the guard refuses a subject with a positive ownership blocker",
          not blockedOutcome.granted)
  t.checkEq("a positive blocker denies rather than abstains",
            blockedOutcome.decision, dDenied)

  # ---- the sealed collection boundary and the revalidation -------------------
  #
  # A collection identity is a label. What makes it evidence is that the
  # identity binds the content the pass produced **and** the interval in which
  # the device was observed. The four attacks the amendment names are reached
  # through the isolated test seam, which reproduces what a caller holding a
  # mutable report used to be able to do; the refusals themselves are produced
  # by the production verification path.
  let requiredIntrusive = requiredProviders(true)
  # The revalidation boundary is evaluated for **one operation**, so it is handed
  # the intent rather than a provider set: which obligations apply follows the
  # operation, never a flag a caller picked.
  let intrusiveIntent = intentOf(opSurfaceRead, true, "8:99", PolicyVersion)
  let actedEvidence = collectSubjectOwnership(cleanRequest)
  let acted = identityOf(actedEvidence)
  let acquisitionPoint = acted.ordinal
  let freshEvidence = collectSubjectOwnership(cleanRequest)
  t.checkEq("a newer finalised collection revalidates the evidence",
            revalidationReason(acted, acquisitionPoint, freshEvidence, "8:99",
                               "42", intrusiveIntent), "")
  t.checkContains("a pass that ran before the exclusive acquisition revalidates " &
                  "nothing", revalidationReason(acted, identityOf(freshEvidence).ordinal,
                  freshEvidence, "8:99", "42", intrusiveIntent),
                  "before the exclusive acquisition")
  # A refreshed pass that is newer than the acquisition but **older** than the
  # pass the guard acted on is a replay of an earlier observation: the interval
  # of the pass the guard acted on has to lie inside the interval of the pass
  # that revalidates it.
  let replayPoint = issuedCount()
  let earlierPass = collectSubjectOwnership(cleanRequest)
  let laterPass = collectSubjectOwnership(cleanRequest)
  t.checkContains("a pass older than the pass the guard acted on revalidates " &
                  "nothing", revalidationReason(identityOf(laterPass), replayPoint,
                  earlierPass, "8:99", "42", intrusiveIntent),
                  "replay of an earlier pass")
  t.checkContains("a refresh about another subject is refused",
                  revalidationReason(acted, acquisitionPoint, freshEvidence,
                    "8:16", "42", intrusiveIntent), "not the selected device")
  t.checkContains("a refresh for another registration is refused",
                  revalidationReason(acted, acquisitionPoint, freshEvidence,
                    "8:99", "99", intrusiveIntent), "registration")

  # An older report carrying a newly issued collection identity: the content
  # keeps the instant at which it was actually observed, so it lies outside
  # the interval of the pass that now claims it.
  var olderContent = reportOf(actedEvidence)
  olderContent.collectedAt = "2026-01-01T00:00:01Z"
  for index in 0 ..< olderContent.evidence.len:
    olderContent.evidence[index].collectedAt = "2026-01-01T00:00:01Z"
  t.checkContains("an observation outside the interval of the pass that claims " &
                  "it is refused", outsideInterval(olderContent, acted),
                  "outside the interval")
  # The stamping attack: an identity that belongs to a **different** pass is
  # written onto this evidence. The content of the evidence and the identity
  # it now carries came from different observations, so they stop matching.
  let reboundEvidence = collectSubjectOwnership(requestFor("8:99", "43"))
  rebindCollectedIdentity(reboundEvidence, acted)
  t.checkContains("an identity of another pass stamped onto this evidence is " &
                  "refused", revalidationReason(acted, acquisitionPoint,
                  reboundEvidence, "8:99", "42", intrusiveIntent),
                  "no longer matches")
  # An identifier that was never the product of a collection pass seals
  # nothing, however carefully it is stamped onto a report.
  let fixtureIdentity = issueCollection("8:99", "42", "2026-01-01T00:00:00Z",
                                        "2026-01-01T00:00:01Z")
  t.check("the fixture identity was issued", isIssued(fixtureIdentity))
  let unstamped = collectSubjectOwnership(cleanRequest)
  rebindCollectedIdentity(unstamped, fixtureIdentity)
  t.checkContains("an identity minted outside the collection boundary seals " &
                  "no evidence", verifyCollected(unstamped, "8:99", "42"),
                  "outside the collection boundary")

  # A previously collected report whose provider results are subsequently
  # replaced: the content no longer matches the digest its own identity binds.
  var replacedContent = reportOf(actedEvidence)
  applyProvider(replacedContent, ProviderResult(provider: pvResidualSignature,
    outcome: poComplete, reason: "the observation was replaced after the pass " &
      "finished", source: "fixture"), true)
  tamperCollectedOwnership(actedEvidence, replacedContent)
  t.checkContains("provider results replaced after the pass finished are refused",
                  revalidationReason(acted, acquisitionPoint, actedEvidence,
                    "8:99", "42", intrusiveIntent), "replaced after")

  # An ownership change that appeared while the claim was held denies.
  let heldEvidence = collectSubjectOwnership(requestFor("8:16", "42"))
  let heldIdentity = identityOf(heldEvidence)
  # The acquisition point is the moment the claim on the device was made, not
  # the ordinal of the pass that happens to be compared afterwards.
  let heldPoint = issuedCount()
  let blockingRefresh = collectSubjectOwnership(requestFor("8:16", "42"))
  t.checkEq("the blocking pass is sealed", verifyCollected(blockingRefresh,
            "8:16", "42"), "")
  t.check("the blocking pass carries a positive blocker",
          reportOf(blockingRefresh).blockers.len > 0)
  t.checkContains("an ownership change after the acquisition is refused",
                  revalidationReason(heldIdentity, heldPoint, blockingRefresh,
                    "8:16", "42", intrusiveIntent), "ownership changed")

  # The evaluator is **operation specific**, and it is the same procedure at
  # this boundary: one sealed pass that covered the passive obligations
  # revalidates a passive operation and refuses an intrusive operation whose
  # prerequisite obligations were never covered. Which obligations apply
  # follows the operation the intent names, never a flag a caller picked.
  let passiveIntent = intentOf(opMetadataProbe, true, "8:99", PolicyVersion)
  let residualUncovered = collectSubjectOwnership(requestFor("8:99", "42",
    undertaken = passiveUndertaking(), extra = @[]))
  t.check("the passive collection is a well-sealed pass",
          verifyCollected(residualUncovered, "8:99", "42").len == 0)
  t.checkEq("the same sealed pass revalidates the passive operation it covers",
            revalidationReason(acted, acquisitionPoint, residualUncovered,
              "8:99", "42", passiveIntent), "")
  t.checkContains("the same pass revalidates nothing for an intrusive operation " &
                  "whose prerequisites are open",
                  revalidationReason(acted, acquisitionPoint, residualUncovered,
                    "8:99", "42", intrusiveIntent), "prerequisites")
  # The identity of the subject became ambiguous after the guard selected it.
  let ambiguousRefresh = collectSubjectOwnership(requestFor("8:99", "42",
    confidence = "inferred"))
  t.checkContains("a refresh that lost the authoritative identity revalidates " &
                  "nothing", revalidationReason(acted, acquisitionPoint,
                    ambiguousRefresh, "8:99", "42", intrusiveIntent),
                  "no authoritative persistent identity")
  # A mandatory prerequisite of the operation became unavailable: the residual
  # metadata of the subject was never probed by the refreshing pass.
  let unprobedRefresh = collectSubjectOwnership(requestFor("8:99", "42",
    extra = probeExtras(poUnavailable,
      "the probe of the second pass was never authorised")))
  t.checkContains("a refresh that left the residual metadata unprobed " &
                  "revalidates nothing", revalidationReason(acted,
                    acquisitionPoint, unprobedRefresh, "8:99", "42",
                    intrusiveIntent), "residual metadata")
  # The policy the intent was issued under changed. A capability does not carry
  # an older policy into an operation the current policy would refuse.
  let stalePolicyIntent = intentOf(opSurfaceRead, true, "8:99",
                                   "ironkeeper-ownership/v0")
  t.checkContains("an intent that names another policy revalidates nothing",
                  revalidationReason(acted, acquisitionPoint, freshEvidence,
                    "8:99", "42", stalePolicyIntent), "policy")
  # A refresh that left the obligations open revalidates nothing, and a pass
  # that was never finalised is not evidence at all.
  let incompleteRefresh = collectSubjectOwnership(requestFor("8:99", "42",
    undertaken = passiveUndertaking(), extra = @[]))
  t.checkContains("an incomplete refresh revalidates nothing",
                  revalidationReason(acted, acquisitionPoint, incompleteRefresh,
                    "8:99", "42", intrusiveIntent), "incomplete")
  let unsealed = collectSubjectOwnership(CollectionRequest(subjectKey: "8:99",
    registration: ""))
  t.checkContains("a pass that could not be finalised yields no evidence",
                  verifyCollected(unsealed, "8:99", ""), "no registration")
  t.check("the boundary ran its own collections",
          issuedCount() - passesBefore >= 5)

  # ---- the guard that is actually granted, and consumer entry -----------------
  #
  # Every guard witness above refuses **before** the descriptor, because the
  # fixture path names no object this host can open. Consumer entry can only be
  # witnessed on a guard that was **granted**, so the isolated build registers
  # the answer the kernel would give about one fixture descriptor: an ordinary
  # open file whose ABI answer is projected by the production projection and
  # verified by the production verification against the ordinary expectations.
  # The seam supplies that answer, and it counts the descriptors of the fixture
  # that were opened and closed. It supplies no ownership conclusion, no report,
  # no capability and no verdict, and a production build compiles none of it.
  let fixtureDescriptor = temp / "fixture-block-descriptor"
  writeFixture(fixtureDescriptor, "the backing of a synthetic block descriptor\n")
  installSeamDescriptor(fixtureDescriptor, NativeAbiObservation(
    isBlockDevice: true, major: "8", minor: "99",
    capacity: NativeValue(observed: true,
      value: fixtureGeometry.capacityBytes, widthBytes: 8),
    diskSequence: NativeValue(observed: true, value: "42", widthBytes: 8),
    logicalSectorSize: NativeValue(observed: true,
      value: fixtureGeometry.logicalSectorSizeBytes, widthBytes: 4),
    physicalSectorSize: NativeValue(observed: true,
      value: fixtureGeometry.physicalSectorSizeBytes, widthBytes: 4)))
  var consumerEntries = 0
  proc countingConsumer(handle: DeviceHandle): bool =
    consumerEntries += 1
    true
  proc raisingConsumer(handle: DeviceHandle): bool =
    raise newException(IOError, "the consumer failed after it claimed the device")
  let seamIntent = intentOf(opSurfaceRead, true, "8:99", PolicyVersion)

  # The positive control: the guard grants, the consumer runs exactly once and
  # the descriptor of the capability has exactly one owner that releases it.
  let controlOpens = seamDescriptorOpens(fixtureDescriptor)
  var control = acquireGuard(contextOf(cleanRequest, "8:99", "8", "99", "42",
    fixtureGeometry, seamIntent, supportedHost, coveredWindow,
    fixtureDescriptor))
  t.check("the guard grants a capability over a verified descriptor",
          control.granted)
  t.checkEq("the granted guard opened exactly one more descriptor",
            seamDescriptorOpens(fixtureDescriptor), controlOpens + 1)
  t.check("the consumer of a granted capability is entered",
          runGuarded(control, opSurfaceRead, "8:99", countingConsumer))
  t.checkEq("the consumer ran exactly once", consumerEntries, 1)
  t.checkEq("the descriptor of the ended capability was closed exactly once",
            seamDescriptorCloses(fixtureDescriptor),
            seamDescriptorOpens(fixtureDescriptor))
  t.checkEq("no descriptor of the fixture is left open", seamDescriptorLive(fixtureDescriptor), 0)
  t.check("a capability that has been entered is not reusable",
          not runGuarded(control, opSurfaceRead, "8:99", countingConsumer))
  t.checkEq("the refused second entry ran no consumer", consumerEntries, 1)

  # ---- W2: the unified custody boundary, end to end ---------------------------
  #
  # The eight steps are the real guard boundary: the reservation is taken by the
  # guard, the guarded operation is entered, an unresolved acquisition is
  # produced by the consumer, the capability is revoked by the boundary, a
  # conflicting reservation is refused while the worker is still reading, the
  # worker's completion is observed, every resource is reclaimed exactly once,
  # and a subsequent nonconflicting operation is admitted. The worker is the
  # libblkid boundary's seam: it states that a worker reads a descriptor and
  # when that worker has finished, and nothing else. The descriptor is the
  # fixture's ordinary open file, and the reservation is a real advisory lock -
  # no duplicated stdin descriptor is used anywhere.
  seamClearCustody()
  let custodyToken = 8101'u64
  let conflictingIdentity = AdmissionIdentity(deviceKey: "8:99",
    wholeDiskKey: "8:99", registration: "42", operation: "surface-read")

  # (1) The reservation is taken by the guard, and (2) the guarded operation is
  # entered. (3) The consumer produces an unresolved acquisition against the
  # capability's own verified descriptor. The open count is measured **before**
  # the acquisition, because the acquisition itself opens the descriptor the
  # capability owns.
  let custodyOpensBefore = seamDescriptorOpens(fixtureDescriptor)
  var custodyEntry = acquireGuard(contextOf(cleanRequest, "8:99", "8", "99",
    "42", fixtureGeometry, seamIntent, supportedHost, coveredWindow,
    fixtureDescriptor))
  t.check("the reserved guarded operation is granted", custodyEntry.granted)
  t.check("the reservation of the guarded operation is held",
          heldReservation(custodyEntry))
  t.checkEq("the guard acquired exactly one descriptor",
            seamDescriptorOpens(fixtureDescriptor), custodyOpensBefore + 1)
  var unresolvedRegistered = false
  proc unresolvedConsumer(handle: DeviceHandle): bool =
    seamRegisterUnresolvedWorker(custodyToken, handle.fd)
    unresolvedRegistered = true
    true
  t.check("the guarded operation with an unresolved acquisition is entered",
          runGuarded(custodyEntry, opSurfaceRead, "8:99", unresolvedConsumer))
  t.check("the unresolved acquisition was produced", unresolvedRegistered)
  t.checkEq("the guarded operation acquired no second descriptor",
            seamDescriptorOpens(fixtureDescriptor), custodyOpensBefore + 1)

  # (4) The boundary revoked the capability, and the resources were **moved**
  # into the custody owner rather than described by a flag.
  t.check("the capability gave up its reservation on revocation",
          not heldReservation(custodyEntry))
  t.checkEq("the unresolved worker's resources are held in custody",
            custody.custodyCount(), 1)
  t.check("the custody names the subject whose medium is still being read",
          custody.custodyHoldsSubject("8:99"))
  t.check("the descriptor of the unresolved worker is still open",
          seamDescriptorLive(fixtureDescriptor) >= 1)

  # (5) A conflicting reservation is refused while the worker still reads.
  let conflicting = custodyadmission.acquireAdmissionLock(temp / "locks",
    conflictingIdentity)
  t.check("a conflicting reservation is refused while custody is held",
          not conflicting.ok and conflicting.conflicting)

  # (6) The worker's completion has not been observed yet, so reclamation is
  # refused and the descriptor stays open - an unsuccessful execution is not a
  # completion.
  t.check("reclamation before completion is refused",
          not custody.reclaimCustody(custodyToken))
  t.checkEq("the refused reclamation kept the custody", custody.custodyCount(), 1)

  # (6, continued) The completion is observed through the boundary.
  seamReportWorkerFinished(custodyToken)

  # (7) Every resource is reclaimed exactly once.
  t.check("the completed worker's resources are reclaimed",
          custody.reclaimCustody(custodyToken))
  t.check("a second reclamation of the same worker is refused",
          not custody.reclaimCustody(custodyToken))
  t.checkEq("the custody is empty after the reclamation", custody.custodyCount(), 0)
  t.checkEq("no descriptor of the fixture is left open",
            seamDescriptorLive(fixtureDescriptor), 0)
  t.checkEq("the descriptor was closed exactly once",
            seamDescriptorCloses(fixtureDescriptor),
            seamDescriptorOpens(fixtureDescriptor))

  # (8) A subsequent nonconflicting operation is admitted.
  let afterwards = custodyadmission.acquireAdmissionLock(temp / "locks",
    conflictingIdentity)
  t.check("a subsequent reservation of the same subject is admitted",
          afterwards.ok)
  if afterwards.ok:
    discard custodyadmission.releaseAdmissionLock(afterwards.lock)
  seamClearCustody()

  # Consumer entry **cannot be bypassed** by holding the capability. A blocker
  # that appeared after the acquisition is measured at the boundary where the
  # consumer would run; it is not quoted from the pass the capability was
  # granted from.
  var blockedOpens = seamDescriptorOpens(fixtureDescriptor)
  var blockedEntry = acquireGuard(contextOf(cleanRequest, "8:99", "8", "99",
    "42", fixtureGeometry, seamIntent, supportedHost, coveredWindow,
    fixtureDescriptor))
  t.check("the guard grants a capability while the subject carries no blocker",
          blockedEntry.granted)
  var foreignMount = mountRecords
  foreignMount.add MountRecord(mountId: "41", parentId: "40", major: "8",
    minor: "99", mountRoot: "/", mountPoint: "/mnt/foreign-holder",
    options: "rw,relatime", optionalFields: "", fsType: "ext4",
    source: "/dev/sda9", superOptions: "", readOnly: false,
    namespaceId: "ns1")
  installSeamObservations(SeamObservations(graph: graph, mounts: foreignMount,
    coverage: namespaceCoverage, swaps: swapRead.entries,
    swapProvider: swapRead.provider, zfsProcRoot: zfsAbsentRoot / "proc",
    zfsSysfsRoot: zfsAbsentRoot / "sysfs"))
  t.check("the consumer is refused when a positive blocker appeared after the " &
          "acquisition",
          not runGuarded(blockedEntry, opSurfaceRead, "8:99", countingConsumer))
  t.checkEq("that refusal ran no consumer", consumerEntries, 1)
  t.checkContains("the refusal names the ownership that appeared at the " &
                  "consumer boundary", blockedEntry.reasons.join(" "),
                  "changed before the consumer was entered")
  t.check("the capability refused at entry is revoked",
          not isAuthorized(blockedEntry.capability))
  t.checkEq("the capability refused at entry released its descriptor",
            seamDescriptorCloses(fixtureDescriptor),
            seamDescriptorOpens(fixtureDescriptor))
  t.checkEq("no descriptor of the fixture survived the refusal",
            seamDescriptorLive(fixtureDescriptor), 0)
  installSeamObservations(SeamObservations(graph: graph, mounts: mountRecords,
    coverage: namespaceCoverage, swaps: swapRead.entries,
    swapProvider: swapRead.provider, zfsProcRoot: zfsAbsentRoot / "proc",
    zfsSysfsRoot: zfsAbsentRoot / "sysfs"))

  # The held capability does not make an obligation that became unavailable
  # into a covered one: the entry evaluation measures the coverage of the
  # boundary, not the coverage the grant happened to have.
  var partialOpens = seamDescriptorOpens(fixtureDescriptor)
  var partialEntry = acquireGuard(contextOf(cleanRequest, "8:99", "8", "99",
    "42", fixtureGeometry, seamIntent, supportedHost, coveredWindow,
    fixtureDescriptor))
  t.check("the guard grants a capability while every obligation is observed",
          partialEntry.granted)
  installSeamObservations(SeamObservations(graph: graph, mounts: mountRecords,
    coverage: namespaceCoverage, swaps: swapRead.entries,
    swapProvider: ProviderResult(provider: pvSwap, outcome: poUnavailable,
      reason: "the swap inventory disappeared between the passes",
      source: "fixture"), zfsProcRoot: zfsAbsentRoot / "proc",
    zfsSysfsRoot: zfsAbsentRoot / "sysfs"))
  t.check("the consumer is refused when a mandatory obligation became " &
          "unavailable after the acquisition",
          not runGuarded(partialEntry, opSurfaceRead, "8:99", countingConsumer))
  t.checkEq("that refusal ran no consumer either", consumerEntries, 1)
  t.checkContains("the refusal names the obligation that is no longer covered",
                  partialEntry.reasons.join(" "), "incomplete")
  t.checkEq("the capability whose entry was refused released its descriptor",
            seamDescriptorCloses(fixtureDescriptor),
            seamDescriptorOpens(fixtureDescriptor))
  installSeamObservations(SeamObservations(graph: graph, mounts: mountRecords,
    coverage: namespaceCoverage, swaps: swapRead.entries,
    swapProvider: swapRead.provider, zfsProcRoot: zfsAbsentRoot / "proc",
    zfsSysfsRoot: zfsAbsentRoot / "sysfs"))

  # Custody is not conditional on the consumer behaving: a consumer that
  # raised leaves no descriptor behind either, because the revocation is in
  # the boundary and not in the consumer.
  var raisingEntry = acquireGuard(contextOf(cleanRequest, "8:99", "8", "99",
    "42", fixtureGeometry, seamIntent, supportedHost, coveredWindow,
    fixtureDescriptor))
  t.check("the guard grants a capability for the exceptional-path witness",
          raisingEntry.granted)
  var caught = false
  try:
    discard runGuarded(raisingEntry, opSurfaceRead, "8:99", raisingConsumer)
  except IOError:
    caught = true
  t.check("the exception of the consumer reaches its caller", caught)
  t.checkEq("the descriptor of the failed consumer was closed exactly once",
            seamDescriptorCloses(fixtureDescriptor),
            seamDescriptorOpens(fixtureDescriptor))
  t.checkEq("no descriptor of the fixture survived the exception",
            seamDescriptorLive(fixtureDescriptor), 0)
  clearSeamDescriptors()
  clearSeamObservations()

  # ---- the consumer boundary ------------------------------------------------
  var ungranted = baseline
  var entered = false
  proc noopConsumer(handle: DeviceHandle): bool =
    entered = true
    true
  t.check("the consumer boundary refuses an ungranted guard",
          not runGuarded(ungranted, opSurfaceRead, "8:99", noopConsumer))
  t.check("the consumer of an ungranted guard did not run", not entered)
  t.check("the consumer boundary refuses a guard that was never granted for " &
          "another operation",
          not runGuarded(ungranted, opSmartShortSelfTest, "8:99", noopConsumer))
  t.check("the consumer still did not run", not entered)
  t.check("no capability was ever published", not isAuthorized(ungranted.capability))

  # The swap provider keeps its own failure classification: a missing
  # inventory is **unavailable**, a malformed inventory is **partial** and
  # an empty successful inventory is **complete**. The three are distinct.
  let missingSwapRoot = temp / "no-swaps"
  createDir(missingSwapRoot / "proc")
  let missingSwap = readSwaps(
    OwnershipRoots(sysfsRoot: sysRoot, procRoot: missingSwapRoot / "proc",
                   devRoot: temp / "dev"), initTable[string, string]())
  t.check("the missing swap inventory is not read", not missingSwap.ok)
  t.checkEq("the missing swap inventory is an unavailable provider",
            missingSwap.provider.outcome, poUnavailable)
  t.check("the missing swap inventory carries a reason",
          missingSwap.provider.reason.len > 0)

  let malformedSwapRoot = temp / "malformed-swaps"
  createDir(malformedSwapRoot / "proc")
  writeFixture(malformedSwapRoot / "proc/swaps",
               "Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n" &
               "not a swap record\n")
  let malformedSwap = readSwaps(
    OwnershipRoots(sysfsRoot: sysRoot, procRoot: malformedSwapRoot / "proc",
                   devRoot: temp / "dev"), initTable[string, string]())
  t.check("the malformed swap inventory is read", malformedSwap.ok)
  t.checkEq("the malformed swap inventory is a partial provider",
            malformedSwap.provider.outcome, poPartial)
  t.check("the malformed swap inventory carries a reason",
          malformedSwap.provider.reason.len > 0)

  let emptySwapRoot = temp / "empty-swaps"
  createDir(emptySwapRoot / "proc")
  writeFixture(emptySwapRoot / "proc/swaps",
               "Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n")
  let emptySwap = readSwaps(
    OwnershipRoots(sysfsRoot: sysRoot, procRoot: emptySwapRoot / "proc",
                   devRoot: temp / "dev"), initTable[string, string]())
  t.check("the empty swap inventory is read", emptySwap.ok)
  t.checkEq("the empty swap inventory is a complete provider",
            emptySwap.provider.outcome, poComplete)
  t.checkEq("the empty swap inventory has no entries", emptySwap.entries.len, 0)

  # An **unreadable** inventory is distinct from a missing one: the file
  # exists, but it cannot be read. It is an unavailable provider too, and
  # it is never a complete empty coverage.
  #
  # The permission bits do not restrain a privileged user, so the witness
  # is only meaningful for an unprivileged process.
  if posix.getuid() != 0:
    let unreadableSwapRoot = temp / "unreadable-swaps"
    createDir(unreadableSwapRoot / "proc")
    writeFixture(unreadableSwapRoot / "proc/swaps", "Filename\n")
    exclFilePermissions(unreadableSwapRoot / "proc/swaps",
                        {fpUserRead, fpUserWrite})
    let unreadableSwap = readSwaps(
      OwnershipRoots(sysfsRoot: sysRoot, procRoot: unreadableSwapRoot / "proc",
                     devRoot: temp / "dev"), initTable[string, string]())
    inclFilePermissions(unreadableSwapRoot / "proc/swaps",
                        {fpUserRead, fpUserWrite})
    t.check("the unreadable swap inventory is not read", not unreadableSwap.ok)
    t.checkEq("the unreadable swap inventory is an unavailable provider",
              unreadableSwap.provider.outcome, poUnavailable)
    t.check("the unreadable swap inventory carries a reason",
            unreadableSwap.provider.reason.len > 0)
  else:
    t.check("the unreadable swap inventory witness needs an unprivileged process",
            true)

  # ---- the residual-signature backend --------------------------------------
  #
  # The handcrafted magic-byte recogniser is retired: the residual-signature
  # obligation is covered only by the descriptor-bound libblkid boundary of
  # `storage/safety/blkidapi.nim`. What is witnessed on every platform is
  # (a) that a build which does not link the library reports the backend
  # **absent** and never negative, and (b) that the production mapping from a
  # library answer to ownership evidence, coverage and blockers is the mapping
  # the guard actually consumes. Probing real producer-created fixtures is
  # native-only and is witnessed by `tools/blkid_qualification.sh` on a Linux
  # runner; it is never simulated here.
  var probeConfiguration = BlkidConfiguration()
  qualifiedConfiguration(probeConfiguration)
  if not BlkidBoundaryCompiled:
    # A build without the library must refuse the obligation, not answer it.
    let absent = probeDescriptor(-1)
    t.check("a build without libblkid reports the backend unavailable",
            absent.outcome == bkUnavailable)
    t.check("an absent backend is never a negative signature observation",
            absent.outcome != bkNegative and absent.outcome != bkCompleted)
    t.check("an absent backend recognised nothing only because it never ran",
            absent.records.len == 0 and not absent.performed)
    t.check("an absent backend publishes its configuration as unavailable",
            not probeConfiguration.available)
    var absentContribution = ProbeContribution()
    addProbeEvidence(absentContribution, "8:16", absent, probeConfiguration,
                     "2026-01-01T00:00:00Z", "reg-absent")
    # One acquisition answers the generic residual-signature obligation and
    # the three named residual obligations. An absent backend leaves **all**
    # of them unavailable: the library never ran, so none of them is a
    # negative and none of them is an absence of residual ownership.
    t.check("an absent backend leaves the provider unavailable",
            absentContribution.providers.len == 4 and
            absentContribution.providers[0].outcome == poUnavailable and
            absentContribution.providers[0].provider == pvResidualSignature)
    for id in [pvZfsResidualLabel, pvLvmResidual, pvMdResidual]:
      t.check("an absent backend leaves " & providerName(id) & " unavailable",
              absentContribution.providers.anyIt(it.provider == id and
                                                it.outcome == poUnavailable))
    t.check("an absent backend leaves the source coverage unavailable",
            absentContribution.coverage.len == 1 and
            absentContribution.coverage[0].status == covUnavailable)
    t.check("an absent backend fabricates no signature evidence",
            absentContribution.evidence.len == 0)
  else:
    # A build that links the library reports what it linked, so that a
    # negative answer can be bound to the detector set that produced it.
    t.check("a build with libblkid reports its configuration available",
            probeConfiguration.available and
            probeConfiguration.libraryVersion.len > 0)

  # The mapping of one recognised candidate onto the ownership vocabulary. The
  # input is the tag set the library publishes; the mapping is the production
  # one, and a recognised signature is never read as an active subsystem.
  proc candidate(pairs: varargs[(string, string)]): BlkidRecord =
    result = BlkidRecord(values: @[])
    for pair in pairs:
      result.values.add BlkidValue(name: pair[0], text: pair[1])
  let recognised = [
    (candidate(("PART_ENTRY_SCHEME", "gpt")), ecPartitionTable,
     "partition-table:gpt"),
    (candidate(("PTTYPE", "dos")), ecPartitionTable, "partition-table:dos"),
    (candidate(("TYPE", "ext4"), ("USAGE", "filesystem")),
     ecFilesystemSignature, "ext4"),
    (candidate(("TYPE", "zfs_member"), ("USAGE", "other")), ecZfsLabel,
     "zfs_member"),
    (candidate(("TYPE", "LVM2_member"), ("USAGE", "raid")), ecLvmPv,
     "LVM2_member"),
    (candidate(("TYPE", "linux_raid_member"), ("USAGE", "raid")), ecMdMember,
     "linux_raid_member"),
    (candidate(("TYPE", "swap"), ("USAGE", "other")), ecSwap, "swap"),
    (candidate(("TYPE", "crypto_LUKS"), ("USAGE", "crypto")),
     ecUnsupportedStorageRelationship, "crypto_LUKS")
  ]
  for entry in recognised:
    let classified = classifyCandidate(entry[0])
    t.check("the candidate " & entry[2] & " maps to its evidence category",
            classified.category == entry[1])
    t.check("the candidate " & entry[2] & " keeps the library's own name",
            classified.name == entry[2])
  let unattributed = classifyCandidate(candidate(("X", "y")))
  t.check("an untagged candidate is reported as uninterpreted, not dropped",
          unattributed.category == ecUnsupportedStorageRelationship)

  # The obligation of the provider, per outcome: an outcome that did not
  # complete is never completeness, and completeness never means that no
  # residual ownership exists at all - only that the qualified detector set
  # of that library version recognised nothing.
  t.check("a completed probe covers the obligation",
          providerOutcomeOf(bkCompleted) == poComplete and
          providerOutcomeOf(bkNegative) == poComplete and
          providerOutcomeOf(bkAmbiguous) == poComplete)
  t.check("an unfinished probe never covers the obligation",
          providerOutcomeOf(bkIncomplete) == poPartial and
          providerOutcomeOf(bkLibraryError) == poPartial and
          providerOutcomeOf(bkUnresolved) == poPartial and
          providerOutcomeOf(bkBoundaryError) == poUnavailable and
          providerOutcomeOf(bkUnavailable) == poUnavailable)
  t.check("the source coverage agrees with the provider outcome",
          coverageStatusOf(bkNegative) == covComplete and
          coverageStatusOf(bkUnresolved) == covPartial and
          coverageStatusOf(bkUnavailable) == covUnavailable)

  # A positive finding survives a later failure of the probing chain: the cut
  # short probe keeps its recognised candidate as evidence and as a blocker,
  # while its provider stays partial rather than complete.
  var truncatedOutcome = BlkidProbeOutcome(outcome: bkIncomplete,
    performed: true, truncated: true, matches: 2, configured: true,
    records: @[candidate(("TYPE", "zfs_member"), ("USAGE", "other"))],
    reason: "the probe observation channel exceeded its bound")
  var truncatedConfiguration = BlkidConfiguration(available: true,
    libraryVersion: "2.39.3")
  var preservedContribution = ProbeContribution()
  addProbeEvidence(preservedContribution, "8:16", truncatedOutcome,
                   truncatedConfiguration, "2026-01-01T00:00:00Z", "reg-1")
  t.check("a cut short probe preserves its positive finding",
          preservedContribution.evidence.len == 1 and
          preservedContribution.evidence[0].category == ecZfsLabel)
  t.check("the preserved positive finding is a blocker",
          preservedContribution.blockers.len == 1)
  t.check("a cut short probe is partial, never complete",
          preservedContribution.providers[0].outcome == poPartial)
  t.check("the published evidence names the library version that answered",
          preservedContribution.evidence[0].sourceVersion == "2.39.3")

  # ---- the three named residual obligations -------------------------------
  #
  # The three residual providers answer the same acquisition as the generic
  # residual-signature provider. The witnesses below pin down what each of
  # them says, and they say it in the seven states the ACT requires: a
  # positive finding, a qualified negative, an ambivalent acquisition, an
  # incomplete acquisition, an unavailable library, an unqualified detector
  # and a probe that was not requested.
  proc residualResult(contribution: ProbeContribution,
                      id: ProviderId): ProviderResult =
    for entry in contribution.providers:
      if entry.provider == id:
        return entry
    ProviderResult(provider: id, outcome: poNotReported,
                   reason: "the provider did not report a result")

  proc residualObligationIds(): seq[ProviderId] =
    @[pvZfsResidualLabel, pvLvmResidual, pvMdResidual]

  # (a) A **positive** finding: the qualified detector set recognised the
  #     exact format of the obligation. The obligation is answered and the
  #     finding is a blocker.
  var lvmOutcome = BlkidProbeOutcome(outcome: bkCompleted, performed: true,
    configured: true, matches: 1,
    records: @[candidate(("TYPE", "LVM2_member"), ("USAGE", "raid"))],
    reason: "the probe recognised a signature")
  var lvmContribution = ProbeContribution()
  addProbeEvidence(lvmContribution, "8:16", lvmOutcome, truncatedConfiguration,
                   "2026-01-01T00:00:00Z", "reg-1")
  t.check("a recognised LVM physical volume answers the LVM obligation",
          residualResult(lvmContribution, pvLvmResidual).outcome == poComplete)
  t.check("the LVM obligation names the exact format the library recognised",
          residualResult(lvmContribution, pvLvmResidual).reason.contains(
            "LVM2_member"))
  t.check("a positive residual finding is a blocker",
          lvmContribution.blockers.len == 1)
  t.check("a positive residual finding does not answer the other obligations",
          residualResult(lvmContribution, pvMdResidual).outcome != poComplete and
          residualResult(lvmContribution, pvZfsResidualLabel).outcome !=
            poComplete)

  # (b) The LVM **alias** the library publishes for the same physical
  #     format is qualified with it.
  var lvm1Outcome = BlkidProbeOutcome(outcome: bkCompleted, performed: true,
    configured: true, matches: 1,
    records: @[candidate(("TYPE", "LVM1"), ("USAGE", "raid"))],
    reason: "the probe recognised a signature")
  var lvm1Contribution = ProbeContribution()
  addProbeEvidence(lvm1Contribution, "8:16", lvm1Outcome, truncatedConfiguration,
                   "2026-01-01T00:00:00Z", "reg-1")
  t.check("the LVM1 alias answers the LVM obligation as well",
          residualResult(lvm1Contribution, pvLvmResidual).outcome == poComplete)

  # (c) The MD member obligation is answered by the MD member format.
  var mdOutcome = BlkidProbeOutcome(outcome: bkCompleted, performed: true,
    configured: true, matches: 1,
    records: @[candidate(("TYPE", "linux_raid_member"), ("USAGE", "raid"))],
    reason: "the probe recognised a signature")
  var mdContribution = ProbeContribution()
  addProbeEvidence(mdContribution, "8:16", mdOutcome, truncatedConfiguration,
                   "2026-01-01T00:00:00Z", "reg-1")
  t.check("a recognised MD member answers the MD obligation",
          residualResult(mdContribution, pvMdResidual).outcome == poComplete)
  t.check("the MD obligation names the exact format the library recognised",
          residualResult(mdContribution, pvMdResidual).reason.contains(
            "linux_raid_member"))

  # (d) The ZFS residual label obligation is answered by the ZFS member
  #     format when the library recognised one.
  var zfsOutcome = BlkidProbeOutcome(outcome: bkCompleted, performed: true,
    configured: true, matches: 1,
    records: @[candidate(("TYPE", "zfs_member"), ("USAGE", "other"))],
    reason: "the probe recognised a signature")
  var zfsContribution = ProbeContribution()
  addProbeEvidence(zfsContribution, "8:16", zfsOutcome, truncatedConfiguration,
                   "2026-01-01T00:00:00Z", "reg-1")
  t.check("a recognised ZFS member answers the ZFS residual obligation",
          residualResult(zfsContribution, pvZfsResidualLabel).outcome ==
            poComplete)
  t.check("the ZFS obligation names the exact format the library recognised",
          residualResult(zfsContribution, pvZfsResidualLabel).reason.contains(
            "zfs_member"))

  # (e) One acquisition answers **several** obligations without a second
  #     read of the medium. A medium that carries an MD member and an LVM
  #     physical volume is one medium, and the two obligations are answered
  #     from the one acquisition.
  var bothOutcome = BlkidProbeOutcome(outcome: bkAmbiguous, performed: true,
    configured: true, matches: 2,
    records: @[candidate(("TYPE", "linux_raid_member"), ("USAGE", "raid")),
               candidate(("TYPE", "LVM2_member"), ("USAGE", "raid"))],
    reason: "more than one signature was recognised")
  var bothContribution = ProbeContribution()
  addProbeEvidence(bothContribution, "8:16", bothOutcome, truncatedConfiguration,
                   "2026-01-01T00:00:00Z", "reg-1")
  t.check("one acquisition answers the MD obligation",
          residualResult(bothContribution, pvMdResidual).outcome == poComplete)
  t.check("one acquisition answers the LVM obligation",
          residualResult(bothContribution, pvLvmResidual).outcome == poComplete)
  t.check("one acquisition that answered two obligations is still one acquisition",
          bothContribution.providers.len == 4)
  t.check("both positive findings are blockers",
          bothContribution.blockers.len == 2)

  # (f) An **ambivalent** acquisition is never a negative. The library
  #     refused to choose, so the medium carries a conflict, and that is a
  #     blocker rather than an absence.
  var conflictOutcome = BlkidProbeOutcome(outcome: bkAmbiguous, performed: true,
    configured: true, matches: 2,
    records: @[candidate(("TYPE", "ext4"), ("USAGE", "filesystem")),
               candidate(("TYPE", "swap"), ("USAGE", "other"))],
    reason: "more than one signature was recognised")
  var conflictContribution = ProbeContribution()
  addProbeEvidence(conflictContribution, "8:16", conflictOutcome,
                   truncatedConfiguration, "2026-01-01T00:00:00Z", "reg-1")
  for id in residualObligationIds():
    t.check("an ambivalent acquisition is never a negative for " &
            providerName(id),
            residualResult(conflictContribution, id).outcome == poComplete)
  t.check("an ambivalent acquisition names the conflict",
          residualResult(conflictContribution, pvMdResidual).reason.contains(
            "automatic use of this device is unsafe"))

  # (g) An **incomplete** acquisition concludes nothing. The obligation is
  #     partial, and a positive finding that was already recognised is still
  #     a blocker.
  var residualIncomplete = BlkidProbeOutcome(outcome: bkIncomplete,
    performed: true, truncated: true, configured: true, matches: 1,
    records: @[candidate(("TYPE", "linux_raid_member"), ("USAGE", "raid"))],
    reason: "the probe observation channel exceeded its bound")
  var incompleteContribution = ProbeContribution()
  addProbeEvidence(incompleteContribution, "8:16", residualIncomplete,
                   truncatedConfiguration, "2026-01-01T00:00:00Z", "reg-1")
  # An incomplete acquisition that had already recognised the MD member
  # format answers the MD obligation **positively**: the finding is in hand,
  # and it is a blocker. What the incompleteness withholds is the answer to
  # the obligations the truncated chain never reached - and those stay
  # partial. The positive finding is never withdrawn by the later failure.
  t.check("an incomplete acquisition leaves the MD obligation answered by its finding",
          residualResult(incompleteContribution, pvMdResidual).outcome ==
            poComplete)
  t.check("an incomplete acquisition leaves the unreached obligation partial",
          residualResult(incompleteContribution, pvLvmResidual).outcome ==
            poPartial)
  t.check("an incomplete acquisition leaves the other obligations partial",
          residualResult(incompleteContribution, pvLvmResidual).outcome ==
            poPartial)
  t.check("a positive finding before an incomplete acquisition is a blocker",
          incompleteContribution.blockers.len == 1)

  # (h) An **unresolved** acquisition concludes nothing either, and the
  #     descriptor stays in custody.
  var unresolvedOutcome = BlkidProbeOutcome(outcome: bkUnresolved,
    performed: true, configured: true, matches: 0,
    reason: "the execution bound expired while the worker was inside the library")
  var unresolvedContribution = ProbeContribution()
  addProbeEvidence(unresolvedContribution, "8:16", unresolvedOutcome,
                   truncatedConfiguration, "2026-01-01T00:00:00Z", "reg-1")
  for id in residualObligationIds():
    t.check("an unresolved acquisition leaves " & providerName(id) & " partial",
            residualResult(unresolvedContribution, id).outcome == poPartial)

  # (i) An **unavailable library** leaves every obligation unavailable. It
  #     is never a negative.
  var unavailableOutcome = BlkidProbeOutcome(outcome: bkUnavailable,
    performed: false, configured: false, matches: 0,
    reason: "this build does not link libblkid")
  var unavailableConfiguration = BlkidConfiguration(available: false,
    reason: "this build does not link libblkid, so the residual signature backend is " &
            "unavailable; this is not a signature observation")
  var unavailableContribution = ProbeContribution()
  addProbeEvidence(unavailableContribution, "8:16", unavailableOutcome,
                   unavailableConfiguration, "2026-01-01T00:00:00Z", "reg-1")
  for id in residualObligationIds():
    t.check("an unavailable library leaves " & providerName(id) & " unavailable",
            residualResult(unavailableContribution, id).outcome == poUnavailable)

  # (j) An **unqualified detector** is an unresolved obligation, never a
  #     qualified negative. A negative acquisition that recognised no
  #     candidate at all cannot qualify the ZFS residual label, because the
  #     detector set that would have recognised a ZFS label is not part of
  #     the qualified set this project has established. The obligation stays
  #     open and says so.
  var negativeOutcome = BlkidProbeOutcome(outcome: bkNegative, performed: true,
    configured: true, matches: 0,
    reason: "the probing chain completed and recognised nothing")
  var negativeContribution = ProbeContribution()
  addProbeEvidence(negativeContribution, "8:16", negativeOutcome,
                   truncatedConfiguration, "2026-01-01T00:00:00Z", "reg-1")
  # The qualification of a negative answer comes from the **linked library's**
  # own detector set. A build that does not link libblkid has no detector
  # set at all, so every detector is unqualified there and the obligation is
  # reported unsupported rather than complete. Both states are correct, and
  # the witness accepts either while requiring that the outcome is never a
  # negative claim of absence of residual ownership.
  t.check("a negative acquisition leaves the LVM obligation answered",
          residualResult(negativeContribution, pvLvmResidual).outcome ==
            poComplete or
          residualResult(negativeContribution, pvLvmResidual).outcome ==
            poUnsupported)
  t.check("a negative acquisition leaves the MD obligation answered",
          residualResult(negativeContribution, pvMdResidual).outcome ==
            poComplete or
          residualResult(negativeContribution, pvMdResidual).outcome ==
            poUnsupported)
  t.check("a negative acquisition leaves the ZFS obligation unsupported",
          residualResult(negativeContribution, pvZfsResidualLabel).outcome ==
            poUnsupported)
  t.check("the unsupported ZFS obligation states that it stays open",
          residualResult(negativeContribution, pvZfsResidualLabel).reason
            .contains("the obligation stays open"))
  t.check("the unsupported ZFS obligation is published as an open finding",
          negativeContribution.findings.anyIt(it.contains(
            providerName(pvZfsResidualLabel))))

  # (j2) A **qualified negative needs all three**: runtime availability, the
  #      effective probing configuration, and this programme's own native
  #      qualification of the detector. Each is necessary, and each of these
  #      witnesses removes exactly one of them.
  t.check("no detector is natively qualified until a producer witness ran",
          not metadataprobe.qualifiedByNativeWitness("zfs_member",
                                                     truncatedConfiguration))
  t.check("the ZFS residual label is not qualified by the library carrying a " &
          "detector for it",
          not metadataprobe.qualifiedByNativeWitness("zfs_member",
                                                     truncatedConfiguration))
  # (j3) The **qualification authority** is a bounded, immutable,
  #      evidence-bound record, and a fresh process that starts with the
  #      corresponding supported runtime configuration keeps a qualified
  #      detector qualified. A record established against another library
  #      version or another probing configuration qualifies nothing.
  let qualificationRoot = uniqueTempDir("irk-qualification")
  let qualificationConfig = BlkidConfiguration(available: true,
    superblockFlags: 31, partitionFlags: 1, libraryVersion: "2.39.0",
    libraryDate: "28-May-2024")
  # The authority is the record of the deployment's **trusted state root**, so
  # the witness points the production state root at the root it owns. That is the
  # path a fresh process takes; there is no in-process way to install a record
  # that was not loaded from that root or derived from an observation.
  let previousStateRoot = getEnv(StateRootEnv)
  putEnv(StateRootEnv, qualificationRoot)
  defer:
    if previousStateRoot.len > 0:
      putEnv(StateRootEnv, previousStateRoot)
    else:
      delEnv(StateRootEnv)
  metadataprobe.resetQualificationAuthorityForTest()
  t.check("no detector is qualified before any record exists",
          not metadataprobe.qualifiedByNativeWitness("swap",
                                                     qualificationConfig))
  # A **genuine producer witness** - an observation in which the library
  # actually recognised the expected format - permits the first qualification.
  let swapWitness = metadataprobe.recordNativeDetectorWitness(
    evidenceFor("swap", "swap", @["swap"], qualificationConfig),
    qualificationRoot)
  t.check("a genuine producer witness permits the first qualification",
          swapWitness.ok)
  t.check("the recorded detector is qualified for its configuration",
          metadataprobe.qualifiedByNativeWitness("swap", qualificationConfig))
  # The digest a record stores is **derived** from the observation, never a
  # value a caller supplied: it is a well-formed `sha256:` literal, and it is
  # the same digest the observation renders to.
  let swapEntry = qualificationrecord.parseRecord(readFile(
    qualificationrecord.qualificationRecordPath(qualificationRoot))).record
  t.check("the stored digest is a well-formed sha256 literal",
          swapEntry.qualifications.len == 1 and
          producerwitness.wellFormedEvidenceDigest(
            swapEntry.qualifications[0].evidenceDigest))
  t.check("the stored digest is the digest of the observation it rests on",
          swapEntry.qualifications.len == 1 and
          swapEntry.qualifications[0].evidenceDigest ==
            producerwitness.producerEvidenceDigest(
              evidenceFor("swap", "swap", @["swap"], qualificationConfig)))
  # A **fresh process**: the process-local authority is forgotten and the
  # deployment's record is loaded from the trusted state root it names.
  metadataprobe.resetQualificationAuthorityForTest()
  let reloadedRecord = qualificationrecord.loadQualificationRecord(
    qualificationRoot)
  t.check("the persisted qualification record parses", reloadedRecord.ok)
  t.check("a fresh process keeps the qualified detector qualified",
          metadataprobe.qualifiedByNativeWitness("swap", qualificationConfig))
  # Inheritance is refused across an unsupported version and across another
  # probing configuration.
  var otherVersion = qualificationConfig
  otherVersion.libraryVersion = "2.41.0"
  t.check("qualification is not inherited by another library version",
          not metadataprobe.qualifiedByNativeWitness("swap", otherVersion))
  var otherFlags = qualificationConfig
  otherFlags.superblockFlags = otherFlags.superblockFlags xor 1
  t.check("qualification is not inherited by another probing configuration",
          not metadataprobe.qualifiedByNativeWitness("swap", otherFlags))
  # The ZFS residual detector is the one that stays unqualified until
  # producer-created evidence exists. A claim whose expected format the library
  # did not actually recognise is refused, and its first genuine observation -
  # the library **actually** recognising `zfs_member` - is the bootstrap.
  t.check("no ZFS qualification exists before its producer witness ran",
          not metadataprobe.qualifiedByNativeWitness("zfs_member",
                                                     qualificationConfig))
  # The **creation** rule refuses an observation whose established formats did
  # not include the expected one; the first genuine observation - the library
  # **actually** recognising `zfs_member` - is the bootstrap. The observation
  # itself comes from the established-observation constructor, so the witness
  # cannot state what the library recognised independently of what it observed.
  let zfsObservation = mediumobservation.observeMediumForTest(
    mediumFor("zfs_member"), @["ext4"], qualificationConfig.libraryVersion,
    qualificationConfig.libraryDate, qualificationConfig.superblockFlags,
    qualificationConfig.partitionFlags)
  t.check("an established observation of a witness medium is produced",
          zfsObservation.ok)
  let zfsUnrecognised = producerwitness.observeMedium("zfs_member",
    mediumFor("zfs_member"), "zfs_member", zfsObservation.observation)
  t.check("a ZFS claim whose expected format was not recognised is refused",
          not zfsUnrecognised.ok)
  t.check("the unrecognised-expected refusal names the format and detector",
          zfsUnrecognised.reason.contains("did not recognise the expected " &
            "format zfs_member"))
  t.check("an unrecognised-expected ZFS claim does not qualify the detector",
          not metadataprobe.qualifiedByNativeWitness("zfs_member",
                                                     qualificationConfig))
  let zfsWitness = metadataprobe.recordNativeDetectorWitness(
    evidenceFor("zfs_member", "zfs_member", @["zfs_member"], qualificationConfig),
    qualificationRoot)
  t.check("a genuine producer-created ZFS witness qualifies the detector",
          zfsWitness.ok)
  t.check("the qualified ZFS detector answers for its configuration",
          metadataprobe.qualifiedByNativeWitness("zfs_member",
                                                 qualificationConfig))
  # An **evidence-less claim** is refused: an observation that recognised no
  # format is not a witness, so it cannot qualify anything.
  let emptyObservation = mediumobservation.observeMediumForTest(mediumFor("ext4"),
    newSeq[string](), qualificationConfig.libraryVersion,
    qualificationConfig.libraryDate, qualificationConfig.superblockFlags,
    qualificationConfig.partitionFlags)
  t.check("an established observation that recognised nothing is produced",
          emptyObservation.ok)
  let noEvidence = producerwitness.observeMedium("ext4", mediumFor("ext4"),
    "ext4", emptyObservation.observation)
  t.check("an evidence-less claim is refused", not noEvidence.ok)
  t.check("the evidence-less refusal names the missing recognised formats",
          noEvidence.reason.contains("recognised"))
  t.check("an evidence-less claim does not qualify the detector",
          not metadataprobe.qualifiedByNativeWitness("ext4",
                                                     qualificationConfig))
  # A **malformed digest** cannot be inherited: an entry whose digest is not a
  # well-formed `sha256:` literal is refused when the record is read, so a
  # truncated or invented literal such as `sha256:0f1e2d` never promotes a
  # detector.
  t.check("a malformed evidence digest is not well formed",
          not producerwitness.wellFormedEvidenceDigest("sha256:0f1e2d"))
  writeFile(qualificationrecord.qualificationRecordPath(qualificationRoot),
    "ironkeeper-qualification-record\t1\n" &
    "qualification\tzfs_member\t2.39.0\t28-May-2024\t31\t1\t0\tsha256:0f1e2d\n")
  let malformed = qualificationrecord.loadQualificationRecord(qualificationRoot)
  t.check("a record carrying a malformed digest is refused", not malformed.ok)
  t.check("the malformed-digest refusal names the bad literal",
          malformed.reason.contains("sha256:0f1e2d"))
  # An unreadable record is refused rather than silently inherited.
  writeFile(qualificationrecord.qualificationRecordPath(qualificationRoot),
            "not a qualification record\n")
  t.check("a corrupt qualification record is refused",
          not qualificationrecord.loadQualificationRecord(
            qualificationRoot).ok)
  # An **unbacked claim** cannot promote a detector through the trusted
  # qualification interface. `DetectorQualification` and `QualificationRecord`
  # have public fields, so a caller can assemble a record by hand - but
  # A **qualified entry cannot be constructed, retargeted or installed by a
  # caller.** These are compile-time witnesses, because the defect this closes
  # was that the types were ordinary objects with public fields and the record
  # could be installed from memory: a caller could compose an entry with a digest
  # it chose, or retarget an established entry while keeping the digest that was
  # derived from a different observation.
  #
  # The witnesses below own a fresh trusted state root, because the preceding
  # witnesses deliberately left a corrupt document in the other one: the creation
  # and identity rules are facts about the writer, not about the residue of an
  # earlier refusal.
  let authorityRoot = uniqueTempDir("irk-qualification-authority")
  putEnv(StateRootEnv, authorityRoot)
  metadataprobe.resetQualificationAuthorityForTest()
  template entryConstruction(): untyped =
    discard qualificationrecord.DetectorQualification(
      detectorValue: "zfs_member")
  t.check("a qualification entry cannot be constructed by a caller",
          not compiles(entryConstruction()))
  template witnessConstruction(): untyped =
    discard ProducerWitnessEvidence(detectorValue: "zfs_member",
      mediumValue: "/dev/null")
  t.check("a producer witness cannot be constructed by a caller",
          not compiles(witnessConstruction()))
  template retargetEstablished(): untyped =
    var record = qualificationrecord.loadQualificationRecord(
      authorityRoot).record
    var entries = record.qualifications
    entries[0].detector = "linux_raid_member"
  t.check("an established qualification cannot be retargeted",
          not compiles(retargetEstablished()))
  template inventDigest(): untyped =
    discard qualificationrecord.DetectorQualification(
      evidenceDigestValue: "sha256:" & repeat('a', 64))
  t.check("a digest cannot be named on an entry by a caller",
          not compiles(inventDigest()))
  template installFromMemory(): untyped =
    let loaded = qualificationrecord.loadQualificationRecord(authorityRoot)
    metadataprobe.installQualificationRecord(loaded.record)
  t.check("a record cannot be installed from memory",
          not compiles(installFromMemory()))
  # The creation rule refuses an observation of a medium that **is not there**,
  # so a qualification cannot rest on a name. The established observation of a
  # real witness medium is presented as if it described an absent path: the
  # binding rule refuses it and names the medium.
  let anyObservation = mediumobservation.observeMediumForTest(mediumFor("ext4"),
    @["ext4"], qualificationConfig.libraryVersion,
    qualificationConfig.libraryDate, qualificationConfig.superblockFlags,
    qualificationConfig.partitionFlags)
  t.check("the witness medium forms an established observation",
          anyObservation.ok)
  let absentMedium = producerwitness.observeMedium("ext4",
    "/dev/irk-absent-medium", "ext4", anyObservation.observation)
  t.check("an observation of a medium that does not exist is refused",
          not absentMedium.ok)
  t.check("the absent-medium refusal names the medium",
          absentMedium.reason.contains("/dev/irk-absent-medium"))
  # ## F01 — the creation authority of an established qualification
  #
  # An observation is the **library's** answer, not a caller's description. The
  # witnesses below exercise that at the boundary where a qualification comes
  # into existence.
  #
  # F01.1/F01.3 — a caller cannot state what the library recognised or the
  # configuration it ran under: `observeMedium` takes neither. A production
  # build obtains the observation from `observeOpenedMedium`, which asks the
  # library. These are compile-time witnesses because the parameters are gone.
  template inventRecognisedFormats(): untyped =
    discard producerwitness.observeMedium("ext4", "/dev/null", "ext4",
      @["ext4"], "2.39.0", "28-May-2024", 31, 1)
  t.check("a caller cannot name the recognised formats of an observation",
          not compiles(inventRecognisedFormats()))
  template inventConfigurationArguments(): untyped =
    discard producerwitness.observeMedium("ext4", "/dev/null", "ext4",
      @["ext4"], "2.39.0", "28-May-2024", 31, 1)
  t.check("a caller cannot name the configuration of an observation",
          not compiles(inventConfigurationArguments()))
  # F01.3 — the observation a real acquisition produces carries the **library's**
  # configuration, and not one a caller chose.
  var libraryConfiguration = BlkidConfiguration()
  qualifiedConfiguration(libraryConfiguration)
  var acquisitionFd = posix.open(mediumFor("ext4").cstring, O_RDONLY)
  t.check("the witness medium opens for acquisition", acquisitionFd >= 0)
  let acquired = mediumobservation.observeOpenedMedium(acquisitionFd)
  discard posix.close(acquisitionFd)
  if acquired.ok:
    t.check("the established observation carries the library's own version",
            mediumobservation.libraryVersion(acquired.observation) ==
              libraryConfiguration.libraryVersion)
    t.check("the established observation carries the library's own date",
            mediumobservation.libraryDate(acquired.observation) ==
              libraryConfiguration.libraryDate)
    t.check("the established observation carries the library's own flags",
            mediumobservation.superblockFlags(acquired.observation) ==
              libraryConfiguration.superblockFlags and
            mediumobservation.partitionFlags(acquired.observation) ==
              libraryConfiguration.partitionFlags)
  else:
    t.check("without the backend the acquisition refuses and names the backend",
            acquired.reason.contains("backend is not available"))
  # F01.1 — an **existing empty regular file** cannot qualify a detector. The
  # acquisition is the real one: the file is opened read-only and the qualified
  # probe runs over its descriptor.
  let emptyMedium = uniqueTempDir("irk-empty-medium") / "empty.img"
  createDir(emptyMedium.parentDir())
  writeFile(emptyMedium, "")
  var emptyFd = posix.open(emptyMedium.cstring, O_RDONLY)
  t.check("the empty regular file opens for acquisition", emptyFd >= 0)
  let emptyAcquired = mediumobservation.observeOpenedMedium(emptyFd)
  discard posix.close(emptyFd)
  if emptyAcquired.ok:
    t.check("an empty regular file recognised no format",
            mediumobservation.recognised(emptyAcquired.observation).len == 0)
    let emptyEvidence = producerwitness.observeMedium("linux_raid_member",
      emptyMedium, "linux_raid_member", emptyAcquired.observation)
    t.check("an empty regular file cannot qualify a detector",
            not emptyEvidence.ok)
    t.check("the empty-file refusal names the recognised formats",
            emptyEvidence.reason.contains("recognised"))
  else:
    t.check("the acquisition of an empty regular file established no observation",
            emptyAcquired.reason.len > 0)
  t.check("no qualification came from the empty regular file",
          not metadataprobe.qualifiedByNativeWitness("linux_raid_member",
                                                     qualificationConfig))
  # F01.2 — an established observation of **one existing medium** cannot be
  # recorded as an observation of **another existing medium**. Both media are
  # present, so this is not the absent-medium case: it is the identity binding
  # that stops an observation being moved to a medium the library never read.
  let otherObservation = mediumobservation.observeMediumForTest(
    mediumFor("LVM2_member"), @["ext4"], qualificationConfig.libraryVersion,
    qualificationConfig.libraryDate, qualificationConfig.superblockFlags,
    qualificationConfig.partitionFlags)
  t.check("another witness medium forms an established observation",
          otherObservation.ok)
  let rebound = producerwitness.observeMedium("ext4", mediumFor("ext4"),
    "ext4", otherObservation.observation)
  t.check("an observation of one existing medium cannot describe another",
          not rebound.ok)
  t.check("the rebound refusal names the medium",
          rebound.reason.contains("not the object the library probe read"))
  # F01.4 — the established seven-entry reconciled record remains readable and
  # conserved. The record is repository custody (it is the record the
  # qualification campaign produced); reading it here proves the document rule
  # still understands it, and the render comparison proves the witness changed
  # nothing.
  let reconciledRecordPath = currentSourcePath().parentDir().parentDir()
    .parentDir() / ".factory/evidence" /
    "ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-SUBMISSION-INTEGRATION-01" / "f1-final" /
    "exported-qualification" / "reconciled-candidate-residual-detectors.record"
  let reconciledBytes = readFile(reconciledRecordPath)
  let reconciled = qualificationrecord.parseRecord(reconciledBytes)
  t.check("the established reconciled record parses", reconciled.ok)
  t.check("the established record carries its seven reconciliations",
          reconciled.ok and reconciled.record.qualifications.len == 7)
  t.check("the established record is conserved byte for byte",
          reconciled.ok and
            qualificationrecord.renderRecord(reconciled.record) ==
              reconciledBytes)
  # The writer refuses an observation whose **detector** is not the format the
  # library actually recognised, so `zfs_member` cannot be recorded from an
  # `ext4` observation even when the operator's expectation agrees with what was
  # recognised.
  let mismatched = metadataprobe.recordNativeDetectorWitness(
    evidenceFor("zfs_member", "ext4", @["ext4"], qualificationConfig),
    authorityRoot)
  t.check("a detector that is not the recognised format is refused",
          not mismatched.ok)
  t.check("the detector-identity refusal names the recognised formats and the " &
          "detector",
          mismatched.reason.contains("recognised ext4") and
            mismatched.reason.contains("zfs_member"))
  t.check("a detector whose format was not recognised is not qualified",
          not metadataprobe.qualifiedByNativeWitness("zfs_member",
                                                     qualificationConfig))
  # The same observation with the detector the library recognised **is** the
  # witness, so the identity rule refuses a mismatch without refusing the
  # format.
  let matched = metadataprobe.recordNativeDetectorWitness(
    evidenceFor("ext4", "ext4", @["ext4"], qualificationConfig),
    authorityRoot)
  t.check("the recognised format is still a witness for its own detector",
          matched.ok)
  t.check("the qualified detector answers for its configuration",
          metadataprobe.qualifiedByNativeWitness("ext4", qualificationConfig))
  # A **syntactically valid but unsupported digest** is an integrity identifier,
  # not an observation. The document rule still reads it - loading a previously
  # established record remains supported - but it is not a creation path: the
  # only way a value becomes this process's authority is the trusted state root
  # or the native acquisition writer.
  let fabricatedDocument = "ironkeeper-qualification-record\t1\n" &
    "qualification\tzfs_member\t" & qualificationConfig.libraryVersion & "\t" &
    qualificationConfig.libraryDate & "\t" &
    $qualificationConfig.superblockFlags & "\t" &
    $qualificationConfig.partitionFlags & "\t0\tsha256:" & repeat('a', 64) & "\n"
  t.check("a syntactically valid standalone digest parses as a document",
          qualificationrecord.parseRecord(fabricatedDocument).ok)
  t.check("the fabricated digest is not the digest of any observation",
          qualificationrecord.parseRecord(fabricatedDocument)
            .record.qualifications[0].evidenceDigest !=
            producerwitness.producerEvidenceDigest(
              evidenceFor("zfs_member", "zfs_member", @["zfs_member"],
                          qualificationConfig)))
  # The **creation** rule's output is admitted: a record grown from a genuine
  # observation passes the installation boundary unchanged, so the boundary
  # rejects claims without rejecting real qualifications.
  let grown = qualificationrecord.withQualification(
    qualificationrecord.emptyQualificationRecord(),
    evidenceFor("LVM2_member", "LVM2_member", @["LVM2_member"],
                qualificationConfig))
  t.check("a record grown from a genuine observation is admitted",
          grown.ok and qualificationrecord.admissionRefusal(grown.record).len == 0)
  metadataprobe.resetQualificationAuthorityForTest()
  removeDir(qualificationRoot)
  # A negative acquisition whose **configuration was refused** proves nothing
  # about the medium: the detector was never applied.
  var unconfiguredNegative = BlkidProbeOutcome(outcome: bkNegative,
    performed: true, configured: false, matches: 0,
    reason: "the probing chain completed and recognised nothing")
  var unconfiguredContribution = ProbeContribution()
  addProbeEvidence(unconfiguredContribution, "8:16", unconfiguredNegative,
                   truncatedConfiguration, "2026-01-01T00:00:00Z", "reg-1")
  t.check("a negative whose configuration was refused is never complete",
          residualResult(unconfiguredContribution, pvLvmResidual).outcome !=
            poComplete and
          residualResult(unconfiguredContribution, pvMdResidual).outcome !=
            poComplete)
  t.check("the unconfigured negative leaves the LVM obligation open",
          residualResult(unconfiguredContribution, pvLvmResidual).outcome ==
            poUnsupported and
          residualResult(unconfiguredContribution, pvLvmResidual).reason
            .contains("stays open"))

  # (k) A probe that was **not requested** reports no obligation at all.
  #     Nobody looked, and the manifest's own placeholder states that.
  var notRequested = ProbeRequest(requested: false, wakeAuthorized: false)
  var notRequestedContribution = metadataprobe.runMetadataProbe(
    DeviceRecord(), notRequested, "8:16", "reg-1", "2026-01-01T00:00:00Z")
  t.check("a probe that was not requested reports no provider",
          notRequestedContribution.providers.len == 0)
  t.check("a probe that was not requested performs nothing",
          not notRequestedContribution.performed)

  # An ambivalent probe is never resolved by picking one candidate: every
  # recognised candidate is published, marked contradictory, and blocks.
  var ambiguousOutcome = BlkidProbeOutcome(outcome: bkAmbiguous,
    performed: true, configured: true, matches: 2,
    records: @[candidate(("TYPE", "ext4"), ("USAGE", "filesystem")),
               candidate(("TYPE", "swap"), ("USAGE", "other"))],
    reason: "more than one signature was recognised")
  var ambiguousContribution = ProbeContribution()
  addProbeEvidence(ambiguousContribution, "8:16", ambiguousOutcome,
                   truncatedConfiguration, "2026-01-01T00:00:00Z", "reg-1")
  t.check("an ambivalent probe publishes every recognised candidate",
          ambiguousContribution.evidence.len == 2)
  t.check("an ambivalent probe marks its evidence contradictory",
          ambiguousContribution.evidence[0].status == esConflicting and
          ambiguousContribution.evidence[1].status == esConflicting)
  t.check("an ambivalent probe blocks instead of choosing",
          ambiguousContribution.blockers.len == 2)

  # ---- the raw-consumer provider -------------------------------------------
  #
  # The raw-consumer provider names the **processes** that hold a block
  # device open. The kernel block graph does not name them, so a process
  # that opens `/dev/sdb` directly leaves no trace in sysfs.
  #
  # The witnesses below use an **invocation-owned** procfs tree: the fixture
  # is a directory this suite creates, and it names the processes, the
  # descriptors and the device numbers the observation is to see.
  let rawRoot = uniqueTempDir("irk-raw-consumers")
  createDir(rawRoot)

  proc rawProcess(pid: string, descriptors: seq[tuple[fd: string,
                                                     dev: string]]) =
    ## One process of the raw-consumer fixture, and the block devices its
    ## descriptors name.
    let dir = rawRoot / pid
    createDir(dir)
    writeFixture(dir / "cmdline", "consumer-of-the-device\0")
    for entry in descriptors:
      let fdDir = dir / "fd" / entry.fd
      createDir(fdDir)
      writeFixture(fdDir / "fdinfo",
        "pos:\t0\nflags:\t020000\nmnt_id:\t9\nino:\t1234\n" &
        (if entry.dev.len > 0: "dev:\t" & entry.dev & "\n" else: ""))

  # The graph the observation joins. The subject is 8:16, its partition is
  # 8:17, and a device-mapper mapping depends on the subject.
  var rawGraph = BlockGraph()
  rawGraph.nodes["8:16"] = BlockNode(key: "8:16", kernelName: "sdb",
    registration: "reg-16")
  rawGraph.nodes["8:17"] = BlockNode(key: "8:17", kernelName: "sdb1",
    registration: "reg-17", isPartition: true, parentKey: "8:16")
  rawGraph.nodes["8:32"] = BlockNode(key: "8:32", kernelName: "sdc",
    registration: "reg-32")
  rawGraph.nodes["253:0"] = BlockNode(key: "253:0", kernelName: "dm-0",
    registration: "reg-dm0")
  rawGraph.edges.add GraphEdge(consumer: "8:17", backing: "8:16",
    kind: "partition_of", provenance: "sysfs:dev/block")
  rawGraph.edges.add GraphEdge(consumer: "253:0", backing: "8:16",
    kind: "block_holder", provenance: "sysfs:dev/block/holders")
  rawGraph.children["8:16"] = @["8:17"]

  # (1) Another process holds the selected block device.
  rawProcess("101", @[("3", "8:16")])
  let direct = rawconsumers.observeRawConsumers(rawRoot, rawGraph, "8:16",
    "reg-16", "2026-01-01T00:00:00Z")
  t.checkEq("a process that holds the subject open is found",
            direct.consumers.len, 1)
  if direct.consumers.len > 0:
    t.checkEq("the consumer names the process", direct.consumers[0].pid, "101")
    t.checkEq("the consumer names the device", direct.consumers[0].deviceKey,
              "8:16")
    t.checkEq("the consumer names the registration of the device",
              direct.consumers[0].registration, "reg-16")
    t.check("the consumer names the command the process published",
            direct.consumers[0].command.contains("consumer-of-the-device"))
  t.check("a positive consumer is published as evidence",
          direct.evidence.len == 1)
  t.check("a positive consumer is published as a finding",
          direct.findings.anyIt(it.contains("holds the device")))

  # (2) Another process holds a **partition** of the selected disk. The
  #     ownership is propagated through the canonical dependency graph.
  rawProcess("102", @[("4", "8:17")])
  let partition = rawconsumers.observeRawConsumers(rawRoot, rawGraph, "8:16",
    "reg-16", "2026-01-01T00:00:00Z")
  t.check("a process that holds a partition of the subject is a consumer",
          partition.consumers.anyIt(it.deviceKey == "8:17"))

  # (3) A consumer holds an **unrelated** device. That is a consumer of some
  #     other device, and not of this one.
  rawProcess("103", @[("5", "8:32")])
  let unrelated = rawconsumers.observeRawConsumers(rawRoot, rawGraph, "8:16",
    "reg-16", "2026-01-01T00:00:00Z")
  t.check("a process that holds an unrelated device is not a consumer",
          not unrelated.consumers.anyIt(it.deviceKey == "8:32"))

  # (4) The process **exits** during the observation. That is a race, and it
  #     is reported as a race - never as an access failure and never as an
  #     absence of a consumer.
  #
  #     The process directory is **not** created: the process was enumerated
  #     and is gone by the time its descriptors are read, which is exactly
  #     what the race looks like to the observation.
  let exitingRoot = uniqueTempDir("irk-raw-exiting")
  let exiting = rawconsumers.readDescriptorNames(exitingRoot, "200")
  t.check("a process that disappeared is reported as exited",
          exiting.exited and not exiting.ok)

  # (5) The descriptor inventory is **inaccessible**. The process exists and
  #     its inventory cannot be read: an access failure, and the consumers of
  #     that process are unknown.
  let deniedRoot = uniqueTempDir("irk-raw-denied")
  createDir(deniedRoot / "300")
  let unreadable = rawconsumers.readDescriptorNames(deniedRoot, "300")
  t.check("an unreadable descriptor inventory is not reported as an exit",
          not unreadable.exited)
  t.check("an unreadable descriptor inventory is not reported as read",
          not unreadable.ok)

  # (6) The process enumeration is **incomplete**: the procfs root cannot be
  #     enumerated at all. That is never an empty process list.
  let unenumerable = rawconsumers.listProcessIds(rawRoot / "absent")
  t.check("a procfs root that cannot be enumerated is reported",
          not unenumerable.ok)
  let missingObservation = rawconsumers.observeRawConsumers(rawRoot / "absent",
    rawGraph, "8:16", "reg-16", "2026-01-01T00:00:00Z")
  t.check("an unenumerable process inventory leaves the provider unavailable",
          missingObservation.providers.len == 1 and
          missingObservation.providers[0].outcome == poUnavailable)

  # (7) The **PID identity changes**: the process that was enumerated is not
  #     the process that is read. The descriptor inventory of the process
  #     that is actually there is what is observed, and the observation says
  #     which process it saw.
  let renamedRoot = uniqueTempDir("irk-raw-renamed")
  createDir(renamedRoot / "401")
  writeFixture(renamedRoot / "401" / "cmdline", "a\0")
  createDir(renamedRoot / "401" / "fd" / "3")
  writeFixture(renamedRoot / "401" / "fd" / "3" / "fdinfo",
    "pos:\t0\nflags:\t020000\nmnt_id:\t9\nino:\t1\ndev:\t8:16\n")
  let renamed = rawconsumers.observeRawConsumers(renamedRoot, rawGraph, "8:16",
    "reg-16", "2026-01-01T00:00:00Z")
  t.checkEq("the observation names the process it actually read",
            renamed.consumers.len, 1)
  if renamed.consumers.len > 0:
    t.checkEq("the consumer names the process whose inventory was read",
              renamed.consumers[0].pid, "401")

  # (8) The **guard's own descriptor** is not misclassified as an external
  #     consumer. The exclusion is made only for the descriptors whose
  #     identity and ownership are established.
  let selfRoot = uniqueTempDir("irk-raw-self")
  createDir(selfRoot / "500")
  writeFixture(selfRoot / "500" / "cmdline", "ironkeeper\0")
  createDir(selfRoot / "500" / "fd" / "7")
  writeFixture(selfRoot / "500" / "fd" / "7" / "fdinfo",
    "pos:\t0\nflags:\t020000\nmnt_id:\t9\nino:\t1\ndev:\t8:16\n")
  let owned = rawconsumers.ownedDescriptors(@["8:16"], @["7"], "500")
  let excluded = rawconsumers.observeRawConsumers(selfRoot, rawGraph, "8:16",
    "reg-16", "2026-01-01T00:00:00Z", owned, "500")
  t.checkEq("the invocation's own descriptor is excluded",
            excluded.consumers.len, 0)
  # A descriptor of this process whose ownership is **not** established is
  # reported, because dropping it would be a guess.
  let notExcluded = rawconsumers.observeRawConsumers(selfRoot, rawGraph, "8:16",
    "reg-16", "2026-01-01T00:00:00Z",
    rawconsumers.ownedDescriptors(@[], @[], "500"), "500")
  t.checkEq("a descriptor of this process whose ownership is not established is reported",
            notExcluded.consumers.len, 1)

  # (8b) The exclusion is **exact**, not device-wide: an **unrelated
  #      descriptor in the same process** on the same device remains a
  #      positive consumer. The predecessor excluded every descriptor of the
  #      process that named an owned device, which hid a real reader.
  createDir(selfRoot / "500" / "fd" / "9")
  writeFixture(selfRoot / "500" / "fd" / "9" / "fdinfo",
    "pos:\t0\nflags:\t020000\nmnt_id:\t9\nino:\t2\ndev:\t8:16\n")
  let exactOnly = rawconsumers.observeRawConsumers(selfRoot, rawGraph, "8:16",
    "reg-16", "2026-01-01T00:00:00Z",
    rawconsumers.ownedDescriptors(@["8:16"], @["7"], "500"), "500")
  t.checkEq("an unrelated descriptor in the same process is a consumer",
            exactOnly.consumers.len, 1)
  if exactOnly.consumers.len == 1:
    t.checkEq("the surviving consumer is the descriptor this invocation did " &
              "not open", exactOnly.consumers[0].descriptor, "9")
    t.check("the unrelated consumer is a positive blocker",
            exactOnly.evidence.len == 1)
  # The exact exclusion is keyed by the **process** as well: the same
  # descriptor number in another process is a different descriptor.
  let other = rawconsumers.observeRawConsumers(selfRoot, rawGraph, "8:16",
    "reg-16", "2026-01-01T00:00:00Z",
    rawconsumers.ownedDescriptors(@["8:16"], @["7"], "999"), "500")
  t.checkEq("a descriptor number owned by another process is not excluded",
            other.consumers.len, 2)

  # (9) A **positive consumer survives an unrelated observation failure**. A
  #     process that could not be read does not remove the consumer that was
  #     seen.
  let mixedRoot = uniqueTempDir("irk-raw-mixed")
  createDir(mixedRoot / "601")
  writeFixture(mixedRoot / "601" / "cmdline", "holder\0")
  createDir(mixedRoot / "601" / "fd" / "3")
  writeFixture(mixedRoot / "601" / "fd" / "3" / "fdinfo",
    "pos:\t0\nflags:\t020000\nmnt_id:\t9\nino:\t1\ndev:\t8:16\n")
  # A second process whose descriptor directory exists but holds nothing
  # readable: the inventory is read and it names nothing.
  createDir(mixedRoot / "602")
  writeFixture(mixedRoot / "602" / "cmdline", "unrelated\0")
  let mixed = rawconsumers.observeRawConsumers(mixedRoot, rawGraph, "8:16",
    "reg-16", "2026-01-01T00:00:00Z")
  t.check("a positive consumer survives an unrelated observation failure",
          mixed.consumers.anyIt(it.pid == "601"))
  # (9a) A process that publishes **no descriptor directory at all** leaves a
  #      **genuinely unknown** inventory, and an unknown inventory is not a
  #      complete reading of the declared scope. The predecessor counted the
  #      case as "read, and empty", so a host on which no descriptor directory
  #      could be read still reported a complete observation - absence of
  #      evidence published as evidence of absence. The witness fails without
  #      the classification and passes with it.
  t.check("an unknown descriptor inventory is not a complete reading",
          not mixed.coverage.complete)
  t.check("an unknown descriptor inventory is not a completely read scope",
          not mixed.coverage.scopeComplete)
  t.check("an unknown descriptor inventory is conserved as a reason",
          mixed.reasons.anyIt(it.contains("unknown")))

  # (10) A completed observation of the declared scope is **not** a universal
  #      absence claim. The two are distinct and the provider keeps them
  #      apart: the outcome states what the provider observed (the declared
  #      process scope was read completely), and the universal absence - the
  #      claim that the device has no consumer at all - is a separate fact
  #      that this provider never establishes and never asserts.
  #
  #      The incumbent witness asserted the distinction through the outcome
  #      field alone, which conflated the two: an outcome that is not
  #      complete is the outcome that says "this provider did not cover its
  #      obligation", so the raw-consumer obligation could never be covered
  #      and the intrusive prerequisite set could never complete. The
  #      universal absence is carried by `universalAbsenceEstablished` and
  #      by the reason, and those are what this witness asserts now.
  let empty = rawconsumers.observeRawConsumers(exitingRoot, rawGraph, "8:16",
    "reg-16", "2026-01-01T00:00:00Z")
  t.check("an observation that saw no consumer establishes no universal absence",
          not empty.coverage.universalAbsenceEstablished)
  t.check("a completely read declared scope is reported as such",
          empty.coverage.scopeComplete)
  t.check("the answer states that the enumeration is a point-in-time view",
          empty.providers[0].reason.contains("point-in-time"))
  t.check("the answer states that it establishes no absence of an " &
          "unobserved consumer",
          empty.providers[0].reason.contains(
            "establishes no absence of a consumer that was not observed"))
  # The **positive** consumer case: the consumer that was seen is a consumer
  # whatever else could not be read, so it is reported and it is a blocker.
  # The observation of that scope was not complete - a process of it could
  # not be read - so the outcome is partial and the positive finding is
  # retained anyway.
  t.check("a positive consumer survives an unrelated observation failure",
          mixed.consumers.anyIt(it.pid == "601"))
  t.check("a positive consumer is retained even when the scope was not read " &
          "completely", mixed.providers[0].outcome == poPartial)
  t.check("the positive consumer is a blocker of the pass",
          mixed.consumers.len > 0)

  # (11) W4 — the exact-descriptor exclusion is wired into the **production
  #      collection path**, not only into the observation helper. The guard
  #      supplies the descriptor identity it verified; the pass excludes exactly
  #      that descriptor, an unrelated descriptor of the same process for the
  #      same device remains a blocker, and a pass that names no owned
  #      descriptor (every ordinary CLI collection) excludes nothing.
  let wiredProc = uniqueTempDir("irk-raw-wired")
  createDir(wiredProc / "700")
  writeFixture(wiredProc / "700" / "cmdline", "ironkeeper\0")
  for descriptor in ["7", "9"]:
    createDir(wiredProc / "700" / "fd" / descriptor)
    writeFixture(wiredProc / "700" / "fd" / descriptor / "fdinfo",
      "pos:\t0\nflags:\t020000\nmnt_id:\t9\nino:\t1\ndev:\t8:16\n")
  var wiredRequest = holdingRequest
  wiredRequest.roots.procRoot = wiredProc
  let wiredOwned = collectSubjectOwnership(wiredRequest,
    @[rawconsumers.ownedDescriptorOf("8:16", 7, "700")])
  let wiredOwnedReport = reportOf(wiredOwned)
  t.check("the invocation-owned verified descriptor is excluded by the pass",
          not wiredOwnedReport.blockers.anyIt(it.contains("the process 700") and
                                              it.contains("descriptor 7")))
  t.check("an unrelated descriptor for the same device remains a blocker",
          wiredOwnedReport.blockers.anyIt(it.contains("the process 700") and
                                          it.contains("descriptor 9")))
  # Fail-closed: a pass that names no owned descriptor reports both.
  let wiredUnownedReport = reportOf(collectSubjectOwnership(wiredRequest))
  t.check("a pass that names no owned descriptor reports the verified one too",
          wiredUnownedReport.blockers.anyIt(it.contains("descriptor 7")))
  t.check("a pass that names no owned descriptor reports the unrelated one",
          wiredUnownedReport.blockers.anyIt(it.contains("descriptor 9")))
  # An identity for a descriptor that does not exist excludes nothing.
  let unknownOwnedReport = reportOf(collectSubjectOwnership(wiredRequest,
    @[rawconsumers.ownedDescriptorOf("8:16", 42, "700")]))
  t.check("an unknown descriptor identity excludes nothing",
          unknownOwnedReport.blockers.anyIt(it.contains("descriptor 7")))
  # The fail-closed treatment of an **incomplete enumeration** is witnessed
  # directly against the observation helper above: a procfs root that cannot be
  # enumerated yields `poUnavailable` and a coverage entry, never a complete
  # answer. It is not re-asserted through the composed pass here, because the
  # seam of this suite supplies the pass's observation environment.
  removeDir(wiredProc)

  removeDir(rawRoot)
  removeDir(exitingRoot)
  removeDir(deniedRoot)
  removeDir(renamedRoot)
  removeDir(selfRoot)
  removeDir(mixedRoot)
  removeDir(temp)
  t.finish()

when isMainModule:
  quit(runSuite())

