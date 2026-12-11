## The invocation-scoped execution result.
##
## The guard is **Boundary B** of the safety model. It is the internal
## acquisition function that a future operation would call before it does
## anything to a device.
##
## ## The invariant
##
## > No intrusive storage operation may execute unless the selected
## > identity, the current ownership evidence, the operation-specific
## > policy and the live device handle jointly authorise that operation.
##
## The guard therefore establishes, in one scope:
##
##   1. an explicit operator intent;
##   2. a supported deployment and visibility scope;
##   3. an authoritative persistent identity;
##   4. complete mandatory ownership evidence;
##   5. no positive ownership blocker;
##   6. no relevant contradiction;
##   7. a verified opened device registration;
##   8. an applicable kernel exclusion;
##   9. a post-acquisition ownership revalidation;
##  10. no unresolved prior probe execution.
##
## ## The handle
##
## A successful guard owns the verified descriptor and the
## operation-specific authority. The future operation must use **that**
## descriptor: it must not release the handle and reopen `/dev/sdX`, and it
## must not authorise an external command merely because a different
## descriptor was checked.
##
## The guard itself performs **no** data-plane operation: it reads no
## sector, writes no sector and starts no self-test.

import std/[strutils]

from ironkeeper/storage/ownership/types import Decision
from ironkeeper/storage/ownership/providers import requiredProviders,
  evaluateCompleteness, resultFor, ProviderId, pvResidualSignature, poComplete, poPartial,
  poUnavailable, poInvalid, providerName, outcomeName
from ironkeeper/storage/ownership/reconcile import OwnershipReport
from ironkeeper/storage/ownership/collection import CollectionIdentity, isAfter,
  isIssued, issuedCount
from ironkeeper/storage/ownership/collect import CollectedOwnership,
  CollectionRequest, collectSubjectOwnership, verifyCollected, reportOf,
  identityOf
from ironkeeper/storage/safety/policy import OperationIntent, OperationType,
  operationName, isIntrusive, PolicyVersion
from ironkeeper/storage/safety/devicehandle import DeviceHandle, acquireExclusive,
  acquireReadOnly, identityOfDescriptor, verifyHandle, close, isOpen,
  GeometryExpectation, unstatedGeometryField
from ironkeeper/storage/safety/scope import DeploymentSource, DeploymentObservation,
  isSupported, isCanonicalDeviceNumber, observeDeployment
from ironkeeper/storage/safety/maintenance import MaintenanceSource,
  MaintenanceScope, MaintenanceObservation, observeMaintenance, isCoordinated
from ironkeeper/storage/safety/preflight import PreflightReport
import ironkeeper/storage/safety/admissionlock as admissionlock
import ironkeeper/storage/safety/custody as custody
import ironkeeper/storage/safety/blkidapi as blkid
import ironkeeper/storage/ownership/rawconsumers as rawconsumers

type
  GuardContext* = object
    ## Everything the guard needs to establish its authority.
    ##
    ## The context is **invocation scoped**: it describes one proposed
    ## operation on one selected device. It is not a reusable token.
    ##
    ## The context states what has to be **observed**; it never carries an
    ## observation's conclusion. A caller cannot hand the guard an ownership
    ## report, a maintenance window, an instant or a collection callback:
    ## the guard runs the collection itself, reads the clock itself and reads
    ## the host's own markers itself. A caller that believes the device is
    ## free, maintained and supported does not get to act on that belief.
    intent*: OperationIntent
      ## The explicit operator intent.
    major*: string
      ## The expected major device number of the selected device.
    minor*: string
      ## The expected minor device number of the selected device.
    registration*: string
      ## The expected registration identity of the selected device.
    path*: string
      ## The path the descriptor is acquired from.
    subject*: string
      ## The device number the intent names, as `major:minor`.
    request*: CollectionRequest
      ## What the guard has to observe about the subject. The request names
      ## the subject, the registration, the roots and the obligations the
      ## pass undertakes; it carries no evidence, no provider outcome and no
      ## collection identity.
    deploymentSource*: DeploymentSource
      ## Where the deployment of the host is observed from.
    maintenanceSource*: MaintenanceSource
      ## Where the declared maintenance intent is observed from.
    geometry*: GeometryExpectation
      ## The capacity and sector sizes the operation requires the subject to
      ## have. They are verified against the **descriptor**, not against a
      ## statement about it.
    wholeDiskKey*: string
      ## The canonical device number of the **whole disk** the subject belongs
      ## to. Empty when the subject is the whole disk itself.
      ##
      ## The admission reservation binds the whole disk, so that an operation
      ## on a partition conflicts with an operation on the disk it belongs
      ## to. The guard reads it from the **graph it builds itself**; it is
      ## never a statement the caller supplies.
    when defined(ironkeeperTestSeams):
      lockRoot*: string
        ## The **invocation-owned** trusted root a witness takes its
        ## reservation in.
        ##
        ## The field exists only under `-d:ironkeeperTestSeams`. A production
        ## build has no per-call lock location at all: the reservation
        ## namespace is the deployment's, resolved once per invocation, which
        ## is what makes it authoritative rather than a caller's choice.

  GuardCapabilityState = object
    ## The state of one authorised capability.
    handle*: DeviceHandle
      ## The verified descriptor.
    intent*: OperationIntent
      ## The intent the capability was granted for.
    subject*: string
      ## The device the capability is bound to.
    registration*: string
      ## The registration identity the capability is bound to.
    major*: string
      ## The expected major device number.
    minor*: string
      ## The expected minor device number.
    geometry*: GeometryExpectation
      ## The geometry the capability was verified against. The consumer of
      ## the capability cannot substitute another subject or another
      ## geometry: verification of the descriptor uses what the capability
      ## was granted with.
    collectionOrdinal*: int
      ## The collection pass whose evidence authorised the capability. It is
      ## published with the evidence, so that a decision can be traced to a
      ## collection.
    evidence*: CollectedOwnership
      ## The sealed evidence of the pass that authorised the capability. The
      ## capability keeps the sealed reference, not a published copy of it:
      ## a consumer of the capability can be shown the evidence through
      ## `evidenceOf`, which hands out a copy, and cannot replace the
      ## content a finalised pass observed.
    request*: CollectionRequest
      ## What the guard observes about the subject. Consumer entry re-runs
      ## the observation with it.
    maintenanceSource*: MaintenanceSource
      ## Where the maintenance authority is re-observed from before the
      ## consumer is entered.
    deploymentSource*: DeploymentSource
      ## Where the deployment authority is re-observed from before the
      ## consumer is entered.
    consumed*: bool
      ## True once the capability has been entered. A capability is
      ## **single use**: entering it ends it.
    revoked*: bool
      ## True when the capability was revoked.
    custodyRetained*: bool
      ## True when the revocation kept the descriptor and the reservation
      ## because an unresolved library worker is still reading the medium.
      ##
      ## The custody of the descriptor then belongs to the unresolved probe
      ## record of the process, which releases it only once the worker is
      ## observed to have finished. A revocation that closed the descriptor
      ## here would pull the medium out from under an I/O in flight.
    reservation*: admissionlock.AdmissionLock
      ## The admission reservation this capability holds.
      ##
      ## The reservation is released when the capability is revoked, and
      ## **only** then. A capability that is revoked while a library worker
      ## is still reading the subject keeps its reservation: the worker is
      ## still performing I/O on the medium, and the reservation is what
      ## refuses a conflicting operation while it does.

  GuardCapability* = ref GuardCapabilityState
    ## An opaque, non-forgeable authorisation capability.
    ##
    ## The type has no exported field: a caller cannot construct one, and
    ## it cannot change the descriptor or the revocation state.

  GuardResult* = object
    ## The outcome of a guard acquisition.
    granted*: bool
      ## True when the guard published an authorised capability.
    capability*: GuardCapability
      ## The authorised capability, when the guard was granted.
    reasons*: seq[string]
      ## Why the guard was refused.
    decision*: Decision
      ## The decision of the advisory evaluation the guard was based on.

proc closeCapability*(capability: GuardCapability) =
  ## Revoke a capability and release the resources it owns.
  ##
  ## ## The descriptor and the reservation are released together
  ##
  ## A capability that is revoked while an unresolved library worker is still
  ## reading its descriptor keeps **both** the descriptor and the admission
  ## reservation. The worker is performing I/O on the medium through exactly
  ## that descriptor: closing it would pull the medium out from under an I/O
  ## that is in flight, and releasing the reservation would admit a
  ## conflicting operation against a live reader. The custody of the
  ## descriptor therefore transfers to the unresolved worker, which the
  ## process owns until it is observed to have finished.
  ##
  ## A capability with no unresolved worker releases both, and it is the
  ## holder - and **only** the holder - that releases the reservation, so no
  ## other invocation's reservation is ever touched.
  if capability == nil or capability.revoked:
    return
  capability.revoked = true
  let descriptor = capability.handle.fd
  if descriptor >= 0 and blkid.descriptorInCustody(descriptor):
    # The worker still reads the descriptor. The resources are **moved** into
    # the process's custody: the record owns the handle, the reservation, the
    # device identity and the worker token, and the capability gives them up
    # so that exactly one owner holds them. A boolean here would describe
    # custody without holding it, which is how the descriptor and the
    # reservation used to leak.
    let token = blkid.custodyTokenFor(descriptor)
    if token != 0'u64 and blkid.detachUnresolvedWorker(token):
      let boundWholeDisk = (if capability.reservation != nil:
                              capability.reservation.identity.wholeDiskKey
                            else: "")
      let record = custody.retainCustody(capability.handle,
        capability.reservation,
        custody.CustodyIdentity(subject: capability.subject,
                                registration: capability.registration,
                                wholeDiskKey: boundWholeDisk), token)
      if record != nil:
        capability.handle = nil
        capability.reservation = nil
        capability.custodyRetained = true
        return
    # The transfer could not be completed, so nothing is released: closing the
    # descriptor under a live worker is the defect this path exists to
    # prevent. The capability keeps what it owns and the custody stays open.
    capability.custodyRetained = true
    return
  close(capability.handle)
  if capability.reservation != nil:
    discard admissionlock.releaseAdmissionLock(capability.reservation)

proc isAuthorized*(capability: GuardCapability): bool =
  ## True when the capability is an authorised, unrevoked capability.
  capability != nil and not capability.revoked and isOpen(capability.handle)

type
  EligibilityBoundary* = enum
    ## Where the eligibility of a proposed operation is evaluated.
    ebInitialEvaluation,
      ## Before anything is acquired.
    ebPostAcquisitionRevalidation,
      ## After the exclusive claim on the subject was acquired.
    ebConsumerEntry
      ## Immediately before the consumer of a capability is entered.

  EligibilityAssessment* = object
    ## What **one** eligibility evaluation established about one operation on
    ## one fresh sealed collection.
    failures*: seq[string]
      ## Why the evidence does not make the operation eligible.
    blockers*: seq[string]
      ## The **positive** ownership blockers the evidence established.
    denies*: bool
      ## True when the refusal is a positive conflict rather than an absence
      ## of evidence.

proc isEligible*(assessment: EligibilityAssessment): bool =
  ## True when the evidence makes the operation eligible at all.
  assessment.failures.len == 0 and assessment.blockers.len == 0

proc boundaryPhrase(boundary: EligibilityBoundary): string =
  ## How the evidence of one boundary is named in a refusal, so that a reason
  ## always says *which* observation it rests on.
  case boundary
  of ebInitialEvaluation: "the collection"
  of ebPostAcquisitionRevalidation: "the revalidated collection"
  of ebConsumerEntry: "the collection at the consumer boundary"

proc assessEligibility*(report: OwnershipReport, intent: OperationIntent,
                        subject: string, registration: string,
                        boundary: EligibilityBoundary): EligibilityAssessment =
  ## The **one** eligibility evaluator of the guard.
  ##
  ## The guard calls this single procedure at its initial evaluation, at the
  ## post-acquisition revalidation and immediately before it enters the
  ## consumer of a capability. It is **operation specific**: the provider
  ## obligations it requires follow the operation named by the intent, so an
  ## intrusive operation is judged against the prerequisite set that a passive
  ## operation is never required to cover.
  ##
  ## Every input is what the sealed collection of **this** boundary observed:
  ## the policy the intent names, the subject and registration that evidence
  ## is about, the observed execution scope, the identity confidence, the
  ## residual-metadata obligation, the three completenesses and the blockers.
  ## A field of a stale CLI record, a caller-supplied boolean and a report
  ## published by an earlier boundary are not inputs here. Geometry and the
  ## registration of the **descriptor** are established by `verifyHandle` at
  ## the same three boundaries, because only the kernel can state them; what
  ## this evaluator establishes is whether the ownership obligations the
  ## operation rests on still hold over the device in front of the guard.
  result.failures = @[]
  result.blockers = @[]
  result.denies = false
  let phrase = boundaryPhrase(boundary)

  # ---- the policy the intent was issued under --------------------------------
  #
  # The policy version is checked against what this build enforces at **every**
  # boundary. An operation that was eligible under one policy is not eligible
  # under another: a capability does not carry an old policy forward into an
  # operation the current policy would refuse.
  if intent.policyVersion != PolicyVersion:
    result.failures.add "the intent names the policy " & intent.policyVersion &
      " and not the policy " & PolicyVersion & " the guard enforces"

  # ---- what the evidence is about -------------------------------------------
  if report.subjectKey != subject:
    result.failures.add phrase & " observed " &
      (if report.subjectKey.len == 0: "no device at all"
       else: "the device " & report.subjectKey) &
      " and not the selected device " & subject
  if report.registration != registration:
    result.failures.add phrase & " was collected for the registration " &
      (if report.registration.len == 0: "no registration"
       else: report.registration) &
      " and not the selected registration " & registration

  # ---- the observed execution scope -----------------------------------------
  #
  # A pass that read the environment of the host but could not see all of it
  # has not established the coverage its own environment claims. It authorises
  # nothing on that host, however completely it covered what it could see.
  if report.observationEnvironment == "host" and not report.hostWideCoverage:
    result.failures.add phrase & " read the environment of the host while its " &
      "view of the host was restricted, so it establishes no host-wide " &
      "coverage and no authority to act on the host"

  # ---- the persistent identity ----------------------------------------------
  if report.identityConfidence != "authoritative":
    result.failures.add phrase & " reported the identity confidence " &
      (if report.identityConfidence.len == 0: "nothing"
       else: report.identityConfidence) &
      ", so the guard has no authoritative persistent identity"

  # ---- the residual-metadata obligation --------------------------------------
  #
  # A probe that was never run leaves the obligation open; a probe that ended
  # partially or invalidly leaves a **worse** state, because an active read
  # already touched the medium without completing its obligation. Neither is
  # repaired by asking again: the active operation that would follow it is
  # refused.
  let signature = resultFor(report.providers, pvResidualSignature)
  if signature.outcome == poUnavailable:
    result.failures.add "the residual metadata of the device has not been " &
      "probed: " & signature.reason
  elif signature.outcome == poInvalid or signature.outcome == poPartial:
    result.failures.add "a previous metadata probe left the obligation " &
      outcomeName(signature.outcome) & ", so no further active operation may " &
      "follow it: " & signature.reason

  # ---- the three completenesses ----------------------------------------------
  #
  # What the pass undertook, what the ownership assessment needs and what an
  # intrusive operation needs as a prerequisite are three different sets. The
  # set that applies is derived from the operation in this intent and never
  # from a flag a caller sets, and an obligation nobody observed is never
  # satisfied by not looking.
  let required = requiredProviders(isIntrusive(intent.operation))
  let completeness = evaluateCompleteness(report.providers, required)
  if not completeness.complete:
    result.failures.add phrase & " leaves the mandatory ownership evidence " &
      "incomplete: " & $completeness.missing.len & " missing provider(s), " &
      $completeness.unresolved.len & " unresolved provider(s) and " &
      $completeness.contradictions.len & " contradictory provider(s)"
  if not report.assessmentComplete:
    result.failures.add phrase & " leaves the ownership assessment incomplete, " &
      "so no current owner of the device has been established or excluded"
  if isIntrusive(intent.operation) and not report.prerequisitesComplete:
    # The prerequisite set is the obligation of an **intrusive** operation. A
    # passive operation is never refused for a coverage it was never required
    # to establish, and an intrusive one is never excused because a caller
    # chose not to look.
    result.failures.add phrase & " leaves the prerequisites of an intrusive " &
      "operation uncovered, so the operation has no residual-ownership " &
      "evidence to act on"

  # ---- the positive blockers --------------------------------------------------
  #
  # A blocker the pass established positively is a conflict, not an absence of
  # evidence, and it is reported as one.
  for blocker in report.blockers:
    result.blockers.add blocker
  result.denies = result.blockers.len > 0

proc revalidationReason*(initial: CollectionIdentity, acquisitionPoint: int,
                         refreshed: CollectedOwnership, subject: string,
                         registration: string,
                         intent: OperationIntent): string =
  ## Why a refreshed collection does **not** revalidate the initial one, or
  ## the empty text when it does.
  ##
  ## A refreshed result is accepted only when every one of the following
  ## holds, and each of them refuses a specific counterexample:
  ##
  ##   * the evidence is **sealed**: a pass this process began and
  ##     finalised, whose content still matches the digest its identity
  ##     binds. Provider results that were replaced after the pass finished
  ##     stop matching, so a previously collected report whose results were
  ##     edited is refused even though its identity was once real;
  ##   * the evidence is about this subject at this registration;
  ##   * the identity of the pass was issued **after the exclusive
  ##     acquisition**. A pass that observed the device before the guard
  ##     claimed it says nothing about what happened while the claim was
  ##     held, even if its identity is newer than the identity of the pass
  ##     the guard started from;
  ##   * the pass is **newer** than the pass the guard started from, by
  ##     ordinal and by interval. That is what refuses a replay: an old
  ##     report keeps the interval in which it actually observed the device;
  ##   * the obligations the guard relies on were covered **again**, not
  ##     merely re-stated;
  ##   * no positive blocker appeared while the claim was held.
  let sealed = verifyCollected(refreshed, subject, registration)
  if sealed.len > 0:
    return sealed
  let refreshedIdentity = identityOf(refreshed)
  if not isIssued(refreshedIdentity):
    return "the collection identity of the revalidated evidence was not issued " &
      "and finalised by this process, so it is not the product of a " &
      "collection this guard could see"
  if refreshedIdentity.ordinal <= acquisitionPoint:
    return "the revalidated ownership evidence was collected before the " &
      "exclusive acquisition of the subject, so it says nothing about the " &
      "device while the guard held its claim on it"
  if not isAfter(initial, refreshedIdentity):
    return "the revalidated ownership evidence is not a newer collection than " &
      "the evidence the guard started from, so a replay of an earlier pass " &
      "cannot serve as revalidation"
  # The **same** evaluator that ran at the initial evaluation runs again here,
  # on the refreshed sealed collection and against the operation the guard was
  # asked to authorise. A pass can be perfectly well sealed, newer than the
  # acquisition and still fail to revalidate the operation, because what
  # changed is an obligation the operation rests on: the identity, the
  # registration, the observed scope, the coverage, a prerequisite or a
  # positive blocker.
  let assessment = assessEligibility(reportOf(refreshed), intent, subject,
                                     registration,
                                     ebPostAcquisitionRevalidation)
  if assessment.failures.len > 0:
    return assessment.failures.join("; ")
  if assessment.denies:
    return "the ownership changed after the acquisition: " &
      assessment.blockers.join(" and ")
  ""

proc evidenceOf*(capability: GuardCapability): OwnershipReport =
  ## The published view of the evidence that authorised the capability.
  ##
  ## The value is a copy of what the finalised pass observed. Editing the
  ## copy changes nothing about what the pass saw, and it does not change
  ## what a later verification of the capability compares against.
  if capability == nil:
    return OwnershipReport()
  reportOf(capability.evidence)


proc acquireGuard*(context: GuardContext): GuardResult =
  ## Acquire the invocation-scoped guard for one proposed operation.
  ##
  ## Every refusal closes the descriptor it acquired, and a successful
  ## acquisition publishes the capability only after the
  ## post-acquisition revalidation passed.
  result.granted = false
  result.reasons = @[]
  result.capability = nil

  # ---- 1. the invocation-scoped intent --------------------------------------
  if not context.intent.authorized:
    result.reasons.add "the operation carries no explicit operator intent"
    return
  if context.intent.policyVersion.len == 0:
    result.reasons.add "the intent names no policy version"
    return
  if context.intent.policyVersion != PolicyVersion:
    result.reasons.add "the intent names the policy " & context.intent.policyVersion &
      " and not the policy " & PolicyVersion & " the guard enforces"
    return
  if not isIntrusive(context.intent.operation):
    # The guard exists for the intrusive operations. A passive operation
    # needs no descriptor authority.
    result.reasons.add "the operation " & operationName(context.intent.operation) &
      " does not require an execution guard"
    return

  # ---- 2. the exact operation identity --------------------------------------
  if context.intent.operation != opSmartShortSelfTest and
     context.intent.operation != opSmartExtendedSelfTest and
     context.intent.operation != opSurfaceRead:
    result.reasons.add "the operation " & operationName(context.intent.operation) &
      " is not an operation the guard authorises"
    return

  # ---- 3. the binding of the intent to the selected identity -----------------
  # The subject of the operation is a **canonical device number**, and every
  # representation of it must agree: the intent, the selected record, the
  # canonical major and minor numbers and the evidence all have to name the
  # same object. An empty or informal target is refused rather than
  # interpreted: "the operator obviously meant this disk" is not evidence.
  if context.subject.len == 0 or not isCanonicalDeviceNumber(context.subject):
    result.reasons.add "the selected device is named by " &
      (if context.subject.len == 0: "no device number at all"
       else: "the non-canonical device number " & context.subject) &
      ", so the intent cannot be bound to it"
    return
  if context.intent.target.len == 0:
    result.reasons.add "the intent names no target device, so it cannot be " &
      "bound to the selected subject"
    return
  if context.intent.target != context.subject:
    result.reasons.add "the intent names the target " & context.intent.target &
      " and not the selected device " & context.subject
    return
  if not isCanonicalDeviceNumber(context.major & ":" & context.minor):
    result.reasons.add "the selected subject has no canonical major and minor " &
      "device numbers"
    return
  if context.subject != context.major & ":" & context.minor:
    result.reasons.add "the selected subject is the device number " &
      context.subject & " while its canonical device number is " &
      context.major & ":" & context.minor
    return
  if context.registration.len == 0:
    result.reasons.add "the selected device has no registration identity, so " &
      "the intent cannot be bound to it"
    return
  # The ownership evidence is bound to the subject inside the collection
  # boundary: the pass is run for this subject and this registration, and the
  # binding of the evidence to both is verified there. Nothing can be checked
  # against a report the caller supplied, because the caller supplies no
  # report.
  if context.request.subjectKey != context.subject:
    result.reasons.add "the collection request observes the device " &
      context.request.subjectKey & " and not the selected device " &
      context.subject
    return
  if context.request.expectedRegistration.len > 0 and
      context.request.expectedRegistration != context.registration:
    # The request carries an **expectation** the operator's authorized selection
    # set, never an observed registration: the registration the pass publishes
    # is the one the kernel stated inside its own interval, and this comparison
    # is where a stale selection stops being usable.
    result.reasons.add "the collection request expects the registration " &
      context.request.expectedRegistration & " and not the selected registration " &
      context.registration
    return

  # ---- 4. the deployment authority ------------------------------------------
  #
  # The deployment is observed by the guard, from the release markers of the
  # host. A caller that asserts a supported deployment has asserted a belief;
  # the markers of the host are what a deployment is.
  let deployment = observeDeployment(context.deploymentSource)
  let supported = isSupported(deployment)
  if not supported.ok:
    result.reasons.add "the deployment of the host does not authorise this " &
      "operation: " & supported.reason
    result.decision = dIndeterminate
    return

  # ---- 5. the maintenance authority -----------------------------------------
  #
  # The maintenance authority is observed here: the declaration is read from
  # the host and the instant is read from the clock of this process at this
  # boundary. Neither is an argument the caller supplies. The authority is
  # then matched against what the guard is about to do - the selected device,
  # its registration, the requested operation and the policy version it is
  # judged against - and a window over some other device authorises nothing
  # here, however recently it was issued.
  let maintenance = observeMaintenance(context.maintenanceSource)
  if not maintenance.ok:
    result.reasons.add "the maintenance authority was not established: " &
      maintenance.failures.join("; ")
    result.decision = dIndeterminate
    return
  let coordinated = isCoordinated(context.intent, maintenance.scope,
                                  maintenance.observation, context.subject,
                                  context.registration)
  if not coordinated.ok:
    result.reasons.add "the maintenance authority does not authorise this " &
      "operation on this device: " & coordinated.reason
    result.decision = dIndeterminate
    return

  # ---- 6. the geometry the operation requires --------------------------------
  let unstated = unstatedGeometryField(context.geometry)
  if unstated.len > 0:
    result.reasons.add "the operation states no " & unstated & " of the " &
      "subject, so it cannot be verified against the descriptor"
    result.decision = dIndeterminate
    return

  # ---- 7. the initial collection --------------------------------------------
  #
  # The guard runs the collection pass itself. A caller cannot hand it a
  # report to be trusted, cannot hand it a callback that produces one, and
  # cannot keep a mutable authority-bearing report: the pass is begun,
  # observed, reconciled, digested and sealed inside the collection boundary,
  # and what the guard holds is the sealed result.
  let initialEvidence = collectSubjectOwnership(context.request)
  let unsealed = verifyCollected(initialEvidence, context.subject,
                                 context.registration)
  if unsealed.len > 0:
    result.reasons.add "the ownership evidence of the subject is not the " &
      "finalised product of a collection this process ran: " & unsealed
    result.decision = dIndeterminate
    return
  let initial = identityOf(initialEvidence)
  let report = reportOf(initialEvidence)
  # ---- 8. the eligibility of the operation on this evidence -------------------
  #
  # This is the **initial evaluation** boundary of the one eligibility
  # evaluator. The same procedure runs again after the exclusive acquisition
  # and again immediately before the consumer of a capability is entered: the
  # rule cannot differ between the boundaries because there is only one rule,
  # and it is operation specific - the obligations it requires follow the
  # operation the intent names. Everything it reads was observed by the sealed
  # pass this guard ran for this subject at this registration; it reads no
  # field of a DeviceRecord the CLI produced and no boolean a caller set.
  let assessment = assessEligibility(report, context.intent, context.subject,
                                     context.registration, ebInitialEvaluation)
  if assessment.failures.len > 0:
    for failure in assessment.failures:
      result.reasons.add failure
    result.decision = dIndeterminate
    return

  # ---- 9. the positive blockers ---------------------------------------------
  #
  # A positive blocker survives unrelated incompleteness: the evaluator has
  # already refused a collection that left an obligation open, so reaching
  # here means the blocker was established by a collection that covered its
  # obligations.
  if assessment.denies:
    for blocker in assessment.blockers:
      result.reasons.add blocker
    result.decision = dDenied
    return

  # ---- 10. the exclusive acquisition ----------------------------------------
  #
  # The kernel's exclusive claim is one piece of evidence among the others.
  # `EBUSY` is positive conflicting-claim evidence and denies the operation.
  # Every other failure is **indeterminate**: it does not prove that somebody
  # else owns the device. The issue point of the collection registry is read
  # immediately after the claim, because it is what makes a later pass
  # provably a pass that observed the device **while the claim was held**.
  let exclusive = acquireExclusive(context.path)
  if not exclusive.ok:
    result.reasons.add exclusive.reason
    if exclusive.conflicting:
      result.decision = dDenied
    else:
      result.decision = dIndeterminate
    return
  var handle = exclusive.handle
  let acquisitionPoint = issuedCount()

  # ---- 10a. the admission reservation --------------------------------------
  #
  # The kernel's exclusive claim excludes the **device's other users**. It
  # does not exclude **another invocation of this programme**: two
  # invocations each take their own exclusive claim, and each would satisfy
  # every device-level check while still working against the other.
  #
  # The admission reservation is the coordination between this programme's
  # own invocations. It is taken on the **whole disk** of the subject, so
  # that a partition and the disk it belongs to resolve to the same
  # reservation, and it binds the **registration** the pass observed, so
  # that a device replaced under the same device number is not the subject
  # the reservation was taken for.
  #
  # The contention is **fail-closed**: a reservation already held by another
  # invocation is a refusal, never a wait and never a takeover.
  var reservation: admissionlock.AdmissionLock = nil
  # The reservation is **mandatory**, not conditional. An earlier revision
  # took it only when the caller happened to name a root, so a caller that
  # named none performed the operation with no coordination at all - the
  # omission silently disabled the exclusion. The root is now derived from
  # the trusted environment when the caller names none, and a guard that
  # cannot take a reservation refuses the operation.
  #
  # The **whole disk** is taken from the observed canonical dependency graph
  # the collection built, never from a caller's statement, and a subject whose
  # parent attribution the graph could not resolve is refused: an exclusion
  # derived from an unresolved parent would exclude the wrong object.
  if not report.wholeDiskAttributionResolved:
    close(handle)
    result.reasons.add "the whole disk of " & context.subject & " could not " &
      "be attributed from the observed dependency graph, so no exclusion " &
      "covering it can be established and the operation does not run"
    result.decision = dIndeterminate
    return
  let identity = admissionlock.AdmissionIdentity(
    deviceKey: context.subject, wholeDiskKey: report.wholeDiskKey,
    registration: context.registration,
    operation: operationName(context.intent.operation))
  # The reservation namespace is **not** a parameter of the production path.
  # The production entry point takes no location, so a caller of a production
  # build cannot place the reservation in a directory it owns. The seam-only
  # overload, which takes an invocation-owned root, exists only under
  # `-d:ironkeeperTestSeams`; the kernel behind both is the same.
  let locked =
    when defined(ironkeeperTestSeams):
      admissionlock.acquireAdmissionLock(context.lockRoot, identity)
    else:
      admissionlock.acquireAdmissionLock(identity)
  if not locked.ok:
    # The reservation could not be taken, so the operation does not run.
    # Every failure releases the resources this step acquired.
    close(handle)
    result.reasons.add "the admission reservation of the subject was not " &
      "obtained: " & locked.reason
    result.decision = (if locked.conflicting: dDenied else: dIndeterminate)
    return
  reservation = locked.lock

  # ---- 11. the verification of the opened descriptor -------------------------
  handle.identity = identityOfDescriptor(handle.fd)
  let verified = verifyHandle(handle, context.major, context.minor,
                              context.registration, context.geometry)
  if not verified.ok:
    close(handle)
    result.reasons.add "the opened descriptor is not the selected device: " &
      verified.reason
    result.decision = dIndeterminate
    return

  # ---- 12. the post-acquisition revalidation --------------------------------
  #
  # The ownership and the persistent identity may have changed between the
  # initial pass and the claim, so the guard runs the collection **again**.
  # There is no path that publishes a capability without it. A replay of an
  # earlier pass is refused, as is a pass whose identity this process never
  # finalised, as is content that was replaced after its own pass finished,
  # as is a pass that was started before the claim was acquired.
  let refreshedEvidence = collectSubjectOwnership(context.request,
    @[rawconsumers.ownedDescriptorOf(context.subject, handle.fd)])
  let refusal = revalidationReason(initial, acquisitionPoint, refreshedEvidence,
                                   context.subject, context.registration,
                                   context.intent)
  if refusal.len > 0:
    close(handle)
    result.reasons.add refusal
    let refreshedReport = reportOf(refreshedEvidence)
    result.decision = (if refreshedReport.blockers.len > 0: dDenied
                       else: dIndeterminate)
    return
  let reverified = verifyHandle(handle, context.major, context.minor,
                                context.registration, context.geometry)
  if not reverified.ok:
    close(handle)
    result.reasons.add "the opened descriptor changed after the acquisition: " &
      reverified.reason
    result.decision = dIndeterminate
    return

  # ---- 13. the publication of the capability --------------------------------
  #
  # The capability is published **only** now: there is no externally usable
  # granted state before this point. The capability carries the geometry, the
  # sealed evidence and the observation boundary it was granted from, so that
  # every later verification uses what was established here and nothing the
  # consumer supplies afterwards.
  result.capability = GuardCapability(handle: handle, intent: context.intent,
                                      subject: context.subject,
                                      registration: context.registration,
                                      major: context.major, minor: context.minor,
                                      geometry: context.geometry,
                                      collectionOrdinal: identityOf(refreshedEvidence).ordinal,
                                      evidence: refreshedEvidence,
                                      request: context.request,
                                      maintenanceSource: context.maintenanceSource,
                                      deploymentSource: context.deploymentSource,
                                      reservation: reservation,
                                      consumed: false, revoked: false)
  result.granted = true
  result.decision = dEligible


proc revoke*(guard: var GuardResult, reason: string) =
  ## Revoke a granted capability.
  ##
  ## A capability whose ownership changed, whose descriptor was closed or
  ## whose registration changed is **revoked**: the descriptor is closed
  ## and the authority ends.
  ##
  ## The revocation **releases the admission reservation** with the
  ## capability, and only when no worker is still reading the subject. A
  ## capability that is revoked while a libblkid worker is still performing
  ## I/O keeps its reservation: the medium is still being read, and the
  ## reservation is what refuses a conflicting operation while it is.
  if guard.capability != nil:
    closeCapability(guard.capability)
  guard.granted = false
  if reason.len > 0:
    guard.reasons.add reason

proc heldReservation*(guard: GuardResult): bool =
  ## Whether the guard still holds the admission reservation of its subject.
  ##
  ## A caller that wants to run a **conflicting** operation consults this
  ## before it runs: a subject whose reservation is still held has a
  ## medium that is still being read, and the operation must be refused.
  guard.capability != nil and
    guard.capability.reservation != nil and
    admissionlock.isHeld(guard.capability.reservation)

proc supportsOperationalMaintenance*(): tuple[ok: bool, reason: string] =
  ## Whether this build establishes the operational maintenance model.
  ##
  ## The model this build supports is **exact**:
  ##
  ##   * the **kernel's exclusive claim** on the descriptor excludes the
  ##     device's other users while the descriptor is held. That is the only
  ##     exclusion of an *external* consumer this build establishes;
  ##   * the **admission reservation** coordinates this programme's own
  ##     invocations, so that two of them cannot work on the same medium at
  ##     the same time.
  ##
  ## Neither of them is a universal exclusion. A process that never opens
  ## the device is not excluded by the kernel's claim, and a process that
  ## never looks at the lock file is not excluded by the reservation. The
  ## **operator's** exclusion of other consumers - stopping a service, for
  ## example - is outside this build entirely.
  ##
  ## So the model is sufficient for an operation that the operator has
  ## coordinated through the maintenance scope document **and** that this
  ## build can exclude: the kernel's exclusive claim and the reservation.
  ## An operation whose safety depends on excluding a consumer this build
  ## cannot reach remains **unavailable**: the operator's declaration of
  ## intent is not an exclusion, and pretending otherwise would be the
  ## conflation the whole subsystem exists to avoid.
  result.ok = true
  result.reason = "the supported model is the kernel's exclusive claim on the " &
    "descriptor, which excludes the device's other users, together with the " &
    "invocation-owned admission reservation, which coordinates this " &
    "programme's own invocations; the exclusion of any other consumer is " &
    "outside this build, and an operation that depends on it stays " &
    "unavailable"

proc runGuarded*(guard: var GuardResult, operation: OperationType,
                 subject: string,
                 consumer: proc(handle: DeviceHandle): bool): bool =
  ## Enter the consumer boundary under the guard.
  ##
  ## The boundary is **operation bound** and **descriptor bound**: the
  ## consumer is handed the verified descriptor of the capability and is
  ## refused unless it asks to run the very operation and the very subject
  ## the capability was granted for. It cannot reopen a path, and it cannot
  ## borrow the authority for another operation.
  ##
  ## The capability is **single use** and its revocation is deterministic:
  ## whether the consumer succeeds, fails or raises, the descriptor is
  ## closed and the capability ends before this procedure returns.
  if not guard.granted or not isAuthorized(guard.capability):
    guard.reasons.add "the guard holds no authorised capability"
    return false
  if guard.capability.consumed:
    guard.reasons.add "the capability has already been entered and is not " &
      "reusable"
    return false
  if guard.capability.intent.operation != operation:
    guard.reasons.add "the capability was granted for the operation " &
      operationName(guard.capability.intent.operation) & " and not for " &
      operationName(operation)
    revoke(guard, "the capability was offered to another operation")
    return false
  if guard.capability.subject != subject:
    guard.reasons.add "the capability was granted for the subject " &
      guard.capability.subject & " and not for " & subject
    revoke(guard, "the capability was offered for another subject")
    return false
  let reverified = verifyHandle(guard.capability.handle,
                                guard.capability.major,
                                guard.capability.minor,
                                guard.capability.registration,
                                guard.capability.geometry)
  if not reverified.ok:
    revoke(guard, "the descriptor of the capability changed: " & reverified.reason)
    return false
  # ---- the authorities are re-established at the boundary -------------------
  #
  # A capability is not a permanent licence. The deployment, the maintenance
  # authority and the ownership of the device are re-observed here, at the
  # consumer boundary and immediately before anything touches the device, and
  # a change to any of them **revokes** the capability instead of entering it.
  # The instant is read again by the maintenance observation, so a window that
  # closed while the guard was being acquired cannot be entered by quoting the
  # instant at which it was still open.
  let entryDeployment = observeDeployment(guard.capability.deploymentSource)
  let entrySupported = isSupported(entryDeployment)
  if not entrySupported.ok:
    revoke(guard, "the deployment of the host no longer authorises this " &
      "operation: " & entrySupported.reason)
    return false
  let entryMaintenance = observeMaintenance(guard.capability.maintenanceSource)
  if not entryMaintenance.ok:
    revoke(guard, "the maintenance authority is no longer established: " &
      entryMaintenance.failures.join("; "))
    return false
  let entryCoordinated = isCoordinated(guard.capability.intent,
                                       entryMaintenance.scope,
                                       entryMaintenance.observation,
                                       guard.capability.subject,
                                       guard.capability.registration)
  if not entryCoordinated.ok:
    revoke(guard, "the maintenance authority no longer authorises this " &
      "operation on this device: " & entryCoordinated.reason)
    return false
  let entryEvidence = collectSubjectOwnership(guard.capability.request,
    @[rawconsumers.ownedDescriptorOf(guard.capability.subject,
                                     guard.capability.handle.fd)])
  let entryUnsealed = verifyCollected(entryEvidence, guard.capability.subject,
                                      guard.capability.registration)
  if entryUnsealed.len > 0:
    revoke(guard, "the ownership evidence at the consumer boundary is not the " &
      "finalised product of a collection this process ran: " & entryUnsealed)
    return false
  let entryReport = reportOf(entryEvidence)
  # ---- the eligibility evaluator, at the consumer-entry boundary -----------
  #
  # The same procedure ran at the initial evaluation and at the
  # post-acquisition revalidation; it runs again here, immediately before
  # anything touches the device. Holding a capability is not evidence that the
  # operation is eligible: eligibility is a property of the evidence at the
  # boundary where the operation would actually run, so the policy version, the
  # identity confidence, the registration, the observed execution scope, the
  # coverage of every mandatory obligation, the prerequisites of an intrusive
  # operation and the blockers are measured again on the evidence this boundary
  # collected. There is no entry path that skips this evaluation.
  let entryAssessment = assessEligibility(entryReport, guard.capability.intent,
                                          guard.capability.subject,
                                          guard.capability.registration,
                                          ebConsumerEntry)
  if entryAssessment.failures.len > 0:
    revoke(guard, "the operation is not eligible on the evidence of the " &
      "consumer boundary: " & entryAssessment.failures.join("; "))
    return false
  if entryAssessment.denies:
    revoke(guard, "the ownership of the device changed before the consumer " &
      "was entered: " & entryAssessment.blockers.join(" and "))
    return false
  guard.capability.evidence = entryEvidence
  guard.capability.consumed = true
  var entered = false
  try:
    entered = consumer(guard.capability.handle)
  finally:
    # The revocation is not a courtesy: the descriptor of the capability is
    # released when the invocation terminates, including when the consumer
    # raised. A capability that outlived its invocation would be authority
    # that nobody is holding.
    revoke(guard, (if entered: "" else:
                   "the consumer of the capability did not complete"))
    # A revocation that transferred resources to the process's custody (an
    # unresolved library worker was still reading the descriptor) does not
    # release them. The custody owner observes the worker's terminal
    # completion here and releases them when - and only when - it is observed.
    discard custody.reclaimCompletedCustody()
  entered
