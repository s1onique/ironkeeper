# Red reproductions

The defect was reproduced against the **predecessor** discovery behaviour
of the production module `src/ironkeeper/storage/unitserial.nim`. The
predecessor behaviour is restored by the mutation that the non-vacuity
gate uses: the generic udev identifier of a SCSI device is taken as its
unit serial, which is exactly what the code did before this ACT.

The fixture is the synthetic equivalent of the live evidence of the
operator. The synthetic unit `sdz` carries:

```text
E:ID_SCSI=1
E:ID_BUS=scsi
E:ID_SERIAL=35000c50000000001
E:ID_SERIAL_SHORT=5000c50000000001
E:ID_WWN=0x5000c50000000001
E:ID_WWN_WITH_EXTENSION=0x5000c50000000001
E:ID_SCSI_SERIAL=SYNTH001
```

and its cached page 0x80 carries the four byte header of a vital product
data page - the peripheral qualifier and device type, the page code and
the payload length - and sixteen payload bytes that are eight spaces and
`SYNTH001`. The SMART
response of the unit reports the unit serial `SYNTH001` and the logical
unit identifier `0x5000c50000000001`.

## The compiled CLI against the predecessor behaviour

The commands below were run against the **test-enabled** binary that was
built from the mutated source, with the repository fixture as the
discovery root.

### The inventory

```text
$ ./build/ironkeeper-red inventory list --json
sdw 5000c50000000004 naa.5000c50000000004
sdx 5000c50000000003 naa.5000c50000000003
sdy 5000c50000000002 naa.5000c50000000002
sdz 5000c50000000001 naa.5000c50000000001
```

The inventory reports the **world-wide name** of the unit as its serial
number. This is the defect.

### The interrogation of the unit

```text
$ ./build/ironkeeper-red device inspect --wwn 5000c50000000001 \
      --smart --capacity --allow-wake --json
exit status: 3
attribution: {'status': 'refused', 'reason': "the SMART response reports the
  serial number 'SYNTH001', which is not the serial number of the selected
  device; the evidence is unbound"}
completeness: {'status': 'partial', ...}
```

### The capacity command

```text
the capacity command did NOT execute
```

The continuation mechanism behaved exactly as it is designed to behave:
the refused attribution prevented the capacity command. The mechanism is
correct; the defect is in the discovery that produced the contradiction.

## The unit suite against the predecessor behaviour

```text
FAIL storage-scsi-serial (7 of 33 checks failed)
  - the unit serial of a SCSI device is the udev-recorded unit serial:
    expected SYNTH001 but got 5000c50000000001
  - the provenance of the unit serial is preserved:
    expected udev:ID_SCSI_SERIAL but got udev:ID_SERIAL_SHORT
  - the generic udev identifier is never the unit serial of a SCSI device
  - a SCSI device without a genuine serial reports no serial:
    expected  but got 5000c50000000001
  - the absent serial is reported as absent
  - a malformed cached page never yields a serial number:
    expected  but got 5000c50000000001
  - a matching SMART serial and world-wide name keep the attribution bound
```

The last failure is the live defect in its shortest form: with the
predecessor behaviour the attribution of a healthy unit is refused.

## The wire-format defect — the correction of this ACT

The decoder of the cached page assumed a **three byte** header, and the
real header of a vital product data page is **four bytes**. The
reproduction restores the predecessor decoder and the predecessor
boundary of the production modules `src/ironkeeper/storage/vpdunit.nim`
and `src/ironkeeper/storage/sysfs.nim`, and it runs the witnesses of
the correction against it:

```text
$ git stash push -- src/ironkeeper/storage/vpdunit.nim \
      src/ironkeeper/storage/sysfs.nim
$ nim c --mm:orc --hints:off --path:src --path:tests/unit \
      --path:tests/contract --path:tests/integration \
      -d:ironkeeperTestSeams -o:build/focus_tests_red build/focus_harness.nim
$ ./build/focus_tests_red
FAIL storage-scsi-serial (9 of 39 checks failed)
  - T: both genuine observations of the unit serial are kept: expected 2 but got 1
  - T: two genuine serial sources that disagree are an identity contradiction: expected icAmbiguous but got icAuthoritative
  - T: expected the contradiction names both sources
  - T: expected a contradicted identity is never selected
  - T: expected a valid cached page decodes
  - T: the padding of the payload is removed: expected SYNTH001 but got
  - T: expected the invented three byte header is refused
  - T: a valid cached page without a udev record yields the unit serial: expected SYNTH001 but got
  - T: the provenance of the cached page is preserved: expected vpd:page_0x80 but got
```

The failures are the defects themselves:

* the four byte header of the real page is **refused** by the
  predecessor decoder, so the cached page never yields a unit serial;
* the cached page is not an observation at all, so the udev-recorded
  unit serial is the only observation and a genuine disagreement
  between the two sources is **not** a contradiction;
* the invented three byte header is **accepted** by the predecessor
  decoder, which is the compatibility format that must not exist.
