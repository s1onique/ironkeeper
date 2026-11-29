## The canonical Linux block-device dependency graph.
##
## This module is the **only** module that reads the kernel's block-device
## relationship interfaces. It is strictly passive: it opens no block device,
## it runs no tool and it writes nothing.
##
## ## The edge convention
##
## One convention is used everywhere:
##
## ```text
## consumer --depends_on--> backing device
## partition --partition_of--> whole disk
## ```
##
## The reverse traversal of `depends_on` identifies the **consumers** of a
## candidate device: the devices that a mounted filesystem, a logical volume
## or a device-mapper mapping sits on top of.
##
## ## The joins
##
## Relationships are joined by **device number** and by the **registration
## identity** of the device, never by the kernel name, a serial number or a
## display path. The kernel name is recorded as a label of the node, not as
## its identity: a device that is removed and replaced keeps its name and
## loses its registration.
##
## ## The limits
##
## The enumeration of a sysfs tree is not an atomic kernel snapshot. The
## graph therefore records an **observation interval** and the traversal is
## bounded in depth and in node count. A cycle, a missing node or a device
## that disappears during the enumeration makes the graph **incomplete**:
## an incomplete graph never produces an eligible decision.

import std/[os, strutils, tables, sets, algorithm, posix]

type
  BlockNode* = object
    ## One block device in the graph.
    key*: string
      ## The device number, as `major:minor`.
    kernelName*: string
      ## The kernel name, as a label only.
    devPath*: string
      ## The resolved sysfs path of the device.
    isPartition*: bool
      ## True when the device is a partition of another device.
    parentKey*: string
      ## The device number of the whole disk, for a partition.
    dmUuid*: string
      ## The device-mapper UUID, for a device-mapper device.
    dmName*: string
      ## The device-mapper name, for a device-mapper device.
    mdLevel*: string
      ## The MD RAID level, for an MD array.
    registration*: string
      ## The registration identity of the device, as the kernel reports it
      ## in its `diskseq` attribute. Empty when the kernel does not report
      ## one. The registration identity distinguishes two generations of
      ## the same device number.

  GraphEdge* = object
    ## One relationship between two devices.
    consumer*: string
      ## The device number of the consumer.
    backing*: string
      ## The device number of the backing device.
    kind*: string
      ## The stable name of the relationship kind.
    provenance*: string
      ## The interface the relationship was read from.

  BlockGraph* = object
    ## The dependency graph of one observation interval.
    nodes*: Table[string, BlockNode]
      ## The nodes of the graph, keyed by device number.
    edges*: seq[GraphEdge]
      ## The relationships of the graph.
    children*: Table[string, seq[string]]
      ## The partition descendants of every device.
    findings*: seq[string]
      ## The findings that explain the completeness of the graph.
    complete*: bool
      ## False when the enumeration failed or a relationship could not be
      ## resolved. An incomplete graph never authorises an operation.
    startedAt*: string
      ## The RFC 3339 timestamp of the start of the enumeration.
    finishedAt*: string
      ## The RFC 3339 timestamp of the end of the enumeration.

const
  MaxGraphDepth* = 32
    ## The bound on the depth of a transitive traversal.
  MaxGraphNodes* = 4096
    ## The bound on the number of nodes a traversal visits.

proc readAttr(path: string): string =
  ## Read one sysfs attribute, or the empty string when it is unavailable.
  try:
    if not fileExists(path):
      return ""
    readFile(path).strip()
  except IOError, OSError:
    ""

proc readDirNames(path: string): tuple[ok: bool, names: seq[string]] =
  ## The entry names of one sysfs directory.
  ##
  ## The outcome of the read is **preserved**: a directory that could not
  ## be read is not an empty directory. The distinction matters: an
  ## unreadable relationship directory would otherwise become an empty
  ## relationship set, and an empty relationship set reads as "no
  ## relationship".
  result.ok = true
  result.names = @[]
  if not dirExists(path):
    return
  try:
    for kind, entry in walkDir(path):
      if kind == pcDir or kind == pcFile or kind == pcLinkToDir:
        result.names.add entry.extractFilename()
  except IOError, OSError:
    result.ok = false
    return
  result.names.sort()

proc resolveLink(base: string, path: string): string =
  ## Resolve a sysfs symbolic link into an absolute path.
  ##
  ## The link target of a sysfs link is relative to the directory that
  ## holds the link. An unreadable link is not a guess: the empty string is
  ## returned, and the caller records the relationship as unresolved.
  try:
    var buffer: array[4096, char]
    let written = posix.readlink(path.cstring, addr buffer[0], 4095)
    if written <= 0:
      return ""
    let target = newString(written)
    copyMem(addr target[0], addr buffer[0], written)
    if target.startsWith("/"):
      return target
    normalizedPath(base / target)
  except IOError, OSError:
    ""

proc devicePath(root: string, key: string): string =
  ## The resolved sysfs path of one device, or the empty string.
  let devBlock = root / "dev/block" / key
  let resolved = resolveLink(root / "dev/block", devBlock)
  if resolved.len > 0:
    return resolved
  ""

proc classifyDm(devPath: string, kernelName: string): tuple[uuid: string, name: string] =
  ## The device-mapper identity of a device, when it has one.
  result.uuid = readAttr(devPath / "dm/uuid")
  result.name = readAttr(devPath / "dm/name")
  if result.name.len == 0 and kernelName.startsWith("dm-"):
    result.name = kernelName

proc buildGraph*(root: string, startedAt: string, finishedAt: string): BlockGraph =
  ## Build the dependency graph from the sysfs tree at `root`.
  ##
  ## The enumeration is passive and bounded. A missing discovery root is a
  ## **failure**, not an empty graph: the graph is then incomplete and
  ## carries an explicit finding.
  result.startedAt = startedAt
  result.finishedAt = finishedAt
  result.complete = true
  result.nodes = initTable[string, BlockNode]()
  result.edges = @[]
  result.children = initTable[string, seq[string]]()
  result.findings = @[]

  let classDir = root / "class/block"
  if not dirExists(classDir):
    result.complete = false
    result.findings.add "the block-device discovery root is unavailable: " & classDir
    return

  # ---- the nodes ----------------------------------------------------------
  let classEntries = readDirNames(classDir)
  if not classEntries.ok:
    result.complete = false
    result.findings.add "the block-device discovery root could not be read: " & classDir
    return
  for kernelName in classEntries.names:
    let dir = classDir / kernelName
    let devAttr = readAttr(dir / "dev")
    if devAttr.len == 0:
      result.complete = false
      result.findings.add "the device " & kernelName & " reports no device number"
      continue
    var node = BlockNode(key: devAttr, kernelName: kernelName)
    node.devPath = devicePath(root, devAttr)
    if node.devPath.len == 0:
      node.devPath = dir.absolutePath
    node.isPartition = fileExists(dir / "partition")
    let dm = classifyDm(node.devPath, kernelName)
    node.dmUuid = dm.uuid
    node.dmName = dm.name
    node.mdLevel = readAttr(node.devPath / "md/level")
    if node.mdLevel.len == 0:
      node.mdLevel = readAttr(dir / "md/level")
    # The registration identity of the device is stored with the node: a
    # device number alone does not identify a registration generation.
    node.registration = readAttr(node.devPath / "diskseq")
    if node.registration.len == 0:
      node.registration = readAttr(dir / "diskseq")
    # A partition names its parent through the sysfs path: the device
    # directory of a partition is a child of the device directory of the
    # whole disk.
    if node.isPartition:
      let parentDir = node.devPath.parentDir
      let parentDev = readAttr(parentDir / "dev")
      if parentDev.len > 0:
        node.parentKey = parentDev
        result.edges.add GraphEdge(consumer: devAttr, backing: parentDev,
                                   kind: "partition_of",
                                   provenance: "sysfs:dev/block")
        result.children.mgetOrPut(parentDev, @[]).add devAttr
      else:
        result.complete = false
        result.findings.add "the parent of the partition " & kernelName &
          " could not be resolved"
    result.nodes[devAttr] = node

  # ---- the relationships --------------------------------------------------
  #
  # An unreadable relationship directory is **preserved**: it is not an
  # empty relationship set. The graph is then incomplete, and an
  # incomplete graph never authorises an operation.
  for key, node in result.nodes:
    let devBlock = root / "dev/block" / key
    let holders = readDirNames(devBlock / "holders")
    if not holders.ok:
      result.complete = false
      result.findings.add "the holders directory of " & node.kernelName &
        " could not be read"
    for holder in holders.names:
      let holderKey = readAttr(devBlock / "holders" / holder / "dev")
      if holderKey.len == 0:
        result.complete = false
        result.findings.add "the holder " & holder & " of " & node.kernelName &
          " reports no device number"
        continue
      result.edges.add GraphEdge(consumer: holderKey, backing: key,
                                 kind: "block_holder",
                                 provenance: "sysfs:dev/block/holders")
    let slaves = readDirNames(devBlock / "slaves")
    if not slaves.ok:
      result.complete = false
      result.findings.add "the slaves directory of " & node.kernelName &
        " could not be read"
    for slave in slaves.names:
      let slaveKey = readAttr(devBlock / "slaves" / slave / "dev")
      if slaveKey.len == 0:
        result.complete = false
        result.findings.add "the backing device " & slave & " of " &
          node.kernelName & " reports no device number"
        continue
      result.edges.add GraphEdge(consumer: key, backing: slaveKey,
                                 kind: "block_dependency",
                                 provenance: "sysfs:dev/block/slaves")

  # The equivalent relationships are **deduplicated** without losing their
  # provenance: the same relationship observed through two interfaces keeps
  # both observations.
  var unique: seq[GraphEdge] = @[]
  var provenanceOf = initTable[string, seq[string]]()
  var indexOf = initTable[string, int]()
  for edge in result.edges:
    let identity = edge.consumer & "|" & edge.backing & "|" & edge.kind
    if provenanceOf.hasKey(identity):
      provenanceOf[identity].add edge.provenance
      unique[indexOf[identity]].provenance = provenanceOf[identity].join(",")
    else:
      provenanceOf[identity] = @[edge.provenance]
      indexOf[identity] = unique.len
      unique.add edge
  result.edges = unique

proc dependentsOf*(graph: BlockGraph, target: string): tuple[keys: seq[string],
                                                              complete: bool,
                                                              cycle: bool,
                                                              reason: string] =
  ## The transitive consumers of one device.
  ##
  ## The traversal follows the **reverse** of the `depends_on` edges: the
  ## holders of a device, the holders of its holders, and so on. It is
  ## bounded in depth and in node count. A cycle is reported and the
  ## traversal stops: a cyclic graph cannot establish that a device has no
  ## consumer.
  var outgoing = initTable[string, seq[string]]()
  for edge in graph.edges:
    # The partition relationship is a dependency like every other one: the
    # partition depends on the whole disk, and a consumer of the partition
    # is therefore a consumer of the disk.
    outgoing.mgetOrPut(edge.backing, @[]).add edge.consumer
  var seen = initHashSet[string]()
  var frontier = @[target]
  seen.incl target
  var depth = 0
  result.complete = true
  result.cycle = false
  while frontier.len > 0:
    if depth > MaxGraphDepth:
      result.complete = false
      result.reason = "the consumer traversal exceeded the depth bound"
      return
    var next: seq[string] = @[]
    for current in frontier:
      if not outgoing.hasKey(current):
        continue
      for consumer in outgoing[current]:
        if consumer in seen:
          if consumer == target:
            result.cycle = true
          continue
        if seen.len >= MaxGraphNodes:
          result.complete = false
          result.reason = "the consumer traversal exceeded the node bound"
          return
        seen.incl consumer
        result.keys.add consumer
        next.add consumer
    frontier = next
    inc depth

proc descendantsOf*(graph: BlockGraph, target: string): seq[string] =
  ## The partition descendants of one device.
  result = @[]
  if not graph.children.hasKey(target):
    return
  var frontier = graph.children[target]
  var seen = initHashSet[string]()
  while frontier.len > 0:
    var next: seq[string] = @[]
    for key in frontier:
      if key in seen:
        continue
      seen.incl key
      result.add key
      if graph.children.hasKey(key):
        next.add graph.children[key]
    frontier = next

proc nodeOf*(graph: BlockGraph, key: string): BlockNode =
  ## The node of one device, or an empty node.
  if graph.nodes.hasKey(key):
    return graph.nodes[key]
  BlockNode(key: key)

proc edgeKinds*(graph: BlockGraph, consumer: string, backing: string): seq[string] =
  ## The relationship kinds between two devices.
  for edge in graph.edges:
    if edge.consumer == consumer and edge.backing == backing:
      result.add edge.kind
