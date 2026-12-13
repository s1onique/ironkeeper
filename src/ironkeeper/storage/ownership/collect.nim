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
  ProviderOutcome, pvSwap, pvRawConsumers, poComplete, poPartial, poUnavailable,
  outcomeName, providerName, requiredProviders
from ironkeeper/storage/ownership/graph import BlockGraph, buildGraph, nodeOf
from ironkeeper/storage/ownership/mounts import MountRecord, NamespaceCoverage,
  enumerateNamespaces
from ironkeeper/storage/ownership/swap import SwapEntry, parseSwaps
from ironkeeper/storage/ownership/reconcile import OwnershipReport, collectOwnership
from ironkeeper/storage/ownership/collection import CollectionIdentity,
  issueCollection
from ironkeeper/storage/ownership.reconcile import SourceCoverage, CoverageStatus,
  covComplete, coverageName, reportUndertaking, OwnershipArtifact
from ironkeeper/storage/ownership.collection import beginCollection,
  finalizeCollection, isIssued, isPending, abandonCollection,
  collectorIdentitySource
from ironkeeper/util/sha256 import sha256
import ironkeeper/storage/ownership/zfsstatus as zfsstatus
import ironkeeper/storage/ownership/zfsmembership as zfsmembership
import ironkeeper/storage/ownership/metadataprobe as metadataprobe
import ironkeeper/storage/ownership/rawconsumers as rawconsumers
from ironkeeper/storage/ownership/environment import ObservationEnvironment,
  hostEnvironment, fixtureEnvironment, substitutionReason,
  establishesHostCoverage, HostSysfsRoot, HostProcRoot, HostDevRoot,
  HostUdevDataRoot
import ironkeeper/storage/sysfs as discovery
import ironkeeper/storage/identity as persistentidentity
from ironkeeper/storage/types import DeviceRecord, Inventory, IdentityConfidence,
  icAuthoritative, icProbable, icAmbiguous, icUnresolved, confidenceName,
  identifierKindName, Identifier, IdentifierKind, ikScsiWwn, ikAtaWwn, ikNguid,
  ikEui64, ikNvmeUuid, ikSerial, ikDiskSeq, inLogicalUnit
from ironkeeper/storage/safety.devicehandle import DeviceHandle


from ironkeeper/storage/documents import nowUtc

type
  OwnershipRoots* = object
    ## Where one pass reads: the four roots of **one** observation environment.
    ##
    ## This is an internal view of an environment, never an input of a
    ## production request. A caller that could name these roots could place a
    ## synthetic sysfs inventory next to the real-host udev records and call the
    ## join evidence; `ownership/environment.nim` decides which environment a
    ## pass is allowed to read, and only a build compiled with the isolated test
    ## seam of ADR-0011 can substitute one.
    sysfsRoot*: string
      ## The sysfs root. Always named by the environment of the pass.
    procRoot*: string
      ## The procfs root. Always named by the environment of the pass.
    devRoot*: string
      ## The device root, used to resolve a swap source. Always named.
    udevDataRoot*: string
      ## The udev data directory the accepted discovery consults for the
      ## persistent identity of a device. Always named: leaving it unnamed
      ## would read the identity of a fixture subject from the real host, which
      ## is exactly the mixed environment this type must never describe.
  CollectionRequest* = object
    ## What a collection pass is **asked** to observe.
    ##
    ## A request is an input, never an authority: in a production build it
    ## names the subject, the obligation the pass undertakes and nothing else.
    ## The roots the pass reads, the confidence of the subject's persistent
    ## identity, the mapping of kernel paths to device keys, the evidence,
    ## coverage, blockers and findings of the pass and any additional provider
    ## result are all **established by the pass itself**, from observations made
    ## inside its own interval. A caller cannot hand the collector a conclusion
    ## and call it a collection.
    ##
    ## The fields below the production boundary exist only in a build compiled
    ## with `-d:ironkeeperTestSeams`, and they exist so that a qualified witness
    ## can place the observation sources at synthetic roots and add the result of
    ## a bounded non-passive observation that the same pass runs. A production
    ## binary does not contain those inputs at all: there is nothing for a caller
    ## to forge.
    subjectKey*: string
      ## The device number the pass is asked to observe. The pass resolves the
      ## device behind that number **itself**: the caller names what to look
      ## for, never what was found.
    undertaken*: seq[ProviderId]
      ## The obligations the pass declares it covers. Narrowing this never
      ## removes an obligation from the assessment or from the prerequisite
      ## completeness a consumer computes for itself.
    probe*: metadataprobe.ProbeRequest
      ## The operator's authorisation for the bounded metadata probe. This is
      ## an **operation** parameter: the pass performs the probe itself, inside
      ## its own interval, and never accepts a probe result from its caller.
    expectedRegistration*: string
      ## The registration the operator's authorized selection **expects** the
      ## subject to have. It is a constraint the pass reconciles its own fresh
      ## observation against, never an assertion of what was observed: the
      ## registration the pass publishes is the one the kernel states inside the
      ## interval of the pass, and a pass whose observation conflicts with this
      ## expectation refuses instead of completing. An empty expectation means
      ## the caller expressed none, which is not the same as an expectation of
      ## no registration.
    expectedIdentityKind*: string
      ## The kind of persistent identifier the operator's authorized selection
      ## was made against, as the stable wire name of the accepted identity
      ## vocabulary (`scsi_wwn`, `serial`, ...). Like the registration
      ## expectation this is a **constraint** and never an assertion: it states
      ## what the collector has to confirm about the device behind the number it
      ## resolved for itself, and the identity the pass publishes stays the one
      ## the accepted reconciliation observed. An empty kind with a non-empty
      ## value names an identifier without naming its kind, which the pass then
      ## confirms by value.
    expectedIdentityValue*: string
      ## The canonical value of the persistent identifier the authorized
      ## selection was made against. The pass reconciles its own fresh identity
      ## observation against it **before any active backend of the pass runs**,
      ## so a device that inherited the number of the device the operator
      ## authorized is refused instead of read. An empty value means the caller
      ## expressed no identity expectation, which is not an expectation of no
      ## identifier.
    when defined(ironkeeperTestSeams):
      roots*: OwnershipRoots
        ## The roots of one **named fixture environment**, substituted for the
        ## environment of the host this process runs on. All four roots have to
        ## be named: a substitution that named only some of them would read part
        ## of the evidence of one pass from a fixture and part of it from the
        ## host, which is a statement about neither, so such a request is
        ## refused instead of completed from the host. A pass that substitutes
        ## an environment publishes the scope it observed from, and a scope that
        ## is not the host establishes no host-wide coverage and no execution
        ## authority over the host.
      rootsHostScope*: bool
        ## A witness-only declaration that the substituted roots **stand for the
        ## host** of the pass, so that a witness can measure the rule about
        ## visibility - whether the pass enumerated the block graph, its
        ## dependencies and the mount namespaces of the host to the end -
        ## instead of the rule about which environment was read. The declaration
        ## is compiled out of a production build, where the environment of a
        ## pass is the host and nothing can be substituted for it. It never
        ## makes a fixture into a host: the published origin of the evidence
        ## stays `test-fixture` either way.
      kernelName*: string
        ## The kernel name the fixture host publishes for the subject. A
        ## production pass observes it.
      registration*: string
        ## The registration the fixture host publishes for the subject. A
        ## production pass observes it from the kernel's `diskseq` attribute.
      lateRegistration*: string
        ## The registration the fixture host publishes for the subject at the
        ## **end** of the interval of the pass. A production pass has no such
        ## field: it re-observes the subject there and the answer is whatever the
        ## kernel states at that instant. This field exists so that a witness can
        ## state that the device behind a number changed generation while the
        ## pass was observing it - the one substitution the collector can only
        ## catch by reconciling at the end of its own interval - and it publishes
        ## state, never authority: the reconciliation, the refusal and the
        ## retirement of the pass are the production code's. An empty value means
        ## the fixture publishes no change, which is not a claim that the pass
        ## re-observed anything.
      identityConfidence*: string
        ## The confidence of the subject's persistent identity as the identity
        ## stage of the invocation established it. A production pass performs
        ## that observation itself; the seam only lets a fixture state what the
        ## host it imitates publishes.
      identityKind*: string
        ## The kind of persistent identifier the fixture host publishes for the
        ## subject, as the wire name of the accepted identity vocabulary. A
        ## production pass resolves the identifier itself.
      identityValue*: string
        ## The canonical value of the identifier the fixture host publishes.
      pathToKey*: Table[string, string]
        ## The mapping of a kernel path to a device key, as the fixture
        ## inventory publishes it.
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
  ## The roots of the host this process runs on, as one complete environment.
  ## They are the roots `ownership/environment.nim` names, and no root is left
  ## unnamed: a pass that read part of its evidence from somewhere else is not
  ## reading this host.
  OwnershipRoots(sysfsRoot: HostSysfsRoot, procRoot: HostProcRoot,
                 devRoot: HostDevRoot, udevDataRoot: HostUdevDataRoot)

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
  lines.add canonicalRecord([canonicalField("observation_environment"),
                             canonicalField(report.observationEnvironment)])
  lines.add canonicalRecord([canonicalField("host_wide_coverage"),
                             canonicalField(if report.hostWideCoverage: "yes"
                                            else: "no")])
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

proc environmentOf*(request: CollectionRequest): ObservationEnvironment =
  ## The **observation environment** this pass reads.
  ##
  ## A production pass reads the environment of the host this process runs on:
  ## the evidence of that pass is the authority for an operation on that host,
  ## so which environment was read is decided by the trusted execution context
  ## and never by the caller. A build compiled with the isolated test seam may
  ## substitute one named fixture environment, and that substitution is
  ## published as fixture scope: it can never mint host execution authority.
  when defined(ironkeeperTestSeams):
    if request.roots.sysfsRoot.len > 0 or request.roots.procRoot.len > 0 or
        request.roots.devRoot.len > 0 or request.roots.udevDataRoot.len > 0:
      fixtureEnvironment(request.roots.sysfsRoot, request.roots.procRoot,
                         request.roots.devRoot, request.roots.udevDataRoot,
                         request.rootsHostScope)
    else:
      hostEnvironment()
  else:
    hostEnvironment()

proc rootsOf*(environment: ObservationEnvironment): OwnershipRoots =
  ## The roots of one environment as the providers and the accepted discovery
  ## consume them. Every root is named by the environment, so no provider ever
  ## decides for itself where a root the pass did not name is to be found.
  OwnershipRoots(sysfsRoot: environment.sysfsRoot,
                 procRoot: environment.procRoot, devRoot: environment.devRoot,
                 udevDataRoot: environment.udevDataRoot)

proc requestRoots*(request: CollectionRequest): OwnershipRoots =
  ## The roots this pass reads, from the environment the pass is allowed to
  ## read.
  ##
  ## The roots say **where** the pass looks; they say nothing about what was
  ## found there, and the pass performs every read itself. A production request
  ## contributes no roots at all: the environment is the host. Only a
  ## test-enabled build substitutes a fixture environment, and only a coherent
  ## one - see `substitutionReason` in `ownership/environment.nim`.
  rootsOf(environmentOf(request))

proc discoveryRootsOf(roots: OwnershipRoots): discovery.DiscoveryRoots =
  ## The roots of the accepted discovery, from the roots of this pass.
  discovery.DiscoveryRoots(sysfsRoot: roots.sysfsRoot, devRoot: roots.devRoot,
    udevDataDir: roots.udevDataRoot)

proc devicePathMap*(inventory: Inventory): Table[string, string] =
  ## The mapping of an access path, an alias or a kernel name to the device
  ## number that publishes it, as **this pass** observed it.
  ##
  ## The pass builds this mapping from its own inventory; a caller never states
  ## which path means which device. The kernel name is a join key too: the
  ## kernel reports a swap source as an absolute path of the host, while the
  ## device root of the invocation may name the same object elsewhere.
  result = initTable[string, string]()
  for d in inventory.devices:
    let key = d.major & ":" & d.minor
    if key == ":":
      continue
    for p in d.paths:
      if not result.hasKey(p):
        result[p] = key
    for a in d.aliases:
      if not result.hasKey(a):
        result[a] = key
    if not result.hasKey(d.kernelName):
      result[d.kernelName] = key

proc resolveSubjectRecord*(inventory: Inventory, subjectKey: string): DeviceRecord =
  ## The record the accepted discovery published for `subjectKey`, or an empty
  ## record when the inventory does not name that device number. An empty
  ## record is distinguishable from a resolved one by its empty major number,
  ## so absence is never a zero value.
  for d in inventory.devices:
    if d.major.len > 0 and d.major & ":" & d.minor == subjectKey:
      return d
  DeviceRecord()

proc confidenceOfLabel*(label: string): IdentityConfidence =
  ## The confidence vocabulary of `storage/types.nim` from its wire name.
  ## An unrecognised name is `unresolved`: an unusable label establishes no
  ## confidence.
  case label
  of "authoritative": icAuthoritative
  of "probable": icProbable
  of "ambiguous": icAmbiguous
  else: icUnresolved

type
    SubjectAuthority* = object
      ## What the pass established about its subject.
      ##
      ## This is not a second identity subsystem: it is the view of the
      ## **accepted** discovery and identity reconciliation of
      ## `storage/sysfs.nim` and `storage/identity.nim` for one subject. The
      ## pass resolves the subject itself, so the collector publishes the
      ## identity of the device it observed instead of repeating a statement its
      ## caller made about a device its caller had selected.
      observed*: bool
        ## False when the accepted discovery published no such device number.
      kernelName*: string
        ## The kernel name the discovery observed.
      registration*: string
        ## The registration generation the kernel reported (`diskseq`). Empty
        ## when the kernel reported none - absence, never a zero value.
      registrationSource*: string
        ## Which observation the registration came from.
      confidence*: IdentityConfidence
        ## The confidence of the persistent identity, as the accepted
        ## reconciliation classified it from every identifier it observed and
        ## from the duplicates and conflicts it found across the inventory.
      conflicts*: seq[string]
        ## The contradictory identity observations the reconciliation reported.
      identifiers*: seq[Identifier]
        ## The persistent identifiers the accepted reconciliation resolved for
        ## the subject, in the canonical form it produced them. Empty when the
        ## observation resolved none - absence, never a substitute value.

when defined(ironkeeperTestSeams):
  proc identifierKindOfName(name: string): IdentifierKind =
    ## The accepted identifier vocabulary read back from its wire name. Only a
    ## build compiled with the isolated test seam reads a kind name from an
    ## input: a production pass receives identifiers from the reconciliation of
    ## its own observation sources. A name the vocabulary does not recognise is
    ## published as a SCSI world-wide name, which a witness expecting another
    ## kind does not confirm.
    case name
    of "scsi_wwn": ikScsiWwn
    of "ata_wwn": ikAtaWwn
    of "nguid": ikNguid
    of "eui64": ikEui64
    of "nvme_uuid": ikNvmeUuid
    of "serial": ikSerial
    of "disk_sequence_number": ikDiskSeq
    else: ikScsiWwn

  proc fixtureIdentifiers(request: CollectionRequest): seq[Identifier] =
    ## The persistent identifiers the fixture host publishes for the subject, in
    ## the accepted `Identifier` shape. A production pass resolves them from the
    ## observation sources of its own environment.
    if request.identityValue.len == 0:
      return @[]
    @[Identifier(kind: identifierKindOfName(request.identityKind),
                 namespace: inLogicalUnit, value: request.identityValue,
                 original: request.identityValue, source: "<test seam>")]

  proc fixtureAuthority(request: CollectionRequest): SubjectAuthority =
      ## The authority of a **test fixture**: what the host the fixture imitates
      ## publishes for the subject. Only a build compiled with the isolated test
      ## seam has this path, and the pass then records that the confidence was
      ## published rather than observed.
      SubjectAuthority(observed: true, kernelName: request.kernelName,
                       registration: request.registration,
                       registrationSource: "<test seam>",
                       confidence: confidenceOfLabel(request.identityConfidence),
                       identifiers: fixtureIdentifiers(request),
                       conflicts: @["the identity of this subject was published " &
                                    "by a test fixture and was not observed from " &
                                    "a host"])

proc inventoryAuthority(inventory: Inventory, subjectKey: string):
                          SubjectAuthority =
    ## The subject's identity **as the accepted implementation established it**.
    ##
    ## `identity.reconcile` has already compared every identifier of the
    ## inventory, marked duplicate serials and recorded conflicts, and
    ## classified the confidence; the pass reads that conclusion instead of
    ## normalising identifiers a second time. A subject the discovery did not
    ## publish is `observed == false`, which is a refusal, never an empty
    ## observation.
    let device = resolveSubjectRecord(inventory, subjectKey)
    if device.major.len == 0:
      return SubjectAuthority(observed: false, confidence: icUnresolved,
        conflicts: @["the accepted discovery published no device numbered " &
                     subjectKey & " at the roots of this pass"])
    SubjectAuthority(observed: true, kernelName: device.kernelName,
      registration: device.diskSequence,
      registrationSource: (if device.diskSequence.len > 0:
                             "sysfs:diskseq of " & device.sysfsPath
                           else: ""),
      confidence: device.identity.confidence,
      identifiers: device.identity.identifiers,
      conflicts: device.identity.conflicts)

proc selectionConflict(request: CollectionRequest, authority: SubjectAuthority,
                       observedFrom: string): string =
  ## Reconcile the operator's authorized selection against what this pass
  ## observed, and name the conflict when the two disagree. An empty result
  ## means the fresh observation confirms the selection.
  ##
  ## The two sides are kept apart deliberately. The request states what the
  ## selection **expected** - a registration generation and the persistent
  ## identifier the authorization was made against - and the authority states
  ## what the pass observed for the device it resolved behind the requested
  ## number. An empty expectation means no expectation was expressed, never an
  ## expectation of nothing. A subject this pass did not observe is refused by
  ## the caller's own path, which says so in its own words.
  if not authority.observed:
    return ""
  if request.expectedRegistration.len > 0 and authority.registration.len > 0 and
      authority.registration != request.expectedRegistration:
    return "the subject " & request.subjectKey & " is registered as " &
      authority.registration & " " & observedFrom & ", while the authorized " &
      "selection expected the registration " & request.expectedRegistration &
      ", so the device at that number is not the device the operator authorized"
  if request.expectedIdentityValue.len > 0:
    if authority.identifiers.len == 0:
      return "the pass observed no persistent identifier for " &
        request.subjectKey & " " & observedFrom & ", so the persistent identity " &
        "the authorized selection was made against (" &
        request.expectedIdentityValue & ") could not be confirmed"
    var observed = ""
    var confirmed = false
    for id in authority.identifiers:
      if observed.len > 0:
        observed.add ", "
      observed.add identifierKindName(id.kind) & " " & id.value
      if id.value == request.expectedIdentityValue and
          (request.expectedIdentityKind.len == 0 or
           identifierKindName(id.kind) == request.expectedIdentityKind):
        confirmed = true
    if not confirmed:
      return "the subject " & request.subjectKey & " carries the persistent " &
        "identifier " & observed & " " & observedFrom & ", while the authorized " &
        "selection was made against " &
        (if request.expectedIdentityKind.len > 0:
           request.expectedIdentityKind & " "
         else: "") & request.expectedIdentityValue & ", so the device at that " &
        "number is not the device the operator authorized"
  return ""

proc authorityOf(request: CollectionRequest, inventory: Inventory):
                   SubjectAuthority =
    ## What the subject's identity **is**, as this pass establishes it.
    ##
    ## The kernel name, the registration generation and the confidence of the
    ## persistent identity are observations of the pass, taken from the
    ## inventory it discovered at the roots it reads. A caller states none of
    ## them.
    when defined(ironkeeperTestSeams):
      if request.identityConfidence.len > 0:
        return fixtureAuthority(request)
    inventoryAuthority(inventory, request.subjectKey)

proc authorityAtIntervalEnd(request: CollectionRequest, inventory: Inventory):
                            SubjectAuthority =
    ## What the subject's identity **is** at the instant the interval of the pass
    ## closes, as the pass establishes it by re-observing the environment it
    ## reads.
    ##
    ## A production pass performs a fresh discovery here and takes what that
    ## discovery and the accepted reconciliation publish: nothing about the
    ## subject at the end of the interval is an assertion of a caller, and a
    ## device that was replaced while the pass was observing it is caught by this
    ## observation rather than by trust in the observation that opened the
    ## interval. A test-enabled fixture states the registration its imitation of
    ## a host publishes at that instant, so that a witness can drive the one
    ## substitution that is invisible to every earlier check.
    when defined(ironkeeperTestSeams):
      if request.identityConfidence.len > 0:
        var published = fixtureAuthority(request)
        if request.lateRegistration.len > 0:
          published.registration = request.lateRegistration
          published.registrationSource = "<test seam: end of the interval>"
        return published
    inventoryAuthority(inventory, request.subjectKey)

proc discoverInventory(roots: OwnershipRoots): Inventory =
    ## One discovery of the accepted implementation, reconciled.
    var inventory = discovery.discover(discoveryRootsOf(roots))
    persistentidentity.reconcile(inventory)
    inventory

proc hasRestrictedVisibility(coverage: seq[SourceCoverage]): bool =
  ## True when a source whose completeness is what makes a view **host-wide**
  ## was not covered to the end.
  ##
  ## The block graph, its dependency edges and the mount namespaces of the host
  ## are the sources that decide whether an observer saw the whole host or only
  ## the part of it that was reachable. A pass that read the roots of the host
  ## but could not enumerate them to the end saw a restricted part of it, and a
  ## claim about the whole host cannot rest on that view however completely the
  ## providers that did answer answered.
  for record in coverage:
    if record.name in ["block_graph", "block_dependencies", "mount_namespaces"] and
        record.status != covComplete:
      return true
  false

proc observePass(request: CollectionRequest, collectedAt: string,
                 roots: OwnershipRoots, environment: ObservationEnvironment,
                 authority: SubjectAuthority,
                 inventory: Inventory, device: DeviceRecord,
                 ownedDescriptorsNamed:
                   seq[rawconsumers.OwnedDescriptor] = @[],
                 heldDescriptor: DeviceHandle = nil): OwnershipReport =
  ## Run the observation of one pass and reconcile it.
  ##
  ## Every observation - the sysfs block graph, the discovered inventory, the
  ## mount namespaces, the swap inventory, the active ZFS membership and, when
  ## the operator authorised it, the bounded metadata probe - is performed
  ## **here**, inside the interval of the pass, and every provider result is
  ## derived from what was observed. A caller contributes nothing to this list:
  ## the pass that claims an observation is the pass that makes it.
  var providers: seq[ProviderResult] = @[]
  when defined(ironkeeperTestSeams):
    providers = request.extraProviders
  # The block graph of the pass is built **once**. The active ZFS membership is
  # bound through that same graph, so that the membership of a pool and the
  # dependencies of the subject are statements about one observation interval
  # and not about two walks that could disagree.
  var passGraph: BlockGraph
  when defined(ironkeeperTestSeams):
    if seamObservations.installed:
      passGraph = seamObservations.observations.graph
    else:
      passGraph = buildGraph(roots.sysfsRoot, collectedAt, nowUtc())
  else:
    passGraph = buildGraph(roots.sysfsRoot, collectedAt, nowUtc())
  # The roots whose ZFS subsystem state the observation consults. The seam may
  # point these at a synthetic tree; they never change the roots the mount
  # namespaces are enumerated from, and they never supply a result.
  var zfsSysfsRoot = roots.sysfsRoot
  var zfsProcRoot = roots.procRoot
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
    membership = zfsmembership.observeZfsMembers(status.document, passGraph,
      inventory, roots.devRoot, roots.sysfsRoot)
  providers.add zfsstatus.providerResult(status, membership)
  # The **raw artefact** of the backend is retained with the evidence. The
  # pass published the digest of these bytes; a reader who cannot obtain the
  # bytes cannot check that digest, so the bytes travel with the evidence and
  # are written into the invocation-owned bundle.
  if status.artifact.len > 0:
    result.rawArtifacts.add OwnershipArtifact(
      name: "zfs-status.json", backend: "zpool status --json",
      content: status.artifact, digest: status.artifactDigest,
      toolVersion: status.toolVersion)
  # The operator-authorised metadata probe runs **inside** the pass, over the
  # device the pass resolved and the registration the pass observed. Its
  # records join the pass before the pass is finalised, so the identity of the
  # pass binds them like any other observation.
  # The operator-authorised metadata probe runs **inside** the pass, over the
  # device the pass resolved and the registration the pass observed. Its
  # records join the pass before the pass is finalised, so the identity of the
  # pass binds them like any other observation.
  #
  # When the caller holds a **verified descriptor** for the subject, the probe
  # reads through **that** descriptor and does not reopen a pathname. The
  # staged admission path acquires the descriptor in stage B and keeps it, so
  # the probe of stage C reads exactly the object the guard verified and the
  # reservation covers. A pathname reopen between the stages would be a
  # substitution hazard: the pathname may name a different object by the time
  # it is opened.
  let probe = metadataprobe.runMetadataProbeOver(device, request.probe,
    request.subjectKey, authority.registration, collectedAt, heldDescriptor)
  for provider in probe.providers:
    providers.add provider
  # ---- the raw consumers ----------------------------------------------------
  #
  # The raw-consumer observation runs **before** the reconciliation, so that
  # its provider result is part of the content the reconciliation merges and
  # the digest of the pass binds.
  #
  # It ran **after** the reconciliation in the predecessor, so the provider
  # result was added to the pass's own provider list while the report had
  # already been built from that list: the raw-consumer obligation was never
  # in the report, the reconciliation published it as `not_reported`, and the
  # intrusive prerequisite set could therefore never be complete. The
  # observation was performed and its answer discarded, which is the same
  # defect as never having performed it.
  #
  # The observation is **passive**: it reads procfs and never opens a device.
  # It is the only observation that names the **processes** that hold the
  # subject open, and the kernel block graph does not name them.
  #
  # The observation is only run when the pass **undertook** the raw-consumer
  # obligation. A pass that did not undertake it reports no such obligation,
  # and a pass that undertook it reports what it saw.
  #
  # The **exact descriptors this invocation opened** are named by the code
  # that opened them - the guard, from the handle it verified - and passed
  # into the pass. They are not taken from the request, because a caller that
  # could name arbitrary descriptors could hide a consumer. A pass with no
  # such descriptor (every ordinary CLI collection) excludes nothing and is
  # therefore fail-closed: anything that holds the subject open blocks.
  var observedConsumers: seq[rawconsumers.RawConsumer] = @[]
  var rawCoverageEntries: seq[SourceCoverage] = @[]
  var rawEvidence: seq[OwnershipEvidence] = @[]
  var rawFindings: seq[string] = @[]
  if request.undertaken.anyIt(it == pvRawConsumers):
    let owned = rawconsumers.ownedDescriptorKeys(ownedDescriptorsNamed)
    let raw = rawconsumers.observeRawConsumers(roots.procRoot, passGraph,
      request.subjectKey, authority.registration, collectedAt, owned,
      $getCurrentProcessId())
    for provider in raw.providers:
      providers.add provider
    observedConsumers = raw.consumers
    rawCoverageEntries = raw.coverageEntries
    rawEvidence = raw.evidence
    rawFindings = raw.findings
  # The mapping of a kernel path to a device number is built from the inventory
  # of this pass. A caller never states which path names which device.
  var pathToKey = devicePathMap(inventory)
  when defined(ironkeeperTestSeams):
    if request.pathToKey.len > 0:
      pathToKey = request.pathToKey
    if seamObservations.installed:
      let o = seamObservations.observations
      result = collectOwnership(request.subjectKey, authority.kernelName,
        confidenceName(authority.confidence), authority.registration, o.graph, o.mounts,
        o.coverage, o.swaps, o.swapProvider, providers, collectedAt,
        requested = reportUndertaking(request.undertaken))
    else:
      let namespaces = enumerateNamespaces(roots.procRoot)
      let swaps = readSwaps(roots, pathToKey)
      result = collectOwnership(request.subjectKey, authority.kernelName,
        confidenceName(authority.confidence), authority.registration, passGraph,
        namespaces.records, namespaces.coverage, swaps.entries, swaps.provider,
        providers, collectedAt, requested = reportUndertaking(request.undertaken))
  else:
    let namespaces = enumerateNamespaces(roots.procRoot)
    let swaps = readSwaps(roots, pathToKey)
    result = collectOwnership(request.subjectKey, authority.kernelName,
      confidenceName(authority.confidence), authority.registration, passGraph,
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
  # The records of the probe the pass ran are merged **before** the pass is
  # finalised, so that the identity of the pass binds them like everything else
  # it observed.
  for record in probe.evidence:
    result.evidence.add record
  for record in probe.coverage:
    result.coverage.add record
  for blocker in probe.blockers:
    result.blockers.add blocker
  for finding in probe.findings:
    result.findings.add finding
  # The raw consumers that were observed **before** the reconciliation are
  # published as **blockers**: a process that holds the subject open is an
  # **owner** of it, and it blocks an intrusive operation the way a mount or
  # a swap area does.
  #
  # The provider result itself already reached the report, through the pass's
  # provider list that the reconciliation merged; what remains here is the
  # positive finding, which the reconciliation cannot derive on its own
  # because it is a fact about a **process** and not about a device.
  for consumer in observedConsumers:
    result.blockers.add "the process " & consumer.pid &
      (if consumer.command.len > 0: " (" & consumer.command & ")" else: "") &
      " holds the subject open through the descriptor " & consumer.descriptor
  # The **coverage**, the **evidence** and the **findings** of the raw-consumer
  # observation join the report here, after the reconciliation, exactly as the
  # records of the bounded probe join it. The provider **result** reached the
  # report through the pass's provider list that the reconciliation merged;
  # what joins it here is what the reconciliation cannot derive on its own.
  #
  # Without them the report carried the outcome of the observation and none of
  # its coverage: a reader saw that the obligation was covered and could not
  # see how completely the scope was read, which is the very distinction the
  # observation exists to make.
  for record in rawEvidence:
    result.evidence.add record
  for record in rawCoverageEntries:
    result.coverage.add record
  for finding in rawFindings:
    result.findings.add finding
  when defined(ironkeeperTestSeams):
    # A seam witness may add the result of a bounded observation that the same
    # pass performed outside the passive reading. The seam is compiled only into
    # a test build; a production pass has no such input.
    for record in request.extraEvidence:
      result.evidence.add record
    for record in request.extraCoverage:
      result.coverage.add record
    for blocker in request.extraBlockers:
      result.blockers.add blocker
    for finding in request.extraFindings:
      result.findings.add finding
  # The environment the pass read is part of what the pass established. It is
  # published with the evidence and bound into the digest of the content, so
  # that a reader sees whether a claim was made about the host this process runs
  # on or about a fixture, and so that a restricted view can never be mistaken
  # for host-wide coverage.
  result.observationEnvironment = environment.origin
  result.hostWideCoverage = establishesHostCoverage(environment) and
    not hasRestrictedVisibility(result.coverage)
  # Which environment the pass read, and how completely it could see the host
  # behind those roots, are two different obligations and are published as two
  # coverage records. A reader of the evidence can then see which of the two a
  # claim rests on: a pass at a fixture environment has complete visibility of
  # the tree it was given and no host-wide coverage at all, while a pass at the
  # roots of the host can have host scope and still have seen only part of it.
  result.coverage.add SourceCoverage(
    name: "observation_environment",
    status: (if establishesHostCoverage(environment): covComplete
             else: covPartial),
    reason: (if establishesHostCoverage(environment): ""
             else: "the pass read a substituted test environment, so it " &
               "establishes no coverage of the host this process runs on"))
  result.coverage.add SourceCoverage(
    name: "host_visibility",
    status: (if not hasRestrictedVisibility(result.coverage): covComplete
             else: covPartial),
    reason: (if not hasRestrictedVisibility(result.coverage): ""
             else: "a source that decides whether the view was host-wide - the " &
               "block graph, its dependencies or the mount namespaces - was not " &
               "covered to the end, so the pass saw a restricted part of the host"))

proc collectSubjectOwnership*(request: CollectionRequest,
                              ownedDescriptorsNamed:
                                seq[rawconsumers.OwnedDescriptor] = @[],
                              heldDescriptor: DeviceHandle = nil):
                                CollectedOwnership =
  ## Run one ownership collection pass and **finalise** its evidence.
  ##
  ## This is the production collector. It owns the roots it reads, the
  ## resolution of the subject, the observation of that subject's kernel name,
  ## registration and persistent-identity confidence, the graph, the inventory,
  ## the providers, the active observation the operator authorised, the
  ## reconciliation, the interval of the pass, the digest of the content and the
  ## sealing of the result. A caller names what to observe and authorises the
  ## active observation; it never hands the collector a report to be trusted.
  if request.subjectKey.len == 0:
    return CollectedOwnership(finalised: false,
                              failure: "the collection request names no " &
                                "subject, so no pass can be run")
  let environment = environmentOf(request)
  let incoherent = substitutionReason(environment)
  if incoherent.len > 0:
    # A substitution that names only part of the environment a pass reads is not
    # a fixture at all: it is a synthetic inventory joined with the records of
    # the host this process runs on, and the evidence it would produce is about
    # neither. The pass refuses rather than completing the missing roots from the
    # host, because completing them is how a fixture becomes host authority.
    return CollectedOwnership(finalised: false, failure: incoherent)
  let roots = rootsOf(environment)
  # The subject is resolved **before** the pass begins, because the pass is
  # named by the registration it observed and not by a registration its caller
  # asserted. That first resolution only says which pass to begin: the identity
  # the pass publishes is the one it observed **inside** its own interval.
  let preliminaryInventory = discoverInventory(roots)
  let preliminary = authorityOf(request, preliminaryInventory)
  # The operator's authorized selection may **constrain** the registration the
  # subject is expected to carry; it may not assert what the collector observes.
  # The expectation is reconciled against the collector's own fresh observation
  # here, before the pass begins and therefore before any active backend of the
  # pass can run: a device that inherited the number of a device the operator
  # never authorized is refused at this point rather than read.
  let preliminaryConflict = selectionConflict(request, preliminary,
    "when the subject was resolved for this pass")
  if preliminaryConflict.len > 0:
    return CollectedOwnership(finalised: false, failure: preliminaryConflict)
  when defined(ironkeeperTestSeams):
    if preliminary.registration.len == 0:
      # Even behind the seam the refusal says **why** nothing could be bound:
      # a fixture that published no registration, a subject this pass did not
      # observe, or a device the kernel states no generation for. An empty
      # observation is never returned in place of a refusal.
      let reason =
        if request.identityConfidence.len > 0:
          "the collection request names no registration, so its evidence " &
          "could not be bound to a device registration"
        elif not preliminary.observed:
          "the subject " & request.subjectKey & " was not observed at the " &
          "roots of this pass, so no registration could be bound to it"
        else:
          "the kernel states no registration for " & request.subjectKey &
          ", so the evidence of the pass could not be bound to a device " &
          "registration"
      return CollectedOwnership(finalised: false, failure: reason)
  else:
    if not preliminary.observed:
      return CollectedOwnership(finalised: false,
                                failure: "the subject " & request.subjectKey &
                                  " is not a device this host names: " &
                                  (if preliminary.conflicts.len > 0:
                                     preliminary.conflicts[0]
                                   else: "the accepted discovery published no " &
                                     "such device"))
    if preliminary.registration.len == 0:
      return CollectedOwnership(finalised: false,
                                failure: "the kernel states no registration " &
                                  "for " & request.subjectKey & ", so the " &
                                  "evidence of the pass could not be bound to a " &
                                  "device registration")
  let started = beginCollection(request.subjectKey, preliminary.registration)
  if started.ordinal <= 0:
    return CollectedOwnership(finalised: false,
                              failure: "no collection pass could be started " &
                                "for the requested subject")
  # A begun pass owns a pending identity, and every way out of this procedure
  # that does not seal has to retire it - including an exception raised inside a
  # provider. A pending identity describes an interval in which this process
  # claims a collection is in flight over one published device state; once the
  # pass is refused that state no longer holds, and an identity a later
  # finalisation could still match would bind content to an interval that never
  # contained it. Retirement mints nothing, so a pass that did not seal leaves
  # neither sealed authority nor pending authority behind.
  defer:
    if isPending(started):
      discard abandonCollection(started)
  let collectedAt = nowUtc()
  # The authority of the pass, observed **inside** its interval. A registration
  # that changed between the resolution of the subject and this re-observation
  # is a substitution: the pass is refused rather than bound to a device that
  # is no longer the one the invocation resolved.
  let inventory = discoverInventory(roots)
  let authority = authorityOf(request, inventory)
  if authority.registration != preliminary.registration:
    return CollectedOwnership(finalised: false,
                              failure: "the registration of " & request.subjectKey &
                                " changed between the resolution of the subject " &
                                "and its re-observation inside the interval of " &
                                "the pass, so the pass would not be about the " &
                                "device the invocation resolved")
  # The operator's expectation is reconciled a second time against the
  # observation **inside** the interval, because the pass is bound to what it
  # observed there and not to the observation that only decided which pass to
  # run. A device that took over the number between those two observations is
  # therefore refused here as well, and still before any active backend of the
  # pass - the metadata probe in particular - has been entered.
  let intervalConflict = selectionConflict(request, authority,
    "inside the interval of this pass")
  if intervalConflict.len > 0:
    return CollectedOwnership(finalised: false, failure: intervalConflict)
  let device = resolveSubjectRecord(inventory, request.subjectKey)
  let report = observePass(request, collectedAt, roots, environment, authority,
                           inventory, device, ownedDescriptorsNamed,
                           heldDescriptor)
  # The interval of the pass closes with a reconciliation of its subject, and it
  # closes **before** any authority is sealed. The observation that opened the
  # interval and the observation inside it can both agree and still be stale by
  # the time the last provider answered: a device removed and re-created during
  # the pass carries a new registration generation, and evidence gathered across
  # that event describes no single device. The pass therefore re-observes the
  # subject at the end of its own interval and refuses to seal if the subject is
  # gone or has changed generation. What the pass positively established is still
  # returned - it is a real observation of a device that existed - but it is
  # returned unsealed, so nothing downstream can use it as authority.
  let closing = authorityAtIntervalEnd(request, discoverInventory(roots))
  if not closing.observed:
    return CollectedOwnership(report: report, finalised: false,
                              failure: "the subject " & request.subjectKey &
                                " is no longer observed at the roots of this " &
                                "pass at the end of its interval, so the pass " &
                                "would seal evidence about a device that " &
                                "disappeared while it was being collected")
  if closing.registration != authority.registration:
    return CollectedOwnership(report: report, finalised: false,
                              failure: "the registration of " &
                                request.subjectKey & " changed from " &
                                authority.registration & " to " &
                                closing.registration & " at the end of the " &
                                "interval of the pass, so the evidence of the " &
                                "pass spans two device registrations and is not " &
                                "about one device")
  sealOwnership(report, started)

proc collectPassiveOwnership*(deviceKey: string,
                              undertaken: seq[ProviderId] = @[],
                              probe: metadataprobe.ProbeRequest =
                                metadataprobe.ProbeRequest()):
                                OwnershipReport =
  ## Collect the ownership evidence of one device and publish it.
  ##
  ## The pass is run and finalised inside the collection boundary; what is
  ## returned is the **published copy** of that evidence. Mutating the copy
  ## changes nothing about what the pass observed, and the copy is not an
  ## authority a guard accepts.
  ##
  ## This entry point reads the environment of the host this process runs on and
  ## takes no roots at all: an advisory publication that could name roots would
  ## be an authority-injection seam with a different name. A test-enabled build
  ## publishes the evidence of a fixture pass through
  ## `fixturePassiveOwnership` below, which is compiled out of a production
  ## binary.
  collectSubjectOwnership(CollectionRequest(subjectKey: deviceKey,
    undertaken: undertaken, probe: probe)).report

when defined(ironkeeperTestSeams):
  proc fixturePassiveOwnership*(deviceKey: string, roots: OwnershipRoots,
                                undertaken: seq[ProviderId] = @[],
                                probe: metadataprobe.ProbeRequest =
                                  metadataprobe.ProbeRequest()):
                                  OwnershipReport =
    ## The **test-enabled** publication path of a fixture pass.
    ##
    ## A coherent fixture environment names every root it reads; an
    ## incomplete one is refused by the collection boundary itself, and the
    ## evidence of a pass that read a fixture publishes fixture scope, so no
    ## consumer can read it as host-wide coverage or hand it to a guard as
    ## authority over the host.
    collectSubjectOwnership(CollectionRequest(subjectKey: deviceKey,
      undertaken: undertaken, roots: roots, probe: probe)).report
