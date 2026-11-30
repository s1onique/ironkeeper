# Continuation B of ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 — W1 closure and the bounded W2 correction

Disposition: **PARTIAL_OWNERSHIP_SAFETY**. W1 production authority is closed in
source and witnessed on the workstation; the bounded W2 corrections below are
witnessed; the remaining W2 obligations and every native qualification remain
open. Nothing here is native-CI qualified or operator-accepted.

## Branch reconciliation

* Designated branch: `act/ironkeeper-device-ownership-safety-01`.
* `ENTRY_HEAD`: `461f9a83557296f2d38a4125c039897d3a9919b2` — the head this
  continuation started from, confirmed with `git log --oneline -6` before any
  edit.
* The three checkpoint commits are ancestors of this branch and none of them was
  rewritten: `0fd310c` (the W2 implementation), `11c247d` (the unreconciled
  identity-adapter draft) and `461f9a8` (the previous evidence commit).
* `main` was not advanced by this continuation, was not pushed, was not reset,
  rebased or force-pushed. No credential reconnaissance was performed.
* The `wip` identity-adapter commit is not carried forward as a subsystem: the
  files it drafted were removed rather than maintained (see W1 below).

## W1 — production authority injection: closed

`CollectionRequest` now carries **selection and operation parameters only**:
`subjectKey`, `undertaken`, `roots`, `probe`. The compiled CLI builds exactly
that request:

```nim
let evidence = collectSubjectOwnership(CollectionRequest(
  subjectKey: key, undertaken: undertaken, roots: options.ownershipRoots,
  probe: ProbeRequest(requested: options.probeMetadata,
                      wakeAuthorized: options.allowWake)))
```

and `src/ironkeeper/cli/ownership.nim` contains no mention of
`identityConfidence`, `pathToKey`, `extraProviders`, `extraEvidence`,
`extraCoverage`, `extraBlockers` or `extraFindings`.

The caller-supplied authority was not deleted without a trace: those fields
survive **only** behind `when defined(ironkeeperTestSeams)`, so a production
artefact does not compile them. The compile evidence is the production
type-check of `src/ironkeeper.nim` and `tools/build.sh` (both binaries) on this
tree, neither of which defines the seam.

The collection pass now owns:

* **Fresh subject resolution.** `discoverInventory` runs `sysfs.discover` plus
  `identity.reconcile` at the roots of the pass, and `inventoryAuthority`
  publishes the kernel name, the registration and the identity confidence of the
  record the accepted implementation produced. `subjectidentity.nim` is removed
  with `git rm`; `grep -rn subjectidentity src tests tools` is empty, so no
  second identifier-normalisation or uniqueness subsystem remains.
* **Device registration.** The registration is the `diskseq` the kernel states
  for the observed device. A subject the pass did not observe, or a device for
  which the kernel states no registration, is a refusal whose reason names which
  of the two happened — never an empty observation.
* **Re-observation inside the interval.** The subject is resolved again after the
  pass has begun, and a registration that differs from the preliminary one is a
  substitution that refuses the pass.
* **Provider execution, evidence, completeness, blockers and sealing**, now
  including the ZFS membership observation and, when the operator authorised it,
  the bounded metadata probe.

The metadata probe moved out of the CLI and into the pass
(`src/ironkeeper/storage/ownership/metadataprobe.nim`). `ProbeRequest` states
only that the operator authorised the active read; the pass opens the descriptor
of the device **it** resolved, verifies that descriptor against the device
number, registration and geometry the pass observed, and only then performs the
bounded signature read. A completed probe still reports signature *absence* as
unsupported, because the residual-signature provider is not yet qualified.

New executable witnesses (`tests/unit/storage_ownership_tests.nim`, section "the
collector establishes its own selected identity") drive a request that names
nothing but the subject:

* `a pass about a subject its caller did not describe still verifies`
* `the pass publishes the kernel name it observed`
* `the pass publishes the registration the kernel states for that device, not one its caller asserted`
* `the identity of the pass is bound to the registration it observed`
* `the published confidence is the confidence the accepted identity reconciliation established`
* `the pass claims no authoritative identity the fixture host does not support`
* `a subject the pass cannot observe yields no sealed evidence`
* `and the refusal says the subject was not observed`
* `no collection pass is minted for an unobservable subject`

The decision is recorded as
`docs/adr/0017-production-collection-authority-from-own-observations.md` and
linked from `docs/architecture/overview.md`.

## W2.1 — the native device-number ABI: corrected, native qualification pending

`zfsmembership.nim` contains no mask, shift or hand-written layout of a `dev_t`.
Every device number comes from the target's own `major()`/`minor()` through
`storage/safety/devapi.nim`, and a fixture states a number through `makedev()`
(`makeDeviceNumber`) so that the production decoder reads back what a kernel
would have written.

The witnesses are in `tests/unit/storage_zfs_tests.nim` (the `abiDevices` fixture
table and the section "9b. the native device-number ABI"):

* ordinary SCSI numbers `8:0`, `8:1` and the low-byte boundary `8:255`;
* on Linux only - no other C ABI can honestly state a Linux kernel `dev_t` - the
  NVMe major `259:0`, `259:1` and the minors `256`, `4095`, `4096`, `4097`: the
  two straddles the removed mask got wrong;
* each fixture number is asserted once through the decoder directly
  (`decodeDeviceNumber`, `deviceNumberText`) and once through the production
  membership binding (`observeZfsMembers`), where the bound `deviceKey` must
  equal the natively decoded key and the binding must carry that device's own
  registration;
* on Linux the full supported representation is exercised at `(4096,4096)`,
  `(4097,1)`, `(259,4096)`, `(8,65535)` and `(16777215,1048575)`;
* a value wider than the native `dev_t` is asserted as refused on a target whose
  `unsigned long` is narrower than 64 bits and honestly decoded on a 64-bit
  target: the refusal is never faked for a platform that does not have it;
* a member whose published path resolves to a directory is refused - no device
  number, and the reason says it is neither a block device nor a file.

The witnesses exercise the production decoder rather than a synthetic
major/minor string: the seam supplies only the *presence* of an `st_rdev` value,
built by `makedev()`, and the binding then runs the same path a real host takes.

**Status:** `ok storage-zfs-real-interface (199 checks)` on the workstation ABI
subset. The Linux-only extended fixtures are not compiled on this host, so native
`amd64` and `arm64` qualification of the extended ABI is **not claimed**; it is
owed by the native GitHub Actions runners.

## W2.2 — per-pool and per-subtree completeness: two bounded gaps closed

The counterexamples "a valid data topology plus `special` represented as null"
and "a valid populated pool plus a second pool with an empty vdev object" were
live in the entry tree:

* a pool-level allocation-class container was decoded **only** when it happened
  to be a JSON object, so `"special": null` or `"cache": []` vanished without a
  word, the pool kept a container count, and the document could claim completeness
  on the strength of its data topology while that class was never established;
* a pool that published `"vdevs": {}` published a container and so escaped the
  "no vdev container at all" note: an unknown pool hid behind the leaf count of a
  good one.

Both are corrected in `zfsdocument.nim`: a recognised class container is routed
whatever its JSON shape and `decodeContainer` reports the shape it met, and a
pool whose data-topology container holds no vdev is named as a gap of **that**
pool. Positive members of the valid topology are kept in both cases; the global
bounds and the strict version handling are untouched, and the parser was not
rewritten.

Fixtures: `null-shaped-allocation-class.json`,
`array-shaped-allocation-class.json`, `empty-second-pool-vdevs.json`. Witnesses
(10 checks): the null class names its shape (`special`, `JNull`), the array class
names its shape (`cache`, `JArray`), neither is completeness, both keep the two
members that were read; both imported pools are enumerated, the unknown pool is
named by the gap (`tank`), an empty data-topology container is never
completeness, and the leaves of the pool that did read stay leaves.

Discriminators added to `tools/gate_storage_non_vacuity.sh`:

| mutation | what it restores | witness that fails |
| --- | --- | --- |
| `mutate_zfs_class_shape.py` | reading an allocation class only when it is an object | `an allocation class published as null names its own shape` (4 of 199 checks failed) |
| `mutate_zfs_per_pool.py` | removing the per-pool gap note | `an empty data-topology container is never completeness` (2 of 199 checks failed) |

Both were run locally against the ZFS suite: each mutant failed the expected
check, the implementation was restored byte-identical, and the suite passed again
at 199 checks.

## W2.5 — the basename discriminator now discriminates

The binding code no longer refuses shared basenames: two published paths that end
with the same component and resolve to distinct objects are both bound, each to
the object it resolved to, and a device that merely resembles a member's name is
not blocked. The mutation inventory still anchored on a basename-collision
refusal that no longer exists in the source, so that anchor could not fire.

It was replaced with `mutate_zfs_basename_fallback.py`, which reintroduces the
forbidden fallback by name: when the path a member states resolves nowhere, the
mutant retries the basename as a name directly under the device root. The fixture
was changed accordingly - the object carrying the matching basename is now a
**real device of the pass** (`8:17`, the partition of sdb) instead of a number no
graph node has - so the fallback actually binds. Locally: the mutant failed
`a dangling alias binds nothing even when the basename exists` (7 of 189 checks),
the implementation was restored byte-identical, and the suite passed again.

## W2.3, W2.4 and W2.6 — the findings that remain open

* **W2.3 is not closed.** A published member is bound to the object its stated
  path resolves to, with that object's own graph node, its own `diskseq`
  registration (a partition's registration read from its own parent), a fresh
  `dev/block/<major>:<minor>` cross-check and the persistent identity record of
  the same pass; a dangling alias stays unbound, and a file-backed member is
  reported as file-backed. What is **not** established is that the object now
  behind that path is the device the pool was configured with: the
  version-qualified `devid` property was not investigated and the mandatory
  replacement-device witness (path present, now a different device with a
  different persistent identity and registration) is not written. Behaviour stays
  conservative - the member still blocks the device it resolves to - and the
  attribution is reported as a path association, never as definitive membership.
* **W2.4 is partially closed.** Fresh registration comes from the member's own
  graph node or its own parent disk (witnessed and mutated by
  `mutate_zfs_registration.py`); a member whose sysfs device-number link
  disagrees with the graph is refused; allocation-class and vdev-chain provenance
  is preserved in the decoded topology; evidence names the device it is about.
  Not re-audited in this continuation: the observation-root semantics claim, the
  symlink-confinement wording, and whether an incomplete graph relationship
  lowers membership coverage.
* **W2.6 is partially closed.** Capability is established by invoking the
  qualified `zpool status --json` interface and never by the utility version; the
  old kstat path reading is gone; subsystem presence comes from
  `<sys>/module/zfs` and, failing that, from a strict read of
  `<proc>/filesystems`, while a procfs that cannot be listed reports nothing
  rather than absence. The empty-pool output is qualified against captured
  producer documents only; native qualification of a genuinely empty imported-pool
  inventory is unavailable and is recorded as unavailable rather than replaced by
  a synthetic topology claim.

## Targeted checks on the tested source

The tested source is `1f3b0b686d258ae9ac49acc08c62bf8d67dfaa17`
(`IMPLEMENTATION_HEAD`). Every command below was run on this host against that
tree (the suite binaries are the ones `tools/build.sh` produced from it).

| check | result |
| --- | --- |
| `nim check` of `src/ironkeeper.nim` **without** the seam definition | exit 0, no `Error:` lines - a production build compiles the four-field request |
| `nim check` of `tests/unit/all_unit_tests.nim` with `-d:ironkeeperTestSeams` | exit 0 |
| `nim check` of `tests/contract/all_contract_tests.nim` | exit 0, 0 errors |
| `nim check` of `tests/integration/all_integration_tests.nim` | exit 0, 0 errors |
| `tools/build.sh` (production binary, test-enabled binary, three suite binaries) | exit 0 |
| `./build/unit_tests` | exit 0, 0 `FAIL` lines; `storage-ownership` 289 checks, `storage-zfs-real-interface` 199 checks, `storage-invariant` 53, `storage-witness` 82, `storage-provider-merge` 17 |
| `./build/contract_tests` | exit 0, 0 `FAIL` lines |
| `./build/integration_tests` (the **compiled CLI** against synthetic fixtures) | exit 0, 0 `FAIL` lines; `integration` 102, `storage-integration` 179, `storage-profiles` 101 checks |
| `git diff --check` | clean: the blank line at EOF of `collect.nim` and the stale imports in `cli/ownership.nim` were removed as patch hygiene in the same commit |

The ZFS suite was additionally run standalone before and after each of the three
local mutants, each time restoring the file byte-identically.

## Mutation status

Targeted, run locally on this continuation:

* `mutate_zfs_basename_fallback.py` - FAILS the suite (7 of 189) → non-vacuous ✓
* `mutate_zfs_class_shape.py` - FAILS the suite (4 of 199) → non-vacuous ✓
* `mutate_zfs_per_pool.py` - FAILS the suite (2 of 199) → non-vacuous ✓

The other storage anchors (`native-width`, `zfs-membership-observation`,
`zfs-member-registration`, `evidence-digest`, `observation-interval`,
`extra-provider-merge`, and the guard/scope anchors) were **not re-run** here:
their anchors were re-read against the current tree only where the changed files
required it. Full mandatory mutation qualification has **not** been performed;
`tools/gate_storage_non_vacuity.sh` with its full inventory, including the three
new anchors, still has to run in CI.

## Remaining obligations before any implementation-ready disposition

1. Native Linux `amd64` and `arm64` qualification of the extended device-number
   ABI fixtures and of the whole storage suite.
2. W2.3: investigate the version-qualified `devid` property and write the
   replacement-device witness; keep conservative blocking where definitive identity
   cannot be established.
3. W2.4: audit observation-root semantics, symlink-confinement claims and the
   effect of incomplete graph relationships on membership coverage.
4. W2.6: qualify the empty-pool and loaded-subsystem states against a real native
   backend; keep unsupported, unavailable, invalid, partial and observed absence
   distinct.
5. Producer-derived OpenZFS fixtures built with the exact supported utility
   interface, and the loop cleanup-oracle correction in the kernel qualification
   workflow.
6. The remaining parent-ACT providers: descriptor-bound libblkid, residual
   ZFS/LVM/MD metadata, active LVM/MD and multipath coverage, raw consumers and
   maintenance exclusion, the invocation-owned admission lock, the native
   capability lifecycle, and operator acceptance.

## Hardware operations and held observations

No physical device was touched, no operator host was modified, no SSH was
performed, no local Linux VM, QEMU, deployment, release or merge was made. No
loop device was allocated. The only host state this continuation read was the
repository and synthetic fixtures under a temporary directory. No observation is
held back; nothing observed here was suppressed.

## Commit identities

* `ENTRY_HEAD`: `461f9a83557296f2d38a4125c039897d3a9919b2`.
* `IMPLEMENTATION_HEAD`: `1f3b0b686d258ae9ac49acc08c62bf8d67dfaa17` - the W1
  closure, the W2.1 ABI correction, the W2.2 completeness correction, the W2.5
  discriminator, ADR-0017 and every witness named above.
* `FINAL_HEAD`: the commit that adds this file; it is the head of
  `act/ironkeeper-device-ownership-safety-01` after this commit, and it changes
  only this evidence file. Naming it by position rather than by hash is the
  convention this repository adopted for evidence commits.

## Disposition

**PARTIAL_OWNERSHIP_SAFETY.** W1 production authority is closed on the tested
source and witnessed; the bounded W2 corrections are witnessed; W2.3 remains
open, W2.4 and W2.6 are partially open, and no native or operator qualification
exists. IRK-06 was not started and the subsystem architecture was not reopened.
