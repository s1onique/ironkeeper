# ADR-0012 — Protocol-specific discovery of the unit serial number

* **Status:** accepted
* **Date:** 2026-11-28
* **Decides:** which observation carries the serial number of a device, and
  what happens when no genuine observation of it exists

## Context

The live acceptance of the operator found a defect in the discovery of a
SAS disk. The passive inventory reported the **world-wide name** of the
logical unit as its serial number, and the SMART response reported the
real unit serial. The two observations therefore contradicted each other,
the attribution was refused, and the capacity command was suppressed.

The cause is a property of the udev interface, not of the device. The
generic udev properties `ID_SERIAL` and `ID_SERIAL_SHORT` of a SCSI
device are derived from the **device identification** page 0x83. On a SAS
disk that identifier is the world-wide name of the unit. A
world-wide name is not a manufacturer serial number, and a serial number
is not a world-wide name.

Taking the generic property as the serial number of every device is
therefore wrong for SCSI and SAS, and it is wrong in a way that is
silent: the inventory looks complete and the value looks like a serial
number.

## Decision

1. **The protocol decides the source of the serial number.** The
   transport of the device is decided first — from the kernel's own
   observation, refined by the udev bus attribution, never from the bus
   attribution alone — and the protocol then decides which observation
   carries the serial number.
2. **ATA keeps its semantics.** The serial of an ATA device is the serial
   of the device, and the udev properties `ID_SERIAL_SHORT` and
   `ID_SERIAL` carry it. A SATA disk that the Linux SCSI subsystem
   exposes keeps these semantics.
3. **SCSI and SAS use the genuine unit-serial observations.** They are
   the udev property `ID_SCSI_SERIAL` and the cached vital product data
   page 0x80 of the SCSI device directory. The generic properties are
   never taken as an established unit serial of a SCSI device.
4. **The absence is honest.** A SCSI unit without a genuine unit serial
   reports the serial as unavailable. It is never a placeholder, never a
   zero and never the world-wide name.
5. **The provenance is preserved.** The effective serial keeps the source
   it came from, and every genuine observation is kept, so that two
   observations of the same quantity can be compared.
6. **Comparable observations are reconciled.** The udev-recorded unit
   serial and the cached page 0x80 are two observations of one serial
   number. A disagreement between them is an explicit identity
   contradiction: the identity is ambiguous and the active interrogation
   is refused.
7. **The cached page is validated.** The page code, the declared payload
   length, the available bytes and the text representation are checked.
   The padding of the payload is removed; the identity data itself is
   never repaired. A page that fails a check names nothing and never
   yields a serial number.
8. **No active inquiry.** Ironkeeper never issues a SCSI INQUIRY to fill
   a missing passive observation. A missing observation stays missing.
9. **NVMe is unchanged.** The serial of an NVMe device belongs to the
   controller, and the controller and namespace identities stay apart.

## Consequences

* The inventory of a SAS host carries the unit serial of every unit, and
  the SMART response of the same unit agrees with it.
* A unit whose genuine serial sources disagree is refused instead of
  being interrogated on the strength of a precedence rule.
* The discovery reports, as a finding, that a generic page 0x83
  identifier was **not** used as a unit serial.
* The identity of a SCSI unit without a genuine unit serial is weaker,
  and it is weaker in an honest way.

## Alternatives considered

* **Keep the generic property and reconcile it with the tool response.**
  Rejected: it makes the world-wide name of a SAS unit its serial
  number, and the contradiction that follows is an artefact of the
  discovery rather than evidence about the device.
* **Fall back to the model or the vendor when no serial is observed.**
  Rejected: a composite string is not a serial number, and it would make
  two identical drives indistinguishable.
* **Issue a SCSI INQUIRY to read page 0x80.** Rejected: an active
  command in the passive discovery would wake a sleeping device and would
  make the passive path depend on the device's cooperation.
* **Report the world-wide name as a second serial.** Rejected: it
  collapses the two concepts that ADR-0010 keeps apart.

## Related

* [ADR-0010](0010-observation-identity-and-external-tool-execution.md)
* [ADR-0003](0003-persistent-physical-identity-aliases-and-multipath.md)
* [docs/architecture/storage-observation.md](../docs/architecture/storage-observation.md)
