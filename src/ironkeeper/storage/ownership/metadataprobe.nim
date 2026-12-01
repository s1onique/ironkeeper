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
## A recognised signature is a **blocker**. A probe that failed is incomplete
## coverage, never an absence. A probe that completed is not an absence either:
## the recogniser of this build is not a qualified residual-signature provider,
## so the obligation stays **unsupported** until one replaces it.

import std/[posix, strutils]

from ironkeeper/storage/types import DeviceRecord
from ironkeeper/storage/ownership.types import OwnershipEvidence,
  ecFilesystemSignature, ecPartitionTable, ecLvmPv, ecMdMember, ecZfsLabel,
  ecSwap, esPresent, esConflicting
from ironkeeper/storage/ownership.providers import ProviderResult,
  pvResidualSignature, poPartial, poUnavailable, poUnsupported
from ironkeeper/storage/ownership.reconcile import SourceCoverage, covPartial
from ironkeeper/storage/ownership/signatures import SignatureProbe, SignatureKind,
  skPartitionTable, skLvmPhysicalVolume, skMdMember, skZfsMember, skSwap
import ironkeeper/storage/ownership/signatures as signatures
from ironkeeper/storage/safety/devicehandle import acquireReadOnly, close,
  verifyHandle, GeometryExpectation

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

proc addSignatureEvidence*(contribution: var ProbeContribution,
                           subjectKey: string, probe: SignatureProbe,
                           collectedAt: string, registration: string) =
  ## Add the residual-metadata evidence of one probe to the contribution.
  ##
  ## A recognised signature is a **blocker**: under the initial conservative
  ## policy, residual ownership metadata prevents a future qualification. A
  ## probe that failed is an incomplete coverage, never an absence.
  if not probe.performed:
    return
  if not probe.ok:
    contribution.coverage.add SourceCoverage(name: "signatures", status: covPartial,
      reason: probe.reason)
    contribution.providers.add ProviderResult(provider: pvResidualSignature,
      outcome: poPartial, reason: probe.reason, source: "metadata_probe")
    contribution.findings.add "the metadata probe did not complete: " & probe.reason
    return
  contribution.coverage.add SourceCoverage(name: "signatures", status: covPartial,
    reason: "the residual signature provider of this build is not qualified")
  # The **positive** findings are evidence: a recognised signature is a
  # blocker, and a blocker survives every other failure.
  for f in probe.findings:
    var category = ecFilesystemSignature
    if f.kind == skPartitionTable:
      category = ecPartitionTable
    elif f.kind == skLvmPhysicalVolume:
      category = ecLvmPv
    elif f.kind == skMdMember:
      category = ecMdMember
    elif f.kind == skZfsMember:
      category = ecZfsLabel
    elif f.kind == skSwap:
      category = ecSwap
    var status = esPresent
    var reason = ""
    if f.ambiguous:
      status = esConflicting
      reason = "the probed region carries more than one recognised signature"
    let claim = "the metadata probe found the signature " & f.name &
      " at offset " & f.offset
    contribution.evidence.add OwnershipEvidence(
      evidenceId: "signature:" & f.name & ":" & f.offset,
      subject: subjectKey, registration: registration,
      source: "metadata_probe", sourceVersion: "", scope: "signatures",
      collectedAt: collectedAt, category: category, status: status,
      claim: claim, relationships: @[], reason: reason)
    contribution.blockers.add claim
  # The **negative** observation is not an absence of residual ownership
  # metadata: the recogniser of this build is not a qualified residual
  # signature provider, so a completed probe leaves the obligation
  # **unsupported** rather than complete. An intrusive operation therefore
  # stays unavailable until a qualified provider (a narrow libblkid
  # low-level probe) replaces it.
  contribution.providers.add ProviderResult(provider: pvResidualSignature,
    outcome: poUnsupported,
    reason: "the residual signature provider of this build is not qualified; " &
            "a completed probe establishes no absence of residual ownership " &
            "metadata",
    source: "metadata_probe")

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

proc runMetadataProbe*(device: DeviceRecord, request: ProbeRequest,
                       subjectKey: string, registration: string,
                       collectedAt: string): ProbeContribution =
  ## Perform the bounded metadata probe of `device`, when the operator
  ## authorised it, and report what the probe observed.
  ##
  ## `device` is the device the **pass** resolved and `registration` the
  ## registration the pass observed for it: the probe never runs over a device
  ## its caller chose to name, and it never runs without both authorisations.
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
  var handle = acquired.handle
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
  let probe = signatures.probe(handle.fd)
  close(handle)
  result.performed = probe.performed
  result.ok = probe.ok
  addSignatureEvidence(result, subjectKey, probe, collectedAt, registration)
