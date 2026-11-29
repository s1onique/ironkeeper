# Status of ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01-AMENDMENT-02

Disposition: **PARTIAL_OWNERSHIP_SAFETY**.

## Final implementation subject of this continuation

`46483b8b19d1b0431df890299c4dc49576a74d72`
(`test(ownership): give the swap-absence mutation a witness it cannot dodge`).
The evidence for this continuation is carried by the commits on top of that
subject (the branch tip at the time of writing), which change no `src/`, `tests/`,
`schemas/` or `tools/` file: `git diff --name-only 46483b8..HEAD` lists only
`EPICS.md`, `recovery/mutation-inventory.md` and this evidence directory, so
the qualified sources of `46483b8` are the sources of `HEAD`.
The mandatory mutation gate was re-run once against exactly this subject in an
isolated tree (`/tmp/irk-final2`, cloned from the repository and checked out at
this commit, working tree clean); its per-case logs are under
`nonvacuity-final2-logs/` and its conclusion transcript is
`nonvacuity-final2-gate.log`. Before that run, the mandatory cases and their
exact source anchors were inventoried in `recovery/mutation-inventory.md`
(38 cases); every mutation script asserts its own anchor, so the run itself is
the anchor verification. Predecessors:

    46483b8 test(ownership): give the swap-absence mutation a witness it cannot dodge
    8127014 test(gate): name the witness the unresolved-swap mutation actually kills
    ac781d9 test(safety): make the ZFS membership observation part of the mandatory mutation inventory
    c72e155 feat(ownership): observe active ZFS membership through the kernel kstat tree
    5a22796 evidence: record the final mandatory non-vacuity PASS
    f20e79f feat(ownership): publish invocation-scoped ownership and preflight evidence bundles
    dd1540f evidence: record the final non-vacuity PASS and reconcile the board
    90a0cbf test(safety): make the mandatory mutation witnesses bite their boundaries
    05eb136 test(safety): make the mandatory mutation witnesses bite their own boundaries
    05ca4f3 fix(safety): bind collection and maintenance authority to actual observation

The dirty-tree digest supplied with the amendment stayed what the amendment
called it: intermediate review evidence, not a qualified subject. The bounded
EOF correction stayed closed and `guard.nim` was not modified for whitespace.

## Authoritative build, type-check and test gate at `c72e155` (the ZFS subject)

Observed in this session, `tools/gate_build_test.sh` with the CI-pinned
`jschema` (tree digest verified against the CI-pinned digest), macOS host,
nim 2.2.4:

    gate: ok   typecheck-main, typecheck-unit, typecheck-contract,
               typecheck-integration, build, test-unit, test-contract,
               test-integration, test-isolation
    gate: PASS build-test

Unit suites in that run include `storage-ownership` **269** checks (up from
261: the ten pass-level ZFS membership witnesses) and the new
`storage-zfs-membership` **28** checks. Integration suites: `integration` 102,
`storage-integration` **179** (up from 177: the corrected residual-obligation
witness and the new positive ZFS-membership witness), `storage-profiles` 101.
Contract suites: 8 + 90 + 6.

An earlier run of the same gate at `f20e79f` also ended `gate: PASS
build-test`; it is superseded by the run above because the ZFS provider
changed production sources.

Integration suites in that run: `integration` 102 checks, `storage-integration`
**177** checks (up from 153 at `90a0cbf`: the ownership and preflight evidence
bundle witnesses), `storage-profiles` 101 checks. Contract suites: 8 + 90 + 6.

## Ownership and preflight evidence bundles (section 6 workstream)

`ironkeeper device ownership` and `ironkeeper device preflight` accept
`--evidence-dir`. The bundle is written by the existing production bundle
boundary, so its manifest is schema-validated by the same code path the
acquisition command uses, and each manifest digest is an integrity check over
the preserved bytes - never a claim about provenance. The bundle preserves the
published document, the evidence records as the collection pass finalised them
(each bound to the subject and registration it observed) and the identity of
the pass (ordinal, process marker, interval, subject, registration and the
digest of the content that identity binds). Publishing the identity of a pass
is not authority: the preflight witness re-reads the preserved document and
still finds `decision: denied`, `execution_authority: not_granted`.

Non-vacuity of the new witnesses was demonstrated in an isolated tree
(`/tmp/irk-three`, a copy of the subject): emitting an empty identity digest
into `collection-identity.json` made exactly one named check fail -

    FAIL storage-integration (1 of 177 checks failed)
      - T: expected the identity binds the digest of the content it produced

- and the working tree of the subject was never touched by that mutation.

## Full mandatory mutation gate at `f20e79f`

Running in an isolated tree (`/tmp/irk-four`, `git archive` of exactly
`f20e79f`); its result is recorded in `non-vacuity.md` once it reaches a
terminal state. Until then no mutation verdict is claimed for `f20e79f`.

---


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
