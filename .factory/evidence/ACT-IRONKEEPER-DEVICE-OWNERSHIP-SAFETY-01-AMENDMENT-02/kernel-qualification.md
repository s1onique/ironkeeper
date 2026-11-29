# The native kernel qualification of the descriptor path

## What is qualified

The Linux block-device ABI that the safety path depends on, as the
production module `src/ironkeeper/storage/safety/devicehandle.nim` and its
recording layer `src/ironkeeper/storage/safety/devapi.nim` use it:

* `BLKGETSIZE64`, `BLKGETDISKSEQ`, `BLKSSZGET`, `BLKPBSZGET` behind typed
  output pointers, with the width the kernel actually wrote preserved;
* the refusal of an answer whose width is narrower than the ABI writes;
* the refusal of a failed query rather than its initialised zero;
* the exact capacity and both sector sizes of the subject, verified against
  what the operation stated;
* the exclusive acquisition and the classification of a real kernel
  conflict as positive conflicting-claim evidence;
* the release of the descriptor and the refusal of a closed one;
* the refusal of a regular file and of a character device;
* the close-on-exec property of the acquired descriptor.

## The witness and its two halves

`tests/unit/storage_devicehandle_tests.nim` is one suite with two honest
halves.

The **platform-independent half** runs on every platform and pins the width
contract and the mandatoriness of the geometry through the production
recording functions with synthetic answers. It is what makes a reversal of
the width check or of the mandatory geometry fail on a workstation, not
only on a Linux runner.

The **native half** runs only on Linux and only against a block device that
the invocation allocated. Its expectations come from an environment
variable `IRONKEEPER_TEST_BLOCK_EXPECTATIONS` naming a strict-JSON file that
CI writes **from the kernel's own interfaces**, before Ironkeeper observes
anything:

| Expectation | The kernel interface it comes from |
|---|---|
| `device_number` | `/sys/class/block/<name>/dev` |
| `disk_sequence` | `DISKSEQ=` in `/sys/class/block/<name>/uevent` |
| `capacity_bytes` | `size` of the same directory, in 512-byte sectors — a different kernel interface from `BLKGETSIZE64` |
| `logical_sector_size`, `physical_sector_size` | `queue/logical_block_size`, `queue/physical_block_size` |
| `backing_file`, `backing_inode` | the loop allocation of the invocation and `stat -c %i` of its image |

The witness also compares its own ioctl answers with those sysfs values
directly (`sysfsOracle`). A witness that merely agreed with itself would
therefore fail rather than pass.

## Mandatory mode

`IRONKEEPER_KERNEL_QUALIFICATION=mandatory` makes the native half a gate:
without the fixture of the invocation the suite **fails**, and the workflow
runs exactly that refusal as a negative control and requires the failing
exit status. A mandatory qualification never produces a success receipt from
an unrun witness.

## How CI executes it

`.github/workflows/kernel-qualification.yml`, on native `amd64` and `arm64`
Linux runners:

1. allocate a 64 MiB sparse image and bind it with `losetup --find --show`
   (a free device, never a reused one) and record the identity;
2. verify that the allocated device reports the image of this invocation;
3. write the strict-JSON expectations file from sysfs and `uevent`, as above;
4. run the suite with `IRONKEEPER_TEST_BLOCK_DEVICE`,
   `IRONKEEPER_TEST_BLOCK_NAME`, `IRONKEEPER_TEST_BLOCK_EXPECTATIONS` and
   `IRONKEEPER_KERNEL_QUALIFICATION=mandatory`, and require the line
   `ok   storage-devicehandle` in the log;
5. run the same binary with the fixture removed and require a **non-zero**
   exit and the refusal message;
6. detach **only** the device this invocation allocated, after verifying its
   backing file again. There is no global loop cleanup and no runner disk is
   ever touched.

## Local reproduction on a Linux host

```sh
nim c --mm:orc -d:ironkeeperTestSeams --path:src --path:tests/unit \
  -o:build/devicehandle_tests tests/unit/storage_devicehandle_tests.nim

sudo truncate -s 64M /tmp/irk-fixture.img
device=$(sudo losetup --find --show /tmp/irk-fixture.img)
name=$(basename "$device")
cat > /tmp/irk-fixture.json <<EOF
{"schema_version":"1","backing_file":"/tmp/irk-fixture.img",
 "backing_inode":"$(stat -c %i /tmp/irk-fixture.img)",
 "device_number":"$(cat /sys/class/block/$name/dev | tr -d '[:space:]')",
 "disk_sequence":"$(sed -n 's/^DISKSEQ=//p' /sys/class/block/$name/uevent)",
 "capacity_bytes":"$(( $(cat /sys/class/block/$name/size) * 512 ))",
 "logical_sector_size":"$(cat /sys/class/block/$name/queue/logical_block_size)",
 "physical_sector_size":"$(cat /sys/class/block/$name/queue/physical_block_size)"}
EOF
IRONKEEPER_KERNEL_QUALIFICATION=mandatory IRONKEEPER_TEST_BLOCK_DEVICE=$device \
  IRONKEEPER_TEST_BLOCK_NAME=$name IRONKEEPER_TEST_BLOCK_EXPECTATIONS=/tmp/irk-fixture.json \
  ./build/devicehandle_tests
sudo losetup -d "$device"
```

## The outstanding native discriminators, one by one

Section 4 of the amendment lists the native discriminators that must be
settled. Each is recorded here with the state that the **current tree**
actually supports; nothing below is claimed on the strength of a workflow
that has not run.

| Discriminator | State in this subject | Where it would be established |
|---|---|---|
| Native `devapi.nim` and the corrected ioctl types | **Present.** The declarations are the platform ones, the answer widths are pinned, and the width witnesses fail when the declaration is widened. | `tests/unit/storage_native_tests.nim`, mutation cases `native-flags` and `native-answer-width` |
| Actual permissions for the native witness | **Open.** The job allocates the fixture as root and runs the witness as the runner user; what is not present is a witness that demands an actual `EACCES` from the kernel. | `tests/unit/storage_devicehandle_tests.nim` under the mandatory fixture, plus a root-owned unreadable node created by the job |
| Required permission refusal in the permission witness | **Open.** The present permission witnesses assert the platform flag values, which is a compile-time/ABI statement and not an observed refusal. | as above |
| Descriptor inheritance across exec | **Partly established.** `O_CLOEXEC` is asserted in the flags of the acquisition and the close-on-exec flag is pinned to the target-platform value; no witness execs a child and shows that the handle descriptor is absent from it. | a fork/exec witness in the mandatory fixture run |
| Actual C memory boundary | **Open.** The buffer length, the answer width and the trailing-content refusal are witnessed at the Nim level; the bound that the native layer imposes on the C buffer has not been exercised against a real kernel. | the mandatory fixture run on a Linux runner |
| Loop allocation identity verified before use | **Established in the job.** The allocation step records the backing file, its inode, the device number, the disk sequence and the sector geometry, and the following step re-verifies that identity before any witness runs. | `.github/workflows/kernel-qualification.yml`, steps *Allocate the invocation-owned block device* and *Verify the allocation identity* |
| Loop allocation identity verified during cleanup, and cleanup failing on unresolved ownership | **Established in this subject** (commit `90a0cbf`). The cleanup step now **fails the job** when the invocation allocated no device, when the device disappeared before cleanup, when its backing file is not the allocation of this invocation, or when the node is still present after the detach. | `.github/workflows/kernel-qualification.yml`, step *Clean up the invocation-owned block device* |
| An actual successful guarded no-op consumer | **Open.** The suite proves the refusals; it does not yet prove one successful guarded consumer against a real node. Only invocation-owned synthetic block devices are authorised, so this belongs to the fixture run. | the mandatory fixture run |
| Revocation of an acquired capability | **Open** at the kernel level. Revocation is witnessed at the type boundary (a revoked capability is no longer accepted by the consumer entry point), but not against an acquired descriptor. | the mandatory fixture run |
| Refusal when ownership or maintenance authority changes before consumer entry | **Established at the authority boundary** (the revalidation witnesses); **open** against a real descriptor. | the mandatory fixture run |

A missing-device refusal is **not** treated as evidence for any row above:
the negative control exists only to show that the mandatory mode fails
closed, never to qualify the capability lifecycle.

## The status of this subject


The workflow is **prepared and strengthened**, and no run of it exists for
this subject: the workspace cannot push (the remote refuses the public key,
as recorded in the predecessor's receipt) and no workflow was submitted from
here. The native half was therefore **not executed** by this ACT; it was
type-checked, and its platform-independent half was executed on the
workstation. No kernel-qualification run ID is claimed.