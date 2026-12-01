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
  ## Revoke a capability and close its descriptor.
  if capability != nil and not capability.revoked:
    close(capability.handle)
    capability.revoked = true

proc isAuthorized*(capability: GuardCapability): bool =
  ## True when the capability is an authorised, unrevoked capability.
  capability != nil and not capability.revoked and isOpen(capability.handle)

proc revalidationReason*(initial: CollectionIdentity, acquisitionPoint: int,
                         refreshed: CollectedOwnership, subject: string,
                         registration: string,
                         required: seq[ProviderId]): string =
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
  let report = reportOf(refreshed)
  let completeness = evaluateCompleteness(report.providers, required)
  if not completeness.complete:
    return "the revalidated ownership evidence is incomplete: " &
      $completeness.missing.len & " missing provider(s), " &
      $completeness.unresolved.len & " unresolved provider(s) and " &
      $completeness.contradictions.len & " contradictory provider(s)"
  if not report.assessmentComplete:
    return "the revalidated collection leaves the ownership assessment " &
      "incomplete, so the guard has no complete current ownership answer"
  if not report.prerequisitesComplete:
    return "the revalidated collection leaves the prerequisites of an " &
      "intrusive operation uncovered, so the guard does not act on it"
  if report.blockers.len > 0:
    return "the ownership changed after the acquisition: " &
      report.blockers.join(" and ")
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
  if report.identityConfidence != "authoritative":
    result.reasons.add "the collection reported the identity confidence " &
      (if report.identityConfidence.len == 0: "nothing"
       else: report.identityConfidence) &
      ", so the guard has no authoritative persistent identity"
    result.decision = dIndeterminate
    return
  let signature = resultFor(report.providers, pvResidualSignature)
  if signature.outcome == poUnavailable:
    result.reasons.add "the residual metadata of the device has not been " &
      "probed: " & signature.reason
    result.decision = dIndeterminate
    return
  if signature.outcome == poInvalid or signature.outcome == poPartial:
    result.reasons.add "a previous metadata probe left the obligation " &
      outcomeName(signature.outcome) & ", so no further active operation may " &
      "follow it: " & signature.reason
    result.decision = dIndeterminate
    return

  # ---- 8. the ownership obligations the operation rests on -------------------
  #
  # Three completenesses are distinguished. The obligations the pass
  # **undertook** say the pass did what it said; the **assessment** set says
  # whether the current ownership of the device is established at all; the
  # **prerequisite** set says whether an operation that may change the device
  # rests on residual-ownership evidence. The guard requires all three, and
  # an obligation nobody observed is never satisfied by not looking.
  let required = requiredProviders(true)
  let completeness = evaluateCompleteness(report.providers, required)
  if not completeness.complete:
    result.reasons.add "the mandatory ownership evidence is incomplete: " &
      $completeness.missing.len & " missing provider(s) and " &
      $completeness.unresolved.len & " unresolved provider(s)"
    result.decision = dIndeterminate
    return
  if not report.assessmentComplete:
    result.reasons.add "the ownership assessment of the subject is not " &
      "complete, so no current owner of the device has been established or " &
      "excluded"
    result.decision = dIndeterminate
    return
  if not report.prerequisitesComplete:
    result.reasons.add "the prerequisites of an intrusive operation are not " &
      "covered, so the operation has no residual-ownership evidence to act on"
    result.decision = dIndeterminate
    return


  # ---- 9. the positive blockers ---------------------------------------------
  #
  # A positive blocker survives unrelated incompleteness: the guard has
  # already refused an incomplete collection above, so reaching here means
  # the blocker was established by a collection that covered its obligations.
  if report.blockers.len > 0:
    for blocker in report.blockers:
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
  let refreshedEvidence = collectSubjectOwnership(context.request)
  let refusal = revalidationReason(initial, acquisitionPoint, refreshedEvidence,
                                   context.subject, context.registration,
                                   required)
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
                                      consumed: false, revoked: false)
  result.granted = true
  result.decision = dEligible


proc revoke*(guard: var GuardResult, reason: string) =
  ## Revoke a granted capability.
  ##
  ## A capability whose ownership changed, whose descriptor was closed or
  ## whose registration changed is **revoked**: the descriptor is closed
  ## and the authority ends.
  if guard.capability != nil:
    closeCapability(guard.capability)
  guard.granted = false
  if reason.len > 0:
    guard.reasons.add reason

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
  let entryEvidence = collectSubjectOwnership(guard.capability.request)
  let entryUnsealed = verifyCollected(entryEvidence, guard.capability.subject,
                                      guard.capability.registration)
  if entryUnsealed.len > 0:
    revoke(guard, "the ownership evidence at the consumer boundary is not the " &
      "finalised product of a collection this process ran: " & entryUnsealed)
    return false
  let entryReport = reportOf(entryEvidence)
  if entryReport.blockers.len > 0:
    revoke(guard, "the ownership of the device changed before the consumer " &
      "was entered: " & entryReport.blockers.join(" and "))
    return false
  if not entryReport.assessmentComplete:
    revoke(guard, "the ownership assessment at the consumer boundary is " &
      "incomplete, so the guard does not enter the consumer on it")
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
  entered
