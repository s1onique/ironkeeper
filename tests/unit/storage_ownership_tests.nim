## Unit tests of the ownership and safety subsystem.
##
## The tests exercise the **production** modules: the block-device graph,
## the mount namespace provider, the swap provider, the policy and the
## guard. They never reimplement the logic they test.
##
## The fixtures are synthetic sysfs and procfs trees. No test touches a
## real storage device.

import std/[os, strutils, json, tables, posix]

import testkit

from ironkeeper/storage/ownership.types import OwnershipEvidence, EvidenceCategory,
  EvidenceStatus, Decision, decisionName, statusName, categoryName,
  ecMount, ecSwap, ecPartition, ecBlockDependency, ecLvmLv, ecMultipath,
  esPresent
from ironkeeper/storage/ownership.graph import buildGraph, dependentsOf,
  descendantsOf, nodeOf
from ironkeeper/storage/ownership.mounts import parseMountInfo,
  parseMountInfoLine, unescapeMountPath, enumerateNamespaces, MountRecord
from ironkeeper/storage/ownership.swap import parseSwaps, SwapEntry
from ironkeeper/storage/ownership.reconcile import collectOwnership, coverageName
from ironkeeper/storage/ownership.collect import readSwaps, OwnershipRoots
from ironkeeper/storage/ownership.providers import ProviderId, ProviderOutcome,
  ProviderResult, providerName, outcomeName, requiredProviders, evaluateCompleteness,
  pvBlockGraph, pvBlockDependencies, pvMountNamespaces, pvSwap, pvLvmActive,
  pvMdActive, pvMultipath, pvZfsActiveMembership, pvZfsResidualLabel, pvLvmResidual,
  pvMdResidual, pvRawConsumers, pvResidualSignature,
  poComplete, poPartial, poUnavailable, poUnsupported
from ironkeeper/storage/safety.policy import OperationType, OperationIntent,
  operationName, parseOperation, PolicyDecisionFor, PolicyVersion, isIntrusive
from ironkeeper/storage/safety.preflight import newPreflightReport,
  ownershipDocument, preflightDocument
from ironkeeper/storage/safety.guard import acquireGuard, GuardContext,
  isAuthorized, runGuarded
from ironkeeper/storage/safety.devicehandle import DeviceHandle, DeviceHandleIdentity,
  isOpen, verifyHandle, verifyRegistration
from ironkeeper/storage.ownership.signatures import MaxProbeBytes
import ironkeeper/storage/ownership.signatures as signatures

proc writeFixture(path: string, content: string) =
  ## Write a fixture file.
  createDir(path.parentDir())
  system.writeFile(path, content)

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

proc runSuite*(): int =
  var t = newTestSuite("storage-ownership")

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

  let ownership = collectOwnership("8:16", "sdb", "authoritative", "42",
                                   graph, mountRecords, namespaceCoverage,
                                   swapRead.entries, swapRead.provider, @[],
                                   "2026-01-01T00:00:01Z")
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

  let passive = PolicyDecisionFor(opPassiveInventory, false, true, true, @[],
                                   completePassive, false, true, true)
  t.checkEq("a passive inventory does not require an identity",
            passive.decision, dEligible)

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
                                           sizeBytes: "1000",
                                           diskSequenceSupported: true)
  var wrongHandle = DeviceHandle(fd: -1, identity: wrongIdentity, path: "/dev/sdb")
  let mismatchOutcome = verifyRegistration(wrongIdentity, "8", "16", "42")
  t.check("the disk sequence mismatch is refused", not mismatchOutcome.ok)
  t.check("the refusal names the registration", mismatchOutcome.reason.contains("42"))

  var noSequence = DeviceHandleIdentity(isBlockDevice: true, major: "8",
                                        minor: "16", diskSequence: "",
                                        sizeBytes: "1000",
                                        diskSequenceSupported: false)
  var noSequenceHandle = DeviceHandle(fd: -1, identity: noSequence,
                                       path: "/dev/sdb")
  let noSequenceOutcome = verifyRegistration(noSequence, "8", "16", "42")
  t.check("a descriptor without a disk sequence is refused",
          not noSequenceOutcome.ok)

  var regularFile = DeviceHandleIdentity(isBlockDevice: false, major: "",
                                         minor: "", diskSequence: "",
                                         sizeBytes: "", diskSequenceSupported: false)
  var fileHandle = DeviceHandle(fd: -1, identity: regularFile, path: "/tmp/f")
  let fileOutcome = verifyRegistration(regularFile, "8", "16", "42")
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

  # The guard refuses an invocation whose intent, report subject,
  # registration or policy version does not match the selected target.
  proc guardContext(authorized: bool, target: string, subject: string,
                     registration: string, policy: string,
                     probed: bool): GuardContext =
    GuardContext(
      intent: OperationIntent(operation: opSurfaceRead, target: target,
                              scope: "test", policyVersion: policy,
                              authorized: authorized),
      expectedMajor: "8", expectedMinor: "16",
      expectedDiskSequence: registration, expectedPath: "/dev/sdb",
      expectedSubject: subject, ownership: ownership,
      identityAuthoritative: true, identityUsable: true,
      metadataProbed: probed, previousProbeUnresolved: false,
      deploymentSupported: true, maintenanceCoordinated: true,
      revalidateOwnership: nil)

  # The guard requires the mandatory providers of an intrusive operation.
  # The passive evidence of this build does not carry them, so the
  # acquisition is refused before any descriptor is opened.
  let guardWithIncompleteEvidence = acquireGuard(
    guardContext(true, "8:16", "8:16", "42", PolicyVersion, true))
  t.check("a guard without the mandatory providers is refused",
          not guardWithIncompleteEvidence.granted)

  let guardWithoutIntent = acquireGuard(
    guardContext(false, "8:16", "8:16", "42", PolicyVersion, true))
  t.check("a guard without an intent is refused", not guardWithoutIntent.granted)
  t.check("the refusal carries a reason", guardWithoutIntent.reasons.len > 0)
  t.check("the refusal publishes no capability",
          not isAuthorized(guardWithoutIntent.capability))

  let guardWithBlocker = acquireGuard(
    guardContext(true, "8:16", "8:16", "42", PolicyVersion, true))
  t.check("a guard with an ownership blocker is refused",
          not guardWithBlocker.granted)
  t.check("the refused guard publishes no capability",
          not isAuthorized(guardWithBlocker.capability))

  let guardWithUnprobed = acquireGuard(
    guardContext(true, "8:16", "8:16", "42", PolicyVersion, false))
  t.check("a guard without a metadata probe is refused",
          not guardWithUnprobed.granted)

  # The intent must name the selected device.
  let wrongTarget = acquireGuard(
    guardContext(true, "8:99", "8:16", "42", PolicyVersion, true))
  t.check("a guard for another target is refused", not wrongTarget.granted)

  # The ownership evidence must be about the selected device.
  let wrongSubject = acquireGuard(
    guardContext(true, "8:16", "8:99", "42", PolicyVersion, true))
  t.check("a guard with a report about another device is refused",
          not wrongSubject.granted)

  # The policy version must be the exact one, not merely a nonempty one.
  let wrongPolicy = acquireGuard(
    guardContext(true, "8:16", "8:16", "42", "irk-ownership-policy-0", true))
  t.check("a guard with the wrong policy version is refused",
          not wrongPolicy.granted)
  var policyReason = ""
  for r in wrongPolicy.reasons:
    policyReason.add r
  t.check("the refusal names the enforced policy version",
          policyReason.contains(PolicyVersion))

  # The registration must be the selected one.
  let wrongRegistration = acquireGuard(
    guardContext(true, "8:16", "8:16", "99", PolicyVersion, true))
  t.check("a guard with another registration is refused",
          not wrongRegistration.granted)

  # A guard that was never granted cannot enter the consumer boundary.
  var neverGranted = guardWithIncompleteEvidence
  var entered = false
  proc noopConsumer(): bool =
    entered = true
    true
  t.check("the consumer boundary refuses an ungranted guard",
          not runGuarded(neverGranted, noopConsumer))
  t.check("the consumer did not run", not entered)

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

  # ---- the bounded metadata probe ------------------------------------------
  #
  # The probe is exercised on a temporary regular file: the production
  # path reads the regions of an opened descriptor with `pread`, and a
  # regular file exercises exactly that path.
  #
  # The image is large enough to hold **both** probed regions: the first
  # region at offset 0 and the backup partition-table header at 1 MiB. A
  # short image is a short read, and a short read is a failed probe.
  let probeFixture = temp / "probe.img"
  var image = newString(1048576 + 512)
  image[0] = 'L'
  image[1] = 'U'
  image[2] = 'K'
  image[3] = 'S'
  image[4] = '\xBA'
  image[5] = '\xBE'
  writeFixture(probeFixture, image)
  let probeFd = posix.open(probeFixture.cstring, O_RDONLY)
  t.check("the probe fixture is open", probeFd >= 0)
  if probeFd >= 0:
    let probeResult = signatures.probe(probeFd)
    discard posix.close(probeFd)
    t.check("the probe was performed", probeResult.performed)
    t.check("the probe completed", probeResult.ok)
    var sawLuks = false
    for f in probeResult.findings:
      if f.name == "luks":
        sawLuks = true
    t.check("the probe recognises the LUKS header", sawLuks)
    t.check("the probe read a bounded number of bytes",
            parseBiggestInt(probeResult.bytesRead) <= MaxProbeBytes)

  # A **short** read is a failed probe: the backup region could not be
  # read completely, so the probe never reports a successful completion.
  let shortFixture = temp / "short.img"
  writeFixture(shortFixture, newString(4096))
  let shortFd = posix.open(shortFixture.cstring, O_RDONLY)
  t.check("the short fixture is open", shortFd >= 0)
  if shortFd >= 0:
    let shortResult = signatures.probe(shortFd)
    discard posix.close(shortFd)
    t.check("a short read is not a successful probe", not shortResult.ok)
    t.check("the short read carries a reason", shortResult.reason.len > 0)

  removeDir(temp)
  t.finish()

when isMainModule:
  quit(runSuite())
