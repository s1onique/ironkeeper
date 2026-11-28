# LAB-IRK-SAS-INVENTORY-01 — live SAS inventory qualification

This runbook qualifies the M1 read-only inventory and observation
commands against the live SAS storage host.

The lab host is the existing Proxmox storage host with an HBA and two SAS
expanders. The **operator** executes the commands; the development agent
does not assume access to it.

## Before the run

1. Obtain the qualified Linux executable. The CI build publishes it as the
   artefact `build-evidence-<architecture>`, together with
   `executable-identity.txt`, which records the SHA-256 digest of the
   binary.

   ```sh
   # After downloading and unpacking the artefact:
   sha256sum build/ironkeeper
   # Compare with the digest in executable-identity.txt.
   ```

2. Verify the digest **before** running the binary. A digest that does not
   match means the artefact is not the qualified subject; stop.

3. Check the runtime dependency: the binary links the PCRE runtime
   dynamically (`libpcre.so.3` on Debian and Ubuntu).

   ```sh
   ldconfig -p | grep libpcre
   ```

4. Choose the evidence parent directory. It must already exist; the tool
   never creates the parent and never removes anything from it.

   ```sh
   export EVIDENCE_PARENT=/root/irk-evidence
   mkdir -p "$EVIDENCE_PARENT"
   ```

## Stage A — passive inventory

Run as an ordinary user where possible:

```sh
ironkeeper inventory list --json
```

Compare the observed inventory with the existing Linux tooling:

```sh
lsblk -o NAME,TYPE,SIZE,MODEL,SERIAL,WWN
ls -l /dev/disk/by-id/ | grep -E 'wwn|nvme-eui'
```

Check:

* every physical disk appears exactly once, despite its aliases;
* no partition, device-mapper, RAID, loop or ZFS device appears as a
  physical disk;
* the capacities agree with `lsblk` (both in bytes);
* the world-wide names agree with `/dev/disk/by-id/wwn-*`.

**No SMART or SCSI capacity command may be launched in this stage.** The
passive command opens no physical device and runs no observation tool.

## Stage B — one explicitly selected SAS drive

The operator identifies the expected stable WWN and verifies that the
intended device is safe to interrogate:

```sh
EXPECTED_WWN=0x<wwn>           # supplied locally by the operator
```

Confirm the target before interrogating it:

```sh
ironkeeper inventory list --json | grep -A5 "$EXPECTED_WWN"
```

Then run the inspection:

```sh
sudo ironkeeper device inspect \
  --wwn "$EXPECTED_WWN" \
  --smart \
  --capacity \
  --allow-wake \
  --evidence-dir "$EVIDENCE_PARENT" \
  --json
```

`--allow-wake` is mandatory: a read-only SMART acquisition may wake a
sleeping device.

The `--smart` option requests the **core** SMART acquisition and the
`--capacity` option requests the SCSI capacity acquisition. The core
acquisition runs `smartctl -a --json=ov`, and the capacity acquisition
runs `sg_readcap --readonly --long --json`. No extended log page is
requested in this stage.

Cross-check against the tools directly:

```sh
smartctl -a --json=ov "$DEVICE"
sg_readcap --readonly --long "$DEVICE"
```

Compare:

| Quantity | Ironkeeper | Cross-check |
|---|---|---|
| Device identity | `device.kernel_name`, `device.wwn`, `device.serial` | `lsblk`, `udevadm info` |
| Capacity | `capacity.total_bytes` | `sg_readcap --long` |
| Protection format | `protection.enabled`, `protection.raw_type`, `protection.type` | `sg_readcap --long` |
| SMART health | `device_reported_health` | `smart_status.passed` |
| Temperature | `scsi.temperature_current` | `smartctl -a` |
| Grown defects | `scsi.grown_defect_count` | `smartctl -a` |
| Pending defects | `scsi.pending_defect_count` | `smartctl -l defects` |
| Corrected / uncorrected errors | `scsi.read_corrected`, `scsi.read_uncorrected` | `smartctl -a` |
| Non-medium errors | `scsi.non_medium_errors` | `smartctl -a` |
| Self-test history | `scsi.self_test_log_entries` | `smartctl -a` |

Check the evidence bundle:

```sh
ls -l "$EVIDENCE_PARENT"/*/
cat "$EVIDENCE_PARENT"/*/manifest.json
sha256sum "$EVIDENCE_PARENT"/*/smartctl.stdout
```

The digest in the manifest must match the preserved file.

## Stage B2 — the optional extended observations

The extended observations of a SAS device are optional and are requested
explicitly. Each of them is a separately bounded command, so that a
failing extended observation never removes the core observations:

```sh
sudo ironkeeper device inspect \
  --wwn "$EXPECTED_WWN" \
  --smart \
  --smart-extended \
  --capacity \
  --allow-wake \
  --evidence-dir "$EVIDENCE_PARENT" \
  --json
```

The document carries one **scope record** per scope in its
`acquisition_groups` member. Check:

* the `core_smart` scope is `complete`;
* each requested extended scope is `complete`, or is explicitly
  `partial` with the exit status of the process, or is `unsupported`
  **with positive evidence** in the tool output - an exit status alone
  never establishes an unsupported capability;
* an extended scope is `complete` only when it obtained the quantity
  that it requested: the background scan result, a PHY counter and the
  pending defect count respectively. A scope that reported none of them
  is `partial`, even when the tool exited with the status zero;
* the scopes that were not requested are `not_requested`, and they carry
  **no** exit status;
* every observation carries the scope that produced it;
* the attribution of the collection is `bound`.

A scope that is `partial` is an **explicit classification**, not a
failure of the device: the core observations of the same device remain
in the document and remain `observed`.

The extended observations are cross-checked directly:

```sh
smartctl -i -l background --json=ov "$DEVICE"
smartctl -i -l sasphy --json=ov "$DEVICE"
smartctl -i -l defects --json=ov "$DEVICE"
```

The defect scope reads the **pending** defect list of the device. Its
count is a distinct quantity:

```json
{"scsi_pending_defects": {"count": 1,
  "table": [{"lba": 123456, "accum_power_on_hours": 30000}]}}
```

The pending defect count and the grown defect count are never the same
quantity, and the pending count is never the length of the table. The
table itself is preserved in the evidence of the scope:

```sh
cat "$EVIDENCE_PARENT"/*/smartctl.extended.defects.stdout
```

The evidence bundle of the extended run carries one artefact set per
scope, and the artefacts of one scope never overwrite the artefacts of
another scope:

```sh
ls -l "$EVIDENCE_PARENT"/*/
```

Every public document of the run is validated independently:

```sh
check-jsonschema --schemafile schemas/v1/observation.schema.json obs.json
```

The observation document carries the optional `acquisition_groups`
member. A consumer that validates the documents of this build must use
the schema copy of the same build: the version 1 contract forbids
unknown properties, so the previous copy of the schema rejects a
document that carries the scope records.

## Stage C — the selected SAS fleet

Repeat Stage B **sequentially** for each explicitly selected SAS drive.
Never run two interrogations at once: the active interrogation
concurrency is one.

For each drive, compare the same quantities as in Stage B, and verify
that:

* the protection format is represented correctly, including Type 0 and
  any other format the fleet uses;
* the missing fields are classified honestly, as `unavailable` or
  `unsupported`, never as zero;
* the evidence bundles are internally consistent;
* every public JSON document validates:

  ```sh
  check-jsonschema --schemafile schemas/v1/observation.schema.json obs.json
  ```

The scope records of the extended run are part of that check: the
document validates against the schema copy of the qualified build.

## What must **not** happen

* No self-test may be started, aborted or modified.
* No surface read may be initiated.
* No disk may be qualified, admitted, retired or erased.
* No PHY counter may be reset.
* No Proxmox configuration may be changed.

## What this qualification repeats

This qualification covers the acquisition **granularity**. The operator
repeats the affected live observations only:

* the core SMART and capacity acceptance of the selected device
  (Stage B);
* the optional extended observations of the selected device (Stage B2);
* the inspection of the remaining selected devices (Stage C).

The historical M1 observations are **not** repeated.

## Live acceptance criteria

* The inventory agrees with the independently observed device identities.
* No accidental duplication from aliases.
* No unexpected active interrogation during the passive discovery.
* The explicit inspection produces the correct normalised observations.
* The protection formats are represented correctly.
* The missing fields are classified honestly.
* The core acquisition is complete, and a failing extended observation
  is classified explicitly as `partial` or `unsupported` without
  removing the core observations.
* The evidence bundles are internally consistent, and every scope owns
  its own artefacts.
* All public JSON documents validate.
* No unauthorised storage operation occurred.

## Recording the result

The observations stay **outside** the public repository. Only a sanitised
summary may be committed: the counts, the classifications and the
verdicts, never the serials, the WWNs, the host names or the raw
captures.
