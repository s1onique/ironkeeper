# W0 — the review counterexamples, classified

Entry HEAD: `69031ac2939f06ec5718a005cfff1f3ba1d81073`
Branch: `act/ironkeeper-device-ownership-safety-01`

Every item below is classified against the **production modules** of the
entry tree. The classification states what was observed, not what the
review described.

| Item | Classification | Observation |
|---|---|---|
| ABI01 | **reproduced** | `src/ironkeeper/storage/safety/devicehandle.nim` at the entry HEAD called `ioctl(fd, request)` with **no output pointer** and then read a local variable. The kernel wrote nothing into the local, so the value was the initialised zero. Corrected: the C shim now takes an explicit output pointer. |
| ABI02 | **reproduced** | The disk sequence was read into a `uint32` local (`var seq: uint32 = 0`), so a sequence above 2^32 could not be preserved, and the initialised zero could not be distinguished from an observation. Corrected: `uint64` storage, with the support flag. |
| COV01 | **reproduced** | The required provider set did not exist. `OwnershipReport.complete` was a Boolean that the reconciliation wrote and that a caller could write. The ZFS, residual-label, residual-LVM, residual-MD, raw-consumer and residual-signature providers were absent from any coverage vocabulary. Corrected: `src/ironkeeper/storage/ownership/providers.nim` owns the closed provider set and `evaluateCompleteness` derives the completeness. |
| COV02 | **reproduced** | `readSwaps` returned `ok = false` for an unreadable inventory, but the reconciliation added `swap: complete` whenever no swap coverage existed. The executable witness is `cov02-swap-provider.md`. Corrected. |
| COV03 | **reproduced** | `enumerateNamespaces` skipped a process whose namespace link could not be read (`continue`), so an inaccessible namespace was invisible and the coverage stayed complete. Corrected: an unreadable link increments `namespacesInaccessible`. |
| COV04 | **reproduced** | `parseMountInfo` dropped the records beyond `MaxMountRecords` silently; neither the parser nor the coverage reported truncation. Corrected: the parser reports `truncated`, and the coverage carries it. |
| GRD01 | **reproduced** | `acquireGuard` published `granted = true` and the descriptor **before** the post-acquisition revalidation, and the revalidation was a separate caller-driven `revalidate` procedure. Corrected: the guard performs the revalidation itself and publishes an opaque capability only afterwards. |
| GRD02 | **reproduced** | `acquireGuard` accepted the target, the report subject, the registration and the policy version as independent caller-supplied values. A report about another device, a different registration or a different policy version could therefore authorise the acquisition. Corrected: the guard binds the intent to the selected subject and registration and requires the **exact** policy version. |
| PRB01 | **reproduced** | `probeSelectedDevice` opened the canonical path and read from the descriptor without verifying that the descriptor named the selected device. Corrected: the descriptor is verified against the selected device before a read. |
| PRB02 | **reproduced** | `signatures.probe` accepted a short read as a complete read (`result.findings.add classify(first[0 ..< readFirst], 0)`), and a read of zero bytes produced a successful probe. Corrected: a short read is a failure with a reason. |
| PRB03 | **reproduced** | The second probed region (the backup partition-table header at 1 MiB) was read and **discarded**: it was never classified. Corrected: the region is classified. |
| GRF01 | **reproduced** | `BlockNode` carried no registration identity, so two generations of the same device number were indistinguishable in the graph. Corrected: the node carries the `diskseq` registration. |
| GRF02 | **reproduced** | `readDirNames` swallowed an unreadable directory and returned an empty list, so an unreadable `holders` or `slaves` directory became an empty relationship set. Corrected: the read outcome is preserved and the graph is incomplete. |
| SIG01 | **source-confirmed** | The recogniser of `src/ironkeeper/storage/ownership/signatures.nim` is a handcrafted magic-value list. The claimed formats do not match the claimed locations: the XFS superblock magic is at offset 0 of the **filesystem**, not of the partition, the Btrfs magic is at 0x10040, the ext magic is a little-endian `0xEF53` and the LVM2 label is at sector 1 of a **partition**, not of the whole device. The recogniser therefore matches neither the real formats nor their real locations. **Not yet corrected**: the correction belongs to W6 (a qualified libblkid low-level provider), which is not part of this change. The interim correction removes the recogniser's authority: a completed probe now leaves the residual-signature obligation **unsupported**, so it can never establish an absence. |

## The items that are **not** reproduced

None. Every item of the review list was checked against the production
modules of the entry tree, and every one of them was confirmed in the
source.

## What this change does **not** do

The amendment is much larger than the defects that are corrected here.
The following workstreams remain **open** and are recorded as such:

* **W6** — the qualified residual signature provider (libblkid).
* **W7** — the missing ownership providers (ZFS, LVM, MD, multipath,
  raw consumers and maintenance scope).
* **W8** — the ownership and preflight evidence bundles.
* **W10** — the native Linux kernel qualification and the isolated
  block-device fixtures.
* **W11** — the final receipt.

The native ioctl behaviour (ABI01, ABI02) and the native device-handle
witnesses require a native Linux kernel. The source is corrected and the
witnesses are prepared, but they are **not** qualified here: this
workspace is macOS, and the amendment forbids substituting a macOS
equivalent.
