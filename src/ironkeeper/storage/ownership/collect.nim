## The passive collection of the ownership evidence.
##
## This module runs the providers and hands their observations to the
## reconciliation. It owns the **roots** of the observation, so that the
## providers stay free of any knowledge about where they read from.
##
## The collection is passive: it reads sysfs and procfs and it runs no
## tool. It opens no block device and it never writes anything.

import std/[os, strutils, tables, sequtils, algorithm]

from ironkeeper/storage/ownership.types import OwnershipEvidence
from ironkeeper/storage/ownership.providers import ProviderId, ProviderResult,
  ProviderOutcome, pvSwap, poComplete, poPartial, poUnavailable, outcomeName,
  providerName, requiredProviders
from ironkeeper/storage/ownership/graph import BlockGraph, buildGraph, nodeOf
from ironkeeper/storage/ownership/mounts import MountRecord, NamespaceCoverage,
  enumerateNamespaces
from ironkeeper/storage/ownership/swap import SwapEntry, parseSwaps
from ironkeeper/storage/ownership/reconcile import OwnershipReport, collectOwnership
from ironkeeper/storage/ownership/collection import CollectionIdentity,
  issueCollection
from ironkeeper/storage/ownership.reconcile import SourceCoverage, CoverageStatus,
  coverageName, reportUndertaking
from ironkeeper/storage/ownership.collection import beginCollection,
  finalizeCollection, isIssued, isPending, collectorIdentitySource
from ironkeeper/util/sha256 import sha256
import ironkeeper/storage/ownership/zfsstatus as zfsstatus
import ironkeeper/storage/ownership/zfsmembership as zfsmembership
import ironkeeper/storage/sysfs as discovery
import ironkeeper/storage/identity as persistentidentity


from ironkeeper/storage/documents import nowUtc

type
  OwnershipRoots* = object
    ## The roots the passive ownership collection reads.
    sysfsRoot*: string
      ## The sysfs root. Defaults to `/sys`.
    procRoot*: string
      ## The procfs root. Defaults to `/proc`.
    devRoot*: string
      ## The device root, used to resolve a swap source. Defaults to `/dev`.
    udevDataRoot*: string
      ## The udev data directory the accepted discovery consults for the
      ## persistent identity of a device. Empty means `/run/udev/data`: the
      ## root of a real host, which is what a passive pass reads unless a
      ## fixture names another one.
  CollectionRequest* = object
    ## What a collection pass is **asked** to observe.
    ##
    ## A request is an input, never an authority: it names the subject, the
    ## roots to read and the obligations the pass undertakes. It carries no
    ## evidence record, no provider outcome that this pass did not observe
    ## and no collection identity, so a caller cannot hand the collector a
    ## conclusion and call it a collection.
    subjectKey*: string
      ## The device number to collect for.
    kernelName*: string
      ## The kernel name of the subject, as a label.
    registration*: string
      ## The registration identity the pass is run for.
    identityConfidence*: string
      ## The confidence of the identity of the subject as the identity stage
      ## of the invocation established it. It is an input of the pass and it
      ## is published **inside** the evidence, so that a consumer can refuse
      ## an evidence set that does not itself claim an authoritative
      ## identity rather than one a caller asserted beside it.
    roots*: OwnershipRoots
      ## The roots the pass reads.
    pathToKey*: Table[string, string]
      ## The mapping of a kernel path to a device key.
    undertaken*: seq[ProviderId]
      ## The obligations the pass declares it covers. Narrowing this never
      ## removes an obligation from the assessment or from the prerequisite
      ## completeness a consumer computes for itself.
    extraProviders*: seq[ProviderResult]
      ## The results of providers that ran **in the same pass** outside the
      ## passive observation - a bounded metadata probe, for example. An
      ## additional result never replaces what this pass observed; a
      ## differing result stands as a contradiction.
    extraEvidence*: seq[OwnershipEvidence]
      ## The evidence records that the same pass produced outside the
      ## passive observation. They are merged **before** the pass is
      ## finalised, so the identity of the pass binds them: an observation
      ## that the pass did not seal is not published as its evidence.
    extraCoverage*: seq[SourceCoverage]
      ## The coverage records of those same additional observations.
    extraBlockers*: seq[string]
      ## The blockers those same additional observations established. A
      ## blocker contributed inside the pass survives the pass exactly like a
      ## blocker the passive observation established.
    extraFindings*: seq[string]
      ## The findings those same additional observations raised.

  CollectedOwnershipState = object
    ## The sealed evidence of one collection pass.
    ##
    ## The fields are **not exported**. Nothing outside this module can
    ## construct one, replace its content, or rewrite the identity of the
    ## pass that produced it. A consumer receives a verifiable view of it,
    ## never a mutable authority-bearing structure.
    report: OwnershipReport
    identity: CollectionIdentity
    finalised: bool
    failure: string

  CollectedOwnership* = ref CollectedOwnershipState
    ## Ownership evidence that a collection pass produced and finalised.
    ##
    ## This is the only form of ownership evidence the guard accepts. A
    ## published `OwnershipReport` is a copy of it for the operator, and
    ## mutating that copy changes nothing about what the pass observed.

proc defaultOwnershipRoots*(): OwnershipRoots =
  ## The roots of a real Linux host.
  OwnershipRoots(sysfsRoot: "/sys", procRoot: "/proc", devRoot: "/dev")

proc readSwaps*(roots: OwnershipRoots,
                pathToKey: Table[string, string]): tuple[ok: bool,
                                                          entries: seq[SwapEntry],
                                                          reason: string,
                                                          provider: ProviderResult] =
  ## Read the swap inventory and resolve its sources.
  ##
  ## A source that names a block device is resolved through the device
  ## numbers of the inventory. A source that is a file is recorded as
  ## **unresolved**: the backing filesystem of a swap file is not established
  ## by the swap inventory alone, and an unresolved mapping is preserved as
  ## incomplete coverage rather than dropped.
  ##
  ## The outcome of the provider is **preserved**: `ok` and `reason` say
  ## what happened, and the `provider` result carries the classification.
  ## An unreadable inventory is **unavailable**, an empty successful
  ## inventory is **complete**, and a malformed inventory is **partial**.
  ## The three are distinct.
  result.entries = @[]
  result.provider = ProviderResult(provider: pvSwap, outcome: poUnavailable,
                                   reason: "the swap inventory was not read",
                                   source: "procfs")
  let path = roots.procRoot / "swaps"
  if not fileExists(path):
    result.reason = "the swap inventory is unavailable: " & path
    result.provider.reason = result.reason
    return
  var text = ""
  try:
    text = readFile(path)
  except IOError, OSError:
    result.reason = "the swap inventory could not be read: " & path
    result.provider.reason = result.reason
    return
  let parsed = parseSwaps(text)
  result.ok = true
  if parsed.malformed > 0:
    result.reason = "the swap inventory contains " & $parsed.malformed &
      " malformed record(s)"
    result.provider.outcome = poPartial
    result.provider.reason = result.reason
  else:
    result.provider.outcome = poComplete
    result.provider.reason = ""
  for entry in parsed.entries:
    var e = entry
    if e.source.startsWith("/dev/"):
      # The source is resolved by the **kernel name** of its last path
      # component: the device root of the invocation may be a synthetic
      # tree, and the source of the kernel is an absolute path of the
      # host. The join is by the device identity, never by the path.
      let name = e.source.split('/')[^1]
      if pathToKey.hasKey(name):
        e.deviceKey = pathToKey[name]
        e.resolved = true
      elif pathToKey.hasKey(e.source):
        e.deviceKey = pathToKey[e.source]
        e.resolved = true
      else:
        e.resolved = false
        e.reason = "the device " & e.source & " is not in the inventory"
    else:
      e.resolved = false
      e.reason = "the swap source is a file and its backing filesystem was " &
        "not established"
    result.entries.add e

func canonicalField(text: string): string =
  ## One field of the canonical rendering, length-prefixed so that no
  ## content can imitate the boundary of another field.
  $text.len & '%' & text

func canonicalRecord(fields: openArray[string]): string =
  ## One record of the canonical rendering.
  "$" & fields.join("") & ";"

func canonicalReport*(report: OwnershipReport): string =
  ## The canonical rendering of the authority-bearing content of a report.
  ##
  ## The rendering is **order independent** for the collections inside the
  ## report: provider results, evidence records, coverage records, blockers
  ## and findings are sorted before they are digested, so that the digest
  ## says what the pass observed and not in which order the observation
  ## happened to be assembled. The envelope of the pass - its ordinal, its
  ## marker, its window and its digest - is deliberately excluded: a digest
  ## cannot contain itself.
  var lines: seq[string] = @[]
  lines.add canonicalRecord([canonicalField("subject"),
                             canonicalField(report.subjectKey)])
  lines.add canonicalRecord([canonicalField("kernel_name"),
                             canonicalField(report.kernelName)])
  lines.add canonicalRecord([canonicalField("identity_confidence"),
                             canonicalField(report.identityConfidence)])
  lines.add canonicalRecord([canonicalField("registration"),
                             canonicalField(report.registration)])
  lines.add canonicalRecord([canonicalField("collected_at"),
                             canonicalField(report.collectedAt)])
  var providerLines: seq[string] = @[]
  for p in report.providers:
    providerLines.add canonicalRecord([canonicalField(providerName(p.provider)),
      canonicalField(outcomeName(p.outcome)), canonicalField(p.reason),
      canonicalField(p.source), canonicalField(p.sourceVersion)])
  sort(providerLines)
  lines.add canonicalRecord(providerLines)
  var evidenceLines: seq[string] = @[]
  for e in report.evidence:
    evidenceLines.add canonicalRecord([canonicalField(e.evidenceId),
      canonicalField($e.category), canonicalField($e.status),
      canonicalField(e.claim), canonicalField(e.scope),
      canonicalField(e.collectedAt), canonicalField(e.subject),
      canonicalField(e.registration), canonicalField(e.source),
      canonicalField(e.reason), canonicalField(e.relationships.join(">"))])
  sort(evidenceLines)
  lines.add canonicalRecord(evidenceLines)
  var coverageLines: seq[string] = @[]
  for c in report.coverage:
    coverageLines.add canonicalRecord([canonicalField(c.name),
      canonicalField(coverageName(c.status)), canonicalField(c.reason)])
  sort(coverageLines)
  lines.add canonicalRecord(coverageLines)
  var blockerLines = report.blockers
  sort(blockerLines)
  lines.add canonicalRecord(blockerLines.mapIt(canonicalField(it)))
  var findingLines = report.findings
  sort(findingLines)
  lines.add canonicalRecord(findingLines)
  lines.join("")

func evidenceDigest*(report: OwnershipReport): string =
  ## The integrity digest of the content of a report.
  let text = canonicalReport(report)
  if text.len == 0:
    return ""
  sha256(text.toOpenArrayByte(0, text.high))

func outsideInterval*(report: OwnershipReport, identity: CollectionIdentity): string =
  ## The first observation of the report that lies **outside** the interval
  ## of the pass that claims to have produced it, or the empty text.
  ##
  ## This is what binds an identity to the evidence and to the interval: an
  ## old report stamped with a newly minted identity carries observations at
  ## the instants the old pass made them, and those instants are not inside
  ## the new window. Replaying old content therefore fails on the interval,
  ## not on the goodwill of the reader.
  if identity.startedAt.len == 0 or identity.finishedAt.len == 0:
    return "the pass has no interval"
  if report.collectedAt.len == 0:
    return "the report states no collection instant"
  if report.collectedAt < identity.startedAt or
      report.collectedAt > identity.finishedAt:
    return "the collection instant " & report.collectedAt & " of the report is " &
      "outside the interval " & identity.startedAt & ".." &
      identity.finishedAt & " of the pass that claims it"
  for record in report.evidence:
    if record.collectedAt.len == 0:
      return "the evidence record " & record.evidenceId & " states no " &
        "collection instant"
    if record.collectedAt < identity.startedAt or
        record.collectedAt > identity.finishedAt:
      return "the evidence record " & record.evidenceId & " was observed at " &
        record.collectedAt & ", which is outside the interval " &
        identity.startedAt & ".." & identity.finishedAt & " of the pass that " &
        "claims it"
  ""
proc sealOwnership(report: OwnershipReport, started: CollectionIdentity):
                   CollectedOwnership =
  ## The **private finalisation boundary** of a collection pass.
  ##
  ## Nothing outside this module seals evidence. The digest is computed here,
  ## over the content the pass produced, and the identity of the pass is
  ## closed here, from the clock of this process. A pass that cannot be
  ## finalised yields an unsealed result carrying the reason, and every
  ## consumer of an unsealed result is refused.
  var sealed = report
  sealed.collectionDigest = evidenceDigest(report)
  let identity = finalizeCollection(started, sealed.collectionDigest)
  if identity.ordinal <= 0:
    return CollectedOwnership(report: sealed, identity: identity,
                              finalised: false,
                              failure: "the collection pass could not be " &
                                "finalised: its content or its interval is not " &
                                "verifiable")
  let interval = outsideInterval(sealed, identity)
  if interval.len > 0:
    return CollectedOwnership(report: sealed, identity: identity,
                              finalised: false,
                              failure: "the observations of the collection are " &
                                "not inside the interval of the pass: " & interval)
  sealed.collectionOrdinal = identity.ordinal
  sealed.collectionMarker = identity.marker
  sealed.collectionStartedAt = identity.startedAt
  sealed.collectionFinishedAt = identity.finishedAt
  sealed.collectionIdentity = identity.marker & ':' & $identity.ordinal
  CollectedOwnership(report: sealed, identity: identity, finalised: true,
                     failure: "")

proc verifyCollected*(evidence: CollectedOwnership, subject: string,
                      registration: string): string =
  ## Why this evidence is **not** the finalised evidence of a collection pass
  ## about `subject` at `registration`, or the empty text when it is.
  ##
  ## The verification recomputes the digest of the content it is looking at
  ## and compares it with the digest the pass stamped, and it re-checks the
  ## identity against the registry of this process. Content that was
  ## replaced after the pass finished therefore stops matching its own
  ## identity, and an identity that this process never finalised is not
  ## evidence that a pass happened.
  if evidence == nil:
    return "no ownership evidence was collected for the subject"
  if not evidence.finalised:
    return (if evidence.failure.len > 0: evidence.failure
            else: "the ownership evidence was never finalised by a collection")
  let identity = evidence.identity
  if not isIssued(identity):
    return "the collection identity of the ownership evidence was not issued " &
      "and finalised by this process, so it is not the product of a collection " &
      "this process ran"
  if identity.source != collectorIdentitySource:
    # An identifier is not proof that the evidence carrying it was collected.
    # An identity minted with an explicit window - by a witness, or by any
    # other code that never ran the observation - binds no content, and no
    # amount of stamping turns it into the product of a collection pass.
    return "the collection identity of the ownership evidence was minted " &
      "outside the collection boundary of this process, so it seals no " &
      "collected evidence"
  if evidence.report.collectionDigest.len == 0 or
      evidence.report.collectionDigest != identity.digest:
    return "the content of the ownership evidence no longer matches the " &
      "identity of the collection pass that produced it, so it was changed " &
      "after the pass finished"
  if evidenceDigest(evidence.report) != identity.digest:
    return "the content of the ownership evidence was replaced after the " &
      "collection pass finalised it"
  let interval = outsideInterval(evidence.report, identity)
  if interval.len > 0:
    return "the observations of the ownership evidence are not inside the " &
      "interval of the pass that claims them: " & interval
  if evidence.report.subjectKey != subject:
    return "the ownership evidence is about the device " &
      evidence.report.subjectKey & " and not the selected device " & subject
  if evidence.report.registration.len == 0:
    return "the ownership evidence names no registration, so it cannot be " &
      "bound to the selected registration"
  if evidence.report.registration != registration:
    return "the ownership evidence was collected for the registration " &
      evidence.report.registration & " and not the selected registration " &
      registration
  ""

proc reportOf*(evidence: CollectedOwnership): OwnershipReport =
  ## The published view of sealed evidence.
  ##
  ## The value is a **copy**. Publishing it, printing it or editing the copy
  ## changes nothing about what the pass observed, and it is not an authority
  ## that can be handed back to a guard.
  if evidence == nil:
    return OwnershipReport()
  evidence.report

proc identityOf*(evidence: CollectedOwnership): CollectionIdentity =
  ## The identity of the pass that produced the evidence.
  if evidence == nil:
    return CollectionIdentity()
  evidence.identity



when defined(ironkeeperTestSeams):
  type
    SeamObservations* = object
      ## The **isolated test seam** of the ownership observations.
      ##
      ## The seam supplies *observations* - a synthetic sysfs graph, mount
      ## records, namespace coverage and a swap inventory - and nothing
      ## else. It never supplies a report, a collection identity or a
      ## verdict: the pass is still begun, reconciled, digested, finalised
      ## and verified by the production code, so a witness that changes an
      ## observation exercises the real boundary instead of an
      ## approximation of it.
      graph*: BlockGraph
      mounts*: seq[MountRecord]
      coverage*: NamespaceCoverage
      swaps*: seq[SwapEntry]
      swapProvider*: ProviderResult
      zfsProcRoot*: string
        ## The procfs root whose ZFS subsystem state the membership observation
        ## consults. It is a synthetic tree, never the host procfs.
      zfsSysfsRoot*: string
        ## The sysfs root whose `module/zfs` entry the membership observation
        ## consults. It is a synthetic tree, never the host sysfs.

  var seamObservations: tuple[installed: bool, observations: SeamObservations]

  proc installSeamObservations*(observations: SeamObservations) =
    ## Install the synthetic observations of the seam. The seam is **never**
    ## installed by a production code path.
    seamObservations = (true, observations)

  proc clearSeamObservations*() =
    ## Remove the synthetic observations and return to the real roots.
    seamObservations = (false, SeamObservations())

  proc seamObservationsInstalled*(): bool =
    ## True while the synthetic observations are installed.
    seamObservations.installed

  proc tamperCollectedOwnership*(evidence: CollectedOwnership,
                                 report: OwnershipReport) =
    ## Replace the content behind a **sealed** evidence reference.
    ##
    ## This exists only to prove that the verification of the sealed
    ## boundary is not vacuous: it reproduces the attack the boundary is
    ## meant to refuse - a caller that reaches into a collected report and
    ## swaps its provider results after the pass finished. The sealed
    ## identity is deliberately left untouched, so the witness measures
    ## whether the content still matches the identity of its own pass.
    if evidence != nil:
      evidence.report = report

  proc rebindCollectedIdentity*(evidence: CollectedOwnership,
                                identity: CollectionIdentity) =
    ## Stamp sealed evidence with another collection identity.
    ##
    ## The witness of the replay counterexample: an **older** report that
    ## carries a **newer** issued identity. The content keeps the instants
    ## at which it was actually observed.
    if evidence != nil:
      evidence.identity = identity
      evidence.report.collectionOrdinal = identity.ordinal
      evidence.report.collectionMarker = identity.marker
      evidence.report.collectionStartedAt = identity.startedAt
      evidence.report.collectionFinishedAt = identity.finishedAt
      evidence.report.collectionIdentity = identity.marker & ':' &
        $identity.ordinal

proc observePass(request: CollectionRequest, collectedAt: string):
                 OwnershipReport =
  ## Run the observation of one pass and reconcile it.
  ##
  ## Every observation - the sysfs graph, the mount namespaces, the swap
  ## inventory and the active ZFS membership - is performed **here**, inside
  ## the interval of the pass, and every provider result is derived from what
  ## was observed. A caller contributes nothing to this list: the pass that
  ## claims an observation is the pass that makes it.
  var providers = request.extraProviders
  # The block graph of the pass is built **once**. The active ZFS membership is
  # bound through that same graph, so that the membership of a pool and the
  # dependencies of the subject are statements about one observation interval
  # and not about two walks that could disagree.
  var passGraph: BlockGraph
  when defined(ironkeeperTestSeams):
    if seamObservations.installed:
      passGraph = seamObservations.observations.graph
    else:
      passGraph = buildGraph(request.roots.sysfsRoot, collectedAt, nowUtc())
  else:
    passGraph = buildGraph(request.roots.sysfsRoot, collectedAt, nowUtc())
  # The roots whose ZFS subsystem state the observation consults. The seam may
  # point these at a synthetic tree; they never change the roots the mount
  # namespaces are enumerated from, and they never supply a result.
  var zfsSysfsRoot = request.roots.sysfsRoot
  var zfsProcRoot = request.roots.procRoot
  when defined(ironkeeperTestSeams):
    if seamObservations.installed:
      if seamObservations.observations.zfsSysfsRoot.len > 0:
        zfsSysfsRoot = seamObservations.observations.zfsSysfsRoot
      if seamObservations.observations.zfsProcRoot.len > 0:
        zfsProcRoot = seamObservations.observations.zfsProcRoot
  # The active ZFS membership is observed by the pass itself, at the instant of
  # the pass: the backend is invoked once and bounded, the document it answers
  # with is decoded against the qualified interface version, and the members
  # that document publishes are bound to the devices they actually resolve to.
  # A pool member is an owner, so this observation belongs to the assessment;
  # and an observation that could not be made leaves the provider unavailable,
  # unsupported or invalid rather than silent, because an unobserved pool member
  # is not an absent pool member.
  let status = zfsstatus.observeZfsStatus(zfsSysfsRoot, zfsProcRoot, collectedAt)
  var membership = zfsmembership.ZfsMembershipObservation()
  if status.document.decoded:
    # The inventory of the **same** pass supplies the persistent identity that a
    # member must reconcile against. The accepted discovery and identity
    # reconciliation of `storage/sysfs.nim` and `storage/identity.nim` are the
    # only identity authority in this pass; the membership module adds no second
    # one, and a member whose identity cannot be reconciled stays unbound.
    var inventory = discovery.discover(discovery.DiscoveryRoots(
      sysfsRoot: request.roots.sysfsRoot, devRoot: request.roots.devRoot,
      udevDataDir: (if request.roots.udevDataRoot.len > 0:
          request.roots.udevDataRoot else: "/run/udev/data")))
    persistentidentity.reconcile(inventory)
    membership = zfsmembership.observeZfsMembers(status.document, passGraph,
      inventory, request.roots.devRoot, request.roots.sysfsRoot)
  providers.add zfsstatus.providerResult(status, membership)

  when defined(ironkeeperTestSeams):
    if seamObservations.installed:
      let o = seamObservations.observations
      result = collectOwnership(request.subjectKey, request.kernelName,
        request.identityConfidence, request.registration, o.graph, o.mounts,
        o.coverage, o.swaps, o.swapProvider, providers,
        collectedAt, requested = reportUndertaking(request.undertaken))
    else:
      let namespaces = enumerateNamespaces(request.roots.procRoot)
      let swaps = readSwaps(request.roots, request.pathToKey)
      result = collectOwnership(request.subjectKey, request.kernelName,
        request.identityConfidence, request.registration, passGraph,
        namespaces.records, namespaces.coverage, swaps.entries, swaps.provider,
        providers, collectedAt,
        requested = reportUndertaking(request.undertaken))
  else:
    let namespaces = enumerateNamespaces(request.roots.procRoot)
    let swaps = readSwaps(request.roots, request.pathToKey)
    result = collectOwnership(request.subjectKey, request.kernelName,
      request.identityConfidence, request.registration, passGraph,
      namespaces.records, namespaces.coverage, swaps.entries, swaps.provider,
      providers, collectedAt, requested = reportUndertaking(request.undertaken))
  for record in zfsmembership.evidenceOf(membership, status.document,
                                         collectedAt):
    result.evidence.add record
  # Positive membership reaches the blocker derivation **inside** the pass, so
  # that a pool holding the subject - as itself, as its whole disk, as one of its
  # partitions or as a device the subject depends on - blocks an operation the
  # way a mount or a swap area does. An unbound member contributes no blocker and
  # no evidence of membership: it is carried by the provider outcome instead,
  # which leaves the coverage of the obligation open.
  for binding in zfsmembership.blockedBy(membership, passGraph,
                                         request.subjectKey):
    result.blockers.add "the imported ZFS pool " & binding.pool & " holds " &
      (if binding.kernelName.len > 0: binding.kernelName
       else: binding.deviceKey) & " (" & binding.deviceKey & ") as " &
      (if binding.vdevClass.len > 0: binding.vdevClass else: "a vdev") &
      " in state " & (if binding.state.len > 0: binding.state
                      else: "unstated")

  # The observations a pass produced outside the passive reading are merged
  # here, **before** the pass is finalised, so that the identity of the pass
  # binds them like everything else it observed.
  for record in request.extraEvidence:
    result.evidence.add record
  for record in request.extraCoverage:
    result.coverage.add record
  for blocker in request.extraBlockers:
    result.blockers.add blocker
  for finding in request.extraFindings:
    result.findings.add finding

proc collectSubjectOwnership*(request: CollectionRequest): CollectedOwnership =
  ## Run one ownership collection pass and **finalise** its evidence.
  ##
  ## This is the production collector. It owns the interval of the pass, the
  ## reconciliation of the observations, the digest of the content and the
  ## sealing of the result. A caller chooses what to observe; it never hands
  ## the collector a report to be trusted.
  if request.subjectKey.len == 0:
    return CollectedOwnership(finalised: false,
                              failure: "the collection request names no " &
                                "subject, so no pass can be run")
  if request.registration.len == 0:
    return CollectedOwnership(finalised: false,
                              failure: "the collection request names no " &
                                "registration, so its evidence could not be " &
                                "bound to a device registration")
  let started = beginCollection(request.subjectKey, request.registration)
  if started.ordinal <= 0:
    return CollectedOwnership(finalised: false,
                              failure: "no collection pass could be started " &
                                "for the requested subject")
  let collectedAt = nowUtc()
  let report = observePass(request, collectedAt)
  sealOwnership(report, started)



proc collectPassiveOwnership*(deviceKey: string, kernelName: string,
                              identityConfidence: string, registration: string,
                              roots: OwnershipRoots,
                              pathToKey: Table[string, string],
                              extraProviders: seq[ProviderResult] = @[]): OwnershipReport =
  ## Collect the ownership evidence of one device, passively, and publish it.
  ##
  ## The pass is run and finalised inside the collection boundary; what is
  ## returned is the **published copy** of that evidence. Mutating the copy
  ## changes nothing about what the pass observed, and the copy is not an
  ## authority a guard accepts.
  collectSubjectOwnership(CollectionRequest(subjectKey: deviceKey,
    kernelName: kernelName, registration: registration,
    identityConfidence: identityConfidence, roots: roots,
    pathToKey: pathToKey, extraProviders: extraProviders)).report
