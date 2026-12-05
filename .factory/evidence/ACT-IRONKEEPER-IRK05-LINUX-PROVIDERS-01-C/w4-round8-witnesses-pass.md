# W4 round 8 — the native libblkid witnesses RUN; the job now fails only at release

Observed through the public run/job pages, which are a different service from the
rate-limited REST API and therefore still readable.

Run `47573403504`, subject `974ce0a`, job `libblkid provider (amd64)` `145841173807`:

```
Annotations 1 error and 1 warning
Release the invocation-owned device  Process completed with exit code 1.
```

The job's **only** error is the release step. Step 13 `Run the native libblkid
witnesses` no longer emits any error annotation.

## What that establishes

Step 13 fails the job only when the witness exited non-zero **or** a promised row did
not answer — and it emits a summary annotation naming `exit=`, the missing rows and
the log line count in that case. At every previous subject it emitted
`libblkid witnesses failed exit=139 missing=[...four rows...] log_lines=12`.

At `974ce0a` that annotation is **absent**, which means the failure block never ran:
the witness exited zero **and all four promised rows answered** —
`^ok storage-blkid-native`, `^blkid-fixture lvm-pv: outcome=`,
`^blkid-fixture md-member: outcome=` and `^blkid-gap declared zfs-label:`.

**The SIGSEGV is gone.** The argument-order defect was the root cause, and the fix in
`974ce0a` removed it. The native libblkid witnesses have executed to a conclusion for
the first time on this branch.

## What still fails

Step 14 `Release the invocation-owned device` — the teardown of the invocation-owned
loop association and the MD array the witness started. This is the same **class** of
defect as the kernel job's step 11, which was an oracle that judged the wrong object.
It is not yet diagnosed: that step, like the kernel one before it, emits no `::error::`
of its own, so which refusal point fired is not observable.

## Receipt rows this changes

* `LIBBLKID_NATIVE_QUALIFICATION` — the witness step **passed** at `974ce0a` on amd64;
  the job verdict is still **failure** because of the release step, so the row is
  recorded as **witnesses passed, job not green**, not as passed outright.
* `NATIVE_DEVICE_ABI_QUALIFICATION` — passed and durable (four consecutive green
  kernel-qualification subjects).
