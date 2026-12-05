# W4 round 3 — `2f88ca7`: kernel-qualification is GREEN, and the crash is now located

Both fixes from round 2 were published and read. Run ids: `ci` `47572141053`,
`kernel-qualification` `47572141155`, both at `2f88ca7`.

## Result 1 — kernel-qualification is green on BOTH architectures (blocker resolved)

| Job | Job id | Conclusion |
| --- | --- | --- |
| kernel device-handle ABI (amd64) | `145837155179` | **success** |
| kernel device-handle ABI (arm64) | `145837155377` | **success** |

This is the first green `kernel-qualification` on this branch, and the earlier
`w4-native-ci-published-run.md` records that it had never been green at any commit
including `main`. The cause was the oracle defect found in round 2: a detached loop
device answers `losetup --output BACK-FILE` successfully with an **empty** backing
file, so the second read was failing a correct teardown. The oracle now requires a
non-empty backing file (`a125bdc`).

Consequently `NATIVE_DEVICE_ABI_QUALIFICATION` is now **passed on both architectures**:
the witness steps and the corrected teardown oracle both succeed.

## Result 2 — the annotation fix works, and the crash is now LOCATED

The `|| true` guards added in `2f88ca7` were the cause of the missing context: under
`set -euo pipefail`, a `grep` that matches nothing exits 1, pipefail propagates it and
`set -e` ended the step before the later detail blocks could run. With the guards, check
run `145837155806` now exposes **12** annotations instead of 4, and the tail shows where
the witness died:

```
witness log: .../tests/unit/all_unit_tests.nim(36) main
witness log: .../tests/unit/all_unit_tests.nim(57) all_unit_tests
witness log: Traceback (most recent call last)
witness log: ok   schemapolicy (24 checks, 0 ms)
witness log: ok   qualification (27 checks, 0 ms)
witness log: ok   outputbounds (35 checks, 12 ms)
witness log: ok   config-semantics (16 checks, 0 ms)
witness log: ok   cli-args (15 checks, 0 ms)
witness log: ok   boundedread (23 checks, 0 ms)
```

The first six suites of the binary pass in order — the same order the workstation run
shows — and the process then emits a Nim stack trace and dies on `SIGSEGV`
(`exit=139`) as it enters the `storage-blkid-native` suite. So the crash is **located to
the libblkid native suite's entry**, not to a fixture row: no `blkid-fixture` row and no
`blkid-producer` row was printed, so the binary dies before it builds its first fixture.

`LIBBLKID_NATIVE_QUALIFICATION` stays **not passed** — the crash is located but not
diagnosed, and no native libblkid row has answered.
