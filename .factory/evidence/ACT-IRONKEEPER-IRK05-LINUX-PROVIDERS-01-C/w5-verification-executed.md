# W5 — verification executed on the current subject

Subjects: `07989e4` for the build/unit/contract/integration gates and `820c7b8`
for the storage non-vacuity inventory, both on branch
`act/ironkeeper-device-ownership-safety-01`. `git diff --stat 07989e4 820c7b8` is
one file — `tools/gate_storage_non_vacuity.sh` — so the production and test sources
those gates exercised are identical, and `820c7b8` is the corrected gate whose
correction is described below. Host: macOS arm64, Nim 2.2.4. Nothing here is native
Linux qualification: the native rows of W3 remain unexecuted and are recorded as
blocked on W3.

## Environment adaptation, stated because it changed how a gate was invoked

This session cannot create `~/.cache/nim` (`mkdir` returns `Operation not
permitted`), which is where the toolchain puts its nimcache by default. The first
invocation of the authoritative gate therefore failed with
`cannot create directory: …/.cache/nim/ironkeeper_r` — an environment failure, not
a product one. The gate exposes `NIM` as the toolchain path, so the gate was
re-run unchanged through a wrapper that adds exactly one switch,
`--nimcache:/tmp/irknimcache`. No gate flag, command or assertion was altered, and
no requirement was relaxed.

## Gates executed to a terminal conclusion

| Gate | Result |
| --- | --- |
| `gate_build_test.sh` | **PASS** at `07989e4` — typecheck-main, typecheck-unit, typecheck-contract, typecheck-integration, build, test-unit, test-contract, test-integration, test-isolation (4 concurrent unit runs, 2 concurrent integration runs) |
| `gate_production_authority.sh` | **PASS** — production compilation refuses the authority-bearing observation roots; the test-enabled build still accepts the qualified synthetic environment (positive control) |
| `gate_schema_drift.sh` | **PASS** — embedded schemas match the repository |
| `gate_remote_schema_integrity.sh` | **PASS** (exit 0) — remote schema references resolve |
| `gate_independent_check.sh` | **PASS** with the pinned validator — 33 `gate: ok` lines ending `gate: PASS independent-check` |
| `gate_secret_scan.sh` | **PASS** with the pinned scanner — `scanner exit status = 0`, `no findings` |
| `gate_fault_injection.sh` | **PASS** — `passed: 21 failed: 0`, including `independent-check-missing-validator: the gate exited 1` |
| `gate_storage_non_vacuity.sh` | **PASS** at `820c7b8` — 41 mutation phases plus its two restore proofs, 43 `gate: ok` lines, 0 failures |
| `gate_ci_bootstrap.sh`, `gate_requalification_decision.sh` | exit 0 |

Logs: `build-test-pass-final-subject.log`, `production-authority-pass.log`,
`schema-drift-pass.log`, `schema-integrity-pass.log`, `independent-check-pass.log`,
`secret-scan-pass.log`, `gitleaks-report-empty.json`, `fault-injection-pass.log`,
`storage-non-vacuity-pass-820c7b8.log`, `ci-bootstrap-pass.log`,
`requalification-decision-pass.log`.

## The mutation inventory: a stale anchor found, proven, corrected

Three phases first reported `the suite failed, but not on the expected witness`
(`acquisition-separation`, `scope-coverage`, `production-seam`). That was not
treated as a flake, and the expected witness was not edited to match. It was
reproduced on an **unmodified** subject in a throw-away worktree: building the
test-enabled variant the way the gate did (`-d:ironkeeperTesting` alone) aborts the
compiled-CLI suite with `unhandled exception: key not found: subject` at
`tests/integration/storage_cli_tests.nim:205`
(`gate-build-integration-stale-variant-aborts.log`), while building it the way
`tools/build.sh` does (`-d:ironkeeperTesting -d:ironkeeperTestSeams`) makes the same
suite pass its 382 checks (`gate-build-integration-patched-variant-green.log`). The
cause is W1A: the observation-root substitution a compiled-CLI witness needs lives
behind `ironkeeperTestSeams` alone, so a variant without it withholds the fixture
subject, the ownership document carries no `subject` key, and the suite dies before
the witness the phase names. `build_integration` was corrected to carry both
definitions (`820c7b8`); the production variant stays free of both, which is what
the `production-seam` phase mutates, so that phase still means what it says. The
re-run reached its own verdict: `gate: PASS storage-non-vacuity`.

Two earlier attempts are kept rather than hidden.
`storage-non-vacuity-partial-abandoned.log` is a run terminated before its verdict
while the gate still built its test variant without the seams; its labels are not
citable as evidence. And an attempt killed at a tool deadline before its `EXIT`
restore trap ran left `storage/identity.nim` mutated (`icAmbiguous` →
`icProbable`), which was restored from HEAD and the tree confirmed clean. That is
why every mutating run in this segment happens in a throw-away worktree, and the
inventory worktree was clean afterwards (`git status --porcelain` empty).

## External tools, and what their hashes do and do not establish

Both tool-bearing gates first **failed closed** with no tool present —
`scanner is missing or not executable: gitleaks`
(`secret-scan-gate-fails-closed-missing-tool.log`) and `executable not found:
check-jsonschema` (`independent-validator-fails-closed-missing-tool.log`) — and no
PASS was claimed from those exits. They were then run at the versions the
repository's CI already pins: `check-jsonschema 0.31.2` in an isolated virtual
environment, the same version `ci.yml` installs into its validator venv, and
`gitleaks 8.30.1` from the upstream release archive, whose SHA-256 was checked
against that release's own checksums file — downloaded alongside the archive in the
tool directory, not committed here, since a hash of an upstream file is an integrity
check on the bytes fetched and not a provenance record — and reported `OK`. That
digest is an integrity check on the archive that was fetched; it does not
authenticate who published it. The scanner used here is the `darwin_arm64` build of
the pinned version while CI uses the `linux_x64` build of the same version, so the
platform differs and the version does not; the Linux scan still belongs to the CI
job, and its verdict is not claimed here.

A separate applicability finding: this continuation changes **no public contract or
schema document** — `git diff --name-only` from `ENTRY_HEAD` touches no file under
`docs/contracts` or the schema tree, only ZFS test fixtures — so the independent
validator had no changed public contract to adjudicate, while it still passed as a
whole-repo check.

## Targeted mutation: the descriptor the probe is bound to

The W3 provider is only entered through a descriptor that has already been
verified against the object the pass resolved
(`metadataprobe.nim`, `verifyHandle` → refusal before any library call). A
targeted mutation was run against exactly that guard:

```
- if not verified.ok:
+ if false:
```

Executed in a throw-away worktree at the same commit, so the shared worktree was
never left mutated.

* **Before the witness** — the whole unit suite stayed **green**: 0 failing
  checks, exit 0 (`mutation-survives-descriptor-guard.log`). The guard was
  enforced by no test that runs on this host: the only substitution refusal in the
  provider suite sits behind the native availability gate, so in a build that links
  no library the guard could be deleted unnoticed. That is the failure mode AGENTS
  .md calls a test that proves only that its reimplementation agrees with itself,
  and it was real.
* **After the witness** — the same mutation fails: `FAIL storage-blkid-native (2 of
  14 checks failed)`, first failure
  `expected to find does not name the device in this build does not link libblkid,
  so the residual signature backend is unavailable` (`mutation-caught-descriptor-
  guard.log`). The suite exits non-zero.

The witness added is `descriptorAuthorityWitnesses` in
`tests/unit/storage_blkid_native_tests.nim`: it hands the probe a path naming an
ordinary file while the pass resolved a device, and requires the refusal to be
attributed to the descriptor rather than to the absent backend —

```
blkid-authority: performed=false ok=false evidence=0 providers=1
  coverage=covPartial
  reason=the opened descriptor does not name the device the pass resolved:
         the opened descriptor is not a block device
```

so a build with no library reports **which** of its two independent reasons
applied, instead of collapsing "not authorised" into "backend absent". The
provider suite went from 6 to 14 checks (15 under mandatory mode, the extra one
being the mandatory-mode refusal itself).

## Mandatory-mode control on the same binary

`IRONKEEPER_BLKID_QUALIFICATION=mandatory` exits non-zero with exactly one failure,
the named library-absence refusal, while the new authority witness passes
(`mandatory-refusal-after-witness.log`). Absence of the library is still never
reported as a signature observation.

## Targeted mutations on the two remaining provider invariants

Both were run in throw-away HEAD worktrees against the real production boundaries,
and each anchor was verified before the run rather than assumed.

* **An absent backend must never become a negative probe.** In
  `src/ironkeeper/storage/safety/blkidapi.nim` the unlinked-build branch was
  changed to report `bkNegative` instead of `bkUnavailable`. The suite failed on
  five named checks across two suites — `an absent backend is never a negative
  signature observation`, `… leaves the provider unavailable`, `… leaves the source
  coverage unavailable` in storage-ownership, and `a descriptor the kernel refuses is
  not a completed negative` in storage-blkid-native
  (`targeted-mutation-absent-backend-negative.log`). That W3A/W3C invariant is
  therefore witnessed on every platform, including a host that links no library at
  all.
* **A recognised format keeps its own category.** In `classifyCandidate` the LVM
  mapping was changed from `category: ecLvmPv` to `category: ecFilesystemSignature`;
  the suite failed on `the candidate LVM2_member maps to its evidence category`
  (`targeted-mutation-lvm-category-map.log`). An LVM PV signature is not a filesystem
  signature, and that mapping is pinned by a witness instead of by its own agreement
  with itself.

Two other probes applied **no mutation at all**, because their anchor strings were not
present in the final implementation; each said so rather than pretending to have run.
The first is kept as `control-unmodified-subject-run.log`, which is evidence that the
unmodified subject is green and **not** evidence about any invariant. The second was
discarded as a non-witness. Recording them matters: an anchor that silently stops
matching is exactly how a mutation inventory decays, and it is the same failure mode
the corrected gate above had.
