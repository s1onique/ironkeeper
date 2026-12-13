## The **media-qualification** policy: the rules of the laboratory operation.
##
## ## What this module is
##
## The storage-operation policy (`irk-ownership-policy-1`, ADR-0015) answers
## one question: *may this operation run on this device right now?* Its
## intents are the SMART self-tests and the whole-surface read, and its
## answer is deliberately conservative.
##
## A laboratory campaign needs a different question: *may this
## non-destructive observation of this medium be performed, and what does the
## medium carry?* The two are not the same question, and answering the second
## with the first is what made the laboratory path unsatisfiable.
##
## So the media qualification has its own **policy**, with its own version
## (`irk-media-qualification-policy-1`), its own rules and its own
## requirements. This module owns those rules. It **judges**: it never
## observes, and it never opens a device.
##
## ## The selection is explicit
##
## The **operation** selects the policy. There is no generic force flag, no
## option and no environment variable that names one policy while being
## judged against the other, and none that waives an obligation of either.
## `policyVersionOf(opMediaQualification)` derives the media version from the
## operation, and the guard enforces the derived version at every boundary,
## so an intent that names the wrong policy is refused at the first boundary
## and never reaches an acquisition.
##
## ## What the media policy authorises
##
## Nothing but the qualification itself. It authorises **no** write, no
## discard, no format, no firmware update and no pool operation, and it
## produces **media evidence only**. It never implies that the disk is
## unowned, that it is approved for pool creation, or that it may be brought
## into service.
##
## ## The isolation requirement
##
## The kernel's exclusive claim excludes the device's other users **while
## the descriptor is held**; the admission reservation coordinates **this
## programme's own invocations** and nothing else. Neither of them excludes a
## consumer that never opens the device.
##
## So where the exclusion could not be established, the policy does not
## proceed: it returns the **precise isolated-laboratory requirement** that
## has to be true for the qualification to be performed. The requirement is
## stated, never assumed.

import std/strutils

from ironkeeper/storage/ownership.types import Decision, decisionName
from ironkeeper/storage/ownership.providers import providerName, outcomeName
from ironkeeper/storage/ownership.reconcile import OwnershipReport, coverageName,
  SourceCoverage, covComplete
from ironkeeper/storage/safety.policy import MediaQualificationPolicyVersion

type
  MediaRequirementKind* = enum
    ## The requirements the media policy states.
    mrStablePhysicalIdentity
      ## The authoritative persistent identity of the subject - the world-wide
      ## name or the serial - must be observed, and it must agree with the
      ## operator's authorized selection.
      ##
      ## A medium without an authoritative identity cannot be qualified: the
      ## evidence would be about an object nobody can name.
    mrOperatorMaintenanceAuthority
      ## A valid maintenance window over **this** device, **this**
      ## registration and **this** operation, read from the host at the moment
      ## of the decision.
      ##
      ## The declaration is read by the guard; it is never supplied by a
      ## caller, and an expired window authorises nothing.
    mrVerifiedReadOnlyDescriptor
      ## The descriptor must be verified against the device number, the
      ## registration and the geometry, through the same guard.
      ##
      ## A descriptor that was not verified names an object the policy never
      ## examined.
    mrAppropriateReservation
      ## The whole-disk admission reservation must be held and bound to the
      ## observed registration.
      ##
      ## The reservation coordinates this programme's own invocations. A
      ## device that has taken over the number of another one is not covered
      ## by a reservation taken for the other one.
    mrNoKnownActiveConflict
      ## Any **positive** blocker refuses the qualification: an active swap
      ## area, an active ZFS membership, an active filesystem or
      ## device-mapper relationship, an observed raw consumer.
      ##
      ## A **known** conflict is refused. A conflict that is merely
      ## unresolved is a different matter, and is governed by the isolation
      ## requirement below.
    mrOperationalIsolation
      ## Where a consumer could not be excluded, the qualification requires an
      ## **isolated laboratory**: a host on which the medium is not reachable
      ## by any other party.
      ##
      ## This is the requirement the kernel's exclusive claim and the
      ## admission reservation do **not** satisfy on their own.
    mrResidualFindingsPreserved
      ## Every residual finding, every positive signature and every coverage
      ## uncertainty must be carried into the media evidence unchanged.
      ##
      ## A finding that was dropped on the way to the document is a finding
      ## the operator never received.

  MediaRequirement* = object
    ## One requirement of the media policy and the answer to it.
    kind*: MediaRequirementKind
      ## The requirement.
    satisfied*: bool
      ## True when the requirement holds.
    reason*: string
      ## Why the requirement does not hold, when it does not.

  MediaPolicyReport* = object
    ## The outcome of one media-policy evaluation.
    decision*: Decision
      ## The decision of the evaluation.
    requirements*: seq[MediaRequirement]
      ## Every requirement of the policy and the answer to it.
    reasons*: seq[string]
      ## Why the qualification was refused.
    blockers*: seq[string]
      ## The positive blockers that were established.
    coverage*: seq[SourceCoverage]
      ## The coverage of every ownership source, with the uncertainty kept.
    findings*: seq[string]
      ## The residual findings, preserved unchanged.
    isolationRequirement*: string
      ## The precise isolated-laboratory requirement, when the exclusion could
      ## not be established. Empty when it was established or not needed.
    policyVersion*: string
      ## The policy the decision was judged against.

  MediaAccessDomainKind* = enum
    ## Which form of the access-domain requirement was established.
    madManagedHost
      ## The **managed host** is the access domain: the device-scoped
      ## conditions of the managed-host trust model hold for the selected
      ## device, so the host itself is an acceptable domain even though it
      ## serves other work.
    madIsolatedAccessDomain
      ## The stronger **isolated access domain** was established: the device
      ## is not reachable by any other party at all.
    madUnestablished
      ## Neither form was established, so the qualification does not proceed.

  MediaAccessDomain* = object
    ## The access domain a media qualification is judged in.
    ##
    ## The domain is **device-scoped**: what has to be true is that the
    ## **selected physical device** is not reachable by another party through
    ## its storage-access domain. It is not a statement about the whole host,
    ## and a host that serves other work is not disqualified by that fact
    ## alone.
    kind*: MediaAccessDomainKind
      ## Which form was established.
    reasons*: seq[string]
      ## Why the domain was not established, when it was not.
    uncertainty*: seq[string]
      ## The uncertainty that was **preserved** rather than converted into a
      ## pass or into an impossible gate: the incompleteness of the sources
      ## that observe *consumers* rather than *assignments*. A point-in-time
      ## enumeration of descriptors never establishes a universal absence, and
      ## the residual uncertainty it leaves is carried into the media evidence.

const
  MediaPolicyVersion* = "irk-media-qualification-policy-1"
    ## The identity of the media-qualification policy.
    ##
    ## The version is part of every media document, exactly as the
    ## storage-operation version is part of every preflight document: a
    ## decision can never be read against a policy that it was not judged
    ## against.
    ##
    ## This is the **same** version the operation vocabulary names in
    ## `safety/policy.nim`. There is one media policy, and it has one
    ## version: a second constant with the same value would be two
    ## declarations that could drift apart, and a document that named one
    ## while the guard enforced the other would claim a policy it was never
    ## judged against.
    ##
    ## The single source of truth is `policy.nim`, which owns the operation
    ## vocabulary and therefore owns the version each operation selects. This
    ## module owns the **rules** that version names. `safety/policy.nim` and
    ## this module agree by construction, and the check below states it.

  IsolatedLaboratoryRequirement* =
    "the medium must be attached to a host that is not shared with any other " &
    "workload, a laboratory host whose storage fabric serves this " &
    "qualification and nothing else; the medium must not be exported over " &
    "the network (iSCSI, Fibre Channel, NFS) and must not be visible to any " &
    "other hypervisor or container runtime; no other process, service or " &
    "virtual machine on that host may hold the device, and none may acquire " &
    "it while the qualification runs"
    ## The precise isolated-laboratory requirement.
    ##
    ## This is what the exclusion mechanisms this build has do **not**
    ## establish on their own: the kernel's exclusive claim excludes the
    ## device's other users while the descriptor is held, and the admission
    ## reservation coordinates this programme's own invocations. They exclude
    ## nothing else.

  IsolatedAccessDomainRequirement* =
    "the selected device must not be reachable by any other party through its " &
    "storage-access domain: the device must not be attached to a host that is " &
    "shared with another workload, must not be exported over the network " &
    "(iSCSI, Fibre Channel, NFS), and must not be visible to any other " &
    "hypervisor or container runtime; no other process, service or virtual " &
    "machine may hold the device, and none may acquire it while the " &
    "qualification runs"
    ## The stronger form of the access-domain requirement.
    ##
    ## It is required when the managed-host conditions cannot be established
    ## for the selected device. Its scope is still the **device and its
    ## storage-access domain**: what it adds is that the domain must not be
    ## shared at all, because the distributed trust assumptions of the managed
    ## host are not available.

proc mediaPolicyVersionAgrees*(): bool =
  ## Whether the two declarations of the media-policy version agree.
  ##
  ## The version is declared in the operation vocabulary (`policy.nim`, which
  ## owns the selection) and here (which owns the rules). The two must be one
  ## version: a document that named one while the guard enforced the other
  ## would claim a policy it was never judged against.
  ##
  ## The check is a **static** one over the two constants, and it is cheap
  ## enough to be evaluated wherever the policy is used.
  MediaPolicyVersion == MediaQualificationPolicyVersion

proc isAssignmentSource(name: string): bool =
  ## Whether one ownership source records an **assignment** of the device to a
  ## party, rather than a **consumer** that happens to be holding it.
  ##
  ## The distinction is what the device-scoped isolation requirement rests on.
  ## An assignment source names a way the device can be *owned* by another
  ## party - a graph relationship, a mount, a swap area, a pool membership, a
  ## device-mapper mapping - and its incompleteness leaves the ownership
  ## question open, so the managed-host form of the requirement is not
  ## established. A consumer source is a point-in-time inventory of
  ## descriptors, and its incompleteness is *preserved uncertainty*: no
  ## enumeration of descriptors establishes a universal absence, and the
  ## policy does not pretend otherwise.
  for marker in ["block", "mount", "swap", "zfs", "md_", "device_mapper",
                 "dm_", "lvm"]:
    if name.startsWith(marker) or name.contains(marker):
      return true
  false

proc managedHostDomain*(ownership: OwnershipReport,
                        operatorAuthorized: bool,
                        descriptorHeld: bool,
                        reservationHeld: bool,
                        deviceCoordinationHeld: bool): MediaAccessDomain =
  ## Derive the access domain from what was **established** about the selected
  ## device.
  ##
  ## The derivation is a pure function of the sealed ownership evidence and of
  ## the facts the guard established at its own boundaries. It observes
  ## nothing.
  ##
  ## ## The managed-host conditions
  ##
  ## The managed host is an acceptable domain only when every condition of the
  ## managed-host trust model holds for **this device**:
  ##
  ##   * an explicit operator authorization covers the device, its
  ##     registration, the operation and its interval (`operatorAuthorized`);
  ##   * no known active conflict: the evidence carries no positive blocker;
  ##   * a verified read-only descriptor and a whole-disk reservation are held
  ##     (`descriptorHeld`, `reservationHeld`);
  ##   * the device-specific maintenance coordination is established
  ##     (`deviceCoordinationHeld`);
  ##   * every source that records an **assignment** of the device covered its
  ##     obligation completely, so "no other party holds it" is not an
  ##     unanswered question.
  ##
  ## Any failure of these moves the requirement to the stronger isolated
  ## access domain - the domain is **not** silently widened to the whole host,
  ## and it is not silently narrowed to a pass.
  ##
  ## The incompleteness of the sources that record **consumers** is not one of
  ## the conditions: a process inventory can never prove a universal absence.
  ## It is returned as `uncertainty` and preserved in the media evidence.
  result.kind = madManagedHost
  result.reasons = @[]
  result.uncertainty = @[]

  if not operatorAuthorized:
    result.kind = madUnestablished
    result.reasons.add "no explicit operator authorization covers this device, " &
      "its current registration, this operation and its time interval"
  if ownership.blockers.len > 0:
    result.kind = madUnestablished
    for blocker in ownership.blockers:
      result.reasons.add "a conflicting assignment holds the selected device: " &
        blocker
  if not descriptorHeld:
    result.kind = madUnestablished
    result.reasons.add "no verified read-only descriptor of the selected device " &
      "is held"
  if not reservationHeld:
    result.kind = madUnestablished
    result.reasons.add "no whole-disk admission reservation bound to the " &
      "observed registration is held"
  if not deviceCoordinationHeld:
    result.kind = madUnestablished
    result.reasons.add "the device-specific maintenance coordination is not " &
      "established"

  for entry in ownership.coverage:
    if entry.status == covComplete:
      continue
    let state = coverageName(entry.status) &
      (if entry.reason.len > 0: " - " & entry.reason else: "")
    if isAssignmentSource(entry.name):
      result.kind = madUnestablished
      result.reasons.add "the " & entry.name & " observation is " & state &
        ", so whether another party holds the selected device is an open question"
    else:
      result.uncertainty.add entry.name & ": " & state

proc requirementName*(kind: MediaRequirementKind): string =
  ## The stable wire name of one media requirement.
  case kind
  of mrStablePhysicalIdentity: "stable_physical_identity"
  of mrOperatorMaintenanceAuthority: "operator_maintenance_authority"
  of mrVerifiedReadOnlyDescriptor: "verified_read_only_descriptor"
  of mrAppropriateReservation: "appropriate_reservation"
  of mrNoKnownActiveConflict: "no_known_active_conflict"
  of mrOperationalIsolation: "operational_isolation"
  of mrResidualFindingsPreserved: "residual_findings_preserved"

proc requirementKindOfName*(name: string): MediaRequirementKind =
  ## The media requirement a wire name names.
  ##
  ## An unrecognised name is the **stable identity** requirement, which is
  ## the conservative direction: a requirement nobody can name is treated as
  ## the one that must be established most strictly.
  case name
  of "operator_maintenance_authority": mrOperatorMaintenanceAuthority
  of "verified_read_only_descriptor": mrVerifiedReadOnlyDescriptor
  of "appropriate_reservation": mrAppropriateReservation
  of "no_known_active_conflict": mrNoKnownActiveConflict
  of "operational_isolation": mrOperationalIsolation
  of "residual_findings_preserved": mrResidualFindingsPreserved
  else: mrStablePhysicalIdentity

proc evaluateMediaPolicy*(ownership: OwnershipReport,
                          identityAuthoritative: bool,
                          identityUsable: bool,
                          registrationMatched: bool,
                          maintenanceEstablished: bool,
                          descriptorVerified: bool,
                          reservationHeld: bool,
                          domain: MediaAccessDomain): MediaPolicyReport =
  ## Evaluate one media qualification against the media policy.
  ##
  ## The judgement is a **pure function** of its arguments: it observes
  ## nothing, opens nothing and decides nothing about the health of a device.
  ## Every input is what the guard established at its own boundaries.
  ##
  ## ## The decision
  ##
  ## The decision is one of `eligible`, `denied` or `indeterminate`. An
  ## indeterminate decision prevents the qualification exactly as a denial
  ## does: the operation does not run.
  ##
  ## `eligible` means that the requirements of the media policy hold at the
  ## evaluation boundary. It never means that the disk is unowned, that it is
  ## approved for pool creation, or that it may be brought into service.
  result.decision = dEligible
  result.requirements = @[]
  result.reasons = @[]
  result.blockers = ownership.blockers
  result.coverage = ownership.coverage
  result.findings = ownership.findings
  result.isolationRequirement = ""
  result.policyVersion = MediaPolicyVersion

  # The requirements are collected in a **local** sequence rather than
  # through the result variable: a nested procedure cannot capture the
  # result of the procedure it is nested in, and a capture of it would be
  # a capture of a variable whose lifetime is the caller's.
  var requirements: seq[MediaRequirement] = @[]
  var reasons: seq[string] = @[]
  var decision = dEligible

  proc state(kind: MediaRequirementKind, satisfied: bool, reason: string) =
    requirements.add MediaRequirement(kind: kind, satisfied: satisfied,
                                      reason: reason)

  # A decision **only ever escalates**. A denial established by one
  # requirement is not softened by a later requirement that happens to be
  # indeterminate, and an indeterminate finding is not softened by a later
  # eligible one. A policy that reported the *weakest* answer it saw would let
  # a positive blocker be published as a mere uncertainty, and the operator
  # would be told that nothing was known when something was.
  proc refuse(level: Decision, reason: string) =
    if decision == dDenied or level == dDenied:
      decision = dDenied
    elif decision == dIndeterminate or level == dIndeterminate:
      decision = dIndeterminate
    reasons.add reason

  # ---- the stable physical identity -----------------------------------------
  if not identityUsable:
    refuse(dDenied, "the identity of the subject is not usable")
    state(mrStablePhysicalIdentity, false,
          "the identity of the subject is not usable")
  elif not identityAuthoritative:
    refuse(dDenied, "the media qualification requires an authoritative " &
      "stable physical identity")
    state(mrStablePhysicalIdentity, false,
          "the persistent identity of the subject is not authoritative")
  elif not registrationMatched:
    refuse(dDenied, "the registration of the subject does not match the " &
      "identity the operator authorized")
    state(mrStablePhysicalIdentity, false,
          "the registration of the subject does not match the authorized identity")
  else:
    state(mrStablePhysicalIdentity, true, "")

  # ---- the operator maintenance authority ------------------------------------
  if not maintenanceEstablished:
    refuse(dIndeterminate, "no valid operator maintenance authority covers this " &
      "device, this registration and this operation")
    state(mrOperatorMaintenanceAuthority, false,
          "the operator maintenance authority was not established")
  else:
    state(mrOperatorMaintenanceAuthority, true, "")

  # ---- the verified read-only descriptor and the reservation -----------------
  if not descriptorVerified:
    refuse(dIndeterminate, "the read-only descriptor of the subject was not " &
      "verified against the device number, the registration and the geometry")
    state(mrVerifiedReadOnlyDescriptor, false,
          "the read-only descriptor was not verified")
  else:
    state(mrVerifiedReadOnlyDescriptor, true, "")
  if not reservationHeld:
    refuse(dIndeterminate, "no whole-disk admission reservation is held for " &
      "the subject, so another invocation of this programme could work against it")
    state(mrAppropriateReservation, false,
          "no whole-disk admission reservation is held")
  else:
    state(mrAppropriateReservation, true, "")

  # ---- the known active conflict ---------------------------------------------
  #
  # A **positive** blocker is a known conflict, and it refuses the
  # qualification. Every blocker is retained, whatever else the evaluation
  # found.
  if ownership.blockers.len > 0:
    for blocker in ownership.blockers:
      refuse(dDenied, blocker)
    state(mrNoKnownActiveConflict, false,
          "the subject carries a known active conflict")
  else:
    state(mrNoKnownActiveConflict, true, "")

  # ---- the operational isolation ----------------------------------------------
  #
  # The access domain is **device-scoped**: what has to be established is that
  # the selected physical device is not reachable by another party through its
  # storage-access domain. Where neither form of the requirement holds, the
  # qualification does not proceed and the precise requirement is returned.
  #
  # A **missing** isolation must never retain an eligible decision: the domain
  # answer is what makes the decision eligible, so an unestablished domain
  # turns an eligible decision into an indeterminate one.
  case domain.kind
  of madManagedHost:
    state(mrOperationalIsolation, true, "")
  of madIsolatedAccessDomain:
    state(mrOperationalIsolation, true, "")
  of madUnestablished:
    refuse(dIndeterminate,
      "the exclusion of a concurrent consumer of the selected device could " &
        "not be established in this access domain" &
        (if domain.reasons.len > 0: ": " & domain.reasons.join("; ") else: "") &
        ", so the qualification requires " & IsolatedAccessDomainRequirement)
    result.isolationRequirement = IsolatedAccessDomainRequirement
    state(mrOperationalIsolation, false,
          "neither the managed host nor a stronger isolated access domain was " &
            "established for the selected device")

  # ---- the residual findings --------------------------------------------------
  #
  # The findings are **preserved**, not filtered. A finding that was dropped on
  # the way to the document is a finding the operator never received, and the
  # media evidence exists to carry it.
  #
  # The uncertainty the access domain left is a finding too: a consumer
  # inventory that could not cover its whole scope is not a pass, and it is not
  # an absence either. It is carried into the evidence unchanged.
  for entry in domain.uncertainty:
    result.findings.add "access-domain uncertainty: " & entry
  state(mrResidualFindingsPreserved, true, "")

  # The collected requirements, reasons and decision become the report's here,
  # at the end of the evaluation: the sequence was built by the nested helper,
  # and it is published as part of the report the caller receives.
  result.requirements = requirements
  result.reasons = reasons
  result.decision = decision

proc mediaPolicySummary*(report: MediaPolicyReport): string =
  ## The one-line summary of a media-policy evaluation.
  ##
  ## The summary names the decision and the policy it was made under. It never
  ## says that the disk is unowned or approved for anything.
  "media qualification " & decisionName(report.decision) & " under " &
    report.policyVersion

proc mediaPolicyRequirements*(report: MediaPolicyReport): seq[string] =
  ## The requirements of the media policy and the answer to each.
  ##
  ## The list is the **policy** stated in full, with the answer to every
  ## requirement - including the ones that hold. A reader of a media document
  ## sees what the policy required, not only what it refused.
  result = @[]
  for requirement in report.requirements:
    result.add requirementName(requirement.kind) & ": " &
      (if requirement.satisfied: "satisfied"
       else: "not satisfied - " & requirement.reason)

proc mediaPolicyProviders*(ownership: OwnershipReport): seq[string] =
  ## The outcome of every ownership provider, for the media document.
  ##
  ## The outcome is the provider's own, and the **reason** is carried with
  ## it: an obligation nobody could answer stays visible as an obligation
  ## nobody answered.
  result = @[]
  for provider in ownership.providers:
    result.add providerName(provider.provider) & ": " & outcomeName(provider.outcome) &
      (if provider.reason.len > 0: " - " & provider.reason else: "")

proc mediaPolicyCoverage*(ownership: OwnershipReport): seq[string] =
  ## The coverage of every ownership source, with the uncertainty preserved.
  result = @[]
  for entry in ownership.coverage:
    result.add entry.name & ": " & coverageName(entry.status) &
      (if entry.reason.len > 0: " - " & entry.reason else: "")
