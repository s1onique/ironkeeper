# W0 — Independent protocol oracle

ACT: ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-CAPABILITIES-01 (CONTINUATION-01)

This document records the **independent** protocol references the continuation
used, their exact revisions, and the layouts derived from them. The executable
witnesses in `tests/unit/storage_scsi_protocol_tests.nim` are derived from the
layouts recorded here, **not** from `src/ironkeeper/storage/scsicdb.nim` or any
other Ironkeeper builder.

The references establish protocol semantics. No reference implementation code
was copied: only field positions, field widths and defined value sets were
taken, and every golden byte below was computed by hand from the recorded
layout.

## Reference revisions

| Reference | Revision | Used for |
| --- | --- | --- |
| smartmontools (`scsicmds.cpp`, `scsiprint.cpp`) | `9f83095a631ff71df44f8065c7a4a00134d3d404` (`refs/heads/master`) | LOG SENSE CDB layout, background-scan parameter offsets, BMS and reassignment status value sets |
| sg3_utils (`lib/sg_cmds_extra.c`, `src/sg_logs.c`) | `516129c21d8aa574e3075e908477ca8f5db0fd98` (`refs/heads/master`) | LOG SENSE CDB layout confirmation, log-parameter traversal, page decoders |
| Linux kernel `drivers/scsi/constants.c` (sense normalisation) | `e1a93c1918306748a44cba93fdb3acc0cbfc2c68` (`torvalds/linux` `master`) | fixed-format and descriptor-format sense field positions |
| T10 SPC-4 / SBC-3 (as encoded by the two above) | — | LOG SENSE (10) field map, supported log pages grammar, background scan results parameter map |

Revisions were resolved with `git ls-remote` and the GitHub commit API on
2026-12-13. A revision is bound to a verdict: the witness expectations below
belong to these revisions.

## R1 — LOG SENSE (10-byte) command descriptor block

Derived from smartmontools `scsicmds.cpp` `scsiLogSense`, which declares
`uint8_t cdb[10] = {}`, sets `cdb[0] = LOG_SENSE`, `cdb[2] = 0x40 | (pagenum &
0x3f)` (page control 1), `cdb[3] = subpagenum`, writes the allocation length
with `sg_put_unaligned_be16(pageLen, cdb + 7)` and submits `cmnd_len =
sizeof(cdb)` = 10.

| Byte | Field | Value in the diagnostic vocabulary |
| --- | --- | --- |
| 0 | OPERATION CODE | `0x4d` |
| 1 | Reserved (7:1), SP (0) | `0x00` — SP clear for **every** diagnostic command |
| 2 | PC (7:6), PAGE CODE (5:0) | `0x40 \| page` — PC = 1, cumulative values |
| 3 | SUBPAGE CODE | the requested subpage, including `0xff` and `0x01` |
| 4–5 | PARAMETER POINTER | `0x0000` |
| 6 | Reserved | `0x00` |
| 7–8 | ALLOCATION LENGTH | big-endian |
| 9 | CONTROL | `0x00` — no NACA, no link, no flag |

Consequences that the witnesses pin down: the CDB is **ten** bytes, the
allocation length lives at bytes 7–8 (not 6–7), byte 6 is reserved zero, and
SP is **not** set even when the subpage field is non-zero. A subpage is
selected by the subpage field in byte 3 alone.

SP is the **save parameters** bit (SPC-4 §7.3): setting it asks the device to
persist the log parameters of the page it was given to non-volatile memory.
It is a *write* request to the device's parameter store. It has nothing to do
with the subpage format, with the subpage field or with the encoding of the
response, and the diagnostic vocabulary therefore leaves it clear on every
command: a diagnostic operation reads, and it never asks a device to persist
anything.

The subpage format is a property of the **response**, not of the request: the
log page header carries it in **SPF** (byte 0, bit 6). A response that sets
SPF and reports subpage `0xff` is a supported-subpage advertisement
(`40 FF`); an ordinary advertisement has SPF clear and subpage `0x00`
(`00 00`); and a page that carries a subpage reports it with SPF set
(`55 01` for `0x15/0x01`). Reading the request's SP bit as though it were the
response's SPF bit, or vice versa, is the error this section corrects: the
two bits live in different structures, in different directions, and mean
different things.

### Golden CDBs (hand-computed from R1)

| Question | page | subpage | allocation | golden CDB (hex) |
| --- | --- | --- | --- | --- |
| ordinary enumeration | `0x00` | `0x00` | 252 | `4d004000000000fc00` |
| subpage enumeration | `0x00` | `0xff` | 1020 | `4d0040ff00000003fc00` |
| pending defects | `0x15` | `0x01` | 1024 | `4d005501000000040000` |
| background scan | `0x15` | `0x00` | 1024 | `4d005500000000040000` |

`0x03fc = 1020` and `0x0400 = 1024` are written big-endian at bytes 7–8; byte 6
stays zero in every row.

## R2 — Supported log pages grammar

Derived from sg3_utils `show_supported_pages` (`src/sg_logs.c`) and the SPC-4
definition: the payload of page `0x00` is **not** a parameter list.

* Ordinary form: the payload is a run of one-byte page codes.
* Subpage form (requested with subpage code `0xff`): the payload is a run of
  two-byte (page code, subpage code) pairs, and the response header carries
  subpage `0xff`.
* A response whose header subpage is not the requested form did not honour the
  request; it cannot contribute invented page/subpage pairs.
* An odd trailing byte in the subpage form is not a pair.

Golden bodies:

| Case | body (hex) |
| --- | --- |
| ordinary advertisement | `00000006` `00` `03` `05` `0d` `15` `18` |
| subpage advertisement (header subpage `0xff`) | `00ff0006` `0d00` `1500` `1501` |
| subpage request answered in ordinary form | `00000002` `0d00` |

## R3 — Background scan results page (`0x15/0x00`)

Derived from smartmontools `scsiPrintBackgroundResults` (`scsiprint.cpp`,
lines 1300–1400 at revision `9f83095`). In that function `ucp` points at the
parameter header, `pl = ucp[3] + 4` is the total parameter length, the status
parameter is accepted only when `pl >= 16` (data length ≥ 12) and an event
parameter only when `pl >= 24` (data length ≥ 20).

Status parameter (`code 0x0000`, data length ≥ 12):

| Data offset | Field |
| --- | --- |
| 0–3 | Accumulated power-on time, minutes, big-endian |
| 4 | reserved |
| 5 | BMS status |
| 6–7 | number of background scans performed |
| 8–9 | scan progress, 1/65536 units |
| 10–11 | number of background medium scans performed |

Event parameter (`code >= 0x0001`, data length ≥ 20):

| Data offset | Field |
| --- | --- |
| 0–3 | Accumulated power-on time, minutes, big-endian |
| 4 (7:4) | reassignment status |
| 4 (3:0) | sense key |
| 5 | additional sense code |
| 6 | additional sense code qualifier |
| 7–11 | reserved |
| 12–19 | logical block address, big-endian, 8 bytes |

Defined value sets at the same revision:

* BMS status `0`–`8`; any other value is **unknown**, never "no scans active".
* Reassignment status: `0` reserved, `1` require write or reassign blocks,
  `2` successfully reassigned, `3` reserved, `4` reassignment by disk failed,
  `5` recovered via rewrite in-place, `6` reassigned by application, has valid
  data, `7` reassigned by application, has no valid data, `8` unsuccessfully
  reassigned by application.

Status `7` explicitly reports that the application-side reassignment has **no
valid data**: the original contents were not recovered, so an event with
status `7` must not be classified as recovered. Status `2`, `5` and `6` are the
recovery statuses (`6` because the valid data was still present).

Golden bodies:

* status parameter: minutes `4100`, status `0`, 5 scans, progress `0`, 4
  medium scans;
* event `0x0001`: minutes `4100`, reassignment `2`, sense key `3`, ASC `0x11`,
  ASCQ `0x00`, LBA `0x12345678` (= 305419896);
* event `0x0002`: minutes `4100`, reassignment `7`, sense key `3`, ASC `0x11`,
  ASCQ `0x00`, LBA `0xdeadbeef` (= 3735928559).

## R4 — Sense data

Derived from Linux `drivers/scsi/constants.c` (`scsi_normalize_sense`) and
SPC-4 §4.5.

Fixed format (response code `0x70` current, `0x71` deferred):

| Byte | Field |
| --- | --- |
| 0 | response code (`0x70`/`0x71`; no other bit belongs to the code) |
| 1 | obsolete |
| 2 (3:0) | sense key |
| 3–6 | information |
| 7 | additional sense length |
| 8–11 | command-specific information |
| 12 | additional sense code |
| 13 | additional sense code qualifier |
| 14 | field replaceable unit |
| 15–17 | sense key specific |

Descriptor format (response code `0x72` current, `0x73` deferred):

| Byte | Field |
| --- | --- |
| 0 | response code |
| 1 (3:0) | sense key |
| 2 | additional sense code |
| 3 | additional sense code qualifier |
| 4–6 | reserved |
| 7 | additional sense length |
| 8 … | the sense-data descriptors, the first of which begins at byte 8 |

The descriptor-format **header** is eight bytes: the response code, the sense
key, ASC and ASCQ live in bytes 0 to 3, bytes 4 to 6 are reserved, and byte 7
carries the additional sense length. The descriptors themselves begin at byte
**8**, so bytes 8 and 9 are the type and the first payload byte of the first
sense-data descriptor: they carry no additional sense code at all, and a
decoder that reads them as one is reading a descriptor type and a descriptor
payload as if they were an error code. An earlier revision of this table put
the additional sense length at byte 6 and the first descriptor type at byte 7,
which shifted the whole header by one byte; the golden buffers below are what
settled the layout.

Golden buffers:

| Case | sense bytes (hex) | expected key / ASC / ASCQ |
| --- | --- | --- |
| fixed, current | `700005000000000a` `00000000` `24` `00` `00` `0000` | 5 / 0x24 / 0x00 |
| fixed, deferred | `710005000000000a` `00000000` `24` `00` `00` `0000` | 5 / 0x24 / 0x00 |
| descriptor, current | `72052400` `0000` `000a` `00` `0000` | 5 / 0x24 / 0x00 |
| descriptor, deferred | `73052400` `0000` `000a` `00` `0000` | 5 / 0x24 / 0x00 |

A response code that is neither of these forms is unrecognised: it is never
decoded as if it were fixed format.

## R5 — Temperature log page (`0x0d/0x00`)

Derived from sg3_utils `show_temperature_page` (`src/sg_logs.c` line 3550 at
revision `516129c`). The function walks parameters with `extra = bp[3] + 4`,
where `bp` points at the parameter header, and for parameter code `0` reads the
current temperature from `bp[5]` — **data offset 1** of a two-byte parameter:
data byte 0 is reserved and data byte 1 is the temperature. Parameter code `1`
is the reference temperature, read at the same offset.

* `0x00` renders as "0 C (or less)" — an observation at most zero.
* `0xff` renders as "not available" — an explicit unavailable sentinel, never
  255 °C.

Golden body: `0d00` `0006` `0000` `0002` `0023` → 35 °C.

## R6 — Error counter log pages (`0x02`, `0x03`, `0x05`)

Derived from the SPC-4 read/write/verify error counter log pages and the log
parameter grammar shared with sg3_utils: a general statistic parameter carries
its value in the parameter data, and its width is the length of that data. A
two-byte total is the value of two bytes (`0x012c` = 300), a four-byte total is
a 32-bit unsigned value (`0xffffffff` = 4294967295, never −1), and an
eight-byte total keeps all eight bytes (`0x0000000100000000` = 4294967296,
never a truncation to `0x00000001`).

## R7 — Sense-key-specific field pointer (ILLEGAL REQUEST / `24h/00h`)

Derived from Linux `drivers/scsi/scsi_common.c`
`scsi_set_sense_field_pointer()` at revision
`e1a93c1918306748a44cba93fdb3acc0cbfc2c68`, cross-checked against sg3_utils
`lib/sg_lib.c` (`sg_get_sense_progress_fld()`, `decode_sks()`) and the T10
ASC/ASCQ assignments (`ASC-NUM.TXT`, as of 2024-11-28).

Fixed format (`0x70` current, `0x71` deferred):

| Byte | Field |
| --- | --- |
| 0 | Response code (`0x70`/`0x71`) |
| 2 | Sense key (ILLEGAL REQUEST `0x05`) |
| 7 | Additional sense length: the bytes that follow byte 7 |
| 12-13 | ASC / ASCQ (`24` / `00`) |
| 15 | SKSV (bit 7), C/D (bit 6), reserved (5-4), BPV (bit 3), bit pointer (bits 2-0) |
| 16-17 | Field pointer, unsigned, big-endian |

Descriptor format (`0x72` current, `0x73` deferred):

| Byte | Field |
| --- | --- |
| 0-3 | Response code, sense key, ASC, ASCQ |
| 7 | Additional sense length: the descriptor bytes that follow byte 7 |
| 8+ | Sense data descriptors |
| descriptor + 0 | Descriptor type: `0x02` sense key specific (`0x00` is **information**) |
| descriptor + 1 | Additional length `0x06` |
| descriptor + 4 | SKSV (bit 7), C/D (bit 6), reserved (5-4), BPV (bit 3), bit pointer (bits 2-0) |
| descriptor + 5-6 | Field pointer, unsigned, big-endian |
| descriptor + 7 | Reserved |

Consequences the witnesses pin down:

* the pointer is **two** bytes, big-endian, in both layouts - a decoder that
  reads one byte turns `02 00` (512) into `02`;
* C/D set means the pointer addresses the **CDB**, C/D clear means the
  parameter data, so a parameter-data pointer is not a CDB field at all;
* BPV set means the three low bits are the bit pointer, and the bit pointer is
  **numbered directly**: the value is the bit position inside the addressed
  byte, counted from the least significant bit. It is *not* complemented.
  Linux `drivers/scsi/scsi_debug.c` (`resp_start_stop()`, `mk_sense_invalid_fld()`)
  encodes the convention: the START field is extracted with mask `0x01` and
  reported with bit pointer `0`, and the power condition field with mask `0xf0`
  is reported with bit pointer `7`. The resolved position is therefore the
  encoded pointer itself;
* the field must be inside both the response and the additional sense length
  the response declares (`if (len < 18) buf[7] = 18` in the reference);
* the descriptor-format pointer lives in the type `0x02` descriptor, never in
  the information descriptor, and its additional length is exactly `0x06`.

LOG SENSE (10) byte 2 carries the page control (bits 7-6) and the page code
(bits 5-0); byte 3 carries the subpage code. A byte-2 pointer is therefore
page-code evidence only when a valid bit pointer resolves into bits 0-5.

## Witness status before repair

The witnesses were written **before** the affected code was repaired and were
executed against the entry implementation. Their failures are the positive
reproduction of the operator's protocol findings and are recorded in
`03-w0-reproduction.md`.
