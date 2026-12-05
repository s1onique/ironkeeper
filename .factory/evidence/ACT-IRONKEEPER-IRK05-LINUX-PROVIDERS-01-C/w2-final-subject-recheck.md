# W2 — the bounded OpenZFS corrections verified at the final tested subject

**Subject:** `5c5ece1f947d81b161a7bc9d9746d2c4288c2ed2`.

This file records what this session **verified by reading the source and running the
suite at the final subject**. It does not restate the W2 argument, which lives in
`w2-status.md`, `w2-real-capture-integration.md` and `w2b-sas-devid-capture.md`.

## The established decomposition is retained

| Module | Lines | Role |
| --- | --- | --- |
| `zfsstatus.nim` | 445 | producer invocation and status-document acquisition |
| `zfsdocument.nim` | 605 | document decoding and topology accounting |
| `zfsmembership.nim` | 640 | member binding and attribution |

`zfsdocument.nim` and `zfsmembership.nim` exceed the 400-line guidance in `AGENTS.md`.
The guidance requires a justification naming the cohesion that made a split impossible;
that justification is a **W6 documentation obligation** and is recorded as owed, not
supplied here. No split was performed and no second filesystem-resolution framework was
introduced.

## Suite result at this subject

`ok   storage-zfs-real-interface (255 checks, 1216 ms)` and `ok   unit-suites`, `exit 0`.

The check count rose from 234 at `f1b9fe6` to 255 at this subject; the three checks added
by `94439c1` for the `devid`-as-alias correction are among them, and they are green.

## W2A — compositional topology completeness

Descendant-membership accounting is present and is not a root-count surrogate:
`zfsdocument.nim:326` ("The descendant leaves below one node, counted from the actual
tree"), `:336` (per pool across every container), `:459` ("Descendant-membership
accounting, replacing the published-root count").

The mandatory counterexamples have witnesses in `tests/unit/storage_zfs_tests.nim`:

* `:446-455` — a second pool with a childless root; both pools are enumerated, the
  childless root is reported **against its own pool** ("reaches no member"), coverage is
  not complete, and the positive leaf count of `2` is **not** equated with completeness;
* `:396-400` — a contradictory pool name lowers coverage and names "contradictory";
* `:459-461` — "a contradictory leaf and structural shape is never completeness".

## W2B — persistent membership attribution

All four distinct outcomes exist as a typed vocabulary and are published distinctly
(`zfsmembership.nim:79-98`, rendered at `:171-174`): `maUnresolved` "unresolved member",
`maPathAssociation` "path association", `maReconciled` "reconciled membership",
`maContradictory` "contradictory association".

The mandatory substitution witness is present at `tests/unit/storage_zfs_tests.nim:879-906`:
a published path is rewritten so that it resolves to the **other** disk's partition, the
substitution is confirmed to land there (`:887`), the conservative blocker is retained
on the substituted member (`:894`, three blockers on `8:32`) and **not** on the
unaffected disk (`:896`, zero on `8:16`). `:494-500` states that an identifier that
cannot establish membership may still **contradict** it, and that definitive membership
is then refused.

The `devid` token is read as the alias it is, not as a world-wide name
(`zfsmembership.nim:122`, `:315`). No active label read exists in this passive provider.

## W2C — fresh registration and graph reconciliation

A partition member is bound through the graph's `partition_of` edge
(`zfsmembership.nim:37-39`), and its registration is read from the graph node of the
partition's **own parent**, because the kernel reports a partition's disk sequence on the
whole disk (`:449-451`). Negative coverage is refused where an observation is missing:
"is a file, so the block device behind it is not established" (`:305`), "so its
registration is not established" (`:461`, `:484`).

## W2D — subsystem and backend semantics

`zfsstatus.nim` distinguishes `poUnavailable`, `poUnsupported` and `poInvalid`
(`:62`), assigns them from distinct failure classes (`:300-341`), and ranks them
(`:404-406`). `zfsSubsystemObserved` (`:240-287`) treats absence as a **positive**
observation (`:246`) and reports an unlistable or absent procfs root as an explicit
failure (`:271-287`) rather than inferring ZFS absence from an incomplete enumeration.

## What is not claimed

* **Source status only.** Nothing here is native qualification: no ZFS kernel module
  exists on the authorised runners, and real imported-pool observation remains a
  separate tier that this session did not perform.
* Definitive persistent membership remains **unestablished**: a `devid` is a
  udev by-id alias that can be re-pointed, so a member published that way stays a path
  association.
* The `zfs-label` libblkid row remains a declared gap.
