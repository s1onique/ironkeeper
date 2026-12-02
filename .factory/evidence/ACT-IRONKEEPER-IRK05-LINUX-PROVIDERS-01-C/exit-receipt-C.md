# Exit receipt — ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01, continuation C

Terminal disposition: **PARTIAL_OWNERSHIP_SAFETY**

## Subject identity

| Field | Value |
|---|---|
| `ENTRY_HEAD` | `981b5c77a6438b8846ab3ac91471a9abb591a42a` (as expected) |
| Predecessor implementation | `1f3b0b686d258ae9ac49acc08c62bf8d67dfaa17`, retained |
| `BRANCH` | `act/ironkeeper-device-ownership-safety-01` — no new branch, `main` never advanced |
| Tested source identity | production and test sources as of `01a5ccd6fda120aff2060b73bc3be53b89558f61`, the active-stack attribution fix. Every gate cited as passing was re-run at that commit in an isolated `git worktree`, so the sources the build/unit/contract/integration gates exercised are byte-identical to the ones the full mutation inventory mutated (`w7-buildtest-01a5ccd.log`, `w7-full-inventory-01a5ccd.log`) |
| `IMPLEMENTATION_HEAD` | `01a5ccd6fda120aff2060b73bc3be53b89558f61` — the latest source subject: MD attribution, qualified active-stack reasons and the fail-closed unidentified-subsystem rule in `reconcile.nim`, with witnesses and two new gate phases. Earlier source subjects retained: `07989e4`, `820c7b8` (gate-tooling), `c23913a` (build contract), `9127991` (CI oracle) |
| `FINAL_HEAD` | `01a5ccd6fda120aff2060b73bc3be53b89558f61` is the last **source** subject this receipt describes and the subject every executed gate verdict belongs to. Commits after it on this branch are evidence-only, so the branch tip is not what the verdicts adjudicate; no claim here depends on the tip. |
| `WORKTREE_STATUS` | clean — `git status --porcelain --untracked-files=all` returns nothing once this receipt's evidence commits are in; no source, test or tool file is left modified outside a commit. |

## W1 — production authority boundary: closed, witnessed

* **W1A.** The collector derives its observation environment from the trusted
  execution context; an incoming document cannot name an observation root, and
  arbitrary root substitution lives only behind `ironkeeperTestSeams`, which the
  production artifact does not honour. Witnessed twice over: the `production-seam`
  phase of the mutation inventory mutates the production build to honour the seam and
  the named witness fails ("expected the production binary does not read the
  synthetic tree"), and `tools/gate_production_authority.sh` passes in both
  directions as a compilation fact. Host visibility short of the required roots
  reports incomplete coverage instead of minting authority. ADR-0017 amended in
  `826a5e6` to match the enforced boundary. Commits `13d5f81`, `0d375f4`, `f1ea0a7`,
  `8edb5cb`.
* **W1B.** An expected identity constraint is kept distinct from an observed
  identity, and the operator's authorized selection is reconciled against the
  collector's fresh observation **before** any active backend. The mandatory
  counterexample — the selected device vanishes, another inherits its major:minor,
  and the preliminary and in-interval inventories agree on the intruder — is refused
  with the probe invocation counter at **zero**, so the refusal precedes the backend
  instead of arriving after a read. Commits `a3a64c1`, `ff1344f`.
* **W1C.** One operation-specific eligibility evaluator runs at initial evaluation,
  post-acquisition revalidation and consumer entry, deriving its decision from the
  fresh sealed collection rather than stale CLI fields or caller-supplied booleans.
  Every discriminator — identity becoming ambiguous, registration changing,
  provider completeness becoming incomplete, a mandatory prerequisite becoming
  unavailable, a positive blocker appearing after acquisition, a policy version
  change, and consumer-entry bypass — is witnessed through the real guard boundary.
  Commit `fdbdd49`.
* **W1D.** Subject identity is reconciled at the end of the observation interval
  before authority is sealed; relevant changes to the subject and its registration
  are detected; an unsuccessful pass leaves no reusable pending authority; every
  opened descriptor has exactly one responsible owner with guaranteed cleanup on
  completion, refusal and exception. Positively established findings survive a later
  acquisition failure. Commits `cb4e0a0`, `c1963b6`.

## W2 — OpenZFS corrections: source closed, native qualification open

* **W2A.** Descendant-membership accounting replaced the root-count surrogate. A good
  populated pool beside a second pool with a childless root, valid branches beside an
  empty structural branch, recognised allocation classes inside malformed containers,
  missing mandatory data topology, contradictory leaf and structural node shapes, and
  unknown relevant topology alongside valid members each lower coverage, while valid
  observations from unrelated branches and pools are conserved. Commits `fc175b7`,
  witness `a5655fd`.
* **W2B.** The `zpool status -P --json` and `zpool get -j -p guid,devid <pool>
  all-vdevs` interfaces were qualified as to argv, producer output, document version
  and cross-document join, but **the recorded `devid` was never qualified into the
  accepted M1 persistent-identity and alias vocabulary**, so definitive persistent
  membership is **not established** and stays that way. A bounded read-only operator-host
  capture at tier 4 (`w2b-operator-devid-capture.md`, exit status 0, producer
  `zfs-2.4.2-pve1` / `zfs-kmod-2.4.2-pve1`, two imported pools, identifiers anonymised) now
  supports that with observed facts rather than precaution: `devid` is **absent** (`-`,
  source `default`) on the NVMe-leaf pool's vdevs, and where it does answer it is a
  partition-scoped kernel-name token (`ata-DEV-n-part1` in the anonymised copy), so the
  pool-GUID + vdev-GUID + `devid` join is conditional per vdev and nothing observed binds
  that token to a world-wide identifier. A second bounded
  read-only observation identified what the token is: it is exactly a **udev by-id basename**
  (38 of 47 by-id entries are partition-level), and the naming form is transport-dependent —
  `ata-<model>_<serial>`, `nvme-eui.<EUI>`, `scsi-3<WWN>`. So it is a naming alias, not a
  device-authored world-wide identity; the SAS WWN-shaped form was **not observed on any pool
  member**, so that route to qualification stays unproven rather than assumed. A **third** bounded
  read-only observation then qualified the interface further: **argument position is part of the
  contract** — `zpool get -H -p -o name,property,value guid,devid <pool> all-vdevs` exits `0`,
  while placing `all-vdevs` in the pool slot exits `1` with `Cannot get properties of all-vdevs:
  no such pool available.`, so that mistake is a backend failure and must never be read as a
  missing property; `zpool status -P --json <pool>` **carries `devid` itself** (5 occurrences for
  its 5 leaves, 3733 bytes), each beside a `/dev/disk/by-id/…-part1` `path` and a separate
  `phys_path` connector address that is topology rather than identity; the pool `guid` and the
  structural vdev `guid` are **numerically identical across the two documents**, so pool and vdev
  identity are reconciled before any recorded device identity is used; and the world-wide
  identifier is now read directly rather than inferred — for the leaf whose `devid` is
  `ata-DEV-1-part1`, udev reports `ID_WWN=0x<WWN>` while `/sys/block/sda/device/wwid` reports
  `naa.<WWN>`, the same NAA descriptor in two producer-specific vocabularies and in neither case
  as the `devid` token, which also corrects the earlier probe that failed by reading under `/dev`
  instead of `/sys/block`. The vdev transport census of both pools is 5 `ata-` leaves and 2 NVMe
  namespaces with **no `scsi-` vdev anywhere**, so the SAS form stays unobserved.
  The four outcomes remain
  distinct — unresolved member, current path association, reconciled membership,
  contradictory association; `vdev_ashift` was refused as a persistent identifier;
  and the substitution witness, where a published path resolves to a different
  internally consistent device, shows the provider declining to fabricate definitive
  membership while keeping the path association as a conservative blocker. Commits
  `1e28dca`, `d128b0e`. No active label read happens inside the passive provider.
* **W2C.** Freshly observed registration is reconciled rather than normalised sysfs
  path strings; partition ancestry is validated before a parent registration is
  inherited; missing mandatory observations and incomplete dependency traversal cannot
  establish definitive negative coverage; allocation class, vdev chain, pool GUID and
  member GUID provenance are retained against the captured backend artifact and its
  digest. The accepted native device-number decoder and basename discriminator were
  kept, and no second filesystem-resolution framework was invented.
* **W2D.** Inferring ZFS absence from missing or incompletely enumerated procfs
  entries was removed. Positively observed subsystem absence, a loaded subsystem with
  a qualified empty inventory, an unsupported interface, an unavailable backend, an
  invalid document and partial topology or attribution remain separate states, with
  resource limits and failure provenance preserved.
* **Native rows stay open, recorded separately from source.** No Linux-only ZFS
  witness has executed for this subject, and the ZFS residual-label row in libblkid is
  a **declared gap** (`IRONKEEPER_BLKID_DECLARED_GAPS=zfs-label`) because the
  authorized runners carry no ZFS kernel module. `w2-status.md` keeps source status
  and native qualification apart.

## W3 — descriptor-bound libblkid provider

| Field | Result |
|---|---|
| `LIBBLKID_VERSION` | Read from the target, not recalled: `libblkid1:amd64 2.41-5`, `util-linux 2.41-5` on Debian 13 (trixie); the library itself reports `libblkid 2.41.0, 18-Mar-2025`. Development header absent there; build-dependency candidate `libblkid-dev 2.41.5-0+deb13u1`. The version on the CI runners is **unobserved**, because the job that would record it has never run. Licence `LGPL-2.1+` for `libblkid/*`, read from the package's own copyright file. |
| `LIBBLKID_LINKAGE` | Dynamic only: `tools/build.sh` under `IRK_BLKID=1` adds `--define:ironkeeperBlkid --passL:-lblkid` (plus `-pthread`) and refuses outright off Linux or without `<blkid/blkid.h>`. **No artifact on this subject has ever linked libblkid**; the `DT_NEEDED` read-back is a CI assertion that remains unexecuted, so linkage is a stated contract, not an observed fact. |
| `LIBBLKID_DESCRIPTOR_AUTHORITY` | The probe runs over the descriptor the guard already opened and verified: `probeDescriptor(fd, …)`. `blkid_new_probe_from_filename` is not imported, the pathname-based `blkid` command line is never the provider, the selected device is never reopened through an alias, and no libblkid writing interface (`blkid_do_wipe`, `blkid_wipe_all`) is imported even though both exist in the library. A build that links **no** library still witnesses descriptor substitution refusal — commit `e230ce1`, harness `blkid-boundary-harness.log`. |
| `LIBBLKID_COVERAGE_MATRIX` | Answer-to-meaning mapping, uninterpreted: `BLKID_PROBE_OK` → one recognised candidate with the library's own tags (complete); `BLKID_PROBE_NONE` → negative **within the qualified detector set of that library version** (complete); `BLKID_PROBE_AMBIGUOUS` → every candidate enumerated plus a conflicting-signature blocker; `BLKID_PROBE_ERROR` with errno kept → partial; record or channel bound reached → incomplete with recognised candidates preserved; no probe object, refused `set_device`, refused configuration or thread failure → unavailable; bound expired with the worker still inside the library → unresolved with a live job token; build without the library → unavailable with a stated reason. Partition tables, filesystem signatures, swap, `LVM2_member`, `linux_raid_member` and `zfs_member` are separate categories, and each of the last three carries an explicit blocker because residual metadata is never evidence that the subsystem is active. The mapping itself is mutation-witnessed: changing the LVM mapping to a filesystem signature fails the named category check. **Every native fixture row in the matrix is unexecuted.** |
| `LIBBLKID_NATIVE_QUALIFICATION` | **Prepared, not executed.** The `libblkid-qualification` job exists for `ubuntu-24.04` and `ubuntu-24.04-arm` and asserts headers present, runtime SONAME read-back, artifact linkage, absence of the writing interfaces, owned loop association, producer-created `pvcreate`/`mdadm` fixtures and the declared-gap rule — and it has never run. Locally, only the non-linked behaviour is witnessed: ordinary runs publish provider absence, and mandatory mode exits non-zero naming the missing library. |
| `EXECUTION_BOUND_AND_CUSTODY` | The bound lives inside the emitted C boundary (`irk_blkid_probe_bounded`, worker thread plus semaphore completion), not in a clock read around a synchronous call, and the module does not claim a hard deadline it cannot deliver: blocking kernel I/O is not interruptible from user space. The result channel is bounded and NUL-separated; exceeding a bound sets `truncated`, which is sticky and can never be reported as complete. Probes that end unresolved keep a live custody record (`unresolvedProbeCount`, `unresolvedProbes`, `BlkidProbeCustody`) and further intrusive authority is refused while one exists. No detached unowned worker, no blind retry, no pathname rediscovery inside the worker — it inherits the verified descriptor. Durable recovery across process restart is IRK-06 and is not claimed. |

## W4 — native qualification workflow

The loop teardown oracle was corrected from "the device node is gone" to "the
association this invocation created is gone": allocation identity is verified before
use, only the invocation-owned association is detached, and persistent `/dev/loopN`
nodes are no longer treated as a cleanup failure. Commit `9127991`, harness
`loop-cleanup-oracle-harness.log`, record in `w4-loop-cleanup-oracle.md`.

| Field | Result |
|---|---|
| `NATIVE_DEVICE_ABI_QUALIFICATION` | Prepared and **mandatory** with independent kernel-produced expectations (`kernel-qualification.yml`, the `storage-devicehandle` witness) and a qualifying cleanup; **not executed for this subject**. |
| `NATIVE_AMD64_CI` | **Not executed.** No CI run exists for any commit on this branch. |
| `NATIVE_ARM64_CI` | **Not executed.** The `ubuntu-24.04-arm` leg is defined in `ci.yml` and has never run. |
| `KERNEL_QUALIFICATION_RUN_IDS` | **None.** No run id is claimed. `gate_ci_bootstrap.sh` and `gate_requalification_decision.sh` exit 0 locally, which is workflow preparation, not a CI run. |

The five qualification tiers are recorded in `native-qualification-tiers.md` —
synthetic document qualification, real producer-generated fixtures, native kernel
execution, real imported-pool observation, operator-host acceptance — together with
the substitutions between them that must be refused. None was substituted here.

## W5 — verification

| Field | Result |
|---|---|
| `TARGETED_MUTATION_RESULTS` | Against the real production boundaries, each in a scratch worktree with its anchor verified first: neutralising the descriptor-verification guard (`if not verified.ok:` → `if false:`) left the suite green **before** the witness existed and now fails 2 of 14 provider checks; making the unlinked-build branch report a completed negative (`bkUnavailable` → `bkNegative`) fails 5 named checks across two suites; mapping `LVM2_member` to the filesystem-signature category fails the named category check. Two probes whose anchors had drifted are recorded as **non-witnesses**, one kept as an unmodified-subject control. Logs: `mutation-survives-descriptor-guard.log`, `mutation-caught-descriptor-guard.log`, `targeted-mutation-absent-backend-negative.log`, `targeted-mutation-lvm-category-map.log`, `control-unmodified-subject-run.log`. Two further phases were added for the active-stack attribution at `01a5ccd` — `md-attribution` (reverses `if consumerNode.mdLevel.len > 0:`) and `stack-unattributed-subsystem` (reverses `if unattributedDm.len > 0:`) — each requiring its named witness to fail; their executed verdicts are recorded in `FULL_MUTATION_RESULT` below. |
| `FULL_MUTATION_RESULT` | **PASS on the final tested subject.** `tools/gate_storage_non_vacuity.sh` ran to its own verdict at `820c7b8` in a throw-away worktree: `gate: PASS storage-non-vacuity`, 41 mutation phases plus its two restore proofs, 43 `gate: ok`, zero `gate: FAIL`, and that worktree clean afterwards (`storage-non-vacuity-pass-820c7b8.log`). Three phases had previously failed on the wrong witness; the cause was reproduced on an **unmodified** subject — building the test variant with `-d:ironkeeperTesting` alone aborts the compiled-CLI suite at `tests/integration/storage_cli_tests.nim:205` — and the **gate** was corrected (`820c7b8`) rather than the expected witness, with the differential pair `gate-build-integration-stale-variant-aborts.log` / `gate-build-integration-patched-variant-green.log`. An earlier run that was killed mid-flight is kept as `storage-non-vacuity-partial-abandoned.log` and is explicitly not citable as a verdict. When this row was written no `src/`, `tests/` or `tools/` commit existed between `820c7b8` and `FINAL_HEAD`; **that is no longer true** — `01a5ccd` changes all three, so both gates were **re-executed on the new subject** in an isolated `git worktree`: `gate: PASS storage-non-vacuity` at 43 phases, 45 `gate: ok`, zero `gate: FAIL`, exit `0`, including the two phases that change adds (`md-attribution`, `stack-unattributed-subsystem`), and `gate: PASS build-test` covering the four type-checks, the build, unit, contract, integration and test isolation. Logs: `w7-full-inventory-01a5ccd.log`, `w7-buildtest-01a5ccd.log`. The local gates are reproducible on this workstation only with `IRK_DEPS_PATH` pointing at a checkout of jschema at `a936862556f24fde475059c560c1a13f00291457`, verified by `git archive HEAD | shasum -a 256` equal to the CI-pinned tree digest `323f47f85dba93a0f96bd3ffd6ec964abe2663e260c988596d7a49a0d68573a8` (`.github/workflows/ci.yml:42-44`), and with `--nimcache` under `/tmp`, because `$HOME` is not writable here. While this was being established a build failed with `cannot open file: jschema` while a **stale** `build/unit_tests` still reported green (382 checks, exit 0); that run was discarded rather than counted, and the suite was rebuilt and re-run afterwards. |
| `SCHEMA_AND_VALIDATOR_RESULTS` | `gate_schema_drift.sh` PASS, `gate_remote_schema_integrity.sh` exit 0, `gate_independent_check.sh` PASS with the CI-pinned `check-jsonschema 0.31.2` (33 `gate: ok`), after an explicit fail-closed refusal while the validator was absent (`independent-validator-fails-closed-missing-tool.log`). This continuation changed **no public contract or schema document** — `git diff --name-only ENTRY_HEAD HEAD` lists only ZFS test fixtures among JSON paths — so the whole-repo validator run is belt-and-braces, not adjudication of a changed contract. |
| `SECRET_SCAN_STATUS` | PASS locally with the CI-pinned `gitleaks 8.30.1`: `scanner exit status = 0`, `no findings`, empty report (`secret-scan-pass.log`, `gitleaks-report-empty.json`). It also refused fail-closed before the tool existed (`secret-scan-gate-fails-closed-missing-tool.log`). Platform difference stated: the local run used the `darwin_arm64` build, CI pins `linux_x64` of the same version, so the Linux scan still owes its own verdict. The archive digest was checked against the release's own checksums file — an integrity check on fetched bytes, **not** a provenance record. |

Local gate ledger, with the subject each verdict belongs to stated rather than assumed.
Re-run at `01a5ccd` in an isolated worktree: `gate_build_test.sh` PASS
(typecheck of main/unit/contract/integration, build, unit/contract/integration suites,
test isolation with 4 concurrent unit and 2 concurrent integration runs) and
`gate_storage_non_vacuity.sh` PASS — logs in the table above.
Recorded at `07989e4` and **not** re-run at `01a5ccd`:
`gate_production_authority.sh` PASS in both directions — the witness that the
production artifact carries no authority-injection seam (a `strings`/`nm` probe
returned zero matches in **both** variants and is therefore not cited);
`gate_fault_injection.sh` PASS `passed: 21 failed: 0`, including the case where a
missing validator must make the validator gate exit 1. `01a5ccd` touches
`reconcile.nim`, the unit suite and `gate_storage_non_vacuity.sh` only — no build seam,
schema document or contract — and the `production-seam` phase of the mutation inventory
re-executed at `01a5ccd` still fails its witness when the production build is made to honour
the test seam, which is the same boundary the authority gate adjudicates. Native CI at the
final subject remains the row that settles this for the published artifact.

## Provider coverage, board and remainder

`PROVIDER_COVERAGE_MATRIX` — read from the closed vocabulary in
`src/ironkeeper/storage/ownership/providers.nim:20-47` against the construction sites
in `reconcile.nim`, not from intent:

| Provider | Constructed by production? | State at `FINAL_HEAD` |
|---|---|---|
| `block_graph`, `block_dependencies` | yes (`reconcile.nim:260,266,291,298,303`) | complete or partial from the graph itself |
| `mount_namespaces` | yes (`:340,346`) | reported |
| `swap` | yes (`:412`) | reported |
| `zfs_active_membership` | yes (`zfsstatus.nim` → merged provider set) | reported; native execution unexecuted for this subject |
| `residual_signature` | yes (`metadataprobe.nim`, `safety/blkidapi.nim`) | implemented over the verified descriptor; **never executed natively** |
| `zfs_residual_label`, `lvm_residual`, `md_residual` | **no construction site at all** | `poNotReported` — an incomplete obligation, which is conservative. The libblkid boundary recognises `zfs_member`, `LVM2_member` and `linux_raid_member` **candidates** with their own evidence categories and blockers, but it never closes these three obligation rows. |
| `raw_consumers` | **no construction site at all** | `poNotReported`; holder edges show kernel holders, not userspace openers |
| `lvm_active`, `md_active`, `multipath` | yes (`reconcile.nim:416-470` at `01a5ccd`) | reported from the enumeration of the subject's consumers with **per-consumer attribution**: a `dm_uuid` of `LVM-`/`mpath-` or an `md/level` attribute names the subsystem, and each complete row states the observation it rests on; a consumer whose device-mapper uuid matches no family makes all three `poPartial`, naming the consumer, because the negative is then not established. MD attribution was previously absent entirely (`ecMdArray` was dead vocabulary) and is now produced and witnessed. Native qualification of the family behaviour remains unexecuted |

`EPIC_BOARD_STATUS`: **PARTIAL_OWNERSHIP_SAFETY**. `EPICS.md` IRK-05 carries the
delivery row, the qualification row and the corrected "Open" row from `6670784`;
nothing on the board claims native completion.

`HARDWARE_OPERATIONS`: **none**. No physical device was opened, written or wiped; no
loop device was created on any host; no pool was imported, exported or modified; no
label was written. Operator-host access was limited to read-only observation (libblkid
symbol read-back, packaging metadata, the licence stanza, and the
read-only ZFS vdev-property capture recorded in `w2b-operator-devid-capture.md`). No original capture was sanitised in place: where
identifiers had to be removed a redacted copy was produced and the original left untouched,
and hashes are treated as integrity checks rather than proof of provenance.

`HELD_OBSERVATIONS`: every asynchronous observation this segment started was consumed.
The full-inventory launcher, the abandoned `nv2` launcher which self-reported
`containment_failed` (its log is kept and labelled non-citable), and the final waiter
that printed the terminal verdict were each read to a conclusion. No background job was
left unread, and no verdict was inferred from a wrapper exit code.

`OPEN_FINDINGS`:
1. **Permissive proxy completeness** at `reconcile.nim:421-432` — `lvm_active`,
   `md_active` and `multipath` reported complete on the graph's completeness. These three
   are mandatory obligations for **every** operation (`providers.nim:204-205` via
   `requiredProviders`, consumed by the guard at `guard.nim:292-295`), so the defect is
   **live for the passive ownership assessment today**: a complete sysfs graph alone is
   reported as a complete active-holder assessment. Intrusive operations are still refused,
   but only because of a *different* incompleteness — the four residual obligations that
   have no construction site — which makes the safety accidental and the ordering fragile:
   adding those residual providers without first fixing these three rows would silently make
   intrusive eligibility rest on an unobserved completeness claim. Unwitnessed in either
   direction. Reachability detail in `w7-parent-obligations.md`. **The fix was then attempted,
   measured and reverted in this session**, which produced new executed evidence: the
   candidate — the three rows reporting `poPartial` with a reason naming the missing
   relationship kind, seven new checks driving the real `collectOwnership` and
   `evaluateCompleteness`, and a `stack-proxy-completeness` mutation phase — made the unit
   gate report `FAIL storage-ownership (19 of 389 checks failed)` and
   `FAIL storage-provider-merge (1 of 17 checks failed)`, while the same build after the
   revert reports `ok storage-ownership (382 checks)` and `ok unit-suites` with exit 0. Fourteen
   of those failures are descriptor-custody and consumer-entry witnesses that reach an
   eligible fixture path partly through these rows, so the borrowed completeness is
   **load-bearing** and the fix cannot land alone. That measurement also corrected this
   receipt's own framing: the collector already reads `dm_uuid` (the same pass emits
   `ecLvmLv` evidence for `dm-0`, and `reconcile.nim` tests `dm_uuid.startswith("mpath-")`),
   so the defect is the **unqualified scope** of that kind observation plus the missing
   persistent-identity part (MD level and member set, multipath world-wide-id to path
   binding) — not three rows credited to nothing at all. The candidate, the failing run log
   and the A/B are preserved as `w7-stack-completeness-candidate.patch`,
   `w7-stack-fix-unit-run.log` and `w7-stack-completeness-experiment.md`; `src/`, `tests/`
   and `tools/` are reverted, so the subject of this receipt is unchanged.

   **Resolution landed at `01a5ccd`.** The narrower defect that the reading above exposed was
   real and is now fixed: MD consumers are attributed by `md/level` (the `md_array` category was
   dead vocabulary before this), each complete active-stack row states the observation it rests
   on, and a device-mapper consumer outside the attributed uuid families makes all three
   obligations `poPartial` with the consumer named, because the negative is then not
   established. Fourteen new witnesses drive the real `collectOwnership` over an MD host and a
   dm-crypt host; the unit suite reports `ok storage-ownership (396 checks)` with no regression
   among the 382 pre-existing checks. Two gate phases reverse the new behaviour and require those
   witnesses to fail. Still open here: the **native** behaviour of these families has never been
   observed on a Linux host, and the identity dimension — the MD member UUID and the multipath
   world-wide-id to path *binding* across paths — is not an observation this provider makes. The
   finding as originally written also overstated the borrow: the enumeration of the subject's
   consumers with uuid attribution is a real observation, which is why the blanket `poPartial`
   broke fourteen custody witnesses. Detail in `w7-stack-attribution-fix.md`.
2. Four obligations with no construction site (`zfs_residual_label`, `lvm_residual`,
   `md_residual`, `raw_consumers`) — correctly conservative, still unfulfilled.
3. **Native qualification unexecuted**: libblkid linkage, header/SONAME read-back, the
   producer-created fixture rows and the amd64/arm64 kernel rows all wait on
   publication of this branch. Local evidence covers only the non-linked and
   mandatory-refusal paths.
4. The `zfs-label` libblkid row is a declared gap, not coverage.
5. W2B persistent membership: the recorded `devid` was never qualified into the M1
   persistent-identity vocabulary, so path association remains the strongest
   defensible claim — and the operator-host captures now show why by observation rather than
   by precaution: the property is **absent entirely** on one real vdev class (NVMe leaves
   report `-` with source `default`), where it does answer it is a **partition-scoped udev
   by-id alias** (`ata-DEV-n-part1`, i.e. transport plus model plus serial plus partition),
   and the disk's world-wide identifier exists only in other producers' vocabularies
   (`ID_WWN=0x<WWN>` in udev, `naa.<WWN>` in sysfs) rather than in the `devid` token. So
   `devid` may be treated as optional transport-specific alias evidence and never as a
   persistent identity; the SAS `scsi-3<WWN>` alias form is **still unobserved on any pool
   member**, and observing it would require changing pool composition, which is not
   authorized.
6. No invocation-owned admission lock exists; the only honoured exclusion mechanism is
   the kernel's exclusive claim on a descriptor it holds (`maintenance.nim:45`).
7. Module-size deviations recorded with their cost in `w6-documentation-and-board.md`
   (`blkidapi.nim` 855, `collect.nim` 845→1191, `guard.nim` 638→776).

`OPERATOR_ACCEPTANCE_STATUS`: **not executed**. `LAB-IRK-OWNERSHIP-SAFETY-01` is open.
Publication is an operator action and this session cannot perform it:

```sh
git push -u origin act/ironkeeper-device-ownership-safety-01
```

`FINAL_VERDICT`: **PARTIAL_OWNERSHIP_SAFETY**. W1 is closed and witnessed; W2 is closed
in source with native rows explicitly separate; W3 is implemented and integrated but
natively unqualified; W4's oracle is corrected and its runners prepared but unrun; W5
reached a full local verdict; W6 and W7 are recorded. No mandatory production obligation
that requires native execution or operator acceptance has been satisfied, so no
implementation-ready disposition is claimed, and IRK-06 remains blocked.

`NEXT_RECOMMENDED_ACT`: two things in order. First, the operator publishes the branch —
the exact jobs and the exact log rows that constitute the missing native evidence are
named in `native-qualification-next-steps.md` — and the native jobs are read to their
terminal conclusions: the libblkid linkage and
fixture rows, the kernel ABI witnesses on both architectures, and the Linux-side secret
scan and mutation inventory. Second, a **provider-completeness ACT** continuing where
`01a5ccd` stopped. Done there: the sysfs attribution audit (which relationship kinds the
collector really classifies), MD attribution, per-row observation bases, and the fail-closed
rule for an unidentified device-mapper subsystem — the fix `reconcile.nim:421-432` needed, in
the order this session's measurement established rather than the order this receipt originally
proposed. Remaining: the **identity** dimension the collector still does not observe (MD member
UUIDs and level semantics from a real array, the multipath world-wide-id to path binding across
paths), native qualification of the active LVM/MD/multipath families on authorized runners, raw
consumers, maintenance scope and exclusion, the invocation-owned admission lock, and the guarded
native capability lifecycle. The measurement that shaped this ordering — the blanket
`poPartial` candidate that broke fourteen descriptor-custody and consumer-entry witnesses — is
preserved in this directory.
IRK-06 stays blocked until that provider set is honest.

## Ledger disposition — recorded as terminal for this session

A completion attestation for the parent obligation was **attempted and refused** by the
task ledger with `unresolved_children: root`, `blockedBy: [W3]`: the parent's condition is
only verifiable once W3 is dispositioned. W3 is **not** dispositioned as complete, because
doing so would assert that its native witness set ran when it never has — the
producer-created fixtures, the header and SONAME read-backs and the artifact linkage and
writing-interface read-backs have no execution anywhere, and no authorized path to them
exists inside this session (publication is an operator act, every CI runner label in this
repository is GitHub-hosted, and the provider is compiled only under
`defined(linux) and defined(ironkeeperBlkid)`, so the workstation cannot host it at all).

Both obligations therefore stay **blocked with their prerequisites stated**, which is the
honest terminal state under the effective policy, and this receipt's disposition stays
`PARTIAL_OWNERSHIP_SAFETY`. No gate was weakened to obtain a passing verdict.

### Decomposition after that refusal

The ledger would only let the parent be dispositioned once `W3` was, so `W3` was split into
the two halves whose truth values genuinely differ, rather than dispositioned as one:

* **`W3-source` — verified by the host.** The provider is a thin boundary over the
  low-level probe bound to the already-opened, already-verified read-only descriptor; the
  pathname entry point is absent from the tree; no metadata-writing interface is imported;
  the handcrafted recogniser is retired; the answer-to-meaning contract keeps a negative
  answer inside the qualified detector set of the published library version; the build
  contract and the non-native behavior (ordinary run reporting provider absence, mandatory
  mode failing by name, the switch defined on a non-Linux host fabricating nothing) are all
  witnessed.
* **`W3-native` — blocked, with its prerequisites stated on the item.** The executed
  fixture rows, the resolved `libblkid.so.1` linkage and the zero writing-interface
  reference count exist only as CI outputs of a job that cannot start without an
  authenticated push, and no workstation, operator host, VM or emulated container is an
  authorized substitute for them.

That leaves the honest shape of the result on the record: the provider's source-side
obligations are established and independently checked, and what is missing is precisely
native execution, not design or code. The disposition stays `PARTIAL_OWNERSHIP_SAFETY`.

