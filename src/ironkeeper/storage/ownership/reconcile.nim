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
from ironkeeper/storage/ownership/graph import BlockGraph, dependentsOf,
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
    evidence*: seq[OwnershipEvidence]
      ## The evidence records.
    blockers*: seq[string]
      ## The positive blockers that were established.
    coverage*: seq[SourceCoverage]
      ## The coverage of every source.
    findings*: seq[string]
      ## The findings of the collection.
    complete*: bool
      ## True when every relevant source was covered completely.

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
                       collectedAt: string): OwnershipReport =
  ## Collect the ownership evidence of one device.
  ##
  ## The collection is passive: it reads the graph and the mount and swap
  ## observations that the providers produced. It never opens a device.
  result.subjectKey = deviceKey
  result.kernelName = kernelName
  result.identityConfidence = identityConfidence
  result.evidence = @[]
  result.blockers = @[]
  result.coverage = @[]
  result.findings = @[]
  result.complete = true

  let node = nodeOf(graph, deviceKey)

  # ---- the graph itself ----------------------------------------------------
  if not graph.complete:
    result.coverage.add SourceCoverage(name: "block_graph", status: covPartial,
      reason: "the block-device graph could not be built completely")
    result.findings.add "the block-device graph is incomplete: " &
      graph.findings.join("; ")
    result.complete = false
  else:
    result.coverage.add SourceCoverage(name: "block_graph", status: covComplete)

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
    result.complete = false
  elif dependents.cycle:
    result.coverage.add SourceCoverage(name: "block_dependencies", status: covPartial,
      reason: "the dependency graph contains a cycle")
    result.findings.add "the dependency graph contains a cycle; the ownership " &
      "of the device cannot be established completely"
    result.complete = false
  else:
    result.coverage.add SourceCoverage(name: "block_dependencies", status: covComplete)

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
    result.complete = false
  else:
    result.coverage.add SourceCoverage(name: "mount_namespaces", status: covComplete)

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
  var swapSeen = initTable[string, bool]()
  for entry in swaps:
    if not entry.resolved:
      result.findings.add "the swap source " & entry.source &
        " could not be resolved: " & entry.reason
      result.coverage.add SourceCoverage(name: "swap", status: covPartial,
        reason: "a swap source could not be resolved")
      result.complete = false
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
  if coverageOf(result, "swap").status == covUnavailable:
    result.coverage.add SourceCoverage(name: "swap", status: covComplete)
