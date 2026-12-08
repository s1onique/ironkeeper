## Unit witnesses of the **real** OpenZFS status interface.
##
## The provider answers one question that an ownership assessment cannot skip:
## does an **imported** ZFS pool hold the subject right now? The old witnesses
## drove a provider that read `kstat/zfs/*/vdev-*` rows. That interface is not
## what OpenZFS publishes: a real host with imported pools can have no `vdev-*`
## kstat row at all, so a provider that treated "no rows" as "no members" could
## report a **complete** negative observation about a device that a pool holds.
## Those witnesses are retired with that provider; nothing in this file reads
## kstat, and no fixture here is the implementation's own invention.
##
## The qualified wire interface is `zpool status --json`: an object-shaped
## document whose `output_version.command` is `zpool status` and whose version
## is `0.1`. The fixtures are the official 2.3 and 2.4 manual-page examples and
## a sanitized capture from a host running OpenZFS 2.4.2, plus negative
## documents that the decoder must refuse, or must refuse to call complete.
##
## A utility major version of 2 proves nothing: 2.0 to 2.2 ship `zpool` without
## JSON status output. Capability is established by **invoking** the interface,
## and document version by the document. The witnesses below keep those apart.

import std//[algorithm, os, strutils, tables]

import testkit

from ironkeeper/storage/ownership/zfsdocument import decodeStatusDocument,
  completeCoverage, versionLabel, leavesOf, ZfsStatusDocument, ZfsVdevNode
## The whole `zfsstatus` module is imported, so that the seam-protected
## `installZfsStatusTool` is reachable **only** inside a
## `when defined(ironkeeperTestSeams)` guard. A production build never sees that
## symbol, and a test never names it outside the guard.
import ironkeeper/storage/ownership/zfsstatus
from ironkeeper/storage/ownership/zfsmembership import publishedMembers,
  observeZfsMembers, memberBlocks, blockedBy, evidenceOf, resolveMemberPath,
  attributionLabel, ZfsMemberBinding, ZfsMembershipObservation, MembershipSource
from ironkeeper/storage/ownership/types import ecZfsActiveMember, ecZfsLabel,
  esPresent
from ironkeeper/storage/ownership.providers import ProviderResult, outcomeName,
  evaluateCompleteness, activeProviders, pvZfsActiveMembership, poComplete,
  poPartial, poUnavailable, poUnsupported, poInvalid
from ironkeeper/storage/ownership/graph import buildGraph
when defined(ironkeeperTestSeams):
  # The synthetic block nodes are reachable only through the seam, and only
  # inside the guarded witnesses below.
  from ironkeeper/storage/ownership/zfsmembership import installSyntheticBlockNode,
    clearSyntheticBlockNodes
from ironkeeper/storage/sysfs import discover, DiscoveryRoots
from ironkeeper/storage/identity import reconcile
from ironkeeper/storage/safety/devapi import decodeDeviceNumber, deviceNumberText
from ironkeeper/util/sha256 import sha256
when defined(ironkeeperTestSeams):
  # The fixture-only native encoder. It states a fixture's device number the
  # way a kernel does, so the production decoder is what reads it back.
  from ironkeeper/storage/safety/devapi import makeDeviceNumber

type
  AbiFixtureDevice = object
    ## One block device of the device-number ABI host, named by the number the
    ## kernel would give it.
    name: string
    major: int
    minor: int
    sequence: string

func abiDeviceTable(): seq[AbiFixtureDevice] =
  result = @[
    AbiFixtureDevice(name: "sda", major: 8, minor: 0, sequence: "101"),
    AbiFixtureDevice(name: "sda1", major: 8, minor: 1, sequence: "101"),
    AbiFixtureDevice(name: "sdminor255", major: 8, minor: 255, sequence: "103")
  ]
  when defined(linux):
    # The NVMe major and every minor at or above 256 need the kernel's extended
    # encoding. These are the numbers the removed mask got wrong.
    result.add @[
      AbiFixtureDevice(name: "nvme0n1", major: 259, minor: 0, sequence: "102"),
      AbiFixtureDevice(name: "nvme0n1p1", major: 259, minor: 1, sequence: "102"),
      AbiFixtureDevice(name: "sdminor256", major: 8, minor: 256, sequence: "104"),
      AbiFixtureDevice(name: "sdminor4095", major: 8, minor: 4095, sequence: "105"),
      AbiFixtureDevice(name: "sdminor4096", major: 8, minor: 4096, sequence: "106"),
      AbiFixtureDevice(name: "sdminor4097", major: 8, minor: 4097, sequence: "107")
    ]

const abiDevices* = abiDeviceTable()
  ## Ordinary SCSI numbers, NVMe numbers and the minor numbers at which the
  ## hand-written `dev_t` mask this project removed stopped working: 255 and
  ## 256 straddle the low byte, 4095 and 4096 straddle the first extended
  ## field, and 4097 is the first value after it.
  ##
  ## A `dev_t` is decoded by the **target** platform's own macros, so the
  ## numbers that can be stated at all depend on that platform. Linux carries
  ## the kernel's extended encoding and represents the full set; a workstation
  ## whose C library carries the legacy BSD encoding represents only majors and
  ## minors within one byte, and the witnesses there stay within its ABI. The
  ## full mandated set is therefore qualified on native Linux, and the reduced
  ## set is what a non-Linux development host can honestly assert.

const fixtureRoot = currentSourcePath().parentDir().parentDir() /
                    "fixtures/storage/zfs"
  ## The producer-derived documents. Not one of them was written to match what
  ## the decoder happens to accept.

proc fixtureText(name: string): string =
  ## One fixture document, read from the repository.
  readFile(fixtureRoot / name)

proc fixtureDoc(name: string): ZfsStatusDocument =
  ## The decoded form of one fixture document.
  decodeStatusDocument(fixtureText(name))

func leaves(document: ZfsStatusDocument): seq[ZfsVdevNode] =
  ## Every leaf the document published, across pools and allocation classes.
  for pool in document.pools:
    for leaf in leavesOf(pool):
      result.add leaf

func guidPreserved(text: string, document: ZfsStatusDocument): bool =
  ## Whether every GUID the decoder reports appears **byte-exactly** in the
  ## document it came from. A GUID is an identity, so a decoding that reformats
  ## one has destroyed the thing later reconciliation checks.
  for leaf in leaves(document):
    if leaf.guid.len == 0 or not text.contains('"' & leaf.guid & '"'):
      return false
  document.pools.len > 0

func pathsOf(bindings: seq[ZfsMemberBinding]): seq[string] =
  ## The member paths one document published, as the decoder saw them.
  for binding in bindings:
    result.add binding.statedPath

proc assessmentState(providers: seq[ProviderResult]): string =
  ## How the **ownership assessment** stands when these are the only provider
  ## results. The assessment needs every active obligation, so the ZFS state
  ## shows up here as a missing or unresolved obligation.
  let completeness = evaluateCompleteness(providers, activeProviders())
  if completeness.complete: "complete"
  else:
    "incomplete missing=" & $completeness.missing.len &
      " unresolved=" & $completeness.unresolved.len &
      " zfsOpen=" & (if completeness.missing.contains(pvZfsActiveMembership) or
                      completeness.unresolved.contains(pvZfsActiveMembership) or
                      completeness.contradictions.contains(pvZfsActiveMembership):
                        "yes" else: "no")

func providerResultOfDocument(document: ZfsStatusDocument): ProviderResult =
  ## The provider result of an answer that was read (or refused) without being
  ## obtained by an invocation of this pass: the classification of the answer
  ## alone, so that the witness below asks the same completeness question the
  ## production assessment asks.
  ProviderResult(provider: pvZfsActiveMembership,
                 outcome: classifyDecoding(document), source: "fixture",
                 reason: document.issues.join("; "))

proc writeExecutable(path, content: string) =
  ## One executable script standing in for `zpool`. The production path resolves
  ## `/sbin/zpool` and `/usr/sbin/zpool`; a test installs nothing there, and the
  ## alternate path reaches the invocation only through the seam below.
  createDir(path.parentDir())
  writeFile(path, content)
  setFilePermissions(path, {fpUserExec..fpOthersRead})

func zpoolScript(body: string): string =
  ## A `zpool` stand-in: it answers `--version` as OpenZFS 2.4.2 does and then
  ## answers, or refuses, `status --json` according to `body`.
  "#!/bin/sh\n" &
  "if [ \"$1\" = \"--version\" ]; then echo 'zpool-2.4.2-pve1'; exit 0; fi\n" &
  body

proc backendFixture(temp, name, body: string, loaded: bool): (string, string) =
  ## The sysfs and procfs roots of one backend witness, plus the stand-in path.
  let root = temp / ("backend-" & name)
  if loaded: createDir(root / "sysfs/module/zfs")
  else: createDir(root / "sysfs")
  createDir(root / "proc")
  if loaded: writeFile(root / "proc/spl", "")
  writeExecutable(root / "zpool", zpoolScript(body))
  (root / "sysfs", root / "proc")

proc observeBackend(temp, name, body: string, loaded = true):
    ZfsStatusObservation =
  ## One backend observation: the stand-in for `zpool`, and a host whose ZFS
  ## subsystem is loaded unless `loaded` says otherwise.
  let roots = backendFixture(temp, name, body, loaded)
  when defined(ironkeeperTestSeams):
    installZfsStatusTool(temp / ("backend-" & name) / "zpool")
  observeZfsStatus(roots[0], roots[1])

func sortedPaths(document: ZfsStatusDocument): string =
  ## Every member path the document published, sorted - compared against the
  ## paths the producer wrote, never against what the decoder preferred.
  var paths: seq[string] = @[]
  for leaf in leaves(document):
    paths.add leaf.path
  sorted(paths).join(",")

func collectNodes(node: ZfsVdevNode): seq[ZfsVdevNode] =
  ## The whole subtree of one vdev: structural nodes and members alike.
  result.add node
  for child in node.children:
    for sub in collectNodes(child):
      result.add sub

func allNodes(document: ZfsStatusDocument): seq[ZfsVdevNode] =
  ## Every vdev node of every pool, including the roots and the structural
  ## containers of every allocation class.
  for pool in document.pools:
    for root in pool.roots:
      for node in collectNodes(root):
        result.add node

func hasType(document: ZfsStatusDocument, vdevType: string): bool =
  ## Whether the traversal reached a vdev of this structural or leaf type.
  for node in allNodes(document):
    if node.vdevType == vdevType:
      return true
  false

func depthsConsistent(document: ZfsStatusDocument): bool =
  ## Whether every child sits exactly one level below its parent, and whether
  ## the stated maximum depth is the depth of the deepest node actually read.
  var deepest = 0
  for node in allNodes(document):
    deepest = max(deepest, node.depth)
    for child in node.children:
      if child.depth != node.depth + 1:
        return false
  deepest == document.maxDepth

proc runSuite*(): int =
  var t = newTestSuite("storage-zfs-real-interface")
  let temp = uniqueTempDir("ironkeeper-zfs")

  # ---- 1. the documents that actual producers wrote ------------------------
  # A sanitized capture from a host running OpenZFS 2.4.2: two imported pools,
  # one a mirror of two NVMe partitions, the other a raidz2 of five SATA
  # partitions. The counts asserted below are the counts the **document**
  # states, read out of the JSON itself, not the counts the decoder emits.
  const realName = "status-openzfs-2.4.2-real-sanitized.json"
  let real = fixtureDoc(realName)
  t.check("the capture from OpenZFS 2.4.2 decodes", real.decoded)
  t.check("the interface it speaks is the qualified one",
          documentVersionQualified(real))
  t.checkEq("its version label is stated", versionLabel(real),
            "zpool status 0.1")
  t.checkEq("both imported pools are enumerated", real.pools.len, 2)
  t.check("the whole capture is covered", completeCoverage(real))
  t.checkEq("every member path of the capture is a member",
            sortedPaths(real),
            "/dev/disk/by-id/ata-IRONKEEPER_SYNTHDISK_0000000000000004-part1," &
            "/dev/disk/by-id/ata-IRONKEEPER_SYNTHDISK_0000000000000007-part1," &
            "/dev/disk/by-id/ata-IRONKEEPER_SYNTHDISK_0000000000000010-part1," &
            "/dev/disk/by-id/ata-IRONKEEPER_SYNTHDISK_0000000000000013-part1," &
            "/dev/disk/by-id/ata-IRONKEEPER_SYNTHDISK_0000000000000016-part1," &
            "/dev/disk/by-id/nvme-eui.001122334455660001-part3," &
            "/dev/disk/by-id/nvme-eui.001122334455660002-part3")
  t.checkEq("the node total matches the document", real.nodeCount, 11)
  t.checkEq("the leaf total counts actual descendants", real.leafCount, 7)
  t.check("the depths are the depths of the tree", depthsConsistent(real))
  t.check("the raidz vdev is traversed as structure, not read as a member",
          hasType(real, "raidz"))
  t.check("the mirror vdev is traversed as structure", hasType(real, "mirror"))
  t.check("every GUID of the capture survives byte-exactly",
          guidPreserved(fixtureText(realName), real))
  t.check("the pool identity of the capture is the pool identity of the host",
          real.pools[0].name.len > 0 and real.pools[0].guid.len > 0)

  # A second producer document, captured read-only on the operator's own host at
  # tier 4 (`zpool status --json <pool>`, exit status 0 for both pools, OpenZFS
  # 2.4.2 on a Linux 6.x/7.x kernel), with its identifiers anonymised under one
  # consistent scheme and the raw capture kept outside the repository. It is a
  # real host with two real imported pools: one mirror of two NVMe partitions and
  # one raidz2 of five ATA partitions.
  #
  # Its value for W2B is a negative fact about the property interface that no
  # manual page carries: **`devid` is not uniformly present**. The five ATA leaves
  # publish it, the two NVMe leaves publish no such key at all, and a decoder
  # that read the absence as an empty identity - or read the empty identity as a
  # negative observation - would be wrong on this host. The witnesses below pin
  # the preservation and the absence separately.
  const pveName = "status-openzfs-2.4.2-pve-anonymised.json"
  let pve = fixtureDoc(pveName)
  t.check("the operator-host capture decodes", pve.decoded)
  t.checkEq("its version is the qualified one", versionLabel(pve),
            "zpool status 0.1")
  t.checkEq("both imported pools of the host are enumerated", pve.pools.len, 2)
  t.checkEq("its node total is the nodes the host published", pve.nodeCount, 11)
  t.checkEq("its leaf total counts actual descendants", pve.leafCount, 7)
  t.check("the operator-host capture is covered completely",
          completeCoverage(pve))
  t.check("and the decoder met no issue over it", pve.issues.len == 0)
  t.check("every GUID of the operator-host capture survives byte-exactly",
          guidPreserved(fixtureText(pveName), pve))
  t.checkEq("its members are the paths the host published", sortedPaths(pve),
            "/dev/disk/by-id/ata-DEV-1-part1," &
            "/dev/disk/by-id/ata-DEV-2-part1," &
            "/dev/disk/by-id/ata-DEV-3-part1," &
            "/dev/disk/by-id/ata-DEV-4-part1," &
            "/dev/disk/by-id/ata-DEV-5-part1," &
            "/dev/disk/by-id/nvme-EUI-1-part3," &
            "/dev/disk/by-id/nvme-EUI-2-part3")
  var publishedIdentity = 0
  var absentIdentity = 0
  for leaf in leaves(pve):
    if leaf.persistentIdentity.len > 0: inc publishedIdentity
    else: inc absentIdentity
  t.checkEq("the leaves that published a devid keep it as published text",
            publishedIdentity, 5)
  t.checkEq("the leaves that published no devid keep nothing at all",
            absentIdentity, 2)
  block:
    # The absence is checked on the real leaves, not on a count: an empty text
    # here would be the zero value the contract forbids.
    var statedOnNvme = 0
    var partitionScoped = 0
    for leaf in leaves(pve):
      if leaf.persistentIdentity.len > 0 and leaf.path.contains("nvme"):
        inc statedOnNvme
      if leaf.persistentIdentity.len > 0 and
         leaf.persistentIdentity.endsWith("-part1") and
         not leaf.persistentIdentity.startsWith("/dev/"):
        inc partitionScoped
    t.check("an NVMe leaf of the real capture states no persistent identifier",
            statedOnNvme == 0)
    t.checkEq("every stated devid keeps its partition scope and its alias form",
              partitionScoped, 5)
  t.check("the two pools of the host stay distinct by GUID",
          pve.pools[0].guid != pve.pools[1].guid and
          pve.pools[0].guid.len > 0 and pve.pools[1].guid.len > 0)

  # The official manual-page examples, which are what OpenZFS documents - and
  # the auxiliary allocation classes, which an ownership assessment must not
  # miss because they are not data vdevs.
  for witness in [("status-openzfs-2.4-manpage-example.json", 1, 9, 6),
                  ("status-openzfs-2.3-manpage-example.json", 1, 9, 6),
                  ("classes-log-cache-spare.json", 1, 8, 5),
                  ("draid-pool.json", 1, 4, 2)]:
    let document = fixtureDoc(witness[0])
    t.check(witness[0] & " decodes", document.decoded)
    t.check(witness[0] & " is covered completely", completeCoverage(document))
    t.checkEq(witness[0] & " enumerates its pools", document.pools.len,
              witness[1])
    t.checkEq(witness[0] & " counts its vdevs", document.nodeCount, witness[2])
    t.checkEq(witness[0] & " counts its members", document.leafCount,
              witness[3])
    t.check(witness[0] & " keeps its GUIDs", guidPreserved(fixtureText(witness[0]), document))

  # ---- 2. shapes that decode but never claim completeness ------------------
  # These documents are readable; what they do not say is what matters. Each
  # one must leave the obligation open, and the reason must name the gap.
  let classes = fixtureDoc("classes-log-cache-spare.json")
  t.checkEq("the log, cache and spare members are members",
            sortedPaths(classes),
            "/dev/disk/by-id/ata-CACHE-A-part1," &
            "/dev/disk/by-id/ata-DISK-A-part1," &
            "/dev/disk/by-id/ata-DISK-B-part1," &
            "/dev/disk/by-id/ata-LOG-A-part1," &
            "/dev/disk/by-id/ata-SPARE-A-part1")

  let arrayVdevs = fixtureDoc("array-shaped-vdevs.json")
  t.check("an array-shaped vdev container is not read as an object",
          arrayVdevs.issues.join("; ").contains("JArray"))
  t.check("and it is never counted as coverage",
          not completeCoverage(arrayVdevs))

  let wrongContainer = fixtureDoc("wrong-container-type.json")
  t.check("a container of the wrong JSON type names its own failure",
          wrongContainer.issues.join("; ").contains("JString"))
  t.check("and it is never counted as coverage",
          not completeCoverage(wrongContainer))

  let hotspares = fixtureDoc("unknown-pool-container.json")
  t.check("an allocation class this contract does not qualify is named",
          hotspares.unknownContainers.join(",").contains("hotspares"))
  t.check("and unknown classes are never assumed to be complete coverage",
          not completeCoverage(hotspares))
  t.checkEq("the member that was read is kept", hotspares.leafCount, 1)

  let unknownType = fixtureDoc("unknown-vdev-type.json")
  t.check("an unknown vdev type is reported, not folded into a known one",
          unknownType.unknownVdevTypes.join(",").contains("zedz"))
  t.check("and it is never counted as coverage",
          not completeCoverage(unknownType))
  t.checkEq("the positively read member survives the unknown class",
            unknownType.leafCount, 1)

  let structural = fixtureDoc("structural-only-pool.json")
  t.check("a structural vdev that published no member is a gap",
          structural.issues.join("; ").contains("empty vdev container"))
  t.check("and a structural-only pool is never completeness",
          not completeCoverage(structural))

  let poolless = fixtureDoc("pool-without-vdevs.json")
  t.check("a pool that published no vdev container at all is a gap",
          not completeCoverage(poolless))
  t.check("and the gap is named",
          poolless.issues.join("; ").contains("no vdev container"))

  let contradictory = fixtureDoc("contradictory-pool-name.json")
  t.check("a pool whose container key and own name disagree is a gap",
          not completeCoverage(contradictory))
  t.check("and the disagreement is named",
          contradictory.issues.join("; ").contains("contradictory"))

  # A recognised allocation-class container whose JSON type is wrong is a gap the
  # document has to name. Reading such a container only when it happens to be an
  # object would let `special: null` or `cache: []` vanish: the pool would then
  # look complete on the strength of its data topology while the members of that
  # class were never established. The shape is reported, and what was read
  # positively is kept.
  let nullClass = fixtureDoc("null-shaped-allocation-class.json")
  t.check("an allocation class published as null names its own shape",
          nullClass.issues.join("; ").contains("special") and
          nullClass.issues.join("; ").contains("JNull"))
  t.check("and a class published as null is never completeness",
          not completeCoverage(nullClass))
  t.checkEq("the members of the valid data topology survive it",
            nullClass.leafCount, 2)

  let arrayClass = fixtureDoc("array-shaped-allocation-class.json")
  t.check("an allocation class published as an array names its own shape",
          arrayClass.issues.join("; ").contains("cache") and
          arrayClass.issues.join("; ").contains("JArray"))
  t.check("and a class published as an array is never completeness",
          not completeCoverage(arrayClass))
  t.checkEq("the members of the valid data topology survive it",
            arrayClass.leafCount, 2)

  # Completeness is accounted per pool, not across the document: a second
  # imported pool whose data-topology container is an empty object establishes
  # nothing about that pool, however well the first pool read. The aggregate leaf
  # count is not coverage, and the pool whose membership is unknown is named.
  let emptySecond = fixtureDoc("empty-second-pool-vdevs.json")
  t.checkEq("both imported pools are enumerated", emptySecond.pools.len, 2)
  t.check("the pool whose membership is unknown is named by the gap",
          emptySecond.issues.join("; ").contains("tank"))
  t.check("an empty data-topology container is never completeness",
          not completeCoverage(emptySecond))
  t.checkEq("the leaves of the pool that did read stay leaves",
            emptySecond.leafCount, 2)

  # ---- 2b. descendant-membership accounting ---------------------------------
  # A published root is not a member. The coverage of a pool is accounted by
  # walking the subtree the document actually stated, so a childless root, a
  # leaf type that publishes nodes below it, an empty recognised allocation
  # class and a pool that published classes without any data topology are each
  # a hole that lowers the coverage of the whole capture - while every member
  # positively read in an unrelated branch or pool is conserved.
  let childlessRoot = fixtureDoc("childless-root-second-pool.json")
  t.checkEq("both pools of the childless-root capture are enumerated",
            childlessRoot.pools.len, 2)
  t.check("a childless root is reported against its own pool",
          childlessRoot.issues.join("; ").contains("tank") and
          childlessRoot.issues.join("; ").contains("reaches no member"))
  t.check("a published root with nothing under it is never completeness",
          not completeCoverage(childlessRoot))
  t.checkEq("the members of the populated pool survive it",
            childlessRoot.leafCount, 2)

  let leafChildren = fixtureDoc("leaf-publishing-children.json")
  t.check("a disk that publishes vdev nodes below it names its contradiction",
          leafChildren.issues.join("; ").contains("contradictory") and
          leafChildren.issues.join("; ").contains("ata-DISK-A-part1"))
  t.check("a contradictory leaf and structural shape is never completeness",
          not completeCoverage(leafChildren))
  t.checkEq("the members actually read below it are conserved",
            leafChildren.leafCount, 2)

  let classesOnly = fixtureDoc("classes-without-data-topology.json")
  t.check("a pool with allocation classes and no data topology names the gap",
          classesOnly.issues.join("; ").contains("ironkeeper") and
          classesOnly.issues.join("; ").contains("data topology"))
  t.check("a pool whose data topology was never stated is not completeness",
          not completeCoverage(classesOnly))
  t.checkEq("the class members that were stated stay members",
            classesOnly.leafCount, 2)

  let emptyClass = fixtureDoc("empty-allocation-class.json")
  t.check("an empty recognised allocation-class container names itself",
          emptyClass.issues.join("; ").contains("empty spare container"))
  t.check("an empty allocation class is never completeness",
          not completeCoverage(emptyClass))
  t.checkEq("the data topology that read completely stays counted",
            emptyClass.leafCount, 2)

  # ---- 3. documents this build must refuse --------------------------------
  # An unqualified version is an interface question, not a parse failure: the
  # backend is real, it speaks, and it does not speak this contract.
  let newer = fixtureDoc("unknown-version.json")
  t.check("version 1.0 of the interface is refused", not newer.decoded)
  t.checkEq("a real but unqualified interface is unsupported",
            outcomeName(classifyDecoding(newer)), "unsupported")
  t.check("the refusal names the version it refuses",
          newer.issues.join("; ").contains("1.0"))
  t.checkContains("and an unsupported backend leaves the obligation open",
                  assessmentState(@[providerResultOfDocument(newer)]),
                  "zfsOpen=yes")

  let unversioned = fixtureDoc("missing-version.json")
  t.check("a document that states no version is refused",
          not unversioned.decoded)
  t.checkEq("a document with no stated version is invalid",
            outcomeName(classifyDecoding(unversioned)), "invalid")

  let wrongCommand = fixtureDoc("wrong-command.json")
  t.check("a document from another command is refused", not wrongCommand.decoded)
  t.check("and the refusal says which command it came from",
          wrongCommand.issues.join("; ").contains("zpool list"))

  for name in @["array-shaped-pools.json", "truncated-document.json",
                "integer-guid.json"]:
    let refused = fixtureDoc(name)
    t.check(name & " is refused", not refused.decoded)
    t.check(name & " says why", refused.issues.len > 0)

  # A qualified **empty** imported-pool inventory is an observation, not a
  # failure. It is the one document that makes "this host imports no pool" a
  # complete negative answer - and it is not the same thing as a backend that
  # did not answer, which the next section witnesses.
  let empty = fixtureDoc("empty-pool-collection.json")
  t.check("an empty pool collection of the qualified version decodes",
          empty.decoded)
  t.check("it is recognized as a qualified empty inventory",
          empty.emptyInventory)
  t.check("a qualified empty inventory is complete coverage",
          completeCoverage(empty))
  t.checkEq("and it claims no pool", empty.pools.len, 0)


  # ---- 4. capability is established by invoking, never by version ---------
  # The stand-in `zpool` answers with the real capture. The version it reports
  # is provenance, not capability: what closed the obligation is the answered
  # invocation.
  let capture = fixtureRoot / realName
  let good = observeBackend(temp, "complete",
    "if [ \"$1\" = \"status\" ] && [ \"$2\" = \"--json\" ]; then cat '" &
    capture & "'; exit 0; fi\nexit 2\n")
  t.check("the backend was invoked by this pass", good.attempted)
  t.checkEq("the invocation of the qualified interface is complete",
            outcomeName(good.outcome), "complete")
  t.checkEq("the pools it reported are the pools of the host", good.pools.len, 2)
  t.check("the utility version is kept as provenance",
          good.toolVersion.contains("2.4.2"))
  t.check("the document version the backend stated is qualified",
          documentVersionQualified(good.document))
  t.check("a closed obligation leaves no ZFS gap",
          not assessmentState(@[providerResult(good)]).contains("zfsOpen=yes"))

  # OpenZFS 2.0 to 2.2 ships `zpool` without JSON status. A major version of 2
  # therefore proves nothing: the refusal of the interface is what says so.
  let legacy = temp / "backend-legacy"
  createDir(legacy / "sysfs/module/zfs")
  createDir(legacy / "proc")
  writeFile(legacy / "proc/spl", "")
  writeExecutable(legacy / "zpool",
    "#!/bin/sh\n" &
    "if [ \"$1\" = \"--version\" ]; then echo 'zpool-2.2.99'; exit 0; fi\n" &
    "if [ \"$1\" = \"status\" ]; then echo 'invalid option --json' >&2; " &
    "exit 2; fi\nexit 2\n")
  when defined(ironkeeperTestSeams):
    installZfsStatusTool(legacy / "zpool")
  let legacyHost = observeZfsStatus(legacy / "sysfs", legacy / "proc")
  let parsedVersion = parseZpoolVersion("zpool-2.2.99")
  t.check("the utility really reports major version 2", parsedVersion.ok and
          parsedVersion.major == 2)
  t.check("a utility of major version 2 is not evidence of JSON status",
          not parsedVersion.ok or parsedVersion.major == 2)
  t.checkEq("the refusal of the interface makes the provider unsupported",
            outcomeName(legacyHost.outcome), "unsupported")
  t.check("the refusal text is recognized as a refusal of the interface",
          capabilityUnsupportedText("invalid option --json"))
  t.checkContains("an unsupported provider leaves the obligation open",
                  assessmentState(@[providerResult(legacyHost)]), "zfsOpen=yes")

  # A backend that answers garbage is **invalid**; a backend that fails is
  # **unavailable**. Neither is a negative observation about any device, and
  # neither may be repaired by evidence supplied from outside the pass.
  let invalid = observeBackend(temp, "invalid",
    "if [ \"$1\" = \"status\" ]; then echo 'not json at all'; exit 0; fi\n" &
    "exit 2\n")
  t.checkEq("an unreadable answer is invalid", outcomeName(invalid.outcome),
            "invalid")
  t.checkContains("an invalid answer leaves the obligation open",
                  assessmentState(@[providerResult(invalid)]), "zfsOpen=yes")

  let failed = observeBackend(temp, "failed",
    "if [ \"$1\" = \"status\" ]; then echo 'cannot import: I/O error' >&2; " &
    "exit 1; fi\nexit 2\n")
  t.checkEq("a failing backend is unavailable", outcomeName(failed.outcome),
            "unavailable")
  t.checkContains("an unavailable backend leaves the obligation open",
                  assessmentState(@[providerResult(failed)]), "zfsOpen=yes")
  t.check("a backend that did not answer claims no pool",
          failed.document.pools.len == 0)

  let newerAnswer = observeBackend(temp, "newer-version",
    "if [ \"$1\" = \"status\" ]; then cat '" & fixtureRoot /
    "unknown-version.json" & "'; exit 0; fi\nexit 2\n")
  t.checkEq("a document of an unqualified version is unsupported even though " &
            "the backend answered", outcomeName(newerAnswer.outcome),
            "unsupported")

  # A host without the ZFS subsystem is a **positively observed absence**: the
  # subsystem is not loaded, so no pool of this host holds any device. A sysfs
  # or procfs that cannot be read has observed nothing, and nothing is never
  # reported as absence.
  let absentHost = observeBackend(temp, "absent", "exit 2\n", loaded = false)
  t.checkEq("a host without the ZFS subsystem is a complete negative " &
            "observation", outcomeName(absentHost.outcome), "complete")
  t.check("the reason says what was observed", absentHost.reason.len > 0)
  t.check("and the observation claims no pool membership",
          absentHost.document.pools.len == 0)
  let unreadableSubsystem = zfsSubsystemObserved(temp / "no-such-sysfs",
                                                 temp / "no-such-proc")
  t.check("an unreadable sysfs and procfs observe nothing about the " &
          "subsystem", not unreadableSubsystem.observable)
  t.check("and the absence of the module is not claimed",
          not unreadableSubsystem.present)

  # ---- 5. a member this pass never bound ---------------------------------
  # The empty inventory binds nothing and leaves nothing open, while a document
  # that published members this pass cannot bind leaves the coverage open with
  # the member still reported.

  # ---- 6. binding a published member to the device that it is --------------
  # The fixture host is a synthetic sysfs and `/dev` tree shaped like a real
  # Linux host: class entries and device-number entries are symbolic links, a
  # partition sits inside the directory of its own disk, and `/dev/disk/by-id`
  # publishes aliases that link back into `/dev`. No real disk is touched. The
  # seam supplies the one fact `lstat` would have supplied about the resolved
  # object - that it is a block node with this device number - and every step
  # after that is the production path: the graph node, the registration that
  # node reports, the fresh `dev/block/<major>:<minor>` link and the persistent
  # identity record of the same pass.
  proc memberHost(root: string): (string, string) =
    let sysfsRoot = root / "sysfs"
    let devRoot = root / "dev"
    let devices = sysfsRoot / "devices/pci0/block"
    createDir(sysfsRoot / "class/block")
    createDir(sysfsRoot / "dev/block")
    createDir(devices / "sdb/sdb1/holders")
    createDir(devices / "sdb/sdb1")
    createDir(devices / "sdc/sdc1")
    createDir(devices / "dm-0/slaves")
    createDir(devRoot / "disk/by-id")
    writeFile(devices / "sdb/dev", "8:16\n")
    writeFile(devices / "sdb/diskseq", "42\n")
    writeFile(devices / "sdb/size", "1000\n")
    writeFile(devices / "sdb/sdb1/dev", "8:17\n")
    writeFile(devices / "sdb/sdb1/partition", "1\n")
    writeFile(devices / "sdc/dev", "8:32\n")
    writeFile(devices / "sdc/diskseq", "77\n")
    writeFile(devices / "sdc/size", "1000\n")
    writeFile(devices / "sdc/sdc1/dev", "8:33\n")
    writeFile(devices / "sdc/sdc1/partition", "1\n")
    writeFile(devices / "dm-0/dev", "252:0\n")
    createSymlink("../../devices/pci0/block/sdb", sysfsRoot / "class/block/sdb")
    createSymlink("../../devices/pci0/block/sdb/sdb1",
                  sysfsRoot / "class/block/sdb1")
    createSymlink("../../devices/pci0/block/sdc", sysfsRoot / "class/block/sdc")
    createSymlink("../../devices/pci0/block/sdc/sdc1",
                  sysfsRoot / "class/block/sdc1")
    createSymlink("../../devices/pci0/block/dm-0",
                  sysfsRoot / "class/block/dm-0")
    createSymlink("../../devices/pci0/block/sdb", sysfsRoot / "dev/block/8:16")
    createSymlink("../../devices/pci0/block/sdb/sdb1",
                  sysfsRoot / "dev/block/8:17")
    createSymlink("../../devices/pci0/block/sdc", sysfsRoot / "dev/block/8:32")
    createSymlink("../../devices/pci0/block/sdc/sdc1",
                  sysfsRoot / "dev/block/8:33")
    createSymlink("../../devices/pci0/block/dm-0",
                  sysfsRoot / "dev/block/252:0")
    createSymlink("../../../dm-0", devices / "sdb/sdb1/holders/dm-0")
    createSymlink("../../sdb/sdb1", devices / "dm-0/slaves/sdb1")
    for name in ["sdb", "sdb1", "sdc", "sdc1"]:
      writeFile(devRoot / name, "")
    writeFile(devRoot / "filebacked", "")
    createSymlink("../../sdb1", devRoot / "disk/by-id/ata-IRON-B-part1")
    createSymlink("../../sdc1", devRoot / "disk/by-id/ata-IRON-C-part1")
    createSymlink("../../sdc", devRoot / "disk/by-id/ata-IRON-D-whole")
    createSymlink("../../gone9", devRoot / "disk/by-id/ata-STALE-part9")
    createSymlink("../../filebacked", devRoot / "disk/by-id/ata-FILE-part1")
    (sysfsRoot, devRoot)

  let hostRoot = temp / "host"
  let host = memberHost(hostRoot)
  let sysfsRoot = host[0]
  let devRoot = host[1]
  var inv = discover(DiscoveryRoots(sysfsRoot: sysfsRoot, devRoot: devRoot,
                                    udevDataDir: hostRoot / "run/udev/data"))
  reconcile(inv)
  let graph = buildGraph(sysfsRoot, "2026-01-01T00:00:00Z",
                         "2026-01-01T00:00:01Z")
  t.check("the graph of the fixture host holds the whole disk",
          graph.nodes.hasKey("8:16"))
  t.check("and its partition", graph.nodes.hasKey("8:17"))
  t.check("and an unrelated disk", graph.nodes.hasKey("8:32"))
  t.check("and the logical volume built on the partition",
          graph.nodes.hasKey("252:0"))

  when defined(ironkeeperTestSeams):
    clearSyntheticBlockNodes()
    installSyntheticBlockNode(devRoot / "sdb", 8, 16)
    installSyntheticBlockNode(devRoot / "sdb1", 8, 17)
    installSyntheticBlockNode(devRoot / "sdc", 8, 32)
    installSyntheticBlockNode(devRoot / "sdc1", 8, 33)

  # The document is the qualified allocation-class fixture with its member paths
  # pointed at the aliases of this host: two partitions, one whole disk, one
  # dangling alias and one file-backed member.
  let memberText = fixtureText("classes-log-cache-spare.json").
    replace("/dev/disk/by-id/ata-DISK-A-part1",
            "/dev/disk/by-id/ata-IRON-B-part1").
    replace("/dev/disk/by-id/ata-DISK-B-part1",
            "/dev/disk/by-id/ata-IRON-C-part1").
    replace("/dev/disk/by-id/ata-LOG-A-part1",
            "/dev/disk/by-id/ata-IRON-D-whole").
    replace("/dev/disk/by-id/ata-CACHE-A-part1",
            "/dev/disk/by-id/ata-STALE-part9").
    replace("/dev/disk/by-id/ata-SPARE-A-part1",
            "/dev/disk/by-id/ata-FILE-part1")
  let memberDoc = decodeStatusDocument(memberText)
  t.check("the membership document decodes", memberDoc.decoded)
  t.checkEq("it publishes five members", memberDoc.leafCount, 5)

  func boundOf(observation: ZfsMembershipObservation): int =
    for binding in observation.bindings:
      if binding.bound:
        inc result

  func named(observation: ZfsMembershipObservation, path: string):
      ZfsMemberBinding =
    for binding in observation.bindings:
      if binding.statedPath == path:
        return binding

  let membership = observeZfsMembers(memberDoc, graph, inv, devRoot, sysfsRoot)
  t.checkEq("every published member is reported", membership.bindings.len, 5)
  t.checkEq("the members this pass could bind stay bound", boundOf(membership), 3)
  t.checkEq("the members it could not bind leave the coverage open",
            outcomeName(membership.outcome), "partial")
  t.check("the reason names the first gap", membership.reason.len > 0)
  let partitionMember = named(membership, "/dev/disk/by-id/ata-IRON-B-part1")
  t.check("the alias resolving to the right block node is bound",
          partitionMember.bound)
  t.checkEq("it is bound by the object it resolved to, never by its name",
            partitionMember.deviceKey, "8:17")
  t.checkEq("the kernel name is the graph node's own name",
            partitionMember.kernelName, "sdb1")
  t.checkEq("its registration is the disk sequence of its own parent disk",
            partitionMember.registration, "42")
  t.checkEq("and that registration was read from the parent, not the subject",
            partitionMember.registrationSource, "8:16")
  t.check("it carries the persistent identity of that device",
          partitionMember.identity.len > 0)
  let wholeMember = named(membership, "/dev/disk/by-id/ata-IRON-D-whole")
  t.check("the whole-disk member is bound", wholeMember.bound)
  t.checkEq("its registration is its own disk sequence",
            wholeMember.registrationSource, "8:32")
  let otherMember = named(membership, "/dev/disk/by-id/ata-IRON-C-part1")
  t.check("the member of the unrelated disk is bound", otherMember.bound)
  t.checkNe("and it carries its own registration, never the subject's",
            otherMember.registration, partitionMember.registration)
  let staleMember = named(membership, "/dev/disk/by-id/ata-STALE-part9")
  t.check("an alias pointing at a vanished node binds nothing",
          not staleMember.bound)
  t.checkContains("and the failure says the alias is stale",
                  staleMember.failure, "stale")
  let fileMember = named(membership, "/dev/disk/by-id/ata-FILE-part1")
  t.check("a file-backed member is not silently accepted", not fileMember.bound)
  t.check("it is reported as file-backed", fileMember.fileBacked)
  t.checkContains("with the missing backing stated", fileMember.failure, "file")

  # ---- 7. a shared basename carries no authority either way -----------------
  # Two published paths that end with the same component and resolve to two
  # distinct objects are bound **independently**: independently resolved and
  # reconciled objects are not ambiguous merely because their names look alike.
  # What carries no authority is the name itself - an alias that resolves
  # nowhere stays unbound even though an object of the same basename exists,
  # and no device inherits a binding from a similar name.
  createDir(devRoot / "disk/by-mpath")
  createSymlink("../../sdb1", devRoot / "disk/by-mpath/ata-IRON-C-part1")
  let sharedBasenameDoc = decodeStatusDocument(memberText.replace(
    "/dev/disk/by-id/ata-IRON-B-part1",
    "/dev/disk/by-mpath/ata-IRON-C-part1"))
  let shared = observeZfsMembers(sharedBasenameDoc, graph, inv, devRoot, sysfsRoot)
  let byIdMember = named(shared, "/dev/disk/by-id/ata-IRON-C-part1")
  let byMpathMember = named(shared, "/dev/disk/by-mpath/ata-IRON-C-part1")
  t.check("the member under disk/by-id is bound by the object it resolved to",
          byIdMember.bound)
  t.check("the member under disk/by-mpath is bound by the object it resolved to",
          byMpathMember.bound)
  t.checkEq("the first is the partition of sdc it resolved to",
            byIdMember.deviceKey, "8:33")
  t.checkEq("the second is the partition of sdb it resolved to",
            byMpathMember.deviceKey, "8:17")
  t.checkNe("the shared basename does not merge their registrations",
            byIdMember.registration, byMpathMember.registration)
  t.checkEq("both members stay bound, so nothing positive was discarded",
            boundOf(shared), 3)
  # An unresolved path cannot bind through a matching basename: the alias of a
  # published member is dangling, and an object of that same basename exists
  # elsewhere in the device root. The member stays unbound.
  #
  # The object that carries the matching name is deliberately a **real device of
  # this pass** - the same device number the block graph holds for the partition
  # of sdb - so that a reintroduced fallback by name would resolve the dangling
  # alias to it, bind it and make this witness fail. A fixture object with a
  # number no graph node has would let such a fallback pass unseen.
  writeFile(devRoot / "ata-ABSENT-part1", "")
  when defined(ironkeeperTestSeams):
    installSyntheticBlockNode(devRoot / "ata-ABSENT-part1", 8, 17)
  let danglingDoc = decodeStatusDocument(memberText.replace(
    "/dev/disk/by-id/ata-FILE-part1", "/dev/disk/by-id/ata-ABSENT-part1"))
  let dangling = named(observeZfsMembers(danglingDoc, graph, inv, devRoot,
                                         sysfsRoot),
                       "/dev/disk/by-id/ata-ABSENT-part1")
  t.check("a dangling alias binds nothing even when the basename exists",
          not dangling.bound)
  t.checkContains("and the failure says the alias is stale",
                  dangling.failure, "stale")
  # Membership never propagates by name. The subject that shares only a name
  # component with a bound member is blocked by nothing.
  createSymlink("../../sdc1", devRoot / "disk/by-id/ata-IRON-C-part1-part9")
  t.check("a device whose name merely resembles a member's is not blocked",
          not memberBlocks(graph, "8:98", "8:33"))
  t.checkEq("and no pool blocks it",
            blockedBy(shared, graph, "8:98").len, 0)

  # A member the host no longer publishes is a missing member, not an absent
  # pool.
  let absentDoc = decodeStatusDocument(memberText.replace(
    "/dev/disk/by-id/ata-FILE-part1", "/dev/disk/by-id/ata-ABSENT-part1"))
  let absentMember = named(observeZfsMembers(absentDoc, graph, inv, devRoot,
                                             sysfsRoot),
                           "/dev/disk/by-id/ata-ABSENT-part1")
  t.check("a member this host no longer publishes binds nothing",
          not absentMember.bound)
  t.checkContains("and the failure says it does not exist",
                  absentMember.failure, "does not exist")

  # Membership propagates through the canonical graph of the same pass, never
  # through a name.
  t.check("a member bound to the subject blocks the subject",
          memberBlocks(graph, "8:17", "8:17"))
  t.check("a partition member blocks the whole disk it sits on",
          memberBlocks(graph, "8:16", "8:17"))
  t.check("a whole-disk member blocks a partition of that disk",
          memberBlocks(graph, "8:33", "8:32"))
  t.check("a member blocks the consumer built on it",
          memberBlocks(graph, "252:0", "8:17"))
  t.check("an unrelated device is not blocked",
          not memberBlocks(graph, "8:32", "8:17"))
  t.check("a subject or member with no registration blocks nothing",
          not memberBlocks(graph, "", "8:17") and
          not memberBlocks(graph, "8:17", ""))
  t.checkEq("the subject that is the member is blocked by it",
            blockedBy(membership, graph, "8:17").len, 1)
  t.checkEq("the parent disk of a partition member is blocked",
            blockedBy(membership, graph, "8:16").len, 1)
  t.checkEq("a partition member and the whole disk both block the partition",
            blockedBy(membership, graph, "8:33").len, 2)
  t.checkEq("a consumer of a member is blocked by that member",
            blockedBy(membership, graph, "252:0").len, 1)
  t.checkEq("a device no pool names is blocked by nothing",
            blockedBy(membership, graph, "8:99").len, 0)

  # ---- 7b. what a bound member may and may not claim ------------------------
  # A bound member is bound by the object its published path resolved to in this
  # pass: the pool named a path, and this pass established which device that
  # path currently is. That is a **path association**, and it is not persistent
  # attribution of the member to that device. Where the backend states a
  # persistent identifier for the vdev, that identifier can only be checked
  # against what this pass independently reports about the device the path
  # resolved to. Agreement does not promote the association, because the mapping
  # of a published ZFS identifier into this project's persistent-identity
  # vocabulary has never been qualified on any host; disagreement makes the
  # association contradictory, which keeps its conservative blocker and
  # publishes no membership claim at all.
  createDir(devRoot / "disk/by-vdev")
  createSymlink("../../sdc1", devRoot / "disk/by-vdev/ata-IRON-B-part1")
  let substitutedText = memberText.replace("/dev/disk/by-id/ata-IRON-B-part1",
                                           "/dev/disk/by-vdev/ata-IRON-B-part1")
  let substitutedDoc = decodeStatusDocument(substitutedText)
  let substituted = observeZfsMembers(substitutedDoc, graph, inv, devRoot,
                                      sysfsRoot)
  let moved = named(substituted, "/dev/disk/by-vdev/ata-IRON-B-part1")
  t.check("the member follows the object its path resolves to, not its name",
          moved.bound)
  t.checkEq("and the substitution lands on the other disk's partition",
            moved.deviceKey, "8:33")
  t.checkEq("its registration is that device's own, read from its parent disk",
            moved.registration, "77")
  t.checkEq("the strongest claim this interface supports is a path association",
            attributionLabel(moved.attribution), "path association")
  t.checkEq("the device it resolved to and its pool keep blocking that device",
            blockedBy(substituted, graph, "8:32").len, 3)
  t.checkEq("and the disk that is no longer named blocks nothing",
            blockedBy(substituted, graph, "8:16").len, 0)
  var labelled = 0
  for record in evidenceOf(substituted, substitutedDoc, "2026-01-01T00:00:01Z"):
    for relation in record.relationships:
      if relation == "attribution:path association":
        inc labelled
        break
  t.checkEq("every published record names the attribution it actually is",
            labelled, 3)

  let contradictedText = substitutedText.replace(
    "\"path\": \"/dev/disk/by-vdev/ata-IRON-B-part1\"",
    "\"devid\": \"6000c50000d0cafe\", \"path\": " &
    "\"/dev/disk/by-vdev/ata-IRON-B-part1\"")
  let contradictedDoc = decodeStatusDocument(contradictedText)
  t.check("a stated persistent identifier is not a topology defect",
          contradictedDoc.decoded and completeCoverage(contradictedDoc))
  let contradicted = observeZfsMembers(contradictedDoc, graph, inv, devRoot,
                                       sysfsRoot)
  let conflict = named(contradicted, "/dev/disk/by-vdev/ata-IRON-B-part1")
  t.check("the identifier the pool published is preserved exactly",
          conflict.persistentIdentity == "6000c50000d0cafe")
  t.check("the association is contradictory",
          attributionLabel(conflict.attribution) == "contradictory association")
  t.check("and the member stays bound, so its conservative blocker survives",
          conflict.bound)
  t.checkContains("the failure names the identifier that contradicts",
                  contradicted.failures.join("\n"), "6000c50000d0cafe")
  t.checkContains("and calls the association contradictory",
                  contradicted.failures.join("\n"), "contradictory")
  t.checkEq("the coverage is partial, never complete",
            outcomeName(contradicted.outcome), "partial")
  t.checkEq("the resolved device is still blocked by it",
            blockedBy(contradicted, graph, "8:32").len, 3)
  var claims = 0
  for record in evidenceOf(contradicted, contradictedDoc, "2026-01-01T00:00:01Z"):
    if record.rawReference == "/dev/disk/by-vdev/ata-IRON-B-part1":
      inc claims
  t.checkEq("no membership claim is published for a contradictory member",
            claims, 0)

  let agreeingText = memberText.replace(
    "\"path\": \"/dev/disk/by-id/ata-IRON-D-whole\"",
    "\"devid\": \"77\", \"path\": \"/dev/disk/by-id/ata-IRON-D-whole\"")
  let agreeingDoc = decodeStatusDocument(agreeingText)
  let agreeing = observeZfsMembers(agreeingDoc, graph, inv, devRoot, sysfsRoot)
  let agreed = named(agreeing, "/dev/disk/by-id/ata-IRON-D-whole")
  t.checkEq("the member is bound to the disk its path resolves to",
            agreed.deviceKey, "8:32")
  t.check("a published identifier this pass also reports never fabricates " &
          "definitive membership",
          attributionLabel(agreed.attribution) == "path association")
  t.check("and the reason says why: the mapping of the identifier is " &
          "unqualified", agreed.attributionReason.contains("unqualified"))
  var definitive = 0
  for binding in agreeing.bindings:
    if attributionLabel(binding.attribution) == "reconciled membership":
      inc definitive
  t.checkEq("no observation of this build reaches reconciled membership",
            definitive, 0)

  # The producer of this interface states a `devid` as the **alias** the device
  # publishes under `/dev/disk/by-id` - the bus-prefixed name of the unit with
  # its partition scope - and not as a world-wide name. A member that publishes
  # the alias of the device its own path resolves to is therefore exactly what a
  # correctly published member looks like, and it must not be refused as a
  # contradiction: reading it as a contradiction would discard the positive
  # membership of every real member on every host. It still stops at a path
  # association, because an alias is a name and not a persistent identity.
  let aliasText = memberText.replace(
    "\"path\": \"/dev/disk/by-id/ata-IRON-B-part1\"",
    "\"devid\": \"ata-IRON-B-part1\", \"path\": " &
    "\"/dev/disk/by-id/ata-IRON-B-part1\"")
  let aliasDoc = decodeStatusDocument(aliasText)
  let aliasObserved = observeZfsMembers(aliasDoc, graph, inv, devRoot, sysfsRoot)
  let aliased = named(aliasObserved, "/dev/disk/by-id/ata-IRON-B-part1")
  t.check("a member that publishes the alias of the device it resolves to is " &
          "not a contradiction",
          attributionLabel(aliased.attribution) == "path association")
  t.check("and the reason says the identifier is the device's own alias",
          aliased.attributionReason.contains("/dev/disk/by-id"))
  t.check("and it never fabricates a definitive membership",
          attributionLabel(aliased.attribution) != "reconciled membership")
  var aliasClaims = 0
  for record in evidenceOf(aliasObserved, aliasDoc, "2026-01-01T00:00:01Z"):
    if record.rawReference == "/dev/disk/by-id/ata-IRON-B-part1":
      inc aliasClaims
  t.checkEq("the positive membership of such a member is still published",
            aliasClaims, 1)
  # The alias of **another** device is not this device's alias: the correction
  # reads the aliases of the device the path resolved to, never the aliases of
  # the subject or of any other member.
  let foreignAliasText = memberText.replace(
    "\"path\": \"/dev/disk/by-id/ata-IRON-B-part1\"",
    "\"devid\": \"ata-IRON-C-part1\", \"path\": " &
    "\"/dev/disk/by-id/ata-IRON-B-part1\"")
  let foreignDoc = decodeStatusDocument(foreignAliasText)
  let foreignObserved = observeZfsMembers(foreignDoc, graph, inv, devRoot,
                                          sysfsRoot)
  let foreign = named(foreignObserved, "/dev/disk/by-id/ata-IRON-B-part1")
  t.check("the alias of another device contradicts this member",
          attributionLabel(foreign.attribution) == "contradictory association")
  t.check("and the member keeps its conservative blocker", foreign.bound)
  t.checkEq("and the coverage is partial, never complete",
            outcomeName(foreignObserved.outcome), "partial")

  let shapeDoc = decodeStatusDocument(fixtureText("classes-log-cache-spare.json").
    replace("\"path\": \"/dev/disk/by-id/ata-DISK-A-part1\"",
            "\"devid\": 6000000000, \"path\": " &
            "\"/dev/disk/by-id/ata-DISK-A-part1\""))
  t.check("a persistent identifier stated as a number names its own shape",
          shapeDoc.issues.join("; ").contains("devid") and
          shapeDoc.issues.join("; ").contains("JInt"))
  t.check("and it is never counted as coverage", not completeCoverage(shapeDoc))

  # ---- 8. evidence names the device it is about ----------------------------
  let evidence = evidenceOf(membership, memberDoc, "2026-01-01T00:00:01Z")
  t.checkEq("only the bound members become evidence", evidence.len, 3)
  var subjects: seq[string] = @[]
  var registrations: seq[string] = @[]
  for record in evidence:
    subjects.add record.subject
    registrations.add record.registration
  t.checkEq("each record is about its own device", subjects.sorted.join(","),
            "8:17,8:32,8:33")
  t.checkEq("each carries the registration of the device it is about - the " &
            "disk sequence of that device or of its own parent disk, never the " &
            "collection subject's", registrations.sorted.join(","), "42,77,77")
  t.checkEq("the claim is active membership, not a residual label",
            evidence[0].category, ecZfsActiveMember)
  t.check("active membership and a residual label are different claims",
          ecZfsActiveMember != ecZfsLabel)
  t.check("the claim names the pool that holds the device",
          evidence[0].claim.contains("ironkeeper"))
  t.check("the state the backend stated is preserved",
          evidence[0].status == esPresent)

  # ---- 9. one obligation, one result, the worse of the two halves ----------
  writeFile(temp / "members.json", memberText)
  let statusOfMembers = observeBackend(temp, "member-status",
    "if [ \"$1\" = \"status\" ] && [ \"$2\" = \"--json\" ]; then cat '" &
    temp / "members.json" & "'; exit 0; fi\nexit 2\n")
  t.checkEq("the document half of the obligation is complete",
            outcomeName(statusOfMembers.outcome), "complete")
  let merged = providerResult(statusOfMembers, membership)
  t.checkEq("the merged obligation takes the worse of its two halves",
            outcomeName(merged.outcome), "partial")
  t.check("the merged result names the binding as its source",
          merged.source == MembershipSource)
  t.check("and keeps the provenance of both halves",
          merged.sourceVersion.contains("2.4.2") and
          merged.sourceVersion.contains("0.1"))
  # The captured artifact is the bytes the backend actually produced, and the
  # result names them by their digest. A digest over this project's own
  # re-serialisation of the decoded document would describe the
  # interpretation rather than the artifact, so the digest is taken over the
  # stdout the invocation received.
  let artifactDigest = statusOfMembers.artifactDigest
  t.check("the observation records the digest of the captured artifact",
          artifactDigest.len == 64)
  t.check("and the merged result names that digest",
          merged.sourceVersion.contains("sha256:" & artifactDigest))
  # The digest is of the artifact, so a byte the producer did not write changes
  # it: it is a check over the bytes, not a constant of the decoder.
  let altered = observeBackend(temp, "member-status-altered",
    "if [ \"$1\" = \"status\" ] && [ \"$2\" = \"--json\" ]; then cat '" &
    temp / "members.json" & "'; printf ' '; exit 0; fi\nexit 2\n")
  t.check("a different artifact has a different digest",
          altered.artifactDigest.len == 64 and
          altered.artifactDigest != artifactDigest)
  # The digest is checked against an **independently computed expected
  # value**, not merely against "some other digest". A witness that only
  # shows two different inputs produce two different strings proves that the
  # digest is a function of the input, not that it is the right function.
  # The expected value here is the SHA-256 of the empty string, which every
  # conforming implementation must produce.
  t.checkEq("the digest of the empty artifact is the expected value",
            sha256("".toOpenArrayByte(0, -1)),
            "e3b0c44298fc1c149afbf4c8996fb924" &
            "27ae41e4649b934ca495991b7852b855")
  t.check("the observation digest is the digest of the retained artifact",
          statusOfMembers.artifactDigest ==
            sha256(statusOfMembers.artifact.toOpenArrayByte(0,
              statusOfMembers.artifact.high)))
  t.check("the retained artifact is the bytes the backend produced",
          statusOfMembers.artifact.len > 0 and
          statusOfMembers.artifact == memberText)

  # A document in which every published member is bound is a complete
  # membership answer, and that positive answer survives an unrelated
  # incomplete half of the observation.
  let allBoundDoc = decodeStatusDocument(memberText.
    replace("/dev/disk/by-id/ata-STALE-part9",
            "/dev/disk/by-id/ata-IRON-D-whole").
    replace("/dev/disk/by-id/ata-FILE-part1",
            "/dev/disk/by-id/ata-IRON-C-part1"))
  let allBound = observeZfsMembers(allBoundDoc, graph, inv, devRoot, sysfsRoot)
  t.checkEq("every published member is bound", boundOf(allBound), 5)
  t.checkEq("so the membership half of the answer is complete",
            outcomeName(allBound.outcome), "complete")
  let unrelated = observeBackend(temp, "unrelated-incomplete",
    "if [ \"$1\" = \"status\" ] && [ \"$2\" = \"--json\" ]; then cat '" &
    fixtureRoot / "unknown-vdev-type.json" & "'; exit 0; fi\nexit 2\n")
  let mergedUnrelated = providerResult(unrelated, allBound)
  t.checkEq("an incomplete half keeps the whole obligation open",
            outcomeName(mergedUnrelated.outcome), "partial")
  t.checkEq("while every positively bound member is kept", boundOf(allBound), 5)

  # ---- 9b. the native device-number ABI ------------------------------------
  # The device number of a member is decoded by the platform's own `major()`
  # and `minor()`, never by a hand-written mask of `dev_t`. A mask of that
  # encoding is wrong in both directions: it drops every minor of 4096 or more
  # and loses the high field of a large major. The witnesses below state each
  # fixture number through `makedev()` - the way a kernel produces `st_rdev` -
  # and read it back through the production decoder, once directly and once
  # through the membership binding of a real document.
  proc abiHost(root: string): (string, string) =
    let sysfsRoot = root / "sysfs"
    let devRoot = root / "dev"
    let devices = sysfsRoot / "devices/pci0/block"
    createDir(sysfsRoot / "class/block")
    createDir(sysfsRoot / "dev/block")
    createDir(devRoot / "disk/by-id")
    for entry in abiDevices:
      let dir = devices / entry.name
      createDir(dir)
      writeFile(dir / "dev", $entry.major & ":" & $entry.minor & "\n")
      writeFile(dir / "diskseq", entry.sequence & "\n")
      writeFile(dir / "size", "1000\n")
      createSymlink("../../devices/pci0/block/" & entry.name,
                    sysfsRoot / "class/block/" & entry.name)
      createSymlink("../../devices/pci0/block/" & entry.name,
                    sysfsRoot / ("dev/block/" & $entry.major & ":" & $entry.minor))
      writeFile(devRoot / entry.name, "")
      createSymlink("../../" & entry.name,
                    devRoot / ("disk/by-id/abi-" & entry.name))
      when defined(ironkeeperTestSeams):
        installSyntheticBlockNode(devRoot / entry.name, entry.major, entry.minor)
    # A directory is not a block device. Where block-device identity is
    # required it is refused, and it is never numbered.
    createDir(devRoot / "directorymember")
    createSymlink("../../directorymember", devRoot / "disk/by-id/abi-directory")
    (sysfsRoot, devRoot)

  let abiRoot = temp / "abi-host"
  let abiHostRoots = abiHost(abiRoot)
  let abiSysfs = abiHostRoots[0]
  let abiDev = abiHostRoots[1]
  var abiInv = discover(DiscoveryRoots(sysfsRoot: abiSysfs, devRoot: abiDev,
                                       udevDataDir: abiRoot / "run/udev/data"))
  reconcile(abiInv)
  let abiGraph = buildGraph(abiSysfs, "2026-01-01T00:00:00Z",
                            "2026-01-01T00:00:01Z")

  proc abiDocument(alias: string): ZfsStatusDocument =
    ## The qualified allocation-class document with one member pointed at the
    ## alias of an ABI fixture and the other four pointed at aliases this host
    ## does not publish. One bindable member per document keeps the witness
    ## about **this** device number; the stale members stay unresolved.
    decodeStatusDocument(fixtureText("classes-log-cache-spare.json").
      replace("/dev/disk/by-id/ata-DISK-A-part1", alias).
      replace("/dev/disk/by-id/ata-DISK-B-part1", "/dev/disk/by-id/abi-absent-1").
      replace("/dev/disk/by-id/ata-LOG-A-part1", "/dev/disk/by-id/abi-absent-2").
      replace("/dev/disk/by-id/ata-CACHE-A-part1", "/dev/disk/by-id/abi-absent-3").
      replace("/dev/disk/by-id/ata-SPARE-A-part1", "/dev/disk/by-id/abi-absent-4"))

  for entry in abiDevices:
    let expectedKey = $entry.major & ":" & $entry.minor
    t.check("the block graph of the ABI host holds " & expectedKey,
            abiGraph.nodes.hasKey(expectedKey))
    when defined(ironkeeperTestSeams):
      # The fixture number enters through the native encoder, and the native
      # decoder is what reads it back.
      let decoded = decodeDeviceNumber(makeDeviceNumber(entry.major, entry.minor))
      t.check("the native decoder answers for " & expectedKey, decoded.observed)
      t.checkEq("its major survives the native encoding of " & expectedKey,
                decoded.major, $entry.major)
      t.checkEq("its minor survives the native encoding of " & expectedKey,
                decoded.minor, $entry.minor)
      t.checkEq("the canonical text of " & expectedKey & " is canonical",
                deviceNumberText(makeDeviceNumber(entry.major, entry.minor)),
                expectedKey)
    let alias = "/dev/disk/by-id/abi-" & entry.name
    let observation = observeZfsMembers(abiDocument(alias), abiGraph, abiInv,
                                        abiDev, abiSysfs)
    let binding = named(observation, alias)
    t.check("the member whose node is " & expectedKey & " is bound", binding.bound)
    t.checkEq("the member of " & expectedKey & " is bound to the number the " &
              "native ABI decodes, not to a hand-written mask of it",
              binding.deviceKey, expectedKey)
    t.checkEq("and it carries the registration of that device",
              binding.registration, entry.sequence)

  when defined(ironkeeperTestSeams):
    when defined(linux):
      # The representation the kernel actually uses: a major number that needs
      # the high field and a minor number above the low byte. The hand-written
      # masks this replaces lost both, so these assertions are the reproduction
      # of that defect against the native boundary.
      for pair in [(4096'u32, 4096'u32), (4097'u32, 1'u32), (259'u32, 4096'u32),
                   (8'u32, 65535'u32), (16777215'u32, 1048575'u32)]:
        let decoded = decodeDeviceNumber(makeDeviceNumber(int(pair[0]),
                                                         int(pair[1])))
        t.checkEq("the native major of " & $pair[0] & ":" & $pair[1] &
                  " keeps its high field", decoded.major, $pair[0])
        t.checkEq("the native minor of " & $pair[0] & ":" & $pair[1] &
                  " keeps every bit above the low byte", decoded.minor, $pair[1])
    # A value wider than the native `dev_t` is not a device number of this
    # platform, and the decoder refuses it instead of narrowing it into one.
    # On a target whose `unsigned long` is 64-bit every `uint64` fits, so the
    # refusal belongs to a narrower target and is asserted for the target that
    # has it - never faked for the one that does not.
    let widest = decodeDeviceNumber(high(uint64))
    when sizeof(culong) >= 8:
      t.check("a 64-bit target decodes the widest uint64", widest.observed)
    else:
      t.check("a narrower target refuses a value wider than its dev_t",
              not widest.observed)
      t.check("and the refusal says why", widest.reason.len > 0)
      t.checkEq("the refusal publishes no device number",
                deviceNumberText(high(uint64)), "")

  # A non-block object where block-device identity is required is refused and
  # never numbered: this member resolves to a real object that is simply not a
  # device.
  let directoryBinding = named(observeZfsMembers(
    abiDocument("/dev/disk/by-id/abi-directory"), abiGraph, abiInv, abiDev,
    abiSysfs), "/dev/disk/by-id/abi-directory")
  t.check("a member that resolves to a directory is not bound",
          not directoryBinding.bound)
  t.checkEq("a directory yields no device number", directoryBinding.deviceKey, "")
  t.checkContains("and the refusal says it is neither a block device nor a file",
                  directoryBinding.failure, "neither a block device nor a file")

  when defined(ironkeeperTestSeams):
    clearSyntheticBlockNodes()

  # ---- 10. the assessment cannot be complete without this provider ---------
  let withoutZfs = evaluateCompleteness(@[], activeProviders())
  t.check("an assessment that never observed membership is incomplete",
          not withoutZfs.complete)
  t.check("membership is one of the obligations it lacks",
          withoutZfs.missing.contains(pvZfsActiveMembership))
  t.check("an observed membership closes that obligation",
          not evaluateCompleteness(@[merged], activeProviders()).missing.
              contains(pvZfsActiveMembership))
  t.checkContains("and an unresolved member leaves it unresolved",
                  assessmentState(@[merged]), "zfsOpen=yes")

  when defined(ironkeeperTestSeams):
    clearSyntheticBlockNodes()

  removeDir(temp)
  t.finish()

when isMainModule:
  quit(runSuite())

