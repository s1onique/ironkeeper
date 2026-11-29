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

import std/[strutils, sets, tables]

from ironkeeper/storage/ownership/types import OwnershipEvidence, EvidenceCategory,
  EvidenceStatus
from ironkeeper/storage/ownership/providers import ProviderId, ProviderOutcome,
  ProviderResult, providerName, outcomeName, evaluateCompleteness,
  requiredProviders, resultFor
from ironkeeper/storage/ownership.graph import BlockGraph, dependentsOf,
  descendantsOf, nodeOf, edgeKinds
from ironkeeper/storage/ownership/mounts import MountRecord, NamespaceCoverage
from ironkeeper/storage/ownership/swap import SwapEntry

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

  OwnershipReport* = object
    ## The ownership evidence of one device.
    subjectKey*: string
      ## The device number of the subject.
    kernelName*: string
      ## The kernel name of the subject, as a label.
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
      ## True when every **required** provider covered its obligation
      ## completely. The value is derived from the provider results; it is
      ## never written by a caller.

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

proc collectOwnership*(deviceKey: string, kernelName: string,
                       identityConfidence: string, registration: string,
                       graph: BlockGraph, mounts: seq[MountRecord],
                       mountCoverage: NamespaceCoverage, swaps: seq[SwapEntry],
                       swapProvider: ProviderResult,
                       extraProviders: seq[ProviderResult] = @[],
                       collectedAt: string): OwnershipReport =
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
  result.evidence = @[]
  result.blockers = @[]
  result.coverage = @[]
  result.findings = @[]
  result.providers = @[]

  let node = nodeOf(graph, deviceKey)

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

  for consumer in dependents.keys:
    let consumerNode = nodeOf(graph, consumer)
    let kinds = edgeKinds(graph, consumer, deviceKey)
    var category = ecBlockDependency
    var claim = "the device " & consumerNode.kernelName &
      " is transitively backed by " & kernelName
    if consumerNode.dmUuid.len > 0:
      if consumerNode.dmUuid.startsWith("mpath-"):
        category = ecMultipath
        claim = "the multipath aggregate " & consumerNode.kernelName &
          " has " & kernelName & " as one of its paths"
      elif consumerNode.dmUuid.startsWith("LVM-"):
        category = ecLvmLv
        claim = "the logical volume " & consumerNode.kernelName &
          " is backed by " & kernelName
      else:
        category = ecDmMapping
        claim = "the device-mapper mapping " & consumerNode.kernelName &
          " is backed by " & kernelName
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
  # The active LVM, MD and multipath relationships are established
  # through the sysfs tree of the kernel, which is the graph collection
  # itself. They are therefore covered exactly as far as the graph is.
  if graph.complete:
    result.providers.add ProviderResult(provider: pvLvmActive, outcome: poComplete,
      source: "sysfs")
    result.providers.add ProviderResult(provider: pvMdActive, outcome: poComplete,
      source: "sysfs")
    result.providers.add ProviderResult(provider: pvMultipath, outcome: poComplete,
      source: "sysfs")
  else:
    for id in [pvLvmActive, pvMdActive, pvMultipath]:
      result.providers.add ProviderResult(provider: id, outcome: poPartial,
        reason: "the block-device graph could not be built completely",
        source: "sysfs")

  # ---- the additional providers --------------------------------------------
  #
  # A provider that is not implemented in this build is **absent**. It is
  # recorded as an unavailable obligation, never as an absence of
  # ownership.
  for p in extraProviders:
    result.providers.add p

  # ---- the derived completeness ---------------------------------------------
  #
  # The completeness of the report is derived from the **required**
  # provider set of a passive collection. It is never written by a caller.
  let completeness = evaluateCompleteness(result.providers,
                                          requiredProviders(false))
  result.complete = completeness.complete
  for id in completeness.missing:
    result.findings.add "the required provider " & providerName(id) &
      " did not report a result"
  for id in completeness.unresolved:
    let r = resultFor(result.providers, id)
    result.findings.add "the required provider " & providerName(id) &
      " did not cover its obligation completely: " & outcomeName(r.outcome)
