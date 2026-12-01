# W1A — observation environment: executed witness record

Date: 2026-12-01. Host: macOS 25.1.0 arm64, Nim 2.2.8, jschema sources at
`/tmp/ci-jschema/src`. Production subject: working tree at `981b5c77` plus the
W1A corrections. Every command below was run in the repository root and its real
output is quoted.

## Commands and observed results

### 1. Production compilation refuses authority-bearing root injection

Probe (checked in as `witnesses/c1_roots_probe.nim`, verbatim):

```nim
import ironkeeper/storage/ownership/collect
import ironkeeper/storage/types

# Authority-bearing root injection: a caller names its own observation roots.
var request = CollectionRequest(
  subjectKey: "8:16",
  roots: OwnershipRoots(
    sysfsRoot: "/fixture/sys",
    procRoot: "/fixture/proc",
    devRoot: "/fixture/dev",
    udevDataRoot: "/fixture/udev/data",
  ),
)
discard collectSubjectOwnership(request)
```

Production type-check (`nim check` without `ironkeeperTestSeams`):

```
.factory/evidence/irk05-c/witnesses/c1_roots_probe.nim(7, 8) Error: undeclared field: 'roots' for type collect.CollectionRequest [type declared in src/ironkeeper/storage/ownership/collect.nim(64, 3)]
.factory/evidence/irk05-c/witnesses/c1_roots_probe.nim(5, 32) Error: expression '' has no type (or is ambiguous)
```

Seam type-check of the same file with `-d:ironkeeperTestSeams`: no errors. The
production request type has no field that could receive an observation root; the
seam request type does, and the same probe type-checks there. At the entry
subject this probe type-checked in production too, because `roots*:
OwnershipRoots` was then a production field of `CollectionRequest`.

### 2. Production CLI cannot mint authority from a substituted host

```
F=$PWD/tests/fixtures/storage/ownership
IRONKEEPER_SYSFS_ROOT=$F/sys IRONKEEPER_DEV_ROOT=$F/dev \
IRONKEEPER_UDEV_ROOT=$F/run/udev/data IRONKEEPER_PROC_ROOT=$F/proc \
  ./build/ironkeeper device ownership --path $F/dev/sdb --json
```

```
{ "schema_version": 1,
  "error": { "code": "invalid_invocation",
             "message": "no device matches the selector '<repo>/tests/fixtures/storage/ownership/dev/sdb'" } }
```

Positive control, same environment, test-enabled build:

```
IRONKEEPER_SYSFS_ROOT=$F/sys IRONKEEPER_DEV_ROOT=$F/dev \
IRONKEEPER_UDEV_ROOT=$PWD/tests/fixtures/storage/run/udev/data \
IRONKEEPER_PROC_ROOT=$F/proc \
  ./build/ironkeeper-testing device ownership --wwn 5000c500a1b2c3d4 --json
EXIT=0
subject 8:16
[{'name': 'observation_environment', 'status': 'partial',
  'reason': 'the pass read a substituted test environment, so it establishes no coverage of the host this process runs on'},
 {'name': 'host_visibility', 'status': 'complete'}]
```

The fixture pass succeeds **and publishes that it is not a host pass**. The
production build refuses the substituted device entirely, so it cannot issue a
collection identity, a digest or an eligibility verdict for a fixture host.

### 3. Seam build, unit witnesses, mutations

```
nim c --mm:orc --hints:off --warnings:off -d:ironkeeperTestSeams --path:src \
  --path:/tmp/ci-jschema/src --nimcache:build/nimcache_seam \
  -o:build/storage_ownership_seam tests/unit/storage_ownership_tests.nim
./build/storage_ownership_seam
```

```
ok   storage-ownership (304 checks, 1007 ms)
```

Mutations (applied temporarily, never committed):

| Mutation to the sealed `hostWideCoverage` | Result |
| --- | --- |
| remove `not hasRestrictedVisibility(result.coverage)` | `FAIL storage-ownership (1 of 304 checks failed)` |
| replace `establishesHostCoverage(environment)` with `true` | `FAIL storage-ownership (1 of 304 checks failed)` |
| restored implementation | `ok storage-ownership (304 checks, 1007 ms)` |

Each half of the conjunction is therefore pinned by at least one witness: a pass
that reads a substituted environment claims no host coverage, and a host pass
that could not enumerate its namespaces claims no host coverage either.

### 4. Production artefact carries no authority-injection seam

```
strings build/ironkeeper | grep -cE 'test-fixture|rootsHostScope|fixturePassiveOwnership|collectPassiveOwnership|syntheticDeviceNodes'
0
```

### 5. Unit gate with seams stays green

```
nim c ... -d:ironkeeperTestSeams --path:src --path:tests \
  -o:build/all_unit_tests tests/unit/all_unit_tests.nim && ./build/all_unit_tests
```

Exit status 0; every suite `ok`, including `storage-ownership (304 checks)`,
`storage-provider-merge (17)`, `storage-zfs-real-interface (199)`,
`storage-profiles (43)`, `storage-scsi-serial (39)`, `storage (74)`,
`storage-witness (82)`, `strictjson (82)`, `validator-adapter (51)`.

### 6. Production type-checks after the entry-subject guard defect was corrected

At `981b5c77` the ownership guard read a seam-only field, so the production
build of the ownership path did not type-check:

```
guard.nim(321, 42) Error: undeclared field: 'registration' for type collect.CollectionRequest
```

After replacing that read with the production expectation
`CollectionRequest.expectedRegistration`, the production type-check of
`src/ironkeeper/storage/ownership/collect.nim`, `.../environment.nim`,
`.../reconcile.nim`, `src/ironkeeper/cli/ownership.nim` and
`src/ironkeeper/storage/safety/guard.nim` reports no errors.

### 7. CLI integration gate re-run against the new boundaries

```
nim c --mm:orc --hints:off --warnings:off -d:ironkeeperTestSeams --path:src \
  --path:tests/unit --path:/tmp/ci-jschema/src \
  --nimcache:build/nimcache_int3 -o:build/integration_storage_cli \
  tests/integration/storage_cli_tests.nim
./build/integration_storage_cli
```

```
ok   storage-integration (179 checks, 4438 ms)
INTEGRATION_EXIT=0
```

That suite contains the existing production/test isolation witnesses: the
production binary does not execute the marker tool supplied through
`IRONKEEPER_TEST_TOOL_DIR`, it does not report the synthetic discovery tree in
any `sysfs_path`, and it identifies its build variant as `production` while the
test-enabled binary identifies itself as `testing`. The positive control in the
same suite is that the test-enabled binary honours the very same environment.
