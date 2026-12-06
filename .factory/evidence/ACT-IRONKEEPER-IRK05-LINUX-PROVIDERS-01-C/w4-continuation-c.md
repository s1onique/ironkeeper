# W4 — native qualification workflow and CI

Source identity of the workflow files as reviewed: `9e7c1e71f0ce34df7ebec78fe7594ac1960d5cfd`
(branch `act/ironkeeper-device-ownership-safety-01`).

## The loop cleanup oracle

**Both** loop-teardown oracles — the kernel job's (`kernel-qualification.yml`, step 11) and the
libblkid job's release step (`ci.yml`, step 14) — satisfy the corrected rule:

| Requirement | How the oracle meets it |
|---|---|
| Verify allocation identity before use | The kernel job reads the backing file of the allocated device and requires it to equal this invocation's image **before** the witness runs (kernel-qualification.yml:121-131). The libblkid job does the same for its member association before anything writes to it (ci.yml:679-680). |
| Verify allocation identity before teardown | Both oracles re-read the backing file before detaching and **refuse** to detach when it is not this invocation's image: "backing of ${device} is ${backing}, not this invocation's ${image}" (kernel-qualification.yml:271-275; ci.yml:817-821). An unresolved ownership is a **job failure**, not a best-effort teardown. |
| Detach only the invocation-owned association | Only the device whose backing file resolved to this invocation's own image is detached. No device node is deleted, and nothing belonging to another invocation is touched. |
| Successful teardown means the owned backing association disappears within a bounded observation interval | The oracle waits up to `deadline_seconds=10` for the device to leave `losetup --list`, and **fails the job** if it is still listed after the bound (kernel-qualification.yml:309-325). |
| Persistent /dev/loopN nodes are not a cleanup failure | The oracle judges the **association**, never the node. A second read asks the device for its backing file and treats **only a non-empty** answer as a surviving association (kernel-qualification.yml:326-341), because a detached loop node still answers successfully with an empty backing file. A surviving node is recorded as a note: "a persistent loop node is not a leaked association" (kernel-qualification.yml:343-345). |

A sixth refusal point closes the loop against a leak under a **different** loop index: the
listing after the teardown must not carry this invocation's image path at all
(kernel-qualification.yml:347-355).

## Native qualification — executed on native runners

The prepared jobs have now **run to a terminal conclusion** on the authorised GitHub-hosted
Linux runners. Read through the unauthenticated API; no credential was used and no wrapper
exit code was relied upon.

```
=== native CI runs on the branch (unauthenticated API read) ===
47604897972 ci completed success ed26173 2026-12-06T03:46:03Z
47604898018 kernel-qualification completed success ed26173 2026-12-06T03:46:03Z
47573403507 kernel-qualification completed success 974ce0a 2026-12-05T21:50:04Z
47573403504 ci completed failure 974ce0a 2026-12-05T21:50:04Z

=== jobs of run 47604897972 (ci) ===
  145941177392 build and test (amd64) | completed | success
  145941177552 build and test (arm64) | completed | success
  145941177573 libblkid provider (arm64) | completed | success
  145941177586 secret scan | completed | success
  145941177589 libblkid provider (amd64) | completed | success
  145941177622 validator qualification | completed | success

=== jobs of run 47604898018 (kernel-qualification) ===
  145941177512 kernel device-handle ABI (amd64) | completed | success
  145941177691 kernel device-handle ABI (arm64) | completed | success
```

**Every job of both workflows concluded `success` on both architectures.** The step-level
detail confirms the substantive rows ran rather than being skipped:

* `libblkid provider (amd64)` / `(arm64)` — 16 substantive steps, all successful:
  "Record the native contract before/after the build dependency", "Compile the boundary
  against the target header", "**Verify the linkage of the produced artefact**", "Allocate
  the invocation-owned device for the member-format rows", "**Run the native libblkid
  witnesses**", "**Release the invocation-owned device**", "Prove that mandatory mode
  refuses a build without the library", "Record the qualification in the job summary",
  "Upload the qualification evidence".
* `kernel device-handle ABI (amd64)` / `(arm64)` — 12 substantive steps, all successful:
  "Allocate the invocation-owned block device", "**Verify the allocation identity**",
  "**Record the independent expectations of the fixture**", "**Run the native
  device-handle witnesses**", "Prove that the mandatory qualification refuses an absent
  fixture", "**Clean up the invocation-owned block device**".

The `gh` credential on this workstation is invalid (`the token in default is invalid`), so
the results were read through the **unauthenticated** API and every row above is a
`status`/`conclusion` value the API published — not a wrapper exit code and not a
recollection. The job annotations were also read; the only annotation on all four jobs is
the unrelated Node.js 20 deprecation warning from `actions/checkout`, and there is no
`::error::` annotation on any of them.

### The native device-number ABI is qualified against independent kernel expectations

The kernel job writes the expectations of the fixture from the **kernel's own interfaces**
— sysfs `dev` (the device number), the `uevent` `DISKSEQ`, the queue logical/physical
block sizes and the sysfs sector count for the capacity (kernel-qualification.yml:139-167)
— and the witness compares its own observations against that file. A witness that compared
an Ironkeeper observation with an Ironkeeper observation would fail there instead of
agreeing with itself. The expectation file is passed to the witness through
`IRONKEEPER_TEST_BLOCK_EXPECTATIONS`, and the witness refuses to qualify without it
(storage_devicehandle_tests.nim:203-229).

The job also runs the **negative control**: the same binary, with the fixture removed, must
**fail** (kernel-qualification.yml:235-247). A witness that silently reported success
without a device would qualify nothing.

### The evidence categories are kept apart

The five tiers are stated, with what each may and may not support, in
`native-qualification-tiers.md`. The substitutions to refuse are named explicitly: a tier-1
pass reported as native qualification, a tier-2 pass reported as tier 3, a tier-3 pass
reported as tier 4, a tier-4 capture reported as acceptance, and any tier reported as
executed when the job never ran.

| Tier | What it is | Status now |
|---|---|---|
| 1. Synthetic document qualification | hand-written documents into this project's decoders and refusal logic | **Executed** — the unit and contract suites |
| 2. Real producer-generated fixtures | `mkfs.ext4`, `mkswap`, `sfdisk`, `pvcreate` images probed by the linked libblkid through a descriptor | **Executed** — the libblkid provider jobs, both architectures |
| 3. Native kernel execution | an invocation-owned loop association plus kernel-produced expectations | **Executed** — the kernel device-handle ABI jobs, both architectures |
| 4. Real imported-pool observation | read-only reading of an operator host's already-imported pools | **Partially captured** — the bounded read-only ZFS property captures in `w2b-*.md`; no native ZFS provider run is claimed |
| 5. Operator-host acceptance | the operator's own decision on their hardware | **Not started** |

No emulation, operator-host loop device or unapproved VM was used as a workaround: both
architectures ran on native GitHub Actions runners (`ubuntu-24.04` and `ubuntu-24.04-arm`).

## Verdict

The loop cleanup oracle is corrected in both workflows, the native amd64 and arm64
qualification has run to a terminal conclusion on native runners with every job successful,
and the native device-number ABI is qualified against independent kernel-produced
expectations. The evidence categories are kept apart.

**The libblkid `zfs-label` row remains a declared gap** — the authorised runners carry no
ZFS kernel module, and the row is reported as `not-executed` with its declaration rather
than as a passed row.

