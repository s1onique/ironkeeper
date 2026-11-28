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

The native CI runs are recorded in the receipt. The qualification
subject of this ACT is the final head of the branch, and the
executable source identity is the same commit, because this ACT changes
the production code under `src/`.

The historical run history of the predecessor, including the failures
and their conclusions, is preserved in
`.factory/evidence/ACT-IRONKEEPER-READONLY-INVENTORY-01-AMENDMENT-01/native-ci.md`
and is not rewritten by this ACT.

## The validator qualification and the secret scan

The authoritative validator qualification and the secret scan are the
**existing** jobs of the same workflow. Their results for the
qualification subject of this ACT are recorded in the receipt.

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
