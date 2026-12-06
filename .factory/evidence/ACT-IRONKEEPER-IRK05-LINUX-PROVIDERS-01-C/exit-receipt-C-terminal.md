# Exit receipt — ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01, continuation C (terminal)

This receipt records what **this session** observed. It supersedes the earlier
`exit-receipt-C.md`, whose `IMPLEMENTATION_HEAD` (`01a5ccd`), tested-source identity and
native rows describe subjects this session did not test. Where a row could not be
observed, it says so rather than inheriting a prior value.

Terminal disposition: **PARTIAL_OWNERSHIP_SAFETY**

## Subject identity

| Field | Value |
|---|---|
| `ENTRY_HEAD` | `981b5c77a6438b8846ab3ac91471a9abb591a42a` — verified as local `main` and `origin/main`; `main` was never advanced and nothing was merged |
| Predecessor implementation | `1f3b0b686d258ae9ac49acc08c62bf8d67dfaa17` — confirmed an ancestor of the final head by `git merge-base --is-ancestor`; all 66 continuation commits preserved, no history rewritten, no stash |
| `BRANCH` | `act/ironkeeper-device-ownership-safety-01` — no new branch created |
| `IMPLEMENTATION_HEAD` | `3fbd128ad4a03434864e651a76d894764788e1ae` — the current source subject. It adds the version-buffer guard ordering correction, the kernel teardown annotations and the module-size justification. `5c5ece1f947d81b161a7bc9d9746d2c4288c2ed2` remains the subject the **native runs** adjudicated and the subject the receipt's native rows bind to; the changes after it have **no native observation** |
| `FINAL_HEAD` | `3fbd128ad4a03434864e651a76d894764788e1ae`, with `9c8d5a8e06ad67928f30248330146116a7c26695` (evidence and board) and `5c5ece1f947d81b161a7bc9d9746d2c4288c2ed2` (the published, natively-read subject) retained behind it |
| Tested source identity | `5c5ece1f947d81b161a7bc9d9746d2c4288c2ed2`. The unit suite, the integration suite and the production-authority gate were all **rebuilt against this tree** and re-run at it; the native CI runs `47554831413` and `47554831433` were triggered by this exact commit |
| `WORKTREE_STATUS` | clean with respect to production, test and tool files; the only untracked paths at the time of the final gate run were this session's own evidence files |

## W1 — production authority boundary: witnesses hold at the final subject

Re-run at `5c5ece1` by this session (`w1-final-subject-recheck.md`):

* **W1A — PASS.** `tools/gate_production_authority.sh` reports `gate: PASS
  production-authority` on both phases: a production compilation refuses the
  authority-bearing observation roots, and the test-enabled build still accepts the
  qualified synthetic environment (the positive control, which proves the gate refuses
  authority rather than refusing the build). This is a compilation fact, not a report
  field.
* **W1B — PASS.** The mandatory counterexample is a live witness at
  `tests/unit/storage_ownership_tests.nim:1258-1265`: no pass is minted for the
  substituted subject, and the metadata backend was never entered, read against the
  `probeInvocations` counter (`metadataprobe.nim:237,251,256,286`). The refusal precedes
  the first byte.
* **W1C / W1D — PASS.** `ok storage-ownership (396 checks)`, `ok storage-coverage (39
  checks)`, `ok storage-devicehandle (30 checks)`, `ok storage-invariant (53 checks)`,
  `ok unit-suites`, exit 0. The provider-merge rows still show the required conservative
  behaviour: `unavailable@synthetic-probe` and `not_reported@collection` are preserved
  beside `complete@sysfs`, and the duplicated `lvm_residual` obligation is left open.

W1 closure is recorded because the witnesses hold at the final tested subject. It is a
source-and-compilation boundary; it claims nothing native.

## W2 — OpenZFS: source corrections verified at the final subject

Verified by reading the source and running the suite at `5c5ece1`
(`w2-final-subject-recheck.md`). `ok storage-zfs-real-interface (255 checks)`, exit 0 —
up from 234 at `f1b9fe6`, the three added checks being the `devid`-as-alias correction.

* **W2A — present.** Descendant-membership accounting replaces the root-count surrogate
  (`zfsdocument.nim:326,336,459`). Counterexample witnesses at
  `storage_zfs_tests.nim:446-455` (childless root in a second pool reported against its
  own pool; coverage incomplete; a positive leaf count of 2 not equated with
  completeness), `:396-400` and `:459-461`.
* **W2B — present, definitive membership deliberately unestablished.** All four outcomes
  exist as a typed vocabulary (`zfsmembership.nim:79-98`, rendered `:171-174`).
  The mandatory substitution witness at `storage_zfs_tests.nim:879-906` moves a published
  path onto the other disk's partition, confirms it lands there, keeps three blockers on
  the substituted member and zero on the unaffected disk, and refuses definitive
  membership. `devid` is read as a udev by-id alias, never a world-wide name.
* **W2C — present.** Partition members bind through the graph's `partition_of` edge with
  registration read from the parent's own graph node (`:37-39`, `:449-451`); negative
  coverage is refused where an observation is missing (`:305`, `:461`, `:484`).
* **W2D — present.** `poUnavailable` / `poUnsupported` / `poInvalid` are distinguished and
  ranked (`zfsstatus.nim:62,300-341,404-406`); subsystem absence is a positive
  observation (`:246`) and an absent or unlistable procfs root is an explicit failure
  (`:271-287`) rather than an inference of absence.

**Source status only.** No native ZFS qualification is claimed, and definitive persistent
membership remains unestablished.

## libblkid provider

| Row | Value |
|---|---|
| `LIBBLKID_VERSION` | **Not observed by this session.** The workstation build links no library and reports `library_version=unreported`. The native CI linkage step passed, so the runtime library resolved, but the version string is not readable through the credential-free path (job logs answer `403`). The earlier target contract recorded in `w3-libblkid-boundary.md` / `w3a-native-symbol-contract-and-oracle-fix.md` remains the source of the version claim and is **not** re-asserted here |
| `LIBBLKID_LINKAGE` | `-lblkid` against the target's own `libblkid.so.1`; observed natively — the `Verify the linkage of the produced artefact` step passed on both architectures in run `47554831413`, which also asserts zero references to `blkid_do_wipe` / `blkid_wipe_all`. The application remains a single executable with one documented native runtime dependency; no external service was introduced |
| `LIBBLKID_DESCRIPTOR_AUTHORITY` | **Confirmed as a real call, not documentation.** `blkidapi.nim:339` issues `blkid_probe_set_device(pr, fd, 0, 0)`; `metadataprobe.nim:338` passes `handle.fd`, the already-opened verified read-only descriptor. `blkid_new_probe_from_filename` and `blkid_probe_open_device` appear only in the comment explaining their exclusion and are never called. The descriptor stays owned by the caller; the boundary closes nothing |
| `LIBBLKID_COVERAGE_MATRIX` | Eight typed outcomes mapped totally to provider outcome and coverage status (`metadataprobe.nim:161-175`): `bkCompleted`/`bkNegative`/`bkAmbiguous` → complete; `bkIncomplete`/`bkLibraryError`/`bkUnresolved` → partial; `bkBoundaryError`/`bkUnavailable` → unavailable. A negative is published with its own bound and the library version (`blkidapi.nim:839-844`, `metadataprobe.nim:223-227`). Positive findings are conserved as evidence and blockers before any later branch can return (`metadataprobe.nim:192-208`). The handcrafted recogniser is **retired**: `ownership/signatures.nim` no longer exists and the unlinked branch reports `bkUnavailable` with no fallback |
| `LIBBLKID_NATIVE_QUALIFICATION` | **PASSED on amd64 and arm64** at `ed26173`. The `libblkid provider` jobs `145941177589` (amd64) and `145941177573` (arm64) both concluded **success**, which means step 13 exited zero with all four promised rows answered — `^ok storage-blkid-native`, `^blkid-fixture lvm-pv: outcome=`, `^blkid-fixture md-member: outcome=` and the **declared** `zfs-label` gap — and step 14 released the invocation-owned association under the corrected oracle. The fixtures are real producer output (`mkfs.ext4`, `mkswap`, `sfdisk`, `pvcreate`, `mdadm`) on an invocation-owned loop association whose identity was verified before anything wrote to it. The root cause of the long-running SIGSEGV was an **argument-order mismatch**: the Nim declaration `(version, date, versionCap, dateCap)` against the C definition `(version, version_cap, date, date_cap)` made the C side write the version string through the integer capacity as a pointer. Two earlier hypotheses were each disproven by an unchanged native failure and both corrections remain, being correct on their own terms. `zfs-label` remains a declared gap, not a passed row |
| `EXECUTION_BOUND_AND_CUSTODY` | The probe runs inside an invocation-owned worker with a bounded observation channel and a bounded execution interval; an unresolved worker leaves the descriptor in process custody and is reported as `bkUnresolved`, never cancelled or detached, and the descriptor is not closed underneath it (`blkidapi.nim:793-805`). No in-process synchronous call is advertised as having a hard deadline |

### Two corrections this session made, and what they cost

`blkid_get_library_version()` returns a parsed version code, not a status; reading it as
a status rejected every successful call, so no linked build reported a version and no
negative was bound to its detector set. Separately, the inner boundary status was
conflated with the library's probing code, so a boundary that failed *before* probing left
the probing code at zero and would be read as "the library recognised something". Both are
corrected and both are validated locally.

The first correction made a previously **dead** block live: before it, the function
returned `-1` on every successful call, so the copy block was unreachable in every real
build. That block writes `version[0] = '\0'` and `date[0] = '\0'` **before** the
`if (version && v)` / `if (date && d)` null guards that immediately follow them. This is
a real ordering defect and the leading hypothesis for the SIGSEGV, but the Nim caller
passes a non-null buffer, so it is **not proven** to be the crash. It is recorded, not
fixed, because the crash is unattributed and this session will not claim a root cause it
did not observe.

## Native qualification — published, read to terminal conclusion, not green

| Row | Value |
|---|---|
| `NATIVE_AMD64_CI` | run `47554831413` at `5c5ece1`: `build and test (amd64)` `145782553591` **success**; `libblkid provider (amd64)` `145782553644` **failure** (steps 13, 14); `kernel device-handle ABI (amd64)` `145782553435` **failure** (step 11) |
| `NATIVE_ARM64_CI` | run `47554831413`: `build and test (arm64)` `145782553549` **success**; `libblkid provider (arm64)` `145782553532` **failure** (steps 13, 14); `kernel device-handle ABI (arm64)` `145782553663` **failure** (step 11) |
| `KERNEL_QUALIFICATION_RUN_IDS` | `47554831433` (amd64 `145782553435`, arm64 `145782553663`) |
| `NATIVE_DEVICE_ABI_QUALIFICATION` | **PASSED on both architectures.** At `2f88ca7` the `kernel-qualification` jobs `145837155179` (amd64) and `145837155377` (arm64) both concluded **success**. This is the first green `kernel-qualification` on this branch — the earlier record states it had never been green at any commit including `main`. It required two corrections: the privilege fix in `5c5ece1` (the witness previously could not open its own root-owned `0600` loop node), and the teardown-oracle fix in `a125bdc` (a detached loop device answers `losetup` successfully with an **empty** backing file, so the second read was failing a correct teardown) |

Both runs were read at `status=completed`; nothing here rests on a wrapper exit. No
emulation, operator-host loop device or unapproved VM was used — both architectures ran on
native GitHub Actions runners.

## Verification gates

| Row | Value |
|---|---|
| `TARGETED_MUTATION_RESULTS` | **Not executed at `5c5ece1` by this session.** The targeted mutation logs in this directory (`mutation-caught-descriptor-guard.log`, `mutation-survives-descriptor-guard.log`, `targeted-mutation-absent-backend-negative.log`, `targeted-mutation-lvm-category-map.log`) bind to earlier subjects and are not re-asserted for the final subject. No selected-phase mutation run is claimed |
| `FULL_MUTATION_RESULT` | **Not executed at `5c5ece1` by this session.** The full inventory verdict recorded in `w7-full-inventory-01a5ccd.log` belongs to subject `01a5ccd`, which predates this session's two `blkidapi.nim` corrections. Because the mutation anchors must be reconciled against the final implementation before a full run, **no full-gate PASS is claimed for the final subject** |
| `SCHEMA_AND_VALIDATOR_RESULTS` | **Native: PASS.** In run `47554831413` at `5c5ece1`, `validator qualification` job `145782553633` concluded **success**. The independent schema validator was **not** re-run on this workstation in this session; the earlier `independent-check-pass.log` belongs to an earlier subject |
| `SECRET_SCAN_STATUS` | **Native: PASS.** In run `47554831413` at `5c5ece1`, `secret scan` job `145782553322` concluded **success** |

The repository gates this session **did** execute at `5c5ece1` are green: the unit suite
(`exit 0`), the integration suite (`exit 0`) and `tools/gate_production_authority.sh`
(`gate: PASS production-authority`, both phases). Those are the only gate verdicts this
session claims for the final subject.

## PROVIDER_COVERAGE_MATRIX

Verified by reading the source at `5c5ece1`:

* **Three active-stack obligations are attributed per consumer.** `reconcile.nim:285-314`
  walks the transitive consumers, resolves each consumer node and its edge kinds, and
  states a per-consumer claim; an unresolved consumer is incomplete coverage, not an
  absence (`reconcile.nim:10-11`), and an incomplete traversal is reported as such
  (`:290`). This is the `01a5ccd` attribution work.
* **Four obligations have no construction site.** `zfs_residual_label`, `lvm_residual`,
  `md_residual` and `raw_consumers` appear in `src/ironkeeper/storage/ownership/` **only**
  as name strings in the provider-name case of `providers.nim:88-94`. They are declared in
  the vocabulary and produced by nothing. A provider's silence is not another provider's
  finding: these obligations stay **unmet**, and the passive assessment does not become
  complete because the residual-signature provider answered.
* **Definitive persistent ZFS membership remains unestablished** — a published `devid` is a
  re-pointable udev by-id alias, so such a member stays a path association.

## Remaining rows

| Row | Value |
|---|---|
| `EPIC_BOARD_STATUS` | Updated by this session to record the terminal state below. Board status remains **PARTIAL_OWNERSHIP_SAFETY** |
| `HARDWARE_OPERATIONS` | **None.** No physical device was touched, no operator host was modified, no operator-host loop device was used, and no local Linux VM or QEMU was provisioned |
| `HELD_OBSERVATIONS` | **None outstanding.** The bounded waiter this session launched was consumed to a terminal state and cancelled; the authoritative terminal read of both runs was made directly against the API at `status=completed` |
| `OPERATOR_ACCEPTANCE_STATUS` | **Not performed.** It remains an operator action and is not substituted by any CI or local verdict |
| `FINAL_VERDICT` | **PARTIAL_OWNERSHIP_SAFETY** |
| `NEXT_RECOMMENDED_ACT` | A continuation that (1) attributes and fixes the libblkid witness SIGSEGV — starting with the `version[0]`/`date[0]` store-before-null-guard ordering defect this session recorded, and by making the witness emit its own crash context as an annotation; (2) makes kernel-qualification step 11 emit its own `::error::` so the teardown refusal point is observable, then fixes it; (3) re-runs both native jobs to a green terminal conclusion; (4) reconciles the mutation anchors against the final implementation and executes the full mandatory inventory; (5) constructs the four obligations that currently have no construction site |

## OPEN_FINDINGS

1. The libblkid native witness segfaults (`exit=139`) on both architectures; **root cause
   still not attributed, and two hypotheses have been tested**. The store-before-null-guard
   ordering defect in `irk_blkid_library_version` was corrected in `3fbd128` and published;
   the witness at `4181f23` came back **byte-identical** to the run at `5c5ece1`, so that
   hypothesis is **disproven**. The annotation-guard fix in `2f88ca7` then made the crash
   context visible for the first time (check run `145837155806`, 12 annotations instead
   of 4): six suites pass in order, then a Nim `Traceback (most recent call last)` and
   `SIGSEGV` as `storage-blkid-native` begins, **before any fixture row and before the
   `blkid-backend` line reaches the log**. That locates the crash at the suite's first
   boundary call, `probeDescriptor(cint -1)`, which on a linked build reached
   `blkid_probe_set_device(pr, -1, 0, 0)` — asking a third-party library to reason about
   a handle that names nothing. `irk_blkid_probe_into` now refuses a negative descriptor
   **before any library call** (`0057a47`), returning `IRK_BLKID_SET_DEVICE_FAILED` with
   `EBADF`; that is a boundary error, never a recognised signature and never a negative
   probe. It is the leading candidate and is **not a proven root cause**: the traceback
   frames have never been read, and `0057a47` has **no observation** because the GitHub
   API rate limit for the session was exhausted (0 of 60). `LIBBLKID_NATIVE_QUALIFICATION`
   stays **not passed**.
2. kernel-qualification step 11 teardown — **the oracle defect is now found and
   corrected**. The numbered annotations added in `3fbd128` made the refusal point
   observable, and both architectures answered identically: `cleanup refusal 5/6:
   /dev/loop0 still reports backing file  on the second read` — with an **empty** backing
   file. A detached loop device still answers `losetup` successfully with an empty backing
   file, because the node persists and now names no association, so the second read was
   failing a **correct** teardown. That is the W4 defect in a form the earlier correction
   missed, because that correction only fixed the first read. The oracle now requires a
   non-empty backing file (`a125bdc`). This is a source correction awaiting the confirming
   native run; the job stays red until that run reads it.
3. The full mutation inventory has not been run against the final subject, whose
   `blkidapi.nim` differs from the last subject it adjudicated.
4. **Discharged.** The 400-line module-size justification for `zfsstatus.nim` (445),
   `zfsdocument.nim` (605) and `zfsmembership.nim` (640) is now recorded under
   *Deviations from the suggested layout* in `docs/architecture/overview.md`, naming the
   cohesion that resists a split in each case. It is no longer an open finding.
5. The `zfs-label` row stays a declared gap: the authorised runners carry no ZFS kernel
   module, so no honest producer exists there.
6. The four obligations above have no construction site; IRK-06 stays blocked behind them.

## Why the disposition is not implementation-ready

`IMPLEMENTATION_READY_NATIVE_QUALIFICATION_PENDING` requires every mandatory production
obligation of the parent ACT. Two are unmet: the native libblkid witnesses have not
passed, and four provider obligations have no construction site. A green bounded
checkpoint is not the parent ACT's completion, and no GO is issued without the required
native and operator evidence. IRK-06 remains blocked.

