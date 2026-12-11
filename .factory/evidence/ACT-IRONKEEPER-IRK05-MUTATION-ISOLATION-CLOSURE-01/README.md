# ACT-IRONKEEPER-IRK05-MUTATION-ISOLATION-CLOSURE-01

**Terminal disposition: `MUTATION_ISOLATION_REPAIRED_NATIVE_QUALIFICATION_PENDING`**

Restore the mutation runner's publication-order invariant and repair the stale
mutation-isolation discriminator. Verification infrastructure and evidence
integrity only. The predecessor's native compilation correction is preserved
untouched.

## Identities

| Item | Value |
| --- | --- |
| Repository | `ironkeeper` (`git@github.com:s1onique/ironkeeper.git`) |
| Branch | `act/ironkeeper-device-ownership-safety-01` |
| Entry HEAD | `ba7765b80aebdf49890d3c2cca822df514967572` |
| Preserved implementation subject | `8582223dd2664c6ed04c6d43707718148558ed3a` |
| Remote branch HEAD observed at entry | `4e2214acd1c38f12e1da204548754409f8cf463e` |
| Predecessor disposition | `NATIVE_COMPILE_REPAIRED_QUALIFICATION_PENDING` |
| Implementation subject of this ACT | recorded in `IMPLEMENTATION-SUBJECT.md` (the commit that introduces this file cannot contain its own identity) |
| Native-qualified subject | **none** |

No reset, rebase, stash or history rewrite was performed. All predecessor
commits (`8582223`, `4e2214a`, `6fc86fa`, `c908fe6`, `466fb2d`, ...) remain in the
branch's history.

## W0 — the two defects, reproduced by execution

Witnesses: `witnesses/w0-publication-order.sh`, `witnesses/w0-stale-discriminator.sh`.
Logs: `logs/publication-order-red.log`, `logs/stale-discriminator-red.log`.

**(a) The stale discriminator.** The obsolete assertion searched the runner for
`cp "$WORK/ironkeeper"`, a command the corrected runner no longer contains. The
search ran inside a command substitution under `set -euo pipefail` (errexit is
re-enabled at line 172 of the discriminator), so the empty result ended the
witness:

    probe exit status: 1        (the command substitution terminates the shell)
    discriminator exit status: 1
    last twelve lines: ... ok   mutation-write: the mutation is written to the disposable target
    REPRODUCED: the discriminator emitted no artefact-installation diagnostic
    REPRODUCED: the discriminator never reached its own summary

This is the CI observation at `4e2214acd` reproduced locally: `ok mutation-write`
followed by an unexplained exit status 1.

**(b) The publication-order violation.** An instrumented campaign of the real
runner (a `cp` shim records publications into the primary `build/` and
restorations inside the disposable source tree) recorded:

    events recorded: 778
    publish .../repo/build/ironkeeper          (event 645)
    publish .../repo/build/ironkeeper-testing  (event 646)
    last restore event: 778   (restores observed: 776)
    restores that follow the first publish: 132

The two accepted executables were published while the four E-C1 mutation phases
(`admission-record-exact`, `custody-completion-gate`,
`qualification-configuration-binding`, `raw-consumer-exact-descriptor`) had not
yet executed. The runner still reported `gate: PASS storage-non-vacuity`.

## W1/W2 — the correction, verified by the same witnesses (GREEN)

    runner: the working tree (patch: none)
    runner exit status: 0
    publish .../repo/build/ironkeeper          (event 777)
    publish .../repo/build/ironkeeper-testing  (event 778)
    last restore event: 776
    restores that follow the first publish: 0
    observed ordering: ordered
    RESULT: PASS (the observed ordering is the expected one)

A forced failed campaign (`logs/publication-order-failed-campaign.log`) shows the
guard: `gate: FAIL publication-withheld: a failed campaign publishes no accepted
executable`, no publication event at all, and no PASS verdict — the incumbent
accepted executables are untouched.

The discriminator now observes the boundary by execution and asserts it with
four runs of `tools/mutation_publication_probe.sh` (the invariant plus three
negative controls) and two further executable checks. Suite verdict on this tree
(`logs/isolation-suite-green.log`):

    passed: 12  failed: 0
    RESULT: PASS — every injected interruption was contained


## Conservation of the mutation inventory

The complete phase inventory, every witness phrase and every mandatory assertion
is preserved. Verified against the entry subject:

    entry phases: 47        current phases: 47        diff: none
    entry witness phrases: 47   current witness phrases: 47   diff: none
    grep 'expect_\|restore$' diff: one added line (`restore`, the terminal
    restoration boundary); nothing removed

The predecessor's interruption witnesses are preserved verbatim:
`interrupted-run`, `interrupted-artefacts`, `interrupted-cleanup`,
`abandoned-verdict`, `mutation-target`, `mutation-write`.

The only behavioural changes are:

1. publication moved to a single terminal stage after the last restoration;
2. publication is withheld when the campaign failed;
3. the mutation obligation is discharged after it has been verified restored;
4. the selection's verdict line states whether the run was targeted or complete;
5. the discriminator's obsolete textual assertion replaced by executable
   observations with explicit diagnostics.

Nothing was replaced by a constant PASS. Every assertion that could fail still
fails: the three negative controls exist to prove it.

## Isolation-suite verdict

`tools/gate_mutation_isolation.sh` -> **exit 0**, `passed: 12  failed: 0`,
`RESULT: PASS - every injected interruption was contained`.
This is the suite CI runs as `Check the mutation-isolation witnesses`.

## Native qualification status

**Not established for this subject.** No `gate: PASS storage-non-vacuity` and no
native compilation result exists at the commit this ACT introduces.

* The last independent full-inventory PASS belongs to `4e2214acd` (workflow
  `48724478375`, amd64 job `149778552399`, arm64 job `149778551952`). That
  subject is not this one, so the result is preserved as evidence about
  `4e2214acd` and is **not** claimed for the correction.
* The local workstation cannot run the inventory: the gate refuses a dirty
  primary tree, and in a disposable copy of `HEAD` the local compiler refuses
  with `src/ironkeeper/contracts/validator.nim(39, 8) Error: cannot open file:
  jschema` (`$HOME/.nimble/pkgs2` is absent).
* The local toolchain is not the native toolchain: Nim 2.2.4 [MacOSX arm64] with
  Apple clang 15.0.0, against the pinned Nim 2.4.2 `linux_amd64`/`linux_arm64`.

See `w3-verification.md` for the exact text of every refusal.

## Remaining operator action

1. Publish the branch (no usable push credential on this workstation; the exact
   command is in `IMPLEMENTATION-SUBJECT.md`).
2. Observe `ci` and `kernel-qualification` to a terminal conclusion on amd64 and
   arm64 at the published subject.
3. Obtain the complete-inventory PASS at that subject (a targeted run is not a
   complete qualification).
4. Then the native ZFS qualification, then `LAB-IRK-OWNERSHIP-SAFETY-01`.

`GO_OWNERSHIP_SAFETY` is **not** claimed. IRK-06 remains blocked. No physical
disk or pool operation was performed, and `main` was not touched.
