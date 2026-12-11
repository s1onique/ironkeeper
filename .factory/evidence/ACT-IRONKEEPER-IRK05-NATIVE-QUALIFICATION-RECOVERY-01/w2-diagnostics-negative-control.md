# W2 — Close the native CI diagnostic visibility gap

## The gap, stated exactly

Contrary to first impression, this is a defect, and it was **unnecessary**: it
was caused by GitHub Actions' `runs` shell failing after the first failed step. The gap is in the two native compilation steps, and in both of them.

`ci.yml`, job `libblkid provider`, step *"Compile the boundary against the
target header"* (before this ACT):

```bash
set -euo pipefail
nim c ... > compile-with-blkid.log 2>&1
grep -qE 'Error:' compile-with-blkid.log && exit 1
test -x build/unit_tests_blkid
tail -3 compile-with-blkid.log
```

Under `set -e` the failing `nim c` terminates the shell **immediately**. The
compiler's stdout and stderr are already redirected into
`compile-with-blkid.log`, so nothing is printed; the following `grep`, `test`
and `tail` never run; and the step reports only
`Process completed with exit code 1`. The log file did survive as an artifact,
but a job **log** on GitHub needs a credential to open, and the predecessor
session had none — that is exactly how the `undeclared identifier: 'c_known_format'`
diagnostic reached the reviewer and not the acting session.

`kernel-qualification.yml`, job `kernel device-handle ABI`, step *"Run the
native device-handle witnesses"* had the same shape for its own compile: a bare
`nim c` under `set -euo pipefail`, whose diagnostic went to the step log only.

## The repair

One repository-owned reporting path, `tools/native_compile_step.sh`, used by
both workflows:

```bash
tools/native_compile_step.sh <log> <label> -- <command> [args...]
```

It:

* captures the compiler's exact exit status (never through a pipeline);
* preserves stdout **and** stderr verbatim in the log file the job uploads;
* prints a bounded slice (default 25 lines, hard-bounded to 40) plus the first
  ten `Error:` lines to stderr;
* emits `::error title=native-compile ...` annotations, which are readable on a
  public repository **without a credential**
  (`/check-runs/{id}/annotations`), bounded to 8 error lines and 5 tail lines to
  stay inside the per-step annotation cap;
* writes the same bounded failure summary to `$GITHUB_STEP_SUMMARY`;
* writes `<log>.failure.txt`, which `ci.yml` now uploads alongside the log;
* fails the step when the compiler failed **and** when the compiler exited zero
  but the log carries `Error:`.

Both workflow steps now also refuse a compilation that reports success without
producing its artefact (`test -x ...` with its own `::error` line), and the
kernel job's *"Collect diagnostics"* step now carries `compile-with-blkid.log`
and its failure summary into `kernel-diagnostics.txt`.

Nothing was weakened: the mandatory native qualification steps, the linkage
verification, the witness rows, the absent-fixture refusal and the
absent-library refusal are unchanged.

## The bounded negative control

Executed locally, inside `set -euo pipefail`, so the same shell semantics as the
workflow apply. Full transcript: `w2-negative-control.log`.

| Control | Command shape | Required outcome | Observed |
|---|---|---|---|
| 1 — intentionally failing compilation | `nim c --os:linux --compileOnly` of a source that calls an undeclared identifier | step fails; diagnostic preserved; no success claimed | `step_exit_status: 1`; log contains `broken.nim(3, 21) Error: undeclared identifier: 'c_known_format_missing'`; `success_marker_occurrences: 0` |
| 2 — the corrected native configuration | `nim c --os:linux --compileOnly -d:ironkeeperBlkid` of `src/ironkeeper/storage/safety/blkidapi.nim` | step succeeds and **states** it | `step_exit_status: 0`; `native-compile positive-control: OK` |
| 3 — a tool that exits 0 but printed `Error:` | `sh -c 'echo "... Error: ..."; exit 0'` | step fails anyway | `step_exit_status: 1`; `success_marker_occurrences: 0` |

Mapping onto the four properties the ACT requires of the witness:

1. **Produces a failing workflow step** — control 1: exit status 1 under
   `set -euo pipefail`.
2. **Preserves its diagnostic** — control 1: the error line is in the preserved
   log, in stderr, in the annotation stream and in `*.failure.txt`.
3. **Does not report a successful qualification** — control 1 and control 3:
   the success marker is absent in both; the script has no success path other
   than the explicit `native-compile <label>: OK` it only prints on exit 0 with
   zero `Error:` lines.
4. **Preserves the evidence collection path** — the log file, the
   `*.failure.txt` summary and the step summary are written before the step
   exits, and `ci.yml`'s `if: always()` upload step now lists
   `compile-with-blkid.log.failure.txt` next to `compile-with-blkid.log`.

Control 1 is a genuine negative control of the *reporting path*, not of the
compiler: the failing source is an invocation-owned disposable file in
`/tmp`, and it was never placed in the repository.

## What this does not claim

The controls ran on the workstation (`Darwin 23.6.0 arm64`, Nim 2.2.4). They
prove the reporting path, not a native Linux qualification. Whether a *GitHub
Actions* step in a *Linux runner* shows the annotation requires a run at a
published subject, which this session cannot trigger — see `w3-native-ci-matrix.md`.
That gap is recorded as unavailable, not as passed.
