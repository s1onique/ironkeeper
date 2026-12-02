# W6 — documentation, board and publication boundary

Subjects: branch `act/ironkeeper-device-ownership-safety-01`; the documentation
changes sit on top of `820c7b8` (the last subject with any gate consequence);
`git log -1 --format=%H` at write time is `0cdfc77`.

## What was documented, and where

| Document | Change |
|---|---|
| `EPICS.md`, IRK-05 | A "delivered by continuations A–C" row: observation environment derived from the execution context, selection reconciled before any active backend, one eligibility evaluator at three boundaries, interval-end reconciliation, ZFS topology by members reached, path association kept distinct from persistent membership, residual signatures recognised by libblkid over the verified descriptor, corrected loop-teardown oracle. |
| `EPICS.md`, IRK-05 | A "qualified (continuation C)" row: the local gate verdicts with their subject, and an explicit statement that **nothing native has executed** — no CI run exists for any commit on this branch. Board status stays **PARTIAL_OWNERSHIP_SAFETY**. |
| `EPICS.md`, IRK-05 "Open" | Corrected a now-false sentence. It claimed the residual-signature provider was *absent*; it is implemented and integrated but has never run on Linux. The honest form distinguishes the two, and keeps the consequence: an unexecuted required provider still makes intrusive eligibility **indeterminate**. |
| `docs/architecture/overview.md` | A `libblkid` row in the dependency table and a new "The libblkid runtime dependency" section, so the dependency is declared with its licence, version, distribution consequence and the three contract properties (descriptor-only probing, absence never reported as a negative, no writing interface imported). The old line "There are no other dependencies" would have become a false statement the moment the provider landed, so it is now qualified. |
| `docs/adr/0017-…` | Already amended in `826a5e6` to describe the enforced observation boundary. **No new ADR** was created: the invariant already has a home, and restating it in a second record is the kind of drift the contract forbids. |

## The dependency facts were read, not recalled

`w6-target-libblkid-packaging.txt` and `w6-target-libblkid-licence-stanza.txt` are
the operator host's own packaging metadata, read read-only over the already
authorized session:

```
ii  libblkid1:amd64 2.41-5       amd64        block device ID library
/usr/lib/x86_64-linux-gnu/libblkid.so.1.1.0
Debian GNU/Linux 13 (trixie) 13
Files: libblkid/* -> License: LGPL-2.1+
```

The licence row therefore cites the package's own copyright file rather than a
guess about util-linux licensing, which is mixed (most of the tree is GPL-2+; the
`libblkid/*` files are LGPL-2.1+). That distinction matters: an LGPL shared
library linked dynamically does not impose the GPL on the Ironkeeper executable,
and the build links it dynamically — nothing is statically absorbed.

## Module-size accounting

`src/ironkeeper/storage/safety/blkidapi.nim` is **855** lines, which is over the
guidance, so the cost is stated rather than argued away:

* **441 lines** (95–535) are one emitted C block — the bounded result channel, the
  job structure, the worker and `irk_blkid_probe_bounded`. It is emitted rather
  than kept in a companion `.c`/`.h` pair because the distribution model is one
  executable and the repository build has no separate compile step to grow;
  moving that block to a companion file is a legitimate future change and its
  cost is recorded here, not hidden.
* **178 lines** are comments — the contract of each library answer, which is the
  part a reader needs when deciding whether a new outcome is allowed to mean what
  the neighbouring one means.
* the Nim surface is thin by comparison: **19** `importc` declarations, and the
  same two exported entry points (`qualifiedConfiguration`, `probeDescriptor`)
  declared three times over - a forward declaration, the compiled branch and the
  not-compiled stub - which is ten lines, not two distinct procedures.

The growth this continuation caused, measured against `ENTRY_HEAD`
(`981b5c7`), so the deviation is named rather than glossed:

| Module | Lines at entry | Lines now | |
|---|---|---|---|
| `storage/safety/blkidapi.nim` | — (new) | 855 | new boundary, dominated by the emitted C |
| `storage/ownership/collect.nim` | 845 | 1191 | +346: selection reconciliation, interval-end reconciliation, pending-authority retirement |
| `storage/safety/guard.nim` | 638 | 776 | +138: one eligibility evaluator shared by three boundaries |
| `storage/ownership/zfsdocument.nim` | 533 | 605 | +72: descendant-membership accounting |
| `storage/ownership/zfsmembership.nim` | 496 | 592 | +96: persistent-membership attribution kept distinct from path association |
| `storage/ownership/metadataprobe.nim` | 220 | 354 | +134, still inside the guidance |
| `storage/identity.nim` | 549 | 549 | unchanged by this continuation |

`collect.nim` and `guard.nim` are now well past 400. The cohesion that made the
split hard is the same in both: the obligations that grew are authority
obligations, and the last three continuations each showed that moving part of an
authority decision to another module is how it gets bypassed. The counterexample
witnesses all exercise the real boundary, so a split that left the evaluator in
one module and its callers' checks in another would be a split that the test suite
could not police. `zfsmembership.nim` and `zfsdocument.nim` are over but were
deliberately kept as the established decomposition named by the assignment; this
continuation deepened existing modules instead of adding a parallel one.

## Publication boundary

One bounded preflight was performed and recorded in `publication-preflight-blocked.md`:
this session cannot read the SSH key, so no branch can be published and therefore
no CI run exists. The operator command is in that file. No credential
reconnaissance was attempted, `main` was not advanced, and nothing was merged.

## Superseded by the published run

Publication did happen afterwards with an operator-provided agent socket (`10db553`, `6297e7d`,
`519cb65`, `0a203e2`), `main` was never advanced, and native CI ran on both architectures. The rows
above that say "nothing native has executed" and "no CI run exists" are the point-in-time record; the
executed verdicts, including the two CI oracle defects that were found and fixed, are in
`w4-native-ci-published-run.md` and in the terminalised rows of `exit-receipt-C.md`.

