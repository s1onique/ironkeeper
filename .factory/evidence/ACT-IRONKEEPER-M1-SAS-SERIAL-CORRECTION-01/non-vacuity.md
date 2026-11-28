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
