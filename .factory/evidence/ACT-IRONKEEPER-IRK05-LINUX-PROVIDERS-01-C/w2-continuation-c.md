# W2 — bounded OpenZFS corrections, continuation C

Tested source identity: `71674725f3d4947a7fc370f7e901e780e9e881fe` (branch `act/ironkeeper-device-ownership-safety-01`).

The `zfsstatus.nim` / `zfsdocument.nim` / `zfsmembership.nim` decomposition is kept.

## W2A — compositional topology completeness

The published-root count is **replaced** by descendant-membership accounting: `accountSubtree`
(zfsdocument.nim:360) walks the subtree a node actually states and reports a structural node whose
subtree reaches no member as a hole in **its own pool**. Every root of every container and every
allocation class is accounted (zfsdocument.nim:464-475).

The six mandatory counterexamples are live witnesses in `tests/unit/storage_zfs_tests.nim`:

| Counterexample | Witness |
|---|---|
| Good populated pool plus a second pool with a childless root | :446-455 — the childless root is reported against its own pool, coverage is incomplete, and the populated pool's members survive (`leafCount` 2) |
| Valid branches plus an empty structural branch | :384-388 (`structural-only-pool.json`) |
| Recognized allocation classes with malformed containers | :357-373 (`array-shaped-vdevs.json`, `wrong-container-type.json`, `unknown-pool-container.json`) |
| Missing mandatory data topology | :390-394 (`pool-without-vdevs.json`), :466-470 (`classes-without-data-topology.json`) |
| Contradictory leaf and structural node shapes | :457-464 (`leaf-publishing-children.json`), :396-400 |
| Unknown relevant topology alongside valid members | :376-382 (`unknown-vdev-type.json`) — the positively read member survives (`leafCount` 1) |

Every incomplete topology obligation lowers coverage; the valid positive observations of
unrelated branches and pools are conserved. An aggregate leaf count is never equated with
complete topology.

## W2B — persistent membership attribution

**The interface was investigated against the real producer**, not assumed. The bounded
read-only operator-host observations are recorded in `w2b-operator-devid-capture.md`
and `w2b-sas-devid-capture.md`: the exact argv, the actual producer output
(`zfs-2.4.2-pve1`), the exit semantics, the resource bounds and the cross-document
join. No wire format was invented.

The findings that shape the provider:

* `zpool get -H -p -o name,property,value,source guid,devid POOL all-vdevs` answers on
  the host's own producer, and **argument position is part of the contract** — with
  `all-vdevs` in the pool slot the command exits 1 with
  `Cannot get properties of all-vdevs: no such pool available.`, which a provider
  would otherwise read as a missing property rather than a backend failure.
* `devid` is **not uniformly present**: on the NVMe-leaf pool it is `-` with source
  `default`. That is the absence of a property, not a zero value and not a negative
  observation.
* The producer rule, read from the upstream source of the host's own OpenZFS
  (`lib/libzutil/os/linux/zutil_import_os.c`), is exact: **`devid` is the basename of
  the device's own `/dev/disk/by-id` symlink whose name begins with `<ID_BUS>-`**. It is
  therefore a **udev naming alias**, never a world-wide identifier authored by the
  device.
* The recorded `devid` is **not automatically equivalent to a WWN**. The same world-wide
  descriptor appears in three vocabularies — udev `ID_WWN` (`0x5…`), sysfs `wwid`
  (`naa.5…`) and the alias the producer chose (`scsi-3…`) — and the leading NAA nibble
  differs between them, so a `devid` cannot be read as a WWN by substring, by prefix or
  by any transformation of the token.

The four distinct outcomes are a typed vocabulary (`zfsmembership.nim:79-98`), rendered
by `attributionLabel` (:171-174):

| Outcome | Meaning |
|---|---|
| `maUnresolved` | published, but nothing about it could be established |
| `maPathAssociation` | the published path resolved to a block object of this pass — the strongest claim the qualified interface supports, and **not** persistent attribution |
| `maReconciled` | associated by a persistent identifier whose mapping into the accepted vocabulary has been qualified — **no build of this project reaches this state** |
| `maContradictory` | the backend published an identifier and no accepted identity term of the resolved device reports it |

**Definitive persistent membership is deliberately unestablished**, and the source says
why rather than merely declining to assert it.

The mandatory witness — *a published path resolves to a different, internally consistent
device after substitution, and the provider does not fabricate definitive membership* —
is live at `storage_zfs_tests.nim:879-955`: the member's path is moved onto the other
disk's partition, it lands there (`deviceKey` `8:33`), the strongest claim stays
`path association`, the affected device keeps its three blockers while the disk that is
no longer named blocks nothing, and no observation of the build reaches
`reconciled membership`. The contradictory and alias cases (:906-1000) keep the
conservative blocker and publish **no** membership claim.

No active label read is performed inside the passive ZFS provider: the module opens no
block device, reads no sector and writes nothing; the only backend it runs is the
bounded `zpool status --json` invocation.

## W2C — fresh registration and graph reconciliation

* **Freshly observed registration, not only normalised path strings.** A partition
  member binds through the graph's `partition_of` edge and takes its registration from
  the **parent disk's own graph node** (`zfsmembership.nim:446-464`), and
  `registrationSource` records which device that was. The witness states the three
  registrations as `42,77,77` — the parent's own, never the collection subject's.
* **Partition ancestry is validated before parent registration is inherited.** A
  member that is not below a partition edge does not inherit.
* **Missing mandatory observations do not establish definitive negative coverage.**
  Where an observation is missing the coverage is refused, not closed.
* **Allocation class, vdev chain, pool GUID and member GUID provenance are retained** in
  the published relationships (`pool:`, `guid:`, `class:`, `state:`, `identity:`,
  `attribution:`).
* **The accepted native device-number decoder and basename discriminator are kept**
  (`deviceKeyOf` decodes the number from the **node**, never from the name the node is
  filed under).

### The correction this session made

The provider did not reference the **captured backend artifact** at all: a digest
search across the three ZFS modules returned nothing, so a reader of the result could
not name the bytes the claim rested on. The correction adds `artifactDigest` to
`ZfsStatusObservation`, computes the SHA-256 over the **stdout exactly as it was
received** — not over a re-serialisation of the decoded document, which would describe
this project's interpretation rather than the artifact — and surfaces it in the
provider result's `sourceVersion` as `sha256:<digest>`.

The digest is an **integrity check** over the preserved bytes. It is never presented as
a proof of provenance.

**Non-vacuity demonstrated** (AGENTS.md): with the digest suppressed by mutation, the
suite fails **exactly** the three new checks and no others —
`FAIL storage-zfs-real-interface (3 of 258 checks failed)` — and the implementation was
then restored and the suite re-run green at `ok storage-zfs-real-interface (258 checks)`
and `ok unit-suites`. See `c-w2c-mutation-novacuity.log` and `c-w2-unit-after-fix.log`.

Device-path semantics were audited without introducing a second filesystem-resolution
framework: the module follows the published path with the accepted discovery's own
symlink resolution and the bounded alias-hop limit (`MaxMemberAliasHops`), and it does
not open or stat any device node of its own.

## W2D — subsystem and backend semantics

* **No unsupported inference of ZFS absence.** The subsystem state is a **positive**
  observation: an observable host that states no ZFS subsystem yields `poComplete`
  with the reason that no imported pool holds a device (zfsstatus.nim:307-311). A
  procfs root that does not exist, or that cannot be listed, is an **explicit
  failure** — `poUnavailable` with the reason that the state of the subsystem cannot
  be observed (zfsstatus.nim:271-287) — never an inference of absence.
* **The six backend states are distinct** and ranked by `worstOutcome`
  (zfsstatus.nim:402-406): `poComplete` (qualified empty inventory — the backend
  answered and published no imported pool), `poPartial` (decoded with gaps),
  `poUnsupported` (the backend is real and speaks, but not this contract — observed by
  the utility refusing the option), `poInvalid` (unparseable or unversioned),
  `poUnavailable` (the backend could not be reached at all), and `poNotReported`.
* **A qualified empty inventory is preferred** over an inference: the reason states
  that the subsystem is loaded and the qualified interface published no imported pool
  (zfsstatus.nim:373-375).
* **Resource limits and failure provenance are kept**: `StatusDeadlineMs` (10 s),
  `StatusMaxStdoutBytes` (1 MiB, and a document that reaches the bound is truncated and
  therefore invalid), the absolute tool path, the stated tool version as provenance and
  every individual failure recorded.

## Verdict

W2A, W2B, W2C and W2D are source-verified at the tested source identity above.

**This is a source-level verdict only.** No native ZFS qualification is claimed by this
record, and the W2 native tier remains outstanding. The evidence category, the claim,
the coverage and the actual policy effect agree: a path association is published as a
conservative blocker and never as definitive persistent membership.
