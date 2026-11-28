# The live re-qualification of the operator

The live acceptance is executed by the **operator**. The development
agent is not authorised to run any live physical storage operation.

## The procedure

1. Obtain the qualified Linux executable and verify its SHA-256 digest
   against `executable-identity.txt` of the CI artefact, **before** it
   is run.

2. Run the passive inventory and compare the unit serial of every SAS
   disk with the unit serial that the kernel itself cached for the unit:

   ```sh
   ironkeeper inventory list --json
   udevadm info --query=property --name=/dev/sdX | grep -E 'ID_SCSI_SERIAL|ID_SERIAL'
   # the cached page 0x80 of the unit, as the kernel cached it:
   cat /sys/class/block/sdX/device/vpd_pg80 | xxd
   ```

   The cached page carries the **four byte header** of a vital product
   data page: the peripheral qualifier and device type, the page code
   `0x80`, the two byte payload length and the payload. The unit serial
   is the payload of that page without its padding.

   The procedure is **passive**: it reads the cached sysfs page that the
   kernel already holds and it issues **no** SCSI INQUIRY to the device.
   An `sg_inq -p 0x80` would be an active command against the disk, and
   the discovery under qualification never issues one.

   The expected result is that `device.serial` of a SAS unit is the
   **unit** serial of the logical unit — the serial of the page 0x80 —
   and that it is **not** the world-wide name of the unit. A unit
   without a genuine unit serial reports an absent serial, and the
   world-wide name is preserved.

3. Interrogate one healthy SAS unit, exactly as in
   [LAB-IRK-SAS-INVENTORY-01](../../../../docs/labs/LAB-IRK-SAS-INVENTORY-01.md):

   ```sh
   ironkeeper device inspect --wwn "$EXPECTED_WWN" --smart --capacity \
     --allow-wake --evidence-dir "$EVIDENCE_PARENT" --json
   ```

   The expected result is `attribution.status = bound` and
   `completeness.status = complete`, and the capacity command **does**
   execute.

4. Cross-check the serial of the SMART response with the serial of the
   inventory. They must be the same string.

5. The quarantined unit of the earlier inspection is **not** to be
   touched. The synthetic fixture of this ACT reproduces its behaviour
   (the tools exit with the status of the failed open while the
   documents they print claim a successful execution), and the
   expectation is that Ironkeeper reports the acquisition as `partial`.

## The acceptance criteria

* The inventory reports the unit serial of every SAS unit, and never the
  world-wide name of a unit as its serial number.
* A unit whose genuine serial sources disagree is refused, and no
  observation is taken of it.
* The attribution of a healthy unit is bound, and the capacity command
  executes.
* The continuation mechanism is unchanged: a refused attribution still
  prevents every subsequent active command.

## The status of the live acceptance

**PENDING.** The development agent performed no live physical storage
operation, opened no device, started no self-test and changed no power
state.
