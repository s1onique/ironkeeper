# Handoff at the final subject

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
