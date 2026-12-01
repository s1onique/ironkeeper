## The versioned document of `zpool status -j`, decoded as it is documented.
##
## This module is **pure**: it reads no file, runs no tool and reads no clock.
## It turns the text one bounded invocation produced into typed structure, and
## it refuses a document that is not the qualified contract. The interface is
## the one OpenZFS documents and ships:
##
## ```text
## { "output_version": { "command": "zpool status",
##                       "vers_major": 0, "vers_minor": 1 },
##   "pools": { "<pool name>": { "name": ..., "state": ..., "pool_guid": ...,
##                              "vdevs": { "<vdev name>": { ... } },
##                              "special": { ... }, "dedup": { ... } } } }
## ```
##
## ## What the qualified contract is, and what it is not
##
## The `pools` container and every vdev container are **objects keyed by
## name**, not arrays. `--json-flat-vdevs` publishes a different shape and is
## not qualified here, so an array-shaped vdev container is a refusal, never a
## second supported path. `--json-int` publishes numbers as JSON integers and
## is likewise unqualified, so a GUID stated as an integer is refused: a GUID
## is a 64-bit identifier and this build keeps its **exact text**.
##
## The document version is `output_version.command` together with `vers_major`
## and `vers_minor`. The qualified document version is 0.1 of the command
## `zpool status`: that is what the OpenZFS 2.3 and 2.4 manual pages show and
## what a real 2.4.2 utility produces. A document whose version is missing,
## unknown or different is **not decoded**, because the shape of an unqualified
## version is unknown, and an unknown shape read as a known one is how a false
## negative about pool membership is born.
##
## A document that has no pools at all is a **qualified empty inventory**: the
## utility spoke, and it said that no pool is imported. That is a positive
## observation, and it is kept apart from a backend that never answered.
##
## ## Bounds
##
## Pools, nodes and depth are bounded **across the whole document**, not per
## pool: a document that stays inside the bound for every pool and exceeds it
## overall still exceeds it. A bound that is reached truncates the traversal,
## and a truncated traversal is an incomplete observation.
##
## ## Completeness
##
## The decoder never claims completeness over a part of the topology it could
## not read. Unknown vdev classes, unknown pool-level containers, structural
## nodes without children, contradictory names and malformed containers are
## each recorded as an issue. Positively decoded members are **kept** even when
## an unrelated part of the topology is incomplete, so that one damaged pool
## cannot erase the membership that was actually observed in another.

import std/[json, tables]

from ironkeeper/json/strictjson import parseStrict

const
  SupportedDocumentCommand* = "zpool status"
    ## The command the qualified document states it is the output of.
  SupportedDocumentMajor* = 0
    ## The qualified major of the document version.
  SupportedDocumentMinor* = 1
    ## The qualified minor of the document version.
  MaxDocumentPools* = 256
    ## The bound on the pools one document may publish.
  MaxDocumentNodes* = 2048
    ## The bound on the vdev nodes one document may publish **in total**.
  MaxDocumentDepth* = 16
    ## The bound on the nesting of one pool configuration.
  ZfsPoolContainerKey* = "vdevs"
    ## The pool-level container of the ordinary data topology.
  AllocationClasses* = ["normal", "special", "dedup", "log", "cache", "spare"]
    ## The allocation classes the qualified contract publishes. A pool states
    ## the class of a vdev with `class` and may publish the members of a class
    ## in a pool-level container named after it.
  StructuralVdevTypes* = ["root", "mirror", "raidz", "draid", "special",
    "dedup", "log", "cache", "spare", "heterogeneous", "internal"]
    ## The structural classes the qualified contract publishes above its
    ## leaves. `raidz` is a structural class of its own: the 2.x document does
    ## not spell the redundancy level into the type.
  LeafVdevTypes* = ["disk", "file", "partition", "swap"]
    ## The classes that name a member this provider can attempt to resolve.
    ## `file` names a file-backed vdev whose backing storage this provider
    ## cannot establish; it is a member of the pool, never a block device.

type
  ZfsVdevNode* = object
    ## One vdev of one pool, exactly as the qualified document stated it.
    key*: string
      ## The object key the utility used for this node.
    name*: string
      ## The `name` the node itself states, empty when it states none.
    vdevType*: string
      ## The `vdev_type` the node states. Empty when the document states none,
      ## which the contract permits of a pool's root node.
    guid*: string
      ## The `guid` as **exact text**, empty when the node states none.
    state*: string
      ## The state the node states.
    statedClass*: string
      ## The `class` the node states, empty when it states none.
    path*: string
      ## The member path the node states, empty when it states none.
    persistentIdentity*: string
      ## A persistent identifier the backend published **for this vdev** - the
      ## `devid` of OpenZFS - preserved as exact text, empty when none was
      ## published. Recording it is not qualifying it: the mapping from the ZFS
      ## identifier vocabulary to this project's accepted persistent-identity
      ## vocabulary has never been qualified, so this value can contradict an
      ## observation but can never on its own attribute a member definitively.
    depth*: int
      ## The depth of this node within its pool, counting from one.
    pool*: string
      ## The pool this node belongs to.
    container*: string
      ## The pool-level container this node was reached from: `vdevs` or the
      ## name of an allocation class.
    parents*: seq[string]
      ## The structural nodes above this node, outermost first.
    children*: seq[ZfsVdevNode]
      ## The nodes below this node.
  ZfsPoolTopology* = object
    ## The topology of one imported pool.
    key*: string
      ## The key the pools container used for this pool.
    name*: string
      ## The name the pool states.
    guid*: string
      ## The pool GUID as exact text.
    state*: string
      ## The pool state the document states.
    containers*: seq[string]
      ## The pool-level vdev containers this document published.
    unknownContainers*: seq[string]
      ## The pool-level containers this contract does not qualify.
    roots*: seq[ZfsVdevNode]
      ## The nodes of the ordinary data topology.
    classes*: Table[string, seq[ZfsVdevNode]]
      ## The nodes of each additional allocation-class container.
  ZfsStatusDocument* = object
    ## The decoded form of one status document.
    decoded*: bool
      ## True when the document was the qualified contract and was decoded. A
      ## document that was not decoded establishes nothing at all.
    emptyInventory*: bool
      ## True when the qualified document published **no** imported pool. This
      ## is a positive observation of an empty inventory, and it is never the
      ## same thing as a backend that could not be reached.
    command*: string
      ## The command the document says it is the output of.
    major*: int
      ## The major of the document version the document states.
    minor*: int
      ## The minor of the document version the document states.
    versionStated*: bool
      ## True when the document stated a version at all.
    pools*: seq[ZfsPoolTopology]
      ## The imported pools the document published.
    nodeCount*: int
      ## The vdev nodes decoded across the whole document.
    maxDepth*: int
      ## The deepest node decoded across the whole document.
    leafCount*: int
      ## The descendant leaves decoded across the whole document.
    truncated*: bool
      ## True when a bound stopped the traversal, so the topology the document
      ## publishes was not read completely.
    unknownVdevTypes*: seq[string]
      ## The vdev classes and classes-of-nodes this contract does not qualify.
    unknownContainers*: seq[string]
      ## The containers this contract does not qualify.
    issues*: seq[string]
      ## Every decoding issue, in the order the decoder met them.

type
  DecodeState = object
    ## The traversal state of one document. The bounds are **global**, so they
    ## are carried here rather than counted per pool.
    nodes: int
    depth: int
    truncated: bool
    unknownTypes: seq[string]
    unknownContainers: seq[string]
    issues: seq[string]

func statedText(node: JsonNode, key: string): string =
  ## The text one member of an object states, or the empty text. A value of
  ## another type is not read as text: the caller that needs it reports the
  ## type mismatch, and nothing is coerced.
  if node.kind == JObject and node.contains(key) and node[key].kind == JString:
    node[key].str
  else:
    ""

func statedInt(node: JsonNode,
               key: string): tuple[present: bool, value: int] =
  ## The integer one member of an object states. A text digit or a float is
  ## not an integer: the qualified contract publishes JSON integers here.
  if node.kind == JObject and node.contains(key):
    let child = node[key]
    if child.kind == JInt:
      return (present: true, value: child.getInt)
    return (present: true, value: -1)
  (present: false, value: -1)

func isLeafType*(vdevType: string): bool =
  vdevType in LeafVdevTypes

func isStructuralType*(vdevType: string): bool =
  vdevType in StructuralVdevTypes

proc note(state: var DecodeState, detail: string) =
  state.issues.add detail

proc noteOnce(list: var seq[string], value: string) =
  if value.len > 0 and value notin list:
    list.add value

proc decodeNode(state: var DecodeState, pool: string, container: string,
                key: string, node: JsonNode, depth: int,
                parents: seq[string]): tuple[ok: bool, value: ZfsVdevNode] =
  ## Decode one vdev node of a qualified object-shaped container.
  if state.nodes >= MaxDocumentNodes:
    state.truncated = true
    state.note "the document publishes beyond " & $MaxDocumentNodes &
      " vdev nodes, so its topology was not read completely"
    return (ok: false, value: ZfsVdevNode())
  if depth > MaxDocumentDepth:
    state.truncated = true
    state.note "pool " & pool & " nests a vdev beyond depth " & $MaxDocumentDepth &
      ", so its topology was not read completely"
    return (ok: false, value: ZfsVdevNode())
  if node.kind != JObject:
    state.note "pool " & pool & " publishes the vdev " & key & " as " &
      $node.kind & ", not as an object, so the node cannot be read"
    return (ok: false, value: ZfsVdevNode())
  inc state.nodes
  if depth > state.depth:
    state.depth = depth
  var decoded = ZfsVdevNode(key: key, depth: depth, pool: pool,
                            container: container, parents: parents)
  decoded.name = statedText(node, "name")
  decoded.guid = statedText(node, "guid")
  decoded.state = statedText(node, "state")
  decoded.statedClass = statedText(node, "class")
  decoded.path = statedText(node, "path")
  # A published persistent identifier is preserved exactly as stated. The
  # qualified status interface publishes member paths, not identifiers, so a
  # document that states a `devid` is stating something this contract has not
  # qualified the shape or the vocabulary of: it is recorded so that a later
  # reconciliation can notice a contradiction, and it is never read as an
  # identity in the accepted vocabulary.
  decoded.persistentIdentity = statedText(node, "devid")
  if node.contains("devid") and node["devid"].kind != JString:
    state.note "pool " & pool & " vdev " & key & " states its devid as " &
      $node["devid"].kind & ", not as text; this contract preserves a published " &
      "persistent identifier as exact text or not at all"
  decoded.vdevType = statedText(node, "vdev_type")
  if node.contains("vdev_type") and node["vdev_type"].kind != JString:
    state.note "pool " & pool & " vdev " & key & " states vdev_type as " &
      $node["vdev_type"].kind & ", not as text"
  if node.contains("guid") and node["guid"].kind != JString:
    state.note "pool " & pool & " vdev " & key & " states its guid as " &
      $node["guid"].kind & "; this contract qualifies the text form only, " &
      "because an integer form loses an exact 64-bit identifier"
    decoded.guid = ""
  if decoded.name.len > 0 and decoded.name != key:
    state.note "the vdev container of pool " & pool & " keys the node " & key &
      " while the node itself names " & decoded.name & ", so the identity of " &
      "the vdev is contradictory"
  if decoded.statedClass.len > 0 and
      decoded.statedClass notin AllocationClasses:
    noteOnce(state.unknownTypes, "class:" & decoded.statedClass)
  if decoded.vdevType.len == 0:
    if depth == 1:
      # The documented shape permits the root node of a pool to state no class
      # of its own: the 2.3 and the 2.4 manual page each show exactly such a
      # node, and it carries the data topology below it. It stays structural,
      # and it is never read as a member.
      discard
    elif node.contains("vdevs"):
      noteOnce(state.unknownTypes, "unstated-with-children@" & key)
      state.note "pool " & pool & " vdev " & key & " publishes children but " &
        "states no vdev_type, so what it is cannot be established"
    else:
      noteOnce(state.unknownTypes, "unstated@" & key)
  elif not isLeafType(decoded.vdevType) and
      not isStructuralType(decoded.vdevType):
    noteOnce(state.unknownTypes, decoded.vdevType)
  # The children of a node live in an object-shaped container. An array there
  # is the flat shape, which this contract does not qualify.
  if node.contains("vdevs"):
    let children = node["vdevs"]
    if children.kind != JObject:
      state.note "pool " & pool & " vdev " & key & " publishes its vdevs as " &
        $children.kind & "; the qualified contract publishes them as an object " &
        "keyed by name, so that shape is not supported"
    elif children.len > 0:
      if isLeafType(decoded.vdevType):
        # A leaf type names a member, not a container. Nodes below it are a
        # contradiction in the document, never additional coverage: reading them
        # as coverage would let a malformed node stand for a topology the
        # utility never stated.
        state.note "pool " & pool & " vdev " & key & " is a " &
          decoded.vdevType & " yet publishes vdev nodes below it, so the shape " &
          "of that node is contradictory"
      var next = parents
      next.add(if decoded.name.len > 0: decoded.name else: key)
      for childKey, child in children.pairs:
        let sub = decodeNode(state, pool, container, childKey, child, depth + 1,
                             next)
        if sub.ok:
          decoded.children.add sub.value
    else:
      state.note "pool " & pool & " vdev " & key & " publishes an empty vdev " &
        "container, so what it holds was not established"
  elif decoded.vdevType.len > 0 and isStructuralType(decoded.vdevType) and
      decoded.vdevType != "root":
    state.note "pool " & pool & " vdev " & key & " is a " & decoded.vdevType &
      " and publishes no vdev container, so the members of that " &
      decoded.vdevType & " were not established"
  result.ok = true
  result.value = decoded

func collectLeaves*(node: ZfsVdevNode, leaves: var seq[ZfsVdevNode]) =
  ## The descendant leaves below one node, counted from the actual tree rather
  ## than from the length of any container.
  if node.children.len == 0:
    if isLeafType(node.vdevType):
      leaves.add node
  else:
    for child in node.children:
      collectLeaves(child, leaves)

func leavesOf*(pool: ZfsPoolTopology): seq[ZfsVdevNode] =
  ## The descendant leaves of one pool across every container it published.
  result = @[]
  for root in pool.roots:
    collectLeaves(root, result)
  for nodes in pool.classes.values:
    for root in nodes:
      collectLeaves(root, result)

func hasMemberBelow(node: ZfsVdevNode): bool =
  ## Whether at least one leaf member is reachable below one node. This walks
  ## the decoded subtree, so it answers what the pool actually holds rather than
  ## how many nodes a container happened to publish: a published root with
  ## nothing under it is not a member.
  var leaves: seq[ZfsVdevNode] = @[]
  collectLeaves(node, leaves)
  leaves.len > 0

func isStructuralNode(node: ZfsVdevNode): bool =
  ## Whether this node must be read as a container of members. The root node of
  ## a pool may state no class of its own, which the qualified contract permits
  ## at depth one, and it is still the container the data topology hangs from.
  isStructuralType(node.vdevType) or
    (node.vdevType.len == 0 and node.depth == 1)

proc accountSubtree(state: var DecodeState, pool: ZfsPoolTopology,
                    node: ZfsVdevNode) =
  ## Account one structural node by what its subtree reaches. A node that
  ## reaches no member is a hole in that pool's topology, however completely the
  ## rest of the document read, so it is reported against that pool and the
  ## coverage of the whole capture drops with it.
  if isStructuralNode(node) and not hasMemberBelow(node):
    state.note "pool " & pool.name & " vdev " & node.key & " is a " &
      (if node.vdevType.len > 0: node.vdevType else: "unstated root") &
      " whose subtree reaches no member, so what it holds was not established"
  for child in node.children:
    accountSubtree(state, pool, child)

proc decodeContainer(state: var DecodeState, pool: var ZfsPoolTopology,
                     key: string, container: JsonNode) =
  ## Decode one pool-level container of the qualified contract.
  if container.kind != JObject:
    state.note "pool " & pool.name & " publishes the container " & key & " as " &
      $container.kind & ", not as an object keyed by vdev name"
    return
  for nodeKey, node in container.pairs:
    let decoded = decodeNode(state, pool.name, key, nodeKey, node, 1, @[])
    if not decoded.ok:
      continue
    if key == ZfsPoolContainerKey:
      pool.roots.add decoded.value
    else:
      if not pool.classes.hasKey(key):
        pool.classes[key] = @[]
      pool.classes[key].add decoded.value

proc decodePool(state: var DecodeState, key: string,
                node: JsonNode): tuple[ok: bool, value: ZfsPoolTopology] =
  ## Decode one pool of the qualified contract.
  var pool = ZfsPoolTopology(key: key)
  if node.kind != JObject:
    state.note "the pools container keys the pool " & key & " but the pool is " &
      $node.kind & ", not an object, so its topology cannot be read"
    return (ok: false, value: pool)
  pool.name = statedText(node, "name")
  pool.state = statedText(node, "state")
  pool.guid = statedText(node, "pool_guid")
  if pool.guid.len == 0:
    pool.guid = statedText(node, "guid")
  if node.contains("guid") and node["guid"].kind != JString and
      node["guid"].kind != JNull:
    state.note "pool " & key & " states its guid as " & $node["guid"].kind &
      "; this contract preserves a pool GUID as exact text"
  if pool.name.len == 0:
    pool.name = key
  if pool.name != key:
    # The pools container is keyed by pool name in the qualified contract. The
    # utility can be asked to key it by GUID instead, which this build does not
    # request; either way the identity has to reconcile, and a pool whose key
    # and stated name disagree is reported, never guessed at.
    if pool.guid.len > 0 and pool.guid == key:
      state.note "the pools container keys the pool by its guid " & key &
        ", a shape this build does not request, so the pool is reported under " &
        "the name it states and the coverage is treated as incomplete"
    else:
      state.note "the pools container keys the pool " & key & " while the pool " &
        "itself names " & pool.name & ", so the pool identity is contradictory"
  for field, value in node.pairs:
    if field == ZfsPoolContainerKey:
      pool.containers.add field
      decodeContainer(state, pool, field, value)
    elif field in AllocationClasses:
      # A recognised allocation-class container is accounted for whatever shape
      # it arrives in. Reading it only when it happens to be an object would let
      # `special: null` or `cache: []` disappear silently: the pool would then
      # look complete on the strength of its data topology while the members of
      # that class were never established. `decodeContainer` reports the shape
      # and counts nothing, and an unread class is never recorded as a container
      # this contract read.
      if value.kind == JObject:
        pool.containers.add field
      decodeContainer(state, pool, field, value)
    elif value.kind == JObject and value.len > 0:
      var shapedLikeVdevs = false
      for _, child in value.pairs:
        if child.kind == JObject and (child.contains("vdev_type") or
            child.contains("guid")):
          shapedLikeVdevs = true
          break
      if shapedLikeVdevs:
        noteOnce(state.unknownContainers, field)
        pool.unknownContainers.add field
        state.note "pool " & pool.name & " publishes the container " & field &
          ", which this contract does not qualify, so its members are not " &
          "counted as coverage"
  if pool.containers.len > 0 and pool.roots.len == 0 and
      ZfsPoolContainerKey in pool.containers:
    # The leaf count of a document is an aggregate, and an aggregate is not
    # completeness. A pool that published its data-topology container with no
    # vdev in it established nothing about what that pool holds, however well the
    # topology of another pool in the same document read.
    state.note "pool " & pool.name & " published the " & ZfsPoolContainerKey &
      " container with no vdev in it, so the membership of that pool was not " &
      "established"
  # Descendant-membership accounting, replacing the published-root count. What a
  # pool holds is the set of members reachable below the nodes it published, so
  # every structural node of every container it read is accounted by what its
  # subtree actually reaches. One childless root standing inside an otherwise
  # populated document is a gap, not coverage.
  for root in pool.roots:
    accountSubtree(state, pool, root)
  for nodes in pool.classes.values:
    for root in nodes:
      accountSubtree(state, pool, root)
  for class in AllocationClasses:
    if class in pool.containers and not pool.classes.hasKey(class):
      state.note "pool " & pool.name & " published an empty " & class &
        " container, so the members of that class were not established"
  if pool.containers.len > 0 and ZfsPoolContainerKey notin pool.containers:
    state.note "pool " & pool.name & " published no " & ZfsPoolContainerKey &
      " container, so the data topology of that pool was never stated"
  if pool.containers.len == 0:
    state.note "pool " & pool.name & " publishes no vdev container at all, so " &
      "what it holds was not established"
  result.ok = true
  result.value = pool

proc decodeStatusDocument*(text: string): ZfsStatusDocument =
  ## Decode the text one status invocation produced, or refuse it.
  ##
  ## The refusal is never silent: every issue the decoder met is recorded, and
  ## a document that is not the qualified contract comes back undecoded, which
  ## the provider layer turns into `invalid` or `unsupported`.
  var state = DecodeState(nodes: 0, depth: 0, truncated: false,
                          unknownTypes: @[], unknownContainers: @[],
                          issues: @[])
  let parsed = parseStrict(text)
  if not parsed.ok:
    result.decoded = false
    result.issues.add "the status document is not readable as JSON: " &
      parsed.error.message
    return
  if parsed.node.kind != JObject:
    result.decoded = false
    result.issues.add "the status document is " & $parsed.node.kind &
      ", not an object, so it is not the qualified contract"
    return
  let root = parsed.node
  if not root.contains("output_version"):
    result.decoded = false
    result.issues.add "the status document states no output_version, so the " &
      "version of the interface that produced it is unknown and its shape " &
      "cannot be qualified"
    return
  let version = root["output_version"]
  if version.kind != JObject:
    result.decoded = false
    result.issues.add "the output_version of the status document is " &
      $version.kind & ", not an object, so the interface version cannot be " &
      "established"
    return
  result.command = statedText(version, "command")
  let major = statedInt(version, "vers_major")
  let minor = statedInt(version, "vers_minor")
  result.versionStated = major.present and minor.present
  result.major = (if major.value >= 0: major.value else: -1)
  result.minor = (if minor.value >= 0: minor.value else: -1)
  if not major.present or not minor.present or major.value < 0 or minor.value < 0:
    result.decoded = false
    result.issues.add "the output_version of the status document states no " &
      "integer vers_major and vers_minor, so this contract does not qualify it"
    return
  if result.command.len == 0:
    result.decoded = false
    result.issues.add "the output_version of the status document states no " &
      "command, so the document cannot be attributed to `zpool status`"
    return
  if result.command != SupportedDocumentCommand:
    result.decoded = false
    result.issues.add "the status document claims to be the output of " &
      result.command & ", not of " & SupportedDocumentCommand &
      ", so this contract does not qualify it"
    return
  if major.value != SupportedDocumentMajor or
      minor.value != SupportedDocumentMinor:
    result.decoded = false
    result.issues.add "the status document is version " & $major.value & "." &
      $minor.value & " of " & SupportedDocumentCommand & "; this build " &
      "qualifies " & SupportedDocumentCommand & " version " &
      $SupportedDocumentMajor & "." & $SupportedDocumentMinor & " and refuses " &
      "to read an unqualified version as though it were the qualified one"
    return
  if not root.contains("pools"):
    result.decoded = false
    result.issues.add "the status document publishes no pools container, so " &
      "whether any pool is imported is unknown"
    return
  let pools = root["pools"]
  if pools.kind != JObject:
    result.decoded = false
    result.issues.add "the status document publishes its pools as " &
      $pools.kind & "; the qualified contract publishes an object keyed by " &
      "pool name, so that shape is not supported"
    return
  result.decoded = true
  if pools.len == 0:
    result.emptyInventory = true
    return
  if pools.len > MaxDocumentPools:
    state.truncated = true
    state.note "the status document publishes " & $pools.len & " pools, beyond " &
      "the bound of " & $MaxDocumentPools & ", so the enumeration is incomplete"
  var counted = 0
  for key, poolNode in pools.pairs:
    if counted >= MaxDocumentPools:
      break
    inc counted
    let decoded = decodePool(state, key, poolNode)
    if decoded.ok:
      result.pools.add decoded.value
  result.nodeCount = state.nodes
  result.maxDepth = state.depth
  result.truncated = state.truncated
  result.unknownVdevTypes = state.unknownTypes
  result.unknownContainers = state.unknownContainers
  result.issues = state.issues
  result.leafCount = 0
  for pool in result.pools:
    result.leafCount += leavesOf(pool).len

func completeCoverage*(document: ZfsStatusDocument): bool =
  ## True when the decoded document established complete coverage of the
  ## topology it published.
  ##
  ## An unknown vdev class, an unknown pool-level container, a bound that
  ## truncated the traversal or any decoding issue means the coverage is not
  ## complete. This says nothing about the health of a pool: it says that what
  ## the imported pools hold was read without a gap.
  document.decoded and not document.truncated and document.issues.len == 0 and
    document.unknownVdevTypes.len == 0 and document.unknownContainers.len == 0

func versionLabel*(document: ZfsStatusDocument): string =
  ## The provenance label of the document version.
  if not document.versionStated:
    "unversioned"
  else:
    document.command & " " & $document.major & "." & $document.minor




