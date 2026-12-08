# ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 — CONTINUATION D
# Authoritative evidence index

This file is the single index of every result this ACT relies on. It names the
implementation subject, the gate results, the native subjects and the outstanding
obligations. Every row below was read from the artefact it names; no row is
inferred from a filename.

## 0. The final qualification result of continuation D

The final qualification of this continuation is recorded in
**`w7-final-qualification.md`** in this directory, and the **mandatory exit
receipt** — every named field and the single terminal disposition — is
**`exit-receipt-D.md`**. Read those two files for the full receipt.

Its terminal verdict is **PARTIAL_OWNERSHIP_SAFETY**, and the decisive
facts are:

| Row | Value |
| --- | --- |
| IMPLEMENTATION_HEAD | `f6a846427299083413c7c78c31f43965805fdea1` |
| Mandatory repository gates | **green** at `f6a8464` — build, typecheck (main/unit/contract/integration), unit suites, integration suites, contract suites, test isolation, schema drift, strict-reader fail-closed |
| FULL_MUTATION_RESULT | **INCOMPLETE** — the gate reached a terminal verdict, and it is `gate: FAIL storage-non-vacuity: failed mandatory step(s): acquisition-separation scope-coverage production-seam`. There is **no** authoritative successful terminal result for the complete inventory at `f6a8464`. |
| LOCAL_MUTATION_QUALIFICATION | **incomplete** |
| DETACHED_GATE_CUSTODY | **unresolved** — the parked wait command was cancelled; its termination is not an authoritative observation of the gate's exit status |
| ROOT_CAUSE | **unproven** — the three failing witnesses share one symptom, a missing binary in the disposable source tree; that is a hypothesis, not an established finding |
| NATIVE_FINAL_QUALIFICATION | **pending** — the predecessor's green native run is at `ed26173`; no native run identifier is claimed for `f6a8464` |
| OPERATOR_ACCEPTANCE_STATUS | **owed to the operator** — `LAB-IRK-OWNERSHIP-SAFETY-01` is prepared and not executed |
| SECRET_SCAN_STATUS | result preserved (271 commits, no leaks found) with an **unqualified scanner provenance** — gitleaks was installed with `GOSUMDB=off`, so the normal Go module checksum verification was not established |

The complete mutation campaign is **deferred to native CI**, where the
disposable tree, the toolchain and the temporary-directory lifetime are under
the CI runner's control.

## 1. Subject identity (observed)

| Row | Value | How it was read |
| --- | --- | --- |
| ENTRY_HEAD | `61e8b0ddb3449cbd6b5d1631e18da54b9e0aad21` | `git rev-parse HEAD`; matches the supplied expected entry HEAD exactly |
| BRANCH | `act/ironkeeper-device-ownership-safety-01` | `git branch -vv`; tracks `origin/act/ironkeeper-device-ownership-safety-01` at the same SHA |
| LOCAL_MAIN | `61e8b0ddb3449cbd6b5d1631e18da54b9e0aad21` | `git branch -avv`; `main` is **not** advanced by this branch |
| ORIGIN_MAIN | `61e8b0ddb3449cbd6b5d1631e18da54b9e0aad21` | `git branch -avv` (remote-tracking ref) |
| NATIVE_CI_SUBJECT | `ed261737b3de69accc587d7d0f85edcad99105ef` | `fix(irk05-c): the libblkid release step had the kernel job's teardown defect` — ancestor of HEAD |
| ZFS_DIGEST_IMPLEMENTATION | `7167472` | `feat(zfs): reference the captured backend artifact by its digest` — ancestor of HEAD |
| LOCAL_GATE_SUBJECT | `9ad4a4c` | `evidence(irk05-c): record the full mutation gate and the repository-owned gates at the final subject` — ancestor of HEAD |
| RECEIPT_FINAL_HEAD | `dd51694` | `evidence(irk05-c): record the W1 closure, the W2 split and the green native qualification on the board` — ancestor of HEAD |
| ACTUAL_REPOSITORY_HEAD | `61e8b0ddb3449cbd6b5d1631e18da54b9e0aad21` | `git rev-parse HEAD` |

Commit chain, all ancestors of `61e8b0d`:
`ed26173` → `7167472` → `9ad4a4c` → `dd51694` → `61e8b0d`.
No history was rewritten, dropped or re-ordered; `git stash list` is empty.

## 2. Executable-source difference between the native-qualified subject and now

`git diff --stat ed26173..HEAD` touches 37 files. Of those, **exactly two are
executable source**:

| File | Change | Nature |
| --- | --- | --- |
| `src/ironkeeper/storage/ownership/zfsstatus.nim` | +30 lines | **Production.** Adds the `artifactDigest` field to the observation type, takes `sha256` over `status.exec.stdout` (the bytes the qualified invocation actually produced), and appends `sha256:<digest>` to the provider result's `sourceVersion`. |
| `tests/unit/storage_zfs_tests.nim` | +18 lines | Test. Three checks: the observation records a 64-hex digest, the merged result names that digest, and a different artifact yields a different digest. |

The remaining 35 paths in the delta are evidence (31 files under
`.factory/evidence/…-C/`), `EPICS.md` (board), `docs/architecture/overview.md`
(documentation) and `.gitignore` (5 lines excluding the local dependency
checkout and compiler cache).

**The ZFS digest correction is therefore NOT metadata-only.** It is a production
source change with its own unit witness. The documentation and board files are
metadata; the `zfsstatus.nim` change is not.

## 3. Mutation accounting (corrected, from named execution records)

The authoritative record is `.factory/evidence/…-C/c-w5-full-mutation-gate.log`.

| Class | Count | Record |
| --- | --- | --- |
| Named mutation discriminators | **43** | Each appears as an `=== non-vacuity: <title> ===` heading followed by `gate: ok <name> (the witness failed as expected)`. |
| Restoration checks (PASS markers) | **2** | `restored-binaries` ("the shipped binaries are the restored ones") and `restored-implementation` ("the suite is green"). These are **not** mutations. |
| Terminal gate verdict | 1 | `gate: PASS storage-non-vacuity` |

**Separate, additional mutation:** the ZFS artifact-digest mutation was executed
on its own and is recorded in `c-w2c-mutation-novacuity.log` — with the digest
suppressed the suite failed exactly the three new checks
(`FAIL storage-zfs-real-interface (3 of 258 checks failed)`), and the restoration
is `c-w2-unit-after-fix.log` (`ok storage-zfs-real-interface (258 checks)`).

Total mutations actually executed across the ACT: **43 + 1 = 44**, of which **43**
appear in the full-gate log and **1** was executed separately. The full gate's
reported count was understated by counting the 2 restoration PASS markers as
mutations, and by omitting the separately executed ZFS mutation.

**The full gate was not repeated** to correct this count; the count is corrected
from the named execution records, as required.

## 4. The 255-check / 258-check ZFS discrepancy — resolved by tested subject

The two logs are **different tested subjects**, not the same subject counted
twice. The 258−255 = 3 difference is exactly the three checks added by the ZFS
digest implementation `7167472`.

| Count | Tested subject | Evidence |
| --- | --- | --- |
| **255** | `5c5ece1` (pre-`7167472`) and the `w5-final-subject` run before the digest change | `w2-final-subject-recheck.md` ("Subject: `5c5ece1f…`", `ok storage-zfs-real-interface (255 checks, 1216 ms)`); `c-w1-unit-before-fix.log`; `c-w1-unit-after-fix.log`; `w5-final-subject-test-unit.log` (`255 checks, 1190 ms`); `w2b-sas-devid-capture.md` |
| **258** | at/after `7167472` (digest implementation present) | `c-w2-unit-after-fix.log` (`258 checks, 1424 ms`); `c-w2c-mutation-novacuity.log` (`3 of 258 checks failed`); `c-w5-gate-buildtest.log` (`258 checks, 3384 ms`) |

The 255-check `w5-final-subject-test-unit.log` is an **untracked** artefact whose
content matches the pre-digest subject — it is the pre-`7167472` run, not a
contradiction of the 258-check run.

## 5. Classification of the untracked artefacts

Worktree at W0: nine untracked evidence logs plus `gitleaks-report.json`. All
are **preserved**; none was deleted and none was blindly committed.

| Path | Classification | Basis |
| --- | --- | --- |
| `…-C/w5-final-subject-build.log` | **Gate log, pre-digest subject** | Nim build output; 63 504 bytes; dated Dec 6 12:36, i.e. before the Dec 8 02:55 commit of the rest of the bundle |
| `…-C/w5-final-subject-schema-drift.log` | **Gate log, pre-digest subject** | `embed_schemas: OK (12 schemas, no drift)` |
| `…-C/w5-final-subject-secret-scan.log` | **Gate log, pre-digest subject** | gitleaks: 248 commits scanned, no leaks found |
| `…-C/w5-final-subject-test-contract.log` | **Gate log, pre-digest subject** | `ok contract-suites` |
| `…-C/w5-final-subject-test-integration.log` | **Gate log, pre-digest subject** | `ok integration-suites` |
| `…-C/w5-final-subject-test-isolation.log` | **Gate log, pre-digest subject** | `gate: PASS test-isolation` |
| `…-C/w5-final-subject-test-unit.log` | **Gate log, pre-digest subject** | `ok storage-zfs-real-interface (255 checks)` — the pre-`7167472` count |
| `…-C/w5-final-subject-typecheck-main.log` | **Gate log, pre-digest subject** | Nim typecheck output |
| `…-C/w5-final-subject-typecheck-unit.log` | **Gate log, pre-digest subject** | Nim typecheck output |
| `gitleaks-report.json` (repository root) | **Gate output artefact, not evidence of provenance** | Contains exactly `[]` — the empty leak set. Byte-equivalent in content to the committed `…-C/gitleaks-report-empty.json`. It is a *scan output*, and like every digest in this ACT it is an integrity artefact, not a proof of provenance. |

The nine logs are the **pre-digest** repository-gate run (the `w5-final-subject`
family) that the successor bundle's committed copies superseded. They are real
gate output, so they are **preserved and committed as evidence of that earlier
subject** — not deleted, and not presented as results at the current subject.

## 6. Gate results and native subjects

| Result | Subject | Verdict | Artefact |
| --- | --- | --- | --- |
| Full mutation gate (storage-non-vacuity) | final subject of the predecessor continuation | `PASS` | `c-w5-full-mutation-gate.log` |
| Repository build+test gate | final subject of the predecessor continuation | green | `c-w5-gate-buildtest.log` |
| Schema drift | final subject | `OK (12 schemas, no drift)` | `c-w5-gate-schema-drift.log` |
| Secret scan | final subject | no leaks | `c-w5-gate-secret-scan.log` |
| Production authority | final subject | PASS | `c-w5-gate-production_authority.log` |
| Fault injection | final subject | PASS | `c-w5-gate-fault_injection.log` |
| Independent check | final subject | PASS | `c-w5-gate-independent_check.log` |
| Remote schema integrity | final subject | PASS | `c-w5-gate-remote_schema_integrity.log` |
| Requalification decision | final subject | PASS | `c-w5-gate-requalification_decision.log` |
| Test isolation | final subject | PASS | `c-w5-gate-test_isolation.log` |
| CI bootstrap | final subject | PASS | `c-w5-gate-bootstrap.log` |
| Native CI runs (amd64 + arm64) | `ed26173` and later | 4 jobs green, libblkid green on both architectures | `c-w4-native-ci-runs.log`; `w4-native-ci-published-run.md`; `w4-round12-buildtest-amd64-green.md` |

### Predecessor evidence that remains valid and is carried forward

* Native CI at `ed26173`: `build-and-test` green on amd64 and arm64
  (`da67796`), `libblkid` native witnesses green on both architectures
  (`2b82a9c`, `3a94e0a`), and the kernel job's teardown defect fixed
  (`ed26173`).
* The libblkid provider job and the `LIBBLKID_NATIVE_QUALIFICATION` tier are
  green on both architectures (`w4-round9-libblkid-green.md`).
* The OpenZFS document decoder and conservative path-association semantics
  (`zfsdocument.nim`, `zfsmembership.nim`) are unchanged by this continuation.

## 7. Outstanding obligations (as of this index)

| ID | Obligation | Status |
| --- | --- | --- |
| IRK05-D-W1 | Mutation execution confined to invocation-owned disposable source trees | **delivered** — `w1-mutation-isolation.md`; the terminal run verified `primary-tree-unchanged-before` and `primary-tree-unchanged-after` |
| IRK05-D-W2 | Production construction sites for `zfs_residual_label`, `lvm_residual`, `md_residual` | **delivered** — `w2-residual-providers.md` |
| IRK05-D-W2w | Mandatory residual-provider witnesses (blank, GPT, MBR, fs, swap, LVM PV, MD, ZFS residual, conflicting, positive-then-incomplete, missing capability, backend unavailable, wrong signature type) | **delivered locally; native libblkid witnesses owed** — `w2-residual-providers.md`; the local build does not link libblkid |
| IRK05-D-W3 | `raw_consumers` provider over bounded procfs observation | **delivered** — `w3-raw-consumers.md` |
| IRK05-D-W4 | Invocation-owned admission lock, exclusion guarantees, unresolved-worker custody | **delivered** — `w4-admission-lock.md` |
| IRK05-D-W5 | ZFS native qualification and raw-backend artifact custody | **artifact custody delivered** — `w5-zfs-artifact-custody.md`; **native ZFS qualification owed** |
| IRK05-D-W6 | Native guarded capability lifecycle qualification | **delivered over invocation-owned synthetic devices** — `w6-guard-lifecycle.md`; a real-device native run is owed |
| IRK05-D-W7 | Final qualification run at the final implementation commit | **executed; the full mutation campaign is INCOMPLETE** — `w7-final-qualification.md` |
| IRK05-D-W8 | EPICS board update and `LAB-IRK-OWNERSHIP-SAFETY-01` operator procedure | **delivered, not executed by the operator** |
| IRK05-D-W9 | Publication on the designated ACT branch | **delivered** — `w9-publication.md`; `main` not advanced |
| — | The complete mutation inventory at the final implementation subject | **owed** — the local gate ended in a terminal FAIL; deferred to native CI |
| — | Unqualified ZFS (`zfs-label`) libblkid detector | **explicitly unresolved** — no qualified detector exists for it |
| — | Native ZFS qualification (real imported pool) | **NATIVE_ZFS_QUALIFICATION_PENDING** — no authorised ZFS-capable substrate in this session |
| — | Native libblkid / kernel qualification at `f6a8464` | **owed** — no native run identifier is claimed for this subject |
| — | The secret scanner's provenance | **unqualified** — installed with `GOSUMDB=off`; qualify via a trusted pinned distribution or CI |
| — | Mutation campaign performance and excessive background polling | **separate follow-up findings** — recorded, remedies not implemented in this ACT |
| — | Operator acceptance on Proxmox | **owed to the operator** |
| — | Durable recovery of unresolved workers across process restart | **IRK-06 — explicitly out of scope** |

## 8. Authorisation boundary observed

No physical hardware operation, operator-host modification, autonomous SSH,
local Linux VM, QEMU, release, deployment or merge was performed or is
authorised. `main` was not advanced. No IRK-06 work was started.

