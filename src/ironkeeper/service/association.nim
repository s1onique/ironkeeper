## Validated stable-identity association between a recorded operation and an
## observed device.
##
## The kernel device number (`major:minor`) and the kernel name (`sdb`) are
## **positions**, not identities. Either one can name a different physical
## disk after a replacement, a re-enumeration or a re-registration, so an
## operation is attributed to a device card only when a **stable** identity
## matches on both sides. A matching kernel number is never enough on its
## own, and the module says so instead of associating an operation with a
## disk it may never have touched.
##
## A registration (`diskseq`) is the incarnation, not the identity: the same
## disk receives a new registration when the kernel adds it again. A
## differing registration is therefore reported beside a confirmed
## association instead of being used to deny one.
##
## The module is pure. It observes nothing, reads no file and decides no
## verdict; it answers one question about two identities that were already
## published.

import std/strutils

type
  DeviceIdentity* = object
    ## One device identity, as one record states it.
    key*: string
      ## The canonical kernel device number, `major:minor`.
    kernelName*: string
    wwn*: string
      ## The world-wide name, the strongest identity a disk carries.
    serial*: string
      ## The unit serial number, the second stable identity.
    registration*: string
      ## The kernel registration (`diskseq`) of the incarnation, empty when
      ## the kernel published none.
    capacityBytes*: string
      ## The capacity the record states, as exact decimal text, empty when it
      ## states none. Capacity is a **consistency** attribute, not an
      ## identity: a stable world-wide name or unit serial still decides the
      ## association, and a differing capacity is surfaced beside a confirmed
      ## match rather than used to deny it.

  AssociationState* = enum
    asConfirmed = "identity_confirmed"
      ## A stable identity matches on both sides.
    asConflict = "identity_conflict"
      ## The kernel position matches, but the stable identity differs: the
      ## position now names a different disk.
    asUnavailable = "identity_unavailable"
      ## The kernel position matches, but no stable identity is stated on
      ## both sides, so the operation is **not** attributed to the device.
    asAmbiguous = "identity_ambiguous"
      ## More than one observed device matches the operation on a stable
      ## identity, so the evidence singles no card out.
    asNotObserved = "not_observed"
      ## The recorded identity matches no observed device.

  CapacityApplicability* = enum
    ## Whether an observation's recorded capacity still describes the device.
    ##
    ## The three states answer different questions and are never collapsed.
    ## The **absence of a mismatch** is not positive proof that the recorded
    ## capacity applies: two records that state no capacity cannot be compared
    ## at all, and a reader that treats that silence as an agreement presents
    ## an inapplicable observation as a current one.
    caConfirmedComparable = "confirmed_comparable"
      ## Both sides state a capacity and the capacities are the same.
    caConfirmedDiffering = "confirmed_differing"
      ## Both sides state a capacity and the capacities differ.
    caUnknown = "capacity_unknown"
      ## At least one side states no capacity, so applicability is unknown.

  RegistrationConsistency* = enum
    ## Whether the recorded registration is the one the device now reports.
    rcConsistent = "registration_consistent"
    rcChanged = "registration_changed"
    rcUnknown = "registration_unknown"
      ## At least one side states no registration.

  Association* = object
    ## The verdict of one comparison, with the reason it has that verdict.
    state*: AssociationState
    basis*: string
      ## `wwn` or `serial` when a stable identity was compared; empty
      ## otherwise. A confirmed association always names its basis.
    reason*: string
      ## Why the association has the state it has. Always stated.
    registrationNote*: string
      ## Empty, or the note that the same disk is registered under another
      ## registration than the one the operation recorded.
    capacityNote*: string
      ## Empty, or the note that the same stable identity now reports a
      ## different capacity than the record states. A capacity change is a
      ## consistency fact surfaced beside a confirmed association; it never
      ## denies a stable-identity match.
    capacity*: CapacityApplicability
      ## Whether the recorded capacity still describes the device. Published
      ## as its own three-valued fact, never inferred from an empty note.
    registration*: RegistrationConsistency
      ## Whether the recorded registration is the current one.

func stateName*(state: AssociationState): string =
  ## The stable wire name of an association state.
  $state

func confirmed*(association: Association): bool =
  ## True only for a confirmed association.
  ##
  ## Every caller that attributes an operation to a device goes through this
  ## predicate, so that a conflict or an unavailable identity cannot be
  ## read as a match.
  association.state == asConfirmed

func evidenceRank*(state: AssociationState): int =
  ## How much a non-confirmed comparison says about the recorded device.
  ##
  ## An ambiguity says that the observed inventory itself cannot single out
  ## one disk, which is the strongest reason not to attribute anything. A
  ## position that now names another disk says more than a position that
  ## cannot be compared at all, which says more than an absent device.
  case state
  of asAmbiguous: 3
  of asConflict: 2
  of asUnavailable: 1
  else: 0

func contradiction*(recorded, observed: DeviceIdentity): string =
  ## The contradiction a pair of stable identities states, or the empty
  ## string.
  ##
  ## A world-wide name that matches while **both** sides state a unit serial
  ## and those serials differ is not one disk under two names: at most one of
  ## the two identities describes this device, and the pair does not say
  ## which. Treating the matching world-wide name as enough would attribute
  ## the operation to a card the evidence never singled out, so the pair is
  ## reported as a conflict instead. An absent serial is not a differing
  ## serial: absence never contradicts.
  if recorded.wwn.len > 0 and observed.wwn.len > 0 and
     recorded.wwn == observed.wwn and recorded.serial.len > 0 and
     observed.serial.len > 0 and recorded.serial != observed.serial:
    return "the operation and the device state the same world-wide name " &
      recorded.wwn & " but different unit serials (" & recorded.serial &
      " and " & observed.serial & "), so the stable identity evidence " &
      "contradicts itself and the operation is not attributed to this device"
  ""

func registrationSentence(recorded, observed: DeviceIdentity): string =
  ## The note a differing registration deserves, or the empty string.
  if recorded.registration.len == 0 or observed.registration.len == 0 or
     recorded.registration == observed.registration:
    return ""
  "the disk is the same, but the kernel registered it again: the operation " &
    "was accepted under registration " & recorded.registration &
    " and the device now reports " & observed.registration

func capacitySentence(recorded, observed: DeviceIdentity): string =
  ## The note a differing capacity deserves beside a confirmed association, or
  ## the empty string. Capacity is a consistency attribute, so a difference is
  ## surfaced and never used to deny a stable-identity match; an unstated
  ## capacity is not a differing one.
  if recorded.capacityBytes.len == 0 or observed.capacityBytes.len == 0 or
     recorded.capacityBytes == observed.capacityBytes:
    return ""
  "the stable identity is the same, but the capacity changed: the operation " &
    "was recorded against " & recorded.capacityBytes & " bytes and the device " &
    "now reports " & observed.capacityBytes & " bytes, which is surfaced for " &
    "review and does not by itself reattribute or deny the association"

func registrationConsistency(recorded, observed: DeviceIdentity):
                             RegistrationConsistency =
  ## Whether the recorded registration is the current one, or unknown when
  ## either side states none. An absent registration on one side is not a
  ## changed one.
  if recorded.registration.len == 0 or observed.registration.len == 0:
    return rcUnknown
  if recorded.registration == observed.registration: rcConsistent else: rcChanged

func capacityApplicability(recorded, observed: DeviceIdentity):
                           CapacityApplicability =
  ## Whether the recorded capacity still describes the device.
  ##
  ## The three states are decided from the two stated capacities and nothing
  ## else. A side that states none yields `caUnknown`: the records cannot be
  ## compared, and silence is not agreement.
  if recorded.capacityBytes.len == 0 or observed.capacityBytes.len == 0:
    return caUnknown
  if recorded.capacityBytes == observed.capacityBytes:
    caConfirmedComparable
  else:
    caConfirmedDiffering

func identityOf(identity: DeviceIdentity, basis: string): string =
  ## The stable identity value a basis names, verbatim.
  if basis == "wwn":
    return identity.wwn
  identity.serial

func mismatchReason(recorded, observed: DeviceIdentity, basis: string,
                    samePosition: bool): string =
  ## Why a position-matched pair with differing stable identities is not one
  ## device.
  if samePosition:
    return "the kernel device number " & observed.key & " now names a " &
      "different disk: the operation was recorded against " &
      (if basis == "wwn": "wwn " else: "serial ") &
      identityOf(recorded, basis) & " and the device reports " &
      identityOf(observed, basis) & ", so the operation is not attributed " &
      "to this device"
  "no observed device carries " &
    (if basis == "wwn": "wwn " else: "serial ") & identityOf(recorded, basis)

func absentReason(recorded: DeviceIdentity): string =
  ## Why a recorded identity matches no observed device.
  var parts: seq[string] = @[]
  if recorded.wwn.len > 0:
    parts.add "wwn " & recorded.wwn
  if recorded.serial.len > 0:
    parts.add "serial " & recorded.serial
  if parts.len == 0:
    return "the operation recorded no stable identity and no observed " &
      "device matches it"
  "no observed device carries " & parts.join(", ")

func associate*(recorded, observed: DeviceIdentity): Association =
  ## Associate a recorded device identity with one observed card.
  ##
  ## The stable identity decides, in the order of its strength: the
  ## world-wide name first, the unit serial second. The kernel position only
  ## decides **how** a disagreement is reported - a position that names a
  ## different disk is a replacement, not a match.
  let samePosition = recorded.key.len > 0 and recorded.key == observed.key
  result = Association(state: asNotObserved, basis: "", reason: "",
                       registrationNote: "", capacity: caUnknown,
                       registration: rcUnknown)
  # The two consistency facts are decided from the same pair of identities as
  # the association, and are published beside whatever verdict it reaches: a
  # conflicted or unavailable association still states whether the two
  # records could be compared at all.
  result.capacity = capacityApplicability(recorded, observed)
  result.registration = registrationConsistency(recorded, observed)
  # Evidence that contradicts itself decides nothing: a matching world-wide
  # name beside two differing unit serials is a conflict, not a match.
  let contradictionText = contradiction(recorded, observed)
  if contradictionText.len > 0:
    result.state = asConflict
    result.basis = "wwn"
    result.reason = contradictionText
    return
  if recorded.wwn.len > 0 and observed.wwn.len > 0:
    result.basis = "wwn"
    if recorded.wwn == observed.wwn:
      result.state = asConfirmed
      result.reason = "the world-wide name of the operation and of the " &
        "device are the same"
      result.registrationNote = registrationSentence(recorded, observed)
      result.capacityNote = capacitySentence(recorded, observed)
      return
    if samePosition:
      result.state = asConflict
    result.reason = mismatchReason(recorded, observed, "wwn", samePosition)
    return
  if recorded.serial.len > 0 and observed.serial.len > 0:
    result.basis = "serial"
    if recorded.serial == observed.serial:
      result.state = asConfirmed
      result.reason = "the unit serial of the operation and of the device " &
        "are the same"
      result.registrationNote = registrationSentence(recorded, observed)
      result.capacityNote = capacitySentence(recorded, observed)
      return
    if samePosition:
      result.state = asConflict
    result.reason = mismatchReason(recorded, observed, "serial", samePosition)
    return
  # No stable identity is stated on both sides. The position is not one.
  if samePosition:
    result.state = asUnavailable
    result.reason = "the kernel device number " & observed.key & " matches, " &
      "but no stable identity is stated on both sides, so the operation is " &
      "not attributed to this device"
    return
  result.reason = absentReason(recorded)

type
  AssociationMatch* = object
    ## One observed device that confirmed the recorded identity, and the
    ## stable identity that confirmed it.
    index*: int
    basis*: string

  AssociationResolution* = object
    ## The association of one recorded operation across the whole observed
    ## inventory.
    ##
    ## A match is **unique** or it is not an attribution at all. Two cards
    ## that each confirm the same operation are reported as
    ## `identity_ambiguous`: giving the operation to the first of them would
    ## attribute it to a disk the evidence never singled out, and giving it to
    ## both would claim two disks for one read.
    unique*: bool
    deviceIndex*: int
      ## The device the verdict is about: the matched device when the match
      ## is unique, the device that produced the strongest non-confirmed
      ## evidence when nothing matched, and `-1` otherwise.
    matchIndices*: seq[int]
      ## Every device that confirmed the operation. More than one is an
      ## ambiguity, and every one of them is named in the reason.
    association*: Association

func ambiguityReason(recorded: DeviceIdentity,
                     observed: openArray[DeviceIdentity],
                     matches: seq[AssociationMatch]): string =
  ## Why more than one observed device cannot be told apart.
  var parts: seq[string] = @[]
  for match in matches:
    let device = observed[match.index]
    parts.add (if device.key.len > 0: "device " & device.key
               else: "an unnamed device") & " (" & match.basis & " " &
      identityOf(device, match.basis) & ")"
  "the stable identity of the operation (" &
    (if recorded.wwn.len > 0: "wwn " & recorded.wwn
     else: "serial " & recorded.serial) &
    ") matches more than one observed device: " & parts.join(", ") &
    ", so no single card is given the operation"

func countStableIdentity*(identities: openArray[DeviceIdentity],
                          basis, value: string): int =
  ## How many observed identities carry one stable identity value.
  ##
  ## This is the whole-inventory uniqueness authority a persistent selection
  ## identity rests on: a `wwn:` or `serial:` selection is published only when
  ## exactly one observed device carries that value, so two devices that report
  ## the same world-wide name can never receive the same selection identity. A
  ## caller that finds more than one publishes no persistent identity and the
  ## device stays inspectable by its transient key instead.
  if value.len == 0:
    return 0
  for identity in identities:
    let candidate = if basis == "wwn": identity.wwn else: identity.serial
    if candidate.len > 0 and candidate == value:
      inc result


func resolveAssociation*(recorded: DeviceIdentity,
                         observed: openArray[DeviceIdentity]):
                        AssociationResolution =
  ## Decide which observed device, if any, one recorded operation belongs to.
  ##
  ## Exactly one confirmed match is an attribution; more than one is an
  ## ambiguity that attributes nothing; none is the strongest non-confirmed
  ## comparison available, so that a surface can state why the operation is
  ## not on a card. The resolution is a pure function of the recorded
  ## identity and the observed inventory.
  var matches: seq[AssociationMatch] = @[]
  var best = Association(state: asNotObserved,
                         reason: "the passive inventory has observed no " &
                           "device to compare with this operation")
  var bestIndex = -1
  result = AssociationResolution(unique: false, deviceIndex: -1,
                                 matchIndices: @[], association: best)
  for index, candidate in observed:
    let association = associate(recorded, candidate)
    if association.confirmed:
      matches.add AssociationMatch(index: index, basis: association.basis)
    elif evidenceRank(association.state) > evidenceRank(best.state):
      best = association
      bestIndex = index
  if matches.len == 0:
    result.deviceIndex = bestIndex
    result.association = best
    return
  if matches.len == 1:
    result.unique = true
    result.deviceIndex = matches[0].index
    result.matchIndices = @[matches[0].index]
    result.association = associate(recorded, observed[matches[0].index])
    return
  for match in matches:
    result.matchIndices.add match.index
  result.association = Association(state: asAmbiguous, basis: "",
                                   reason: ambiguityReason(recorded, observed,
                                                           matches))
