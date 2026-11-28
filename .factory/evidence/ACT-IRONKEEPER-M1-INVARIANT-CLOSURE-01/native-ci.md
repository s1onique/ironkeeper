# Native verification

## The local repository gates

The gates were run once against the final implementation subject, with
the pinned toolchain and the pinned dependency:

```
$ XDG_CACHE_HOME=/tmp/irkcache IRK_DEPS_PATH=<jschema> bash tools/gate_build_test.sh
gate: PASS build-test

$ XDG_CACHE_HOME=/tmp/irkcache IRK_DEPS_PATH=<jschema> bash tools/gate_storage_non_vacuity.sh
<recorded in the receipt>
```

The build-test gate builds the production binary, the test-enabled
binary and the three test suites, and it type-checks the four
compilation units.

## Production/test artefact separation

The two application variants are separate artefacts and are never
interchangeable:

* `build/ironkeeper` is the **production** build. It has no test seams:
  it does not read `IRONKEEPER_TEST_TOOL_DIR` and it does not read the
  discovery-root overrides.
* `build/ironkeeper-testing` is the **test-enabled** build. It is
  compiled with the `ironkeeperTesting` definition.

The separation is witnessed by the existing compiled-CLI isolation
witness: the production binary does not execute the marker executable
and does not read the synthetic tree, while the test-enabled binary does
both with the very same environment variables.

The new controlled seams of this ACT (`simulateUnreapableChild`,
`simulateSlowLaunch`, `simulateCaptureFailure`,
`directoryNameProvider`) are **module-level variables of the production
sources** and are never set by a production code path. They are
reached only from the regression witnesses, which are compiled into the
test binaries and never into the shipped artefact. The production
binary therefore contains the seams but does not arm them; this is
recorded here so that the distinction is not mistaken for the
compile-time seam separation of the tool and discovery roots.

## Native amd64 and arm64 CI

**The native CI runs of this subject are NOT recorded, because the
development agent could not push the branch.**

The single authenticated write-access preflight that the ACT permits was
performed, and it failed:

```
$ git push -u origin act/ironkeeper-m1-invariant-closure-01
Load key "/Volumes/UserData/Users/chistyakov/.ssh/id_ed25519": Operation not permitted
git@github.com: Permission denied (publickey).
fatal: Could not read from remote repository.

$ gh auth status
  X Failed to log in to github.com account alexclear (default)
  - The token in default is invalid.
```

The HTTPS path is not available either:

```
$ git push --dry-run https://github.com/s1onique/ironkeeper.git ...
fatal: could not read Username for 'https://github.com': Device not configured
```

This is an **environment failure**, not a defect of the implementation and
not a defect of the requirement that the gate was meant to satisfy. The
requirement of the native amd64 and arm64 runs is **unmet** in this
session, and the receipt says `PENDING` for it. The requirement was not
weakened, and no success was fabricated.

No credential reconnaissance was performed beyond the preflight above,
and no credential was created, rotated or repaired.

The qualification subject of this ACT is the final head of the branch,
and the executable source identity is the same commit, because this ACT
changes the production code under `src/`.

The historical run history of the predecessor, including the failures
and their conclusions, is preserved in
`.factory/evidence/ACT-IRONKEEPER-READONLY-INVENTORY-01-AMENDMENT-01/native-ci.md`
and is not rewritten by this ACT.

## The local runs of the authoritative gates

The gates that do not need a native Linux runner were run **once**
against the final implementation subject:

| gate | result |
|---|---|
| `tools/gate_build_test.sh` | PASS - the build, the three test suites and the four type-checks |
| `tools/gate_storage_non_vacuity.sh` | PASS - eleven reversals, each of which makes its witness fail, and the restoration is green |
| `tools/gate_schema_drift.sh` | PASS - ten schemas, no drift |
| `tools/qualify_validator.sh` | PASS - `qualification_authoritative=true`, `qualification_classification=pinned-verified`, the pinned validator commit `a936862556f24fde475059c560c1a13f00291457`, 1300 mandatory cases |
| `tools/gate_secret_scan.sh` | PASS - gitleaks 8.30.1, 91 commits scanned, no findings |
| `tools/gate_independent_check.sh` | NOT RUN - the independent `check-jsonschema` validator is not installed on this host. The gate is fail-closed and reports the missing executable; it was not weakened |

The gate outputs are the ones of the local runs; they are **not** a
substitute for the native CI runs, and the receipt does not present them
as one.

## The validator qualification and the secret scan

The authoritative validator qualification and the secret scan are the
**existing** jobs of the same workflow. They were run locally against
the final implementation subject, with the pinned inputs:

* the validator qualification passed: `qualification_authoritative=true`,
  `qualification_classification=pinned-verified`, the pinned validator
  commit `a936862556f24fde475059c560c1a13f00291457` and the pinned
  tree digest, 1300 mandatory cases and 1074 optional cases;
* the secret scan passed: gitleaks 8.30.1 over the whole history, 91
  commits, no findings.

The local runs are the local runs: they are **not** the CI jobs of the
native run, and the receipt does not present them as such.

The qualification subject of the predecessor was `11824b7`. The
qualification subject of this ACT is the final head of the branch,
because this ACT changes the production code. The two subjects are
therefore **different**, and the receipt says so.

## The PCRE1 runtime portability

The PCRE1 runtime portability problem of the predecessor is **not
resolved** by this ACT. It is recorded as **IRK-10 / P1** and it is
mandatory before the production daemon is deployed: the binary loads
PCRE1 dynamically, and a host without the library cannot run the binary
at all. The operator procedure of this ACT therefore names the library
as a host prerequisite.

## Patch hygiene

The changed files of this ACT are:

| area | files |
|---|---|
| production sources | `src/ironkeeper/cli/storage.nim`, `src/ironkeeper/json/exactdecimal.nim`, `src/ironkeeper/storage/{acquisition,collect,evidence,fsauth,identity,identifierforms,procexec,smartfields,smartnorm,sysfs,toolidentity}.nim` |
| tests | `tests/unit/{all_unit_tests,storage_invariant_tests,storage_witness_tests}.nim`, `tests/integration/storage_cli_tests.nim` |
| fixtures | `tests/fixtures/storage/tools/smartctl`, `tests/fixtures/storage/sys/class/block/sdi/`, `tests/fixtures/storage/run/udev/data/b8:112` |
| evidence | `.factory/evidence/ACT-IRONKEEPER-M1-INVARIANT-CLOSURE-01/` |
| board | `EPICS.md` |

The fixture `sdi` carries **synthetic** identifiers only. No real
homelab identifier, production SMART capture, credential, device serial,
WWN or private address was introduced by this ACT.

### The intentional fixture whitespace

Two of the new fixture files carry a trailing space:
`tests/fixtures/storage/sys/class/block/sdi/device/model` and
`tests/fixtures/storage/sys/class/block/sdi/device/vendor`. This is
**intentional**: the existing fixture devices carry the very same
trailing space in the same two attributes, because the kernel reports
those attributes with a trailing space. The new device reproduces the
convention of its siblings, so that the discovery adapter is exercised
against the same shape of input.

These two files are the **only** whitespace findings of the patch. Every
other changed file is free of trailing whitespace, of a missing final
newline and of whitespace-only changes.
