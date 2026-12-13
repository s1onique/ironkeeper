# W0 — Witness reproduction against the entry implementation

The golden-byte witnesses of `tests/unit/storage_scsi_protocol_tests.nim` were
written **before** any repair and were executed against the entry working tree
(HEAD `aab1507a120b84928b721802ff5d40296a64ebf8` plus the predecessor's
untracked diagnostic modules). Their expectations come from
`02-protocol-oracle.md` (R1–R6) only.

Command:

```
nim c -r --hints:off --nimcache:/tmp/irk-nimcache-protocol \
  --path:src --path:tests/unit -o:/tmp/irk-scsi-protocol-witness \
  tests/unit/storage_scsi_protocol_tests.nim
```

Terminal result of the entry implementation:

```
FAIL scsi_protocol_witnesses (32 of 109 checks failed)
```

## Reproduced findings

### F01 — LOG SENSE is built as an 8-byte command

```
the ordinary enumeration CDB is exactly ten bytes: expected 10 but got 8
the ordinary enumeration CDB carries the golden bytes:
  expected 4d004000000000fc00 but got 4D004000000000FC
the subpage enumeration CDB carries the golden bytes:
  expected 4d0040ff00000003fc00 but got 4D0140FF000003FC
the pending defects CDB carries the golden bytes:
  expected 4d005501000000040000 but got 4D01550100000400
the background scan CDB carries the golden bytes:
  expected 4d005500000000040000 but got 4D00550000000400
```

The allocation length is written at bytes 6–7 of an eight-byte CDB instead of
bytes 7–8 of a ten-byte CDB, and the reserved byte 6 is therefore absent.

### F01 — SP is set for every subpage request

```
SP stays clear for a subpage request: expected 0 but got 1
SP stays clear for the pending defects subpage: expected 0 but got 1
```

Byte 1 carries `0x01` whenever the subpage field is non-zero. The subpage
belongs in byte 3 alone.

### F03 — descriptor-format sense reads the wrong bytes

```
the descriptor ASC is byte 2: expected 36 but got 0
the deferred descriptor ASC is byte 2: expected 36 but got 0
an ILLEGAL REQUEST that names the CDB is command specific:
  expected sclCommandSpecific but got sclGeneric
```

The decoder reads the ASC at bytes 8–9, which are the first sense-data
descriptor, so a descriptor-format ILLEGAL REQUEST loses its additional sense
code and degrades to `generic`.

### F05 — the subpage enumeration form is not validated

```
expected a subpage advertisement is honoured
an unhonoured subpage enumeration invents no pairs: expected 0 but got 1
```

`honoured` and the pair grammar are not established by the payload itself, and
an ordinary-form answer to a subpage request still yields a pair.

### F04 — background scan events are decoded at the wrong offsets

```
the event keeps its exact LBA: expected 305419896 but got 17609954230272
the event sense key is the low nibble of data byte 4: expected 3 but got 0
the event ASC is data byte 5: expected 17 but got 0
the reassignment status is the high nibble of data byte 4:
  expected 2 but got 0
the reassignment status is named from the defined value set:
  expected successfully_reassigned but got reserved
expected a successfully reassigned event is recovered
the second event keeps its exact LBA: expected 3735928559 but got 17611296407552
the second reassignment status is read the same way: expected 7 but got 0
expected an adverse medium event stays unresolved
expected a short event is not silently completed
```

The LBA is read from data offset 0 instead of 12, the sense key / ASC / ASCQ
are read from offsets 8–10 instead of 4–6, the reassignment status is read
from offset 11 instead of the high nibble of offset 4, and a nineteen-byte
event is decoded as if it were complete.

### F06 — temperature is decoded as a four-byte field

```
the current temperature is data byte 1: expected 35 but got -1
expected the unavailable sentinel is not an observed temperature
the unavailable sentinel never becomes a value: expected  but got -1
```

A two-byte temperature parameter is read as a four-byte one, so the decoder
yields `-1` for every temperature — including the `0xff` unavailable
sentinel, which is reported as an observed value.

### F07 — variable-width counters are discarded

```
expected a two-byte counter is observed
a two-byte counter keeps its exact value: expected 300 but got
```

A counter whose width is shorter than the assumed width is reported as absent
instead of being decoded from its actual length.

## Witnesses that already pass

The pending defect count (zero, positive, agreement, truncation and malformed
handling), the background scan status parameter, the fixed-format sense
decode, the ordinary advertisement and the sense-key classes of MEDIUM ERROR,
UNIT ATTENTION and NOT READY pass at the entry implementation. They are kept as
the baseline that the repair must not disturb.

## Deferred to the repair increments

* The event-level accumulated power-on minutes of F04 have no field in the
  entry decoder; the witness for that field is added with the F04 correction.
* The differentiation of invalid command, invalid CDB field, command-sequence
  error, invalid message and transient device state is added with the F03
  correction, which extends the sense classification.
