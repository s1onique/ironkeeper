# Follow-up — the SCSI non-medium error counter

This is the **optional** counter finding of the ACT. It is not a
blocker for the serial correction, and this ACT does not change the
behaviour of the counter.

## What the implementation reads today

`src/ironkeeper/storage/smartnorm.nim` reads the non-medium error count
from the **root** of the `smartctl` document:

```nim
let nonMedium = member(root, "non_medium_error_count")
```

The repository fixture prints the counter inside the SCSI error counter
log object, so the root-level member is never present and the
observation is honestly reported as `unavailable`:

```text
scsi.non_medium_errors: unavailable (the tool did not report a
non-medium error count)
```

## The recorded representation

The counter that the tool publishes belongs to the **SCSI error counter
log** object of the document, and the human-readable output of the tool
prints the same counter in its own section. The current normaliser
reads a **root-level** member, so the counter that the document carries
is not picked up, and the observation stays `unavailable`.

## The decision of this ACT

The ACT does **not** introduce a field name that was not verified
against the pinned upstream representation, and it does not change the
observation of a counter that the implementation does not read today.
An unavailable counter stays unavailable: it is never a zero, and the
absence is reported honestly.

The targeted follow-up is recorded for the normalisation subsystem
(IRK-04): the non-medium error counter is read from the documented
error-counter-log representation of the pinned `smartmontools` version,
and the witness is the fixture that already prints the counter. That
follow-up is a normalisation change with its own witness and is **not**
part of this ACT.

## The status

**OPEN** — a normalisation follow-up, not a defect of the serial
correction and not a safety finding.
