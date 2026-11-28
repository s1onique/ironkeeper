## The protocol-specific discovery of the unit serial number.
##
## A serial number is **not** a universal property of a block device. It
## is a property of the **protocol** of the device, and the protocol
## decides which observation carries it:
##
##   * **ATA** - the serial of the device itself. The udev properties
##     `ID_SERIAL_SHORT` and `ID_SERIAL` carry it, and they are used.
##     A SATA disk that the Linux SCSI subsystem exposes keeps these
##     ATA-specific semantics.
##   * **SCSI / SAS** - the serial of the **logical unit**, which is the
##     payload of the vital product data page 0x80. The genuine
##     observations of it are the udev property `ID_SCSI_SERIAL` and the
##     cached page 0x80 itself.
##   * **NVMe** - the serial belongs to the **controller**, not to the
##     namespace. It is never a unit serial, and this module does not
##     decide it.
##
## The generic udev properties `ID_SERIAL` and `ID_SERIAL_SHORT` of a
## SCSI device are derived from the **device identification** page 0x83.
## On a SAS disk the page 0x83 identifier is the world-wide name of the
## unit, and a world-wide name is **not** a manufacturer serial number.
## Those properties are therefore never taken as an established unit
## serial of a SCSI device; a device that carries no genuine unit serial
## reports the serial as **unavailable** instead.
##
## The module is **pure**: it decides, it does not observe. The owner of
## the file system access is `sysfs.nim`, and the owner of the identity
## reconciliation is `identity.nim`.

import std/[strutils, tables]

from ironkeeper/storage/types import Transport, SerialObservation, trSas,
  trSata, trScsi, trNvme
from ironkeeper/storage/vpdunit import CachedUnitPage

type
  SerialSelection* = object
    ## The outcome of the protocol-specific serial discovery.
    serial*: string
      ## The unit serial number. Empty when no genuine observation
      ## exists: an absent serial is never a placeholder.
    source*: string
      ## The provenance of `serial`, for example `udev:ID_SCSI_SERIAL`.
    observations*: seq[SerialObservation]
      ## Every genuine observation of the unit serial number.
    findings*: seq[string]
      ## The findings about the sources that were refused.

proc canonicalSerial(text: string): string =
  ## The comparison form of a serial number.
  ##
  ## The comparison ignores the case and the whitespace. The **original**
  ## value is always preserved by the caller.
  text.strip().replace(" ", "").toUpperAscii

proc udevValue(props: Table[string, string], key: string): string =
  ## One udev property, trimmed.
  let raw = props.getOrDefault(key, "")
  raw.strip()

proc selectUnitSerial*(transport: Transport, udevProps: Table[string, string],
                       cached: CachedUnitPage): SerialSelection =
  ## Select the unit serial number of one device from the observations
  ## that its protocol defines.
  ##
  ## The selection never prefers a source by the mere presence of a udev
  ## property: the protocol decides which properties are genuine unit
  ## serial observations at all. The provenance of the chosen value is
  ## preserved, and every genuine observation is reported so that the
  ## identity reconciliation can compare them.
  result.serial = ""
  result.source = ""
  result.observations = @[]
  result.findings = @[]

  let generic = udevValue(udevProps, "ID_SERIAL")
  let genericShort = udevValue(udevProps, "ID_SERIAL_SHORT")

  case transport
  of trSata:
    # The ATA semantics are preserved: the serial of the device is the
    # ATA serial, and the two udev spellings of it are **not** two
    # observations of the same quantity.
    if genericShort.len > 0:
      result.serial = genericShort
      result.source = "udev:ID_SERIAL_SHORT"
    elif generic.len > 0:
      result.serial = generic
      result.source = "udev:ID_SERIAL"
    if result.serial.len > 0:
      result.observations.add SerialObservation(value: result.serial,
        source: result.source)
  of trScsi, trSas:
    # The genuine unit-serial observations of a SCSI logical unit.
    let scsiSerial = udevValue(udevProps, "ID_SCSI_SERIAL")
    if scsiSerial.len > 0:
      result.observations.add SerialObservation(value: scsiSerial,
        source: "udev:ID_SCSI_SERIAL")
    if cached.valid:
      result.observations.add SerialObservation(value: cached.value,
        source: "vpd:page_0x80")
    # The udev-recorded unit serial is the primary observation; the
    # cached page corroborates it. The order is a documented precedence
    # between two observations of the **same** quantity, and it is not
    # a conflict.
    if scsiSerial.len > 0:
      result.serial = scsiSerial
      result.source = "udev:ID_SCSI_SERIAL"
    elif cached.valid:
      result.serial = cached.value
      result.source = "vpd:page_0x80"
    else:
      result.findings.add "no unit serial number was observed; the serial " &
        "number of the device is unavailable"
    # The generic identifiers are the page 0x83 identifiers of the unit.
    # They are recorded as refused, never as a manufacturer serial.
    if generic.len > 0 or genericShort.len > 0:
      result.findings.add "the generic udev identifier of the device is " &
        "derived from the device identification page and is not a unit " &
        "serial number; it was not used as one"
  of trNvme:
    # The serial of an NVMe device belongs to the controller. It is not
    # a unit serial of the namespace, and this module does not decide it.
    discard
  of trUnknown:
    # The protocol is unknown, so no protocol-specific serial may be
    # claimed. An unknown transport is not evidence of any protocol.
    if generic.len > 0 or genericShort.len > 0:
      result.findings.add "the protocol of the device is unknown, so its " &
        "generic serial identifier was not used as a unit serial number"

proc serialSourcesAgree*(observations: seq[SerialObservation]): bool =
  ## True when every genuine observation carries the same serial number.
  ##
  ## The comparison uses the comparison form of a serial number: the case
  ## and the whitespace are ignored, and nothing else is.
  result = true
  var known = ""
  for obs in observations:
    let key = canonicalSerial(obs.value)
    if key.len == 0:
      continue
    if known.len == 0:
      known = key
      continue
    if known != key:
      result = false
      return
