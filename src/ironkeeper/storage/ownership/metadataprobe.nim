## The operator-authorised bounded metadata probe of one device.
##
## The probe is the only **active** observation the ownership collection
## performs: it opens one device read-only and reads a bounded set of regions
## for residual ownership signatures. It never writes, never reads the whole
## device and never probes a device the operator did not select.
##
## ## Who owns the effect
##
## The collection pass owns this effect. The pass asks for the probe through an
## **operation parameter** - the operator's request and the operator's explicit
## wake authorisation - and performs it inside its own interval, so the probe's
## evidence is bound by the identity of the pass exactly like the passive
## observations are. A caller never hands the collector probe results from
## outside the pass: the contribution below is what the pass produced, not what
## its caller assembled.
##
## ## What the probe is authority for
##
## The authority of the probe is the opened **descriptor**, not the pathname.
## After the descriptor is opened, the object it names is verified against the
## device the pass itself resolved: device number, registration and geometry.
## A substituted regular file, a character device or another block device is
## refused before a single byte is read.
##
## ## What a completed probe does not establish
##
## A recognised signature is a **blocker**. A probe that failed, was cut
## short or was never run is incomplete coverage, never an absence. A probe
## that completed is an absence **only inside the qualified detector set of
## the linked libblkid version**: it says nothing about data, proprietary
## metadata or residual ownership that no detector in that set recognises,
## and it never says that a recognised signature's subsystem is active.

import std/[os, posix, strutils]

from ironkeeper/storage/types import DeviceRecord
from ironkeeper/storage/ownership.types import OwnershipEvidence,
  ecFilesystemSignature, ecPartitionTable, ecLvmPv, ecMdMember, ecZfsLabel,
  ecSwap, ecUnsupportedStorageRelationship, EvidenceCategory,
  esPresent, esConflicting
from ironkeeper/storage/ownership.providers import ProviderResult,
  ProviderId, providerName, pvResidualSignature, pvZfsResidualLabel,
  pvLvmResidual, pvMdResidual, ProviderOutcome, poComplete, poPartial,
  poUnavailable, poUnsupported
from ironkeeper/storage/ownership.reconcile import SourceCoverage,
  CoverageStatus, covComplete, covPartial, covUnavailable
from ironkeeper/storage/safety/devicehandle import acquireReadOnly, close,
  verifyHandle, GeometryExpectation, DeviceHandle
import ironkeeper/storage/safety/blkidapi as blkid
from ironkeeper/storage/safety/admissionlock import StateRootEnv, DefaultStateRoot
from ironkeeper/storage/ownership.qualificationrecord import
  QualificationRecord, emptyQualificationRecord,
  loadQualificationRecord, saveQualificationRecord, withQualification,
  qualificationFor, UnqualifiedUntilNativeEvidence
from ironkeeper/storage/ownership.producerwitness import ProducerWitnessEvidence
import ironkeeper/storage/ownership.producerwitness as producerwitness
import ironkeeper/storage/ownership.qualificationrecord as qualificationrecord
# The one residual-signature backend of this project: a thin boundary over
# libblkid's low-level probe, bound to the descriptor this probe already
# opened and verified. It is compiled only where the library is linked, and
# where it is not, it reports the backend unavailable rather than answering
# the question it cannot answer.

type
  ProbeRequest* = object
    ## The operator's authorisation for one active observation.
    requested*: bool
      ## True when the operator asked for the metadata probe.
    wakeAuthorized*: bool
      ## True when the operator explicitly authorised the device to be woken.
      ## The probe needs **both** this and `requested`: an unauthorised probe
      ## is never performed.

  ProbeContribution* = object
    ## What the probe **observed** inside one collection pass.
    providers*: seq[ProviderResult]
    evidence*: seq[OwnershipEvidence]
    coverage*: seq[SourceCoverage]
    blockers*: seq[string]
    findings*: seq[string]
    performed*: bool
      ## True when the probe reached the device. An unauthorised or refused
      ## probe contributes records without having read anything, and this
      ## field says so.
    ok*: bool
      ## True when the probe completed over the verified descriptor.

proc accessPathOf(device: DeviceRecord): string =
  ## The first access path the accepted discovery published for `device`.
  for p in device.paths:
    return p
  ""

proc canonicalPath*(path: string): string =
  ## The canonical form of `path`, so that the descriptor names a stable object
  ## rather than a link that could be replaced between the resolution and the
  ## open. A path that cannot be canonicalised is used as stated.
  if path.len == 0:
    return ""
  var buffer: array[4096, char]
  let resolved = posix.realpath(path.cstring, cast[cstring](addr buffer[0]))
  if resolved.isNil:
    path
  else:
    $resolved

func tagOf(record: blkid.BlkidRecord, name: string): string =
  ## The value of one tag of one recognised candidate, or the empty text when
  ## the library did not publish it. Absence is never rendered as a value.
  for value in record.values:
    if value.name == name:
      return value.text
  ""

type ProbeCandidate* = object
  ## What one recognised candidate of the qualified probe means in the
  ## ownership vocabulary.
  category*: EvidenceCategory
    ## The ownership category the recognised metadata belongs to.
  name*: string
    ## The name libblkid gave the recognised format.
  detail*: string
    ## The tags that support the categorisation, as published by the library.

func classifyCandidate*(record: blkid.BlkidRecord): ProbeCandidate =
  ## Map one recognised candidate onto the closed ownership vocabulary.
  ##
  ## The mapping goes through the tags libblkid itself publishes - TYPE,
  ## USAGE and the partition-table tags - and never through a guess about the
  ## device. A recognised signature is **residual metadata**: it records that
  ## the medium carries that metadata, and it is not evidence that the
  ## corresponding subsystem is active.
  let kind = tagOf(record, "TYPE")
  let usage = tagOf(record, "USAGE")
  var scheme = tagOf(record, "PART_ENTRY_SCHEME")
  if scheme.len == 0:
    scheme = tagOf(record, "PTTYPE")
  var detail = ""
  for value in record.values:
    if detail.len > 0: detail.add ","
    detail.add value.name
    detail.add "="
    detail.add value.text
  if kind.len == 0 and scheme.len > 0:
    return ProbeCandidate(category: ecPartitionTable,
                          name: "partition-table:" & scheme, detail: detail)
  case kind
  of "zfs_member":
    return ProbeCandidate(category: ecZfsLabel, name: kind, detail: detail)
  of "LVM2_member", "LVM1":
    return ProbeCandidate(category: ecLvmPv, name: kind, detail: detail)
  of "linux_raid_member":
    return ProbeCandidate(category: ecMdMember, name: kind, detail: detail)
  of "swap":
    return ProbeCandidate(category: ecSwap, name: kind, detail: detail)
  else:
    if usage == "filesystem":
      return ProbeCandidate(category: ecFilesystemSignature,
                            name: (if kind.len > 0: kind else: "filesystem"),
                            detail: detail)
    # A recognised format with no category in this vocabulary is recorded as
    # an uninterpreted ownership relationship: the positive finding is kept
    # and the vocabulary gap is stated instead of being papered over.
    return ProbeCandidate(
      category: ecUnsupportedStorageRelationship,
      name: (if kind.len > 0: kind
             else: (if usage.len > 0: usage else: "unattributed")),
      detail: detail)

type
  ResidualObligation* = object
    ## One residual-ownership obligation and what one acquisition says about it.
    provider*: ProviderId
      ## The provider this obligation belongs to.
    category*: EvidenceCategory
      ## The evidence category a positive finding of this obligation carries.
    detector*: string
      ## The libblkid format name that satisfies this obligation.
      ##
      ## This is the **exact** format the qualified detector set recognises
      ## for this obligation. A detector that the linked library version does
      ## not recognise at all leaves this empty, and the obligation is then
      ## reported unsupported rather than negative.
    recognised*: bool
      ## True when this acquisition recognised the detector's format.
    supported*: bool
      ## True when the qualified detector set of the linked library version
      ## contains this detector at all.
      ##
      ## A detector the library cannot recognise is an **unqualified** one:
      ## the library never had the means to answer the question, so the
      ## absence of the answer says nothing about the medium. Such an
      ## obligation is reported unsupported and stays an open obligation; it
      ## is never a qualified negative.

func residualObligations*(): seq[ResidualObligation] =
  ## The residual-ownership obligations this module answers.
  ##
  ## The obligations are separate from the generic residual-signature
  ## provider because each names a **specific** residual metadata class that
  ## an intrusive operation has to account for. They are all answered from
  ## **one** acquisition: the medium is scanned once, and the candidates the
  ## library recognised are routed to the obligations they satisfy. Three
  ## separate scans of the same medium would read the same bytes three times
  ## and could disagree with one another.
  @[ResidualObligation(provider: pvZfsResidualLabel, category: ecZfsLabel,
      detector: "zfs_member"),
    ResidualObligation(provider: pvLvmResidual, category: ecLvmPv,
      detector: "LVM2_member"),
    ResidualObligation(provider: pvMdResidual, category: ecMdMember,
      detector: "linux_raid_member")]

func providerOutcomeOf*(outcome: blkid.BlkidOutcomeKind): ProviderOutcome =
  ## The completeness of the residual-signature obligation for one probe
  ## outcome. A backend that is absent, failed or cut short is never
  ## completeness - and never an absence of ownership either.
  case outcome
  of bkCompleted, bkNegative, bkAmbiguous: poComplete
  of bkIncomplete, bkLibraryError, bkUnresolved: poPartial
  of bkBoundaryError, bkUnavailable: poUnavailable

func coverageStatusOf*(outcome: blkid.BlkidOutcomeKind): CoverageStatus =
  ## The coverage of the `signatures` source for one probe outcome.
  case outcome
  of bkCompleted, bkNegative, bkAmbiguous: covComplete
  of bkIncomplete, bkLibraryError, bkUnresolved: covPartial
  of bkBoundaryError, bkUnavailable: covUnavailable

var installedQualificationRecord = emptyQualificationRecord()
  ## The qualification authority this process consults.
  ##
  ## It is loaded **once** from the trusted state root, so it is a record this
  ## deployment established and not a side effect of which process happened to
  ## run a witness. A process that cannot load its record has an empty
  ## authority and says why; it never degrades silently into "nothing
  ## qualified".

var qualificationAuthorityResolved = false
  ## Whether the authority was resolved for this process.

var qualificationAuthorityRefusal = ""
  ## Why the authority could not be established, when it could not.

proc productionStateRoot(): string =
  ## The trusted state root of this deployment.
  ##
  ## The same environment variable the admission reservation uses, because it
  ## is the same deployment state directory: the operator gives the programme
  ## one trusted root, and every artefact that must survive a process lives
  ## under it.
  let configured = getEnv(StateRootEnv)
  if configured.len > 0: configured else: DefaultStateRoot

proc resolveQualificationAuthority() =
  ## Load the record once per process.
  if qualificationAuthorityResolved:
    return
  qualificationAuthorityResolved = true
  let loaded = loadQualificationRecord(productionStateRoot())
  if loaded.ok:
    installedQualificationRecord = loaded.record
  else:
    qualificationAuthorityRefusal = loaded.reason
    installedQualificationRecord = emptyQualificationRecord()

proc qualificationAuthority*(): QualificationRecord =
  ## The record this process consults.
  resolveQualificationAuthority()
  installedQualificationRecord

proc qualificationAuthorityReason*(): string =
  ## Why the authority could not be established, or the empty string when it
  ## was. An unreadable record is reported here rather than silently treated as
  ## "nothing qualified".
  resolveQualificationAuthority()
  qualificationAuthorityRefusal

proc installQualificationRecord(record: QualificationRecord) =
  ## Install a record as this process's authority.
  ##
  ## This is **not** part of the public interface any more, and that is the
  ## correction: while it was exported, an ordinary caller could compose a record
  ## in memory - a struct it built, or a document it parsed - and make it the
  ## authority the probe consults, promoting a detector with a digest that was
  ## never derived from an observation. The authority now changes in exactly two
  ## places, both of which own their evidence:
  ##
  ##   * `resolveQualificationAuthority`, reading the deployment's record from
  ##     its **trusted state root** - loading a previously established record;
  ##   * `recordNativeDetectorWitness`, immediately after it persisted an entry
  ##     derived from an observation the native acquisition path produced.
  ##
  ## The structural admission rule is still applied, because the record being
  ## installed may have come from a file.
  let refusal = qualificationrecord.admissionRefusal(record)
  if refusal.len > 0:
    installedQualificationRecord = emptyQualificationRecord()
    qualificationAuthorityResolved = true
    qualificationAuthorityRefusal = refusal
    return
  installedQualificationRecord = record
  qualificationAuthorityResolved = true
  qualificationAuthorityRefusal = ""

when defined(ironkeeperTestSeams):
  proc resetQualificationAuthorityForTest*() =
    ## Forget the installed authority, so a witness can exercise a **fresh
    ## process**. Compiled only under the test seams: a production build has no
    ## way to forget the record it loaded.
    installedQualificationRecord = emptyQualificationRecord()
    qualificationAuthorityResolved = false
    qualificationAuthorityRefusal = ""

proc qualifiedByNativeWitness*(detector: string,
                               configuration: blkid.BlkidConfiguration): bool =
  ## Whether this deployment's record qualifies this detector for **this**
  ## runtime configuration.
  ##
  ## This is deliberately **not** the library's opinion of itself. The library
  ## reporting that it has a `zfs_member` detector says the code exists; it
  ## does not say that the detector recognises a real ZFS label. Until a medium
  ## produced by a real ZFS producer has been recognised **and recorded with
  ## its evidence**, the ZFS residual-label obligation stays open.
  ##
  ## The record binds the detector to the library version, its date and the
  ## effective probing configuration. A detector qualified against another
  ## configuration is not qualified for this one: qualification is never
  ## inherited.
  if detector.len == 0:
    return false
  qualificationFor(qualificationAuthority(), detector,
                   configuration.libraryVersion, configuration.libraryDate,
                   configuration.superblockFlags, configuration.partitionFlags)

proc detectorRecognisedAs*(detector: string, recognised: openArray[string]): bool =
  ## Whether the detector a qualification names is the format the library
  ## **actually** recognised, or an alias the **library** publishes for one.
  ##
  ## A qualification says *this detector recognises what it is supposed to
  ## recognise*. An observation in which the library recognised `ext4` while the
  ## operator's expectation - and the recorded detector - was `zfs_member` is
  ## therefore not a witness for `zfs_member`: the recorded identity would not
  ## correspond to the format that was recognised, and the record would claim a
  ## ZFS qualification established on an ext4 medium.
  ##
  ## The alias list is a **property of the library** (`blkid.detectorAliases`),
  ## never a list written down here: the LVM physical-volume format is published
  ## by some versions as `LVM2_member` and as `LVM1`, and a hard-coded list would
  ## answer about the detector names of one library version. A detector that the
  ## library neither publishes for a recognised format nor carries as a
  ## recognised format itself is not an alias of anything.
  if detector.len == 0:
    return false
  for format in recognised:
    if format == detector:
      return true
  for format in recognised:
    if detector in blkid.detectorAliases(format):
      return true
  for alias in blkid.detectorAliases(detector):
    for format in recognised:
      if format == alias:
        return true
  false

proc recordNativeDetectorWitness*(evidence: ProducerWitnessEvidence,
                                  stateRoot: string):
                                    tuple[ok: bool, reason: string] =
  ## Record that a producer-created witness for this detector succeeded, and
  ## persist the new record.
  ##
  ## Called only by a native qualification that produced the medium with a real
  ## producer of the format and observed the library recognise it. It is never
  ## called from the probe path: a successful probe is evidence about a medium,
  ## not a qualification of the detector.
  ##
  ## The caller supplies the **observation**, not a digest: the digest a record
  ## stores is derived from the evidence by `withQualification`, so this
  ## interface cannot be used to promote a detector with a string a caller
  ## composed. An observation that names no recognised format, that did not
  ## recognise the expected format, or that names no library configuration is
  ## refused by the admission rule.
  ##
  ## The **detector identity** is checked here as well, because it is the one
  ## rule that needs the library's own vocabulary: the detector the entry would
  ## be recorded against must be the format the library recognised, or an alias
  ## the library publishes for it. Applying the rule at the writer means a
  ## record can never carry a qualification whose detector was not what the
  ## observation saw.
  ##
  ## The record is loaded from the trusted state root first, so a qualification
  ## is added to the deployment's existing record and not to whatever this
  ## process happened to install.
  if not detectorRecognisedAs(producerwitness.detector(evidence),
                              producerwitness.recognised(evidence)):
    return (ok: false, reason: "the library recognised " &
      producerwitness.recognised(evidence).join(", ") &
      " on the medium and not the detector " &
      producerwitness.detector(evidence) & " (nor an alias the library " &
      "publishes for it), so the medium is not a witness for that detector")
  let loaded = loadQualificationRecord(stateRoot)
  if not loaded.ok:
    return (ok: false, reason: loaded.reason)
  let added = withQualification(loaded.record, evidence)
  if not added.ok:
    return (ok: false, reason: added.reason)
  let saved = saveQualificationRecord(stateRoot, added.record)
  if not saved.ok:
    return (ok: false, reason: saved.reason)
  installQualificationRecord(added.record)
  (ok: true, reason: "")

proc addResidualObligations(contribution: var ProbeContribution,
                             probe: blkid.BlkidProbeOutcome,
                             configuration: blkid.BlkidConfiguration) =
  ## Answer the three residual-ownership obligations from **this** acquisition.
  ##
  ## The medium was scanned once. The candidates the library recognised are
  ## routed to the obligations they satisfy, so one acquisition can answer
  ## several obligations without a second read of the same bytes and without
  ## a second opinion that could disagree with the first.
  ##
  ## Each obligation is answered in the vocabulary the ACT requires, and the
  ## answers are kept apart:
  ##
  ##   * **positive** - the qualified detector set recognised the exact
  ##     format of this obligation. The obligation is complete, and the
  ##     finding is a **blocker**: it survives a later failure of another
  ##     chain or another provider.
  ##   * **qualified negative** - the acquisition completed and recognised
  ##     no format of this obligation, *and* the detector that would have
  ##     recognised it is part of the qualified detector set of the linked
  ##     library version. The obligation is complete, because the library had
  ##     the means to answer.
  ##   * **ambivalent or conflicting** - the library recognised more than
  ##     one candidate and declared that automatic use is unsafe. The
  ##     obligation is complete as an *answer*, but the answer is that the
  ##     medium carries a conflict, and the conflict is a blocker. It is
  ##     never a negative.
  ##   * **incomplete** - the acquisition was cut short, failed or is
  ##     unresolved. The obligation is partial: nothing is concluded, and a
  ##     positive finding that was already recognised is still a blocker.
  ##   * **unavailable library** - the backend is not linked into this
  ##     build. The obligation is unavailable, never negative.
  ##   * **unsupported or unqualified detector** - the qualified detector
  ##     set of the linked library version contains no detector for this
  ##     obligation. The library never had the means to answer, so the
  ##     obligation is **unsupported** and stays open. This is the explicit
  ##     unresolved obligation of the ZFS residual label: the detector set
  ##     this project has qualified has no ZFS residual-label detector, so
  ##     the absence of a `zfs_member` candidate is not a negative answer
  ##     about a ZFS label.
  ##   * **not requested** - the operator did not ask for the probe at all.
  ##     The obligation is not reported, and the manifest's placeholder
  ##     states that nobody looked.
  ##
  ## A residual provider never claims that a subsystem is **active** because
  ## a signature was found: an on-disk label records what the medium
  ## carries, not what the kernel is using. The active membership of the
  ## imported ZFS pools and the active LVM and MD relationships are separate
  ## obligations with their own providers.
  let version = configuration.libraryVersion
  let conflicting = probe.outcome == bkAmbiguous
  for obligation in residualObligations():
    var recognised = false
    for record in probe.records:
      let candidate = classifyCandidate(record)
      if candidate.category == obligation.category:
        recognised = true
        break
    # Three different questions are answered here, and the predecessor
    # conflated two of them:
    #
    #   1. **runtime detector availability** - does the linked library carry a
    #      detector for this format at all? Answered by the library's own
    #      public enumeration (`detectorSupported`), never by a list written
    #      by hand.
    #   2. **effective probing configuration** - was the qualified probing
    #      configuration actually accepted for this acquisition? A detector
    #      that exists in a probe whose configuration was refused was never
    #      applied to the medium, so its absence proves nothing.
    #   3. **Ironkeeper's native qualification** - has this project
    #      established, with a witness produced by a real producer of the
    #      format, that the detector recognises what it is supposed to
    #      recognise? A detector's existence is not a qualification.
    #
    # A **qualified negative** needs all three plus a completed negative
    # probe. Anything less leaves the obligation open, and an obligation
    # nobody could answer is never reported as an absence of ownership.
    # The **detector availability** is answered through the library's own
    # public enumeration, and the answer is kept **together with** the fact
    # that the backend is linked at all. The two are different facts about
    # different objects:
    #
    #   * a build that **links** the backend and whose library enumerates no
    #     detector for the format has established that the **library** has no
    #     means to answer - the obligation is `unsupported` and stays open;
    #   * a build that does **not** link the backend has established nothing
    #     about the host's library. It never looked. The obligation is
    #     `unavailable`, and the format is **not** named as unsupported -
    #     the runtime library may well carry the detector.
    #
    # Reporting the second case as the first is what made this project
    # declare `zfs_member`, `btrfs` and `f2fs` unsupported on a host whose
    # runtime libblkid demonstrably enumerates all three: the answer was
    # about the **build**, and it was published as a statement about the
    # **library**.
    let availability = blkid.detectorAvailability(obligation.detector)
    # The **alias** of a detector is answered by the **library**, never by a
    # name this file wrote down. The predecessor carried the literal
    # `"LVM2_member"` and asked about `"LVM1"`, which is a statement about
    # the detector names of one library version: a library that published the
    # alias under another name, or that dropped it, was answered wrongly.
    #
    # So the alias list is a **property of the library**, read back through
    # the library's own public enumeration, and an alias the library does
    # not publish is simply not an alias of anything. The obligation's own
    # detector name is what the library is asked about first; the aliases
    # are what the library itself publishes for it.
    let aliases = blkid.detectorAliases(obligation.detector)
    var available = availability.supported
    for alias in aliases:
      if blkid.detectorSupported(alias):
        available = true
        break
    let configured = probe.configured
    let nativelyQualified = qualifiedByNativeWitness(obligation.detector,
                                                     configuration)
    let qualified = available and configured and nativelyQualified
    var outcome: ProviderOutcome
    var reason: string
    if recognised:
      # A positive finding. The obligation is answered, and the blocker was
      # already published by the evidence loop above.
      outcome = poComplete
      reason = "libblkid " & (if version.len > 0: version else: "an unversioned library") &
        " recognised " & obligation.detector & " on the probed object"
    elif probe.outcome == bkAmbiguous:
      # The library refused to choose. The medium carries a conflict, and
      # that is never a negative for this obligation.
      outcome = poComplete
      reason = "libblkid recognised more than one signature and declared that " &
        "automatic use of this device is unsafe, so the residual " &
        obligation.detector & " metadata of this medium is not established"
    elif probe.outcome == bkNegative:
      if qualified:
        outcome = poComplete
        reason = "libblkid " & (if version.len > 0: version else: "an unversioned library") &
          " recognised no " & obligation.detector & " on the probed object; this is " &
          "an absence inside the qualified detector set of that library version " &
          "and establishes no absence of residual ownership outside it"
      elif not availability.linked:
        # This build never asked the library. The absence that was observed
        # is an absence **inside an acquisition this build did not perform**,
        # so it says nothing about the medium at all.
        #
        # The obligation is **unsupported** rather than unavailable, and the
        # reason says why: an unsupported obligation is one that no build of
        # this project could have answered, and an unavailable one is one
        # that could not be read **now**. What the build could not do is
        # answer the question at all, so the obligation is unsupported.
        #
        # What the reason must **not** say is that the host's library lacks
        # the detector: the host's runtime library may well carry it, and
        # this build simply never asked. The reason therefore names the
        # backend, and not the library.
        outcome = poUnsupported
        reason = "the residual-signature backend is not linked into this " &
          "build, so the residual " & obligation.detector &
          " metadata of this medium was not examined; this build cannot " &
          "establish that obligation, and it is not a statement that the " &
          "host's libblkid lacks a detector for " & obligation.detector &
          "; the obligation stays open"
      elif obligation.detector in UnqualifiedUntilNativeEvidence and
           not qualificationrecord.producerEvidenceExists(
             qualificationAuthority(), obligation.detector):
        # This detector is **deliberately** unqualified: the absence of a
        # candidate of this format is not evidence about the medium, because
        # no producer-created witness of the format exists yet. That is a
        # fact about the **detector**, not about the backend, and it holds
        # whether or not the backend is linked. The obligation is therefore
        # unsupported and stays open.
        #
        # The restriction is **conditional**, and the condition is the
        # producer-created evidence itself: when the record carries a witness
        # for this format, the detector is qualified by that witness and the
        # obligation is answered by the acquisition like any other. The
        # restriction is lifted by the evidence and never by removing the
        # name from the list.
        outcome = poUnsupported
        reason = "the detector " & obligation.detector &
          " stays unqualified until producer-created native evidence for " &
          "its format exists, so this build cannot establish the residual " &
          obligation.detector & " metadata of this medium; the obligation " &
          "stays open"
      elif not available:
        # The **linked library** enumerates no detector for this format. That
        # is a capability fact about the library, and it is the only case in
        # which this build may say that the detector does not exist.
        outcome = poUnsupported
        reason = "the linked library libblkid " &
          (if version.len > 0: version else: "an unversioned library") &
          " enumerates no detector for " & obligation.detector & ", so this " &
          "build cannot establish the residual " & obligation.detector &
          " metadata of this medium; the obligation stays open"
      elif not configured:
        # The detector exists, but the qualified probing configuration was not
        # accepted for this acquisition: the detector was never applied to the
        # medium, so its absence answers nothing.
        outcome = poUnsupported
        reason = "the detector " & obligation.detector & " is enumerated by " &
          "the linked library libblkid " &
          (if version.len > 0: version else: "an unversioned library") &
          ", but the qualified probing configuration was not accepted for this " &
          "acquisition, so the detector was never applied to this medium and its " &
          "absence is not an answer about it; the obligation stays open"
      else:
        # The detector is present **and** the probing configuration was
        # accepted, so the library had both the means and the configuration to
        # answer. What is missing is Ironkeeper's own qualification of that
        # detector for **this** library configuration: no producer-created
        # witness is bound to it in the deployment's record. That is a
        # qualification fact, not a capability fact, and conflating the two -
        # claiming the library has no detector when it demonstrably does - was
        # the defect this branch corrects. The obligation still stays open,
        # because an unqualified detector's silence is not an absence.
        outcome = poUnsupported
        reason = "the detector " & obligation.detector & " is enumerated by the " &
          "linked library libblkid " &
          (if version.len > 0: version else: "an unversioned library") &
          " and the qualified probing configuration was accepted, but this " &
          "deployment's qualification record does not qualify it for that " &
          "library configuration, so its silence on this medium is not an " &
          "absence of residual " & obligation.detector &
          " metadata; the obligation stays open"
    elif probe.outcome == bkUnavailable:
      outcome = poUnavailable
      reason = configuration.reason
    elif probe.outcome == bkBoundaryError:
      outcome = poUnavailable
      reason = probe.reason
    elif probe.outcome == bkUnresolved:
      outcome = poPartial
      reason = "the metadata probe did not finish within its execution bound; " &
        "its descriptor is in process custody, so no residual " &
        obligation.detector & " conclusion may be drawn for this device"
    else:
      # bkCompleted, bkLibraryError, bkIncomplete: the acquisition did not
      # establish an answer for this obligation.
      outcome = poPartial
      reason = "the metadata probe did not establish the residual " &
        obligation.detector & " metadata of this medium: " & probe.reason
    contribution.providers.add ProviderResult(provider: obligation.provider,
      outcome: outcome, reason: reason, source: "metadata_probe",
      sourceVersion: version)
    if outcome == poUnsupported:
      contribution.findings.add "the residual obligation " &
        providerName(obligation.provider) & " is unresolved: " & reason
    elif recognised and conflicting:
      contribution.findings.add "the residual " & obligation.detector &
        " metadata of this medium is in conflict"

proc addProbeEvidence*(contribution: var ProbeContribution,
                       subjectKey: string, probe: blkid.BlkidProbeOutcome,
                       configuration: blkid.BlkidConfiguration,
                       collectedAt: string, registration: string) =
  ## Add what one libblkid probe observed to the contribution of the pass.
  ##
  ## Every recognised candidate is evidence, and a recognised candidate is a
  ## **blocker**: it is published whatever else went wrong afterwards, so a
  ## positive finding survives a later failure of the probing chain and an
  ## unresolved execution boundary. A completed negative probe is complete
  ## coverage **of the qualified detector set of that library version**, and
  ## the version is published with the result so that the claim cannot
  ## outlive the detector set it was made against.
  let version = configuration.libraryVersion
  let conflicting = probe.outcome == bkAmbiguous
  for index, record in probe.records:
    let candidate = classifyCandidate(record)
    var status = esPresent
    var reason = ""
    if conflicting:
      status = esConflicting
      reason = "libblkid recognised more than one signature and declared that " &
               "automatic use of this device is unsafe"
    let claim = "libblkid " & (if version.len > 0: version else: "unversioned") &
      " recognised " & candidate.name & " on the probed object"
    contribution.evidence.add OwnershipEvidence(
      evidenceId: "signature:" & candidate.name & ":" & $index,
      subject: subjectKey, registration: registration,
      source: "metadata_probe", sourceVersion: version, scope: "signatures",
      collectedAt: collectedAt, category: candidate.category, status: status,
      claim: claim, relationships: @[], reason: reason)
    contribution.blockers.add claim
  if probe.records.len == 0 and conflicting:
    # The library refused to choose and handed over no attributable candidate.
    # That is a blocker, never an absence.
    contribution.blockers.add "libblkid reported an ambivalent result on the " &
      "probed object without attributing a single recognised signature"
  if probe.outcome == bkUnresolved:
    contribution.blockers.add "the metadata probe did not finish within its " &
      "execution bound and its descriptor is in process custody, so no " &
      "residual-signature conclusion may be drawn for this device"
  contribution.coverage.add SourceCoverage(name: "signatures",
    status: coverageStatusOf(probe.outcome), reason: probe.reason)
  contribution.providers.add ProviderResult(provider: pvResidualSignature,
    outcome: providerOutcomeOf(probe.outcome), reason: probe.reason,
    source: "metadata_probe", sourceVersion: version)
  addResidualObligations(contribution, probe, configuration)
  if probe.outcome == bkNegative:
    contribution.findings.add "the qualified detector set of libblkid " &
      (if version.len > 0: version else: "an unversioned library") &
      " recognised no signature; this establishes no absence of data, of " &
      "proprietary metadata or of residual ownership outside that set"
  elif probe.outcome == bkUnresolved:
    contribution.findings.add "the metadata probe is unresolved: " &
      $blkid.unresolvedProbeCount() & " probe(s) of this process are still " &
      "inside the library and keep the descriptor they read open"
  elif probe.reason.len > 0:
    contribution.findings.add "the metadata probe: " & probe.reason


when defined(ironkeeperTestSeams):
  var probeInvocations = 0
    ## How many times the **active** metadata backend was entered since the
    ## last reset.
    ##
    ## This counter is a witness instrument and nothing else. It carries no
    ## authority, it is never published with the evidence of a pass, and it
    ## does not exist in a production build at all. It exists because a
    ## refusal that happened **before** the collector read the medium is a
    ## different safety claim from a refusal that happened after, and the only
    ## honest way to tell them apart is to count the entries into the backend
    ## that reads.

  proc probeInvocationCount*(): int =
    ## How many probe entries the passes since the last reset performed.
    probeInvocations

  proc clearProbeInvocationCount*() =
    ## Reset the witness counter so that one witness observes only the passes
    ## it ran itself.
    probeInvocations = 0

proc runMetadataProbeOver*(device: DeviceRecord, request: ProbeRequest,
                           subjectKey: string, registration: string,
                           collectedAt: string,
                           held: DeviceHandle): ProbeContribution

proc runMetadataProbe*(device: DeviceRecord, request: ProbeRequest,
                       subjectKey: string, registration: string,
                       collectedAt: string): ProbeContribution =
  ## Perform the bounded metadata probe of `device`, when the operator
  ## authorised it, and report what the probe observed.
  ##
  ## `device` is the device the **pass** resolved and `registration` the
  ## registration the pass observed for it: the probe never runs over a device
  ## its caller chose to name, and it never runs without both authorisations.
  runMetadataProbeOver(device, request, subjectKey, registration, collectedAt,
                       nil)

proc runMetadataProbeOver*(device: DeviceRecord, request: ProbeRequest,
                           subjectKey: string, registration: string,
                           collectedAt: string,
                           held: DeviceHandle): ProbeContribution =
  ## Perform the bounded metadata probe **through an already held descriptor**.
  ##
  ## ## Why the held descriptor exists
  ##
  ## The **staged** admission path acquires the verified descriptor in stage B
  ## and keeps it for every later stage. The residual metadata probe of stage C
  ## therefore runs through **that** descriptor and not through a descriptor
  ## opened from a pathname again.
  ##
  ## A pathname reopen between the stages is a **substitution hazard**: the
  ## pathname may name a different object by the time it is opened, and the
  ## authority the guard established was established over the descriptor it
  ## holds. A probe that reopened the pathname would read an object the guard
  ## never verified, and the evidence it produced would be bound to a
  ## descriptor that is not the one the reservation covers.
  ##
  ## When `held` is a descriptor with a valid file number, the probe runs
  ## through it and the descriptor is **not** closed by the probe: the caller
  ## that holds it remains its owner, and the guard's custody and the
  ## admission reservation stay with it. When no descriptor is held, the probe
  ## opens one itself, exactly as the single-stage path always did.
  if not request.requested:
    return
  if not request.wakeAuthorized:
    result.coverage.add SourceCoverage(name: "signatures", status: covPartial,
      reason: "the metadata probe was requested without the explicit wake " &
              "authorisation")
    result.providers.add ProviderResult(provider: pvResidualSignature,
      outcome: poUnavailable,
      reason: "the metadata probe was not authorised by the operator",
      source: "metadata_probe")
    result.findings.add "the metadata probe was not authorised"
    return
  when defined(ironkeeperTestSeams):
    # The witness counter counts an authorised entry into the backend that
    # reads the medium: a probe that was not requested or not woken never
    # reaches this point, and neither does a pass that refused its subject
    # before the observation began. A refusal in front of the reader and a
    # refusal behind it are not the same safety outcome, and this is the
    # instrument that tells them apart.
    probeInvocations += 1
  # ---- the descriptor the probe runs through ----------------------------------
  #
  # The **held** descriptor is used when the caller has one. The staged
  # admission path acquires the descriptor in stage B and keeps it, so the
  # probe of stage C reads through exactly that descriptor: no descriptor is
  # released and no pathname is reopened between the stages.
  #
  # Without a held descriptor the probe opens one itself, which is the
  # single-stage path: the probe is then the only reader of the medium and it
  # owns the descriptor it opened.
  var ownsHandle = false
  var handle: DeviceHandle
  if held != nil and held.fd >= 0:
    handle = held
  else:
    let path = accessPathOf(device)
    if path.len == 0:
      result.coverage.add SourceCoverage(name: "signatures", status: covPartial,
        reason: "the selected device has no access path")
      result.providers.add ProviderResult(provider: pvResidualSignature,
        outcome: poUnavailable, reason: "the selected device has no access path",
        source: "metadata_probe")
      return
    let acquired = acquireReadOnly(canonicalPath(path))
    if not acquired.ok:
      result.coverage.add SourceCoverage(name: "signatures", status: covPartial,
        reason: acquired.reason)
      result.providers.add ProviderResult(provider: pvResidualSignature,
        outcome: poUnavailable, reason: acquired.reason,
        source: "metadata_probe")
      result.findings.add acquired.reason
      return
    handle = acquired.handle
    ownsHandle = true
  # The opened descriptor is verified against the device the pass resolved
  # before a single byte is read. The geometry of that device is **mandatory**:
  # a probe that does not know the capacity and the sector sizes of the device
  # it is about to read cannot establish where a signature offset lives, so an
  # unobserved or contradictory geometry refuses the probe rather than letting
  # it read an unknown object.
  let expectedGeometry = GeometryExpectation(
    capacityBytes: device.capacityBytes,
    logicalSectorSizeBytes: (if device.logicalBlockSize > 0:
                              $device.logicalBlockSize else: ""),
    physicalSectorSizeBytes: (if device.physicalBlockSize > 0:
                               $device.physicalBlockSize else: ""))
  let verified = verifyHandle(handle, device.major, device.minor, registration,
                              expectedGeometry)
  if not verified.ok:
    if ownsHandle:
      close(handle)
    result.coverage.add SourceCoverage(name: "signatures", status: covPartial,
      reason: "the opened descriptor does not name the device the pass " &
              "resolved: " & verified.reason)
    result.providers.add ProviderResult(provider: pvResidualSignature,
      outcome: poUnavailable,
      reason: "the opened descriptor does not name the device the pass " &
              "resolved: " & verified.reason, source: "metadata_probe")
    result.findings.add "the metadata probe refused the opened descriptor: " &
      verified.reason
    return
  # The residual-signature backend is the qualified libblkid low-level probe,
  # run over the descriptor that was just verified. It is bound to that
  # descriptor: it never resolves a pathname, never reopens the device through
  # an alias and never invokes a metadata-writing interface. The execution
  # boundary that owns the probe's lifetime is the boundary's own (W3D).
  var configuration = blkid.BlkidConfiguration()
  blkid.qualifiedConfiguration(configuration)
  let probe = blkid.probeDescriptor(handle.fd)
  if probe.outcome == bkUnresolved:
    # The libblkid worker is still reading this descriptor. The handle is not
    # closed underneath it: custody of the descriptor passes to the unresolved
    # probe, which this process owns and can neither cancel nor join. The
    # obligation is reported incomplete, and no intrusive authority follows
    # from a probe that never answered.
    #
    # The worker is **performing I/O on the medium**. It is therefore never
    # reported as cancelled, and the admission reservation of the subject is
    # kept while it runs: the medium is still being read, so a conflicting
    # operation must be refused rather than run against a live reader.
    result.findings.add "the metadata probe kept its descriptor open: " &
      $blkid.unresolvedProbeCount() & " unresolved probe(s) held by this process"
    result.findings.add "the worker is still reading the medium, so the " &
      "admission reservation of the subject is kept and a conflicting " &
      "operation on it is refused until the worker finishes"
  elif ownsHandle:
    # Only a descriptor the probe opened itself is closed by the probe. A
    # **held** descriptor belongs to the caller that holds it: the guard keeps
    # it, and the guard's custody of it and of the admission reservation are
    # unaffected by the probe.
    close(handle)
  result.performed = probe.performed
  result.ok = probe.outcome == bkCompleted or probe.outcome == bkNegative or
    probe.outcome == bkAmbiguous
  addProbeEvidence(result, subjectKey, probe, configuration, collectedAt,
    registration)

