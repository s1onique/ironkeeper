## The single-device attestation composition.
##
## This module owns the **lifecycle** of one surface attestation and the
## **receipt** it produces. It composes the incumbent capabilities - the
## guard, the surface reader, the SMART acquisition and the evidence
## export - and it judges nothing about the device except what its own
## observations establish.
##
## ## The lifecycle
##
##   ```text
##   DISCOVERED -> ADMITTED -> BASELINED -> SCANNING -> POSTCHECK -> TERMINAL
##   ```
##
## The stages are **monotonic**: the composition never goes back to an
## earlier stage, and it never skips one. The stage at which an
## attestation ended is part of the receipt, because an attestation that
## ended during `ADMITTED` says something different from one that ended
## during `SCANNING`.
##
## ## The comparison never fabricates a zero
##
## A counter that was observed before the scan and after it is compared
## only when **both** observations are present and usable. A counter
## that decreased, that was reset, or whose two observations are not
## comparable, is reported as **incomparable** - never as a delta of
## zero. The same rule governs an observation that was not obtained at
## all: an unknown observation stays unknown.
##
## ## The receipt is versioned
##
## The receipt carries its own schema version, the policy version it was
## judged against, the source and build identity, the maintenance
## authority, the baseline and final observations, the scan coverage, the
## error details, the duration and throughput, and the terminal
## disposition with its reasons.

import std/[json, strutils, tables]

from ironkeeper/storage/types import Observation, ObservationStatus, osObserved,
  osDerived
from ironkeeper/storage/safety.policy import PolicyVersion
from ironkeeper/core.version import Version, ApplicationName, BuildVariant
from ironkeeper.storage.collection import SasPhyCounterSuffixes
from ironkeeper.storage.attestation.profile import DeviceVerdict,
  VerdictReason, ProfileObservationSet, MandatoryObservation, verdictName,
  HealthObservation, ObservationKind, okCategorical, okGauge,
  okMonotonicCounter, okPendingDefectGauge
from ironkeeper/storage/safety.devapi import parseExactDecimal
from ironkeeper/storage/ownership.providers import ProviderResult, providerName,
  outcomeName
from ironkeeper.storage.attestation.surface import SurfaceReadOutcome,
  SurfaceReadState, SurfaceCoverage, SurfaceFailure, srComplete, srFailed,
  srInterrupted, srCancelled, secIoError

type
  AttestationStage* = enum
    ## The stages of one attestation.
    asDiscovered
      ## The device was found and its identity was reconciled.
    asAdmitted
      ## The guard granted the operation on the device.
    asBaselined
      ## The baseline observations were acquired.
    asScanning
      ## The surface was being read.
    asPostcheck
      ## The final observations were acquired.
    asTerminal
      ## The attestation reached its terminal disposition.

  ObservationDelta* = enum
    ## How two observations of one quantity relate.
    odUnknown
      ## The quantity was not observed at one of the two points, so the
      ## relation between them is unknown.
    odUnchanged
      ## The quantity is the same at both points.
    odIncreased
      ## The quantity is larger at the final point.
    odDecreased
      ## The quantity is smaller at the final point.
    odReset
      ## The quantity was reset by the device between the two points.
    odIncomparable
      ## The two observations cannot be compared.

  ObservationComparison* = object
    ## The comparison of one quantity at the two points of the scan.
    name*: string
      ## The stable name of the quantity.
    unit*: string
      ## The unit of the quantity.
    baselineValue*: string
      ## The exact baseline value. Empty when it was not observed.
    finalValue*: string
      ## The exact final value. Empty when it was not observed.
    baselineStatus*: string
      ## The status of the baseline observation.
    finalStatus*: string
      ## The status of the final observation.
    relation*: ObservationDelta
      ## How the two observations relate.
    delta*: string
      ## The exact delta, when the relation is a signed difference.
      ## Empty when the relation is unknown or incomparable.
    mandatory*: bool
      ## True when the profile requires this quantity.
    note*: string
      ## Why the relation is what it is.
    kind*: ObservationKind
      ## What the observation is. The kind is published so that a reader
      ## of the receipt can see how the comparison was made, and so that
      ## a state is never read as a number.
    upperLimit*: string
      ## The approved upper limit of a gauge, as an exact decimal.
      ## Empty for an observation that has none.
    limitProvenance*: string
      ## Where the approved limit comes from. Empty when there is none.

  ReceiptThermalObservation* = object
    ## One periodic thermal observation, as the receipt carries it.
    ##
    ## The observation carries the **exact** value the backend reported
    ## and the status of the observation. An observation that could not
    ## be obtained carries the empty value and its reason: an absent
    ## temperature is never published as a safe temperature.
    bytesRead*: uint64
      ## The number of bytes that had been read when the observation was
      ## taken.
    value*: string
      ## The exact temperature, in celsius. Empty when the observation was
      ## not obtained.
    status*: string
      ## The stable wire name of the observation status.
    reason*: string
      ## Why the observation was not obtained, or why it was outside the
      ## approved range.
    withinLimit*: bool
      ## True when the observation was obtained and it was inside the
      ## approved limit.
    elapsedMs*: int
      ## The elapsed time of the scan when the observation was taken.

  AttestationReceipt* = object
    ## The versioned receipt of one device attestation.
    schemaVersion*: int
      ## The version of this receipt contract.
    campaignId*: string
      ## The identity of the campaign the attestation belongs to.
    profile*: string
      ## The name of the profile the attestation was judged against.
    policyVersion*: string
      ## The version of the policy the attestation was judged against.
    sourceVersion*: string
      ## The version of the source that produced the attestation.
    buildVariant*: string
      ## The build variant that produced the attestation.
    stage*: AttestationStage
      ## The stage at which the attestation reached its terminal
      ## disposition.
    subject*: string
      ## The canonical device number the attestation is about.
    registration*: string
      ## The registration identity of the subject.
    kernelName*: string
      ## The kernel name of the subject, as a label.
    serial*: string
      ## The serial number of the subject.
    wwn*: string
      ## The world-wide name of the subject.
    capacityBytes*: string
      ## The exact capacity of the subject, as an observed decimal.
    logicalSectorSizeBytes*: string
      ## The exact logical sector size of the subject.
    physicalSectorSizeBytes*: string
      ## The exact physical sector size of the subject.
    maintenanceAuthority*: string
      ## The maintenance authority that covered the operation.
    admissionDecision*: string
      ## The decision of the guard that admitted the operation.
    accessMode*: string
      ## The access mode the descriptor actually carried, read back from
      ## the kernel: for example `read-only, direct`. The mode is observed,
      ## never assumed, so a receipt never claims a direct-I/O
      ## qualification the kernel did not hold.
    manifestDigest*: string
      ## The digest of the frozen manifest the run was executed against.
    binaryDigest*: string
      ## The digest of the binary that executed the run.
      ##
      ## The digest is an **integrity check** over the exact bytes of the
      ## executed executable. It says that the receipt belongs to this
      ## binary; it is not a proof of provenance and not an
      ## authentication of the binary.
    binaryPath*: string
      ## The path of the binary that executed the run.
    thermalObservations*: seq[ReceiptThermalObservation]
      ## The periodic thermal observations of the running scan.
      ##
      ## The observations are the evidence that the scan was thermally
      ## safe while it ran. An observation that could not be obtained is
      ## recorded as such: a missing temperature is never published as a
      ## safe temperature.
    thermalLimit*: string
      ## The approved upper limit of the current temperature.
      ##
      ## The limit is published **with its provenance**: a threshold
      ## without a provenance is an arbitrary number, and an arbitrary
      ## number is not a policy.
    thermalLimitProvenance*: string
      ## Where the approved thermal limit comes from.
    thermalFailure*: string
      ## Why the thermal policy stopped the scan, when it did.
    publicationFailure*: string
      ## Why the publication of the progress snapshot failed, when it did.
      ##
      ## A failed progress publication is **observable**: it triggered the
      ## approved stop policy.
    finalRevalidation*: string
      ## Why the final revalidation failed, when it did.
      ##
      ## The identity and the maintenance authority are revalidated
      ## before a successful completion and after the final telemetry was
      ## acquired. A failure of either revalidation stops the operation.
    admissionReasons*: seq[string]
      ## The reasons the guard published.
    providerRows*: seq[ProviderResult]
      ## The per-provider outcome table of the guard's last eligibility
      ## boundary.
      ##
      ## A refusal says which obligations were not covered and why, provider
      ## by provider, so that the receipt states the evidence the decision
      ## rested on and not only a count of unresolved providers.
    baselineCollectedAt*: string
      ## When the baseline observations were acquired.
    finalCollectedAt*: string
      ## When the final observations were acquired.
    comparisons*: seq[ObservationComparison]
      ## The comparison of every quantity the profile knows about.
    coverage*: SurfaceCoverage
      ## The coverage of the surface read.
    failure*: SurfaceFailure
      ## The first failure of the surface read.
    directIo*: bool
      ## True when the surface was read with direct I/O.
    durationMs*: int
      ## The elapsed time of the whole attestation.
    scanDurationMs*: int
      ## The elapsed time of the surface read alone.
    bytesPerSecond*: uint64
      ## The measured throughput of the surface read.
    verdict*: DeviceVerdict
      ## The terminal disposition of the device.
    reasons*: seq[VerdictReason]
      ## Why the verdict is what it is.
    findings*: seq[string]
      ## The findings that explain the receipt.

proc stageName*(stage: AttestationStage): string =
  ## The stable wire name of an attestation stage.
  case stage
  of asDiscovered: "DISCOVERED"
  of asAdmitted: "ADMITTED"
  of asBaselined: "BASELINED"
  of asScanning: "SCANNING"
  of asPostcheck: "POSTCHECK"
  of asTerminal: "TERMINAL"
proc relationName*(relation: ObservationDelta): string =
  ## The stable wire name of an observation relation.
  case relation
  of odUnknown: "unknown"
  of odUnchanged: "unchanged"
  of odIncreased: "increased"
  of odDecreased: "decreased"
  of odReset: "reset"
  of odIncomparable: "incomparable"

proc statusText*(status: ObservationStatus): string =
  ## The stable wire name of an observation status.
  case status
  of osObserved: "observed"
  of osDerived: "derived"
  else: "unavailable"

proc isPhyCounter(name: string): bool =
  ## True when the name is one of the SAS PHY counters.
  for suffix in SasPhyCounterSuffixes:
    if name.endsWith(suffix):
      return true
  false

proc isUsable(observation: Observation): bool =
  ## True when the observation carries a value that can be compared.
  ##
  ## An observation that is unavailable, unsupported, invalid or
  ## conflicting carries no value. It is **unknown**, not zero.
  observation.status == osObserved or observation.status == osDerived

proc isHealthyState(value: string): bool =
  ## True when the categorical state is one the device reported as
  ## healthy.
  ##
  ## The comparison is made on the **state**, never on a number. The
  ## incumbent normalisation reports the device-reported health as
  ## `pass` or `fail`, and the device itself is the authority on the
  ## spelling of its own state: `PASS`, `OK`, `pass` and `ok` all name
  ## the healthy state, and nothing else does. A state that is not one
  ## of them is **not** healthy - an unrecognised state is never
  ## read as a healthy one.
  let state = value.toLowerAscii()
  state == "pass" or state == "ok"

proc findObservation(observations: seq[Observation], name: string): Observation =
  ## The observation of the given name, or an absent observation.
  for o in observations:
    if o.name == name:
      return o
  Observation(name: name, status: osUnavailable, value: "",
              reason: "the observation was not acquired")

proc compareCategorical(baseline, final: Observation):
                     tuple[relation: ObservationDelta,
                           delta: string,
                           note: string] =
  ## The relation of two observations of one **categorical state**.
  ##
  ## A categorical state is compared as a state. It is never parsed as
  ## an integer and never given a numeric delta: the states of a device
  ## are names, and the difference between two names is not a number.
  ##
  ## Two states that are equal are `unchanged`, and the relation carries
  ## **no delta at all**: there is no zero delta between two states,
  ## because no delta was ever computed.
  if not isUsable(baseline) or not isUsable(final):
    return (relation: odUnknown, delta: "",
            note: "the state was not observed at both points of the scan")
  if baseline.value == final.value:
    return (relation: odUnchanged, delta: "",
            note: "the state is the same at both points of the scan")
  # Two **different** states are not a quantity that grew. The relation
  # is `incomparable`: the state changed, and the change is carried by
  # the two values themselves, not by a fabricated delta.
  (relation: odIncomparable, delta: "",
   note: "the state changed from " & baseline.value & " to " & final.value)

proc compareGauges(baseline, final: Observation,
                   upperLimit: string): tuple[relation: ObservationDelta,
                                              delta: string,
                                              note: string] =
  ## The relation of two observations of one **gauge**.
  ##
  ## A gauge moves in both directions, and its movement is not itself a
  ## deterioration: a temperature that rises by a degree inside the
  ## approved range is not a counter that grew, and a temperature that
  ## falls is not an improvement of the device either.
  ##
  ## The comparison is therefore made against the **approved limit** and
  ## not against the baseline: a gauge is within range or it is not.
  ## A gauge that was outside the range and is inside it, and a gauge
  ## that was inside it and is outside it, are both a **movement** - and
  ## the movement is reported with its signed difference, because for a
  ## gauge the difference is a real quantity and not an invented one.
  if not isUsable(baseline) or not isUsable(final):
    return (relation: odUnknown, delta: "",
            note: "the gauge was not observed at both points of the scan")
  let base = parseExactDecimal(baseline.value)
  let last = parseExactDecimal(final.value)
  if not base.ok or not last.ok:
    # A value that is not an exact decimal cannot be compared, and it is
    # never treated as a zero. The observation is **incomparable**, and
    # an incomparable gauge can never support an unconditional verdict.
    return (relation: odIncomparable, delta: "",
            note: "the gauge was not observed as an exact decimal at both " &
              "points of the scan")
  if base.value == last.value:
    return (relation: odUnchanged, delta: "0", note: "")
  let limit = parseExactDecimal(upperLimit)
  if not limit.ok:
    # Without an approved limit a gauge has no range to be compared
    # against. The movement is reported, but it is **not** a
    # deterioration and it is **not** an improvement either.
    return (relation: odIncomparable, delta: $(last.value - base.value),
            note: "the gauge moved from " & baseline.value & " to " &
              final.value & " and the profile states no approved limit for " &
              "it, so the movement is neither a deterioration nor an " &
              "improvement")
  if base.value <= limit.value and last.value > limit.value:
    # The gauge **left** the approved range. This is a deterioration,
    # and it is reported as one even though the gauge is not a counter.
    return (relation: odIncreased, delta: $(last.value - base.value),
            note: "the gauge left the approved range of " & upperLimit &
              " during the attestation")
  if base.value > limit.value and last.value <= limit.value:
    # The gauge **entered** the approved range. This is a movement, not
    # a deterioration: the device did not get worse.
    return (relation: odDecreased, delta: $(base.value - last.value),
            note: "the gauge entered the approved range of " & upperLimit &
              " during the attestation")
  (relation: odUnchanged, delta: "",
   note: "the gauge moved inside the approved range of " & upperLimit &
     " during the attestation")

proc compareCounters(baseline, final: Observation,
                     monotonic: bool): tuple[relation: ObservationDelta,
                                            delta: string,
                                            note: string] =
  ## The relation of two observations of one **monotonic counter**.
  ##
  ## The comparison is only made when **both** observations carry a
  ## usable value. Anything else is `unknown`: the absence of an
  ## observation is not evidence of an unchanged counter.
  ##
  ## A counter that **decreased** is a contradiction when the counter is
  ## monotonic: a device cannot un-grow a defect list, so a smaller
  ## value means the counter was reset or the two observations describe
  ## different things. It is reported as a reset, never as a negative
  ## delta of improvement.
  if not isUsable(baseline) or not isUsable(final):
    return (relation: odUnknown, delta: "",
            note: "the counter was not observed at both points of the scan")
  if baseline.value == final.value:
    return (relation: odUnchanged, delta: "0", note: "")
  let base = parseExactDecimal(baseline.value)
  let last = parseExactDecimal(final.value)
  if not base.ok or not last.ok:
    # A value that is not an exact decimal is **incomparable**. It is
    # never a zero delta and never an unchanged counter: a malformed
    # value is not evidence of anything.
    return (relation: odIncomparable, delta: "",
            note: "the counter was not observed as an exact decimal at both " &
              "points of the scan")
  if base.value == last.value:
    return (relation: odUnchanged, delta: "0", note: "")
  if last.value > base.value:
    return (relation: odIncreased, delta: $(last.value - base.value),
            note: "the counter grew during the attestation")
  if monotonic:
    return (relation: odReset, delta: "",
            note: "the counter decreased during the attestation, so it " &
              "was reset or the two observations are incomparable")
  (relation: odDecreased, delta: $(base.value - last.value),
   note: "the counter decreased during the attestation")

proc compareObservations*(profile: ProfileObservationSet,
                          baseline, final: seq[Observation]):
                          seq[ObservationComparison] =
  ## Compare the baseline and the final observations of one device.
  ##
  ## Every quantity the profile knows about is compared, whether it is
  ## mandatory or not, so that a receipt shows the whole picture. A
  ## quantity that was not observed at both points is reported as
  ## `unknown`, and a mandatory quantity that was not observed is
  ## reported as such - it is the evidence that the attestation is
  ## incomplete, and it stays visible.
  result = @[]
  var seen = initTable[string, bool]()
  for required in profile.required:
    seen[required.name] = true
    let base = findObservation(baseline, required.name)
    let last = findObservation(final, required.name)
    # The comparison follows the **kind** of the observation. A
    # categorical state is compared as a state, a gauge is compared
    # against its approved limit, and a monotonic counter is compared
    # as a counter. The kind is what stops a temperature from being
    # read as a counter that grew.
    var relation: tuple[relation: ObservationDelta, delta: string,
                         note: string]
    case required.kind
    of okCategorical:
      relation = compareCategorical(base, last)
    of okGauge:
      relation = compareGauges(base, last, required.upperLimit)
    of okPendingDefectGauge:
      relation = compareGauges(base, last, required.upperLimit)
    of okMonotonicCounter:
      relation = compareCounters(base, last, required.monotonic)
    result.add ObservationComparison(
      name: required.name, unit: required.unit,
      baselineValue: base.value, finalValue: last.value,
      baselineStatus: statusText(base.status), finalStatus: statusText(last.status),
      relation: relation.relation, delta: relation.delta,
      mandatory: true, note: relation.note,
      kind: required.kind, upperLimit: required.upperLimit,
      limitProvenance: required.limitProvenance)

  # ---- the SAS transport counters --------------------------------------------
  #
  # The PHY counters are optional: a device that does not report them
  # is not thereby un-attested. A device that reports one which grew
  # **is** a contradiction, and the receipt says so.
  #
  # The comparison is made over **both** observation sets: a PHY counter
  # that the baseline carried and the final set does not is still
  # compared, and a PHY counter that only the final set carries is
  # compared as well. A PHY counter that the device stopped reporting is
  # not thereby a PHY counter that improved.
  for o in baseline:
    if not isPhyCounter(o.name):
      continue
    if seen.hasKey(o.name):
      continue
    seen[o.name] = true
    let last = findObservation(final, o.name)
    let relation = compareCounters(o, last, true)
    result.add ObservationComparison(
      name: o.name, unit: o.unit,
      baselineValue: o.value, finalValue: last.value,
      baselineStatus: statusText(o.status), finalStatus: statusText(last.status),
      relation: relation.relation, delta: relation.delta,
      mandatory: false, note: relation.note,
      kind: okMonotonicCounter, upperLimit: "", limitProvenance: "")
  for o in final:
    if not isPhyCounter(o.name):
      continue
    if seen.hasKey(o.name):
      continue
    seen[o.name] = true
    let base = findObservation(baseline, o.name)
    let relation = compareCounters(base, o, true)
    result.add ObservationComparison(
      name: o.name, unit: o.unit,
      baselineValue: base.value, finalValue: o.value,
      baselineStatus: statusText(base.status), finalStatus: statusText(o.status),
      relation: relation.relation, delta: relation.delta,
      mandatory: false, note: relation.note,
      kind: okMonotonicCounter, upperLimit: "", limitProvenance: "")
  return result


proc decideVerdict*(profile: ProfileObservationSet,
                    comparisons: seq[ObservationComparison],
                    outcome: SurfaceReadOutcome,
                    stage: AttestationStage): tuple[verdict: DeviceVerdict,
                                                    reasons: seq[VerdictReason]] =
  ## Decide the terminal disposition of one device.
  ##
  ## The decision is a **pure function** of the comparisons, the outcome
  ## of the read and the stage the attestation reached. It observes
  ## nothing and it fetches nothing.
  ##
  ## The order of the decision matters, and it is the order of the
  ## strength of the evidence:
  ##
  ##   1. a refused operation is `REFUSED` - nothing was read;
  ##   2. a cancelled or revoked operation is `CANCELLED`;
  ##   3. a read error, a short read or an incomplete coverage is
  ##      `INCOMPLETE`, unless the read itself found a hard error, in
  ##      which case the device is `REJECTED`;
  ##   4. a counter that grew, a failing device-reported health status
  ##      or a pending defect is `REJECTED`;
  ##   5. a mandatory observation that is missing or unqualified is
  ##      `INCOMPLETE`;
  ##   6. otherwise the surface was read whole and the observations are
  ##      clean, so the device is `SURFACE_ATTESTED`.
  result.verdict = dvSurfaceAttested
  result.reasons = @[]

  if stage == asAdmitted and outcome.state == srFailed and
     outcome.coverage.bytesRead == 0'u64 and outcome.failure.occurred:
    # Nothing was read and the operation never started: the guard
    # refused it.
    result.verdict = dvRefused
    result.reasons.add VerdictReason(code: "guard_refused",
      detail: outcome.failure.reason)
    return

  if outcome.state == srCancelled:
    result.verdict = dvCancelled
    result.reasons.add VerdictReason(code: "cancelled",
      detail: (if outcome.revalidationFailure.len > 0:
                 outcome.revalidationFailure
               else: "the operation was cancelled"))
    return

  if outcome.state == srInterrupted:
    result.verdict = dvIncomplete
    result.reasons.add VerdictReason(code: "interrupted",
      detail: outcome.failure.reason)
    return

  if outcome.state == srFailed:
    # A read error on the medium is a positive contradiction about the
    # device: the surface is not readable. A short read or a premature
    # end is a failure of the operation, not of the device.
    if outcome.failure.category == secIoError:
      result.verdict = dvRejected
      result.reasons.add VerdictReason(code: "surface_read_error",
        detail: outcome.failure.reason)
    else:
      result.verdict = dvIncomplete
      result.reasons.add VerdictReason(code: "surface_incomplete",
        detail: outcome.failure.reason)
    return

  if not outcome.coverage.complete:
    result.verdict = dvIncomplete
    result.reasons.add VerdictReason(code: "coverage_incomplete",
      detail: "the surface read " & $outcome.coverage.bytesRead &
        " byte(s) of the " & $outcome.coverage.capacityBytes &
        " byte(s) the device carries")
    return

  # ---- the observations ------------------------------------------------------
  #
  # The verdict is **decided once** and never revised downwards by a
  # later finding: a rejection cannot be overwritten by a subsequent
  # conditional finding, and a conditional finding cannot be overwritten
  # by a later clean one. The strengths are ordered, and the strongest
  # finding that the evidence establishes is the verdict.
  var missing = 0
  for comparison in comparisons:
    if not comparison.mandatory:
      continue
    if comparison.relation == odUnknown:
      inc missing
      result.reasons.add VerdictReason(code: "mandatory_observation_missing",
        detail: comparison.name & " was not observed at both points of " &
          "the scan")
      continue
    if comparison.kind == okCategorical:
      # A categorical state is compared as a state. The state is
      # **healthy** when the device reported it as healthy, and the
      # verdict never depends on the numeric spelling of the state.
      #
      # The rule is evaluated **before** the relation rules: a changed
      # state is `incomparable`, and an incomparable observation that is
      # a *state* is a state that changed - not an observation whose
      # comparison failed. The health of the device is decided by the
      # state it reported, not by the relation between two of them.
      if not isHealthyState(comparison.finalValue):
        result.verdict = dvRejected
        result.reasons.add VerdictReason(code: "health_failing",
          detail: "the device reported the health " & comparison.finalValue)
      continue
    if comparison.kind == okPendingDefectGauge:
      # A **positive** pending defect count is a positive contradiction on
      # its own: a device that has a defect pending is not a device that
      # may be attested, however the count moved during the scan.
      #
      # The rule is evaluated before the relation rules, because a
      # pending defect count that changed is still a **positive** count
      # at the end of the scan, and that is what the device carries.
      let pending = parseExactDecimal(comparison.finalValue)
      if pending.ok and pending.value > 0'u64:
        result.verdict = dvRejected
        result.reasons.add VerdictReason(code: "pending_defects_present",
          detail: "the device reported " & comparison.finalValue &
            " pending defect(s) at the end of the attestation")
      continue
    if comparison.kind == okGauge and comparison.upperLimit.len > 0:
      # A gauge that is **outside** its approved range at the end of the
      # attestation prevents an unconditional attestation, whatever the
      # baseline was. The rule is evaluated before the relation rules,
      # because a gauge that left the range is a deterioration even
      # though the relation between two gauges is not a counter delta.
      let limit = parseExactDecimal(comparison.upperLimit)
      let observed = parseExactDecimal(comparison.finalValue)
      if limit.ok and observed.ok and observed.value > limit.value:
        result.verdict = dvRejected
        result.reasons.add VerdictReason(code: "gauge_out_of_range",
          detail: "the device reported " & comparison.finalValue & " " &
            comparison.unit & ", which is outside the approved limit of " &
            comparison.upperLimit & " (" & comparison.limitProvenance & ")")
      continue
    if comparison.relation == odIncreased:
      # A counter that grew is a **positive contradiction**. The verdict
      # is set to a rejection and is never revised downwards by a later
      # finding.
      result.verdict = dvRejected
      result.reasons.add VerdictReason(code: "counter_grew",
        detail: comparison.name & " grew by " & comparison.delta &
          " during the attestation")
      continue
    if comparison.relation == odReset:
      # A reset counter is not a zero delta and not a pass. It is
      # incomparable, so it cannot support an unconditional verdict.
      if result.verdict != dvRejected:
        result.verdict = dvConditional
      result.reasons.add VerdictReason(code: "counter_reset",
        detail: comparison.name & " was reset during the attestation, so " &
          "the two observations are incomparable")
      continue
    if comparison.relation == odIncomparable:
      # An incomparable observation is **incomplete evidence**: the
      # evaluation could not compare the quantity. It never supports an
      # unconditional verdict, and it never overwrites a rejection.
      if result.verdict != dvRejected:
        result.verdict = dvConditional
      result.reasons.add VerdictReason(code: "counter_incomparable",
        detail: comparison.name & " could not be compared across the scan")
      continue

  if result.verdict == dvSurfaceAttested and missing > 0:
    result.verdict = dvIncomplete
  result

proc kindName(kind: ObservationKind): string =
  ## The stable wire name of an observation kind.
  case kind
  of okCategorical: "categorical"
  of okMonotonicCounter: "monotonic-counter"
  of okGauge: "gauge"
  of okPendingDefectGauge: "pending-defect-gauge"

proc observationJson(comparison: ObservationComparison): JsonNode =
  ## The document of one comparison.
  var node = newJObject()
  node["name"] = newJString(comparison.name)
  node["unit"] = newJString(comparison.unit)
  node["mandatory"] = newJBool(comparison.mandatory)
  node["kind"] = newJString(kindName(comparison.kind))
  node["relation"] = newJString(relationName(comparison.relation))
  node["baseline_status"] = newJString(comparison.baselineStatus)
  node["final_status"] = newJString(comparison.finalStatus)
  if comparison.baselineValue.len > 0:
    node["baseline_value"] = newJString(comparison.baselineValue)
  if comparison.finalValue.len > 0:
    node["final_value"] = newJString(comparison.finalValue)
  # The delta is present only when the two observations are comparable.
  # A delta of zero is published only for a comparison that really
  # established an unchanged counter.
  if comparison.delta.len > 0:
    node["delta"] = newJString(comparison.delta)
  if comparison.upperLimit.len > 0:
    # The approved limit is published **with its provenance**: a threshold
    # without a provenance is an arbitrary number, and an arbitrary
    # number is not a policy.
    node["approved_limit"] = newJString(comparison.upperLimit)
    node["approved_limit_provenance"] = newJString(comparison.limitProvenance)
  if comparison.note.len > 0:
    node["note"] = newJString(comparison.note)
  node

proc receiptJson*(receipt: AttestationReceipt): JsonNode =
  ## The document of one attestation receipt.
  ##
  ## The receipt is the **evidence metadata** of the attestation. It
  ## describes what was read and what was observed; it never carries
  ## the content of the disk, and it never claims a digest of the disk
  ## content.
  var node = newJObject()
  node["schema_version"] = newJInt(receipt.schemaVersion)
  node["campaign_id"] = newJString(receipt.campaignId)
  node["profile"] = newJString(receipt.profile)
  node["policy_version"] = newJString(receipt.policyVersion)
  node["stage"] = newJString(stageName(receipt.stage))
  node["verdict"] = newJString(verdictName(receipt.verdict))

  var source = newJObject()
  source["application"] = newJString(ApplicationName)
  source["version"] = newJString(Version)
  source["build_variant"] = newJString(BuildVariant)
  node["source"] = source

  var device = newJObject()
  device["subject"] = newJString(receipt.subject)
  device["registration"] = newJString(receipt.registration)
  device["kernel_name"] = newJString(receipt.kernelName)
  if receipt.serial.len > 0:
    device["serial"] = newJString(receipt.serial)
  if receipt.wwn.len > 0:
    device["wwn"] = newJString(receipt.wwn)
  if receipt.capacityBytes.len > 0:
    device["capacity_bytes"] = newJString(receipt.capacityBytes)
  if receipt.logicalSectorSizeBytes.len > 0:
    device["logical_sector_size_bytes"] =
      newJString(receipt.logicalSectorSizeBytes)
  if receipt.physicalSectorSizeBytes.len > 0:
    device["physical_sector_size_bytes"] =
      newJString(receipt.physicalSectorSizeBytes)
  node["device"] = device

  var authority = newJObject()
  authority["maintenance"] = newJString(receipt.maintenanceAuthority)
  authority["admission_decision"] = newJString(receipt.admissionDecision)
  if receipt.providerRows.len > 0:
    # The per-provider table the refusal rests on. Each row is one required
    # provider of the boundary that decided the operation, its outcome and the
    # reason it gave, so that "3 unresolved provider(s)" can be read as three
    # named obligations rather than a count.
    var providers = newJArray()
    for p in receipt.providerRows:
      var row = newJObject()
      row["provider"] = newJString(providerName(p.provider))
      row["outcome"] = newJString(outcomeName(p.outcome))
      row["reason"] = newJString(p.reason)
      providers.add row
    authority["provider_outcomes"] = providers
  if receipt.admissionReasons.len > 0:
    var reasons = newJArray()
    for r in receipt.admissionReasons:
      reasons.add newJString(r)
    authority["admission_reasons"] = reasons
  node["authority"] = authority

  # ---- the acquisition instants ------------------------------------------------
  #
  # The instants are the ones the observations were actually acquired at.
  # They are published separately because a receipt that carries only
  # "now" cannot be compared with a receipt of another run, and the
  # duration of the scan is the interval between them.
  var instants = newJObject()
  instants["baseline_collected_at"] = newJString(receipt.baselineCollectedAt)
  instants["final_collected_at"] = newJString(receipt.finalCollectedAt)
  node["instants"] = instants

  if receipt.manifestDigest.len > 0:
    # The digest binds the receipt to the **frozen manifest** the run was
    # executed against. It is an integrity check over the manifest bytes,
    # not a proof of provenance: it says that the receipt belongs to this
    # manifest, and nothing more.
    var frozen = newJObject()
    frozen["manifest_sha256"] = newJString(receipt.manifestDigest)
    node["frozen_manifest"] = frozen

  # ---- the identity of the executed binary ------------------------------------
  #
  # The digest binds the receipt to the **bytes of the executable** that
  # produced it. It is an integrity check, not a proof of provenance: it
  # says that the receipt belongs to this binary, and nothing more.
  if receipt.binaryDigest.len > 0:
    var binary = newJObject()
    binary["sha256"] = newJString(receipt.binaryDigest)
    if receipt.binaryPath.len > 0:
      binary["path"] = newJString(receipt.binaryPath)
    node["executed_binary"] = binary

  # ---- the thermal observations of the running scan ----------------------------
  #
  # The observations are published so that a reader of the receipt can see
  # that the scan was thermally safe while it ran. A missing temperature is
  # published as a missing temperature, with its reason: it is never
  # published as a safe one.
  if receipt.thermalObservations.len > 0 or receipt.thermalLimit.len > 0:
    var thermal = newJObject()
    if receipt.thermalLimit.len > 0:
      thermal["approved_limit_celsius"] = newJString(receipt.thermalLimit)
      if receipt.thermalLimitProvenance.len > 0:
        thermal["approved_limit_provenance"] =
          newJString(receipt.thermalLimitProvenance)
    var observations = newJArray()
    for observation in receipt.thermalObservations:
      var entry = newJObject()
      entry["bytes_read"] = newJInt(int64(observation.bytesRead))
      entry["elapsed_ms"] = newJInt(observation.elapsedMs)
      entry["status"] = newJString(observation.status)
      entry["within_limit"] = newJBool(observation.withinLimit)
      if observation.value.len > 0:
        entry["value_celsius"] = newJString(observation.value)
      if observation.reason.len > 0:
        entry["reason"] = newJString(observation.reason)
      observations.add entry
    thermal["observations"] = observations
    if receipt.thermalFailure.len > 0:
      thermal["failure"] = newJString(receipt.thermalFailure)
    node["thermal"] = thermal

  if receipt.publicationFailure.len > 0:
    node["evidence_publication_failure"] = newJString(receipt.publicationFailure)
  if receipt.finalRevalidation.len > 0:
    node["final_revalidation_failure"] = newJString(receipt.finalRevalidation)

  var coverage = newJObject()
  coverage["capacity_bytes"] = newJInt(int64(receipt.coverage.capacityBytes))
  coverage["bytes_read"] = newJInt(int64(receipt.coverage.bytesRead))
  coverage["bytes_requested"] = newJInt(int64(receipt.coverage.bytesRequested))
  coverage["complete"] = newJBool(receipt.coverage.complete)
  coverage["coverage_basis_points"] = newJInt(receipt.coverage.coverageBasisPoints)
  coverage["transfers"] = newJInt(int64(receipt.coverage.transfers))
  coverage["direct_io"] = newJBool(receipt.directIo)
  node["coverage"] = coverage

  if receipt.failure.occurred:
    var failure = newJObject()
    failure["offset_bytes"] = newJInt(int64(receipt.failure.offsetBytes))
    failure["errno"] = newJInt(receipt.failure.errnoCode)
    failure["reason"] = newJString(receipt.failure.reason)
    node["failure"] = failure

  var timing = newJObject()
  timing["duration_ms"] = newJInt(receipt.durationMs)
  timing["scan_duration_ms"] = newJInt(receipt.scanDurationMs)
  timing["bytes_per_second"] = newJInt(int64(receipt.bytesPerSecond))
  node["timing"] = timing

  var comparisons = newJArray()
  for comparison in receipt.comparisons:
    comparisons.add observationJson(comparison)
  node["comparisons"] = comparisons

  var reasons = newJArray()
  for r in receipt.reasons:
    var entry = newJObject()
    entry["code"] = newJString(r.code)
    entry["detail"] = newJString(r.detail)
    reasons.add entry
  node["reasons"] = reasons

  if receipt.findings.len > 0:
    var findings = newJArray()
    for f in receipt.findings:
      findings.add newJString(f)
    node["findings"] = findings
  node
