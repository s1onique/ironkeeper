# W4 round 11 — the build-and-test jobs are progressing, not hung

Read at the end of this session, run `47604897972`, subject `ed26173`:

| Job | Job id | Started | Current step |
| --- | --- | --- | --- |
| build and test (amd64) | `145941177392` | `2026-12-06T03:46:06Z` | step 12 `Check the storage non-vacuity witnesses` — **in_progress** |
| build and test (arm64) | `145941177552` | `2026-12-06T03:46:08Z` | step 12 `Check the storage non-vacuity witnesses` — **in_progress** |

Steps 13–22 and 44 are `pending`, which is the normal state behind an executing step:
`Fault-inject the production gates`, `Check the CI toolchain bootstrap`, `Check the
requalification decision`, `Check the qualification input integrity`, `Install the
independent schema validator`, `Independent schema validation and cross-check`,
`Release-mode compilation`, `Record the executable identity`, `Collect diagnostics`,
`Upload the build evidence`.

## The jobs are working, not stuck

Step 12 is the storage non-vacuity gate, which compiles mutation variants and runs the
witnesses against them — legitimately long-running. Nothing indicates a hang: the job
has an active step and its successors are queued behind it.

## What this means for the receipt

`FULL_MUTATION_RESULT` is **not** claimed for `ed26173`: the gate that would produce it
is still executing. The `build and test` verdict, and therefore the overall `ci` verdict,
is **not claimed**. Recording this explicitly prevents an in-progress gate from being
read as a passing one.

## Confirmed terminal results at this subject

* `libblkid provider` (amd64 `145941177589`, arm64 `145941177573`) — **success**
* `validator qualification` `145941177622` — **success**
* `secret scan` `145941177586` — **success**
* `kernel-qualification` run `47604898018` — **success**, the sixth consecutive green
  subject
