# The native qualification

## What the implementation run could observe

The implementation run happened on a macOS arm64 workstation. It observed
the following, and nothing more:

| Gate | Result | How |
|---|---|---|
| Type check of every module | PASS | `nim check` over the main, unit, contract and integration entry points |
| Unit suite | PASS | `build/unit_tests`: 17 suites, 862 checks |
| Contract suite | PASS | `build/contract_tests`: 3 suites, 104 checks |
| Integration suite | PASS | `build/integration_tests`: 3 suites, 346 checks |
| Schema drift | PASS | `tools/gate_schema_drift.sh`: 12 schemas, no drift |
| Non-vacuity | PASS | `tools/gate_storage_non_vacuity.sh`: every mutation made its witness fail and the restored implementation is green |

## What the implementation run could not observe

| Gate | Status | Reason |
|---|---|---|
| Native amd64 CI | **pending** | the branch was not pushed: the push authentication failed in the implementation environment |
| Native arm64 CI | **pending** | the same |
| Native ABI qualification | **pending** | a non-Linux execution does not establish Linux ioctl behaviour |
| Kernel block-device qualification (Tier B) | **pending** | the isolated disposable-device fixture was not executed |
| Validator qualification | not re-run | the pinned validator was not changed by this milestone; the schema drift gate and the contract suite exercise it |
| Independent schema validation | **pending** | the independent cross-check runs in CI |
| Secret scan | **pending** | the scanner is not installed in the implementation environment |

## The push

The push failed with a public-key rejection:

```
git@github.com: Permission denied (publickey).
fatal: Could not read from remote repository.
```

The local result is complete and preserved. The exact operator command is:

```sh
git push -u origin act/ironkeeper-device-ownership-safety-01
```

## The production artefact

The artefact that was built during the implementation run is a **macOS**
build. It is **not** the qualified production artefact, and it must not be
used for the operator acceptance. The qualified artefact is the one that
the native CI run of this branch produces, with its SHA-256 digest
recorded by the CI job.
