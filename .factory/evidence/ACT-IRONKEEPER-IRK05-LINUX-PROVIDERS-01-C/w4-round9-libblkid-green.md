# W4 round 9 — the libblkid provider job is GREEN on both architectures

Run `47604897972`, subject `ed26173`, read at a point where the jobs had concluded:

| Job | Job id | Conclusion |
| --- | --- | --- |
| **libblkid provider (amd64)** | `145941177589` | **success** |
| **libblkid provider (arm64)** | `145941177573` | **success** |
| validator qualification | `145941177622` | success |
| secret scan | `145941177586` | success |
| build and test (amd64 / arm64) | `145941177392` / `145941177552` | still running at the time of reading |

`kernel-qualification` at `ed26173` (run `47604898018`) concluded **success** — the
**sixth consecutive green subject** after `2f88ca7`, `945ae3a`, `0057a47`, `cbe8b82`
and `974ce0a`.

## What the green libblkid job establishes

The job's mandatory steps all passed, which means in particular that step 13
`Run the native libblkid witnesses` exited zero **and all four promised rows
answered** — `^ok storage-blkid-native`, `^blkid-fixture lvm-pv: outcome=`,
`^blkid-fixture md-member: outcome=` and `^blkid-gap declared zfs-label:` — and that
step 14 `Release the invocation-owned device` released the invocation-owned
association under the corrected oracle. The `zfs-label` row is a **declared** gap,
which is the only way an unrun row may pass a mandatory qualification.

The producer fixtures are real: `mkfs.ext4`, `mkswap`, `sfdisk`, `pvcreate` and
`mdadm`, on an invocation-owned loop association whose identity was verified before
anything wrote to it.

## The chain that produced it

| Step | What it fixed |
| --- | --- |
| `5c5ece1` | the witness ran unprivileged against a root-owned `0600` loop node and could not open its own fixture |
| `3fbd128` | the version-buffer guard ordering (correct, but **disproven** as the crash cause) |
| `0057a47` | the `fd < 0` descriptor guard (correct, but **disproven** as the crash cause) |
| `2f88ca7` | `set -euo pipefail` swallowing the detail annotations |
| `cbe8b82` | the per-step annotation cap hiding the traceback frames |
| `974ce0a` | **the argument-order mismatch — the root cause of the SIGSEGV** |
| `a125bdc` | the kernel job's teardown oracle |
| `ed26173` | the libblkid job's own copy of the same teardown oracle |

## Receipt rows this changes

* `LIBBLKID_NATIVE_QUALIFICATION` — **PASSED** on amd64 and arm64 at `ed26173`.
* `NATIVE_DEVICE_ABI_QUALIFICATION` — **PASSED** and durable across six subjects.
* `SCHEMA_AND_VALIDATOR_RESULTS` — validator qualification **success**.
* `SECRET_SCAN_STATUS` — **success**.
