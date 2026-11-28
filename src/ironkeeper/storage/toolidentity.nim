## The reconciliation of the identity that an observation tool reported.
##
## The tool sees the device through a different path than the kernel and
## udev do: it asks the device itself. The identifiers it reports are
## therefore an **independent observation** of the identity, and they are
## reconciled against the identity of the selected device here.
##
## ## The rules
##
##   * A serial number is reconciled with the **protocol-appropriate
##     normalisation**: the comparison ignores case and the whitespace
##     that a tool inserts into a serial number.
##   * A persistent identifier is reconciled with the normalisation of
##     **its own representation**: a hexadecimal world-wide name is
##     compared digit by digit, without the prefix that the source used.
##   * A **contradiction** is a refusal. A serial number that agrees does
##     not rescue a persistent identifier that disagrees: the tool saw a
##     different device, and the evidence is not evidence of the selected
##     device.
##
## The module never merges the observations and never prefers one of
## them. It reports the contradictions, and the caller decides what to do
## with them.
##
## ## The wire formats
##
## The identifiers are read from the shapes that `smartctl` actually
## produces (`smartmontools/scsiprint.cpp` and
## `smartmontools/ataprint.cpp`):
##
##   * **SCSI/SAS** - the logical unit identifier is the string member
##     `logical_unit_id`, for example `"0x5000c500a1b2c3d4"`. It is a
##     **logical-unit** identifier.
##   * **ATA** - the world-wide name is the **object** `wwn` with the
##     members `naa`, `oui` and `id`, for example
##     `{"naa": 5, "oui": 123456, "id": 123456789}`. The three components
##     are the three fields that the ATA `IDENTIFY DEVICE` world-wide
##     name carries, and the identifier is reconstructed from them.
##   * **NVMe** - the current `smartctl` output does **not** carry a
##     namespace identifier, so there is nothing to reconcile. An absent
##     representation stays **unavailable**; it is never reported as a
##     successful independent confirmation.
##
## ## The reconstruction of the ATA world-wide name
##
## `smartmontools/atacmds.cpp`, `ata_get_wwn()`, derives the components
## from the `IDENTIFY DEVICE` words 108 to 111:
##
## ```text
## oui       = ((word108 & 0x0fff) << 12) | (word109 >> 4)          # 24 bits
## unique_id = ((word109 & 0x0f) << 32) | (word110 << 16 | word111) # 36 bits
## naa       =  word108 >> 12                                      # 4 bits
## ```
##
## The four bits of the NAA, the twenty-four bits of the OUI and the
## thirty-six bits of the identifier are the sixty-four bits of the
## world-wide name, and the tool prints them as one hexadecimal digit,
## six hexadecimal digits and nine hexadecimal digits. The identifier
## is therefore reconstructed as exactly **sixteen hexadecimal digits**,
## and a component that does not fit its own field is malformed.

import std/strutils

from ironkeeper/storage/externaljson import ExtNode, member, ekString, ekNumber, ekObject
from ironkeeper/storage/types import DeviceRecord, Transport, trSata, trScsi, trSas
from ironkeeper/storage/identifierforms import stripHexPrefix, canonicalHex

type
  IdentityContradiction* = object
    ## One contradiction between the tool observation and the selected
    ## device.
    identifier*: string
      ## The name of the identifier that contradicts.
    reported*: string
      ## The value that the tool reported.
    expected*: string
      ## The value that the selected device carries.
    reason*: string
      ## Why the two observations contradict each other.

  ReportedIdentifier* = object
    ## The outcome of reading one persistent identifier from a tool
    ## response.
    available*: bool
      ## True when the tool reported a **usable** identifier of the
      ## expected representation.
    value*: string
      ## The canonical hexadecimal form of the identifier.
    malformed*: bool
      ## True when the tool reported a member that does not satisfy its
      ## own representation.
    reason*: string
      ## Why the representation is unavailable or malformed.

proc canonicalSerial(text: string): string =
  ## The comparison form of a serial number.
  ##
  ## The comparison ignores the case and the whitespace. The **original**
  ## value is always preserved by the caller.
  text.strip().replace(" ", "").toUpperAscii

proc canonicalWorldWideName(text: string): string =
  ## The comparison form of a hexadecimal world-wide name.
  ##
  ## The kernel reports `naa.5000c500a1b2c3d4`, udev reports
  ## `0x5000c500a1b2c3d4`, and the tools report the bare digits. All
  ## three denote the same identifier.
  var value = text.strip()
  let dot = value.find('.')
  if dot >= 0:
    value = value[dot + 1 .. ^1]
  canonicalHex(value)

proc reconcileReportedSerial*(device: DeviceRecord, reported: string): seq[IdentityContradiction] =
  ## Reconcile the serial number that the tool reported.
  result = @[]
  let toolSerial = reported.strip()
  if toolSerial.len == 0 or device.serial.len == 0:
    return
  if canonicalSerial(toolSerial) != canonicalSerial(device.serial):
    result.add IdentityContradiction(
      identifier: "serial",
      reported: toolSerial,
      expected: device.serial,
      reason: "the SMART response reports the serial number '" & toolSerial &
        "', which is not the serial number of the selected device; the " &
        "evidence is unbound")

proc reconcileReportedWorldWideName*(device: DeviceRecord,
                                     reported: string): seq[IdentityContradiction] =
  ## Reconcile a hexadecimal world-wide name that the tool reported.
  ##
  ## The reconciliation applies only when the selected device carries a
  ## world-wide name of its own: a device without one cannot be
  ## contradicted by a name that the tool observed.
  result = @[]
  let toolWwn = reported.strip()
  if toolWwn.len == 0 or device.wwn.len == 0:
    return
  let expected = canonicalWorldWideName(device.wwn)
  let observed = canonicalWorldWideName(toolWwn)
  if expected.len == 0 or observed.len == 0:
    return
  if expected != observed:
    result.add IdentityContradiction(
      identifier: "wwn",
      reported: toolWwn,
      expected: device.wwn,
      reason: "the SMART response reports the world-wide name '" & toolWwn &
        "', which is not the world-wide name '" & device.wwn & "' of the " &
        "selected device; the evidence is unbound")

proc ataWwnFromComponents*(naa, oui, id: uint64): tuple[ok: bool,
                                                        value: string,
                                                        reason: string] =
  ## Reconstruct the ATA world-wide name from its three components.
  ##
  ## The components are the fields that `ata_get_wwn()` derives from the
  ## `IDENTIFY DEVICE` words 108 to 111: four bits of NAA, twenty-four
  ## bits of OUI and thirty-six bits of identifier. A component that
  ## does not fit its own field is malformed, and the reconstruction is
  ## refused: a name that does not exist must never be compared.
  result.ok = false
  result.value = ""
  if naa > 0xF'u64:
    result.reason = "the NAA of the world-wide name does not fit its four bits"
    return
  if oui > 0xFFFFFF'u64:
    result.reason = "the OUI of the world-wide name does not fit its " &
                    "twenty-four bits"
    return
  if id > 0xFFFFFFFFF'u64:
    result.reason = "the identifier of the world-wide name does not fit its " &
                    "thirty-six bits"
    return
  let hex = naa.toHex(1).toLowerAscii & oui.toHex(6).toLowerAscii &
            id.toHex(9).toLowerAscii
  if hex.len != 16:
    result.reason = "the reconstructed world-wide name is not sixteen " &
                    "hexadecimal digits"
    return
  result.ok = true
  result.value = hex
  result.reason = ""

proc readNumber(node: ExtNode): tuple[ok: bool, value: uint64] =
  ## Read one non-negative integer member.
  result.ok = false
  result.value = 0
  if node.isNil or node.kind != ekNumber:
    return
  let text = node.str.strip()
  if text.len == 0:
    return
  try:
    result.value = parseBiggestUInt(text)
    result.ok = true
  except ValueError:
    result.ok = false
    result.value = 0

proc readAtaWwn(node: ExtNode): ReportedIdentifier =
  ## Read the structured ATA world-wide name of a tool response.
  ##
  ## The `wwn` member is an **object** with the members `naa`, `oui` and
  ## `id`. A string under the same name is not the representation that
  ## the tool produces, and it is therefore not read as one.
  result.available = false
  result.value = ""
  result.malformed = false
  result.reason = ""
  if node.isNil:
    result.reason = "the tool did not report a world-wide name"
    return
  if node.kind != ekObject:
    result.malformed = true
    result.reason = "the world-wide name of the tool response is not the " &
                    "structured representation of the ATA protocol"
    return
  let naa = readNumber(member(node, "naa"))
  let oui = readNumber(member(node, "oui"))
  let id = readNumber(member(node, "id"))
  if not naa.ok or not oui.ok or not id.ok:
    result.malformed = true
    result.reason = "the world-wide name of the tool response does not " &
                    "carry the integer components naa, oui and id"
    return
  let rebuilt = ataWwnFromComponents(naa.value, oui.value, id.value)
  if not rebuilt.ok:
    result.malformed = true
    result.reason = rebuilt.reason
    return
  result.available = true
  result.value = rebuilt.value
  result.reason = ""

proc readLogicalUnitId(node: ExtNode): ReportedIdentifier =
  ## Read the SCSI logical-unit identifier of a tool response.
  result.available = false
  result.value = ""
  result.malformed = false
  result.reason = ""
  if node.isNil:
    result.reason = "the tool did not report a logical unit identifier"
    return
  if node.kind != ekString:
    result.malformed = true
    result.reason = "the logical unit identifier of the tool response is " &
                    "not a string"
    return
  let text = node.str.strip()
  if text.len == 0:
    result.malformed = true
    result.reason = "the logical unit identifier of the tool response is empty"
    return
  var value = text
  let dot = value.find('.')
  if dot >= 0:
    value = value[dot + 1 .. ^1]
  let canonical = canonicalHex(stripHexPrefix(value))
  if canonical.len != 16 and canonical.len != 32:
    result.malformed = true
    result.reason = "the logical unit identifier of the tool response is " &
                    "not a sixteen or thirty-two digit hexadecimal name"
    return
  result.available = true
  result.value = canonical
  result.reason = ""

proc reportedPersistentIdentifier*(device: DeviceRecord,
                                  root: ExtNode): ReportedIdentifier =
  ## Read the persistent identifier that the tool response carries for
  ## the **protocol of the selected device**.
  ##
  ## The representation is decided by the protocol, never by the length
  ## of the text alone: the `logical_unit_id` member belongs to SCSI,
  ## and the structured `wwn` member belongs to ATA. A representation
  ## that the tool did not produce is **unavailable**, and it is never
  ## reported as a confirmation.
  result.available = false
  result.value = ""
  result.malformed = false
  result.reason = ""
  case device.transport
  of trScsi, trSas:
    result = readLogicalUnitId(member(root, "logical_unit_id"))
  of trSata:
    result = readAtaWwn(member(root, "wwn"))
  else:
    result.reason = "the protocol of the selected device does not define a " &
                    "persistent identifier in the tool response"

proc reconcileReportedIdentity*(device: DeviceRecord, root: ExtNode): seq[IdentityContradiction] =
  ## Reconcile every persistent identifier that the tool document carries.
  ##
  ## The document is read with the **lossless** reader, so the original
  ## text of every identifier is preserved.
  result = @[]
  let serial = member(root, "serial_number")
  if not serial.isNil and serial.kind == ekString:
    for c in reconcileReportedSerial(device, serial.str):
      result.add c
  let persistent = reportedPersistentIdentifier(device, root)
  if persistent.malformed:
    # A malformed identifier is **not** a confirmation and **not** an
    # absence: the tool reported something that names nothing. The
    # evidence is therefore refused.
    result.add IdentityContradiction(
      identifier: "wwn",
      reported: persistent.reason,
      expected: device.wwn,
      reason: "the SMART response carries a persistent identifier that does " &
        "not satisfy its representation (" & persistent.reason & "); the " &
        "evidence is unbound")
  elif persistent.available and device.wwn.len > 0:
    let expected = canonicalWorldWideName(device.wwn)
    if expected.len > 0 and expected != persistent.value:
      result.add IdentityContradiction(
        identifier: "wwn",
        reported: persistent.value,
        expected: device.wwn,
        reason: "the SMART response reports the persistent identifier '" &
          persistent.value & "', which is not the world-wide name '" &
          device.wwn & "' of the selected device; the evidence is unbound")
