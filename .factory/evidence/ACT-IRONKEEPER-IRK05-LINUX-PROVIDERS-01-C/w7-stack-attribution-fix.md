# W7 active-stack attribution — the bounded correction that landed

The previous document in this directory recorded an attempt at the stack-completeness fix
that was **too blunt** and had to be reverted. This document records the version that landed,
and what the executed evidence showed.

## What the source actually showed once read rather than assumed

The consumer enumeration at `src/ironkeeper/storage/ownership/reconcile.nim:305-331` attributes
each consumer of the subject by what the kernel says about it:

* `dm_uuid` starting `mpath-` → `ecMultipath`, with the claim naming the aggregate and its path;
* `dm_uuid` starting `LVM-` → `ecLvmLv`, with the claim naming the logical volume;
* any other `dm_uuid` → `ecDmMapping`;
* and — this was the real gap — the graph already reads `md/level` into
  `BlockNode.mdLevel` (`graph.nim:55,203-205`), yet **no line of `src/` or `tests/` ever used
  it**, and `ecMdArray` (`types.nim:45`, wire name `md_array` at `:133`) was produced by
  nothing. An MD array holding the subject was recorded as an unattributed
  `ecBlockDependency`.

So the honest statement about `reconcile.nim:416-432` is narrower than the earlier finding
claimed: the three active-stack obligations do rest on a real observation — a complete
enumeration of the subject's consumers with per-consumer attribution — but that observation
was **unqualified** in the report, and one of the three families (MD) was not attributed at all.

## What changed (`01a5ccd`)

1. **MD consumers are attributed.** A consumer exposing `md/level` is recorded as
   `ecMdArray` with the level in the claim — *"the MD array md0 (level raid1) has sdc as one of
   its members"* — instead of an unnamed dependency.
2. **Each complete row now states the observation it rests on.** `lvm_active`, `md_active` and
   `multipath` each carry a reason naming either the positive attribution and its count, or the
   negative they are entitled to: *"every consumer of the subject was enumerated and none
   exposes an md/level attribute"*. A claim that names its evidence can be audited; the old
   bare `poComplete` could not, which is exactly how this session first misread it.
3. **Fail closed on an unidentified subsystem.** A device-mapper consumer whose uuid matches
   none of the attributed families — dm-crypt, dm-verity, a thin or cache target — is a stacked
   relationship whose subsystem was never identified. While one is present the *absence* of an
   LVM, MD or multipath relationship is not established, so all three obligations become
   `poPartial`, the unmapped consumers are **named**, and a finding is recorded.

No completeness was borrowed and none was claimed more widely than before; the change makes the
claim auditable and lowers it where an observation is genuinely missing.

## Witnesses (`tests/unit/storage_ownership_tests.nim`, 14 new checks)

They drive the real `collectOwnership` over purpose-built synthetic hosts, not fixtures of the
conclusion:

* the existing LVM-attributed host: the LVM row names the `LVM-` attribution and its count, the
  MD and multipath rows name the negative they rest on;
* an **MD host** (`md0` with `md/level = raid1` holding `sdc`): the consumer is recorded as
  `ecMdArray` membership carrying the level, it is *not* left as an unattributed dependency,
  and the `md_active` row states the array attribution;
* a **dm-crypt host** (`dm-9` with uuid `CRYPT-sysfscrypt-0a1b` holding `sdd`): all three
  obligations report `partial`, the reason names `dm-9` and the word *unattributed*, the
  relationship survives as a blocker, a finding is recorded, and the report is not complete.

Executed: `ok storage-ownership (396 checks)` and `ok unit-suites`, `RUN_EXIT=0` — the 14 new
checks pass and none of the 382 pre-existing ones regressed. An earlier run of the same build
reported `FAIL storage-ownership (1 of 396 checks failed)` on *"the unidentified subsystem is
preserved as a blocker"*; that was a **wrong expectation in the witness**, not a wrong
implementation — the claim carries the kernel name `dm-9`, not the dm name `cryptvol` — and it
was corrected in the witness rather than in the code.

## Gate phases

Two phases were added to `tools/gate_storage_non_vacuity.sh`, each reversing the production
behaviour and requiring the corresponding witness to fail:

* `md-attribution` — `if consumerNode.mdLevel.len > 0:` → `if false:`, expecting
  *"the MD consumer is recorded as array membership with its level"* to fail;
* `stack-unattributed-subsystem` — `if unattributedDm.len > 0:` → `if false:`, expecting
  *"all three stack obligations go partial on an unidentified subsystem"* to fail.

The script parses (`bash -n`). Their executed verdicts are recorded below.

## Re-qualification at the new subject

The change touches production source, so the earlier full-gate verdict at `820c7b8` no longer
belongs to this subject and the gates were re-run in an isolated `git worktree` at `01a5ccd`
(`git worktree add /tmp/irk05c-qual 01a5ccd`, so the working tree was never mutated), with the
CI-pinned jschema checkout supplied through `IRK_DEPS_PATH=/tmp/irk05c-jschema/src` and
`XDG_CACHE_HOME` under `/tmp` because `$HOME` is unwritable here.

* `tools/gate_build_test.sh` → **`gate: PASS build-test`**, `BUILDTEST_EXIT=0`: the four
  type-checks, the build, and the unit, contract and integration suites with test isolation all
  pass. The contract and integration results matter here, because the change adds reason text
  to published provider rows; neither the document-level checks nor schema drift objected.
* `tools/gate_storage_non_vacuity.sh` → **`gate: PASS storage-non-vacuity`**, `INVENTORY_EXIT=0`:
  43 phases, 45 `gate: ok` lines (the 43 plus the two restore proofs), zero `gate: FAIL`. Both
  new phases are witnessed and failed as expected — `md-attribution` and
  `stack-unattributed-subsystem` — and none of the 41 existing phases regressed. Full log:
  `w7-full-inventory-01a5ccd.log`.

