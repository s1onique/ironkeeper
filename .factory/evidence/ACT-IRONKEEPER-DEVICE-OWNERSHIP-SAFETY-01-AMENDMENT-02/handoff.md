# Handoff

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
then `git@github.com: Permission denied (publickey)`. This was re-observed
at this subject and no credential reconnaissance was repeated. The previously
authorised operator push handoff therefore applies: the commits
`05ca4f3`, `05eb136`, `90a0cbf` and the evidence commit are local and await
operator push. No CI run exists for them, and none is claimed.

## Native kernel and CI qualification (separate from source status)

Recorded in `kernel-qualification.md`. The workflow
`.github/workflows/kernel-qualification.yml` is prepared for amd64 and arm64
with independent kernel expectations and a cleanup step that fails on
unresolved loop ownership, but it has **never been executed**: no push, so
no run. The native discriminators that need a Linux runner remain open:
actual permission refusal, descriptor inheritance across `exec`, the actual
C memory boundary, a successful guarded no-op consumer, revocation of an
acquired capability, and refusal when ownership or maintenance authority
changes before consumer entry. Missing-device refusal is **not** treated as
a substitute for capability-lifecycle qualification.

## Open mandatory workstreams (unchanged, still open)

* Qualified descriptor-bound `libblkid` provider - absent.
* Active and residual ZFS ownership, LVM ownership, MD ownership - absent;
  an absent required provider keeps intrusive eligibility **indeterminate**.
* Multipath and raw-consumer exclusion model - absent.
* The exclusion mechanism named by a maintenance declaration
  (`ironkeeper-admission-lock` plus the kernel exclusive claim) - declared,
  **not implemented**; intrusive execution therefore remains unavailable.
* Ownership and preflight evidence bundles - absent: only the `storage`
  command publishes a bundle through `writeBundle`; the `ownership` and
  `preflight` paths publish none (`evidenceDir` exists only in
  `StorageOptions`).
* Native amd64 and arm64 qualification - prepared, not executed.
* Operator live acceptance `LAB-IRK-OWNERSHIP-SAFETY-01` - not executed; no
  intrusive, physical or operator-host operation was authorised or
  performed.

Disposition remains **PARTIAL_OWNERSHIP_SAFETY**. No GO is issued and IRK-06
was not started.
