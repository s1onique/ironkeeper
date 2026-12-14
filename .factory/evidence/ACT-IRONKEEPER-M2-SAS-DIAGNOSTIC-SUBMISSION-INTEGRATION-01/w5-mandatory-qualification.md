# W5 — mandatory qualification at the exact committed subject

Subject: `ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-SUBMISSION-INTEGRATION-01` /
FINALIZATION-C1, work item **W5**. Executed on the isolated Linux amd64 host
`192.168.50.201` with the repository-pinned Nim 2.4.2. No production service was
restarted, no worker unit was submitted against a physical device, and no
package was installed globally on the host.

## 1. Subject and toolchain

The bounded implementation of F01–F04 was committed with explicit pathspecs on
`act/ironkeeper-device-ownership-safety-01`; the gate sweep then ran against a
**clone of that branch** on the host, so the subject is a commit rather than a
directory that happens to contain files:

```
$ git clone --branch act/ironkeeper-device-ownership-safety-01 irk-w5.bundle w5
$ git -C w5 rev-parse HEAD
3a17e47cdb4b5b7234196946ea3ffdeb4e2c10d3
$ git -C w5 rev-parse HEAD^{tree}
c78337ba18f968193e8a353601eff627798f16c8
$ git -C w5 status --porcelain | wc -l
0
```

Toolchain and dependency provisioning, all invocation-owned:

| what | how | verification |
| --- | --- | --- |
| Nim 2.4.2 | `/root/irk-c1/tmp/nim/nim-2.4.2/bin/nim`, the pinned toolchain already on the host | `Nim Compiler Version 2.4.2 [Linux: amd64]` |
| jschema | `IRK_DEPS_PATH=/root/irk-witness-src/.deps/jschema`, the host's existing checkout | the build and the gates compile against it |
| git | `/root/irk-c1/sysroot/usr/bin/git` 2.47.3 | `git version 2.47.3` |
| gitleaks 8.30.1 | the host's cached release archive `/root/irk-c1/dl/gitleaks_8.30.1_linux_x64.tar.gz`, extracted to `/tmp/w5tools` | `sha256sum` = `551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb`, the value `ci.yml` pins; `gitleaks version` = `8.30.1` |
| check-jsonschema 0.31.2 | the version `ci.yml` pins, installed into `/tmp/w5tools/pylibs` with `get-pip.py --target` (the host has no `pip` and no `ensurepip`) and run through a two-line shim, because the console script is the only entry point the host does not provide | `python -m check_jsonschema, version 0.31.2` |

The validator is the genuine `check-jsonschema` package: the shim adds nothing
but `PYTHONPATH` and `exec`, so the independent implementation still decides the
verdict.


## 2. The gates, and the three real defects the sweep exposed

The sweep runs at one subject and is read back from the gate logs; a verdict is
only recorded from a run whose checkout was not touched while it ran.

### 2.1 `gate_independent_check` — the version contract was incomplete

`crosscheck-version` refused the document:

```
Schema validation errors were encountered.
  out/version.json::$: Additional properties are not allowed
    ('source_commit', 'source_qualified' were unexpected)
```

`schemas/v1/version.schema.json` declares `additionalProperties: false`, and F04
had added `source_qualified` to the `version --json` document (as the
predecessor had added `source_commit`) without declaring either in the contract.
That is a public-contract defect in the change, not a gate problem: a document
that gains a field must gain it in its schema. Both fields are now declared —
`source_commit` as forty lowercase hex characters or the literal `unknown`,
`source_qualified` as a boolean.

### 2.2 `gate_build_test` — the embedded schema was not re-embedded

The contract suite then failed with

```
FAIL contracts (1 of 90 checks failed)
  - T: the embedded version schema matches the repository file
```

`schemas/v1/version.schema.json` is embedded byte for byte into
`src/ironkeeper/contracts/schemaregistry.nim`, and the suite re-reads the
repository file and compares. Editing the schema without re-embedding it is
exactly the drift that test exists to catch. Corrected by running the
repository's own generator (`nim r tools/embed_schemas.nim`, 12 schemas); the
resulting diff is only the lines that declare the two fields.

### 2.3 `gate_storage_non_vacuity` — the reproducible `nimcache` failure

The failure the ACT asked to root-cause reproduced, and its cause is a build
failure, not a cleanup policy:

```
rm: cannot remove '/tmp/tmp.RDN42KgZpj/nimcache': Directory not empty
```

Evidence chain:

1. the preserved directory held 78 object files written **after** the removal
   started, so the removal raced a live writer;
2. `bash -x` on the single phase showed the order — the compile line, then
   immediately `+ restore`, `+ cleanup`, `+ rm -rf $WORK`: `build_unit` returned
   non-zero, `set -e` unwound into the EXIT trap, and `expect_unit_failure` was
   never reached;
3. the compile was reproduced by hand on a copy at a different path with the
   same flags, and it fails in gcc:

   ```
   #include <ironkeeper/storage/ownership/mounts.h>
   compilation terminated.
   Error: execution of an external compiler program
     'gcc -c … -I…/tests/unit …' failed
   ```

   — the copy's own `src` root was never given to the C compiler;
4. adding `--passC:-I<copy>/src` makes the compile succeed, and the resulting
   binary fails exactly at the intended witness
   (`expected icAmbiguous but got icProbable`), so the mutation is sound.

The gate now compiles the disposable tree with its own include root at all four
compile sites (`build_unit`, the production binary, the test-enabled binary and
the integration suite), the way `tools/build.sh` compiles the primary tree.

## 3. The gate verdicts at the subject

Read back from the gate logs of the sweep at `3a17e47c`. A verdict is quoted as
the gate printed it, not summarised:

| gate | verdict printed |
| --- | --- |
| `tools/build.sh` | `build exit=0` (the authoritative build of both variants and the three test binaries) |
| `gate_build_test` | `gate: PASS test-isolation`, `gate: PASS build-test` |
| `gate_independent_check` | `gate: PASS independent-check` |
| `gate_mutation_isolation` | `RESULT: PASS — every injected interruption was contained` (12 passed, 0 failed) |
| `gate_requalification_decision` | `RESULT: PASS — the requalification decision is fail-closed` (21 passed, 0 failed) |
| `gate_fault_injection` | `RESULT: PASS — every injected fault was detected by the production gate` (21 passed, 0 failed) |
| `gate_secret_scan` | `gate: PASS secret-scan: no findings` |
| `gate_storage_non_vacuity` | recorded in §4 |

A second, separate defect followed once that was fixed: a suite resolves the
reconciled detector record through `currentSourcePath()`, which inside the gate
is the disposable tree, and the gate copied only `src`, `tests`, `tools` and
`schemas`:

```
Error: unhandled exception: cannot open:
  …/source/.factory/evidence/ACT-…-01/f1-final/exported-qualification/
  reconciled-candidate-residual-detectors.record
```

The copy now also carries `.factory/evidence` — read-only custody the suites
read — so the disposable tree is faithful to the tree the suites were written
against. Mutation targets remain restricted to `$SOURCE_TREE/src`, and the
gate's own "the primary tree is untouched" check still brackets the run.

### 2.4 Two results that are *not* gate verdicts

An earlier sweep at `a87d9240` reported exit=127 for four gates and an
`OSError: No such file or directory` from `getCurrentDir` during the
storage-ownership phase. Both were caused by **me**: I replaced the checkout
with a fresh clone while that sweep was still running, so the running gates lost
their scripts and their working directory. Those results are discarded, are not
reported as gate failures, and are not counted as evidence; the sweep is re-run
at a subject whose checkout is left alone for the whole run.
