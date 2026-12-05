# W4 round 5 — `0057a47` published, runs not readable

## The edit

The native witness suite calls `probeDescriptor(cint -1)` to witness that a
descriptor the kernel refuses is neither a completed negative nor a recognised
signature. On a linked build that call reached
`blkid_probe_set_device(pr, -1, 0, 0)` — asking a third-party library to reason
about a handle that names nothing — and the witness died with `SIGSEGV` at the
`storage-blkid-native` suite's entry, before any fixture row printed and before
the `blkid-backend` line reached the log.

`irk_blkid_probe_into` now refuses a negative descriptor **before any library
call**, returning `IRK_BLKID_SET_DEVICE_FAILED` with `EBADF`. That is a boundary
error: never a recognised signature, never a negative probe. The boundary's own
contract is that it probes the already opened, already verified descriptor the
caller holds, and `-1` is not that.

Validated locally: build clean, `storage-blkid-native (14 checks)`,
`storage-invariant (53)`, `storage-ownership (396)`, `unit-suites`, exit 0.
Published as `0057a47`.

## Why this is a candidate and not a root cause

The crash site is consistent with it — the suite's first boundary call is the
refused-descriptor witness, and nothing before it printed — but the traceback
frames that would confirm it have not been read. It is recorded as the leading
candidate, not as an attributed cause.

## The runs could not be read

The GitHub API rate limit for this session is exhausted (0 of 60, reset
`2026-12-05T22:33:04Z`). This session holds no API credential and the ACT forbids
credential reconnaissance, so no other channel was sought. `0057a47` therefore has
**no observation**: whether the guard removes the SIGSEGV is **unknown**.

`LIBBLKID_NATIVE_QUALIFICATION` stays **not passed**, and this record exists so
that an unread run cannot be mistaken for a passing one.

## What remains established from runs that WERE read

* `2f88ca7` — `kernel-qualification` **success** on amd64 (`145837155179`) and
  arm64 (`145837155377`): the first green kernel-qualification on this branch.
  `NATIVE_DEVICE_ABI_QUALIFICATION` is **passed**.
* `2f88ca7` — the libblkid crash context became visible (12 annotations): six
  suites pass, then a Nim traceback and SIGSEGV as `storage-blkid-native` begins.
