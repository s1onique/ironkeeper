# W2 — the bounded OpenZFS corrections

Branch `act/ironkeeper-device-ownership-safety-01`. Entry HEAD
`981b5c77a6438b8846ab3ac91471a9abb591a42a` as recorded in `w0-recon.md`; this
record belongs to the subject described below and to no other commit.

Each section carries its own status. A section that is not established says so
and says what the source actually does today. Nothing here claims native
qualification: no SSH session was opened and no hardware or operator-host
operation was performed, so every witness below is a synthetic-document witness
against the production decoder, the production membership binder and the
production provider.

## W2A — compositional topology completeness — CLOSED (synthetic qualification)

### The surrogate that was removed

`zfsdocument.nim` accounted a pool's data topology with a published-root count:
a pool that stated a `vdevs` container holding at least one node counted as
having established that container, whatever stood beneath it. One childless root
therefore stood for a whole pool. A document with one populated pool and a
second pool whose data topology was a single root node with nothing under it
decoded with no issue at all: the node was reached at depth one, the qualified
contract permits the root node of a pool to state no class, and no clause
reported that the subtree reached no member.

### What the decoder does now

Descendant-membership accounting, in
`src/ironkeeper/storage/ownership/zfsdocument.nim`:

* `hasMemberBelow` (L326-L333) answers whether at least one leaf member is
  reachable below a node by walking the decoded subtree with the existing
  `collectLeaves`, so the answer comes from the tree and not from the number of
  keys a container published.
* `isStructuralNode` (L335-L340) decides what must be read as a container: the
  structural classes the contract qualifies, plus the depth-one node whose class
  the contract permits the document to leave unstated. That unstated root is
  still the container the data topology hangs from, so it is accounted.
* `accountSubtree` (L342-L354) reports a structural node whose subtree reaches
  no member, naming the pool and the node key, and recurses through the subtree,
  so an empty branch inside an otherwise healthy pool is a hole in that pool.
* `decodePool` (L441-L457) runs that accounting over the data topology and over
  every allocation-class container the pool read; reports a recognised
  allocation-class container published as an object that holds no vdev; and
  reports a pool that published containers but never published the data
  topology container at all.
* `decodeNode` (L281-L288) reports a leaf type that publishes vdev nodes below
  it as a contradictory node shape, never as extra coverage.

Coverage follows the holes: `completeCoverage` is false whenever the decoder
recorded an issue, so every incomplete topology obligation lowers the coverage
of the whole capture, and the aggregate leaf total is never read as completeness.

### The witnesses

`tests/unit/storage_zfs_tests.nim`, section `2b. descendant-membership
accounting` (L376-L418): 13 checks over four new producer-shaped fixtures in
`tests/fixtures/storage/zfs/`. Each carries the same qualified contract version
(`output_version` 0.1, `command: zpool status`) and the same synthetic member
vocabulary as the existing fixtures; no real host identifier appears in any of
them.

| Fixture | Counterexample it carries | What is asserted |
| --- | --- | --- |
| `childless-root-second-pool.json` | a good populated pool plus a second pool whose data topology is one childless root | both pools enumerated; the gap is reported against `tank` and says it "reaches no member"; coverage is false; the 2 members of the populated pool survive |
| `leaf-publishing-children.json` | contradictory leaf and structural node shape | the contradiction is named on the node `ata-DISK-A-part1`; coverage is false; the 2 members actually read below it are conserved |
| `classes-without-data-topology.json` | missing mandatory data topology with `special` and `log` classes populated | the gap names the pool and the data topology; coverage is false; the 2 class members stated stay members |
| `empty-allocation-class.json` | valid data topology plus an empty recognised allocation-class container | the empty `spare` container names itself; coverage is false; the 2 data members stay counted |

The remaining mandatory counterexamples were witnessed before this change and
stay green, now strengthened by the subtree accounting:
`structural-only-pool.json` (an empty structural branch below valid structure),
`null-shaped-allocation-class.json` and `array-shaped-allocation-class.json`
(recognised allocation classes with malformed containers),
`pool-without-vdevs.json` (no container at all),
`unknown-pool-container.json` and `unknown-vdev-type.json` (unknown relevant
topology alongside valid members, each conserving the member that was read),
`empty-second-pool-vdevs.json` (an empty second pool inside a good capture).

Conservation is asserted on each of those documents: the positively read members
of unrelated branches and pools keep their leaf count, and the sanitized real
capture witness still reports its 7 members with complete coverage.

### Non-vacuity — selected-phase qualification

This is selected-phase qualification, not the full repository mutation
inventory, and no full-gate PASS is claimed. Each mutation was applied, the
repository built with `tools/build.sh`, the unit aggregate run, then the
implementation was restored and the suite re-run.

| Mutation | Result |
| --- | --- |
| M-A — the two `accountSubtree` calls removed from `decodePool` | `FAIL storage-zfs-real-interface (2 of 212 checks failed)`: "expected a childless root is reported against its own pool", "expected a published root with nothing under it is never completeness" |
| M-B — the leaf-publishing-children clause replaced with `if false:` | `FAIL storage-zfs-real-interface (1 of 212 checks failed)` |
| M-C — the empty-class and missing-data-topology notes replaced with `if false:` | `FAIL storage-zfs-real-interface (4 of 212 checks failed)`: the two data-topology witnesses and the two empty-class witnesses |

After the mutation set the tree was verified restored: `if false:` count 0 in
`zfsdocument.nim`, `git diff --stat` back to the intended
`zfsdocument.nim +54`, `storage_zfs_tests.nim +44`, and the restored build
reported `ok storage-zfs-real-interface (212 checks, 2094 ms)` with
`unit_exit=0`.

### Gates on this tree

`HOME=/tmp IRK_DEPS_PATH=/tmp/ci-jschema/src tools/build.sh` → `BUILD_EXIT=0`
with `==> build complete`; then `ok unit-suites` (`unit_exit=0`, containing
`ok storage-zfs-real-interface (212 checks, 2015 ms)`, `ok storage (74 checks)`,
`ok storage-witness (82 checks)`), `ok contract-suites` (`contract_exit=0`) and
`ok integration-suites` (`integration_exit=0`, containing
`ok storage-profiles (101 checks)`). The suite measured 199 checks before the 13
new witnesses were added and 212 after, so the 13 checks are the ones recorded
above and no check was removed.

### Limits of the W2A witnesses

* The counterexamples are synthetic documents in the qualified contract shape,
  not output captured from a running OpenZFS build. They exercise the production
  decoder, not a producer; native qualification of the decoder against real
  `zpool status --json` output remains a W4 obligation.
* Whether a real OpenZFS release publishes an empty recognised allocation-class
  container for a pool that genuinely has no members of that class has not been
  qualified on any host. The decoder now treats such a container as an
  unestablished class, which is the conservative reading, and it is recorded
  here as an open qualification question for W4 rather than as a settled
  producer fact.
* No ZFS provider outcome, policy effect or CLI behaviour changed in this
  section; the accounting lives in the decoder, and the provider-level effect of
  the lowered coverage is witnessed only through `completeCoverage`.
* No membership-attribution, registration or subsystem-semantics correction was
  attempted here: those are W2B, W2C and W2D and are not claimed.
