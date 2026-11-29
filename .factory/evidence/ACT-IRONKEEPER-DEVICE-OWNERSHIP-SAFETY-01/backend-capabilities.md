# The capabilities of the ownership providers

| Provider | Source | Covers | Status |
|---|---|---|---|
| Block graph | `/sys/class/block`, `/sys/dev/block` | device numbers, partition ancestry, holders, slaves, device-mapper identity, MD level | implemented |
| Mount namespaces | `/proc/<pid>/mountinfo`, `/proc/<pid>/ns/mnt` | the mount records of every distinct visible namespace | implemented |
| Swap | `/proc/swaps` | direct swap devices and swap partitions | implemented |
| Metadata probe | `pread` on an opened descriptor | a closed set of residual signatures within 4 KiB + 512 bytes | implemented |
| LVM metadata | — | physical volume signature | **partially covered**: the `LVM2 001` signature is recognised by the metadata probe; the volume-group relationships of an inactive PV are **not** established |
| MD metadata | — | member signature | **partially covered**: the `mdadm 1.x` signature is recognised by the metadata probe; the array relationships of an inactive member are **not** established |
| ZFS membership | — | active pool membership and residual labels | **not covered**: no `zpool`/`zdb` provider was implemented in this milestone |
| Multipath | device-mapper UUID | an aggregate and its paths | **partially covered**: a `mpath-` aggregate is recognised and refused |

## What the uncovered scope means

An uncovered scope is **not** an absence of ownership. A device whose ZFS
membership was not established is reported with an incomplete coverage in
the sources that could not cover it, and an incomplete coverage never
produces an `eligible` decision.

The consequence for the operator is explicit: on this milestone, a
candidate that carries no visible consumer is reported as *indeterminate*
for an intrusive operation, not as *eligible*.

## The tools that were deliberately not used

No `pvs`, `mdadm`, `zpool` or `zdb` invocation was added. The ACT
authorises them, but the qualification of their read-only behaviour, their
exit semantics and their boundedness is a separate piece of work, and an
unqualified tool invocation would violate the fail-closed rule of this
milestone. The residual coverage is reported instead.
