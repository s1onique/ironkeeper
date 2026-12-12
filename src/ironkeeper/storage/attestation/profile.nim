## The deterministic surface-attestation profile and the device verdicts.
##
## This module owns the **vocabulary** of the attestation: the closed set
## of device verdicts and the deterministic profile that decides which
## observations are mandatory for one attestation.
##
## ## The verdicts are closed
##
## A device receives exactly one of six verdicts. There is no verdict
## for "everything was fine" and no verdict that says a disk is
## permanently healthy: a verdict describes what **this** attestation
## established about **this** device, under **this** policy version.
##
## | Verdict            | Meaning                                                   |
## |--------------------|-----------------------------------------------------------|
## | `SURFACE_ATTESTED` | Every mandatory observation was obtained and the whole surface was read. |
## | `CONDITIONAL`      | The surface was read, but a mandatory observation is unqualified, unavailable or deteriorated. |
## | `REJECTED`         | The device presented a positive contradiction: a counter that grew, a failing health status, a read error. |
## | `INCOMPLETE`       | The attestation could not obtain the evidence it needs. |
## | `CANCELLED`        | The operation was cancelled or its authority was revoked. |
## | `REFUSED`          | The guard refused the operation; no data was read. |
##
## ## The unknown stays unknown
##
## An observation that was not obtained is **not** a zero. The profile
## distinguishes a **mandatory** observation that is missing from one
## that is merely optional, and a missing mandatory observation never
## yields an unconditional verdict.

import std/[strutils]

type
  DeviceVerdict* = enum
    ## The closed vocabulary of device verdicts.
    dvSurfaceAttested
      ## The whole surface was read and every mandatory observation was
      ## obtained and none of them deteriorated.
    dvConditional
      ## The surface was read, but a mandatory observation is
      ## unavailable, unqualified or deteriorated.
    dvRejected
      ## A positive contradiction was established: a counter that grew
      ## during the attestation, a failing device-reported health status,
      ## or a read error on the surface.
    dvIncomplete
      ## The attestation could not obtain the evidence it requires.
    dvCancelled
      ## The operation was cancelled, or the authority under which it
      ## ran was revoked while it ran.
    dvRefused
      ## The guard refused the operation. No byte of the surface was
      ## read.

  VerdictReason* = object
    ## One reason that belongs to a verdict.
    code*: string
      ## The stable code of the reason.
    detail*: string
      ## The human-readable detail of the reason.

const
  SasUsedProfile* = "sas-used-v1"
    ## The deterministic surface-attestation profile of a used SAS disk.
    ##
    ## The profile is **deterministic**: the same observations always
    ## produce the same verdict, and the verdict never depends on the
    ## order in which the observations were collected.
  AttestationReceiptSchemaVersion* = 1
    ## The version of the per-device attestation receipt.

  HealthObservation* = "device_reported_health"
    ## The mandatory device-reported health observation.
  GrownDefectObservation* = "scsi.grown_defect_count"
    ## The mandatory grown defect count.
  PendingDefectObservation* = "scsi.pending_defect_count"
    ## The mandatory pending defect count.
  NonMediumErrorObservation* = "scsi.non_medium_errors"
    ## The mandatory non-medium error count.
  ReadUncorrectedObservation* = "scsi.read_uncorrected"
    ## The mandatory uncorrected read error count.
  VerifyUncorrectedObservation* = "scsi.verify_uncorrected"
    ## The mandatory uncorrected verify error count.
  TemperatureObservation* = "scsi.temperature_current"
    ## The mandatory current temperature.
  TemperatureTripObservation* = "scsi.temperature_trip"
    ## The trip temperature the device itself reports.
    ##
    ## The device states the temperature at which it considers itself to
    ## be out of specification. This is the **device's own** limit, and it
    ## is not a policy: a device that reports no trip temperature has no
    ## approved limit of its own to be compared against.
  ApprovedTemperatureLimitCelsius* = "60"
    ## The approved upper limit of the current temperature, in celsius.
    ##
    ## The limit is the **device's own trip temperature** less the margin
    ## the profile allows, and it is stated here together with its
    ## provenance. The candidate reports a trip temperature of 65 celsius,
    ## and the profile approves a current temperature of at most 60
    ## celsius: five degrees below the point at which the device itself
    ## considers itself to be out of specification.
    ##
    ## The limit is **not** invented at the point of the evaluation: it
    ## is a constant of the profile, it is published with the receipt,
    ## and the provenance of the limit is published with it. A limit that
    ## had no provenance would be an arbitrary number, and an arbitrary
    ## number is not a policy.
  ApprovedTemperatureProvenance* =
    "scsi.temperature_trip (the device's own trip temperature, 65 celsius) " &
    "less the five-degree margin of the sas-used-v1 profile"

proc verdictName*(verdict: DeviceVerdict): string =
  ## The stable wire name of a device verdict.
  case verdict
  of dvSurfaceAttested: "SURFACE_ATTESTED"
  of dvConditional: "CONDITIONAL"
  of dvRejected: "REJECTED"
  of dvIncomplete: "INCOMPLETE"
  of dvCancelled: "CANCELLED"
  of dvRefused: "REFUSED"

proc parseVerdict*(text: string): tuple[ok: bool, verdict: DeviceVerdict] =
  ## Parse the wire name of a device verdict.
  result.ok = false
  result.verdict = dvIncomplete
  for verdict in DeviceVerdict:
    if verdictName(verdict) == text:
      result.ok = true
      result.verdict = verdict
      return

type
  ObservationKind* = enum
    ## What an observation of the profile **is**.
    ##
    ## The kind decides how two observations of the quantity relate to
    ## one another. Treating a categorical state as a number, or a
    ## temperature as a counter, is what makes an evaluator invent a
    ## delta that the device never reported.
    okCategorical
      ## A **categorical state**: the device reports a state, not a
      ## quantity. The states are compared as states, never parsed as
      ## integers.
    okMonotonicCounter
      ## A **monotonic counter**: the quantity only grows, or the device
      ## reset it. A decrease is a reset, never an improvement.
    okGauge
      ## A **gauge**: the quantity moves in both directions and its
      ## movement is not itself a deterioration. A temperature that
      ## rises within the approved range is not a counter that grew.
    okPendingDefectGauge
      ## A **pending-defect gauge**: the quantity is not monotonic in
      ## the strict sense - a device may clear a pending defect - but a
      ## **positive** value is a positive contradiction on its own.

  MandatoryObservation* = object
    ## One observation the profile requires.
    name*: string
      ## The stable name of the observation.
    unit*: string
      ## The unit of the value.
    monotonic*: bool
      ## True when a **decrease** of the counter is itself a
      ## contradiction rather than an improvement.
      ##
      ## A counter that can be reset by the device - or that the device
      ## reports inconsistently across two acquisitions - must never be
      ## presented as a zero delta. It is incomparable, and an
      ## incomparable observation is not a zero.
    kind*: ObservationKind
      ## What the observation is. The kind decides how two observations
      ## of the quantity relate to one another.
    upperLimit*: string
      ## The approved upper limit of a gauge, as an exact decimal.
      ##
      ## The limit is **empty** for an observation that has none. A limit
      ## is never invented: it is either stated by the profile with its
      ## provenance, or the gauge is compared without one.
    limitProvenance*: string
      ## Where the approved limit comes from.
      ##
      ## A threshold without a provenance is an arbitrary number, and an
      ## arbitrary number is not a policy. The provenance names the
      ## observation the limit was derived from.

  ProfileObservationSet* = object
    ## The mandatory observations of one profile.
    profile*: string
      ## The name of the profile.
    version*: string
      ## The version of the profile.
    required*: seq[MandatoryObservation]
      ## The observations the profile requires.
    sasPhyCounterSuffixes*: seq[string]
      ## The name suffixes of the SAS PHY counters, when the device
      ## reports them. The counters are **optional**: a device without
      ## them is not thereby un-attested, but a device that reports a
      ## counter which grew is a contradiction.

proc sasUsedV1*(): ProfileObservationSet =
  ## The deterministic `sas-used-v1` profile.
  ##
  ## The profile requires the observations that decide whether a used
  ## SAS disk is fit for continued service: its device-reported health,
  ## its grown defect count, its pending defect count, its non-medium
  ## error count, its uncorrected read and verify error counts and its
  ## current temperature. The SAS transport counters are compared when
  ## the device reports them and are not required.
  ##
  ## ## The kinds of the observations
  ##
  ## The observations are not all the same kind of quantity, and the
  ## evaluator treats them differently:
  ##
  ##   * the device-reported health is a **categorical state**. It is
  ##     compared as a state and never parsed as an integer;
  ##   * the grown defect count, the non-medium error count and the two
  ##     uncorrected error counts are **monotonic counters**;
  ##   * the pending defect count is a **gauge** whose positive value is
  ##     itself a contradiction;
  ##   * the current temperature is a **gauge**: it moves in both
  ##     directions, and a movement inside the approved range is not a
  ##     counter that grew.
  result.profile = SasUsedProfile
  result.version = "1"
  result.required = @[
    MandatoryObservation(name: HealthObservation, unit: "state",
                         monotonic: false, kind: okCategorical),
    MandatoryObservation(name: GrownDefectObservation, unit: "defects",
                         monotonic: true, kind: okMonotonicCounter),
    MandatoryObservation(name: PendingDefectObservation, unit: "defects",
                         monotonic: true, kind: okPendingDefectGauge),
    MandatoryObservation(name: NonMediumErrorObservation, unit: "errors",
                         monotonic: true, kind: okMonotonicCounter),
    MandatoryObservation(name: ReadUncorrectedObservation, unit: "errors",
                         monotonic: true, kind: okMonotonicCounter),
    MandatoryObservation(name: VerifyUncorrectedObservation, unit: "errors",
                         monotonic: true, kind: okMonotonicCounter),
    MandatoryObservation(name: TemperatureObservation, unit: "celsius",
                         monotonic: false, kind: okGauge,
                         upperLimit: ApprovedTemperatureLimitCelsius,
                         limitProvenance: ApprovedTemperatureProvenance)
  ]
  result.sasPhyCounterSuffixes = @[".invalid_dword_count",
    ".running_disparity_error_count",
    ".loss_of_dword_synchronization_count",
    ".phy_reset_problem_count"]

proc profileByName*(name: string): tuple[ok: bool,
                                          profile: ProfileObservationSet] =
  ## The profile of the given name.
  result.ok = false
  result.profile = sasUsedV1()
  if name == SasUsedProfile:
    result.ok = true
    return
