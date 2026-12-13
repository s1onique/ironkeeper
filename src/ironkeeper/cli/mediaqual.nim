## The media qualification command of the Ironkeeper command line application.
##
## ```text
## ironkeeper device media qualify (--wwn <wwn> | --serial <serial> | --path <path>)
##                              [--allow-wake] [--json]
## ```
##
## ## What this command is
##
## A **media qualification** is a non-destructive, read-only observation of
## one medium. It answers a different question from the storage-operation
## policy: not *may this operation run on this device*, but *may this
## non-destructive observation of this medium be performed, and what does the
## medium carry*.
##
## The two questions are answered by two **separately versioned** policies
## (ADR-0018). The media qualification is governed by
## `irk-media-qualification-policy-1`; every other intent keeps
## `irk-ownership-policy-1`. The selection is the **operation**: there is no
## generic force flag, and no flag can name one policy while being judged
## against the other.
##
## ## What this command produces
##
## **Media evidence only.** The command publishes what the medium carries:
## the residual metadata the bounded probe of stage C recognised, the
## residual labels, the coverage of every obligation, and the uncertainties
## that remain.
##
## It does **not**:
##
##   * authorise any write, discard, format, firmware update or pool
##     operation of any kind;
##   * claim that the device is unowned;
##   * approve the device for pool creation or bring it into service.
##
## The published document says so explicitly, in its `authority_note` field,
## so that a reader of the evidence cannot mistake a media qualification for
## a storage admission.
##
## ## The staged admission path
##
## The command enters the **same** guard, at the **same** stages, through the
## **same** held descriptor:
##
##   * stage A - the identity, the deployment, the operator authority and the
##     passive conflict assessment. This stage does **not** require the
##     residual-metadata evidence, because that evidence can only be obtained
##     in stage C;
##   * stage B - the whole-device reservation and the verified read-only
##     kernel claim;
##   * stage C - the explicitly authorised bounded residual metadata probe,
##     through the descriptor the guard holds;
##   * stage D - the post-acquisition reconciliation;
##   * stage E - the consumer entry.
##
## No descriptor is released and no pathname is reopened between the stages.
##
## ## The isolation requirement
##
## The kernel's exclusive claim excludes the device's other users **while
## the descriptor is held**; the admission reservation coordinates **this
## programme's own invocations** and nothing else. Neither of them excludes a
## consumer that never opens the device.
##
## So where the exclusion could not be established, the command returns the
## **precise isolated-laboratory requirement** instead of proceeding. That
## requirement is stated, not assumed, and it is part of the published
## document.
##
## ## The bounded probe
##
## The probe needs the operator's **explicit wake authorisation**
## (`--allow-wake`): it may bring a sleeping medium out of its low-power
## state, and that is not implied by the qualification intent. The
## authorisation is a separate operator decision, and the probe is refused
## without it.

import std/[json, os, strutils, posix]

from ironkeeper/storage/types import DeviceRecord, confidenceName,
  identifierKindName, inLogicalUnit, icAuthoritative, icAmbiguous, icUnresolved
from ironkeeper/storage/sysfs import discover, DiscoveryRoots
from ironkeeper/storage/identity import reconcile, selectDevice, Selector
import ironkeeper/storage/identity as identitymod
from ironkeeper/storage/ownership.types import Decision, decisionName
from ironkeeper/storage/ownership.reconcile import OwnershipReport, coverageName
from ironkeeper/storage/ownership.collect import CollectionRequest,
  collectSubjectOwnership, reportOf
from ironkeeper/storage/ownership.providers import passiveUndertaking,
  pvResidualSignature, ProviderResult, providerName, outcomeName
from ironkeeper/storage/ownership.metadataprobe import ProbeRequest
from ironkeeper/storage/safety.policy import OperationIntent, opMediaQualification,
  MediaQualificationPolicyVersion, operationName
import ironkeeper/storage/safety/mediapolicy as mediapolicy
from ironkeeper/storage/safety.guard import GuardContext, acquireGuard, runGuarded
from ironkeeper/storage/safety.scope import DeploymentSource
from ironkeeper/storage/safety.maintenance import MaintenanceSource,
  observeMaintenance
from ironkeeper/storage/safety.devicehandle import DeviceHandle, GeometryExpectation
from ironkeeper/storage.documents import nowUtc
from ironkeeper/core.errors import newIrkError, EInvalidInvocation

type
  MediaQualifyOptions* = object
    ## The options of the media qualification command.
    selector*: Selector
      ## The explicitly selected target.
    allowWake*: bool
      ## True when the operator explicitly authorised the bounded residual
      ## probe to **wake** the medium.
    roots*: DiscoveryRoots
      ## The discovery roots of this invocation.
    fixtureAuthority*: string
      ## The kernel name of the **invocation-owned fixture** this invocation
      ## may qualify.
      ##
      ## This field exists only in a build compiled with the isolated test
      ## seam of ADR-0011, and only such a build reads it. A production build
      ## has no such authority at all: the branch that consults it is
      ## compiled out, so the shipped artefact refuses a loop device, a RAM
      ## disk and every other non-physical device class exactly as it always
      ## did.
      ##
      ## The authority names a **device**, never a class of devices, and it
      ## does not assert that the device is a physical disk. The identity,
      ## the registration and the geometry of the subject are still
      ## established by the production discovery and the production guard.

  MediaQualifyResult* = object
    ## The result of a media qualification.
    document*: JsonNode
      ## The machine-readable media evidence document.
    humanLines*: seq[string]
      ## The human-readable rendering.
    exitCode*: int
      ## The exit status of the command.
    admitted*: bool
      ## True when the qualification entered the consumer and completed its
      ## read.
    isolationRequirement*: string
      ## The precise isolated-laboratory requirement, when the exclusion
      ## could not be established on this host. Empty when it was established
      ## or when it was not needed.

proc geometryOf(device: DeviceRecord): GeometryExpectation =
  ## The geometry the qualification requires of the subject.
  ##
  ## The geometry is stated from the **observed** record, never from a
  ## default. A record that does not state its sector sizes cannot carry an
  ## operation that has to verify them against the descriptor.
  result.capacityBytes = device.capacityBytes
  result.logicalSectorSizeBytes =
    (if device.logicalBlockSize > 0: $device.logicalBlockSize else: "")
  result.physicalSectorSizeBytes =
    (if device.physicalBlockSize > 0: $device.physicalBlockSize else: "")

proc mediaDocument*(subject: string, kernelName: string, registration: string,
                    identityConfidence: string, decision: Decision,
                    reasons: seq[string], blockers: seq[string],
                    ownership: OwnershipReport, admitted: bool,
                    bytesRead: uint64, isolationRequirement: string,
                    collectedAt: string,
                    providers: seq[ProviderResult] = @[]): JsonNode =
  ## Render the media evidence document.
  ##
  ## The document is **media evidence**: what the medium carries and how
  ## completely that was established. It is not an admission verdict, and it
  ## says so in its own `authority_note` field.
  result = newJObject()
  result["schema_version"] = newJInt(1)
  result["generated_at"] = newJString(collectedAt)
  result["kind"] = newJString("media_qualification")
  result["policy_version"] = newJString(MediaQualificationPolicyVersion)
  result["operation"] = newJString(operationName(opMediaQualification))
  var subjectNode = newJObject()
  subjectNode["subject"] = newJString(subject)
  subjectNode["kernel_name"] = newJString(kernelName)
  subjectNode["registration"] = newJString(registration)
  subjectNode["identity_confidence"] = newJString(identityConfidence)
  result["subject"] = subjectNode
  result["decision"] = newJString(decisionName(decision))
  var reasonArray = newJArray()
  for r in reasons:
    reasonArray.add newJString(r)
  result["reasons"] = reasonArray
  var blockerArray = newJArray()
  for b in blockers:
    blockerArray.add newJString(b)
  result["blockers"] = blockerArray
  # The **media** result: what the read established about the medium.
  var media = newJObject()
  media["admitted"] = newJBool(admitted)
  media["bytes_read"] = newJInt(int64(bytesRead))
  media["read_performed"] = newJBool(admitted)
  result["media"] = media
  # The **coverage** of every obligation, with the uncertainty preserved.
  var coverageArray = newJArray()
  for c in ownership.coverage:
    var entry = newJObject()
    entry["name"] = newJString(c.name)
    entry["status"] = newJString(coverageName(c.status))
    if c.reason.len > 0:
      entry["reason"] = newJString(c.reason)
    coverageArray.add entry
  result["coverage"] = coverageArray
  # The **per-provider** outcome table of the boundary that decided this
  # operation. The coverage above says which sources were covered; this table
  # says, provider by provider, what the required obligation observed and why
  # it did not cover it when it did not. A refusal that reported only a count
  # of unresolved providers could not be diagnosed from its own document.
  var providerArray = newJArray()
  for p in providers:
    var entry = newJObject()
    entry["provider"] = newJString(providerName(p.provider))
    entry["outcome"] = newJString(outcomeName(p.outcome))
    entry["reason"] = newJString(p.reason)
    providerArray.add entry
  result["providers"] = providerArray
  # The **residual metadata findings** are carried unchanged: every positive
  # signature, every residual label and every uncertainty that remains.
  var findingsArray = newJArray()
  for f in ownership.findings:
    findingsArray.add newJString(f)
  result["findings"] = findingsArray
  var evidenceArray = newJArray()
  for e in ownership.evidence:
    var entry = newJObject()
    entry["evidence_id"] = newJString(e.evidenceId)
    entry["subject"] = newJString(e.subject)
    entry["registration"] = newJString(e.registration)
    entry["source"] = newJString(e.source)
    entry["scope"] = newJString(e.scope)
    entry["collected_at"] = newJString(e.collectedAt)
    entry["claim"] = newJString(e.claim)
    if e.reason.len > 0:
      entry["reason"] = newJString(e.reason)
    evidenceArray.add entry
  result["evidence"] = evidenceArray
  var collection = newJObject()
  collection["issued"] = newJBool(ownership.collectionOrdinal > 0 and
                                  ownership.collectionMarker.len > 0)
  collection["ordinal"] = newJInt(int64(ownership.collectionOrdinal))
  collection["marker"] = newJString(ownership.collectionMarker)
  collection["started_at"] = newJString(ownership.collectionStartedAt)
  collection["finished_at"] = newJString(ownership.collectionFinishedAt)
  result["collection"] = collection
  if isolationRequirement.len > 0:
    result["isolation_requirement"] = newJString(isolationRequirement)
  # The explicit statement of what this document is **not**.
  result["authority_note"] = newJString(
    "this document is media evidence: it reports what the medium carries and " &
    "how completely that was established. It is not a storage admission, it " &
    "does not claim that the device is unowned, it does not approve the " &
    "device for pool creation, and it authorises no write, discard, format, " &
    "firmware update or pool operation")
  result["storage_admission"] = newJString("not_granted")
  result["pool_approval"] = newJString("not_granted")

proc isolationRequirementOf(reasons: seq[string]): string =
  ## The precise isolated-laboratory requirement, when the refusal was about
  ## the exclusion of a concurrent consumer.
  ##
  ## The requirement is **stated**, never assumed: it is returned when the
  ## exclusion mechanisms this build has could not establish that no other
  ## party can reach the medium, and the requirement names what has to be
  ## true for the qualification to be performed.
  for reason in reasons:
    if reason.contains("consumer"):
      return "the medium must be attached to a host that is not shared with " &
        "any other workload, must not be exported over the network " &
        "(iSCSI, Fibre Channel, NFS) and must not be visible to any other " &
        "hypervisor or container runtime; no other process, service or " &
        "virtual machine on that host may hold the device, and none may " &
        "acquire it while the qualification runs"
  ""

proc mediaRequest*(device: DeviceRecord, allowWake: bool): CollectionRequest =
  ## The staged collection request of one media qualification.
  ##
  ## The passive undertaking is the assessment set - which includes the raw
  ## consumers, because that observation is passive and stage A is where the
  ## passive conflict is assessed - and the residual-signature obligation is
  ## added because the staged path performs the bounded residual probe of
  ## stage C through the descriptor the guard holds.
  var undertaken = passiveUndertaking()
  undertaken.add pvResidualSignature
  var request = CollectionRequest(subjectKey: device.major & ":" & device.minor,
    undertaken: undertaken, expectedRegistration: device.diskSequence,
    probe: ProbeRequest(requested: true, wakeAuthorized: allowWake))
  # The selection was made against the record this process resolved moments
  # ago, so the request carries what that selection **expected**: the
  # registration generation and the persistent identifier. These are
  # constraints, never assertions: the pass reconciles its own fresh
  # observation against them before any active backend runs.
  request.expectedRegistration = device.diskSequence
  for identity in device.identity.identifiers:
    if identity.value.len > 0 and identity.namespace == inLogicalUnit:
      request.expectedIdentityKind = identifierKindName(identity.kind)
      request.expectedIdentityValue = identity.value
      break
  request

proc cmdDeviceMediaQualify*(options: MediaQualifyOptions): MediaQualifyResult =
  ## `ironkeeper device media qualify`
  ##
  ## The command acquires the guard under the **media** policy and enters the
  ## consumer through it. A guard that refuses the operation never enters the
  ## consumer: no sector is read, and the document carries the refusal.
  var inventory = discover(options.roots)
  reconcile(inventory)
  # The **fixture authority** of a test build names the one invocation-owned
  # fixture this invocation may qualify. A production build has no such
  # authority at all: the branch is compiled out, so the shipped artefact
  # refuses a loop device, a RAM disk and every other non-physical class
  # exactly as it always did. The authority names a device; it does not
  # assert that the device is a physical disk, and the identity, the
  # registration and the geometry are still established by the production
  # discovery and the production guard.
  when defined(ironkeeperTestSeams):
    if options.fixtureAuthority.len > 0:
      identitymod.installFixtureAuthority(options.fixtureAuthority)
  let selection = selectDevice(inventory, options.selector)
  when defined(ironkeeperTestSeams):
    if options.fixtureAuthority.len > 0:
      identitymod.clearFixtureAuthority()
  if not selection.ok:
    raise newIrkError(EInvalidInvocation, selection.message)
  let device = selection.device
  let subject = device.major & ":" & device.minor
  let registration = device.diskSequence
  let geometry = geometryOf(device)

  # The intent names the **media** policy. The operation selects the policy,
  # so the intent cannot name another one: the guard checks the two against
  # each other at every boundary and refuses a mismatch.
  let intent = OperationIntent(operation: opMediaQualification, target: subject,
    scope: "media-qualification", policyVersion: MediaQualificationPolicyVersion,
    authorized: true, allowedSideEffects: @[])
  let request = mediaRequest(device, options.allowWake)
  # The **admission reservation** is mandatory, and it is taken in the
  # deployment's own trusted namespace - the same namespace every other
  # invocation of this programme uses.
  #
  # The context names no lock root, so the guard takes the reservation
  # through the **production** entry point of the admission lock, which
  # derives its namespace from the trusted environment and cannot be chosen
  # per call. A caller of a production build therefore has no way to place
  # its reservation in a directory it owns.
  #
  # The predecessor of this command named no root either, but the guard's
  # seam-only overload took the reservation in an EMPTY root, so the
  # reservation could not be taken at all and the qualification was refused
  # with "no whole-disk admission reservation is held for the subject" - a
  # refusal for a reason that had nothing to do with the medium. The
  # reservation is the exclusion this programme coordinates with itself, and
  # it has to be in the namespace of the deployment to do that.
  let context = GuardContext(intent: intent, major: device.major,
    minor: device.minor, registration: registration,
    path: (if device.paths.len > 0: device.paths[0] else: ""),
    subject: subject, request: request,
    deploymentSource: DeploymentSource(root: "/"),
    maintenanceSource: MaintenanceSource(root: "/"),
    geometry: geometry)
  var guard = acquireGuard(context)
  var bytesRead = 0'u64
  var entered = false
  if guard.granted:
    # The consumer reads **through the held descriptor**. It never reopens a
    # pathname, and it never reads the whole surface: this command is a
    # bounded inspection, and the bounded read below is the whole of it.
    #
    # The whole-surface attestation is a different operation with a different
    # purpose: `ironkeeper attest run --media-qualification` executes the
    # native surface reader under this same policy. A 512-byte inspection is
    # not a surface qualification and is never reported as one.
    entered = runGuarded(guard, opMediaQualification, subject,
      proc(handle: DeviceHandle): bool =
        var buffer = newSeq[char](512)
        let count = posix.read(handle.fd, addr buffer[0], 512)
        if count < 0:
          return false
        bytesRead = uint64(count)
        true)
  # ---- the media policy ------------------------------------------------------
  #
  # The policy decision is the one the **guard** made. It was evaluated while
  # the verified read-only descriptor and the whole-disk admission reservation
  # were held and **before** the consumer was entered, and it is the operation's
  # authority. This command does not evaluate the policy a second time: a
  # decision taken after the medium was read would be a comment on the
  # execution, not an authorisation of it.
  let policy = guard.mediaReport
  var isolationRequirement = policy.isolationRequirement
  # The observation the document is built from is the **sealed** observation
  # the guard published: the refreshed pass of the boundary that granted or
  # refused the capability. The command runs no probe of its own after the
  # guard is released or refused - a receipt reconstructed from a later probe
  # would describe an observation nobody authorised.
  let ownership =
    if guard.capability != nil: reportOf(guard.capability.evidence)
    else: reportOf(guard.sealedEvidence)
  # The **guard's own** refusal reasons are published alongside the policy's.
  # The policy says which of its requirements did not hold; the guard says
  # which **authority** was not established, and those are different facts.
  # A reader that saw only the policy's reasons would not know whether the
  # guard refused at the initial evaluation, at the acquisition or at the
  # consumer entry.
  var publishedReasons = policy.reasons
  for reason in guard.reasons:
    publishedReasons.add reason
  result.document = mediaDocument(subject, device.kernelName, registration,
    confidenceName(device.identity.confidence), policy.decision,
    publishedReasons, ownership.blockers, ownership, entered, bytesRead,
    isolationRequirement, nowUtc(), guard.providerRows)
  result.admitted = entered
  result.isolationRequirement = isolationRequirement
  result.humanLines = @[]
  result.humanLines.add "device: " & device.kernelName
  result.humanLines.add "subject: " & subject
  result.humanLines.add "registration: " & registration
  result.humanLines.add "policy: " & MediaQualificationPolicyVersion
  result.humanLines.add "decision: " & decisionName(policy.decision)
  for b in ownership.blockers:
    result.humanLines.add "blocker: " & b
  for r in publishedReasons:
    result.humanLines.add "reason: " & r
  for requirement in mediapolicy.mediaPolicyRequirements(policy):
    result.humanLines.add "requirement " & requirement
  for c in ownership.coverage:
    result.humanLines.add "coverage " & c.name & ": " & coverageName(c.status)
  if entered:
    result.humanLines.add "media read: " & $bytesRead & " byte(s) through the " &
      "verified read-only descriptor"
  else:
    result.humanLines.add "media read: not performed"
  result.humanLines.add "storage admission: NOT GRANTED"
  result.humanLines.add "pool approval: NOT GRANTED"
  if isolationRequirement.len > 0:
    result.humanLines.add "isolation requirement: " & isolationRequirement
  result.exitCode = 0
