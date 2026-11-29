## The operation-specific safety policy.
##
## This module owns the closed vocabulary of operation intents and the
## conservative initial policy matrix. It judges: it never observes. The
## evidence it judges comes from `ironkeeper/storage/ownership/reconcile.nim`,
## and the evidence is never fetched here.
##
## ## The initial policy
##
## The initial policy is deliberately conservative. It is not a statement
## that a SMART self-test is universally unsafe on a mounted disk: it is a
## statement that Ironkeeper does not authorise such an operation under its
## initial admission model.
##
## | Condition                     | Passive | Read-only | SMART | Surface |
## |-------------------------------|---------|-----------|-------|---------|
## | Authoritative identity        | no      | yes       | yes   | yes     |
## | Active filesystem / swap /    | report  | policy    | deny  | deny    |
## | LVM / MD / ZFS membership     |         |           |       |         |
## | Residual ownership metadata   | report  | policy    | deny  | deny    |
## | Unresolved relevant ownership | report  | no        | indet | indet   |
## | Unsupported multipath         | report  | refuse    | deny  | deny    |
## | Registration mismatch         | report  | refuse    | deny  | deny    |
## | Missing operator intent       | allow   | deny      | deny  | deny    |
## | Missing live guard            | n/a     | depends   | deny  | deny    |
##
## ## The outcomes
##
## The decision is one of `eligible`, `denied` or `indeterminate`. An
## indeterminate decision prevents a future intrusive execution exactly as a
## denial does. `eligible` means that the checks of the declared operation
## passed at the evaluation boundary - never that the disk is permanently
## safe, universally unowned or admitted into service.

import std/[strutils]

from ironkeeper/storage/ownership/types import Decision, decisionName
from ironkeeper/storage/ownership.providers import ProviderResult, providerName,
  outcomeName, evaluateCompleteness, requiredProviders, resultFor

type
  OperationType* = enum
    ## The closed vocabulary of operation intents.
    opPassiveInventory
      ## A passive inventory of the host.
    opReadOnlyObservation
      ## A read-only interrogation of one device.
    opMetadataProbe
      ## A bounded read-only metadata probe of one device.
    opSmartShortSelfTest
      ## A short SMART self-test. A policy intent only.
    opSmartExtendedSelfTest
      ## An extended SMART self-test. A policy intent only.
    opSurfaceRead
      ## A read of the whole surface of one device. A policy intent only.

  OperationIntent* = object
    ## An explicit, invocation-scoped statement of what an operator wants.
    operation*: OperationType
      ## The requested operation.
    target*: string
      ## The exact target the operator named.
    scope*: string
      ## The scope of the request.
    policyVersion*: string
      ## The version of the policy that the request is judged against.
    authorized*: bool
      ## True when the operator explicitly authorised the operation.
    allowedSideEffects*: seq[string]
      ## The side effects the operator permitted.

const
  PolicyVersion* = "irk-ownership-policy-1"
    ## The identity of the initial operation-specific policy.
    ##
    ## The version is part of every preflight document, so that a decision
    ## can never be read against a policy that it was not judged against.

proc operationName*(op: OperationType): string =
  ## The stable wire name of an operation intent.
  case op
  of opPassiveInventory: "passive_inventory"
  of opReadOnlyObservation: "read_only_observation"
  of opMetadataProbe: "metadata_probe"
  of opSmartShortSelfTest: "smart_short_self_test"
  of opSmartExtendedSelfTest: "smart_extended_self_test"
  of opSurfaceRead: "surface_read"

proc parseOperation*(text: string): tuple[ok: bool, operation: OperationType] =
  ## Parse the wire name of an operation intent.
  result.ok = false
  result.operation = opPassiveInventory
  for op in OperationType:
    if operationName(op) == text:
      result.ok = true
      result.operation = op
      return

proc isIntrusive*(op: OperationType): bool =
  ## True when the operation is one that the kernel may act on.
  ##
  ## The three intrusive intents exist so that the policy can be judged
  ## against them. They are **not** executable functionality, and no
  ## command in this build performs them.
  op in {opSmartShortSelfTest, opSmartExtendedSelfTest, opSurfaceRead}

proc requiresIdentity*(op: OperationType): bool =
  ## True when the operation requires an authoritative identity.
  op != opPassiveInventory

proc requiresMetadataProbe*(op: OperationType): bool =
  ## True when the operation requires a residual metadata probe.
  ##
  ## A passive preflight of an intrusive operation is legitimately
  ## **indeterminate**: the residual metadata of the device has not been
  ## probed, and an unprobed device cannot be declared free of ownership
  ## metadata.
  isIntrusive(op)

proc PolicyDecisionFor*(op: OperationType, identityAuthoritative: bool,
                        identityUsable: bool, intentPresent: bool,
                        blockers: seq[string],
                        providers: seq[ProviderResult],
                        multipathAmbiguous: bool,
                        registrationMatched: bool,
                        metadataProbed: bool): tuple[decision: Decision,
                                                    reasons: seq[string]] =
  ## Judge one proposed operation against the policy.
  ##
  ## The judgement is a pure function of its arguments. It never observes
  ## anything and it never decides the health of a device.
  ##
  ## The **completeness** of the ownership evidence is derived from the
  ## required provider set of the operation: the caller cannot pass a
  ## `complete` Boolean that establishes the authority.
  result.decision = dEligible
  result.reasons = @[]

  if not intentPresent:
    result.decision = dDenied
    result.reasons.add "the operation carries no explicit operator intent"
    return

  if requiresIdentity(op):
    if not identityUsable:
      result.decision = dDenied
      result.reasons.add "the identity of the device is not usable"
      return
    if not identityAuthoritative:
      result.decision = dDenied
      result.reasons.add "the operation requires an authoritative identity"
      return

  if not registrationMatched:
    result.decision = dDenied
    result.reasons.add "the device registration does not match the evaluated " &
      "identity"
    return

  if multipathAmbiguous:
    if op == opPassiveInventory:
      result.reasons.add "the device is one path of a multipath aggregate"
    elif isIntrusive(op):
      result.decision = dDenied
      result.reasons.add "the device is one path of a multipath aggregate"
      return
    else:
      result.decision = dIndeterminate
      result.reasons.add "the device is one path of a multipath aggregate"
      return

  if blockers.len > 0:
    for b in blockers:
      result.reasons.add b
    if isIntrusive(op):
      result.decision = dDenied
    else:
      result.decision = dIndeterminate
    return

  # ---- the required provider coverage ---------------------------------------
  #
  # The required set depends on the operation: an intrusive operation needs
  # the residual metadata providers and the raw-consumer provider as well.
  # A required provider that is absent, unavailable, unsupported, truncated
  # or invalid keeps the obligation **incomplete**.
  let required = requiredProviders(isIntrusive(op))
  let completeness = evaluateCompleteness(providers, required)
  if completeness.missing.len > 0:
    for id in completeness.missing:
      result.reasons.add "the required provider " & providerName(id) &
        " did not report a result"
  if completeness.unresolved.len > 0:
    for id in completeness.unresolved:
      let r = resultFor(providers, id)
      result.reasons.add "the required provider " & providerName(id) &
        " did not cover its obligation: " & outcomeName(r.outcome) &
        (if r.reason.len > 0: ": " & r.reason else: "")
  if not completeness.complete:
    result.reasons.add "the ownership evidence is incomplete: " &
      $completeness.missing.len & " missing provider(s) and " &
      $completeness.unresolved.len & " unresolved provider(s)"
    result.decision = dIndeterminate
    return

  if requiresMetadataProbe(op):
    # The residual metadata of the device has not been probed. The
    # decision is therefore **indeterminate**, never `eligible`.
    if not metadataProbed:
      result.reasons.add "the residual metadata of the device has not been probed"
      result.decision = dIndeterminate
      return

  result.decision = dEligible
