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

import std/strutils

from ironkeeper/storage/externaljson import ExtNode, member, ekString
from ironkeeper/storage/types import DeviceRecord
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
  ## Reconcile the world-wide name that the tool reported.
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
  let wwn = member(root, "wwn")
  if not wwn.isNil and wwn.kind == ekString:
    for c in reconcileReportedWorldWideName(device, wwn.str):
      result.add c
