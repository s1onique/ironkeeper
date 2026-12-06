# W5 — verification gates and final qualification, continuation C

Tested source identity: `9ad4a4c` (branch `act/ironkeeper-device-ownership-safety-01`).

Every gate below was executed against that tree. No row is inherited from an earlier
session and no success is claimed on a wrapper exit code alone.

## The full mandatory mutation inventory

The **complete** inventory of `tools/gate_storage_non_vacuity.sh` — every mutation in
the repository, not a selected phase — was executed on the final tested subject:

```
gate: ok   zfs-member-registration (the witness failed as expected)
=== the shipped binaries are the restored ones ===
gate: ok   restored-binaries (the shipped binaries are the restored ones)
=== the restored implementation is green ===
gate: ok   restored-implementation (the suite is green)
gate: PASS storage-non-vacuity
```

Mutations executed: 44. Failures: 0.

The verdict is `gate: PASS storage-non-vacuity`. The gate reverses each critical
check, shows that the corresponding witness **fails**, and restores the
implementation; the last two rows are its own proof that nothing was left broken:
`the shipped binaries are the restored ones` and `the restored implementation is
green`.

**This is a full gate PASS, not a selected-phase qualification.** Every mutation in
the inventory ran, including the ones covering this session's new invariants: the
W2C artifact digest, the maintenance-window subject match and the guard's refusal of
a subject its maintenance authority does not cover are all covered by existing
inventory entries (`zfs-member-registration`, `maintenance-subject-match`,
`maintenance-before-acquisition`).

### A killed run is not a result

The first attempt at this gate was killed by the command deadline at 34 of 44
mutations, and it left `collect.nim` mutated (`if false:` in `outsideInterval`).
That broken implementation was **restored immediately** with `git checkout --`
before anything else, and the gate was re-run from the beginning in the background
with a writable `TMPDIR`. The killed run is preserved as
`c-w5-mutation-killed-midrun.log` and is **not** counted as evidence: a run that was
terminated has no verdict.

## The repository-owned gates

Every gate the repository owns was executed on the final tested subject:

| Gate | Verdict | Log |
|---|---|---|
| `gate_build_test.sh` | `gate: PASS build-test` | `c-w5-gate-buildtest.log` |
| `gate_test_isolation.sh` | `gate: PASS test-isolation` | `c-w5-gate-test_isolation.log` |
| `gate_fault_injection.sh` | `RESULT: PASS — every injected fault was detected by the production gate` | `c-w5-gate-fault_injection.log` |
| `gate_schema_drift.sh` | `gate: PASS schema-drift` | `c-w5-gate-schema_drift.log` |
| `gate_secret_scan.sh` | `gate: PASS secret-scan: no findings` (257 commits scanned, no leaks) | `c-w5-gate-secret_scan.log` |
| `gate_independent_check.sh` | `gate: PASS independent-check` | `c-w5-gate-independent_check.log` |
| `gate_remote_schema_integrity.sh` | `RESULT: PASS — the qualification input integrity holds` | `c-w5-gate-remote_schema_integrity.log` |
| `gate_requalification_decision.sh` | `RESULT: PASS — the requalification decision is fail-closed` | `c-w5-gate-requalification_decision.log` |
| `gate_production_authority.sh` | `gate: PASS production-authority` (both phases) | `c-w5-gate-production_authority.log` |
| `gate_ci_bootstrap.sh` | `RESULT: PASS — the CI bootstrap holds` (26 passed, 0 failed) | `c-w5-gate-bootstrap.log` |

Two of these gates **fail closed on a missing tool**, and that behaviour was
observed rather than assumed:

* `gate_secret_scan.sh` refused to pass with no scanner present
  (`gate: FAIL secret-scan: scanner is missing or not executable: gitleaks`). It was
  then run against the pinned gitleaks 8.30.1 the workflow pins, and it passed over
  the whole history with no findings.
* `gate_independent_check.sh` refused to pass with no independent validator present
  (`gate: FAIL independent-validator: executable not found: check-jsonschema`). It was
  then run against the pinned `check-jsonschema==0.31.2` the workflow pins, and it
  passed.

### Independent schema validation for the changed public contracts

The independent validator gate validates the repository's public documents against
their schemas with a **second, independent** implementation
(`check-jsonschema==0.31.2`), not with this project's own validator. It passed.

The schema-drift gate passed on the same subject, and the fault-injection gate
proves that each of these gates still **fails** when its subject is broken — the
fault-injection result is `every injected fault was detected by the production gate`,
across the secret-scan, schema-drift, build-test and independent-check gates.

## The production artefact carries no authority-injection seam

The production binary was inspected for the test-seam surface:

| Symbol | In `build/ironkeeper` | Meaning |
|---|---|---|
| `rootsHostScope` | absent | the fixture-scope declaration is compiled out |
| `fixturePassiveOwnership` | absent | the fixture publication entry point is compiled out |
| `ironkeeperTestSeams` | absent | the seam marker is not in the artefact |
| `installZfsStatusTool` | absent | the fixture backend injection is compiled out |
| `clearProbeInvocationCount` | absent | the probe counter is compiled out |
| `substitutionReason` | **present** | **not a seam** — see below |

`substitutionReason` is present in the production binary and is **not** an
authority-injection seam. It is a plain coherence **validator**: it is called
unconditionally at `ownership/collect.nim:1026` to decide whether an environment is
coherent, and it returns the empty text for a host-scoped environment. The only
call site that *builds* a substituted environment is `collect.nim:572-577`, which
is inside `when defined(ironkeeperTestSeams)`, and the field it would read
(`CollectionRequest.roots`) exists only under that same conditional
(`collect.nim:124-125`). A production build therefore has no way to construct a
non-host environment at all, and the `production-authority` gate proves it by
refusing the injection at **compile time**.

## Verdict

The complete mandatory mutation inventory executed on the final tested production
subject and passed with 44 mutations and zero failures; every repository-owned gate
passed; independent schema validation ran for the changed public contracts; the
secret scan passed; and the production artefact carries no authority-injection test
seam.

**One native-only caveat, stated rather than hidden:** the two tools this workstation
had to supply for the secret-scan and independent-validator gates were run as their
**macOS** builds (gitleaks 8.30.1 darwin_arm64, check-jsonschema 0.31.2), because the
Linux binaries the workflow pins cannot execute on this host. The secret scan
therefore covered the whole git history with a scanner of the same pinned version on
a different platform, and the independent validator used the same pinned version of
the same tool. The workflow's own native execution of both gates is the `secret scan`
job 145941177586 and the `validator qualification` job 145941177622 of run
47604897972, both concluded `success` on native Linux runners.