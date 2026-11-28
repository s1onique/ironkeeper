# Non-vacuity

A test that passes whether or not the behaviour it is meant to pin down
is present proves nothing. Every correction of this ACT was therefore
**reversed** in the working tree, the corresponding witness was shown to
**fail**, and the implementation was **restored**. No deliberately broken
implementation is committed.

The reversals below were performed against the production sources of this
ACT. Each one names the file, the change, the witness that failed and
the result of the restoration.

## N1 - the mandatory observation coverage (W4)

Reversal: in `src/ironkeeper/storage/acquisition.nim`, the `require`
procedure no longer sets `result.state = asIncomplete`.

```
$ nim c ... tests/unit/all_unit_tests.nim && ./build/unit_tests
FAIL storage-invariant (2 of 56 checks failed)
FAIL storage-witness  (1 of 82 checks failed)
```

The failing checks are the ones that assert that an unfulfilled
mandatory observation is not complete. The implementation was restored
from a saved copy and the suite returned to green.

## N2 - the continuation authority (W3)

Reversal: in `src/ironkeeper/cli/storage.nim`, the refusal of the
continuation after a contradictory tool-reported identity was removed.

```
$ sh tools/build.sh && ./build/integration_tests
FAIL storage-integration (2 of 89 checks failed)
```

The failing checks are the compiled-CLI witnesses that assert that the
capacity command never executed after a refused attribution. The
implementation was restored and the suite returned to green.

## N3 - the runtime manifest validation (W1)

Reversal: in `src/ironkeeper/storage/evidence.nim`, the validation of the
manifest against the evidence contract was disabled.

```
$ nim c ... tests/unit/all_unit_tests.nim && ./build/unit_tests
FAIL storage-invariant (1 of 55 checks failed)
```

The failing check is the one that asserts that an invalid manifest is
not published. The implementation was restored and the suite returned to
green.

## N4 - the bounded deadline (W2)

The repository gate `tools/gate_storage_non_vacuity.sh` reverses the
deadline enforcement of the execution boundary and shows that the
witness fails:

```
=== non-vacuity: the backend deadline is enforced ===
gate: ok   backend-timeout (the witness failed as expected)
```

with the failing witness

```
FAIL storage (1 of 74 checks failed)
  - T: a timeout is classified as a timeout: expected eoTimedOut but got eoSucceeded
```

## N5 - the whole repository gate

The repository gate reverses **eleven** critical storage checks, shows
that each of them makes its witness fail, restores the implementation and
proves that the restored implementation is green:

```
$ bash tools/gate_storage_non_vacuity.sh
gate: ok   identity-conflict (the witness failed as expected)
gate: ok   exact-precision (the witness failed as expected)
gate: ok   missing-counter (the witness failed as expected)
gate: ok   backend-timeout (the witness failed as expected)
gate: ok   smart-bitmask (the witness failed as expected)
gate: ok   scsi-protection (the witness failed as expected)
gate: ok   production-seam (the witness failed as expected)
gate: ok   pipe-stream-identity (the witness failed as expected)
gate: ok   capacity-trailing-zero (the witness failed as expected)
gate: ok   missing-protection (the witness failed as expected)
gate: ok   smart-bitmask-2 (the witness failed as expected)
gate: ok   restored-binaries (the shipped binaries are the restored ones)
gate: ok   restored-implementation (the suite is green)
gate: PASS storage-non-vacuity
```

## The rest of the corrections

The number of reversals was **not** expanded to increase the count of
witnesses. The three reversals of this ACT cover the corrections that
the predecessor did not have a gate for; the repository gate covers the
rest.
