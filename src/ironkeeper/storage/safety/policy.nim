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
    opMediaQualification
      ## A **media qualification** of one device: a non-destructive,
      ## read-only observation of the medium that produces **media
      ## evidence** and nothing else.
      ##
      ## The operation is deliberately **not** a storage-admission
      ## operation. It does not admit the device to service, it does not
      ## claim that the device is unowned, and it authorises no write,
      ## discard, format, firmware update or pool operation of any kind.
      ## See ADR-0018 for the policy that governs it and for the
      ## relationship between it and the storage-operation policy.
    opSasDiagnostics
      ## A **SAS diagnostic** of one device: a bounded, read-only
      ## interrogation of the diagnostic log pages of a unit, producing
      ## protocol evidence and nothing else.
      ##
      ## The operation issues data-in commands only. It never starts a
      ## self-test, never activates a background scan, never resets a counter
      ## and never saves a parameter, and the closed builder of
      ## `storage/scsicdb` has no command that could express any of those. It
      ## is nevertheless a **guarded** operation: it holds a verified
      ## descriptor on the unit and asks the unit questions, so it is judged
      ## against the same staged admission path as a media qualification, and
      ## it rests on the same residual-metadata obligations.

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

  MediaQualificationPolicyVersion* = "irk-media-qualification-policy-1"
    ## The identity of the **media-qualification** policy.
    ##
    ## The media qualification is a **separate policy** with its own version,
    ## not a mode of the storage-operation policy. The two are judged
    ## separately because they answer different questions: the
    ## storage-operation policy asks *may this operation run on this
    ## device*, and the media-qualification policy asks *may this
    ## non-destructive observation of this medium be performed*.
    ##
    ## A document that names one policy can never be read against the
    ## other. An operation that names the storage-operation version is not
    ## eligible under the media policy, and a media qualification is not
    ## eligible under the storage-operation policy.
    ##
    ## The version is part of every media document, exactly as the
    ## storage-operation version is part of every preflight document.

proc policyVersionOf*(op: OperationType): string =
  ## The policy version that governs one operation.
  ##
  ## The operation selects the policy. There is **no** generic force flag
  ## and no way to name one policy while being judged against the other:
  ## the operation is the selection, and the selection is explicit.
  case op
  of opMediaQualification: MediaQualificationPolicyVersion
  else: PolicyVersion

proc operationName*(op: OperationType): string =
  ## The stable wire name of an operation intent.
  case op
  of opPassiveInventory: "passive_inventory"
  of opReadOnlyObservation: "read_only_observation"
  of opMetadataProbe: "metadata_probe"
  of opSmartShortSelfTest: "smart_short_self_test"
  of opSmartExtendedSelfTest: "smart_extended_self_test"
  of opSurfaceRead: "surface_read"
  of opMediaQualification: "media_qualification"
  of opSasDiagnostics: "sas_diagnostics"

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
  ##
  ## The media qualification is **not** intrusive in this sense: it reads
  ## the medium and writes nothing, and it asks for no kernel action that
  ## could change the state of the device. It is nevertheless a **guarded**
  ## operation, because it holds a descriptor on the medium and reads it, so
  ## it is judged against the same staged admission path - but under its own
  ## policy, and with the residual-metadata obligations it needs.
  op in {opSmartShortSelfTest, opSmartExtendedSelfTest, opSurfaceRead}

proc requiresGuard*(op: OperationType): bool =
  ## True when the operation needs the invocation-scoped execution guard.
  ##
  ## A passive operation needs no descriptor authority. The media
  ## qualification does need it: it holds a verified descriptor on the
  ## medium and reads it through that descriptor.
  isIntrusive(op) or op in {opMediaQualification, opSasDiagnostics}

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
  ##
  ## The media qualification requires the probe as well. It is not intrusive
  ## in the sense of the kernel acting on the device, but it is a **guarded**
  ## operation that reads the medium, and the media policy asks what the
  ## medium **carries** - which is exactly the question the residual
  ## metadata probe answers. A media qualification that did not probe the
  ## residual metadata would produce media evidence that says nothing about
  ## the residual ownership of the medium, which is the very thing the
  ## evidence exists to say.
  isIntrusive(op) or op in {opMediaQualification, opSasDiagnostics}

proc requiresResidualObligations*(op: OperationType): bool =
  ## True when the operation rests on the **residual** ownership obligations.
  ##
  ## This is the obligation set that only the **active** bounded probe of
  ## stage C can establish: the residual ZFS, LVM and MD labels and the
  ## residual metadata signature. Those obligations cannot exist before the
  ## descriptor is held, so they are not due at the initial evaluation.
  ##
  ## The distinction matters for the media qualification. It is **not**
  ## intrusive, so the incumbent `isIntrusive` predicate did not name it,
  ## and the consequence was that the staged path never required the residual
  ## obligations of the media operation at all: the media qualification
  ## entered the consumer with no residual-metadata evidence, and its media
  ## evidence carried no statement about what the medium carries.
  ##
  ## The media qualification is guarded, reads the medium and produces media
  ## evidence, so it rests on the residual obligations exactly as an intrusive
  ## operation does. The **stage** decides when they are due, never a flag:
  ## the initial evaluation names them as open, and the post-acquisition
  ## revalidation requires them.
  isIntrusive(op) or op in {opMediaQualification, opSasDiagnostics}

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
