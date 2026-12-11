# W3 — bounded verification record

Subject: the working tree on `act/ironkeeper-device-ownership-safety-01`,
based on entry `ba7765b80aebdf49890d3c2cca822df514967572`.

## 1. The mutation-isolation suite (executed)

    tools/gate_mutation_isolation.sh   ->   exit 0
    passed: 12  failed: 0
    RESULT: PASS — every injected interruption was contained

Exact check list as executed (log: `logs/isolation-suite-green.log`):

    ok   interrupted-run: the source tree is byte-identical after the interruption
    ok   interrupted-artefacts: the interrupted run installed no binary
    ok   interrupted-cleanup: no disposable source tree was left behind
    ok   mutation-target: the mutate helper resolves its target in the disposable tree
    ok   mutation-write: the mutation is written to the disposable target
    ok   publication-boundary: a campaign publishes from the restored sources after the last restoration
    ok   publication-boundary: a runner without a publication step is detected
    ok   publication-boundary: publication before the last restoration is detected
    ok   publication-boundary: publication after a failed mutation witness is detected
    ok   publication-call: the publication call follows the last phase registration
    ok   unknown-selection: an unknown phase selection is refused
    ok   abandoned-verdict: the interrupted run published no verdict

Before the repair the same suite exited 1 after `ok mutation-write`, emitted no
`FAIL artefact-installation` diagnostic and never reached its own summary
(log: `logs/stale-discriminator-red.log`).

## 2. The storage non-vacuity gate (NOT executed locally — exact refusal)

Two attempts were made and both were refused by the gate or by the compiler.
Neither refusal is a product defect; both are recorded verbatim.

Attempt A — the gate against the primary tree:

    gate: FAIL primary-tree-unchanged-before: the gate changed the primary working tree:
     M tools/gate_mutation_isolation.sh
     M tools/gate_storage_non_vacuity.sh
    ?? tools/mutation_publication_probe.sh

The gate correctly refuses to run over uncommitted changes, so this ACT's own
working tree cannot host a local full-inventory run before it is committed. The
refusal is the fail-closed behaviour the gate declares, not an environment
defect. (log: `logs/storage-gate-local-attempt.log`)

Attempt B — the gate in a disposable copy of `HEAD`, one selected phase
(`IRK_NONVACUITY_PHASES=scope-coverage`), real local Nim:

    exit status: 1
    last line: === non-vacuity: a scope that obtained no quantity is not complete ===

The phase reached its build and the build did not compile. The compiler's own
diagnostic, taken directly with the same command line:

    src/ironkeeper/contracts/validator.nim(39, 8) Error: cannot open file: jschema

`$HOME/.nimble/pkgs2` does not exist on this workstation, so the `jschema`
dependency the unit suite needs is absent. The local absence of that dependency
is the refusal. (log: `logs/local-nim-compile-attempt.log`)

Consequence: the full non-vacuity inventory is **not** locally verified by this
ACT. No `gate: PASS storage-non-vacuity` is claimed for the corrected subject.
The last independently observed full-inventory result is the reviewer's, at
subject `4e2214acd1c38f12e1da204548754409f8cf463e`, workflow `48724478375`

## 3. `annotation_count: 0` reconciliation

The predecessor's native-compilation correction added
`tools/native_compile_step.sh` so that a failing native compile is reported
through check-run annotations, which are readable without a credential, instead
of an unexplained exit status.

The two observations are about **different failing steps**:

* At `8582223` the *native compile* step failed, and it failed through
  `tools/native_compile_step.sh`, which emits `::error` workflow commands. Those
  become check-run annotations.
* At `4e2214acd` the native compile had already been repaired. The step that
  failed was `Check the mutation-isolation witnesses`, which was a plain
  `bash tools/gate_mutation_isolation.sh` invocation: the obsolete search
  terminated it under `errexit` before any diagnostic was printed, so the check
  run carried **no annotation at all**.

`annotation_count: 0` at `4e2214acd` therefore does not contradict the earlier
annotation evidence; it records that the then-failing step had no reporting path.
That gap is what this ACT's repaired discriminator closes: every check now
prints an `ok`/`FAIL` line with an indented reason, including the two conditions
that used to die silently (a missing search result and an unobserved publication
boundary).

Executable verification of the reporting path (both directions):

    success:  native-compile witness::success-path: exit_status=0 ... OK    (exit 0)
    failure:  ::error title=native-compile ... the native compilation failed: exit_status=1 error_lines=1
              ::error title=native-compile ... 2:Error: undeclared identifier: 'blockDevices'
              exit status 1                                                 (the compiler's own status)

(logs: `logs/native-compile-success-path.log`, `logs/native-compile-failure-path.log`)

A permanent CI-level regression for that path was not added: the repository's
tests are Nim suites under `tests/{unit,contract,integration}`, and wiring a new
shell-test target into the matrix is outside this ACT's authority.

## 4. Nim toolchain mismatch (local reproduction vs native CI)

    local workstation : Nim Compiler Version 2.2.4 [MacOSX: arm64], Apple clang 15.0.0
    native CI (pinned): Nim 2.4.2, linux_amd64 / linux_arm64
                        tools/install_nim_toolchain.sh (NIM_VERSION default 2.4.2)

A compilation result obtained with 2.2.4 on macOS is not a native qualification
of the 2.4.2 Linux toolchain, and this ACT does not present it as one.

(amd64 job `149778552399`, arm64 job `149778551952`), which passed
`storage-non-vacuity` and then failed the mutation-isolation step. That result
belongs to that subject and is not evidence for this one.
