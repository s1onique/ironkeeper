# The open findings and the deferred obligations

## The open findings of this milestone

| Finding | Effect | State |
|---|---|---|
| The ZFS membership and label providers are not implemented | an active or residual ZFS membership is not established; the residual coverage is incomplete and the decision is `indeterminate` | open |
| The LVM and MD metadata providers are limited to their signatures | the volume-group and array relationships of an inactive member are not established; the residual coverage is incomplete | open |
| The residual-signature recognition is a closed list, not `libblkid` | a signature outside the list is not recognised; a negative probe is not an empty disk | open |
| The exclusive acquisition is not exercised on a real kernel device | the `EBUSY` and `EACCES` classification is implemented but not natively qualified | open |
| The metadata probe has no in-process hard deadline | a probe that blocks in the kernel is not interruptible; the probe is bounded in bytes, not in time | open, accepted |
| The mount namespace coverage is not universal | a namespace handle can survive without a visible representative process | open, documented |
| The native CI run of this milestone has not been observed | the native amd64 and arm64 gates are pending | open |

## The deferred obligations that were carried forward

| Obligation | Owner |
|---|---|
| Public-history hardware-identifier privacy disposition | retained separately; no history remediation was authorised |
| Exact nonnegative counter semantics | IRK-08 |
| Durable unresolved-process custody | IRK-06 |
| PCRE1 runtime portability | IRK-10 |
| Full SAS topology | IRK-12 |

## The repairs of the previously deferred entry issues

| Issue | Repair |
|---|---|
| All-zero persistent identifiers | The all-zero ATA WWN, SCSI WWN, NVMe EUI-64, NGUID and the nil NVMe UUID are rejected by the identity reconciliation. The raw observation is preserved, and the sentinel never becomes an authoritative identity. |
| The root descriptor leaked during the directory traversal | `openDirectoryComponents` now closes the root descriptor on the first iteration and on every failure path. |
| The rejection paths that occurred before the cleanup was established | The descriptor that is open at the failure is closed before the failure is reported. |
| The exceptional path during the artefact validation | The exceptional path closes the descriptor that this scope owns, and it closes the root descriptor when the traversal never started. |
| The production-compiled directory-name fault injection | No new fault-injection seam was introduced. The existing test seams remain compile-time isolated: the unit suite is built with `-d:ironkeeperTestSeams` and the production binary is not. |
