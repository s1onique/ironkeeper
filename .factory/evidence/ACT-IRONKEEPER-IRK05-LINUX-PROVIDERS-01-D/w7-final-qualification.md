# W7 — Final qualification of continuation D

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 — CONTINUATION D.

This file records the final qualification state at the continuation's
implementation subject. It states the exact tested subject of every result and
marks every result that is **not** established as not established. Nothing in
this file is inferred from a filename.

## 1. The exact tested subject

| Row | Value | How it was read |
| --- | --- | --- |
| IMPLEMENTATION_HEAD | `f6a846427299083413c7c78c31f43965805fdea1` | `git log --oneline -8`; the tip of `act/ironkeeper-device-ownership-safety-01` |
| BRANCH | `act/ironkeeper-device-ownership-safety-01` | `git branch -vv`; tracks `origin/…` at the same SHA |
| `main` | `61e8b0ddb3449cbd6b5d1631e18da54b9e0aad21` | **not advanced** by this continuation |
| `origin/main` | `61e8b0ddb3449cbd6b5d1631e18da54b9e0aad21` | **not pushed** |
| ENTRY_HEAD | `61e8b0ddb3449cbd6b5d1631e18da54b9e0aad21` | the supplied expected entry HEAD |
| PREVIOUSLY_NATIVE_QUALIFIED | `ed261737b3de69accc587d7d0f85edcad99105ef` | ancestor of HEAD; the native CI subject |

The nine continuation-D commits, all ancestors of `f6a8464`:

```
f6a8464 evidence(irk05-d): record the publication of the continuation
6248d5f docs(irk05-d): prepare the operator acceptance of the device-ownership subsystem
8290bf8 feat(irk05-d): qualify the guarded capability lifecycle over an invocation-owned device
e04c172 feat(irk05-d): retain the raw ZFS backend artefact in the evidence bundle
0d312f0 feat(irk05-d): take an admission reservation and keep the custody of an unresolved worker
0760a4c feat(irk05-d): observe the raw consumers of a device through procfs
f1eff71 feat(irk05-d): construct the three residual-ownership providers from one acquisition
229cfa0 fix(irk05-d): mutate only inside an invocation-owned disposable source tree
37c8fa0 evidence(irk05-d): reconcile the subjects, correct the mutation accounting and index the evidence
```

## 2. The mandatory repository gates — green at the implementation subject

These are the repository-owned gates, read from the artefacts in `gates/`. They
were executed once, at the implementation subject, and are not repeated here.

| Gate | Verdict | Artefact |
| --- | --- | --- |
| Build | `==> build complete` | `gates/build.log` |
| Typecheck (main) | `SuccessX` | `gates/typecheck-main.log` |
| Typecheck (unit / contract / integration) | success | `gates/typecheck-unit.log`, `typecheck-contract.log`, `typecheck-integration.log` |
| Unit suites | `ok unit-suites` — 24 suites green, incl. `storage-ownership (454 checks)`, `storage-zfs-real-interface (261 checks)` | `gates/test-unit.log` |
| Integration suites | `ok integration-suites` — `integration (102 checks)`, `storage-integration (179 checks)`, `storage-profiles (101 checks)` | `gates/test-integration.log` |
| Contract suites | `ok contract-suites` — `ownership-contract (8 checks)`, `contracts (90 checks)`, `version-contract (6 checks)` | `gates/test-contract.log` |
| Test isolation | `gate: PASS test-isolation` — 4 concurrent unit runs and 2 concurrent integration runs succeeded | `gates/test-isolation.log` |
| Schema drift | `embed_schemas: OK (12 schemas, no drift)` | `gates/schema-drift.log` |
| Strict reader rejects a truncated report | `error: schema is false (/unknown_member_0000)` + `error code: schema_validation_failed` — the reader refused the bad document | `gates/generate-truncated-report.log` |

### Independent schema validation

The strict JSON reader was exercised against a document with an unknown member
and **failed closed** (`schema_validation_failed`). The remaining
`generate-*.log` and `crosscheck-*.log` files are the reader's own empty
output for the conforming cases.

## 3. The full mutation inventory — INCOMPLETE

The mutation gate reached a **terminal verdict** in this session. The verdict is
a **FAIL**, recorded verbatim in `/tmp/irk-nonvac2.log` (retained in the
bundle as `gates/storage-non-vacuity-*.log`) and in the gate's own summary:

```
gate: FAIL storage-non-vacuity: failed mandatory step(s): acquisition-separation scope-coverage production-seam
```

**There is therefore no authoritative successful terminal result for the
complete mutation inventory at `f6a8464`.** Per the standing instruction, this
is recorded as **INCOMPLETE** and is **not** reported as PASS.

### What the run did establish

The run executed a substantial part of the inventory and every witness it
reached **failed for the expected reason** — the mutated implementation
produced the expected failure:

```
gate: ok   primary-tree-unchanged-before (the primary working tree is untouched)
gate: ok   identity-conflict (the witness failed as expected)
gate: ok   exact-precision (the witness failed as expected)
gate: ok   missing-counter (the witness failed as expected)
gate: ok   backend-timeout (the witness failed as expected)
gate: ok   smart-bitmask (the witness failed as expected)
gate: ok   scsi-protection (the witness failed as expected)
gate: ok   health-acquisition (the witness failed as expected)
gate: ok   ata-reconstruction (the witness failed as expected)
gate: ok   unit-serial (the witness failed as expected)
gate: ok   parent-trust (the witness failed as expected)
gate: ok   manifest-no-overwrite (the witness failed as expected)
gate: ok   native-flags (the witness failed as expected)
gate: ok   pending-defect-count (the witness failed as expected)
gate: ok   maintenance-scope-fail-closed (the witness failed as expected)
gate: ok   maintenance-subject-match (the witness failed as expected)
gate: ok   maintenance-before-acquisition (the witness failed as expected)
gate: ok   evidence-digest (the witness failed as expected)
gate: ok   observation-interval (the witness failed as expected)
gate: ok   extra-provider-merge (the witness failed as expected)
gate: ok   md-attribution (the witness failed as expected)
gate: ok   stack-unattributed-subsystem (the witness failed as expected)
gate: ok   zfs-membership-observation (the witness failed as expected)
gate: ok   zfs-basename-fallback (the witness failed as expected)
gate: ok   zfs-allocation-class-shape (the witness failed as expected)
gate: ok   zfs-per-pool-completeness (the witness failed as expected)
gate: ok   zfs-member-registration (the witness failed as expected)
gate: ok   restored-binaries (the shipped binaries are the restored ones)
gate: ok   restored-implementation (the suite is green)
gate: ok   primary-tree-unchanged-after (the primary working tree is untouched)
```

**The restoration checks passed** and the primary working tree was verified
untouched before and after the run. That is the mutation-isolation property
(W1) holding under a real run.

### Why three witnesses failed

The three failing witnesses share one identical symptom. Each reported "the
suite failed, but not on the expected witness", and in all three the actual
failure is a missing binary in the disposable tree:

```
FAIL integration (1 of 1 checks failed)
  - T: expected the binary under test exists (…/source/build/ironkeeper)
FAIL storage-integration (1 of 1 checks failed)
  - T: expected the binary under test exists (…/source/build/ironkeeper-testing)
FAIL storage-profiles (1 of 1 checks failed)
  - T: expected the binary under test exists (…/source/build/ironkeeper-testing)
FAIL integration-suites (3 suite(s) failed)
```

The three affected witnesses are `acquisition-separation`, `scope-coverage` and
`production-seam`.

**Interpretation, stated as a hypothesis and not as a finding.** The failure
is *the build inside the disposable source tree did not produce the binary*,
not *the mutation failed to be detected*. The three failing witnesses are the
three whose expected witness is asserted against the **production binary**
(`ironkeeper`) and the **testing binary** (`ironkeeper-testing`) built from the
disposable tree; the witnesses that passed assert against the unit-suite
binary path that the same build step did produce. This is consistent with a
build artefact problem in the disposable tree, and consistent with the earlier
observation that a sandbox-wiped temporary tree caused a spurious failure of
the same shape. **ROOT_CAUSE: unproven.** It was not established inside this
ACT, and establishing it is explicitly out of scope here.

### What this means for the verdict

* `LOCAL_MUTATION_QUALIFICATION`: **incomplete**. There is no authoritative
  successful terminal result for the complete inventory at `f6a8464`.
* `DETACHED_GATE_CUSTODY`: **unresolved**. The parked waiting command was
  cancelled; its successful termination is **not** an authoritative
  observation of the original gate's exit status and establishes nothing.
* `ROOT_CAUSE`: **unproven**.
* The per-mutation evidence for every witness that ran is preserved above and
  in `gates/storage-non-vacuity-*.log`; nothing was discarded.

The complete mutation campaign is **deferred to native CI**, where the
disposable tree, the toolchain and the temporary-directory lifetime are under
the CI runner's control rather than a workstation sandbox's.

### Mutation accounting (carried forward, unchanged)

| Class | Count | Record |
| --- | --- | --- |
| Named mutation discriminators (predecessor full-gate log) | **43** | each an `=== non-vacuity: <title> ===` heading followed by `gate: ok <name> (the witness failed as expected)` |
| Restoration checks (PASS markers, not mutations) | **2** | `restored-binaries`, `restored-implementation` |
| Separately executed ZFS artifact-digest mutation | **1** | `…-C/c-w2c-mutation-novacuity.log` — `3 of 258 checks failed`; restoration `…-C/c-w2-unit-after-fix.log` — `258 checks` |

Total mutations actually executed across the ACT: **44** (43 + 1).

## 4. The native qualifications

| Qualification | Subject | Status |
| --- | --- | --- |
| Native CI, amd64 | `ed26173` | **green** — predecessor evidence, carried forward (`…-C/c-w4-native-ci-runs.log`) |
| Native CI, arm64 | `ed26173` | **green** — predecessor evidence, carried forward |
| Native libblkid witnesses | `ed26173` | **green** on both architectures — predecessor evidence |
| Native libblkid / kernel at `f6a8464` | `f6a8464` | **NOT RUN** — no native run identifier is claimed for this subject |
| Native ZFS qualification | — | **NATIVE_ZFS_QUALIFICATION_PENDING** — no authorised ZFS-capable substrate was available |
| Kernel guarded lifecycle, real device | — | **NOT RUN** — no authorised native environment |

**The predecessor's native green at `ed26173` is evidence for `ed26173`, not
for `f6a8464`.** The continuation-D implementation changed `ownership.nim`,
`collect.nim`, `metadataprobe.nim`, `rawconsumers.nim`, `reconcile.nim`,
`zfsstatus.nim`, `admissionlock.nim`, `blkidapi.nim` and `guard.nim`; none of
that change has been executed on a native amd64 or arm64 runner.

The local build **does not link libblkid**, and the unit log says so
explicitly:

```
blkid-backend: linked=no library_version=unreported library_date=unreported superblock_flags=0 partition_flags=0 reason=this build does not link libblkid, so the residual signature backend is unavailable; this is not a signature observation
blkid-native: not-executed (this build does not link libblkid)
```

`not-executed` is a **coverage gap**, and it stays visible as one. A green
local suite that permits a declared missing witness is not proof that the
missing witness ran.

## 5. The secret scan — result preserved, provenance qualified

The scan result is real and is preserved:

```
4:28AM INF 271 commits scanned.
4:28AM INF scanned ~6604292 bytes (6.60 MB) in 1.12s
4:28AM INF no leaks found
```

Artefact: `gates/secret-scan.log`.

**Provenance caveat.** Gitleaks was installed on this host with `GOSUMDB=off`.
That installation therefore **did not establish the normal Go module checksum
verification**, so the scanner binary's own provenance is not established by
the Go module database. The observed scan result is preserved as an observed
result; the **scanner's provenance must be qualified through a trusted pinned
distribution or through CI** before the scan is treated as authoritative.

## 6. Operator acceptance

`docs/labs/LAB-IRK-OWNERSHIP-SAFETY-01.md` is **prepared** and **not
executed**. The operator owns the execution on Proxmox. Nothing in this ACT
ran it over SSH, and nothing in this ACT authorises an intrusive operation.

`OPERATOR_ACCEPTANCE_STATUS`: **owed to the operator** — no acceptance
evidence exists.

## 7. The hardware and authorisation boundary

No physical hardware operation, operator-host modification, autonomous SSH,
local Linux VM, QEMU, release, deployment or merge was performed or is
authorised. `main` was not advanced. No IRK-06 work was started. The guarded
lifecycle qualification used **invocation-owned synthetic block devices**, not
a physical surface, and performed no surface read, no device self-test and no
metadata mutation.

## 8. Open findings

| ID | Finding | Status |
| --- | --- | --- |
| F-01 | The complete mutation inventory did not reach a successful terminal verdict at `f6a8464` (three witnesses failed on a missing disposable-tree binary) | open; campaign deferred to native CI |
| F-02 | Root cause of the three failing witnesses is unproven | open; investigation out of scope for this ACT |
| F-03 | Mutation campaign performance: the unit suite costs ~15.7 s per run and the gate has 42 build+suite phases (~1700 s+), which exceeds a workstation foreground budget | open; **separate follow-up finding**, remedy not implemented in this ACT |
| F-04 | Excessive background polling during qualification | open; **separate follow-up finding**, remedy not implemented in this ACT |
| F-05 | The secret scanner's provenance is unqualified (installed with `GOSUMDB=off`) | open; qualify via trusted pinned distribution or CI |
| F-06 | No qualified libblkid detector exists for the ZFS residual label (`zfs-label`) | open; an explicit unresolved obligation |
| F-07 | Native libblkid, kernel and ZFS qualifications are not executed at `f6a8464` | open; pending authorised native environment |
| F-08 | Operator acceptance on Proxmox is not executed | open; owed to the operator |
| F-09 | Durable recovery of unresolved workers across process restart | **IRK-06 — out of scope, not started** |

## 9. Terminal disposition

**PARTIAL_OWNERSHIP_SAFETY.**

The parent ACT's mandatory production obligations are implemented and their
local witnesses are green, but three mandatory qualifications are not
established at the implementation subject: the complete mutation inventory
(no successful terminal verdict), the native qualifications at `f6a8464` (no
run identifier), and the operator acceptance (never executed). Under the
standing rule that a disposition must not be weakened to manufacture closure,
and that a green job which permits a declared missing witness is not proof
that the witness ran, the ACT ends at **PARTIAL_OWNERSHIP_SAFETY**.

**OPERATOR_ACTION:** publish the committed implementation and execute the
mandatory qualification in CI — the complete mutation inventory, the native
amd64 and arm64 runs, the native libblkid and kernel qualification, the native
ZFS qualification on an authorised ZFS-capable substrate, and finally the
operator acceptance `LAB-IRK-OWNERSHIP-SAFETY-01` on Proxmox.
