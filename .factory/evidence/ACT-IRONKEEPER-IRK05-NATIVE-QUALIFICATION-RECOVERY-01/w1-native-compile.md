# W1 — Reproduce and repair the native conditional compilation

## The two defects, and why the ordinary build never saw them

Both live inside `when BlkidBoundaryCompiled:` (`defined(linux) and
defined(ironkeeperBlkid)`), so they are invisible to every build that does not
request the native backend. Nim resolves identifiers in **declaration order**,
so a binding declared later in a `when` branch is not visible to an earlier one.

| # | First use | Declaration was at | Diagnostic |
|---|---|---|---|
| 1 | `detectorSupported`, `c_known_format(name.cstring)` | the FFI block ~27 lines below | `blkidapi.nim(775, 5) Error: undeclared identifier: 'c_known_format'` |
| 2 | `unresolvedWorkerFinished`, `jobFinished(jobToken)` | `proc jobFinished` ~28 lines below | `blkidapi.nim(932, 5) Error: undeclared identifier: 'jobFinished'` |

Defect 1 is the one the reviewer supplied from the kernel jobs. Defect 2 was
**exposed only after defect 1 was repaired** — it is the adjacent native-only
declaration of the same class the ACT ordered inspected, and it would have
produced the next red job.

## Minimal repair

The correction is declaration order and nothing else. In both cases the single
existing binding was moved above its first use with a comment that states the
rule; no signature, no call site, no C helper, no flag and no behaviour changed.

* `proc c_known_format` moved above `proc detectorSupported`, and removed from
  the FFI block that no longer needs to declare it.
* `proc jobFinished` moved above `proc unresolvedWorkerFinished`, and removed
  from the later position.

`git diff --numstat` at the time of the green run: `29 14
src/ironkeeper/storage/safety/blkidapi.nim` (29 added, 14 removed, of which 11
and 9 lines are the explanatory comments). No other file is touched by W1.

## Discriminators

| Discriminator | Evidence |
|---|---|
| Entry implementation fails with the reproduced native diagnostic | `w1-native-compile-red.log`: `(775, 5) Error: undeclared identifier: 'c_known_format'`, `EXIT_STATUS=1` at `4e2214acd` |
| Corrected implementation compiles the formerly failing configuration | `w1-native-compile-green.log`: `EXIT_STATUS=0`, `BUILD_GREEN` |
| Ordinary no-libblkid configuration remains valid | `nim check --os:linux --mm:orc --hints:off -d:ironkeeperTestSeams --path:src src/ironkeeper/storage/safety/blkidapi.nim` → `NO_BLKID_EXIT=0` |
| Absent backend reports unavailable, never a clean observation | `w1-absent-backend.log`: a compiled probe over the production entry points prints `probe_outcome=bkUnavailable`, `probe_performed=false`, `configuration_available=false`, `detector_ext4_supported=false`, `ABSENT_BACKEND_UNAVAILABLE_OK` |

## Environment and limitation, stated exactly

* Host: `Darwin 23.6.0 arm64`; compiler `Nim Compiler Version 2.2.4 [MacOSX:
  arm64]`.
* No Linux host, container runtime or VM is available on this workstation
  (`docker`, `podman`, `colima`, `limactl` all absent), and the GitHub push
  credential is refused (see `w0-reconcile.md` §2). Native Linux execution is
  therefore **not available from this session**, and no green native run is
  claimed.
* The reproduction above uses `--os:linux`, which makes `defined(linux)` true,
  and `--compileOnly:on`, which stops after the Linux code generation step.
  That is a genuine compiler invocation of the failing configuration: it is the
  semantic phase that fails, and it fails with the identical diagnostic and the
  identical source position the review reported from the kernel jobs. It does
  **not** exercise the C compiler against `<blkid/blkid.h>`; that gate remains
  the responsibility of the native CI job and is recorded as pending, not as
  passed.
