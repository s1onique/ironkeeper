# Exit receipt — ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01, continuation C (terminal)

This receipt records what **this session** observed. Rows that could not be observed say so
rather than inheriting a prior value.

**Terminal disposition: PARTIAL_OWNERSHIP_SAFETY**

## Subject identity

| Field | Value |
|---|---|
| `ENTRY_HEAD` | `981b5c77a6438b8846ab3ac91471a9abb591a42a` — the head named by the assignment. The branch had already advanced past it: the session found the worktree at `da67796`, which is a descendant of it, and all of that history was **preserved**. Nothing was rewritten, no branch was created and no stash was used |
| `IMPLEMENTATION_HEAD` | `7167472` — the W2C change that references the captured backend artifact by its digest |
| `FINAL_HEAD` | `dd51694` — the board and documentation commit, with the implementation and evidence commits behind it |
| `BRANCH` | `act/ironkeeper-device-ownership-safety-01` — no new branch created |
| `WORKTREE_STATUS` | clean with respect to production, test and tool files. The only modified path at the final check was this session's own evidence file, and the only untracked paths are this session's evidence logs plus `gitleaks-report.json`, which the secret-scan gate produces |
| Tested source identity | The unit, contract and integration suites, the production-authority gate and the full mutation inventory were all **rebuilt against the final tree** and re-run at it. The native CI runs adjudicate subject `ed26173` |

## W1 — production authority boundary: closed, on witnesses

* **W1A — PASS.** `tools/gate_production_authority.sh` reports `gate: PASS
  production-authority` on both phases: a production compilation refuses the
  authority-bearing observation roots (`undeclared field: 'roots'`), and the
  test-enabled build still accepts the qualified synthetic environment (the
  positive control). This is a **compilation** fact, not a report field.
* **W1B — PASS.** The mandatory counterexample is a live witness at
  `tests/unit/storage_ownership_tests.nim:1247-1300`: no collection pass is minted
  for the substituted subject, no digest, no sealed report, and
  `metadataprobe.probeInvocationCount() == 0` — the refusal precedes the first
  byte. A positive control enters the backend exactly once, so the zero count is
  not vacuous.
* **W1C — PASS.** `assessEligibility` (`safety/guard.nim:203`) is the single
  operation-specific evaluator, called at initial evaluation (`:552`),
  post-acquisition revalidation (`:369`) and consumer entry (`:752`). All seven
  mandatory discriminators are live witnesses exercised through the real
  `runGuarded` consumer.
* **W1D — PASS.** Subject identity is reconciled at the end of the observation
  interval before sealing; an unsuccessful pass leaves no reusable pending
  authority; every opened descriptor has one responsible owner with guaranteed
  cleanup on completion, refusal and exception; positively established findings
  survive a later acquisition failure.

**A real defect was found and fixed.** The working tree carried an **uncommitted**
modification to `storage/safety/maintenance.nim` that replaced the maintenance-window
subject check `if scope.subjectKey != subject:` with `if false:`, disabling the
guard's maintenance-authority subject boundary. Before the fix: `FAIL
storage-ownership (5 of 396 checks failed)`, including `a refused maintenance
authority caused no collection: expected 18 but got 19`. After restoring the check:
`ok storage-ownership (396 checks)`, `ok unit-suites`, exit 0.

This closure is a **source-and-compilation boundary** and claims nothing native.

## W2 — OpenZFS: source verified, native tier open

`zfsstatus.nim` / `zfsdocument.nim` / `zfsmembership.nim` decomposition kept.

* **W2A — PASS (source).** Descendant-membership accounting (`accountSubtree`,
  zfsdocument.nim:360) replaces the root-count surrogate. All six mandatory
  counterexamples are live witnesses (storage_zfs_tests.nim:446-455, :384-388,
  :357-373, :390-394, :466-470, :457-464, :396-400, :376-382); each lowers the
  coverage and the valid positives of unrelated branches and pools are conserved.
* **W2B — PASS (source), definitive membership deliberately unestablished.** The
  property interface was qualified against the **real producer** (`zfs-2.4.2-pve1`)
  in bounded read-only operator-host captures (`w2b-operator-devid-capture.md`,
  `w2b-sas-devid-capture.md`): the exact argv, the actual output, the exit
  semantics and the cross-document join. `devid` is a transport-dependent udev
  by-id alias with partition scope, absent on NVMe-leaf vdevs, and never the
  disk's world-wide identifier. The four outcomes are a typed vocabulary
  (zfsmembership.nim:79-98) and no build reaches `maReconciled`. The mandatory
  substitution witness (:879-955) moves a published path onto the other disk's
  partition, keeps three blockers on the substituted member and zero on the
  unaffected disk, and refuses to fabricate definitive membership. No active label
  read occurs in the passive provider.
* **W2C — PASS (source).** Fresh registration is reconciled through the graph's
  `partition_of` edge with validated partition ancestry; missing observations
  refuse the coverage; provenance is retained; the native device-number decoder is
  kept. **This session added the missing backend-artifact digest**: `artifactDigest`
  is computed over the stdout exactly as received and published as
  `sha256:<digest>` in the provider result's `sourceVersion`, as an integrity check
  and never as a proof of provenance. Non-vacuity was demonstrated: with the digest
  suppressed, `FAIL storage-zfs-real-interface (3 of 258 checks failed)` — exactly
  the three new checks — and the restored implementation re-ran green.
* **W2D — PASS (source).** No unsupported inference of ZFS absence from an
  incomplete procfs enumeration; the six backend states are distinct and ranked;
  a qualified empty inventory is preferred over an inference; resource limits and
  failure provenance are kept.

**Source status only.** No native ZFS qualification is claimed and the W2 native
tier remains outstanding.

## The libblkid provider

| Row | Value |
|---|---|
| `LIBBLKID_VERSION` | **Not observed by this session.** The workstation build links no library and reports `library_version=unreported`. The native CI job records the version of the runner's own library and **has now run** (`libblkid provider` jobs `145941177589` amd64 and `145941177573` arm64, both `success`), but the version string itself is not readable through the credential-free path. The version claim remains the one recorded from the target host in `docs/architecture/overview.md` (2.41-5) and is **not** re-asserted here |
| `LIBBLKID_LINKAGE` | `-lblkid` against the target's own `libblkid.so.1`. **Observed natively**: the CI step "Verify the linkage of the produced artefact" succeeded on both architectures in run `47604897972`, asserting the linkage and zero references to `blkid_do_wipe` / `blkid_wipe_all`. One executable, one documented native runtime dependency, no external service |
| `LIBBLKID_DESCRIPTOR_AUTHORITY` | **Confirmed as a real call.** `blkidapi.nim:358-362` issues `blkid_new_probe()` then `blkid_probe_set_device(pr, fd, 0, 0)`; `metadataprobe.nim:338` passes `handle.fd`, the already-opened verified read-only descriptor. `blkid_new_probe_from_filename` and `blkid_probe_open_device` appear only in the comment explaining their exclusion and are never called. The descriptor stays owned by the caller; the boundary closes nothing |
| `LIBBLKID_COVERAGE_MATRIX` | Eight typed outcomes mapped **totally** to provider outcome and coverage status (`metadataprobe.nim:161-176`): `bkCompleted`/`bkNegative`/`bkAmbiguous` → complete; `bkIncomplete`/`bkLibraryError`/`bkUnresolved` → partial; `bkBoundaryError`/`bkUnavailable` → unavailable. A negative establishes only the absence of recognized signatures **under the qualified probing configuration** and never that the medium holds no data, no proprietary metadata or no residual ownership outside that detector set (`:223-227`). Positive findings are conserved as evidence and blockers before any later branch can return (`:192-208`). The six recognised formats have their own categories (`:136-157`); residual metadata is not evidence that a subsystem is active. The handcrafted recogniser is **retired** — `ownership/signatures.nim` no longer exists and the unlinked branch reports `bkUnavailable` with no fallback |
| `LIBBLKID_NATIVE_QUALIFICATION` | **PASSED on amd64 and arm64** at `ed26173`. The `libblkid provider` jobs `145941177589` (amd64) and `145941177573` (arm64) concluded **success**, and every substantive step passed, including "Compile the boundary against the target header", "Verify the linkage of the produced artefact", "Run the native libblkid witnesses" and "Release the invocation-owned device". The fixtures are real producer output (`mkfs.ext4`, `mkswap`, `sfdisk`, `pvcreate`, `mdadm`) on an invocation-owned loop association whose identity was verified before anything wrote to it. **The `zfs-label` row is a declared gap, not a passed row** — the authorised runners carry no ZFS-capable environment, and it is reported as `not-executed` |
| `EXECUTION_BOUND_AND_CUSTODY` | The probe runs inside an invocation-owned worker with a bounded wait and one honest state: DONE, UNRESOLVED (the worker is neither cancelled nor detached and the descriptor it reads stays open in process custody) or FAILED (the worker could not be started and nothing was read). The 5 s bound bounds **how long the caller waits**, not how long the library may run — the source says so in those words and states that no in-process synchronous call has a hard deadline (blkidapi.nim:65-71). An unresolved probe is reported as `bkUnresolved`, never as a negative, and the descriptor is not closed underneath it (metadataprobe.nim:339-347) |

## Native qualification — published, read to a terminal conclusion, green

| Row | Value |
|---|---|
| `NATIVE_AMD64_CI` | run `47604897972` at `ed26173`: `build and test (amd64)` `145941177392` **success**; `libblkid provider (amd64)` `145941177589` **success**; `secret scan` `145941177586` **success**; `validator qualification` `145941177622` **success** |
| `NATIVE_ARM64_CI` | run `47604897972`: `build and test (arm64)` `145941177552` **success**; `libblkid provider (arm64)` `145941177573` **success** |
| `KERNEL_QUALIFICATION_RUN_IDS` | `47604898018` — `kernel device-handle ABI (amd64)` `145941177512` **success**; `(arm64)` `145941177691` **success** |
| `NATIVE_DEVICE_ABI_QUALIFICATION` | **PASSED on both architectures.** The kernel job writes the fixture expectations from the **kernel's own interfaces** — sysfs `dev`, the `uevent` `DISKSEQ`, the queue logical/physical block sizes and the sysfs sector count (kernel-qualification.yml:139-167) — and the witness compares its own observations against that independent file, refusing to qualify without it (storage_devicehandle_tests.nim:203-229). The mandatory negative control — the same binary with the fixture removed — still fails as it must (kernel-qualification.yml:235-247) |

Both runs were read at `status=completed` with `conclusion=success`; nothing here rests
on a wrapper exit. The step-level detail was read for all four native jobs. **No
emulation, operator-host loop device or unapproved VM was used** — both architectures
ran on native GitHub Actions runners (`ubuntu-24.04`, `ubuntu-24.04-arm`).

The `gh` credential on this workstation is invalid (`the token in default is invalid`),
so the results were read through the **unauthenticated** API. That path yields job and
step statuses and annotations but not the job logs, so the substantive rows inside a
passing step were not read directly.

## Verification gates

| Row | Value |
|---|---|
| `TARGETED_MUTATION_RESULTS` | **Executed and passed for the new invariants.** The W2C artifact digest: with the digest suppressed by mutation the suite failed **exactly** the three new checks and no others — `FAIL storage-zfs-real-interface (3 of 258 checks failed)` — and the restored implementation re-ran green (`ok storage-zfs-real-interface (258 checks)`). The W1 maintenance-window boundary is covered by the inventory entries `maintenance-subject-match` and `maintenance-before-acquisition`, both of which passed. This is **targeted**, and is not a claim of a full gate PASS |
| `FULL_MUTATION_RESULT` | **PASS — the complete mandatory inventory.** `tools/gate_storage_non_vacuity.sh` ran on the final tested production subject: **44 mutations, 0 failures**, `gate: PASS storage-non-vacuity`, ending in its own restore proofs (`the shipped binaries are the restored ones`, `the restored implementation is green`). Every mutation in the repository ran; this is a full gate PASS, not a selected-phase qualification. A **killed** first attempt (terminated at 34 of 44) left `collect.nim` mutated; it was restored immediately with `git checkout --` and the gate was re-run from the beginning. The killed run is preserved and is **not** counted as evidence |
| `SCHEMA_AND_VALIDATOR_RESULTS` | **PASS.** `gate_schema_drift.sh` → `gate: PASS schema-drift`; `gate_remote_schema_integrity.sh` → `RESULT: PASS — the qualification input integrity holds`; `gate_independent_check.sh` → `gate: PASS independent-check` — the independent validation ran with `check-jsonschema==0.31.2`, the version CI pins, a **second and independent** implementation rather than this project's own validator. The contract suite passes (`ok contract-suites`, exit 0) |
| `SECRET_SCAN_STATUS` | **PASS.** `gate_secret_scan.sh` → `gate: PASS secret-scan: no findings`; 257 commits scanned, no leaks. The gate was first observed **failing closed** with no scanner present (`gate: FAIL secret-scan: scanner is missing or not executable: gitleaks`) and then run against gitleaks 8.30.1, the version CI pins. The native `secret scan` job `145941177586` also concluded `success` |
| `HARDWARE_OPERATIONS` | **None.** No physical storage device was read, written, scanned, wiped or opened. No pool was imported or exported, no label was written, no device was altered. The native qualifications used disposable images and invocation-owned loop associations on authorised runners. The ZFS property captures in `w2b-*.md` are bounded **read-only** observations made in an earlier session and were not re-run here |
| `HELD_OBSERVATIONS` | **None.** Every terminal observation was consumed: the mutation gate's verdict, all ten gate verdicts, the unit/contract/integration suite exits, the four native CI job results and their step-level detail, the non-vacuity mutation run, and the publication preflight |
| `PROVIDER_COVERAGE_MATRIX` | See `LIBBLKID_COVERAGE_MATRIX` above for the eight typed residual-signature outcomes. The active-stack obligations (`lvm_active`, `md_active`, `multipath`) are reported from the enumeration of the subject's consumers with **per-consumer attribution**; a device-mapper consumer outside the attributed families makes all three obligations **partial** and names the consumer, because while such a relationship exists the absence of an LVM, MD or multipath relationship is not established. The residual obligations `zfs_residual_label`, `lvm_residual`, `md_residual` and `raw_consumers` remain **declared in the vocabulary with no construction site** (`providers.nim:88-94`), so no provider's silence is treated as another provider's finding |
| `EPIC_BOARD_STATUS` | **Updated.** `EPICS.md` records the W1 closure with its witnesses and states that it is a source-and-compilation boundary; records W2 with its source verdict and its still-open native tier kept apart; records the libblkid coverage precisely; records the green native qualification superseding the earlier "not green" checkpoint without deleting that record; and records the full mutation PASS and the corrected loop-teardown oracle. The IRK-05 status line now reads "implementation partial; native qualification green; operator acceptance pending". The broken ADR-0017 link in `EPICS.md` was corrected to the file that exists. `docs/architecture/overview.md` no longer claims the libblkid linkage read-back "has not been executed" — it now cites the passing native step. ADR-0017 was already amended to match the enforced boundary and was **not** rewritten; no new ADR was created |
| `OPEN_FINDINGS` | 1. **The `zfs-label` libblkid row is a declared gap** — no authorised runner carries a ZFS-capable environment. 2. **The W2 native tier is outstanding** — the ZFS provider has no native run. 3. **Definitive persistent ZFS membership stays unestablished** by observation, because the `devid` mapping into the accepted vocabulary is unqualified. 4. **The `zfs_residual_label`, `lvm_residual`, `md_residual` and `raw_consumers` obligations have no construction site.** 5. **No invocation-owned admission lock exists**, so intrusive execution remains unavailable. 6. **`LIBBLKID_VERSION` was not observed** by this session. 7. **Operator acceptance has not been executed** |
| `OPERATOR_ACCEPTANCE_STATUS` | **Not started.** The operator live acceptance (`LAB-IRK-OWNERSHIP-SAFETY-01`) has not been executed. Tiers 2 and 3 are now green, but acceptance is a separate, operator decision and is not claimed |
| `FINAL_VERDICT` | **PARTIAL_OWNERSHIP_SAFETY.** W1 is closed on witnesses; W2 is source-verified with its native tier open; the libblkid provider is implemented, natively qualified on both architectures and integrated. The parent ACT's remaining obligations — the four residual obligations' construction sites, the invocation-owned admission lock, the guarded native capability lifecycle, the W2 native tier and operator acceptance — are **not** all satisfied, so no implementation-ready disposition is claimed |
| `NEXT_RECOMMENDED_ACT` | Close the four residual obligations that have a declared name and no construction site (`zfs_residual_label`, `lvm_residual`, `md_residual`, `raw_consumers`) and the invocation-owned admission lock, then execute the W2 native tier on a ZFS-capable authorised runner, then seek operator acceptance. IRK-06 remains blocked |

## Publication

One bounded push preflight was performed and it is **blocked**: the agent sandbox cannot
read the operator's SSH keys (`Operation not permitted` on the key file), so
`git@github.com: Permission denied (publickey)`. No credential reconnaissance was
performed beyond that single preflight. The branch is a **strict fast-forward** over the
published remote head — 15 commits ahead, 0 behind — so nothing was rewritten, and `main`
was neither advanced nor pushed. The operator command is:

```sh
git push -u origin act/ironkeeper-device-ownership-safety-01
```
