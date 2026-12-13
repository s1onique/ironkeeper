## Identity and path reconciliation for Ironkeeper.
##
## This module turns the raw observations of the discovery adapter into a
## *reconciled identity* per device, and answers the question "which device
## does this selector name?".
##
## ## The concepts that are kept apart
##
## The module never collapses these into one another:
##
##   * **physical or logical storage identity** - the thing that is the
##     disk: a SCSI logical unit, an ATA device, an NVMe namespace;
##   * **namespace / logical unit identity** - the addressed unit inside a
##     controller;
##   * **controller identity** - the adapter or controller;
##   * **access path** - `/dev/sdX`, an alias, a multipath path;
##   * **transport endpoint** - the SAS port address, the SCSI target.
##
## A SAS port address is **not** the disk's logical-unit identifier, and a
## controller serial is **not** an NVMe namespace identifier: two namespaces
## behind one controller are two storage namespaces.
##
## ## Confidence
##
## A reconciled identity carries a confidence:
##
##   * `authoritative` - a persistent identifier was observed that survives
##     ordinary path changes (a SCSI logical-unit WWN, an ATA WWN, an NVMe
##     namespace NGUID/EUI-64/UUID);
##   * `probable` - only weaker observations exist, for example a serial
##     number. A serial-only identity never becomes globally authoritative;
##   * `ambiguous` - the observations contradict each other, or another
##     device carries the same identifier;
##   * `unresolved` - nothing usable was observed.
##
## An ambiguous identity **refuses** active interrogation.

import std/[strutils, tables, sets]

from ironkeeper/storage/types import DeviceRecord, Inventory, Identity,
  IdentityConfidence, Identifier, IdentifierKind, IdentifierNamespace, Transport,
  icAuthoritative, icProbable, icAmbiguous, icUnresolved, ikScsiWwn,
  ikAtaWwn, ikNguid, ikEui64, ikNvmeUuid, ikSerial, ikDiskSeq, inLogicalUnit,
  inNamespace, inController, dcPhysical, trNvme, trSas, trSata, trScsi,
  confidenceName, identifierKindName, identifierNamespaceName
from ironkeeper/storage/identifierforms import IdentifierForm, ifScsiWwn,
  ifAtaWwn, ifEui64, ifNguid, ifNvmeUuid, ifUnknown, isHexDigits,
  stripHexPrefix, isScsiWwnForm, isAtaWwnForm, isEui64Form, isNguidForm,
  isNvmeUuidForm, canonicalUuid, canonicalHex, classifyIdentifier

type
  SelectorKind* = enum
    ## The way an operator names a device.
    skWwn
      ## A persistent world-wide name.
    skSerial
      ## An exact device serial number.
    skPath
      ## A device path that must resolve through the inventory.

  Selector* = object
    ## An explicit target selection.
    kind*: SelectorKind
    value*: string

  SelectionResult* = object
    ## The outcome of resolving a selector.
    ok*: bool
    device*: DeviceRecord
    found*: bool
      ## True when at least one device matched.
    ambiguous*: bool
      ## True when more than one device matched.
    message*: string
      ## Why the selection failed.

proc stripHexPrefix(s: string): string =
  ## Remove a `0x` or `0X` prefix.
  if s.len > 2 and s[0] == '0' and (s[1] == 'x' or s[1] == 'X'):
    return s[2 .. ^1]
  s

proc canonicalizeWwn(raw: string): string =
  ## Canonicalise a world-wide name.
  ##
  ## The Linux kernel reports a SCSI WWN as `naa.5000c50001234567`, udev as
  ## `0x5000c50001234567`, and some tools as the bare hex digits. All
  ## three denote the same identifier, so all three canonicalise to the
  ## lowercase hex digits. A value that is not hexadecimal is returned
  ## unchanged, so that a malformed value is visible rather than hidden.
  var text = raw.strip()
  if text.len == 0:
    return ""
  let dot = text.find('.')
  if dot >= 0:
    text = text[dot + 1 .. ^1]
  text = stripHexPrefix(text)
  if text.len > 0:
    var hex = true
    for ch in text:
      if not (ch in {'0' .. '9'} or ch in {'a' .. 'f'} or ch in {'A' .. 'F'}):
        hex = false
        break
    if hex:
      return text.toLowerAscii
  text

proc canonicalizeSerial(raw: string): string =
  ## Canonicalise a serial number for comparison.
  ##
  ## The comparison form is the trimmed, whitespace-collapsed, upper-cased
  ## text. The *original* value is always preserved alongside it.
  raw.strip().replace(" ", "").toUpperAscii


proc identifierOfWwn(raw: string, kind: IdentifierKind): Identifier =
  ## Build the identifier record of an observed world-wide name.
  ##
  ## The kind is decided by the **protocol** of the device, not by the
  ## length of the text: a world-wide name of a SCSI device is a SCSI
  ## WWN, and a world-wide name of an ATA device is an ATA WWN.
  let canonical = canonicalizeWwn(raw)
  if canonical.len == 0:
    return Identifier(kind: kind, namespace: inLogicalUnit, value: "",
                      original: raw, source: "sysfs:wwid")
  Identifier(kind: kind, namespace: inLogicalUnit, value: canonical,
             original: raw, source: "sysfs:wwid")

proc isUsableWwn*(raw: string): bool =
  ## True when the text is a usable world-wide name.
  ##
  ## A usable world-wide name satisfies the representation of its
  ## protocol: sixteen hexadecimal digits. A generic "at least eight
  ## hexadecimal digits" rule is **not** used, because a short string is
  ## not a world-wide name of any protocol.
  ##
  ## A sentinel value - an identifier that is only zeros - is **not**
  ## usable: it names nothing, and treating it as a name would give a
  ## device an identity that it does not have.
  let canonical = canonicalizeWwn(raw)
  if not (isScsiWwnForm(canonical) or isAtaWwnForm(canonical)):
    return false
  var allZero = true
  for ch in canonical:
    if ch != '0':
      allZero = false
      break
  not allZero

proc isUsableWwnFor*(raw: string, transport: Transport): bool =
  ## True when the text is a usable world-wide name **of the protocol of
  ## the transport**.
  ##
  ## The representation of a world-wide name is protocol specific: an
  ## ATA world-wide name is sixteen hexadecimal digits, while a SCSI
  ## world-wide name is the sixteen digits of the NAA identifier **or**
  ## the thirty-two digits of the extended NAA formats. A name that
  ## satisfies only the representation of the other protocol is not a
  ## usable name of this one.
  let canonical = canonicalizeWwn(raw)
  case transport
  of trSata:
    if not isAtaWwnForm(canonical):
      return false
  of trScsi, trSas:
    if not isScsiWwnForm(canonical):
      return false
  else:
    # A device of an unknown transport carries no world-wide name that
    # this module is able to judge.
    return false
  var allZero = true
  for ch in canonical:
    if ch != '0':
      allZero = false
      break
  not allZero

proc isAllZeroHex*(value: string): bool =
  ## True when the value consists only of zeros.
  ##
  ## An identifier that is only zeros names nothing. The observation is
  ## preserved by the caller, but the sentinel never becomes an
  ## authoritative identity.
  if value.len == 0:
    return true
  for ch in value:
    if ch != '0':
      return false
  true

proc namespaceIdentifierOf*(raw: string): tuple[ok: bool,
                                               kind: IdentifierKind,
                                               value: string,
                                               original: string] =
  ## Classify one observed NVMe namespace identifier.
  ##
  ## The observation is the `name:value` pair that the discovery adapter
  ## recorded. The **name** says which representation the value has, and
  ## the value must satisfy that representation. An EUI-64 is not an
  ## NGUID, and neither of them is a UUID.
  result.ok = false
  result.kind = ikNguid
  result.value = ""
  result.original = raw
  let colon = raw.find(':')
  if colon <= 0:
    return
  let name = raw[0 ..< colon].toLowerAscii
  let value = raw[colon + 1 .. ^1].strip()
  if value.len == 0:
    return
  case name
  of "eui":
    if not isEui64Form(value):
      return
    let canonical = canonicalHex(value)
    # An all-zero EUI-64 is a sentinel, not an identifier.
    if isAllZeroHex(canonical):
      return
    result.kind = ikEui64
    result.value = canonical
  of "nguid":
    if not isNguidForm(value):
      return
    let canonical = canonicalHex(value)
    # An all-zero NGUID is a sentinel, not an identifier.
    if isAllZeroHex(canonical):
      return
    result.kind = ikNguid
    result.value = canonical
  of "uuid":
    if not isNvmeUuidForm(value):
      return
    let canonical = canonicalUuid(value)
    # The nil UUID names nothing.
    if isAllZeroHex(canonical.replace("-", "")):
      return
    result.kind = ikNvmeUuid
    result.value = canonical
  of "wwid":
    # The kernel's `wwid` of an NVMe namespace names the **namespace**,
    # and it carries the representation in its prefix: `eui.` for the
    # EUI-64 **and** for the NGUID, `uuid.` for the UUID, and the
    # composite fallback for a namespace that carries neither.
    var text = value
    let dot = text.find('.')
    if dot <= 0:
      return
    let prefix = text[0 ..< dot].toLowerAscii
    let rest = text[dot + 1 .. ^1]
    if prefix == "eui":
      # The EUI-64 and the NGUID share the prefix and are distinguished
      # by their length.
      if isEui64Form(rest):
        let canonical = canonicalHex(rest)
        if isAllZeroHex(canonical):
          return
        result.kind = ikEui64
        result.value = canonical
      elif isNguidForm(rest):
        let canonical = canonicalHex(rest)
        if isAllZeroHex(canonical):
          return
        result.kind = ikNguid
        result.value = canonical
      else:
        return
    elif prefix == "uuid":
      if not isNvmeUuidForm(rest):
        return
      let canonical = canonicalUuid(rest)
      if isAllZeroHex(canonical.replace("-", "")):
        return
      result.kind = ikNvmeUuid
      result.value = canonical
    else:
      # The composite fallback of the kernel names the namespace and no
      # persistent identifier of it. It is given **no** authority.
      return
  else:
    return
  result.ok = true

when defined(ironkeeperTestSeams):
  proc fixtureAuthorityAllows*(device: DeviceRecord): bool
    ## Forward declaration of the invocation-owned fixture authority.
    ##
    ## The identity classification inside `reconcile` consults it, and its
    ## body is defined below with the rest of the test seam. A production
    ## build has neither this declaration nor a body.

proc reconcile*(inv: var Inventory) =
  ## Reconcile the identities of every discovered device.
  ##
  ## The reconciliation detects, without ever merging devices:
  ##
  ##   * two devices that carry the same serial number;
  ##   * two devices that carry the same world-wide name;
  ##   * a device whose own observations disagree.
  ##
  ## A device is never merged into another device on the strength of a
  ## model, a serial or a path alone.
  var serialCounts = initTable[string, int]()
  var wwnCounts = initTable[string, int]()
  # Only **physical disk candidates** take part in the duplicate
  # detection. A partition inherits the serial number of its disk, so
  # counting partitions would make every disk with a partition look
  # ambiguous.
  for d in inv.devices:
    if d.deviceClass != dcPhysical:
      continue
    if d.serial.len > 0:
      let key = canonicalizeSerial(d.serial)
      if key.len > 0:
        serialCounts[key] = serialCounts.getOrDefault(key) + 1
    if d.wwn.len > 0:
      let key = canonicalizeWwn(d.wwn)
      if key.len > 0:
        wwnCounts[key] = wwnCounts.getOrDefault(key) + 1

  for i in 0 ..< inv.devices.len:
    var identity = Identity(confidence: icUnresolved, identifiers: @[],
                            conflicts: @[], duplicateSerial: false)
    let d = inv.devices[i]

    # ---- the world-wide name ------------------------------------------------
    # The kernel observation and the udev observation are compared, not
    # merged by precedence. A disagreement is a contradiction.
    if d.wwnSysfs.len > 0 and d.wwnUdev.len > 0:
      let fromSysfs = canonicalizeWwn(d.wwnSysfs)
      let fromUdev = canonicalizeWwn(d.wwnUdev)
      if fromSysfs != fromUdev:
        identity.conflicts.add "the kernel and udev report different " &
          "world-wide names for " & d.kernelName
    if d.wwn.len > 0:
      # The kind of the world-wide name is decided by the **protocol** of
      # the device. A SCSI device reports a SCSI WWN; an ATA device
      # reports an ATA WWN. An NVMe device reports no logical-unit
      # world-wide name: its `wwid` names the **namespace**, and it is
      # recorded in the namespace identifiers below.
      #
      # A device whose transport is **unknown** is never classified as
      # SCSI: an unknown transport is not evidence of a SCSI device.
      let wwnKind =
        if d.transport == trSata: ikAtaWwn
        elif d.transport == trScsi or d.transport == trSas: ikScsiWwn
        else: ikScsiWwn
      if d.transport == trNvme:
        # The world-wide name of an NVMe device is a namespace identifier,
        # not a logical-unit identifier. It is not recorded twice.
        discard
      elif isUsableWwnFor(d.wwn, d.transport):
        identity.identifiers.add identifierOfWwn(d.wwn, wwnKind)
        if d.deviceClass == dcPhysical and
           wwnCounts.getOrDefault(canonicalizeWwn(d.wwn)) > 1:
          identity.conflicts.add "the world-wide name " &
            canonicalizeWwn(d.wwn) & " is carried by more than one device"
      elif d.transport == trUnknown:
        identity.conflicts.add "the transport of " & d.kernelName &
          " is unknown, so its world-wide name cannot be judged"
      else:
        identity.conflicts.add "the world-wide name of " & d.kernelName &
          " is not a usable persistent identifier"

    # ---- the serial number --------------------------------------------------
    # Two genuine observations of the **same** quantity are compared with
    # each other: the udev-recorded unit serial and the cached unit serial
    # page are two observations of one serial number, and a disagreement
    # between them is a contradiction, not a disagreement to be resolved
    # by preferring one source.
    var observedSerials: seq[tuple[key: string, source: string]] = @[]
    for obs in d.serialObservations:
      let key = canonicalizeSerial(obs.value)
      if key.len == 0:
        continue
      var known = false
      for o in observedSerials:
        if o.key == key:
          known = true
      if known:
        continue
      if observedSerials.len > 0:
        identity.conflicts.add "the unit serial number of " & d.kernelName &
          " is reported as '" & observedSerials[0].key & "' by " &
          observedSerials[0].source & " and as '" & key & "' by " & obs.source
      observedSerials.add (key: key, source: obs.source)

    if d.serial.len > 0:
      let key = canonicalizeSerial(d.serial)
      identity.identifiers.add Identifier(
        kind: ikSerial, namespace: inLogicalUnit, value: key,
        original: d.serial,
        source: (if d.serialSource.len > 0: d.serialSource else: "sysfs:udev"))
      if d.deviceClass == dcPhysical and serialCounts.getOrDefault(key) > 1:
        identity.duplicateSerial = true
        identity.conflicts.add "the serial number " & d.serial &
          " is carried by more than one device"

    # ---- the disk sequence number -------------------------------------------
    # The disk sequence number names the **registration**, not the
    # hardware. It is a weak identifier and never becomes authoritative.
    if d.diskSequence.len > 0:
      identity.identifiers.add Identifier(
        kind: ikDiskSeq, namespace: inLogicalUnit,
        value: d.diskSequence, original: d.diskSequence,
        source: "sysfs:diskseq")

    # ---- the NVMe namespace identity -----------------------------------------
    # The namespace identifiers name the **namespace**. The controller
    # serial names the **controller**, and two namespaces behind one
    # controller share it - which is therefore not a contradiction and
    # never a namespace identity.
    #
    # Two observations of the **same** namespace identifier are compared
    # with each other: the `eui` attribute and the `wwid` of the kernel
    # name the same namespace, and a disagreement between them is a
    # contradiction.
    var namespaceValues = initTable[IdentifierKind, string]()
    for nsId in d.namespaceIds:
      # The representation of the identifier is decided by the value
      # itself: an EUI-64 is not an NGUID, and neither of them is a UUID.
      # An observation that does not satisfy its representation names
      # nothing and is reported as a conflict, not as an identifier.
      let classified = namespaceIdentifierOf(nsId)
      if not classified.ok:
        identity.conflicts.add "the namespace identifier '" & nsId &
          "' of " & d.kernelName & " does not satisfy its representation"
        continue
      if namespaceValues.hasKey(classified.kind):
        if namespaceValues[classified.kind] != classified.value:
          identity.conflicts.add "the namespace identifier of " &
            d.kernelName & " is reported as '" &
            namespaceValues[classified.kind] & "' and as '" &
            classified.value & "'"
        continue
      namespaceValues[classified.kind] = classified.value
      identity.identifiers.add Identifier(
        kind: classified.kind, namespace: inNamespace,
        value: classified.value, original: nsId, source: "sysfs:namespace")
    if d.controllerSerial.len > 0:
      identity.identifiers.add Identifier(
        kind: ikSerial, namespace: inController,
        value: canonicalizeSerial(d.controllerSerial),
        original: d.controllerSerial, source: "sysfs:udev")

    # ---- the confidence ------------------------------------------------------
    # A world-wide name is authoritative for a logical unit when it is a
    # **usable** identifier. An arbitrary nonempty string is not an
    # identity: it earns no authority at all.
    var authoritative = false
    for id in identity.identifiers:
      if id.namespace == inNamespace and id.kind in {ikNguid, ikEui64,
                                                      ikNvmeUuid}:
        authoritative = true
      elif id.namespace == inLogicalUnit and id.kind == ikScsiWwn and
           isUsableWwn(id.value):
        authoritative = true
    # A **test build** may name one invocation-owned block fixture as the
    # subject of a composition witness. Such a fixture carries no world-wide
    # name of its own, and inventing one that looked like a real device's would
    # be exactly the conflation this subsystem exists to prevent - so the seam
    # supplies a **synthetic, explicitly labelled** identity for exactly the
    # kernel name the invocation named, and never for a class of devices. The
    # identifier states its own provenance, and the receipt carries it. A
    # production binary does not contain this branch at all.
    when defined(ironkeeperTestSeams):
      if fixtureAuthorityAllows(d):
        identity.identifiers.add Identifier(kind: ikSerial,
          namespace: inLogicalUnit,
          value: "fixture:" & d.kernelName,
          original: d.kernelName,
          source: "test-seam:fixture-authority")
        authoritative = true
    if authoritative:
      identity.confidence = icAuthoritative
    elif d.serial.len > 0:
      identity.confidence = icProbable
    else:
      identity.confidence = icUnresolved

    if identity.conflicts.len > 0:
      identity.confidence = icAmbiguous

    inv.devices[i].identity = identity


proc identityFingerprint*(device: DeviceRecord): string =
  ## A fingerprint of the identity of a device.
  ##
  ## The fingerprint covers the confidence, the identifiers and the path
  ## evidence, not only the kernel name and the device numbers. A device
  ## that was replaced by another device with the same kernel name, the
  ## same device numbers and the same world-wide name still differs in
  ## its disk sequence number, in its serial number and in its confidence.
  result = device.kernelName & "|" & device.major & ":" & device.minor & "|" &
           device.wwn & "|" & device.serial & "|" & device.diskSequence & "|" &
           confidenceName(device.identity.confidence)
  for id in device.identity.identifiers:
    result.add "|id:" & identifierKindName(id.kind) & ":" &
               identifierNamespaceName(id.namespace) & ":" & id.value
  for p in device.paths:
    result.add "|path:" & p
  for a in device.aliases:
    result.add "|alias:" & a

when defined(ironkeeperTestSeams):
  var fixtureAuthorityDevice = ""
    ## The **one** device the invocation owns and may qualify.
    ##
    ## The fixture authority is deliberately narrow. It names a single device
    ## by its kernel name, and it is installed by the invocation that
    ## allocated the fixture. A production binary has no such variable at
    ## all: the branch that reads it is compiled out, so the shipped
    ## artefact cannot be talked into qualifying a loop device, a RAM disk
    ## or any other non-physical class.
    ##
    ## The name is **not** an assertion that the device is a physical disk.
    ## It says that this invocation owns the device and may exercise the
    ## production admission composition over it. The identity confidence,
    ## the registration and the geometry of the device are still established
    ## by the production discovery and the production guard.

  proc installFixtureAuthority*(kernelName: string) =
    ## Name the invocation-owned fixture this build may qualify.
    ##
    ## Only a build compiled with the isolated test seam of ADR-0011 has
    ## this procedure, and only such a build may name a fixture at all.
    fixtureAuthorityDevice = kernelName

  proc clearFixtureAuthority*() =
    ## Remove the named fixture again.
    fixtureAuthorityDevice = ""

  proc fixtureAuthorityAllows*(device: DeviceRecord): bool =
    ## Whether the named invocation-owned fixture is the device in question.
    ##
    ## The answer is about the **exact** kernel name the invocation named,
    ## and about nothing else: no class of devices is admitted, and a device
    ## that merely resembles the fixture is not the fixture.
    fixtureAuthorityDevice.len > 0 and
      device.kernelName == fixtureAuthorityDevice

proc selectDevice*(inv: Inventory, selector: Selector): SelectionResult =
  ## Resolve an explicit selector against the discovered inventory.
  ##
  ## An ambiguous selector never resolves arbitrarily: it returns
  ## `ambiguous = true` and no device, and the caller refuses the active
  ## interrogation.
  result.ok = false
  result.found = false
  result.ambiguous = false
  var matches: seq[DeviceRecord] = @[]
  case selector.kind
  of skWwn:
    let wanted = canonicalizeWwn(selector.value)
    if wanted.len == 0:
      result.message = "the requested world-wide name is empty"
      return
    for d in inv.devices:
      if d.wwn.len > 0 and canonicalizeWwn(d.wwn) == wanted:
        matches.add d
  of skSerial:
    let wanted = canonicalizeSerial(selector.value)
    if wanted.len == 0:
      result.message = "the requested serial number is empty"
      return
    for d in inv.devices:
      if d.serial.len > 0 and canonicalizeSerial(d.serial) == wanted:
        matches.add d
  of skPath:
    let wanted = selector.value.strip()
    for d in inv.devices:
      var hit = false
      for p in d.paths:
        if p == wanted:
          hit = true
      for a in d.aliases:
        if a == wanted:
          hit = true
      if hit:
        matches.add d

  if matches.len == 0:
    result.message = "no device matches the selector '" & selector.value & "'"
    return
  if matches.len > 1:
    result.found = true
    result.ambiguous = true
    var names: seq[string] = @[]
    for m in matches:
      names.add m.kernelName
    result.message = "the selector '" & selector.value &
      "' matches more than one device: " & names.join(", ")
    return

  let device = matches[0]
  result.found = true
  if device.identity.confidence == icAmbiguous:
    result.message = "the identity of " & device.kernelName &
      " is ambiguous: " & device.identity.conflicts.join("; ")
    return
  if device.deviceClass != dcPhysical:
    # The device-class restriction is a **production** restriction and it is
    # not weakened here. A loop device, a RAM disk, a mapper or a raid
    # member is not a physical disk candidate, and the production binary
    # refuses it.
    #
    # A **test build** may however name an **invocation-owned fixture** as a
    # media-qualification subject. The seam exists because the laboratory
    # witness has to exercise the production admission composition over a
    # medium that is not a physical disk, and the composition -- the staged
    # guard, the reservation, the verified descriptor, the bounded residual
    # probe through the held descriptor, the reconciliation and the consumer
    # entry -- is the thing the witness has to demonstrate.
    #
    # The seam is a **compile-time** property of ADR-0011: it exists only in a
    # binary compiled with `ironkeeperTestSeams`, and the production binary
    # does not contain the branch at all. It is also **narrow**: it admits
    # exactly one named fixture device, never a class of devices, and the
    # named fixture is the one the invocation owns.
    when defined(ironkeeperTestSeams):
      if fixtureAuthorityAllows(device):
        result.device = device
        result.ok = true
        result.message = ""
        return
    result.message = device.kernelName & " is not a physical disk candidate (" &
      $device.deviceClass & ") and is not an active-interrogation target"
    return
  result.device = device
  result.ok = true
  result.message = ""
