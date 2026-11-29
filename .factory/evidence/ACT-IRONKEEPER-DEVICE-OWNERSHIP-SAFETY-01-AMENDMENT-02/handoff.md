# Handoff

## Continuation at `46483b8b19d1b0431df890299c4dc49576a74d72`

Disposition: **PARTIAL_OWNERSHIP_SAFETY**. No GO, no IRK-06.

What this continuation closed, and with what evidence:

* **The last stale mandatory mutation.** `missing-provider` mutated
  `reconcile.nim` to drop the record the reconciliation keeps for a swap source
  it could not resolve, yet its named witness still passed - that report is
  incomplete for other reasons, so `not complete` never depended on the deleted
  record. A check now pins the finding itself
  (`the unresolved swap source is reported as a finding`) and the case names it.
  Verified in both directions in an isolated tree: mutated suite fails 2 of 270
  checks including that witness; the restored subject is green at 270 checks.
* **Inventory before more edits.** `recovery/mutation-inventory.md` lists all
  38 mandatory mutation cases with the exact source anchor each rewrites, the
  witness it must flip and the verification command. Each anchor was counted in
  the committed file at this subject: `anchor checks: 38 not-exactly-once: 0`.
* **One full mandatory run against the final subject.** `gate_storage_non_vacuity.sh`
  ran once in a clean clone of `46483b8` (never concurrently with another
  mutation gate), with its scratch directory pinned outside the sandbox temp:
  `40` `gate: ok` lines - the 38 cases plus `restored-binaries` and
  `restored-implementation` - zero `gate: FAIL`, `gate: PASS storage-non-vacuity`.
  Every case log was read back and compared with the witness that case declares:
  `checked: 38 mismatch: 0`. The clone reported no modified source afterwards.
  Logs: `nonvacuity-final2-gate.log`, `nonvacuity-final2-logs/` (38 files).
* **The authoritative build/type-check/test gate at the same subject**, in its
  own clone: `gate: PASS build-test` (13 `gate:` lines, 28 suite results `ok`,
  zero `FAIL`) - `build-test-final2.log`.
  Toolchain `Nim Compiler Version 2.2.4 [MacOSX: arm64]`; validator jschema
  `a936862556f24fde475059c560c1a13f00291457`, the same commit
  `JSCHEMA_COMMIT` pins in CI.

What is still open, unchanged in kind from the previous continuation: the
descriptor-bound `libblkid` provider (and with it every residual-metadata
obligation), the exclusion mechanism, LVM/MD/multipath/raw-consumer qualified
providers, and the three native capability-lifecycle discriminators of section 4
- no witness anywhere establishes a **granted** capability, because a grant needs
both an authoritative persistent identity and an established exclusion, neither
of which an invocation-owned synthetic device can supply today. The sequence
that would close them is recorded in `acceptance-obligations-final.md`. Native
CI (amd64 and arm64) has not been executed in this session; nothing here claims a
CI result.

## Continuation at `ac781d9cb69599fed8bd9496e69427d1d8397122`

Disposition: **PARTIAL_OWNERSHIP_SAFETY**. No GO, no IRK-06.

Completed after the `f20e79f` continuation, each qualified against exactly
this subject:

* **Active ZFS membership provider** (`c72e1557`, production subject of the
  final gate): `storage/ownership/zfs.nim` observes the kstat tree the ZFS
  module publishes at `<proc>/spl/kstat/zfs/<pool>/vdev-<n>` - the
  established kernel interface the ZFS tooling itself uses - and binds each
  published vdev path to a device number through the sysfs inventory this
  invocation already built. No device is opened, no ZFS label format is
  parsed, and an unresolvable vdev path is reported unresolved rather than
  guessed. Active membership is now inside the ownership assessment, so a
  host with imported pools can reach `assessmentComplete`; the fail-closed
  behaviour when the kstat tree is absent is unchanged. Evidence:
  `zfs-membership.md` (28 unit checks `storage-zfs-membership`, ten
  pass-level witnesses in `storage-ownership` at 269 checks, a positive
  integration witness, `storage-integration` at 179 checks).
* **Two new mandatory mutation cases** (`ac781d9`, test-only):
  `zfs-membership-observation` (a pass that drops the membership result it
  derived) and `zfs-unbound-member` (a provider that binds an unresolved
  vdev path by guessing). Both were verified non-vacuous against an
  isolated tree before the inventory commit, and the full mandatory
  mutation gate was then run once against the final subject in an isolated
  `git archive` tree (`/tmp/irk-nine`); result recorded in `non-vacuity.md`.
* **Authoritative build/type-check/test gate** at `c72e155` (production
  sources identical at `ac781d9`): `gate: PASS build-test`, every step
  individually `ok`, per-suite counts in `status.md`.
* **Residual ZFS label, LVM, MD, multipath and raw-consumer obligations**
  stay declared and open, which keeps `prerequisitesComplete` false and
  intrusive execution unavailable - the correct fail-closed state until the
  descriptor-bound `libblkid` provider lands.

Still open, in the order that unblocks the rest:

1. **Qualified descriptor-bound libblkid provider** - the only path by
   which the residual metadata obligation (filesystem signature, partition
   table, residual ZFS label, LVM/MD residual, swap) can ever close.
2. **The exclusion mechanism** (`ironkeeper-admission-lock` plus the
   kernel exclusive claim) - declared by the scope contract, not
   implemented; intrusive execution therefore remains unavailable
   regardless of provider completeness.
3. **The capability lifecycle witnesses** on a Linux runner (amendment
   Section 4): grant, single consumer entry, revocation, refusal when
   ownership or maintenance authority changes before entry, permission
   refusal, descriptor inheritance across `exec`, the C memory boundary,
   loop allocation identity and cleanup-identity qualification.
4. **Native amd64 and arm64 execution** of `kernel-qualification.yml` and
   the Linux-runner unit/contract/integration gates, recorded separately.
5. **LVM/MD active-and-residual and raw-consumer providers** beyond the
   passive sysfs view, once the qualified metadata probe exists.

Push handoff unchanged: authenticated pushing from this workstation is
unavailable (`Load key "...id_ed25519": Operation not permitted`,
`git@github.com: Permission denied (publickey)`). The previously authorised
operator push handoff is requested; no credential reconnaissance was
repeated and no CI run is claimed for any of these commits.

---

## Continuation at `f20e79f7302e65778776dfeafd165f193fe403de`

Disposition: **PARTIAL_OWNERSHIP_SAFETY**. No GO, no IRK-06.

Completed in this continuation, each qualified against
`f20e79f7302e65778776dfeafd165f193fe403de`:

* collection, maintenance and provider authority corrections - see
  `authority-corrections.md`, `counterexamples.md`, and Section 1 to 3 of
  `acceptance-obligations-final.md`;
* ownership and preflight evidence bundles (`--evidence-dir`) on the real
  binary, with witness non-vacuity demonstrated in an isolated tree;
* the authoritative build/test/type-check gate: `gate: PASS build-test`,
  every step individually `ok`, `storage-integration` at 177 checks;
* the full mandatory mutation (non-vacuity) gate, run once against exactly
  this subject in an isolated `git archive` tree - result and per-case logs
  in `non-vacuity.md` and `nonvacuity-logs/`.

Open source obligations, in the order that unblocks the rest:

1. **Qualified descriptor-bound libblkid provider.** Without it the residual
   metadata obligation can never close, so `prerequisitesComplete` can never
   become true, so no intrusive operation can ever be authorised on a real
   host. Use the established library, bind it to an open descriptor, and
   report `not_observed` when the probe cannot run.
2. **Active and residual ZFS ownership provider.** Until it runs,
   `assessmentComplete` is false on every real host, which is the correct
   fail-closed behaviour but leaves the guard permanently unavailable.
3. **LVM/MD active and residual, and raw-consumer providers.** The passive
   sysfs view already sees the relationships; the residual obligations need
   qualified providers.
4. **The capability lifecycle witnesses** (Section 4 of the amendment): a
   second Linux witness binary in `kernel-qualification.yml` that installs
   the observation seam, presents a maintenance document naming
   `kernel-exclusive-claim`, and then shows grant, single consumer entry,
   revocation, and refusal when ownership or maintenance authority changes
   before entry. Run it on the runner against the invocation-owned loop
   device and keep its log.
5. **Native amd64 and arm64 execution** of `kernel-qualification.yml`, and
   the unit/contract/integration gates on Linux runners, recorded separately
   from anything executed on a workstation.

Push handoff: authenticated pushing from this workstation is unavailable -
`git push` fails with `Load key
"/Volumes/UserData/Users/chistyakov/.ssh/id_ed25519": Operation not permitted`
and `git@github.com: Permission denied (publickey)`. The commits are local and
complete; the previously authorised operator push handoff is requested. No
further credential reconnaissance was performed.

---


Source subject of the corrections:
`90a0cbf22f648433b0ea6404396db9bcd1277999`
(`test(safety): make the mandatory mutation witnesses bite their boundaries`).
The evidence commit that carries this record is the child of that commit.
Parent ACT HEAD at the start of this continuation:
`20191c9a82e7467c9481f894b92c89d55eb51ac7`.

## Qualification actually executed at `90a0cbf2`

1. **Authoritative build/type-check/test gate** -
   `tools/gate_build_test.sh` with the CI-pinned `jschema` at
   `a936862556f24fde475059c560c1a13f00291457` (its `git archive HEAD` tree
   digest `323f47f85dba93a0f96bd3ffd6ec964abe2663e260c988596d7a49a0d68573a8`
   matches the CI-pinned digest). Result: `gate: PASS build-test`, with
   `typecheck-main`, `typecheck-unit`, `typecheck-contract`,
   `typecheck-integration`, `build`, `test-unit`, `test-contract`,
   `test-integration` and `test-isolation` each individually `ok`. Every
   unit, contract and integration suite reported `ok` with its check count;
   `storage-ownership` ran 261 checks.
2. **Full mandatory mutation (non-vacuity) gate** -
   `tools/gate_storage_non_vacuity.sh`, run once against `90a0cbf2` in an
   **isolated tree** so that no mutation ever touched the working tree of the
   subject. Result: `gate: PASS storage-non-vacuity`; 38 individual case
   results, each `gate: ok`, including the two cases the amendment named for
   particular attention (`issued-identity`, `mandatory-geometry`), plus
   `restored-binaries` and `restored-implementation`. The mutated tree was
   afterwards verified byte-identical to the subject (`diff -rq`), so every
   source mutation was restored. All per-case logs are preserved under
   `nonvacuity-logs/`.

No wrapper exit status, partial case count or authored workflow was used as
a gate result.

## Push handoff

Authenticated pushing from this workspace is unavailable: `git push origin
HEAD` fails with `Load key "...id_ed25519": Operation not permitted` and
then `git@github.com: Permission denied (publickey)`. This was observed once
for this ACT and is not re-probed. The previously authorised operator push
handoff therefore applies: every commit from `05ca4f3` up to the tip of this
branch is local and awaits operator push. The implementation subject is
`46483b8b19d1b0431df890299c4dc49576a74d72`; the evidence of this continuation
sits on top of it and changes no `src/`, `tests/`, `schemas/` or `tools/` file,
so the tip carries exactly the qualified sources. No CI run exists for them,
and none is claimed.

## Native kernel and CI qualification (separate from source status)

Recorded in `kernel-qualification.md`. The workflow
`.github/workflows/kernel-qualification.yml` is prepared for amd64 and arm64
with independent kernel expectations, allocation-identity verification before
use and before detach, and a cleanup step that **fails** when the loop
ownership is unresolved - but it has **never been executed**: no push, so no
run.

State of the section 4 native discriminators, stated exactly:

* actual permissions of the native witness, actual permission refusal,
  descriptor inheritance across `exec`, and the actual C memory boundary -
  **witnessed in source** (`storage-devicehandle`, Linux-gated, and the
  `devapi` slot guards), **executed only on a Linux runner**, which has not
  happened for this subject;
* loop allocation identity before use and before cleanup, and cleanup failing
  on unresolved ownership - **implemented in the workflow**, not executed;
* an actual successful guarded no-op consumer, revocation of an acquired
  capability, and refusal when ownership or maintenance authority changes
  before consumer entry - **NOT MET as witnesses**: no witness anywhere
  establishes a *granted* capability, because a grant requires an
  authoritative persistent identity **and** an established exclusion, and no
  authorised invocation-owned synthetic device can supply either today. The
  sequence that would close them is recorded in
  `acceptance-obligations-final.md`.

Missing-device refusal is **not** treated as a substitute for
capability-lifecycle qualification.

## Open mandatory workstreams (current)

* Qualified descriptor-bound `libblkid` provider - absent; without it the
  residual-signature obligation can never close.
* Residual ZFS label, residual LVM and MD metadata, the raw-consumer
  obligation - no qualified provider; an absent required provider keeps
  intrusive eligibility **indeterminate** (fail-closed).
* **Active** ZFS membership - implemented since `c72e155` from the kstat tree
  the ZFS module publishes, part of the passive undertaking and of the
  mandatory mutation inventory.
* LVM, MD and multipath - the passive sysfs graph view exists; the active and
  residual obligations have no qualified provider.
* The exclusion mechanism named by a maintenance declaration
  (`ironkeeper-admission-lock` plus the kernel exclusive claim) - declared,
  **not implemented**; intrusive execution therefore remains unavailable.
* Ownership and preflight evidence bundles - published since `f20e79f`
  (`--evidence-dir` through the production bundle boundary) and witnessed;
  publishing that identity is not authority.
* Native amd64 and arm64 qualification - prepared, not executed.
* Operator live acceptance `LAB-IRK-OWNERSHIP-SAFETY-01` - not executed; no
  intrusive, physical or operator-host operation was authorised or
  performed.

Disposition remains **PARTIAL_OWNERSHIP_SAFETY**. No GO is issued and IRK-06
was not started.
