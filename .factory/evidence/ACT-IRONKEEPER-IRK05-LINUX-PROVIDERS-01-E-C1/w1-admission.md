# W1 — the admission authority, corrected

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E-C1.

## The four defects this closes

| # | Defect at `802e546` | Correction |
| --- | --- | --- |
| 1 | `acquireAdmissionLock(root, …)` let any caller choose the reservation namespace per call; the production path passed `context.lockRoot` straight through | The production entry point takes **no location**. The namespace is resolved once per invocation from the trusted environment and cached, so a later environment change cannot move a live reservation. A caller-supplied root exists only in the seam-only overload |
| 2 | An arbitrary test lock root was part of the production module's exported surface | `ensureLockDirectory` (the root-taking opener) is compiled only under `-d:ironkeeperTestSeams`; `openLockDirectory` is private and is the only opener the production kernel uses |
| 3 | `ensureLockDirectory` released its descriptor only on the **exception** path; an ordinary `return` inside the component loop leaked the intermediate directory handle | Every exit — ordinary return, verification refusal and exception — is covered by one `finally` that closes the current descriptor unless the successful path handed it over |
| 4 | The record was written but never truncated, so a shorter record left the tail of a longer one on disk | `publishRecord` truncates, rewinds, writes the exact record, reads it back byte for byte and requires EOF immediately after. A file that cannot be truncated, a short write, a mismatched read-back and a trailing byte are each a **refusal** |

Persistent lock files were already retained by `releaseAdmissionLock` and remain
retained; the module documentation that still described an unlink was corrected.

## The production boundary, as witnessed

`tests/unit/storage_devicehandle_tests.nim`, `admissionAuthorityWitnesses`.
Every witness enters through `acquireAdmissionLock(identity)` — the production
entry point, which takes no location — with `IRONKEEPER_STATE_ROOT` naming an
invocation-owned directory.

| Witness | Assertion |
| --- | --- |
| production acquisition | the reservation is taken with no location argument and lands in the deployment namespace |
| whole-disk / partition conflict | an operation on `8:17` whose whole disk is the reserved `8:16` is refused, **conflicting** |
| whole-disk / sibling conflict | an operation on `8:18`, a sibling partition of `8:16`, is refused, **conflicting** |
| exact record | the file's whole content equals `lockRecordBody(identity)` |
| truncation | a long record released, then a short record acquired, leaves exactly the short record |
| namespace non-overridability | after resolution, moving `IRONKEEPER_STATE_ROOT` elsewhere does **not** move the next reservation of the same invocation |

## Results

```
ok   storage-devicehandle (78 checks, 14 ms)     # was 47 checks at 802e546
ok   unit-suites
```

Production type-check (no seams):

```
nim check --mm:orc --path:src src/ironkeeper.nim   -> no Error lines
```

## Non-vacuity (targeted, not the full inventory)

A disposable copy of the source tree at `HEAD` was given the corrected files and
then had **only** the `ftruncate` call removed from `publishRecord`. Recompiled
and run:

```
FAIL storage-devicehandle (1 of 77 checks failed)   # the truncation witness
FAIL unit-suites (1 suite(s) failed)
```

With truncation restored the same suite is green. The truncation witness is
therefore a real discriminator, not a restatement of the writer.

## Qualification restrictions

* All witnesses ran on macOS arm64. The native amd64/arm64 contention half is
  pending and is not claimed.
* The namespace cache is per process, so the cross-process witness is the
  forked-contender witness of the existing correction suite, not a new one.
