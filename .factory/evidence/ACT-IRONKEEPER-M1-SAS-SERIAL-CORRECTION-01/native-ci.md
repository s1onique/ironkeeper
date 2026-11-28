# The native qualification

The qualification of a subject is a **native Linux** run of the
repository gates: `ubuntu-24.04` for amd64 and `ubuntu-24.04-arm` for
arm64, with no cross-architecture emulation.

## The preflight of this ACT

The development agent could not push the branch, so no native run of
this subject exists. The preflight is a single authenticated write:

```text
$ git push --dry-run origin act/ironkeeper-m1-invariant-closure-01
git@github.com: Permission denied (publickey).
fatal: Could not read from remote repository.
```

The `gh` command line carries an invalid token as well:

```text
$ gh auth status
- The token in default is invalid.
```

This is an **environment failure**, not a defect of the implementation.
The requirement was **not** weakened: the native amd64 and arm64 runs
are reported as **NOT RUN** in the exit receipt, and the verdict of the
ACT is `PARTIAL_INVENTORY`, exactly as the verdict of the predecessor
ACT was.

The development agent is not authorised to investigate credentials, and
it did not attempt to.

## What was run locally

The following gates were run against the subject of this ACT on the
development machine. They are **not** the native CI jobs, and they are
reported as local runs.

| Gate | Result |
|---|---|
| `tools/gate_build_test.sh` (type check, build, unit, contract, integration and isolation) | PASS |
| `tools/gate_storage_non_vacuity.sh` | PASS (see `non-vacuity.md`) |
| `tools/gate_schema_drift.sh` | PASS — 10 schemas, no drift |
| `tools/gate_requalification_decision.sh` | PASS — 21 cases |
| `tools/gate_remote_schema_integrity.sh` | PASS — 19 cases |
| `tools/gate_secret_scan.sh` | PASS — gitleaks 8.30.1, 101 commits, no findings |
| `tools/gate_independent_check.sh` | PASS — `check-jsonschema` 0.31.2 |
| `tools/requalification_needed.sh` | `requalification=not-needed` — no path relevant to the validator qualification changed, so the authoritative qualification of the predecessor remains valid for this subject |

Two environment notes, recorded because they are not defects of the
implementation:

* The sandbox cannot create the default Nim cache directory
  (`~/.cache/nim`), so the local runs were given a writable cache
  (`XDG_CACHE_HOME`). The gate scripts themselves were not changed.
* The local secret scan used the `darwin_arm64` build of the pinned
  gitleaks version (8.30.1); the CI job uses the pinned `linux_x64`
  build. The scan itself is the same tool at the same version.

The native CI run of the subject remains an open gate of the ACT: it is
the run that the operator has to trigger after the branch is pushed.
