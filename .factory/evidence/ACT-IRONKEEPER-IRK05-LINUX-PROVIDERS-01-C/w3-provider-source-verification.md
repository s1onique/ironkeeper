# W3 — the descriptor-bound libblkid provider: source obligations verified at the resumed tip

Subject of this record: the worktree as found at `94439c1` plus the four
uncommitted modifications inventoried in `w0-resumption-state.md`. Every observation
below was produced by this session; nothing is carried over from a previous record.

## The two uncommitted production corrections — validated, not merely compiled

The worktree carried two uncommitted changes inside the emitted libblkid boundary
(`src/ironkeeper/storage/safety/blkidapi.nim`). They are production behaviour, so
they were built and exercised before being treated as correct.

### 1. `blkid_get_library_version()` is a version code, not a status

The boundary read the return value as a status (`!= 0` → failure). The library
returns the **parsed version code** — `2410` for 2.41.0 — so a successful call
answers with a non-zero number and the original test rejected **every** successful
call. Consequence: every linked build reported no library version at all, and a
negative probe was therefore not bound to the detector set that produced it. That is
a W3C violation (a negative result must be attributable to a qualified detector set).

The correction checks `< 0` and additionally requires the version pointer to be
non-null and non-empty, so a call that returns a code without filling the strings is
still refused rather than reported as a version.

### 2. The inner boundary status was conflated with the library's probing code

The library reports "nothing recognised" as a **positive** code. A boundary that
failed *before* probing therefore left the probing code at its zero value, which the
mapping would read as `c_rc_ok()` — "the library recognised something". The
consequences are exactly the distinctions W3C forbids:

| Pre-probe failure | Previously read as | Now reported as |
| --- | --- | --- |
| descriptor could not be bound to the probe | a recognised signature | `bkBoundaryError` |
| configuration refused | a recognised signature | `bkBoundaryError` |
| observation channel exhausted | a recognised signature | `bkBoundaryError` |
| worker could not be started | a recognised signature | `bkBoundaryError` |

`bkBoundaryError` maps to `poUnavailable` / `covUnavailable`
(`metadataprobe.nim:161-175`), never to completeness and never to a negative.

## Descriptor authority — confirmed as a real call, not documentation

An earlier search surfaced `blkid_probe_set_device` only in comments, so the claim
was re-read directly. It is a real call in the emitted C:

| Obligation | Line | Observed |
| --- | --- | --- |
| Probe created | `blkidapi.nim:334` | `blkid_new_probe()` |
| **Descriptor bound** | `blkidapi.nim:339` | `blkid_probe_set_device(pr, fd, 0, 0)` — offset 0, size 0: the whole object **this descriptor** names |
| Safe probe | `blkidapi.nim:354` | `blkid_do_safeprobe(pr)` |
| Iterative chain | `blkidapi.nim:380-383` | `blkid_reset_probe` + `blkid_do_probe` loop |
| Cleanup | `blkidapi.nim:341,349,360,366,371,392,399` | `blkid_free_probe` on **every** branch |

The pathname-based entry points `blkid_new_probe_from_filename` and
`blkid_probe_open_device` appear only in the module comment that explains why they
are not used (`blkidapi.nim:39`); neither is called. The metadata-writing interfaces
`blkid_do_wipe` and `blkid_wipe_all` likewise appear only in comments and are never
imported. The descriptor stays owned by the caller — the boundary closes nothing.

`metadataprobe.nim:338` passes `handle.fd` — the already-opened, already-verified
read-only descriptor — not a path.

## Typed result semantics and the coverage matrix

Eight distinct outcomes exist, and each maps to one provider outcome and one
coverage status. The mapping is total and never promotes a failure to completeness
(`metadataprobe.nim:161-175`):

| libblkid outcome | provider outcome | coverage | Meaning |
| --- | --- | --- | --- |
| `bkCompleted` | `poComplete` | `covComplete` | signature recognised |
| `bkNegative` | `poComplete` | `covComplete` | completed negative **within the qualified detector set** |
| `bkAmbiguous` | `poComplete` | `covComplete` | more than one signature; library declares automatic use unsafe |
| `bkIncomplete` | `poPartial` | `covPartial` | observation channel exceeded its bound |
| `bkLibraryError` | `poPartial` | `covPartial` | probing chain failed with an errno |
| `bkUnresolved` | `poPartial` | `covPartial` | execution bound expired; descriptor in process custody |
| `bkBoundaryError` | `poUnavailable` | `covUnavailable` | failed before probing — **never** a recognised signature, never a negative |
| `bkUnavailable` | `poUnavailable` | `covUnavailable` | this build does not link libblkid |

## A negative result is not overstated

The published negative reason states its own bound (`blkidapi.nim:839-844`), and the
pass records it as a finding rather than as an absence
(`metadataprobe.nim:223-227`):

> "the qualified detector set of libblkid … recognised no signature; this establishes
> no absence of data, of proprietary metadata or of residual ownership outside that
> set"

The library version is captured with every result (`metadataprobe.nim:190, 200, 205,
220`), so a negative claim cannot outlive the detector set it was made against —
which is precisely what correction 1 above had broken.

## Positive findings are conserved across a later failure

Recognised candidates are added to `contribution.evidence` and
`contribution.blockers` in the same loop (`metadataprobe.nim:192-208`), before any
later branch can return. A record that the library already published is therefore
preserved even when the probing chain subsequently fails, is truncated, or leaves an
unresolved worker. An ambiguous result with no attributable candidate is a blocker,
explicitly not an absence (`metadataprobe.nim:209-213`).

## The handcrafted recogniser is retired, not retained as a fallback

`src/ironkeeper/storage/ownership/signatures.nim` **does not exist** — the file
listed in the original W0 reconnaissance is gone. The unlinked branch
(`blkidapi.nim:856-870`) reports `bkUnavailable` and says so in its own words: there
is "no hand-written fallback recogniser — the obligation is simply unmet". Absence of
the library therefore lowers the obligation; it never substitutes a weaker detector.

## Local gates at this subject — all three green

| Gate | Result | Evidence |
| --- | --- | --- |
| Unit suite (`-d:ironkeeperTestSeams`) | `UNIT_EXIT=0`; `storage-blkid-native (14)`, `storage-invariant (53)`, `storage-zfs-real-interface (255)`, `storage-ownership (396)`, all suites `ok` | binary `/tmp/irk_w3_unit` |
| Integration suite | `INT_EXIT=0`; `integration (102)`, `storage-integration (179)`, `storage-profiles (101)` | binary `/tmp/irk_w3_int` |
| `tools/gate_production_authority.sh` | `gate: PASS production-authority` (both phases, including the test-enabled positive control) | `GATE_EXIT=0` |

The build required `--nimcache:` inside the workspace: the sandbox refuses to create
`$HOME/.cache/nim` (`Operation not permitted`). That is an environment restriction on
the Nim cache location, not a product failure, and it is recorded rather than worked
around by a second dependency environment.

## What this record does **not** establish

* **No native libblkid row has passed.** This is a macOS workstation whose build does
  not link libblkid (`blkid-backend: linked=no library_version=unreported`), so
  every native witness here reports itself not-executed. The library version, the
  real header compile, the linkage read-back, the producer fixtures and the
  descriptor-substitution refusal are all W4 native-CI obligations and remain
  **not passed** until a run is read to a terminal conclusion.
* The `zfs-label` row stays a declared gap: the authorised runners carry no ZFS kernel
  module, so no honest producer exists there.
* Correction 1 and correction 2 are **source** corrections whose native effect has not
  yet been observed. They are committed as such; the receipt will not claim a native
  witness for them.

