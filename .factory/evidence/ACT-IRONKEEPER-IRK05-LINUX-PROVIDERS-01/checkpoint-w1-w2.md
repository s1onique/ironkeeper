# W1/W2 checkpoint of ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01

Disposition: **PARTIAL_OWNERSHIP_SAFETY**. The W2 ZFS workstream is
implemented, production-integrated and locally witnessed. The W1 production
authority closure is **not** closed. Nothing in this checkpoint is native-CI
qualified or operator-accepted.

ENTRY_HEAD of the continuation:
`9441b1106788605bc43375bc2a2a7786496a95b3`.

## IMPLEMENTATION_HEAD

    0fd310c feat(ownership): observe ZFS membership through the qualified zpool status interface

That commit carries the whole W2 source and witness change: the deletion of
`src/ironkeeper/storage/ownership/zfs.nim`, the three new modules
`zfsstatus.nim`, `zfsdocument.nim`, `zfsmembership.nim`, the provider
integration in `collect.nim`, the ZFS fixtures under
`tests/fixtures/storage/zfs/`, the rewritten `tests/unit/storage_zfs_tests.nim`,
the ownership witnesses in `tests/unit/storage_ownership_tests.nim`, the three
retargeted anchors in `tools/gate_storage_non_vacuity.sh`, and the IRK-05 board
entry in `EPICS.md`.

## W2_REAL_JSON_PARSER

The qualified wire interface is `zpool status --json` answering a document whose
`output_version` names command `zpool status` with `vers_major == 0` and
`vers_minor == 1`. Capability is established by **invoking** that interface;
the utility major version is recorded as provenance only, so OpenZFS 2.0-2.2 -
which carry major version 2 and no JSON status interface - cannot be reported
as supporting it. The production build classifies a utility that refuses the
option as `unsupported`, an unreachable or unobservable backend as
`unavailable`, an answer that is not the qualified document as `invalid`, and a
decoded document with gaps as `partial` while keeping the members it read.

`zfsdocument.nim` decodes only object-shaped containers, refuses the array
shape and the invented version fields, traverses root nodes without
`vdev_type`, ordinary data vdevs, mirrors, RAIDZ, dRAID and the
`special`/`dedup`/`log`/`cache`/`spare` allocation classes, preserves GUIDs as
text, bounds pools, nodes and depth across the whole document, counts descendant
leaves from the traversal, and distinguishes a qualified empty imported-pool
inventory from an unavailable backend.

Fixtures (all synthetic or sanitized, none carrying a real homelab identifier):

    status-openzfs-2.4-manpage-example.json          official 2.4 manual example
    status-openzfs-2.3-manpage-example.json          official 2.3 manual example
    status-openzfs-2.4.2-real-sanitized.json         sanitized capture of OpenZFS 2.4.2
    draid-pool.json  classes-log-cache-spare.json    dRAID and the auxiliary classes
    array-shaped-pools.json  array-shaped-vdevs.json  unknown-pool-container.json
    wrong-container-type.json  wrong-command.json  unknown-version.json (1.0)
    missing-version.json  truncated-document.json  integer-guid.json
    structural-only-pool.json  pool-without-vdevs.json  contradictory-pool-name.json
    unknown-vdev-type.json  empty-pool-collection.json

## W2_IDENTITY_BINDING

`zfsmembership.nim` binds a published member by object identity, never by name:
the path is resolved, the resolved object must be a block-device node, the
device number comes from `st_rdev` (kernel `dev_t` decoding), the device must
have a node in the block graph of the **same** pass, the fresh
`<sysfs>/dev/block/<major>:<minor>` link must agree with that node, and the
persistent identity record produced by the accepted `storage/sysfs.nim`
discovery and `storage/identity.nim` reconciliation must agree with it. A
member's registration is read from the device it resolved to - for a partition,
from that partition's own parent disk node - and never from the subject of the
collection. A stale alias, a file-backed member, a conflicting identifier, an
unresolved registration or a device with no graph node leaves the member unbound
and the obligation partially covered.

Basename matching carries no authority. A basename that names distinct objects
in one document is refused for **every** member that published it, decided over
the whole document so the outcome does not depend on publication order.
Membership propagates through the canonical graph: a partition member blocks its
parent disk, a whole-disk member blocks its partitions, a bound member blocks
the consumer built on it, and an unrelated device that merely shares a path
component is blocked by nothing. Active membership (`ecZfsActiveMember`,
`zfs_active_member` in the v1 ownership schema) stays distinct from a residual
ZFS label (`ecZfsLabel`).

The only fact a test seam supplies is that a resolved path **is** a block-device
node with a stated device number (`installSyntheticBlockNode`, guarded by
`ironkeeperTestSeams`), because no unprivileged test may create a block node and
no test may touch a real disk. Every other check - graph node, registration,
`dev/block` reconciliation, identity reconciliation - stays production code.

## W2_PRODUCTION_INTEGRATION

`collect.nim` runs the observation inside the pass: the subsystem state is
consulted, the qualified invocation is made once, the document it answers with
is decoded, the inventory of the same pass is discovered and reconciled so that
members have an identity to bind against, one merged provider result is
contributed for `pvZfsActiveMembership`, the evidence of each bound member names
that member's own subject and registration, and the membership blockers are
derived from the graph **before** the pass is finalised, so a bound member
reaches the digest, the sealed report and the operation-specific decision.
The obsolete kstat provider is deleted and its fixtures retired; no unqualified
fallback remains.

## TARGETED_TEST_RESULTS

Observed on the workstation (macOS, Nim 2.2.4, jschema 0.1.0 at
`/private/tmp/irkdeps/jschema-0.1.0/src`):

    ./build/unit_tests -> ok unit-suites (exit 0), 19 suites
      ok   storage-zfs-real-interface (154 checks, 1784 ms)
      ok   storage-ownership        (279 checks,  949 ms)
      the remaining 17 suites green, including storage-native,
      storage-witness, storage-coverage and storage-invariant
    nim check src/ironkeeper.nim                     -> no error
    nim check tests/unit/all_unit_tests.nim           -> no error
    nim r --nimcache:... tools/embed_schemas.nim --check
                                                     -> embed_schemas: OK (12 schemas, no drift)
    build/ironkeeper version --json                  -> build_variant "production"
    build/ironkeeper-testing version --json          -> build_variant "testing"

Non-vacuity of the retargeted ZFS anchors, run with the gate's own helpers and
only the three ZFS phases selected (the full 38-case inventory was **not**
re-run at this checkpoint):

    gate: ok   zfs-membership-observation (the witness failed as expected)
    gate: ok   zfs-basename-collision (the witness failed as expected)
    gate: ok   zfs-member-registration (the witness failed as expected)
    gate: ok   restored-implementation (the suite is green)
    gate: PASS storage-non-vacuity

The mutated sources were restored by the gate's trap and verified by checksum
after the run.

Environment note, recorded as an environment condition and not as a product
result: `tools/build.sh` cannot use the default Nim cache in this sandbox
(`cannot create directory: $HOME/.cache/nim/...`), so the builds above used an
explicit `--nimcache`. Native Linux CI remains the place where the canonical
invocation is qualified.

## W1_PRODUCTION_AUTHORITY

**Open.** Not closed at this checkpoint:

* `CollectionRequest` still carries authority a caller can supply:
  `identityConfidence`, `registration`, `extraProviders`, `extraEvidence`,
  `extraCoverage`, `extraBlockers`, `extraFindings`, caller-controlled
  observation roots and `pathToKey`. The CLI's ownership command derives the
  first two from real discovery today, but the type still admits a supplied
  value, and the residual-signature contribution still enters the pass as
  caller-supplied `extra*` instead of being generated inside the interval.
* One shared operation-specific eligibility evaluator at initial evaluation,
  post-acquisition revalidation and immediately before consumer entry is not
  yet in place.
* `src/ironkeeper/storage/ownership/subjectidentity.nim` is retained as an
  unreconciled draft so the next continuation can pick it up. It is **not**
  accepted authority, it is not wired into the pass, and the S01-S08
  counterexamples have not been reproduced against it.

## OPEN_FINDINGS

1. W1B (authority closure and the single eligibility evaluator) is unstarted.
2. W1A (fresh subject identity adapter, S01-S08 witnesses over a real
   symbolic-link sysfs fixture) is unstarted.
3. The residual-signature provider is still injected by the CLI rather than
   observed by the pass; the libblkid probe is therefore **not** implemented as
   a production provider.
4. The mandatory 38-case mutation inventory must be re-run against this subject
   before any ownership-safety gate can be called PASS: the three ZFS anchors
   changed, and one of them now targets a different production line.
5. Module size: `zfsdocument.nim` (516 lines), `zfsmembership.nim` (491) and
   `zfsstatus.nim` (445) exceed the 400-line guidance. The cohesion that made
   the split impossible is that the document grammar, its traversal bounds and
   its failure lattice are one contract: splitting the traversal from its bounds
   would let a future edit traverse without them. That justification must
   accompany the pull request, or the modules must be split before merge.
6. Native Linux CI has not been run against this subject, and operator-host
   acceptance of the ZFS provider against the real pool host has not been
   performed. Both remain separate obligations of the parent ACT. The kernel
   qualification workflow additionally needs its cleanup oracle corrected
   before it can be read as a qualification: verify the identity of the
   allocation the invocation owns, close the descriptors it owns, detach only
   that owned backing association, observe the association disappear under a
   bounded deadline, never require the `/dev/loopN` node itself to disappear,
   and never detach an association the invocation does not own.
7. Authenticated pushing is unavailable in this environment. One bounded
   preflight (`git push --dry-run -u origin act/ironkeeper-device-ownership-safety-01`,
   BatchMode SSH) returned `git@github.com: Permission denied (publickey)`.
   The local branch `act/ironkeeper-device-ownership-safety-01` has been moved
   to this subject so that the same command publishes it; publishing itself is
   left to an authenticated context.
