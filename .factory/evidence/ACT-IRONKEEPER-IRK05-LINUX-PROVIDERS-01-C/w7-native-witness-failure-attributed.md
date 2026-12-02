# W3/W4 — the native witness failures are now attributed: a dlopen'd PCRE1 runtime

Subject of this record: `88816b3eb44494e987c0090fa6bd24b93f22fceb`
(published tip of `act/ironkeeper-device-ownership-safety-01`; `refs/heads/main`
unchanged at `981b5c77a6438b8846ab3ac91471a9abb591a42a`).

## What was unresolvable before

For five subjects the two native jobs failed with no readable reason:

* `libblkid-qualification` step 13 `Run the native libblkid witnesses` →
  `Process completed with exit code 1`, step 14 `Release the invocation-owned
  device` → exit 1, step 15 skipped;
* `kernel-qualification` `Run the native device-handle witnesses` → failure at
  every observed commit including `main`.

Job logs and uploaded artefacts answer `403` without a credential, so the reason
was not observable from this session. Two leads were held, and **both were
wrong**:

* "the CI greps for `outcome=` / `declared_gap=` while the witness prints
  `describe(probe)`" — `describe()` does emit `outcome=` first
  (`tests/unit/storage_blkid_native_tests.nim:139`), so the row patterns were
  already correct;
* "the `md-member` row reads `probe.records[0]` unconditionally and aborts the
  suite, leaking the MD array and failing step 14" — that index bug is real and
  is fixed below, but it was **not** the observed failure: no row had printed at
  all when the binary died.

## The change that made it observable

Annotations, not logs, are readable without a credential:

```
GET /repos/s1onique/ironkeeper/check-runs/{job_id}/annotations   → 200, unauthenticated
GET .../jobs/{job_id}/logs                                       → 403
```

Step 13 was rewritten so that a failing witness **names its own reason**:

* `status=$?` after a bare failing command under `set -euo pipefail` was dead
  code — the step ended at the binary, so the row assertions never ran and only
  an exit code survived. The status is now captured with `|| status=$?`;
* every promised row is checked whether or not the binary exited cleanly, and a
  row that did not answer is listed by name;
* the exit status, the missing rows, the line count and the tail of the witness
  log are emitted as `::error::` annotations and into `$GITHUB_STEP_SUMMARY`,
  and `witness-failure.txt` joins the uploaded artefacts.

`kernel-qualification` had the worse version of the same bug: the witness output
was piped through `tee`, which hides the witness exit status behind the status of
`tee`, and the step then ended in a bare `grep -q`. It now captures the status,
keeps the `^ok   storage-devicehandle` assertion, and annotates the same way.

## What the annotations said (run `46847971042` at `88816b3`)

libblkid jobs `143345024050` (amd64) and `143345024536` (arm64) — byte-identical
annotations on both architectures:

```
[failure] libblkid witnesses failed exit=1
          missing=[^ok   storage-blkid-native
                   ^blkid-fixture lvm-pv: outcome=
                   ^blkid-fixture md-member: outcome=
                   ^blkid-gap declared zfs-label: ]  log_lines=2
[failure] witness log: could not load: libpcre.so(.3|.1|)
[failure] witness log: (compile with -d:nimDebugDlOpen for more information)
[failure] Process completed with exit code 1.
```

`log_lines=2`: the binary produced exactly those two lines and no witness row.
It died during module initialisation, before the first fixture was touched —
which is also why step 14 still failed: no MD array had ever existed, the process
had simply exited at startup and left the step-12 association unreleased.

## Root cause

`std/re` enters the binary graph through the pinned JSON-Schema validator:

```
jschema/src/jschema.nim:25   import std/[json, tables, sets, math, unicode, re, strutils]
```

Nim 2.2.4 compiles `system/cper.nim`, whose PCRE binding **dlopens** the library
at module init: the generated object in the local build cache is
`…/nim-2.2.4/lib/stdlib/system/cper.nim.c` and it carries the candidate names
`libpcre.so(.3|.1|)`. Ubuntu 24.04 runner images on both architectures ship PCRE2
only, so the load fails and the process exits 1 before `main` runs.

Three consequences, and together they are why this stayed invisible:

1. **`ldd` cannot see it.** Step 11 `Verify the linkage of the produced artefact`
   passed on every subject and correctly reported `libblkid.so.1` together with
   zero `blkid_do_wipe`/`blkid_wipe_all` references. Link closure is not
   dynamic-load closure, and the native jobs only ever examined link closure.
2. **The dependency was already documented.** `docs/architecture/overview.md`
   lists `libpcre3` in the dependency table (line 795) and has the section *The
   PCRE runtime dependency* (lines 851–868), which states that Nim's `std/re`
   loads `libpcre.so.3` at run time, that `apt-get install -y libpcre3` is
   required, and that `ldconfig -p | grep -i pcre` must run before the build.
3. **`build-test` obeyed that document; the native jobs did not.** `ci.yml` has a
   step *Install the PCRE runtime dependency* for the build job. Neither
   `libblkid-qualification` nor `kernel-qualification` installed it. That single
   omission is sufficient to explain **both** native witness failures, including
   every `kernel-qualification` failure at `main` — which is why that failure was
   never a branch regression, and why six kernel runs failed identically while
   four earlier steps of that job passed.

## What was published

* `libblkid-qualification` installs `libpcre3` for the reason the documentation
  already gives, then **fails closed** if `ldconfig -p` has no `libpcre.so.3`: an
  unavailable runtime must be named before four minutes of build, not after a
  witness step that can only print an exit code.
* `kernel-qualification` gets the same install and the same fail-closed check.
* `tests/unit/storage_blkid_native_tests.nim`: the `md-member` row no longer
  reads `probe.records[0]` without checking `records.len` — an `IndexDefect` is
  not an assessment, it ends the suite and leaks the array that row started — and
  it now asserts `the MD array this witness started is stopped again`, because an
  effect that outlives the witness is a witness failure, not a log note. A
  library that publishes no candidate for `mdadm` output now fails that row
  explicitly instead of crashing it.
* `Release the invocation-owned device` stops the array this invocation named
  (`/dev/md/irk-blkid-witness`) before detaching, so a leaked array reads as a
  leaked array instead of as an unexplained `EBUSY` teardown failure, and the
  leak is announced by annotation rather than hidden.

Nothing was weakened: the same mandatory mode, the same four row patterns, the
same declared-gap rule, the same zero-count assertions on the wipe interfaces and
the same mandatory-mode refusal step all remain in force.

## Local validation of the new oracle (three-way, against the real step script)

The step script was extracted from `ci.yml` and executed against three synthetic
witness binaries:

| scenario | step exit | failure artefact | annotations |
|---|---|---|---|
| binary exits 1 after one row | 1 | yes | 3 — names `^ok   storage-blkid-native` and `^blkid-fixture md-member: outcome=` as unanswered |
| binary exits 0 but the `md-member` row never answered | 1 | yes | 3 — names exactly that row |
| every promised row answered | 0 | no | 0 |

The assertions therefore bite in both directions: the middle scenario proves a
missing row cannot pass silently, and the last proves the step is not
permanently red. Both workflows parse under `yaml.safe_load`, and all 24 `run:`
blocks of `libblkid-qualification` and `kernel-abi` pass `bash -n`. Locally
`nim c -d:ironkeeperTestSeams tests/unit/all_unit_tests.nim` builds
(`BUILD_EXIT=0`, zero `Error:` lines) and the suite runs green —
`ok storage-blkid-native (14 checks)`, `ok storage-ownership (396 checks)`,
`RUN_EXIT=0`. On macOS the PCRE dylib resolves, which is precisely why this
defect never appeared in local qualification.

## What is still not claimed

* **No native witness row has passed yet.** The PCRE install lands on the subject
  pushed after `88816b3`; its run is the next observation. Until that run is read
  to a terminal conclusion, `LIBBLKID_NATIVE_QUALIFICATION` and
  `NATIVE_DEVICE_ABI_QUALIFICATION` stay **not passed**.
* Even a passing step 13 leaves step 15 (`mandatory mode refuses a build without
  the library`) to execute natively for the first time — it has been skipped in
  every run so far.
* Whether the production artefact also needs PCRE1 at startup is not re-measured
  here; the architecture document already treats `libpcre3` as a runtime
  dependency of the application, and the residual-signature provider does not
  change that.
* Removing PCRE1 from the executable — replacing the validator's `std/re` path or
  validating schema `pattern` without regex — is a dependency decision with its
  own argument. It is recorded as an open finding, not performed under time
  pressure.
