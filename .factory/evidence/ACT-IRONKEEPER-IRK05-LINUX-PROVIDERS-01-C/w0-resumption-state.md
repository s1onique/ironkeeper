# W0 — Exact subject and bounded reconnaissance (resumption at the in-flight tip)

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 — CONTINUATION C.
Agent: codium-irk. Recorded by the session that resumed the in-flight branch.

The original W0 reconnaissance is
[`../irk05-c/w0-recon.md`](../irk05-c/w0-recon.md) and is preserved untouched. It
was taken at ENTRY_HEAD with a clean worktree and describes the defects that W1/W2
then corrected. This file does not restate it: it records the state this session
actually observed, because every W0 identity row of the exit receipt has to name a
subject that was really read.

## Subject identity (observed)

| Row | Observed value | How it was read |
| --- | --- | --- |
| ENTRY_HEAD | `981b5c77a6438b8846ab3ac91471a9abb591a42a` | `git rev-parse 981b5c7…`; `evidence: record the W1 closure and the bounded W2 correction of continuation B` |
| BRANCH | `act/ironkeeper-device-ownership-safety-01` | `git rev-parse --abbrev-ref HEAD` |
| IMPLEMENTATION_HEAD (at W0 of this session) | `94439c1d9a944562c52b128d8284c77cdc420dfd` | `git rev-parse HEAD` |
| LOCAL_MAIN | `981b5c77a6438b8846ab3ac91471a9abb591a42a` | `git rev-parse main`; unchanged by this branch |
| ORIGIN_MAIN | `981b5c77a6438b8846ab3ac91471a9abb591a42a` | `git ls-remote origin` |
| ORIGIN_BRANCH | `5036fc17d28af44391bc38cb2a2c1e373c438f96` | `git ls-remote origin`; local was **ahead 1** |
| COMMITS SINCE ENTRY_HEAD | 66 | `git rev-list --count main..HEAD` |
| PREDECESSOR_IMPLEMENTATION | `1f3b0b686d258ae9ac49acc08c62bf8d67dfaa17` | `git merge-base --is-ancestor 1f3b0b6 HEAD` → ancestor; `feat(ownership): let the collection pass establish the subject it observes` |

`main` was **not** advanced and nothing was merged. The designated branch was
already checked out; **no new branch was created** — `git branch -vv` lists only
the branches that existed before this ACT, and the only local branch ahead of its
upstream is the designated one.

## Protected work preserved

All 66 predecessor commits of this continuation and the predecessor
implementation `1f3b0b6` are ancestors of the observed tip, so no history was
rewritten, dropped or re-ordered. No stash exists (`git stash list` empty), so no
work was hidden outside the worktree.

## WORKTREE_STATUS at W0 of this session — **not clean, by design of the in-flight work**

The worktree was found dirty and was inventoried before anything was changed. Four
tracked files are modified and three evidence logs are untracked:

| Path | State | What the modification is |
| --- | --- | --- |
| `src/ironkeeper/storage/safety/blkidapi.nim` | modified | Two production corrections inside the emitted libblkid boundary (see below) |
| `tests/unit/storage_blkid_native_tests.nim` | modified | ext4 fixture names its own feature set; LVM producer is resolved as `lvm pvcreate` |
| `tests/unit/storage_invariant_tests.nim` | modified | The permission-problem witness is guarded to an unprivileged process |
| `.github/workflows/kernel-qualification.yml` | modified | The device-handle witness runs under the privilege that owns the fixture |
| `.factory/evidence/…-C/w1-authority-f1b9fe6.log` | untracked | Production-authority gate log at subject `f1b9fe6` |
| `.factory/evidence/…-C/w1-unit-suite-f1b9fe6.log` | untracked | Unit-suite log at subject `f1b9fe6` |
| `.factory/evidence/…-C/w1-integration-suite-f1b9fe6.log` | untracked | Integration-suite log at subject `f1b9fe6` |

These are **not** scratch edits: the two `blkidapi.nim` changes are corrections to
production behaviour that the native witnesses exposed, and the three test/workflow
changes remove environment preconditions that were being reported as product
defects. They are inventoried here so that no later commit can silently absorb
them, and they are carried into W3/W4 rather than discarded.

### The two uncommitted production corrections, read from the diff

1. `blkid_get_library_version()` returns the **parsed version code** of the
   library (`2410` for 2.41.0), not a status. The boundary read it as a status, so
   `!= 0` treated every successful call as a failure and **every linked build
   reported no version at all** — which then left a negative answer unbound to the
   detector set that produced it. The call is now successful when it fills both
   pointers.
2. The **inner boundary status** was conflated with the library's probing code.
   The library reports "nothing recognised" as a positive code, so a boundary that
   failed *before* probing left the probing code at zero — which would be read as
   "the library recognised something". A failed descriptor bind, a refused
   configuration, an exhausted observation channel and a worker that could not
   start are now reported as `bkBoundaryError`, never as a recognised signature
   and never as a negative.

Both are exactly the W3C distinctions the ACT mandates (error versus negative,
unavailable backend versus completed negative probe), so they belong to W3 and are
committed with it rather than here.

## Publication channel — observed, not assumed

The default key path cannot be read in this session
(`Load key "…/.ssh/id_ed25519": Operation not permitted` →
`git@github.com: Permission denied (publickey)`), so an unauthenticated push is
impossible. The operator-supplied agent socket
`SSH_AUTH_SOCK=/private/tmp/com.apple.launchd.d79HgW0fyF/Listeners` does carry keys,
and with it a **dry run** resolves:

```
To github.com:s1onique/ironkeeper.git
   5036fc1..94439c1  act/ironkeeper-device-ownership-safety-01 -> act/ironkeeper-device-ownership-safety-01
Would set upstream of 'act/ironkeeper-device-ownership-safety-01' to …
```

A dry run is a preflight, not a publication: it moved nothing and started no CI. It
is recorded because the W6 row has to distinguish "a channel exists" from "a run
was observed".

## Authorization boundary

No physical hardware operation, operator-host modification, local Linux VM, QEMU,
release, deployment or merge was performed at W0, and none is authorized by this
ACT. The operator host at `192.168.50.201` carries real SAS media and a real
imported ZFS pool, so reaching it is an operator-host action; whether any bounded
**read-only** observation is admissible is a W2/W4 decision and is recorded where
it is actually taken, not assumed here.

## What W0 does and does not establish

Established by observation in this session: the entry identity rows above, the
absence of a new branch, the preservation of all predecessor work, the dirty
worktree inventory, and the existence of a publication channel.

**Not** established at W0: any verdict about W1, W2, W3 or W4. The production paths
were not re-read in this session, because the original W0 reconnaissance already
records the source-confirmed findings and the corrections that followed it are
recorded in their own evidence files; re-deriving them here would duplicate the
record without adding an observation. Every W1/W2/W3/W4 claim in the exit receipt
is bound to the subject at which it was actually executed, not to this one.

