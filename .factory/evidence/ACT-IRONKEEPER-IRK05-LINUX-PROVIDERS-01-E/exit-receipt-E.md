# Mandatory exit receipt — ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E

Every field below was read from the artefact or the command result it names.
Where a result was not established, the field says so.

## Subject identity

| Field | Value |
| --- | --- |
| **ENTRY_HEAD** | `5b76462d6ae7fc555ff402c1123cd7859d784231` — matches `git rev-parse HEAD` at entry |
| **BRANCH** | `act/ironkeeper-device-ownership-safety-01`, tracking `origin/act/ironkeeper-device-ownership-safety-01`. `main` remains at `5b76462` — **not advanced, not pushed** |
| **IMPLEMENTATION_SUBJECT** | `c09a634cea583e9ff3900e6b2500d1ed53b7f794` — the commit at which the W6 gates were executed |
| **UNPUBLISHED** | **Yes.** `git push --dry-run origin act/ironkeeper-device-ownership-safety-01` is refused (`Permission denied (publickey)`); `gh api user` answers `Requires authentication`. No CI run exists for any commit of this continuation |
| **WORKTREE_STATUS** | clean at `c09a634` for every tracked path; the evidence directory is committed separately |

## W1–W5 correction results

| Item | Correction | Executable witness |
| --- | --- | --- |
| **W1** | `build_integration` now produces `$SOURCE_TREE/build/ironkeeper` and `$SOURCE_TREE/build/ironkeeper-testing`, the exact location the compiled-CLI suites resolve from their own source location inside the disposable copy; the restored-binaries step reads from the same copy. Commit `9fa2a1f` | `IRK_NONVACUITY_PHASES=acquisition-separation` / `scope-coverage` / `production-seam` each ran through the production mutation boundary and reported `gate: ok <label> (the witness failed as expected)` with `gate: PASS storage-non-vacuity`; the RED logs show the intended behavioural failures (`storage-profiles 28 of 101`, `storage-profiles 1 of 101`, `storage-integration 1 of 179`) and **zero** occurrences of `expected the binary under test exists` |
| **W2** | Admission lock: persistent lock file (no unlink), trusted-environment location, mandatory reservation, whole-disk identity from the observed graph, unresolved parent attribution refused, trusted-directory ownership/permissions verified, `O_NOFOLLOW` open with the opened object verified, intermediate descriptors closed, contention distinguished from other locking errors by errno, concurrent `mkdirat` tolerated, incomplete record refused, every failure path releases. Commit `a690acd` | `ok storage-devicehandle (47 checks)` incl. forked independent process refused, release+immediate reacquisition, substituted directory and symlink refused, 64 acquire/release cycles with unchanged `/dev/fd` count, unusable trusted location refused as non-contention |
| **W3** | Custody: `reclaimUnresolvedProbe` observes completion before releasing; a revoked capability keeps the descriptor and reservation while `descriptorInCustody`; capacity answered in one place. Commit `ab4b6d2` | `ok storage-blkid-native (36 checks)` printing `custody-witness: bound=8 released-at-completion=8`; running worker not reclaimable, descriptor still open after refusal, completion releases exactly that worker, unknown token refused, capacity exhaustion refused |
| **W4** | Detector authority from `blkid_superblocks_get_name` + `blkid_known_fstype` instead of a hand-written table; availability / configuration / native qualification separated; `zfs_member` not qualified by availability alone. Commit `c80c548` | `ok storage-ownership (462 checks)` incl. "no detector is natively qualified until a producer witness ran", the ZFS label not qualified by availability, and a negative with a refused configuration never complete |
| **W5** | Exact invocation-owned descriptor exclusion (`pid:deviceKey:descriptor`) instead of device-wide self-exclusion. Commit `c09a634` | `ok storage-ownership (462 checks)` incl. "an unrelated descriptor in the same process is a consumer" and "a descriptor number owned by another process is not excluded"; non-vacuity shown by reversing the check in a disposable copy, which failed exactly those three witnesses |

## Qualification

| Field | Value |
| --- | --- |
| **EXECUTABLE_IDENTITY** | `build/ironkeeper` SHA-256 `e9b0751a3171bf86251fcf4fa2e07c66076aacf8e632592b1231438682ff48fc`; `build/ironkeeper-testing` `9f50539ffce87356c8f55f8d28be91c2edf1dc5bfb0594f6acfbb6ceaacb73f4` — **macOS arm64 workstation build, not the acceptance subject** |
| **NATIVE_DEPENDENCIES** | This build does **not** link libblkid (`blkid-backend: linked=no`), so the residual backend reports unavailable on this host and is never a negative signature observation. No Linux artefact was produced by this continuation |
| **ORDINARY_GATES** | build exit 0; `unit_tests` exit 0 (20 suites); `contract_tests` exit 0 (8 + 90 + 6 checks); `integration_tests` exit 0 (102 + 179 + 101 checks); `gate_production_authority` PASS; `gate_schema_drift` PASS (12 schemas, no drift) |
| **MUTATION_INVENTORY** | **Not executed in this continuation.** The full inventory remains deferred to native CI. Only three integration phases were executed, individually and by name, as W1 witnesses |
| **SECRET_SCAN** | **Not executed.** `gitleaks` is not installed on this host and the ACT forbids downloading unpinned tools. The gate refuses rather than passing vacuously |
| **NATIVE_AMD64_CI / NATIVE_ARM64_CI** | **No run identifier exists** for any commit of this continuation; the branch is unpublished |
| **NATIVE_ZFS_QUALIFICATION** | **NATIVE_ZFS_QUALIFICATION_PENDING** — no authorised ZFS-capable runner; no pool was created or modified on the operator host |
| **QUALIFICATION_MATRIX** | Admission lock: source witnesses only (native contention half pending). Custody: source witnesses only (native worker pending). Raw consumers: synthetic procfs fixtures only (native end pending). Detector semantics: not compiled on this host (pending native Linux). Guarded lifecycle: not exercised natively. Schema validation: PASS. Production authority: PASS. Secret scan: NOT RUN |
| **COVERAGE_RESTRICTIONS** | (1) Every witness ran on macOS arm64; none on the deployment platform. (2) The libblkid boundary is not compiled here, so `blkid_known_fstype`/`blkid_superblocks_get_name` are unverified against a real header and runtime library. (3) The mutation inventory has no terminal verdict for this continuation. (4) `zfs-label` remains unqualified: no producer-created ZFS witness exists. (5) Durable custody recovery across a restart is IRK-06 and was not started |
| **OPERATOR_ACCEPTANCE_STATUS** | **Owed.** `docs/labs/LAB-IRK-OWNERSHIP-SAFETY-01.md` was updated only where these corrections require it: the artefact does not exist yet and must not be substituted; the exclusion model states that neither the kernel claim nor the reservation is a universal exclusion; the reservation now binds the whole disk from the observed graph, is mandatory, and keeps its file; the raw-consumer exclusion is exact-descriptor only. The procedure remains **read-only** and authorises no intrusive operation |
| **BOUNDED_READ_ONLY_PROCEDURE** | 1. Obtain the CI artefact and `executable-identity.txt`; `sha256sum build/ironkeeper` must match, else stop. 2. `ldd build/ironkeeper \| grep -E 'libblkid\|libpcre'` and `libblkid --version` record the native dependencies. 3. `mkdir -p /root/irk-evidence`. 4. `zpool status --json` and `ironkeeper device ownership --json --evidence-dir ...` record the pool inventory and the ownership report. 5. `lsblk --json`, `dmsetup ls --tree`, `/proc/mdstat`, `/proc/swaps`, `findmnt -J` record the active consumers. 6. Compare every pool member, mapping, array, swap area and mount against the report; classify each device as positively bound, unresolved-with-blockers, or indeterminate. 7. `sha256sum` each `zfs-status.json` and compare with the manifest digest. 8. Validate every published document with `check-jsonschema`. 9. Record the sanitised summary outside the repository. No self-test, surface read, admission, retirement, erase, pool operation, detach, maintenance write or Proxmox change is authorised at any step |
| **HARDWARE_OPERATIONS** | **None.** No physical hardware operation, operator-host modification, autonomous SSH, local VM, QEMU, release, deployment or merge occurred. `main` was not advanced |

## OPEN_FINDINGS

| ID | Finding | Status |
| --- | --- | --- |
| E-01 | The complete mutation inventory has no terminal verdict for this continuation; only three named integration phases were executed | open — deferred to native CI |
| E-02 | No CI run exists for any commit of this continuation: the branch is unpublished and no publication credential is available on this host | open — operator push required |
| E-03 | Every witness ran on macOS arm64; the native amd64/arm64 qualification of the admission lock, custody, raw consumers, detector semantics and guarded lifecycle is pending | open |
| E-04 | `blkid_known_fstype` / `blkid_superblocks_get_name` are unverified against a real `<blkid/blkid.h>` because this host cannot compile the boundary | open — pending native Linux |
| E-05 | The secret scanner is absent, so no secret scan was executed | open |
| E-06 | `zfs-label` remains unqualified: no producer-created ZFS witness exists | open |
| E-07 | Operator acceptance `LAB-IRK-OWNERSHIP-SAFETY-01` has not been executed | open — owed to the operator |
| E-08 | Durable custody recovery across a process restart | **IRK-06 — out of scope, not started** |

## PUBLICATION

No authorised publication mechanism is available: the SSH key is refused
(`Permission denied (publickey)`) and the `gh` token is invalid (`Requires
authentication`). The operator push command is:

```sh
git push origin act/ironkeeper-device-ownership-safety-01
```

`main` must not be pushed and must not be advanced.

---

## Continuation E-C1 — final state (W6/W7)

Added by ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E-C1. This section states what
this continuation changed and what it did **not** establish.

| Field | Value |
| --- | --- |
| **ENTRY_HEAD** | `802e5463dc948d4b3039e68171d390f8df28423c` — matched `git rev-parse HEAD` at entry |
| **IMPLEMENTATION_SUBJECT** | `f0f27a4` (the four composition repairs), `466fb2d` (the corrected discriminator phrase) |
| **FINAL_HEAD / published subject** | `c908fe6a922e145d539d1807334e63ed208bd3e7` — pushed to `origin/act/ironkeeper-device-ownership-safety-01` with `SSH_AUTH_SOCK` as instructed |
| **`main`** | local `main = 802e546` (a pre-existing local fast-forward), `origin/main = 5b76462`. **Not advanced and not pushed by this ACT** |
| **WORKTREE** | clean at `c908fe6` for every tracked path |

### What was repaired

| Item | Repair |
| --- | --- |
| W1 admission authority | production namespace resolved once per invocation and the production entry point takes **no location**; the caller-root opener and overload exist only under `-d:ironkeeperTestSeams`; every owned directory descriptor is released on ordinary early returns; the record is truncated, written and read back under the held lock; persistent lock files retained |
| W2 unified custody | new `safety/custody.nim` owns the unresolved worker, descriptor, admission reservation and device identity after the capability **gives them up**; reclamation requires the boundary's terminal-completion observation and releases exactly once |
| W3 residual qualification | new `ownership/qualificationrecord.nim`: bounded, immutable, evidence-bound record bound to the library version, date and both effective flag values; `zfs_member` stays explicitly unqualified; a fresh process loads the record and keeps a qualified detector qualified |
| W4 raw-consumer composition | the exact-descriptor exclusion is threaded into the real collection and guarded revalidation, supplied by the guard that owns the descriptor; unknown ownership and an unnamed set are fail-closed |
| W5 verification | the four discriminators are canonical inventory phases (`admission-record-exact`, `custody-completion-gate`, `qualification-configuration-binding`, `raw-consumer-exact-descriptor`) and a targeted run of exactly those four reported `gate: PASS storage-non-vacuity` |

### Ordinary gates at the implementation subject

`build` `==> build complete` exit 0; unit `ok unit-suites` (`storage-ownership`
497 checks, `storage-devicehandle` 78, `storage-blkid-native` 36);
`storage-ownership` covers the W2 eight-step custody lifecycle and the W4
production-path exclusion. Production type-check without seams: no `Error`
lines. The build was re-run with a writable `HOME` because this sandbox cannot
create `$HOME/.cache/nim`; recorded as an environment limitation.

### Native CI at the published subject — terminal failures observed

| Workflow | Run id | State | Failing job / step |
| --- | --- | --- | --- |
| `ci` | `48723729599` | in progress at hand-off | `libblkid provider (amd64)` and `(arm64)` **failed** at step 10 "Compile the boundary against the target header"; `secret scan` and `validator qualification` succeeded; `build and test` both arches still in progress |
| `kernel-qualification` | `48723729610` | **failure** | both `kernel device-handle ABI` jobs failed at step 10 "Run the native device-handle witnesses" |

**No success is claimed for any native job.** The two failures are the same two
step classes that failed at the entry subject (`802e546`), so this continuation
did **not** establish that its repairs let those steps pass. The `ci`
build-and-test jobs were still in progress at hand-off and carry no verdict.

The log bodies remain unavailable to this token (`gh run view --log-failed`
answers `HTTP 403`, `gh run download` answers `HTTP 401`), so only the step
names, the job conclusions and the annotations (`Process completed with exit
code 1.`) were observed. No cause is inferred for either failure beyond the
step that failed.

### Qualification that is still open

* `NATIVE_AMD64_CI` / `NATIVE_ARM64_CI`: run identities recorded, **no terminal
  result**.
* `MUTATION_INVENTORY`: extended with four discriminators; **targeted PASS only**,
  complete-inventory verdict deferred to native CI.
* `NATIVE_ZFS_QUALIFICATION`: **pending** — no authorised ZFS-capable runner; no
  pool was created or modified.
* `OPERATOR_ACCEPTANCE`: **owed** (`LAB-IRK-OWNERSHIP-SAFETY-01`), not executed.
* `IRK-06` (durable custody recovery across a restart): **not started**.

### Final verdict of this continuation

**IMPLEMENTATION_READY_NATIVE_QUALIFICATION_PENDING.**

The four production composition gaps are closed, each is pinned by a witness
that runs through the production path, each witness was shown non-vacuous by a
targeted reversal, and the canonical mutation inventory now carries the four
discriminators. No native qualification exists at the published subject and no
terminal CI result is claimed; `GO_OWNERSHIP_SAFETY` is **not** claimed and
requires the subsequent operator acceptance.


Added by ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E-C1. The detail is in
`.factory/evidence/ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E-C1/w0-reconcile.md`;
this note corrects the two fields above that are now stale.

| Field | Value at the E-C1 entry (`802e546`) |
| --- | --- |
| `HEAD` / branch / `origin/act/…` | `802e5463dc948d4b3039e68171d390f8df28423c` — **published**, not unpublished |
| `origin/main` | `5b76462d6ae7fc555ff402c1123cd7859d784231` — 13 commits after `61e8b0d` (9 continuation-D commits plus 4 later D evidence commits) |
| local `main` | `802e546` — a local fast-forward only (reflog), never pushed by this ACT |
| Commit accounting | D: 9 commits to `f6a8464`, of which 7 implementation/documentation + 2 evidence. E: 9 commits (`5b76462..802e546`). No predecessor figure is rewritten |
| Existing CI at `802e546` | `ci` run `48716292105`, `kernel-qualification` run `48716292134`. Failing steps: libblkid "Compile the boundary against the target header" (both arches); kernel "Run the native device-handle witnesses" (both arches). **Log bodies not retrievable** — `gh` returns 403/401 for logs and artefacts; only step names and annotations were observed |

The `UNPUBLISHED` and publication rows in this receipt are superseded by the
table above. Every other row stands as written at `c09a634`.

**IMPLEMENTATION_READY_NATIVE_QUALIFICATION_PENDING**

The five bounded corrections are implemented, committed separately from the
evidence, and each is pinned by a witness that runs through the production
path. The ordinary build, unit, contract and integration gates pass at
`c09a634`, and one corrected invariant was shown to be non-vacuous.

`GO_OWNERSHIP_SAFETY` is **not** claimed. No native qualification exists for
this continuation, the complete mutation inventory has no terminal verdict, no
secret scan was executed, no ZFS witness exists, and the operator has not run
the acceptance. A CI submission is not a qualification, and there is not even
a submission.

IRK-06 remains blocked until IRK-05 acceptance.

