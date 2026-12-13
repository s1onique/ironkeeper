## The reconciliation of the ownership observations.
##
## This module turns the raw observations of the providers into the
## ownership evidence of one device, and it states **what the evidence
## says**. It does not decide whether an operation is eligible: that is the
## job of the policy module, and the two are kept apart.
##
## ## The rules
##
##   * A positively identified consumer of the device is a **blocker**.
##   * A consumer that cannot be resolved is **incomplete coverage**, not an
##     absence of ownership.
##   * A provider that could not be read is **unavailable**, never an
##     absence.
##   * The transitive relationship is what counts: a mounted filesystem on a
##     partition of the candidate blocks the candidate, and so does a
##     mounted filesystem on a logical volume that the candidate backs.

import std/[strutils, sets, tables, sequtils]

from ironkeeper/storage/ownership/types import OwnershipEvidence, EvidenceCategory,
  EvidenceStatus
from ironkeeper/storage/ownership/providers import ProviderId, ProviderOutcome,
  ProviderResult, providerName, outcomeName, evaluateCompleteness,
  requiredProviders, resultFor, reported, activeProviders,
  prerequisiteProviders, passiveUndertaking, selfObservedObligations,
  selfObservationSources
from ironkeeper/storage/ownership.graph import BlockGraph, dependentsOf,
  descendantsOf, nodeOf, edgeKinds
from ironkeeper/storage/ownership/mounts import MountRecord, NamespaceCoverage
from ironkeeper/storage/ownership/swap import SwapEntry
from ironkeeper/storage/ownership/collection import CollectionIdentity

type
  CoverageStatus* = enum
    ## How completely one ownership source was covered.
    covComplete
      ## The source was read and every relevant relationship was resolved.
    covPartial
      ## The source was read, but some relevant relationship could not be
      ## resolved.
    covUnavailable
      ## The source could not be read at all.
    covNotRequested
      ## The source was not asked for.

  SourceCoverage* = object
    ## The coverage of one ownership source.
    name*: string
      ## The stable name of the source.
    status*: CoverageStatus
      ## How completely the source was covered.
    reason*: string
      ## Why the coverage is not complete.

  OwnershipArtifact* = object
    ## One raw backend artefact a pass captured.
    name*: string
      ## The name the artefact is published under in the evidence bundle.
    backend*: string
      ## The backend that produced the bytes.
    content*: string
      ## The bytes, exactly as the backend produced them.
    digest*: string
      ## The SHA-256 digest of those bytes.
      ##
      ## The digest is an **integrity check** over the retained bytes. It is
      ## not a proof of provenance: it says that the bytes this pass
      ## retained are the bytes this pass digested, not that the producer of
      ## those bytes was the producer this pass intended to invoke.
    toolVersion*: string
      ## The version of the backend, as provenance. Never authority.

  OwnershipReport* = object
    ## The ownership evidence of one device.
    subjectKey*: string
      ## The device number of the subject.
    kernelName*: string
      ## The kernel name of the subject, as a label.
    wholeDiskKey*: string
      ## The device number of the **whole disk** the subject belongs to, as
      ## the observed canonical dependency graph attributed it. For a whole
      ## disk this is the device itself.
      ##
      ## It is derived inside the collection from the graph the pass built,
      ## never from a caller's statement, and it is the identity the admission
      ## reservation binds. Empty when the attribution is unresolved.
    wholeDiskAttributionResolved*: bool
      ## True when the whole-disk attribution of the subject was established
      ## from the observed graph. False means the graph could not attribute a
      ## parent - a partition whose whole disk was not enumerated, for
      ## example - and no exclusion covering the subject can then be derived.
    identityConfidence*: string
      ## The confidence of the identity of the subject.
    registration*: string
      ## The registration identity the evidence was collected for.
    collectedAt*: string
      ## The RFC 3339 timestamp of the collection.
    evidence*: seq[OwnershipEvidence]
      ## The evidence records.
    blockers*: seq[string]
      ## The positive blockers that were established.
    coverage*: seq[SourceCoverage]
      ## The coverage of every source.
    providers*: seq[ProviderResult]
      ## The outcome of every ownership provider.
    findings*: seq[string]
      ## The findings of the collection.
    complete*: bool
      ## True when every provider this collection **undertook** covered its
      ## obligation completely. This is the *requested observation*
      ## completeness: it says the pass did what it said it would do, and it
      ## says nothing about whether the ownership of the device is
      ## established or whether an intrusive operation may run. The value is
      ## derived from the provider results; it is never written by a caller.
    assessmentComplete*: bool
      ## True when the **ownership assessment** is complete: every active
      ## ownership obligation, including the active membership of the
      ## imported ZFS pools, was covered completely. A collection that did
      ## not run the ZFS membership observation has no complete ownership
      ## assessment at all, however completely it covered the rest.
    prerequisitesComplete*: bool
      ## True when every **intrusive operation prerequisite** is covered:
      ## the residual ZFS, LVM and MD obligations, the raw consumers and the
      ## residual metadata probe. An intrusive operation that may change the
      ## device cannot run on an assessment alone.
    collectionDigest*: string
      ## The integrity digest of the authority-bearing content of this
      ## report, as it was when the collection pass was finalised. It is
      ## computed inside the collection boundary and re-checked by every
      ## consumer of the evidence: content that was replaced after the pass
      ## finished stops matching its own identity. `""` means that no pass
      ## finalised this report.
    collectionOrdinal*: int
      ## The issue order of the collection pass that produced this report.
      ## Zero means that no pass issued it, which means the report is not
      ## evidence of a collection that happened.
    collectionMarker*: string
      ## The identity of the process that issued the collection pass.
    collectionStartedAt*: string
      ## The RFC 3339 UTC time at which the pass started.
    collectionFinishedAt*: string
      ## The RFC 3339 UTC time at which the pass finished.
    collectionIdentity*: string
      ## The published identity of the pass, as `marker:ordinal`. It is a
      ## label for the evidence; the verification uses the fields above.
    observationEnvironment*: string
      ## Which environment the pass read: `host` for the host this process runs
      ## on, `test-fixture` for the substituted environment of a test-enabled
      ## build. The value is set inside the collection boundary from the
      ## environment the pass was allowed to read, it is bound into the digest
      ## of the content, and a caller never states it.
    hostWideCoverage*: bool
      ## True when the environment of the pass can establish **host-wide**
      ## coverage: that every namespace was enumerated, that the inventory of
      ## imported pools is the host's, that the block graph is the host's.
      ## False means the view was restricted - a fixture, or a host whose roots
      ## the pass could not read completely - and no completeness claim of this
      ## report may then be read as a statement about the whole host.
    undertaken*: seq[ProviderId]
      ## The obligations this pass **declared** itself to cover. It is set
      ## inside the collection boundary from the closed vocabulary and it is
      ## not published: it is the measure of the requested-observation
      ## completeness only.
    rawArtifacts*: seq[OwnershipArtifact]
      ## The **raw backend artefacts** the pass captured, for the backends
      ## whose output the pass read.
      ##
      ## An artefact is the bytes a backend actually produced, kept so that a
      ## reader can retrieve them and check them against the digest the pass
      ## published. A digest over bytes nobody can obtain is a claim, not a
      ## check, so the bytes travel with the evidence.
      ##
      ## The artefact is **not** authority: it is the raw output of a
      ## backend, and what it means is decided by the pass that read it. It
      ## is carried here so that the invocation-owned evidence bundle can
      ## retain it, not to be interpreted by a consumer.

proc applyProvider*(report: var OwnershipReport, p: ProviderResult,
                    intrusive: bool) =
  ## Record the outcome of one provider in an existing report and
  ## **re-derive** the completeness of the report.
  ##
  ## The completeness is never written by a caller: it follows the
  ## required provider set of the operation.
  var replaced = false
  var providers: seq[ProviderResult] = @[]
  for existing in report.providers:
    if existing.provider == p.provider:
      replaced = true
      providers.add p
    else:
      providers.add existing
  if not replaced:
    providers.add p
  report.providers = providers
  let completeness = evaluateCompleteness(providers, requiredProviders(intrusive))
  report.complete = completeness.complete

proc coverageName*(c: CoverageStatus): string =
  ## The stable wire name of a coverage status.
  case c
  of covComplete: "complete"
  of covPartial: "partial"
  of covUnavailable: "unavailable"
  of covNotRequested: "not_requested"

proc coverageOf*(report: OwnershipReport, name: string): SourceCoverage =
  ## The coverage of one source.
  for c in report.coverage:
    if c.name == name:
      return c
  SourceCoverage(name: name, status: covUnavailable, reason: "not collected")

proc newEvidence(id: string, category: EvidenceCategory, status: EvidenceStatus,
                 claim: string, scope: string, collectedAt: string,
                 subject: string, registration: string, source: string,
                 reason: string = "", relationships: seq[string] = @[]): OwnershipEvidence =
  ## Build one evidence record.
  OwnershipEvidence(evidenceId: id, subject: subject, registration: registration,
                    source: source, sourceVersion: "", scope: scope,
                    collectedAt: collectedAt, category: category,
                    status: status, claim: claim, relationships: relationships,
                    reason: reason)

proc relatedTo*(graph: BlockGraph, dependents: seq[string],
                descendants: seq[string], deviceKey: string, other: string): bool =
  ## True when `other` is the candidate itself, one of its partitions or a
  ## transitive consumer of it.
  if other == deviceKey:
    return true
  for d in descendants:
    if d == other:
      return true
  for c in dependents:
    if c == other:
      return true
  false

proc reportUndertaking*(requested: seq[ProviderId]): seq[ProviderId] =
  ## The obligation set a collection declares as **undertaken**.
  ##
  ## A caller may only narrow the undertaking, and only to obligations of
  ## the closed vocabulary. It can never widen an undertaking to an
  ## obligation the vocabulary does not define, and narrowing it never
  ## removes an obligation from the **assessment** or from the
  ## **prerequisite** completeness that a consumer of the evidence computes
  ## for itself: an obligation that was not looked at stays open somewhere.
  if requested.len == 0:
    return passiveUndertaking()
  var declared = initHashSet[ProviderId]()
  for id in requested:
    declared.incl(id)
  for id in requiredProviders(true):
    if declared.contains(id):
      result.add id

proc collectOwnership*(deviceKey: string, kernelName: string,
                       identityConfidence: string, registration: string,
                       graph: BlockGraph, mounts: seq[MountRecord],
                       mountCoverage: NamespaceCoverage, swaps: seq[SwapEntry],
                       swapProvider: ProviderResult,
                       extraProviders: seq[ProviderResult] = @[],
                       collectedAt: string,
                       collection: CollectionIdentity = CollectionIdentity(),
                       requested: seq[ProviderId] = @[]):
                       OwnershipReport =
  ## Collect the ownership evidence of one device.
  ##
  ## The collection is passive: it reads the graph and the mount and swap
  ## observations that the providers produced. It never opens a device.
  ##
  ## The **completeness** of the report is derived from the required
  ## provider set. The caller cannot pass a `complete` Boolean: it passes
  ## the **outcomes** of the providers, and the outcome of a provider that
  ## did not report is an **unavailable** provider.
  result.subjectKey = deviceKey
  result.kernelName = kernelName
  result.identityConfidence = identityConfidence
  result.registration = registration
  result.collectedAt = collectedAt
  ## The pass identity is stamped here and nowhere else. A caller cannot
  ## write it into a structure of its own, and an unissued identity stays
  ## visible as an unissued identity.
  result.collectionOrdinal = collection.ordinal
  result.collectionMarker = collection.marker
  result.collectionStartedAt = collection.startedAt
  result.collectionFinishedAt = collection.finishedAt
  if collection.ordinal > 0 and collection.marker.len > 0:
    result.collectionIdentity = collection.marker & ':' & $collection.ordinal
  result.evidence = @[]
  result.blockers = @[]
  result.coverage = @[]
  result.findings = @[]
  result.providers = @[]

  let node = nodeOf(graph, deviceKey)

  # ---- the whole-disk attribution of the observed graph --------------------
  #
  # The admission reservation excludes at the granularity of the **whole
  # disk**. The identity it binds is derived here, from the canonical
  # dependency graph this pass observed, and never from a statement a caller
  # supplied. A subject whose node the graph does not contain, or a partition
  # whose parent the graph did not enumerate, has an **unresolved**
  # attribution: its whole-disk identity stays empty and the flag stays
  # false, so no exclusion is derived from a parent that was never observed.
  result.wholeDiskKey = ""
  result.wholeDiskAttributionResolved = false
  if node.key.len > 0:
    if node.isPartition:
      if node.parentKey.len > 0:
        result.wholeDiskKey = node.parentKey
        result.wholeDiskAttributionResolved = true
      else:
        result.findings.add "the whole disk of " & kernelName & " could not " &
          "be attributed: the dependency graph does not state its parent"
    else:
      result.wholeDiskKey = deviceKey
      result.wholeDiskAttributionResolved = true

  # ---- the graph itself ----------------------------------------------------
  if not graph.complete:
    result.coverage.add SourceCoverage(name: "block_graph", status: covPartial,
      reason: "the block-device graph could not be built completely")
    result.findings.add "the block-device graph is incomplete: " &
      graph.findings.join("; ")
    result.providers.add ProviderResult(provider: pvBlockGraph,
      outcome: poPartial,
      reason: "the block-device graph could not be built completely",
      source: "sysfs")
  else:
    result.coverage.add SourceCoverage(name: "block_graph", status: covComplete)
    result.providers.add ProviderResult(provider: pvBlockGraph,
      outcome: poComplete, source: "sysfs")

  # ---- the partition descendants -------------------------------------------
  let descendants = descendantsOf(graph, deviceKey)
  if node.isPartition or descendants.len > 0:
    result.evidence.add newEvidence(
      "partition-ancestry:" & deviceKey, ecPartition, esPresent,
      "the device " & kernelName & " carries " & $descendants.len &
        " partition descendant(s)", "block_graph", collectedAt, deviceKey,
      registration, "sysfs")
    for child in descendants:
      let childNode = nodeOf(graph, child)
      result.evidence.add newEvidence(
        "partition:" & child, ecPartition, esPresent,
        "the partition " & childNode.kernelName & " belongs to " & kernelName,
        "block_graph", collectedAt, deviceKey, registration, "sysfs",
        relationships = @[child])

  # ---- the transitive consumers --------------------------------------------
  let dependents = dependentsOf(graph, deviceKey)
  if not dependents.complete:
    result.coverage.add SourceCoverage(name: "block_dependencies", status: covPartial,
      reason: dependents.reason)
    result.findings.add "the consumer traversal is incomplete: " & dependents.reason
    result.providers.add ProviderResult(provider: pvBlockDependencies,
      outcome: poPartial, reason: dependents.reason, source: "sysfs")
  elif dependents.cycle:
    result.coverage.add SourceCoverage(name: "block_dependencies", status: covPartial,
      reason: "the dependency graph contains a cycle")
    result.findings.add "the dependency graph contains a cycle; the ownership " &
      "of the device cannot be established completely"
    result.providers.add ProviderResult(provider: pvBlockDependencies,
      outcome: poPartial,
      reason: "the dependency graph contains a cycle", source: "sysfs")
  else:
    result.coverage.add SourceCoverage(name: "block_dependencies", status: covComplete)
    result.providers.add ProviderResult(provider: pvBlockDependencies,
      outcome: poComplete, source: "sysfs")

  var sawLvm = 0
  var sawMd = 0
  var sawMultipath = 0
  var unattributedDm: seq[string] = @[]
  for consumer in dependents.keys:
    let consumerNode = nodeOf(graph, consumer)
    let kinds = edgeKinds(graph, consumer, deviceKey)
    var category = ecBlockDependency
    var claim = "the device " & consumerNode.kernelName &
      " is transitively backed by " & kernelName
    if consumerNode.mdLevel.len > 0:
      category = ecMdArray
      claim = "the MD array " & consumerNode.kernelName & " (level " &
        consumerNode.mdLevel & ") has " & kernelName & " as one of its members"
      inc sawMd
    elif consumerNode.dmUuid.len > 0:
      if consumerNode.dmUuid.startsWith("mpath-"):
        category = ecMultipath
        claim = "the multipath aggregate " & consumerNode.kernelName &
          " has " & kernelName & " as one of its paths"
        inc sawMultipath
      elif consumerNode.dmUuid.startsWith("LVM-"):
        category = ecLvmLv
        claim = "the logical volume " & consumerNode.kernelName &
          " is backed by " & kernelName
        inc sawLvm
      else:
        category = ecDmMapping
        claim = "the device-mapper mapping " & consumerNode.kernelName &
          " is backed by " & kernelName
        unattributedDm.add consumerNode.kernelName
    result.evidence.add newEvidence(
      "consumer:" & consumer, category, esPresent, claim, "block_graph",
      collectedAt, deviceKey, registration, "sysfs",
      relationships = @[consumer])
    result.blockers.add claim
    if kinds.len > 0:
      result.findings.add "the relationship between " & consumerNode.kernelName &
        " and " & kernelName & " is reported as " & kinds.join(", ")

  # ---- the mounted filesystems ---------------------------------------------
  if not mountCoverage.complete:
    result.coverage.add SourceCoverage(name: "mount_namespaces", status: covPartial,
      reason: "not every mount namespace could be read")
    result.findings.add "the mount namespace coverage is partial: " &
      $mountCoverage.namespacesInaccessible & " namespace(s) could not be read"
    result.providers.add ProviderResult(provider: pvMountNamespaces,
      outcome: poPartial,
      reason: $mountCoverage.namespacesInaccessible & " namespace(s) could not be read",
      source: "procfs")
  else:
    result.coverage.add SourceCoverage(name: "mount_namespaces", status: covComplete)
    result.providers.add ProviderResult(provider: pvMountNamespaces,
      outcome: poComplete, source: "procfs")

  var seenMounts = initTable[string, bool]()
  for rec in mounts:
    if rec.major.len == 0 or rec.minor.len == 0:
      continue
    let mountKey = rec.major & ":" & rec.minor
    if not relatedTo(graph, dependents.keys, descendants, deviceKey, mountKey):
      continue
    let identity = mountKey & ":" & rec.mountPoint & ":" & rec.fsType
    if seenMounts.hasKey(identity):
      continue
    seenMounts[identity] = true
    var claim = "the filesystem " & rec.fsType & " is mounted from " & mountKey &
      " at " & rec.mountPoint
    if rec.readOnly:
      claim.add " (read-only)"
    result.evidence.add newEvidence(
      "mount:" & identity, ecMount, esPresent, claim, "mount_namespaces",
      collectedAt, deviceKey, registration, "procfs",
      relationships = @[mountKey])
    result.blockers.add claim

  # ---- the swap areas ------------------------------------------------------
  #
  # The outcome of the swap provider is **passed in**: the provider that
  # read the inventory owns the classification of its own failure. An
  # unreadable inventory is an **unavailable** provider, and an empty
  # successful inventory is a **complete** provider. The two are
  # distinct.
  var swapSeen = initTable[string, bool]()
  var unresolvedSwaps = 0
  for entry in swaps:
    if not entry.resolved:
      result.findings.add "the swap source " & entry.source &
        " could not be resolved: " & entry.reason
      inc unresolvedSwaps
      continue
    let swapKey = entry.deviceKey
    if not relatedTo(graph, dependents.keys, descendants, deviceKey, swapKey):
      continue
    if swapSeen.hasKey(swapKey):
      continue
    swapSeen[swapKey] = true
    let claim = "the device " & swapKey & " carries the active swap area " &
      entry.source
    result.evidence.add newEvidence(
      "swap:" & swapKey, ecSwap, esPresent, claim, "swap", collectedAt,
      deviceKey, registration, "procfs", relationships = @[swapKey])
    result.blockers.add claim
  var swapOutcome = swapProvider.outcome
  var swapReason = swapProvider.reason
  if unresolvedSwaps > 0 and swapOutcome == poComplete:
    swapOutcome = poPartial
    swapReason = $unresolvedSwaps & " swap source(s) could not be resolved"
    result.coverage.add SourceCoverage(name: "swap", status: covPartial,
      reason: swapReason)
  elif swapOutcome == poComplete:
    result.coverage.add SourceCoverage(name: "swap", status: covComplete)
  elif swapOutcome == poPartial:
    result.coverage.add SourceCoverage(name: "swap", status: covPartial,
      reason: swapReason)
  else:
    result.coverage.add SourceCoverage(name: "swap", status: covUnavailable,
      reason: swapReason)
  result.providers.add ProviderResult(provider: pvSwap, outcome: swapOutcome,
    reason: swapReason, source: swapProvider.source,
    sourceVersion: swapProvider.sourceVersion)

  # ---- the active stack relationships ---------------------------------------
  #
  # The active LVM, MD and multipath relationships are answered by the
  # consumer enumeration above, which is part of the graph collection. The
  # claim is only as good as the **attribution** of the consumers it walked:
  # a device-mapper uuid prefix (LVM-, mpath-) or an md/level attribute names
  # the subsystem of a consumer. A device-mapper consumer whose uuid matches
  # none of those - dm-crypt, dm-verity, a thin or cache target - is a stacked
  # relationship whose subsystem was not identified, and while such a consumer
  # exists the absence of an LVM, MD or multipath relationship is **not**
  # established, so the three obligations are reported partial and the
  # unmapped consumers are named. Each complete row states the observation it
  # rests on, so the claim is auditable rather than borrowed.
  if unattributedDm.len > 0:
    let stackReason = "the consumer enumeration is complete, but " &
      $(unattributedDm.len) & " device-mapper consumer(s) carry an unattributed " &
      "uuid (" & join(unattributedDm, ", ") & "): their subsystem is not " &
      "identified, so the absence of an LVM, MD or multipath relationship is " &
      "not established"
    result.findings.add stackReason
    for id in [pvLvmActive, pvMdActive, pvMultipath]:
      result.providers.add ProviderResult(provider: id, outcome: poPartial,
        reason: stackReason, source: "sysfs")
  elif graph.complete:
    result.providers.add ProviderResult(provider: pvLvmActive,
      outcome: poComplete, source: "sysfs",
      reason:
        if sawLvm > 0:
          "the subject is backed by " & $sawLvm & " device-mapper consumer(s) " &
          "attributed as LVM by the uuid prefix LVM-"
        else:
          "every consumer of the subject was enumerated and none carries a " &
          "device-mapper uuid with the LVM- prefix")
    result.providers.add ProviderResult(provider: pvMdActive,
      outcome: poComplete, source: "sysfs",
      reason:
        if sawMd > 0:
          "the subject is a member of " & $sawMd & " MD array(s) attributed by " &
          "the md/level attribute"
        else:
          "every consumer of the subject was enumerated and none exposes an " &
          "md/level attribute")
    result.providers.add ProviderResult(provider: pvMultipath,
      outcome: poComplete, source: "sysfs",
      reason:
        if sawMultipath > 0:
          "the subject is a path of " & $sawMultipath & " multipath aggregate(s) " &
          "attributed by the uuid prefix mpath-"
        else:
          "every consumer of the subject was enumerated and none carries a " &
          "device-mapper uuid with the mpath- prefix")
  else:
    for id in [pvLvmActive, pvMdActive, pvMultipath]:
      result.providers.add ProviderResult(provider: id, outcome: poPartial,
        reason: "the block-device graph could not be built completely",
        source: "sysfs")

  # ---- the additional providers --------------------------------------------
  #
  # Additional results are merged **by name** and only into an obligation
  # this collection did not itself observe.
  #
  # A result for a provider the manifest does not require is refused: an
  # obligation nobody asked for cannot contribute to completeness, and
  # accepting it would let a caller inflate the manifest with unrelated
  # claims.
  #
  # An additional result never **replaces** an outcome this collection
  # established. A core-provider observation is the record of what this pass
  # observed; letting a later result overwrite it would let a caller turn a
  # `partial` observation into a `complete` one by supplying a second result,
  # and the manifest would stop describing the pass that ran. This is the
  # **no-replace condition**: an established observation is retained, and an
  # additional result can only fill a gap or register a contradiction.
  #
  # What an additional result can therefore do is **contradict** the
  # established one: a differing outcome is appended so that the manifest
  # carries both, and the obligation stays unresolved. A contradiction is
  # never resolved by preferring whichever entry arrived later.
  let declared = requiredProviders(true)
  for p in extraProviders:
    if not declared.anyIt(it == p.provider):
      result.findings.add "the provider " & providerName(p.provider) &
        " is not a required obligation of this collection, so its result was " &
        "refused"
      continue
    var established: seq[ProviderResult] = @[]
    for existing in result.providers:
      if existing.provider == p.provider:
        established.add existing
    if established.len == 0:
      result.providers.add p
      continue
    var agrees = true
    for existing in established:
      if existing.outcome != p.outcome or existing.source != p.source:
        agrees = false
    if agrees:
      result.findings.add "the provider " & providerName(p.provider) &
        " was already covered by this collection, so the additional result " &
        "was refused rather than merged"
      continue
    # ## The pass's own observation answers the obligation it observed
    #
    # The pass observes some obligations **itself**: the raw-consumer
    # obligation by its own enumeration of the declared process scope, and the
    # residual obligations by the bounded metadata probe over the descriptor it
    # holds. For such an obligation the pass's own observation is the
    # **authority**: it is the observation that was actually made, inside this
    # pass's own interval, over the subject the pass resolved.
    #
    # A caller's claim about the same obligation is therefore **not** a rival
    # observation, and it does not make the obligation contradictory. The
    # obligation keeps the answer the pass gave it - even when that answer is
    # weaker than the claim, because a claim is not an observation - and the
    # caller's claim is recorded as the claim it was.
    #
    # This is what makes the staged admission path **satisfiable**: the
    # prerequisite set contains the raw-consumer obligation, and the pass
    # answers it. Reading the caller's claim as a contradiction made the
    # prerequisite set permanently unresolved, so the post-acquisition
    # revalidation could never pass and the operation was refused for a
    # reason that had nothing to do with the medium.
    #
    # The no-replace condition is **preserved** for everything else: a core
    # provider this pass established from sysfs and procfs keeps its
    # established observation, and a differing result for it is published
    # beside that observation as the contradiction it is. A caller still
    # cannot turn a `partial` observation of the block graph into a
    # `complete` one.
    #
    # ## Two claims by one caller are still a contradiction
    #
    # The condition names **who** produced the established entry. When the
    # established entry is the pass's own observation, the caller's claim and
    # that observation describe one thing, and the observation answers the
    # obligation.
    #
    # When the established entry is itself a **caller's** claim, the two
    # results are two claims by one caller about one obligation, and a
    # contradiction between them is a real contradiction: neither is the
    # pass's own observation of the obligation, so neither may displace the
    # other, and the obligation stays open. Both results are carried, the
    # earlier one is not dropped, and the obligation remains contradictory.
    if p.provider in selfObservedObligations and
       p.source in selfObservationSources:
      # The **incoming** result is the pass's own observation of this
      # obligation, and the established entry is the caller's earlier claim
      # about it. The pass's observation is the authority for an obligation
      # the pass observed, so it **replaces** the caller's claim.
      #
      # The observation is retained even when it is **weaker** than the claim
      # it replaces: a weaker observation is still an observation, and a claim
      # is not one. Dropping it would leave the manifest describing
      # something that was never observed - and it would leave the
      # obligation looking **unobserved**, which is the opposite of the truth.
      #
      # ## Two claims by one caller are still a contradiction
      #
      # The condition names **who** produced the incoming result. When the
      # pass observed the obligation itself, the caller's claim and that
      # observation describe one thing, and the observation answers the
      # obligation.
      #
      # When the incoming result is itself a **caller's** claim, the two
      # results are two claims by one caller about one obligation, and a
      # contradiction between them is a real contradiction: neither is the
      # pass's own observation of the obligation, so neither may displace the
      # other, and the obligation stays open. Both results are carried, the
      # earlier one is not dropped, and the obligation remains contradictory.
      var superseded = false
      var kept: seq[ProviderResult] = @[]
      for existing in result.providers:
        if existing.provider == p.provider:
          if not superseded:
            superseded = true
            kept.add p
          continue
        kept.add existing
      result.providers = kept
      result.findings.add "the obligation " & providerName(p.provider) &
        " was observed by this pass, so the observation this pass made (" &
        outcomeName(p.outcome) & ") answers it; the claim the caller made " &
        "about it is recorded as the claim it was and does not make the " &
        "obligation contradictory"
      continue
    result.providers.add p
    result.findings.add "the additional result of the provider " &
      providerName(p.provider) & " reports " & outcomeName(p.outcome) &
      " while this collection observed " &
      outcomeName(established[0].outcome) & "; both are preserved and the " &
      "obligation stays contradictory"
  # A required provider that reported **twice** is left contradictory on
  # purpose: `applyProvider` is the only path that replaces an outcome, and
  # the reconciliation of two independent collections never silently picks
  # one of them. Duplicate additional results therefore stay visible.
  var additionalCounts: Table[ProviderId, int]
  for p in extraProviders:
    if declared.anyIt(it == p.provider):
      additionalCounts[p.provider] = additionalCounts.getOrDefault(p.provider) + 1
  for id, count in additionalCounts:
    if count <= 1:
      continue
    # ## The marker counts the caller's own claims
    #
    # The marker exists to say that the **caller** made more than one claim
    # about one obligation, so the obligation is not settled by the caller.
    #
    # When the pass observed that obligation **itself**, the pass's own
    # observation is the authority for it, and the caller's claims about it
    # are the claims they were. The marker must then not be published as a
    # provider result: a `poNotReported` result for an obligation the pass
    # observed would make the obligation look **unobserved**, which is the
    # opposite of the truth - and it would leave the obligation contradictory,
    # so the post-acquisition revalidation could never pass.
    #
    # The distinction is per provider: the pass observes some obligations and
    # not others, and a provider it did not observe keeps the marker even
    # though it is an obligation the pass is able to observe.
    var passObserved = false
    for existing in result.providers:
      if existing.provider == id and existing.source in selfObservationSources:
        passObserved = true
        break
    if passObserved and id in selfObservedObligations:
      result.findings.add "the caller reported " & $count & " results for the " &
        "obligation " & providerName(id) & ", which contradict one another; " &
        "this pass observed the obligation itself, so the observation this " &
        "pass made answers it and the caller's claims are recorded as the " &
        "claims they were"
      continue
    result.providers.add ProviderResult(provider: id, outcome: poNotReported,
      reason: "the provider " & providerName(id) & " reported " & $count &
        " results, which contradict one another",
      source: "collection")
  # ---- the open obligations -------------------------------------------------
  #
  # A provider that is not implemented in this build, or that this pass did
  # not run, is **not reported**. It is recorded as an open obligation, never
  # as an absence of ownership.
  #
  # The placeholders are emitted **after** the additional results have been
  # merged, so that a genuine additional result fills the obligation it covers
  # instead of standing beside a placeholder of the collection's own making.
  # A placeholder is not an established observation: it states that nobody
  # looked, and it is exactly the gap an additional result is allowed to
  # close.
  #
  # The manifest declares the **intrusive** required set as well, so an
  # intrusive consumer that reads it sees every obligation it is about to
  # rely on and sees that the intrusive-only ones were not covered by a
  # passive collection. It never discovers them as absent.
  for id in declared:
    if not result.providers.reported(id):
      result.providers.add ProviderResult(provider: id, outcome: poNotReported,
        reason: "this collection did not cover the obligation of " &
          providerName(id) & ", so it is not evidence that the obligation " &
          "is covered",
        source: "collection")

  # ---- the derived completeness ---------------------------------------------
  #
  # Three distinct completenesses are derived, and they answer three
  # distinct questions:
  #
  #   * `complete` - did this pass cover what it **undertook**?
  #   * `assessmentComplete` - is the **ownership assessment** of the
  #     subject complete, i.e. is every active ownership obligation
  #     (including the active ZFS membership) covered?
  #   * `prerequisitesComplete` - is every **prerequisite of an intrusive
  #     operation** covered?
  #
  # None of them is written by a caller, and none of them can be turned on
  # by naming an obligation that nobody observed.
  let undertaking = reportUndertaking(requested)
  result.undertaken = undertaking
  let completeness = evaluateCompleteness(result.providers, undertaking)
  result.complete = completeness.complete
  let assessment = evaluateCompleteness(result.providers, activeProviders())
  result.assessmentComplete = assessment.complete
  let prerequisites = evaluateCompleteness(result.providers, prerequisiteProviders())
  result.prerequisitesComplete = prerequisites.complete
  for id in completeness.missing:
    result.findings.add "the required provider " & providerName(id) &
      " did not report a result, so its obligation is not covered"
  for id in completeness.contradictions:
    result.findings.add "the provider " & providerName(id) & " reported " &
      "outcomes that contradict one another, so neither is preferred"
  for id in completeness.unresolved:
    let r = resultFor(result.providers, id)
    result.findings.add "the required provider " & providerName(id) &
      " did not cover its obligation completely: " & outcomeName(r.outcome)
  if not assessment.complete:
    for id in assessment.missing:
      result.findings.add "the ownership assessment is missing the provider " &
        providerName(id)
    if assessment.missing.anyIt(it == pvZfsActiveMembership):
      result.findings.add "the active membership of the imported ZFS pools was " &
        "not observed, so no complete ownership assessment of the subject " &
        "exists: an unobserved pool member is not an absent pool member"
  if not prerequisites.complete:
    result.findings.add "the prerequisites of an intrusive operation are not " &
      "covered, so this evidence does not authorise an active operation"
