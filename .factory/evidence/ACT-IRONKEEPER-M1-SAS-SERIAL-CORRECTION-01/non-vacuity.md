# Non-vacuity

A witness that passes whether or not the behaviour it is meant to pin
down is present proves nothing. The primary witness of this ACT was
therefore shown to fail against the **predecessor** discovery behaviour.

## The reversal of the unit-serial selection

The mutation restores the predecessor selection in
`src/ironkeeper/storage/unitserial.nim`:

```python
old = '''    if scsiSerial.len > 0:
      result.serial = scsiSerial
      result.source = "udev:ID_SCSI_SERIAL"
    elif cached.valid:
      result.serial = cached.value
      result.source = "vpd:page_0x80"'''
new = '''    if genericShort.len > 0:
      result.serial = genericShort
      result.source = "udev:ID_SERIAL_SHORT"
    elif generic.len > 0:
      result.serial = generic
      result.source = "udev:ID_SERIAL"'''
```

The unit suite then fails, and it fails on the witness of this ACT:

```text
FAIL storage-scsi-serial (7 of 33 checks failed)
  - the unit serial of a SCSI device is the udev-recorded unit serial:
    expected SYNTH001 but got 5000c50000000001
  ...
```

The mutation is part of the repository gate
`tools/gate_storage_non_vacuity.sh`, which reverses it, shows the
failure, restores the implementation and shows that the restored
implementation is green again:

```text
=== non-vacuity: the unit serial is protocol specific ===
gate: ok   unit-serial (the witness failed as expected)
```

The compiled-CLI level of the same reversal is recorded in
`red-reproductions.md`: the inventory reports the world-wide name as the
serial number, the attribution is refused and the capacity command does
not execute.

## The mutations of the predecessor

The gate of the predecessor was not changed. Its mutations were run
unchanged against the subject of this ACT and all of them still make
their witness fail:

```text
gate: ok   identity-conflict (the witness failed as expected)
gate: ok   exact-precision (the witness failed as expected)
gate: ok   missing-counter (the witness failed as expected)
gate: ok   backend-timeout (the witness failed as expected)
gate: ok   smart-bitmask (the witness failed as expected)
gate: ok   scsi-protection (the witness failed as expected)
gate: ok   health-acquisition (the witness failed as expected)
gate: ok   ata-reconstruction (the witness failed as expected)
gate: ok   unit-serial (the witness failed as expected)
```

## The reversal of the header of the cached page

The decoder of the cached page is reverted to the predecessor
assumption — a three byte header, the page code in the first byte and
the payload after it — and the witnesses of the correction are run
against it:

```text
FAIL storage-scsi-serial (9 of 39 checks failed)
  - T: expected a valid cached page decodes
  - T: the padding of the payload is removed: expected SYNTH001 but got
  - T: expected the invented three byte header is refused
  ...
```

The witness that fails when the header is wrong is therefore not
vacuous, and the witness that refuses the invented three byte header
fails when that form is accepted. The reversal is **not** added to the
global mutation framework: it is a local experiment of this ACT, and
the gate `tools/gate_storage_non_vacuity.sh` is unchanged.

## The reversal of the boundary of the cached page

The cached page is read only when the udev property table is nonempty
again — the predecessor boundary — and the witnesses are run against
it:

```text
FAIL storage-scsi-serial (2 of 39 checks failed)
  - T: a valid cached page without a udev record yields the unit serial: expected SYNTH001 but got
  - T: the provenance of the cached page is preserved: expected vpd:page_0x80 but got
```

Exactly the two witnesses of the independent cached observation fail,
and every other witness of the suite still passes. The witnesses of
the correction are therefore not vacuous either, and the reversal was
restored afterwards:

```text
$ cp /tmp/sysfs_fixed.nim src/ironkeeper/storage/sysfs.nim
$ ./build/focus_tests
ok   storage-scsi-serial (39 checks, 29 ms)
```
