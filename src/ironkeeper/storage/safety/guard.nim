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
  evaluateCompleteness
from ironkeeper/storage/ownership/reconcile import OwnershipReport
from ironkeeper/storage/safety/policy import OperationIntent, OperationType,
  operationName, isIntrusive, PolicyVersion
from ironkeeper/storage/safety/devicehandle import DeviceHandle, acquireExclusive,
  acquireReadOnly, identityOfDescriptor, verifyHandle, close, isOpen
from ironkeeper/storage/safety/preflight import PreflightReport

type
  GuardContext* = object
    ## Everything the guard needs to establish its authority.
    ##
    ## The context is **invocation scoped**: it describes one proposed
    ## operation on one selected device. It is not a reusable token.
    intent*: OperationIntent
      ## The explicit operator intent.
    expectedMajor*: string
      ## The expected major device number of the selected device.
    expectedMinor*: string
      ## The expected minor device number of the selected device.
    expectedDiskSequence*: string
      ## The expected registration identity of the selected device.
    expectedPath*: string
      ## The path the descriptor is acquired from.
    expectedSubject*: string
      ## The device number the intent names, as `major:minor`.
    ownership*: OwnershipReport
      ## The ownership evidence of the selected device.
    identityAuthoritative*: bool
      ## True when the persistent identity of the device is authoritative.
    identityUsable*: bool
      ## True when the persistent identity of the device is usable.
    metadataProbed*: bool
      ## True when the residual metadata of the device was probed.
    previousProbeUnresolved*: bool
      ## True when a previous metadata probe did not finish.
    deploymentSupported*: bool
      ## True when the host runs a deployment the policy supports.
    maintenanceCoordinated*: bool
      ## True when the maintenance coordination of the host is established.
    revalidateOwnership*: proc(): OwnershipReport
      ## The callback that collects the ownership evidence again, after the
      ## acquisition. The guard owns the call: the caller cannot skip it.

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
    expectedMajor*: string
      ## The expected major device number.
    expectedMinor*: string
      ## The expected minor device number.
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
  if context.previousProbeUnresolved:
    result.reasons.add "a previous metadata probe did not finish, so no " &
      "further active operation may follow it"
    return

  # ---- 2. the exact operation identity --------------------------------------
  if context.intent.operation != opSmartShortSelfTest and
     context.intent.operation != opSmartExtendedSelfTest and
     context.intent.operation != opSurfaceRead:
    result.reasons.add "the operation " & operationName(context.intent.operation) &
      " is not an operation the guard authorises"
    return

  # ---- 3. the binding of the intent to the selected identity -----------------
  if context.expectedSubject.len == 0:
    result.reasons.add "the selected device has no device number, so the intent " &
      "cannot be bound to it"
    return
  if context.intent.target.len > 0 and
     context.intent.target != context.expectedSubject:
    result.reasons.add "the intent names the target " & context.intent.target &
      " and not the selected device " & context.expectedSubject
    return
  if context.ownership.subjectKey != context.expectedSubject:
    result.reasons.add "the ownership evidence is about the device " &
      context.ownership.subjectKey & " and not the selected device " &
      context.expectedSubject
    return
  if context.expectedDiskSequence.len == 0:
    result.reasons.add "the selected device has no registration identity, so " &
      "the intent cannot be bound to it"
    return
  if context.ownership.registration.len > 0 and
     context.ownership.registration != context.expectedDiskSequence:
    result.reasons.add "the ownership evidence was collected for the " &
      "registration " & context.ownership.registration &
      " and not the selected registration " & context.expectedDiskSequence
    return
  if not context.identityUsable:
    result.reasons.add "the identity of the device is not usable"
    return
  if not context.identityAuthoritative:
    result.reasons.add "the guard requires an authoritative identity"
    return

  # ---- 4. the deployment and maintenance scope ------------------------------
  if not context.deploymentSupported:
    result.reasons.add "the deployment of the host is not supported by the guard"
    return
  if not context.maintenanceCoordinated:
    result.reasons.add "the maintenance coordination of the host is not established"
    return

  # ---- 5. the mandatory ownership evidence ----------------------------------
  let required = requiredProviders(true)
  let completeness = evaluateCompleteness(context.ownership.providers, required)
  if not completeness.complete:
    result.reasons.add "the mandatory ownership evidence is incomplete: " &
      $completeness.missing.len & " missing provider(s) and " &
      $completeness.unresolved.len & " unresolved provider(s)"
    result.decision = dIndeterminate
    return

  # ---- 6. the positive blockers ---------------------------------------------
  if context.ownership.blockers.len > 0:
    for b in context.ownership.blockers:
      result.reasons.add b
    result.decision = dDenied
    return
  if not context.metadataProbed:
    result.reasons.add "the residual metadata of the device has not been probed"
    result.decision = dIndeterminate
    return

  # ---- 7. the exclusive acquisition ------------------------------------------
  #
  # The kernel's exclusive claim is one piece of evidence among the
  # others. `EBUSY` is positive conflicting-claim evidence and denies the
  # operation. Every other failure is **indeterminate**: it does not prove
  # that somebody else owns the device.
  let exclusive = acquireExclusive(context.expectedPath)
  if not exclusive.ok:
    result.reasons.add exclusive.reason
    if exclusive.conflicting:
      result.decision = dDenied
    else:
      result.decision = dIndeterminate
    return

  # ---- 8. the verification of the opened descriptor --------------------------
  var handle = exclusive.handle
  handle.identity = identityOfDescriptor(handle.fd)
  let verified = verifyHandle(handle, context.expectedMajor, context.expectedMinor,
                              context.expectedDiskSequence)
  if not verified.ok:
    close(handle)
    result.reasons.add verified.reason
    result.decision = dIndeterminate
    return

  # ---- 9. the post-acquisition revalidation ---------------------------------
  #
  # The ownership and the persistent identity may have changed between the
  # evaluation and the acquisition. The guard therefore collects the
  # ownership evidence **again** and revalidates it. The caller cannot
  # skip this step: there is no path that publishes a capability without
  # it.
  if context.revalidateOwnership == nil:
    close(handle)
    result.reasons.add "the guard cannot revalidate the ownership evidence"
    result.decision = dIndeterminate
    return
  let refreshed = context.revalidateOwnership()
  if refreshed.subjectKey != context.expectedSubject:
    close(handle)
    result.reasons.add "the revalidated ownership evidence is about the device " &
      refreshed.subjectKey & " and not the selected device " & context.expectedSubject
    result.decision = dIndeterminate
    return
  if refreshed.registration.len > 0 and
     refreshed.registration != context.expectedDiskSequence:
    close(handle)
    result.reasons.add "the revalidated ownership evidence was collected for " &
      "the registration " & refreshed.registration &
      " and not the selected registration " & context.expectedDiskSequence
    result.decision = dIndeterminate
    return
  let refreshedCompleteness = evaluateCompleteness(refreshed.providers, required)
  if not refreshedCompleteness.complete:
    close(handle)
    result.reasons.add "the revalidated ownership evidence is incomplete"
    result.decision = dIndeterminate
    return
  if refreshed.blockers.len > 0:
    close(handle)
    for b in refreshed.blockers:
      result.reasons.add "the ownership changed after the acquisition: " & b
    result.decision = dDenied
    return
  let reverified = verifyHandle(handle, context.expectedMajor, context.expectedMinor,
                                context.expectedDiskSequence)
  if not reverified.ok:
    close(handle)
    result.reasons.add "the opened descriptor changed after the acquisition: " &
      reverified.reason
    result.decision = dIndeterminate
    return

  # ---- 10. the publication of the capability --------------------------------
  #
  # The capability is published **only** now: there is no externally
  # usable granted state before this point.
  result.capability = GuardCapability(handle: handle, intent: context.intent,
                                      subject: context.expectedSubject,
                                      registration: context.expectedDiskSequence,
                                      expectedMajor: context.expectedMajor,
                                      expectedMinor: context.expectedMinor)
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

proc runGuarded*(guard: var GuardResult, consumer: proc(): bool): bool =
  ## Enter the consumer boundary under the guard.
  ##
  ## The boundary cannot be entered without a capability that completed
  ## the acquisition sequence, and the descriptor is **re-verified**
  ## immediately before the consumer runs: a descriptor that was closed or
  ## that no longer names the expected registration refuses the entry.
  if not guard.granted or not isAuthorized(guard.capability):
    guard.reasons.add "the guard holds no authorised capability"
    return false
  let reverified = verifyHandle(guard.capability.handle,
                                 guard.capability.expectedMajor,
                                 guard.capability.expectedMinor,
                                 guard.capability.registration)
  if not reverified.ok:
    revoke(guard, "the descriptor of the capability changed: " & reverified.reason)
    return false
  let ok = consumer()
  if not ok:
    revoke(guard, "the consumer of the capability did not complete")
    return false
  true

