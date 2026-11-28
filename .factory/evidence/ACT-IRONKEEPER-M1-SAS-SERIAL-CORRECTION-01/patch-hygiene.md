# Patch hygiene

The correction of this ACT changes the production sources, the unit
witnesses, the synthetic fixtures, the documentation, the workflow and
the evidence of this ACT. Nothing else is touched, and no file of the
host, of the operator or of a device is touched.

## The synthetic evidence only

The fixtures of this ACT are **synthetic**. The unit, its world-wide
name, its unit serial and its cached page 0x80 carry no identifier of
the operator's host: `SYNTH001`, `SYNTH002`, `SYNTH003`,
`0x5000c50000000001` and the model `ST900MM0006` are placeholders that
the repository already used before this correction. No raw hardware
capture, no device serial of the operator and no private topology is
committed.

## The intentional padding of the fixtures

The cached page fixture of the synthetic unit carries **eight space
bytes** between the header and the unit serial:

```text
$ xxd tests/fixtures/storage/sys/class/block/sdz/device/vpd_pg80
00000000: 0080 0010 2020 2020 2020 2020 5359 4e54  ....        SYNT
00000010: 4830 3031                                H001
```

The eight `0x20` bytes are the **padding of the payload**, and they are
intentional: the device pads the serial number to the length it
declares, and the decoder removes that padding. The three fixtures
that carry a cached page are **binary files**, and the padding is part
of the wire format that they reproduce:

| Fixture | Header | Payload | Intent |
|---|---|---|---|
| `sdz/device/vpd_pg80` | `00 80 00 10` | eight spaces and `SYNTH001` | the cached page of the unit, with the padding of the payload |
| `sdy/device/vpd_pg80` | `00 80 00 08` | `SYNTH003` | the cached page that contradicts the udev unit serial |
| `sdw/device/vpd_pg80` | `00 80 00 20` | `SYNTH` | the malformed page: it declares thirty-two payload bytes and carries four |

A whitespace or a text-lint check that reports the space bytes of
`sdz/device/vpd_pg80` reports the **wire format of a SCSI page**, not a
stray whitespace. The same padding appears in the witness constant of
`tests/unit/storage_scsi_serial_tests.nim`, inside a string literal.

## The three byte header is not committed as a fixture

The invented three byte header is **not** a fixture of the tree: it is
a witness constant of the unit suite, and the unit suite asserts that
it is **refused**. A tree that carried such a page as a fixture would
give the invention the standing of an accepted format.
