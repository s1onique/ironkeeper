# ADR-0013 — The four byte header of the cached vital product data page

* **Status:** accepted
* **Date:** 2026-11-28
* **Decides:** the wire format of the cached vital product data page
  0x80 that the Linux SCSI core exposes, and the boundary at which the
  cached page is read

## Context

ADR-0012 made the cached page 0x80 of the SCSI device directory one of
the two genuine observations of the unit serial number of a SCSI or SAS
logical unit. The decoder of that page (`src/ironkeeper/storage/vpdunit.nim`)
assumed a **three byte header**: the page code, the two byte length and
the payload.

That header is wrong. A vital product data page carries a **four byte**
header:

```text
byte 0      the peripheral qualifier and the peripheral device type
byte 1      the page code, 0x80 for the unit serial number page
byte 2..3   the length of the payload, big endian
byte 4..    the payload itself
```

The first byte names the **shape** of the peripheral and not the page.
A decoder that reads it as the page code therefore reads the
peripheral device type as the page code and the page code as the high
byte of the length, and it refuses **every** real page: the live
capture of the operator was refused by the implementation that was
supposed to read it.

The second defect is a boundary defect. The cached page was read only
inside the branch that handles a nonempty udev property table, so the
kernel's own observation of the unit was conditioned on the presence of
an unrelated record. A unit whose udev record is missing carried a
cached page and reported no serial.

## Decision

1. **The header is four bytes.** The page code is the second byte of
   the header, the payload length is the two bytes that follow it, and
   the payload starts after the header.
2. **The invented three-byte header is not a compatibility format.** It
   is not a page of the SCSI wire format, and a page that carries it is
   refused. Accepting it would keep a decoder that cannot read a real
   page alive under the name of compatibility.
3. **The validation is unchanged in kind.** The page code, the declared
   payload length, the available bytes and the text representation are
   checked, the padding of the payload is removed and the identity data
   is never repaired.
4. **The cached page is a kernel observation.** It is read
   independently of the udev record, at the boundary where the
   protocol-specific serial selection is made.
5. **The read is bounded.** At most one byte more than the largest
   supported page is read from the attribute, and a page that exceeds
   the bound is refused rather than read.
6. **No active inquiry.** A missing observation stays missing: no SCSI
   INQUIRY is issued to replace the cached page.

## Consequences

* The live capture of the operator decodes, and the unit serial of a
  SAS unit is the serial of the page 0x80.
* A unit whose udev record is missing still reports its unit serial
  when the kernel cached the page.
* The decoder refuses the three-byte form, and the refusal is a
  witnessed behaviour rather than an accident.
* The ATA and the NVMe semantics are unchanged, and the cached page is
  read only for the protocols that define it.

## Alternatives considered

* **Accept both header forms.** Rejected: the three-byte form is an
  invention, and a decoder that accepts it accepts a page that no
  device ever produces while still refusing the real one.
* **Read the page with an active SCSI INQUIRY.** Rejected for the
  reason of ADR-0012: it would wake a sleeping device and make the
  passive path depend on the cooperation of the device.
* **Keep the cached page inside the udev branch.** Rejected: it makes
  a kernel observation depend on an unrelated record, and it hides a
  genuine unit serial whenever the udev record is absent.

## Related

* [ADR-0012](0012-protocol-specific-unit-serial-discovery.md)
* [docs/architecture/storage-observation.md](../architecture/storage-observation.md)
