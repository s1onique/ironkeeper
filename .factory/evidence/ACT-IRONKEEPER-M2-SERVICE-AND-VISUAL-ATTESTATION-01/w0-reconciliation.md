# W0 — Preservation of the incumbent implementation

ACT-IRONKEEPER-M2-SERVICE-AND-VISUAL-ATTESTATION-01
Reconciled: 2026-12-13

## 1. Repository, branch and remote state

| Fact | Observed value |
|---|---|
| Branch | `act/ironkeeper-device-ownership-safety-01` |
| Per-ACT entry HEAD (as stated by the ACT) | `eefac35e8ad0450fb244461293e230fb26fbb80b` |
| Actual entry HEAD (observed) | `5196ab42e5ff547bb266cdd13743bab7cfa4ac14` |
| Containment of the stated entry commit | `eefac35e` **is an ancestor** of `5196ab4` (`git merge-base --is-ancestor` exit 0) |
| Working tree | clean — `git status --porcelain --untracked-files=all` produced **0** lines |
| Remote | `origin git@github.com:s1onique/ironkeeper.git` |
| Divergence | `ahead 5` — five local commits not published |
| Push capability | **unavailable**: `git ls-remote` failed with `Load key ".../id_rsa": Operation not permitted` and `Permission denied (publickey)` |

The difference between the stated entry HEAD and the observed HEAD is
**not** a lost predecessor: the stated commit is contained in the
observed HEAD, and the five commits between them are the predecessor's
own committed work. No uncommitted implementation existed on entry, so
there was nothing to preserve in the working tree and nothing to
re-commit under pathspecs; the preservation obligation is discharged by
**retaining** those commits unaltered.

## 2. The predecessor's committed implementation (retained verbatim)

`git diff --name-status eefac35e..HEAD` lists **33** changed paths
(the ACT's digest stated 30; the three extra paths are
`evidence(m2lite-first-physical)` documents added by the final two
commits). The five retained commits:

```
5196ab4 evidence(m2lite-first-physical): cite the product observation of the candidate
17bb9b9 evidence(m2lite-first-physical): record the device-scoped maintenance conditions of the candidate
b49e602 fix(m2lite-first-physical): make the test seam authoritative for the tokens it issues
7c8cd85 evidence(m2lite-first-physical): bind the committed source, native build configuration and executable digest
6a3f2ab feat(m2lite-first-physical): commit the reconciled media qualification implementation and evidence
```

Implementation paths retained (production sources):

```
src/ironkeeper/cli/mediaqual.nim                    (new)
src/ironkeeper/qualification/nativequal.nim         (new)
src/ironkeeper/storage/safety/mediapolicy.nim       (new)
src/ironkeeper/storage/ownership/mounts.h           (new)
src/ironkeeper/cli/app.nim                          (modified)
src/ironkeeper/cli/attest.nim                       (modified)
src/ironkeeper/storage/attestation/surface.nim      (modified)
src/ironkeeper/storage/identity.nim                 (modified)
src/ironkeeper/storage/ownership/{collect,metadataprobe,mounts,providers,qualificationrecord,rawconsumers,reconcile}.nim
src/ironkeeper/storage/safety/{blkidapi,guard,policy}.nim
ironkeeper.nimble, tools/build.sh, tests/unit/storage_ownership_tests.nim
```

Evidence and decision records retained:

```
.factory/evidence/act-m2lite-admission/
.factory/evidence/act-m2lite-media-surface/
.factory/evidence/act-m2lite-first-physical/
docs/adr/0018-media-qualification-as-a-separate-policy.md
```

The successful predecessor native witness (8 MiB invocation-owned loop
fixture, 8,388,608 bytes read, media policy evaluated before consumer
entry, complete surface coverage, durable terminal evidence, verdict
`INCOMPLETE` because a loop fixture supplies no SMART evidence) is
retained at `.factory/evidence/act-m2lite-media-surface/native-oracle-witness.txt`
and is reused by this ACT as the fixture witness for AC07/AC09/AC10.

## 3. Source identity of this ACT's starting subject

```
commit  5196ab42e5ff547bb266cdd13743bab7cfa4ac14
parent  17bb9b9  (…)
branch  act/ironkeeper-device-ownership-safety-01
date    2026-12-13 11:59:18 +0300
```

This commit — not the ACT document's stated `eefac35e` — is the source
identity against which every qualification result of this ACT is bound.
A verdict belongs to a commit, and the predecessor's five commits are
part of the subject.

## 4. Publication status (environment limitation, not a product defect)

The sandbox cannot authenticate to GitHub, so the five local commits
and every commit of this ACT are **unpublished**. Per the ACT's
execution economy, unavailable GitHub credentials must not prevent
local service deployment: the deployment is performed on the native
laboratory host from the exact committed tree, and the operator action
`git push origin act/ironkeeper-device-ownership-safety-01` remains
outstanding. No claim of a remote CI result is made in this bundle.
