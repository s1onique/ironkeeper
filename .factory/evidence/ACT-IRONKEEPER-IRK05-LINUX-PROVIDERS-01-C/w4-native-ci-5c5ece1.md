# W4 — native qualification at `5c5ece1`: published, read to terminal conclusion, not green

This record is the terminal observation of the runs this session started. Nothing in
it is inferred from a wrapper exit: every row below was read from the GitHub API at a
point where the run had reached `completed`.

## What was published

The uncommitted corrections were committed as `5c5ece1f947d81b161a7bc9d9746d2c4288c2ed2`
and pushed to the designated branch:

```
5036fc1..5c5ece1  act/ironkeeper-device-ownership-safety-01 -> act/ironkeeper-device-ownership-safety-01
```

`refs/heads/main` was **not** advanced and nothing was merged — it still reads
`981b5c77a6438b8846ab3ac91471a9abb591a42a`.

## RUN IDS — both runs reached a terminal conclusion

| Workflow | Run id | Subject | Status | Conclusion |
| --- | --- | --- | --- | --- |
| `ci` | `47554831413` | `5c5ece1` | completed | **failure** |
| `kernel-qualification` | `47554831433` | `5c5ece1` | completed | **failure** |

Both were triggered at `2026-12-05T18:37:36Z` by the push above.

## `ci` run `47554831413` — job matrix

| Job | Job id | Conclusion |
| --- | --- | --- |
| secret scan | `145782553322` | **success** |
| build and test (amd64) | `145782553591` | **success** |
| build and test (arm64) | `145782553549` | **success** |
| validator qualification | `145782553633` | **success** |
| libblkid provider (amd64) | `145782553644` | **failure** — steps 13, 14 |
| libblkid provider (arm64) | `145782553532` | **failure** — steps 13, 14 |

The failing steps on both architectures are step 13 `Run the native libblkid witnesses`
and step 14 `Release the invocation-owned device`. Every earlier step of that job —
including the contract read-back, the header compile and the linkage identity check —
passed, so the provider **is** compiled and linked against the target's real header and
resolves `libblkid.so.1`.

## `kernel-qualification` run `47554831433` — the witnesses now pass, cleanup does not

| Step | amd64 `145782553435` | arm64 `145782553663` |
| --- | --- | --- |
| 1–8 setup, toolchain, deps, allocate, **verify allocation identity**, record expectations | success | success |
| **9 Run the native device-handle witnesses** | **success** | **success** |
| **10 Prove that the mandatory qualification refuses an absent fixture** | **success** | **success** |
| 11 Clean up the invocation-owned block device | **failure** | **failure** |
| 12 Collect diagnostics | success | success |

This is a material advance and it is the direct effect of the privilege correction in
`5c5ece1`. At every previous subject the kernel job failed **at the witness step**,
because the witness ran unprivileged against a root-owned `0600` loop node and could
not open its own fixture. Steps 9 and 10 now succeed on **both** architectures, which
is the first time the native device-handle ABI witnesses have executed to a conclusion
at any commit of this branch. What fails is step 11 — teardown — not observation.

## Defect 1 — the libblkid witness now segfaults (exit 139), and no row answers

The annotation emitted by step 13 itself, byte-identical on amd64 `145782553644` and
arm64 `145782553532`:

```
libblkid witnesses failed exit=139 missing=[^ok   storage-blkid-native
  ^blkid-fixture lvm-pv: outcome=  ^blkid-fixture md-member: outcome=
  ^blkid-gap declared zfs-label: ]  log_lines=12
```

`exit=139` is `128 + SIGSEGV(11)`: the witness process died on a segmentation fault,
not on an assertion. All four promised rows are unanswered.

Two things are established by comparing this against the previous published run
(`46847971042` at `88816b3`, `log_lines=2`):

* **The PCRE startup death is genuinely fixed.** Previously the binary produced two
  lines and exited 1 during module initialisation, before touching a fixture. It now
  produces twelve lines, so the witness starts, links `libblkid.so.1` and reaches the
  fixture work. The `libpcre3` install and the fail-closed `ldconfig` check do what
  they were added to do.
* **A new failure mode is now exposed**, and it is a crash inside the run rather than a
  missing runtime. The four rows do not answer, so the suite never reached its summary.

### The leading suspect is a defect this session's own correction made reachable

`5c5ece1` changed `irk_blkid_library_version()` from treating
`blkid_get_library_version()`'s return as a status to treating it as a version code.
Before that change the function returned `-1` on **every** successful call, so the
copy block below it was **dead code in every real build**. That block is now live:

```c
if (version_cap > 0) {
  version[0] = '\0';                 /* writes through `version` with no NULL check */
  if (version && v) { strncpy(version, v, (size_t)version_cap - 1); … }
}
if (date_cap > 0) {
  date[0] = '\0';                    /* same shape */
  if (date && d) { strncpy(date, d, (size_t)date_cap - 1); … }
}
```

The `version[0] = '\0'` and `date[0] = '\0'` writes are performed **before** the
`if (version && v)` / `if (date && d)` null guards that immediately follow them, so
the guards protect only the `strncpy` and not the preceding store. The Nim caller
(`blkidapi.nim:751`) passes `addr version[0]` and `cint version.len`, which is
non-null for a non-empty buffer — so this is **not** proven to be the crash. It is
recorded as a real ordering defect and as the leading hypothesis, not as an attributed
root cause: job logs answer `403` without a credential and the annotation carries no
stack trace, so the crash is **not attributed** by this session.

## Defect 2 — kernel teardown fails after the witnesses succeed

Step 11 fails on both architectures with only the generic annotation
`Process completed with exit code 1.` — the cleanup step emits no `::error::` of its
own, so its reason is not observable through the credential-free path. The step has
four distinct refusal points (no device allocated; device absent before cleanup;
backing file is not this invocation's; association still present after the bounded
10 s interval; image still bound in `loop-state-after.txt`), and the annotation does
not say which one fired.

The leading hypothesis follows from the same correction that fixed step 9: the witness
now runs under `sudo` because the loop node is root-owned `0600`. Before the change it
could not open the device at all and therefore never held it. Now it opens it, and a
descriptor or child process that outlives the witness would make
`sudo losetup --detach` fail with `EBUSY` — moving the failure from observation to
teardown. This is a hypothesis consistent with the step ordering, **not** an
attributed cause.

## What is claimed and what is not

| Receipt row | Value |
| --- | --- |
| `NATIVE_AMD64_CI` | run `47554831413`, job `145782553591` **success**; libblkid job `145782553644` **failure**; kernel job `145782553435` **failure** at step 11 |
| `NATIVE_ARM64_CI` | run `47554831413`, job `145782553549` **success**; libblkid job `145782553532` **failure**; kernel job `145782553663` **failure** at step 11 |
| `KERNEL_QUALIFICATION_RUN_IDS` | `47554831433` (amd64 `145782553435`, arm64 `145782553663`) |
| `LIBBLKID_NATIVE_QUALIFICATION` | **not passed** — no native libblkid row answered; witness segfaulted |
| `NATIVE_DEVICE_ABI_QUALIFICATION` | **witness steps 9 and 10 passed on both architectures**; the job fails at teardown, so the job verdict is not green |

No emulation, operator-host loop device or unapproved VM was used as a substitute: both
architectures ran on native GitHub Actions runners, which is why `libblkid.so.1`
resolved and the header compile passed on both.

The `zfs-label` row remains a declared gap and did not answer, which is expected and is
not itself a failure.

