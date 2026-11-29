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
from ironkeeper/storage/ownership/reconcile import OwnershipReport
from ironkeeper/storage/safety/policy import OperationIntent, OperationType,
  operationName, isIntrusive
from ironkeeper/storage/safety/devicehandle import DeviceHandle, acquireExclusive,
  acquireReadOnly, identityOfDescriptor, verifyHandle, close, isOpen
from ironkeeper/storage/safety/preflight import PreflightReport

type
  GuardResult* = object
    ## The outcome of a guard acquisition.
    granted*: bool
      ## True when the guard owns the verified descriptor and the
      ## operation-specific authority.
    handle*: DeviceHandle
      ## The verified descriptor, when the guard was granted.
    reasons*: seq[string]
      ## Why the guard was refused.
    decision*: Decision
      ## The decision of the advisory evaluation the guard was based on.

proc acquireGuard*(intent: OperationIntent, expectedMajor: string,
                   expectedMinor: string, expectedDiskSequence: string,
                   expectedPath: string, ownership: OwnershipReport,
                   identityAuthoritative: bool, identityUsable: bool,
                   metadataProbed: bool,
                   previousProbeUnresolved: bool): GuardResult =
  ## Acquire the invocation-scoped guard for one proposed operation.
  ##
  ## Every refusal closes the descriptor it acquired, and every successful
  ## acquisition hands the descriptor to the caller: the descriptor is
  ## closed exactly once, by exactly one owner.
  result.handle = DeviceHandle(fd: -1)
  result.granted = false
  result.reasons = @[]

  if not intent.authorized:
    result.reasons.add "the operation carries no explicit operator intent"
    return
  if intent.policyVersion.len == 0:
    result.reasons.add "the intent names no policy version"
    return
  if not isIntrusive(intent.operation):
    # The guard exists for the intrusive operations. A passive operation
    # needs no descriptor authority.
    result.reasons.add "the operation " & operationName(intent.operation) &
      " does not require an execution guard"
    return
  if previousProbeUnresolved:
    result.reasons.add "a previous metadata probe did not finish, so no " &
      "further active operation may follow it"
    return
  if not identityUsable:
    result.reasons.add "the identity of the device is not usable"
    return
  if not identityAuthoritative:
    result.reasons.add "the guard requires an authoritative identity"
    return
  if not ownership.complete:
    result.reasons.add "the ownership evidence is not complete"
    return
  if ownership.blockers.len > 0:
    for b in ownership.blockers:
      result.reasons.add b
    return
  if not metadataProbed:
    result.reasons.add "the residual metadata of the device has not been probed"
    return

  # ---- the exclusive acquisition -------------------------------------------
  #
  # The kernel's exclusive claim is one piece of evidence among the
  # others. `EBUSY` is positive conflicting-claim evidence and denies the
  # operation. Every other failure is **indeterminate**: it does not prove
  # that somebody else owns the device.
  let exclusive = acquireExclusive(expectedPath)
  if not exclusive.ok:
    result.reasons.add exclusive.reason
    if exclusive.conflicting:
      result.decision = dDenied
    else:
      result.decision = dIndeterminate
    return

  # ---- the descriptor ------------------------------------------------------
  var handle = exclusive.handle
  handle.identity = identityOfDescriptor(handle.fd)
  let verified = verifyHandle(handle, expectedMajor, expectedMinor,
                              expectedDiskSequence)
  if not verified.ok:
    close(handle)
    result.reasons.add verified.reason
    result.decision = dIndeterminate
    return

  # ---- the post-acquisition revalidation -----------------------------------
  #
  # The ownership may have changed between the evaluation and the
  # acquisition. The guard therefore requires the caller to revalidate the
  # ownership **after** the acquisition; the caller passes the refreshed
  # report through `revalidate`.
  result.handle = handle
  result.granted = true

proc revalidate*(guard: var GuardResult, ownership: OwnershipReport,
                 registrationMatched: bool): bool =
  ## Revalidate the ownership after the acquisition.
  ##
  ## A guard that was granted but whose ownership changed afterwards is
  ## **revoked**: the descriptor is closed and the authority ends.
  if not guard.granted:
    return false
  if not registrationMatched:
    close(guard.handle)
    guard.granted = false
    guard.reasons.add "the device registration changed after the acquisition"
    return false
  if not ownership.complete:
    close(guard.handle)
    guard.granted = false
    guard.reasons.add "the ownership evidence changed after the acquisition"
    return false
  if ownership.blockers.len > 0:
    close(guard.handle)
    guard.granted = false
    for b in ownership.blockers:
      guard.reasons.add "the ownership changed after the acquisition: " & b
    return false
  true
