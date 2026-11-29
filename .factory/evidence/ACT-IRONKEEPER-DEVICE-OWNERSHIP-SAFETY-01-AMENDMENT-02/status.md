# Status of ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01-AMENDMENT-02

Disposition: **PARTIAL_OWNERSHIP_SAFETY**.

Final implementation subject:
`90a0cbf22f648433b0ea6404396db9bcd1277999`
(`test(safety): make the mandatory mutation witnesses bite their
boundaries`), after `05eb13665a49d08b70aa71cae584e345aa973aac` and
`05ca4f32d9ae09871f19765f0b71fb4ed0b470e7`
(`fix(safety): bind collection and maintenance authority to actual
observation`), on top of the parent HEAD
`20191c9a82e7467c9481f894b92c89d55eb51ac7`. The dirty-tree digest supplied
with the amendment is intermediate review evidence, not the qualified
subject; the bounded EOF correction stayed closed and `guard.nim` was not
modified for whitespace.

## Execution environment (recorded as environment, not product)

`tools/gate_build_test.sh` on this workstation had two blockers, both
outside the product:

* `$HOME` is not writable, so the default nimcache
  (`$HOME/.cache/nim`) cannot be created;
* the pinned dependency `jschema` had no local copy.

Both were resolved without touching the repository: `jschema` was cloned at
the CI-pinned commit `a936862556f24fde475059c560c1a13f00291457` and its
`git archive HEAD` tree digest was verified against the CI-pinned
`323f47f85dba93a0f96bd3ffd6ec964abe2663e260c988596d7a49a0d68573a8` -
a match. The gate was then run with
`XDG_CACHE_HOME=/tmp/irk-cache IRK_DEPS_PATH=/tmp/jschema-clone/src`.

## Authoritative build, test and type-check gate

Command: `tools/gate_build_test.sh` against
`05ca4f32d9ae09871f19765f0b71fb4ed0b470e7` (macOS, darwin, nim 2.2.4).

    gate: ok   typecheck-main
    gate: ok   typecheck-unit
    gate: ok   typecheck-contract
    gate: ok   typecheck-integration
    gate: ok   build
    gate: ok   test-unit
    gate: ok   test-contract
    gate: ok   test-integration
    gate: ok   test-isolation
    gate: PASS build-test

Suites observed in that run: `cli-args` 15, `schemapolicy` 24,
`storage-coverage` 39, `storage-devicehandle` 30, `storage-invariant` 53,
`storage-native` 80, `storage-ownership` 261, `storage-provider-merge` 17,
`storage-profiles` 43, `storage-scsi-serial` 39, `storage` 74,
`storage-witness` 82 (unit); `ownership-contract` 8, `contracts` 90,
`version-contract` 6 (contract); `integration` 102,
`storage-integration` 153, `storage-profiles` 101 (integration).

The earlier `storage-integration` failure was an environment failure: the
suite exercises `build/ironkeeper`, and the binary on disk was stale because
the build step had failed on the missing dependency. After the dependency was
resolved, the same suite rebuilt the production binary from this subject and
`storage-integration` passed 153 of 153 checks. The requirement it enforces
was not weakened.

## Authority corrections

See `authority-corrections.md`: every mandatory correction of sections 1, 2
and 3 of the amendment, with the witness that pins it. The four collection
counterexamples and the maintenance counterexample were reproduced against
this tree and are refused.
