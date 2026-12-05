# W2 - the bounded OpenZFS corrections, status on this subject

Branch `act/ironkeeper-device-ownership-safety-01`. This record states the
status of W2A-W2D **as the source stands now** and keeps source qualification
apart from native qualification, as the assignment requires. It was written
after re-reading `zfsstatus.nim`, `zfsdocument.nim` and `zfsmembership.nim` at
this subject rather than trusting the predecessor claim.

The three modules remain the established decomposition: the invocation and the
subsystem question in `zfsstatus.nim`, the document contract in
`zfsdocument.nim`, the binding of a published member to an object this pass
observed in `zfsmembership.nim`.

Executed qualification for these modules at this subject:
`storage-zfs-real-interface (234 checks)` ok, `storage-coverage (39 checks)` ok
and the ZFS provider witnesses inside `storage-ownership (382 checks)` ok - all
from `.factory/evidence/irk05-c/unit-suite-after-blkid-integration.log`. Every
one of them is a **synthetic document** witness against the production decoder,
the production binder and the production provider. No native ZFS execution and
no operator-host observation is claimed anywhere in this file.

## W2A - compositional topology completeness - closed at source, synthetically witnessed

The published-root-count surrogate is gone. `zfsdocument.nim` accounts a pool by
what its subtrees actually reach:

* `hasMemberBelow` (L344-L351) answers whether at least one leaf member is
  reachable below a node by walking the decoded subtree with `collectLeaves`
  (L325-L333); `leavesOf` (L335-L342) collects a pool's members across every
  container it published.
* `isStructuralNode` (L353-L358) treats the depth-one node whose class the
  qualified contract permits to be unstated as the container the data topology
  hangs from, so an unstated root is accounted rather than skipped.
* `accountSubtree` (L360-L371) reports, against its own pool, every structural
  node whose subtree reaches no member, and recurses, so an empty branch inside
  an otherwise healthy pool is a hole in that pool.
* `decodePool` reports a pool that published the data-topology container but no
  vdev in it, a pool that published an empty recognised allocation-class
  container, a pool that published no `vdevs` container at all, and a pool that
  published no vdev container whatsoever (L451-L480).
* `decodeNode` reports a leaf type that publishes nodes below it as a
  contradictory node shape and refuses an array-shaped vdev container; a
  recognised allocation class published as `null` or as an array is still
  accounted for, so it cannot vanish silently; unqualified containers and vdev
  types are named and explicitly not counted as coverage.

Coverage follows the holes: an incomplete topology obligation lowers the
coverage of the capture, and the aggregate leaf total is never read as
completeness. The witnesses name each mandatory counterexample: `a childless
root is reported against its own pool`, `a published root with nothing under it
is never completeness`, `an empty data-topology container is never
completeness`, `an empty allocation class is never completeness`, `a pool with
allocation classes and no data topology names the gap`, `a pool whose data
topology was never stated is not completeness`, `a disk that publishes vdev
nodes below it names its contradiction`, `a contradictory leaf and structural
shape is never completeness`, `an unknown vdev type is reported, not folded into
a known one` with `and it is never counted as coverage`, and `a structural-only
pool is never completeness`. Positive observations from unrelated branches and
pools are conserved by the same suite (`the whole capture is covered`, `the
depths are the depths of the tree`, `every GUID of the capture survives
byte-exactly`).

Native qualification of W2A is **not** performed: no real producer document from
a real host with real imported pools was decoded here. The decoder has been run
against producer-shaped documents kept in `tests/fixtures/storage/zfs/` -
`status-openzfs-2.4.2-real-sanitized.json`, the 2.3 and 2.4 manual-page examples
and the shape counterexample fixtures - but a sanitized copy of a real capture
is a fixture, not a native observation.

## W2B - persistent membership attribution - bounded, and the bound is deliberate

The qualified argv is the status invocation and nothing else:

* `StatusArguments*: seq[string] = @["status", "--json"]` (`zfsstatus.nim:88`),
  invoked once per pass at `zfsstatus.nim:332`. A search of `src/`, `tests/` and
  `docs/adr/` for `zpool get`, `all-vdevs` or `-P` finds **nothing**: the vdev
  property interface named in the assignment (`zpool status -P --json`,
  `zpool get -j -p guid,devid POOL all-vdevs`) is not used by this
  implementation, so no wire format for it has been invented, and no
  cross-document join is performed.
* The document contract therefore keeps the backend's own identifier as
  unresolved text: `ZfsVdevNode.persistentIdentity` (`zfsdocument.nim:104-L110`)
  preserves the `devid` exactly as published, empty when none was published, and
  its own comment states the limit - "Recording it is not qualifying it": the
  mapping from the ZFS identifier vocabulary to this project's accepted
  persistent-identity vocabulary has never been qualified, so the value *can
  contradict* an observation and *can never on its own* attribute a member
  definitively. The recorded `devid` is not treated as a WWN anywhere.
* Consequence, stated so it cannot be read as an achievement: **reconciled
  persistent membership is unreachable by construction** in this build. The
  outcomes the provider can publish are unresolved member, current path
  association and contradictory association, and a positive path association is
  published as a conservative blocker, never as definitive membership.
* The mandatory substitution witness is
  `tests/unit/storage_zfs_tests.nim:812-L843`: the published member path is
  replaced by an alias that resolves to the *other* disk's partition, and the
  witness asserts `and the substitution lands on the other disk's partition`,
  three conservative blockers on the registration the substitution touches
  (`blockedBy(... "8:32") == 3`) and none on the registration it does not
  (`"8:16" == 0`), plus what the evidence records. `:843-L850` then makes the
  association contradictory and re-asks what coverage the provider may claim.
  What the provider does **not** do in either case is publish definitive
  membership.
* The passive provider performs no label read: nothing in `zfsstatus.nim`,
  `zfsdocument.nim` or `zfsmembership.nim` opens a device or reads a signature;
  the residual-signature work belongs to `ownership/metadataprobe.nim`.

Open for W2B: qualifying the property interface (argv, exit semantics, document
version, bounds, the join across the two documents) and qualifying the
`devid`-to-persistent-identity mapping remain unperformed. Both require real
producer output on a qualified Linux subject; until then the source keeps
definitive membership out of reach, which is the required conservative behaviour
and not a substitute for the qualification.

## W2C - fresh registration and graph reconciliation - closed at source, synthetically witnessed

* The binding is to a resolved object, never to a name: `zfsmembership.nim`
  L8-L11 and L382-L389 state and enforce that two members sharing a basename do
  not share a binding, that an unmatched member stays unbound even when another
  object with the same basename exists, and that no member inherits a binding, a
  registration or a blocker from a device it was merely named after.
* Registration comes from this pass's own graph: the member's node must exist in
  the graph built by the same pass (`:408`, "so its registration cannot be
  established" otherwise), and the registration is the `diskseq` that node
  reports, with `registrationSource` naming the device whose sequence became it
  (`:412-L431`).
* Partition ancestry is validated before a parent registration is inherited: the
  parent-disk sequence is used only when the member's own node is a partition
  with a parent disk (`:414-L422`), and the inheritance is recorded on
  `registrationSource` rather than silently applied.
* A disagreement between two fresh observations is a conflict, not a choice:
  when the inventory reports one sequence and the graph another, the member's
  registration is not established (`:448-L451`).
* No record carries the subject's registration: a record about a partition of
  the subject carries the registration of the whole disk it belongs to
  (`:547-L571`), and the accepted native device-number decoder and basename
  discriminator are kept rather than replaced by a second path-resolution
  framework.
* Provenance that is retained: pool name and pool GUID, member GUID, the
  allocation-class container a node was reached from, and the vdev chain
  (`parents`, `container`, `depth` on `ZfsVdevNode`, `zfsdocument.nim:115-L121`).
  The captured backend artifact is referenced by the fixtures it came from,
  including `tests/fixtures/storage/zfs/status-openzfs-2.4.2-real-sanitized.json`.
* Witnesses include `the graph of the fixture host holds the whole disk`,
  `and its partition`, `and an unrelated disk`, `and the logical volume built on
  the partition`, `a subject or member with no registration blocks nothing` and
  `an unresolved member leaves it unresolved`.

## W2D - subsystem and backend semantics - closed at source, synthetically witnessed

`zfsstatus.nim` separates the questions that were previously merged. The
subsystem question is answered by `zfsSubsystemObserved` (L240-L287), which
returns `present`, `source`, `observable` and `failure` rather than a boolean:

* `sysfs/module/zfs` existing is a positive observation that the subsystem is
  loaded (L248-L250);
* a readable `proc/filesystems` answers both ways - the entry names `zfs`, or
  the list was read completely and does not contain it, which is a **positive**
  observation of absence (L251-L259); a read that fails is an unobservable
  subsystem with the failure named (L260-L262);
* with no `filesystems` list, a procfs root that *can* be listed and names
  neither `spl` nor `zfs` has positively reported that the module is not loaded
  (L268-L287). A procfs root that does not exist (L271-L274) or cannot be listed
  (L275-L284) is **unobservable**, and the reason says so. The boundary this
  draws - complete enumeration may support a negative, failed enumeration never
  does - is the correction the assignment asked for; the comment at L263-L267
  states it and the witnesses pin it.

`observeZfsStatus` (L289-L375) then keeps the backend outcomes distinct:

* unobservable subsystem → `poUnavailable` with the failure (L301-L306);
* positively absent subsystem → `poComplete`, and the reason names the source
  that stated the absence, so a negative is attributable (L307-L311);
* loaded subsystem with no `zpool` at the qualified canonical paths →
  `poUnavailable`, not "no pool" (L312-L319);
* the utility refusing the machine-readable interface → `poUnsupported`
  (L334-L339), recognised from the utility's own refusal text by
  `capabilityUnsupportedText` (L115-L122) rather than predicted from a version
  number; any other execution failure → `poUnavailable` (L340-L344);
* an undecodable or out-of-contract document → `classifyDecoding` (L346-L354
  and L124-L146): a document of an unqualified version is an **interface**
  question (`poUnsupported`), a document that states no version or parses as
  something other than the contract is `poInvalid`;
* a decoded document with holes → `poPartial`, with the reason drawn from the
  recorded issues, the unqualified vdev classes or the unqualified containers,
  or from the fact that a bound stopped the traversal (L357-L372);
* a qualified document that published no pool → `poComplete` with the reason
  naming the qualified empty inventory (L373-L375), which is how "loaded and
  nothing imported" stays distinct from "absent" and from "unreachable".

The resource limits and their provenance are kept: the output bound
("the status utility produced more output than the bound allows"), signal death,
and the document bounds `MaxDocumentPools`, `MaxDocumentNodes`,
`MaxDocumentDepth` with the `truncated` flag (`zfsdocument.nim:64-L69`,
`zfsstatus.nim:230-L238`).

The witnesses name each of these outcomes: `version 1.0 of the interface is
refused` with `the refusal names the version it refuses`, `a document that
states no version is refused`, `a document from another command is refused` with
`and the refusal says which command it came from`, `an empty pool collection of
the qualified version decodes` / `it is recognized as a qualified empty
inventory` / `a qualified empty inventory is complete coverage`, `the backend
was invoked by this pass`, `the utility version is kept as provenance`, `the
document version the backend stated is qualified`, `the utility really reports
major version 2` with `a utility of major version 2 is not evidence of JSON
status`, `the refusal text is recognized as a refusal of the interface`,
`a backend that did not answer claims no pool` with `the reason says what was
observed` and `and the observation claims no pool membership`, and
`an unreadable sysfs and procfs observe nothing about the …` with `and the
absence of the module is not claimed`.

## Status of W2 on this subject

| Obligation | Source | Witness | Native qualification |
| --- | --- | --- | --- |
| W2A compositional topology | present (descendant accounting) | executed, synthetic documents | **not performed** |
| W2B persistent membership | deliberately bounded: status argv only, `devid` unqualified, reconciled unreachable by construction | executed, synthetic documents | **not performed** - real producer output for the property interface never captured |
| W2C fresh registration and graph | present (this-pass graph, `diskseq`, validated partition ancestry, conflict refusal) | executed, synthetic documents | **not performed** |
| W2D subsystem and backend semantics | present (six distinct outcomes) | executed, synthetic documents | **not performed** |

What remains for W2 is native, and it was not available on this subject:
running the qualified `zpool status --json` on a real Linux host with imported
pools, capturing the producer output as a versioned fixture with its argv, exit
status, stderr and document version, and only then qualifying the property
interface and the `devid` mapping against that capture. No SSH session was
opened and no operator-host or hardware operation was performed while writing
this record, so nothing in it may be read as native ZFS qualification.

## The captured artifacts and their digests

W2C requires that a claim name the backend artifact it rests on. The decoder
witnesses read these files, and these are their SHA-256 digests as they stand in
this tree (an integrity check over the preserved bytes, not a statement about
where the bytes came from):

| Artifact | SHA-256 |
| --- | --- |
| `tests/fixtures/storage/zfs/status-openzfs-2.4.2-real-sanitized.json` | `ad1ad4a7566d0aa5739b125556ae01708ef687df24d89783f6ece4f63aebd4a4` |
| `tests/fixtures/storage/zfs/status-openzfs-2.4-manpage-example.json` | `383ae50d80fa98dbb96f1292b2d4996fee5a548771686962d22bb6e6f6a30764` |
| `tests/fixtures/storage/zfs/status-openzfs-2.3-manpage-example.json` | `383ae50d80fa98dbb96f1292b2d4996fee5a548771686962d22bb6e6f6a30764` |

A finding recorded while producing this table: the two manual-page fixtures are
**byte-identical**. The suite names them after the 2.3 and the 2.4 manual page,
and both decode, so the decoder is not being tested against two distinct
document shapes - the 2.3 and 2.4 examples in those pages are the same document
in the repository's copy. This is recorded rather than papered over: the
qualified-contract witnesses rest on one manual-page example plus one sanitized
real capture, not on two independent producer versions. A real 2.3 capture and
a real 2.4 capture, taken on a qualified host and kept with their argv and exit
status, are part of the pending native qualification.

The sanitized 2.4.2 capture is what the `the capture from OpenZFS 2.4.2 decodes`
group rests on. It is a sanitized copy: the original capture was not modified in
place, and a digest does not authenticate its origin.




## Addendum (2026-05-12, at f1b9fe6 and later)

A real operator-host capture of `zpool status --json` (two imported pools: a
mirror of two NVMe partitions and a raidz2 of five ATA partitions) is now
committed, anonymised, as
`tests/fixtures/storage/zfs/status-openzfs-2.4.2-pve-anonymised.json`, with the
`get`-interface capture and the mutation witness recorded in
`w2-real-capture-integration.md`. The capture establishes that the real producer
keys the root vdev container by pool name (not `root-0`), that `status --json`
carries only `vdev_type`, that `devid` is conditional per leaf, and that where
`devid` is published it is the udev by-id alias with partition scope - the same
namespace as the published path. Everything above about W2A, W2C and W2D stands;
W2B's mapping obligation remains open, and the new observation weakens the case
for ever treating `devid` as a persistent identity.
