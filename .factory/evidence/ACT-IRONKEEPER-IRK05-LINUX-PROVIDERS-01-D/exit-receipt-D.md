# Mandatory exit receipt — ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 (continuation D)

Every field below was read from the artefact it names. Nothing is inferred
from a filename. Where a result was not established, the field says so.

## Subject identity

| Field | Value |
| --- | --- |
| **ENTRY_HEAD** | `61e8b0ddb3449cbd6b5d1631e18da54b9e0aad21` — the supplied expected entry HEAD; matches `git rev-parse HEAD` at entry |
| **IMPLEMENTATION_HEAD** | `f6a846427299083413c7c78c31f43965805fdea1` — the implementation subject whose gates were executed |
| **FINAL_HEAD** | `6de04f2` — the tip of the ACT branch, carrying the W7 evidence receipt and the board update on top of the implementation subject |
| **TESTED_SOURCE_IDENTITIES** | `61e8b0d` (entry) → `f6a8464` (implementation, gates executed here) → `6be0064` (W7 evidence receipt) → `6de04f2` (final). The predecessor's native-qualified subject `ed261737b3de69accc587d7d0f85edcad99105ef` is a **different** subject and is not claimed as a result for `f6a8464`. |
| **BRANCH** | `act/ironkeeper-device-ownership-safety-01`, tracking `origin/act/ironkeeper-device-ownership-safety-01` at the same SHA. `main` and `origin/main` remain at `61e8b0d` — **not advanced, not pushed**. |
| **WORKTREE_STATUS** | clean at the final commit; no untracked evidence discarded. The nine untracked W0 logs and `gitleaks-report.json` were classified and preserved, not blindly committed or deleted. |

## Qualification results

| Field | Value |
| --- | --- |
| **NATIVE_PREDECESSOR_EVIDENCE** | Carried forward and still valid: native CI green on amd64 and arm64 at `ed26173`; the libblkid provider job and the `LIBBLKID_NATIVE_QUALIFICATION` tier green on both architectures; the kernel job's teardown defect fixed at `ed26173` (`…-C/c-w4-native-ci-runs.log`). This is evidence for `ed26173` only. |
| **MUTATION_ACCOUNTING** | **44** mutations actually executed across the ACT: **43** named discriminators in the predecessor full-gate log, **2** restoration PASS markers (`restored-binaries`, `restored-implementation`) that are **not** mutations, and **1** ZFS artifact-digest mutation executed separately (`…-C/c-w2c-mutation-novacuity.log` — `3 of 258 checks failed`; restoration `…-C/c-w2-unit-after-fix.log` — `258 checks`). The predecessor's full gate was **not repeated** to correct its count. |
| **MUTATION_ISOLATION_RESULT** | **Delivered and verified.** The mutation runner mutates only inside an invocation-owned disposable source tree. The terminal run at `f6a8464` recorded `gate: ok primary-tree-unchanged-before` and `gate: ok primary-tree-unchanged-after` — the operator's working tree was verified untouched before and after the campaign — and both restoration checks passed. |
| **RESIDUAL_PROVIDER_COVERAGE_MATRIX** | All thirteen named rows have a **real** witness in the production test source. Covered locally with real producers: blank controlled fixture (`truncate`), GPT and MBR tables (`sfdisk`), filesystem signature (`mkfs.ext4` with an explicit feature set), swap (`mkswap`), multiple/conflicting signatures (one medium carrying both `mkfs.ext4` and `mkswap`), positive-finding-then-incomplete-acquisition, missing detector capability, backend unavailable, unexpected/wrong signature type (the substitution refusal), and one acquisition answering multiple obligations without a redundant backend invocation (four provider results, not six). **Declared gaps, not passes:** the LVM PV and MD metadata rows need a block device and an invocation-owned opt-in this environment did not provide, and the **ZFS residual-label row is not-executed** — a hand-written label would prove only that the file agrees with itself about a byte pattern. |
| **LIBBLKID_VERSION_AND_CONFIGURATION** | The boundary's conservative detector vocabulary is `LVM2_member`, `LVM1`, `linux_raid_member`, `zfs_member`, `swap` — the names the library has been **observed** to publish in the candidate `TYPE` tag on the qualified runners, not a claim about the version's whole detector set. A name outside the set is treated as **unqualified**, leaving the obligation open. The project's boundary harness reported the linked library version as **2.41 (2024-12-01)** with `ALL_BOUNDARY_SCENARIOS_OK`. |
| **LIBBLKID_NATIVE_RESULTS** | **Not established at `f6a8464`.** The local build does **not** link libblkid — `gates/test-unit.log` records `blkid-backend: linked=no` and `blkid-native: not-executed (this build does not link libblkid)`. That stays visible as a declared coverage gap. The native fixture rows belong to the authorised native CI environment. |
| **ACTIVE_STACK_COVERAGE** | The existing active LVM, MD and multipath graph providers were **reviewed, not replaced**; no parallel device dependency graph was introduced. Per-consumer attribution is preserved. The active membership of imported ZFS pools and the active LVM/MD relationships remain **separate obligations** with their own providers — an on-disk residual label never claims active membership. |
| **RAW_CONSUMER_COVERAGE** | **Delivered.** `raw_consumers` enumerates procfs under the established observation scope, reads each block-device descriptor's device number from the descriptor's own `fdinfo`, binds it to the registration the graph established, and propagates ownership through the **canonical** dependency graph. Process disappearance is distinguished from access failure; permission failures, namespace limitations and resource exhaustion are reported honestly; only invocation-owned descriptors whose identity and ownership are **actually established** are excluded; no universal consumer absence is inferred from a point-in-time enumeration. The ownership suite rose 433 → 454 with the twenty-one new raw-consumer witnesses. The **native** end — a real process holding a real block device on a real host — is **not established**; it belongs to the authorised native CI environment. |
| **ADMISSION_LOCK_QUALIFICATION** | **Delivered.** The invocation-owned reservation binds the canonical device number, the whole disk and the registration, so a device cannot take a second reservation merely because its pathname changed or it was reached through its partition. It lives in a trusted directory opened `O_DIRECTORY`/`O_NOFOLLOW` and verified with `fstat`, every operation is relative to that handle so no pathname can be substituted between check and use, contention is **fail-closed**, release is deterministic, the holder unlinks its own file, and no other invocation's reservation is ever removed. The **native** half — two independent invocations contending on a real host — is not established here. |
| **EXCLUSION_GUARANTEES** | Stated explicitly and not overstated. The kernel's exclusive claim on the opened descriptor excludes the device's **other users**; the admission reservation coordinates **this programme's own invocations**. Neither is a universal exclusion: a process that never opens the device is not excluded by the claim, a process that never looks at the lock file is not excluded by the reservation, and the operator's exclusion of other consumers is outside this build. A completed raw-consumer observation is a point-in-time view of a moving host. **An operation whose safety depends on excluding a consumer this build cannot reach stays unavailable**; the operator's maintenance-scope declaration is not an exclusion. |
| **UNRESOLVED_WORKER_CUSTODY** | **Delivered.** The five-second wait is a **caller-wait bound, not a hard I/O deadline**. An unresolved libblkid worker keeps its descriptor and the admission reservation, is **never reported as cancelled**, is bounded, retains custody and blocks a conflicting operation, keeps one accountable custodian, and is released only once the worker is known to be done. Durable recovery across a process restart remains **IRK-06** and was not started. |
| **ZFS_NATIVE_QUALIFICATION** | **NATIVE_ZFS_QUALIFICATION_PENDING.** This host has no ZFS kernel module, no imported pool and no authorised ZFS-capable runner. The precise missing prerequisite: a Linux runner with the **OpenZFS kernel module loaded**, an **imported pool** whose members resolve to real devices, and a `zpool` whose `zpool status --json` speaks the qualified interface (major 0, minor 1). **No pool was created or modified on the operator's Proxmox host.** |
| **ZFS_ARTIFACT_CUSTODY** | **Delivered.** The raw backend artefact is **retained** in the invocation-owned evidence bundle, so the published digest can be checked independently; the bundle writes the bytes and computes its own digest over them. The expected-digest witness pins the digest to the published SHA-256 of the empty string rather than showing only that two inputs differ. The digest establishes the **integrity identity of the stdout bytes**, not their provenance or preservation. The OpenZFS document decoder and the conservative path-association semantics were **not modified**, and no second persistent identity subsystem was introduced. |
| **GUARDED_NATIVE_LIFECYCLE** | The kernel device-handle ABI qualification is accepted at its earlier tested subject and is **not** confused with full guarded execution qualification. The guarded lifecycle is **delivered over invocation-owned synthetic block devices through the real guard boundary** with no seam observation in it. The **native run over a real device is pending** on the authorised Linux runner; on this host the native half reports `not-executed`, and under `IRONKEEPER_KERNEL_QUALIFICATION=mandatory` the suite fails, which is the pre-existing mandatory gate and is unchanged. The fixture's persistent identity is **synthetic** — it establishes that the lifecycle works over a real device through the real boundary; it is not evidence about any hardware. |
| **NATIVE_AMD64_CI** | **Green at `ed26173`** (predecessor evidence, carried forward). **No amd64 run at `f6a8464`** — no run identifier is claimed. |
| **NATIVE_ARM64_CI** | **Green at `ed26173`** (predecessor evidence, carried forward). **No arm64 run at `f6a8464`** — no run identifier is claimed. |
| **KERNEL_CI_RUN_IDS** | **None claimed for `f6a8464`.** The predecessor's kernel job is identified by the subject `ed26173`, not by a run identifier; the publication deliberately claims no run identifier, because a pushed branch starts CI runs whose conclusions were not read. |
| **FULL_MUTATION_RESULT** | **INCOMPLETE.** The campaign reached an authoritative **terminal** verdict and it is a **FAIL**: `gate: FAIL storage-non-vacuity: failed mandatory step(s): acquisition-separation scope-coverage production-seam`. The 27 witnesses that ran each failed for the expected reason and both restoration checks passed; the three failing witnesses share one symptom — the disposable source tree did not produce the binary (`expected the binary under test exists`). The **root cause is unproven**, so it is recorded as a hypothesis, not a finding. `LOCAL_MUTATION_QUALIFICATION: incomplete`. `DETACHED_GATE_CUSTODY: unresolved` — the parked wait command was cancelled, and its termination is not an authoritative observation of the gate's exit status. The complete campaign is **deferred to native CI**. |
| **INDEPENDENT_SCHEMA_VALIDATION** | **Established.** The strict JSON reader was exercised against a document with an unknown member and **failed closed**: `error: schema is false (/unknown_member_0000)`, `error code: schema_validation_failed`. Schema drift is `OK (12 schemas, no drift)`. The contract suites are green (`ownership-contract` 8 checks, `contracts` 90 checks, `version-contract` 6 checks). |
| **SECRET_SCAN_STATUS** | The observed result is **preserved** — 271 commits scanned, ~6.60 MB, `no leaks found` (`gates/secret-scan.log`). **Provenance caveat:** gitleaks was installed on this host with `GOSUMDB=off`, so the **normal Go module checksum verification was not established** and the scanner binary's own provenance is unqualified. The scan result stands as an observed result; the scanner must be qualified through a **trusted pinned distribution or CI** before it is treated as authoritative. |
| **OPERATOR_ACCEPTANCE_STATUS** | **Owed to the operator.** `docs/labs/LAB-IRK-OWNERSHIP-SAFETY-01.md` is **prepared and not executed**. The procedure is read-only, identifies the CI-qualified executable, verifies its SHA-256 against `executable-identity.txt`, reports the native library dependencies, establishes positive ownership for imported pool members, establishes known active consumer relationships, distinguishes unowned from indeterminate candidates, preserves raw observations and independently validated reports, refuses unsafe or incomplete observations, and **authorises no intrusive operation**. The operator owns execution on Proxmox; this ACT did not run it over SSH. |
| **EPIC_BOARD_STATUS** | **Updated.** `EPICS.md` records the observed result at `f6a8464` — the mandatory repository gates green, the mutation campaign's terminal FAIL with its unproven root cause, the deferral to native CI, the unqualified secret-scanner provenance, the two separate follow-up findings (campaign performance, excessive polling), the outstanding native and operator obligations, and the terminal disposition. |
| **HELD_OBSERVATIONS** | **Every held terminal observation was consumed once.** The parked wait command `cmd_mxe1uz7q3kng8b9e` was **cancelled** — its termination establishes nothing about the original gate's exit status and was not used as a result. The remaining jobs returned evicted receipts with no retained output; `cmd_mxdywoqkwhkqqrw1` returned `observation_unavailable`. **No orphaned mutation or qualification process** was left running, and no further campaign, polling helper, sleep loop or dependency install was performed. |
| **HARDWARE_OPERATIONS** | **None.** No physical hardware operation, operator-host modification, autonomous SSH, local Linux VM, QEMU, release, deployment or merge was performed or is authorised. No pool was created or modified on the Proxmox host. No physical surface read, device self-test or metadata mutation occurred. `main` was not advanced. The guarded lifecycle used invocation-owned **synthetic** block devices. |

## OPEN_FINDINGS

| ID | Finding | Status |
| --- | --- | --- |
| F-01 | The complete mutation inventory reached a terminal verdict at `f6a8464` and that verdict is a **FAIL** on three witnesses (`acquisition-separation`, `scope-coverage`, `production-seam`). | open; the campaign is deferred to native CI |
| F-02 | The root cause of those three failures is **unproven**. The shared symptom is a missing binary in the disposable source tree, which is a hypothesis, not an established finding. | open; investigation is out of scope for this ACT |
| F-03 | **Mutation campaign performance**: the unit suite costs ~15.7 s per run and the gate has 42 build+suite phases (~1700 s+), beyond a workstation foreground budget. | open; **separate follow-up finding**, remedy not implemented in this ACT |
| F-04 | **Excessive background polling** during qualification. | open; **separate follow-up finding**, remedy not implemented in this ACT |
| F-05 | The **secret scanner's provenance** is unqualified — gitleaks was installed with `GOSUMDB=off`, so the normal Go module checksum verification was not established. | open; qualify via a trusted pinned distribution or CI |
| F-06 | **No qualified libblkid detector exists for the ZFS residual label** (`zfs-label`). The obligation stays `poUnsupported` and is published as an open finding. | open; an explicit unresolved obligation |
| F-07 | The **native** qualifications — libblkid fixtures, the kernel guarded lifecycle, the raw-consumer native end and the admission lock's native contention half — are not executed at `f6a8464`. | open; pending an authorised native environment |
| F-08 | **Operator acceptance** `LAB-IRK-OWNERSHIP-SAFETY-01` is prepared and not executed. | open; owed to the operator |
| F-09 | **Durable recovery of an unresolved worker across a process restart.** | **IRK-06 — out of scope, not started** |

## FINAL_VERDICT

**PARTIAL_OWNERSHIP_SAFETY**

The parent ACT's mandatory production obligations are implemented and their
local witnesses are green at the implementation subject: the three residual
providers answer from one acquisition, the raw-consumer provider observes
procfs through the canonical dependency graph, the admission reservation binds
the selected identity with fail-closed contention and deterministic release,
the unresolved-worker custody is kept, the ZFS artifact is retained and
digest-bound, and the guarded lifecycle is exercised over the real guard
boundary.

Three mandatory qualifications are nevertheless **not established** at that
subject, and none of them may be reported as satisfied:

1. the **complete mutation inventory** has no successful terminal verdict — its
   terminal verdict is a FAIL;
2. the **native** qualifications carry **no run identifier** for `f6a8464`; the
   predecessor's green native run belongs to `ed26173`, and a green job that
   permits a declared missing witness is not proof that the missing witness
   ran;
3. the **operator acceptance** has never been executed.

The disposition is therefore not weakened to manufacture closure, and
`GO_OWNERSHIP_SAFETY` is not claimed.

## NEXT_RECOMMENDED_ACT

**ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E — NATIVE QUALIFICATION AND
OPERATOR ACCEPTANCE.**

Its obligations, in order:

1. Publish the committed implementation on the ACT branch and execute the
   **complete mutation inventory once** in an isolated source tree, in the
   authorised native CI environment where the disposable tree, the toolchain
   and the temporary-directory lifetime are under the runner's control.
2. Execute the **native amd64 and arm64 CI**, and record the **substantive
   native witness results** together with the **run identifiers** — not merely
   the passing job conclusions.
3. Execute the **native libblkid qualification** with the real library: the
   producer-created fixture rows (blank, GPT, MBR, filesystem, swap, LVM PV,
   MD metadata, conflicting), and record the actual **library version and
   detector configuration** and the **executable hashes**.
4. Execute the **native kernel qualification** and the **native guarded
   capability lifecycle** over an invocation-owned device.
5. Execute the **native ZFS qualification** on an authorised ZFS-capable
   runner — a Linux runner with the OpenZFS kernel module loaded, an imported
   pool whose members resolve to real devices, and a `zpool` whose
   `zpool status --json` speaks the qualified interface. **No pool may be
   created or modified on the operator's Proxmox host.**
6. Qualify the **secret scanner's provenance** through a trusted pinned
   distribution or through CI.
7. Obtain the **operator acceptance** — the operator executes
   `LAB-IRK-OWNERSHIP-SAFETY-01` on Proxmox; this programme does not run it
   over SSH and it authorises no intrusive operation.
8. Keep the **unqualified `zfs-label` detector** visible as a coverage gap; it
   is not closed by a green job.
9. Address F-03 and F-04 as **separate** follow-up work; they were not
   remediated inside continuation D.

IRK-06 remains a distinct epic and must not begin inside that ACT.
