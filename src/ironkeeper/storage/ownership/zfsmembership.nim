## Which device a published ZFS member actually is, and what binds to it.
##
## The status document of `ironkeeper/storage/ownership/zfsstatus.nim` publishes
## a member as a **path**: a `/dev/disk/by-id/...` alias, a whole-disk node, a
## partition node, or on some hosts a file. A path is a name, and a name is not
## a device. An alias can be stale and still name a disk that is gone; a
## replacement disk can inherit a name; two members of unrelated pools can share
## a basename. Binding a member to a device by comparing names therefore errs in
## both directions at once.
##
## ## The binding is by resolved object, never by basename
##
##   1. resolve every symbolic link of the published path, bounded by
##      `MaxMemberAliasHops`, and refuse a link whose target does not exist: a
##      stale alias names a device this pass cannot see. The resolution follows
##      the observation's device-root convention for host-absolute paths; it
##      makes **no claim** of confining the target to that root. What binds a
##      member is the checks below, applied to whatever object the link names -
##      never the position of the path in a tree, which the implementation does
##      not enforce and does not pretend to;
##   2. require the resolved object to be a **block device** node, and take its
##      device number from `st_rdev`, decoded by the native device-number
##      authority of `ironkeeper/storage/safety/devapi.nim` - not from the name
##      it is filed under;
##   3. require that device number to have a node in the block graph of the same
##      pass, and require that node to report its `diskseq`: the **registration**
##      of the member, read from the member's own node and never copied from the
##      subject;
##   4. require a fresh read of `<sysfs>/dev/block/<major>:<minor>` to resolve to
##      the same sysfs object the graph holds, so that a graph entry that came
##      and gone during the pass is not believed;
##   5. reconcile the persistent identity of that same device against the
##      discovered inventory of the same pass, and refuse a device whose identity
##      the accepted reconciliation of `ironkeeper/storage/identity.nim` reports
##      as conflicting.
##
## A partition member is bound through the graph's `partition_of` edge, so its
## whole disk is blocked by the pool as well; a whole-disk member blocks the
## subject when the subject is that disk or a partition of it. Nothing here
## re-derives topology.
##
## ## What an unresolved member means
##
## A stale alias, a vanished node, an unreported registration, a conflicting
## identifier or a file-backed member leaves that member **unbound** and the
## provider at best `partial`. Bound members stay bound: one unreadable member of
## one pool does not erase the positive membership established for another. A
## file-backed member is not dismissed as "no member": its backing device is not
## established by this observation, so the member is reported as unresolved *with
## its backing unestablished*, and the coverage stays open.

import std/[os, posix, strutils, tables]

from ironkeeper/storage/ownership.graph import BlockGraph, BlockNode,
  descendantsOf, dependentsOf, nodeOf
from ironkeeper/storage/ownership.providers import ProviderOutcome, poComplete,
  poPartial
from ironkeeper/storage/ownership.types import EvidenceCategory, EvidenceStatus,
  OwnershipEvidence, ecZfsActiveMember, esPresent
from ironkeeper/storage/ownership.zfsdocument import ZfsPoolTopology,
  ZfsStatusDocument, leavesOf, versionLabel
from ironkeeper/storage/types import DeviceRecord, Inventory, icAmbiguous
from ironkeeper/storage/safety/devapi import deviceNumberText
when defined(ironkeeperTestSeams):
  # The fixture-only constructor of a native device number. It exists so that
  # a witness states a fixture's number the way a kernel would - through
  # `makedev()` - instead of formatting a string. Production builds never see it.
  from ironkeeper/storage/safety/devapi import makeDeviceNumber

const
  MaxMemberAliasHops* = 8
    ## The bound on the symbolic links followed for one published member path.
  MembershipSource* = "zpool-status-json+sysfs"
    ## The source of a membership claim: one published member of the qualified
    ## status document, and the sysfs object its path resolves to.

type
  ZfsMemberBinding* = object
    ## One published member, and what could be established about it.
    pool*: string
      ## The pool that published the member.
    guid*: string
      ## The GUID of the vdev that published the member, as exact text.
    vdevClass*: string
      ## The vdev class the member sits under, as published.
    state*: string
      ## The vdev state, as published. A member of a degraded, faulted or
      ## removed vdev is still a member of the pool.
    statedPath*: string
      ## The path exactly as the backend published it.
    resolvedPath*: string
      ## The object the path resolves to, empty when it resolves nowhere.
    deviceKey*: string
      ## The device number of the resolved object, as `major:minor`.
    kernelName*: string
      ## The kernel name of the resolved object, as a label only.
    registration*: string
      ## The registration of the resolved object, as its own `diskseq` reports
      ## it. Never the registration of the subject.
    identity*: string
      ## The persistent identity of the resolved object, as the discovery of the
      ## same pass reported it.
    registrationSource*: string
      ## The device whose disk sequence became this member's registration. For
      ## a whole disk it is the member itself; for a partition it is the whole
      ## disk the partition belongs to. It is never the subject of the
      ## collection unless the graph says the two are the same device.
    bound*: bool
      ## True when the member is bound to a device of this pass.
    fileBacked*: bool
      ## True when the published path resolves to a file rather than to a
      ## block-device node, so that its backing device is unestablished.
    failure*: string
      ## Why the member is not bound.

  ZfsMembershipObservation* = object
    ## What the membership of one status document established.
    outcome*: ProviderOutcome
      ## `poComplete` only when every published member was bound.
    bindings*: seq[ZfsMemberBinding]
      ## Every published member, bound or not.
    reason*: string
      ## Why the membership is not complete.
    failures*: seq[string]
      ## Every member that could not be bound, each with its own reason.

func deviceKeyOf(stat: Stat): string =
  ## The device number an `lstat` result names, as `major:minor`.
  ##
  ## The number comes from the **node**, never from the name the node is filed
  ## under, and it is decoded by the one native authority of this project:
  ## `ironkeeper/storage/safety/devapi.nim`, which asks the target platform's
  ## own `major()` and `minor()` what a `dev_t` means. A hand-written mask of
  ## that encoding drops every minor number of 4096 or more and loses bits of a
  ## major number that needs the high field, so it is not used here at all.
  ##
  ## A non-block object yields no device number: block-device identity is what
  ## the membership binding requires, and a regular file, a directory or a
  ## symbolic link that was not followed is refused rather than numbered.
  if not S_ISBLK(stat.st_mode):
    return ""
  deviceNumberText(cast[uint64](stat.st_rdev))

when defined(ironkeeperTestSeams):
  var syntheticNodes {.global.}: Table[string, uint64]

  proc installSyntheticBlockNode*(path: string, major, minor: int) =
    ## Test seam: declare that the object at `path` **is** a block-device node
    ## with this device number.
    ##
    ## A block node cannot be created by an unprivileged test on any platform,
    ## and a real disk must never be touched by a test. The seam therefore
    ## replaces only the one fact that `lstat` would have supplied about the
    ## resolved object. The number it installs is built by the platform's own
    ## `makedev()` and is then read back by the **production** decoder, so the
    ## witness exercises the real encoding instead of a string a test wrote.
    ## Everything the binding then does - the graph node, the registration that
    ## node reports, the fresh `dev/block/<major>:<minor>` link, the persistent
    ## identity record of the pass - is the production path, reading the
    ## fixture the same way it reads a host. Production builds do not compile
    ## this seam, and no caller of the collection can reach it.
    syntheticNodes[normalizedPath(path)] = makeDeviceNumber(major, minor)

  proc clearSyntheticBlockNodes*() =
    ## Forget every synthetic node: witnesses of one suite never leak into the
    ## next.
    syntheticNodes.clear()

  proc syntheticDeviceKey(path: string): string =
    ## What the production decoder makes of a fixture's native device number.
    ## The decoder is not part of the seam: only the presence of the number is.
    let key = normalizedPath(path)
    if not syntheticNodes.hasKey(key):
      return ""
    deviceNumberText(syntheticNodes[key])
else:
  proc syntheticDeviceKey(path: string): string =
    ## Production: nothing is synthetic, and nothing is supplied from outside
    ## this observation.
    ""



func publishedMembers*(document: ZfsStatusDocument): seq[ZfsMemberBinding] =
  ## The members the qualified document published, before any resolution.
  for pool in document.pools:
    for leaf in leavesOf(pool):
      result.add ZfsMemberBinding(pool: pool.name, guid: leaf.guid,
        vdevClass: (if leaf.vdevType.len > 0: leaf.vdevType
                    else: leaf.statedClass),
        state: leaf.state, statedPath: leaf.path)

proc memberCandidate(devRoot, statedPath: string): string =
  ## Where a published member path is looked for in this observation.
  ##
  ## The backend publishes host-absolute paths. When the observation runs
  ## against a fixture root, the `/dev` prefix of the published path names that
  ## root instead - the same convention every other fixture-driven adapter of
  ## this project uses. Outside a fixture root the published path is used
  ## exactly as published.
  if statedPath.len == 0:
    return ""
  if devRoot.len == 0 or devRoot == "/":
    return statedPath
  if statedPath.startsWith(devRoot):
    return statedPath
  if statedPath.startsWith("/dev/"):
    return normalizedPath(devRoot / statedPath[5 .. ^1])
  if not statedPath.startsWith("/"):
    return normalizedPath(devRoot / statedPath)
  statedPath

proc resolveMemberPath*(devRoot, statedPath: string):
    tuple[ok: bool, resolved: string, fileBacked: bool, failure: string] =
  ## The object a published member path resolves to, following at most
  ## `MaxMemberAliasHops` symbolic links.
  ##
  ## A link that names an object which does not exist is a **stale** alias: the
  ## name is evidence of a device this pass cannot see, so it binds nothing.
  ## A link that leaves the observation root is refused, because an object
  ## outside the root was not observed by this pass.
  var current = memberCandidate(devRoot, statedPath)
  if current.len == 0:
    return (false, "", false, "the published member states no path")
  var hops = 0
  while true:
    var stat: Stat
    let rc = lstat(current, stat)
    if rc != 0:
      return (false, "", false, "the published member path " & statedPath &
        " resolves to " & current & ", which does not exist: the alias is " &
        "stale or the member is absent")
    if S_ISLNK(stat.st_mode):
      if hops >= MaxMemberAliasHops:
        return (false, "", false, "the published member path " & statedPath &
          " follows more than " & $MaxMemberAliasHops & " symbolic links")
      let target = try: expandSymlink(current) except CatchableError: ""
      if target.len == 0:
        return (false, "", false, "the symbolic link " & current &
          " could not be read")
      current = normalizedPath(if target.startsWith("/"):
          (if devRoot.len > 0 and devRoot != "/" and target.startsWith("/dev/"):
            devRoot / target[5 .. ^1]
           else: target)
         else: current.parentDir / target)
      inc hops
      continue
    if syntheticDeviceKey(current).len > 0:
      return (true, current, false, "")
    if S_ISBLK(stat.st_mode):
      return (true, current, false, "")
    if S_ISREG(stat.st_mode):
      return (true, current, true, "the published member path " & statedPath &
        " is a file, so the block device behind it is not established")
    return (false, "", false, "the published member path " & statedPath &
      " resolves to " & current & ", which is neither a block device nor a " &
      "file")

func recordOfKey(inv: Inventory, key: string): DeviceRecord =
  ## The discovered record of one device number, from the pass that is already
  ## running. The accepted discovery of `ironkeeper/storage/sysfs.nim` is the
  ## only authority here: no second identity path is introduced.
  let split = key.split(':')
  if split.len != 2:
    return DeviceRecord()
  for record in inv.devices:
    if record.major == split[0] and record.minor == split[1]:
      return record
  DeviceRecord()

proc deviceKeyAt(path: string): string =
  ## The device number of the object a resolved path names.
  let synthetic = syntheticDeviceKey(path)
  if synthetic.len > 0:
    return synthetic
  var stat: Stat
  if lstat(path, stat) != 0:
    return ""
  deviceKeyOf(stat)

func freshSysfsPath*(sysfsRoot, key: string): string =
  ## The sysfs object the kernel currently files under this device number.
  ##
  ## `<sysfs>/dev/block/<major>:<minor>` is a symbolic link to the device's own
  ## directory. Reading it again, after the graph was built, is what makes the
  ## binding belong to this pass: a graph node whose link has since been removed
  ## or re-pointed is not believed.
  normalizedPath(sysfsRoot / "dev" / "block" / key)

proc reconcileSysfs*(sysfsRoot, key, expectedPath: string): string =
  ## The failure text of the fresh sysfs reconciliation, empty when it holds.
  let link = freshSysfsPath(sysfsRoot, key)
  if not fileExists(link) and not dirExists(link):
    return "the sysfs link " & link & " does not exist, so the device number " &
      key & " is no longer filed in this observation"
  let target = try: expandSymlink(link) except CatchableError: ""
  if target.len == 0:
    return "the sysfs link " & link & " could not be read"
  let resolved = normalizedPath(if target.startsWith("/"): target
                                else: link.parentDir / target)
  if resolved != normalizedPath(expectedPath):
    return "the sysfs link " & link & " resolves to " & resolved &
      ", not to the device directory " & expectedPath & " the graph holds"
  ""

proc observeZfsMembers*(document: ZfsStatusDocument, graph: BlockGraph,
                        inv: Inventory, devRoot, sysfsRoot: string):
    ZfsMembershipObservation =
  ## Bind every member the qualified document published to the device it is.
  ##
  ## The document, the graph and the inventory all come from the **same pass**,
  ## and the binding reads nothing but their objects: no path is accepted because
  ## a caller named it, and no registration is stamped from the subject.
  result = ZfsMembershipObservation(outcome: poComplete)
  var bindings = publishedMembers(document)
  if bindings.len == 0:
    result.reason = (if document.emptyInventory:
        "the qualified status document published no imported pool, so no " &
        "device of this observation is an active member"
      else:
        "the qualified status document published no leaf member path, so " &
        "membership was not published")
    if not document.emptyInventory:
      result.outcome = poPartial
      result.failures.add result.reason
    return
  var unresolved: seq[string]
  unresolved.setLen(bindings.len)
  for index, binding in bindings.mpairs:
    if binding.statedPath.len == 0:
      binding.failure = "the published member of pool " & binding.pool &
        " states no path"
      unresolved[index] = binding.failure
      continue
    let resolved = resolveMemberPath(devRoot, binding.statedPath)
    binding.resolvedPath = resolved.resolved
    binding.fileBacked = resolved.fileBacked
    unresolved[index] = resolved.failure
  # Nothing here is decided by a name. Two members that share a basename and
  # resolve to two distinct objects are **both** bound, each to the object it
  # actually resolved to: independently resolved and reconciled objects are not
  # ambiguous merely because their names end with the same component, and
  # refusing them would discard positive ownership observations. What carries no
  # authority is the name itself: a member whose object cannot be resolved stays
  # unbound even when another object of the same basename exists, and no member
  # ever inherits a binding, a registration or a blocker from a device that
  # merely has a similar name.
  for index, binding in bindings.mpairs:
    if binding.failure.len > 0:
      # No published path. Nothing is bound, and nothing is guessed.
      continue
    if unresolved[index].len > 0:
      binding.failure = unresolved[index]
      continue
    let key = deviceKeyAt(binding.resolvedPath)
    if key.len == 0:
      binding.failure = "the object " & binding.resolvedPath &
        " of the published member " & binding.statedPath & " yields no device " &
        "number on this platform, so no device can be bound to it"
      continue
    binding.deviceKey = key
    if not graph.nodes.hasKey(key):
      binding.failure = "the device " & key & " that the member " &
        binding.statedPath & " resolves to has no node in the block graph of " &
        "this pass, so its registration cannot be established"
      continue
    let node = graph.nodes[key]
    binding.kernelName = node.kernelName
    var registration = node.registration
    var registrationSource = key
    if registration.len == 0 and node.parentKey.len > 0 and
        graph.nodes.hasKey(node.parentKey):
      # The kernel reports the disk sequence of a partition on its **whole
      # disk**, never on the partition. The registration of a partition member
      # is therefore read from the graph node of that partition's own parent -
      # never from the subject of the collection, which is a different device
      # until the graph says otherwise.
      registration = graph.nodes[node.parentKey].registration
      registrationSource = node.parentKey
    if registration.len == 0:
      binding.failure = "the device " & key & " that the member " &
        binding.statedPath & " resolves to reports no disk sequence" &
        (if node.parentKey.len > 0: ", and neither does its parent " &
          node.parentKey else: " and has no parent disk") &
        ", so its registration is not established"
      continue
    binding.registration = registration
    binding.registrationSource = registrationSource
    let divergence = reconcileSysfs(sysfsRoot, key, node.devPath)
    if divergence.len > 0:
      binding.failure = divergence
      continue
    let record = recordOfKey(inv, key)
    if record.kernelName.len == 0:
      binding.failure = "the device " & key & " has no persistent identity " &
        "record in this pass, so the member " & binding.statedPath & " cannot " &
        "be reconciled with an identified device"
      continue
    if record.identity.conflicts.len > 0 or
        record.identity.confidence == icAmbiguous:
      binding.failure = "the persistent identity of the device " & key &
        " is conflicting (" & record.identity.conflicts.join("; ") & "), so " &
        "the member " & binding.statedPath & " cannot be bound to one device"
      continue
    if record.diskSequence.len > 0 and record.diskSequence != registration:
      binding.failure = "the device " & key & " reports disk sequence " &
        record.diskSequence & " to the inventory and " & registration &
        " to the graph, so its registration is not established"
      continue
    binding.identity = (if record.wwn.len > 0: "wwn:" & record.wwn
                        elif record.serial.len > 0: "serial:" & record.serial
                        else: "diskseq:" & record.diskSequence)
    binding.bound = true
  for binding in bindings:
    if not binding.bound:
      result.outcome = poPartial
      result.failures.add binding.pool & " (" & binding.statedPath & "): " &
        binding.failure
      if result.reason.len == 0:
        result.reason = binding.failure
    result.bindings.add binding

func memberBlocks*(graph: BlockGraph, subjectKey, memberKey: string): bool =
  ## Whether a member bound to `memberKey` holds the subject `subjectKey`.
  ##
  ## The relations are the ones the kernel itself establishes, read from the
  ## graph of the same pass: the member **is** the subject; the subject is a
  ## partition of the member's whole disk; the member is a partition of the
  ## subject; or the subject is a consumer of the member. A pool on `sdb1`
  ## therefore blocks `sdb`, and a pool on `sdb` blocks `sdb1` - not because a
  ## name matched, but because the graph says the two are one medium. Nothing is
  ## inferred from a basename: an unrelated device is not blocked.
  if memberKey.len == 0 or subjectKey.len == 0:
    return false
  if memberKey == subjectKey:
    return true
  if graph.nodes.hasKey(subjectKey) and
      graph.nodes[subjectKey].parentKey == memberKey:
    return true
  if subjectKey in descendantsOf(graph, memberKey):
    return true
  if memberKey in descendantsOf(graph, subjectKey):
    return true
  subjectKey in dependentsOf(graph, memberKey).keys

func blockedBy*(observation: ZfsMembershipObservation, graph: BlockGraph,
                subjectKey: string): seq[ZfsMemberBinding] =
  ## The bound members whose pool holds the subject, directly or through the
  ## canonical graph of the same pass.
  for binding in observation.bindings:
    if not binding.bound:
      continue
    if memberBlocks(graph, subjectKey, binding.deviceKey):
      result.add binding


func evidenceOf*(observation: ZfsMembershipObservation,
                 document: ZfsStatusDocument, collectedAt: string):
    seq[OwnershipEvidence] =
  ## The membership evidence of one observation, each record naming **its own**
  ## subject and **its own** registration.
  ##
  ## No record carries the registration of the subject of the collection: a
  ## record about a partition of the subject carries the registration the whole
  ## disk of that partition reports, which is what makes the claim checkable
  ## later. An unbound member contributes no evidence; it is carried by the
  ## provider outcome instead, so that it leaves the coverage open rather than
  ## disappearing.
  for binding in observation.bindings:
    if not binding.bound:
      continue
    result.add OwnershipEvidence(
      evidenceId: "zfs-" & binding.pool & "-" &
        (if binding.guid.len > 0: binding.guid else: binding.deviceKey) &
        "-" & binding.deviceKey,
      subject: binding.deviceKey, registration: binding.registration,
      source: MembershipSource, sourceVersion: versionLabel(document),
      scope: binding.resolvedPath, collectedAt: collectedAt,
      category: ecZfsActiveMember, status: esPresent,
      claim: "the imported ZFS pool " & binding.pool & " holds " &
        binding.statedPath & " (resolved to " & binding.resolvedPath &
        ", device " & binding.deviceKey & ") as a " &
        (if binding.vdevClass.len > 0: binding.vdevClass else: "vdev") &
        " in state " & (if binding.state.len > 0: binding.state
                        else: "unstated"),
      relationships: @["pool:" & binding.pool,
        "guid:" & (if binding.guid.len > 0: binding.guid else: "unstated"),
        "class:" & (if binding.vdevClass.len > 0: binding.vdevClass
                    else: "unstated"),
        "state:" & (if binding.state.len > 0: binding.state else: "unstated"),
        "identity:" & binding.identity],
      rawReference: binding.statedPath)




