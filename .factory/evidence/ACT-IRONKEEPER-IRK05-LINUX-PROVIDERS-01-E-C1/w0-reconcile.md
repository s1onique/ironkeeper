# W0 — reconciliation of identities, accounting and the failed native steps

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E-C1.

Every value below was read from a command result in this session. Where a
result could not be obtained, the row says so and no substitute is offered.

## 1. Repository and remote identity at entry

```
$ git rev-parse HEAD
802e5463dc948d4b3039e68171d390f8df28423c      # matches expected ENTRY_HEAD
$ git status --porcelain --branch
## act/ironkeeper-device-ownership-safety-01...origin/act/ironkeeper-device-ownership-safety-01
$ git remote -v
origin  git@github.com:s1onique/ironkeeper.git (fetch/push)
```

| Ref | SHA | Read with |
| --- | --- | --- |
| `HEAD` | `802e5463dc948d4b3039e68171d390f8df28423c` | `git rev-parse HEAD` |
| `refs/heads/act/ironkeeper-device-ownership-safety-01` | `802e5463…` | `git for-each-ref` |
| `refs/remotes/origin/act/ironkeeper-device-ownership-safety-01` | `802e5463…` | `git for-each-ref` |
| `refs/heads/main` (local) | `802e5463dc948d4b3039e68171d390f8df28423c` | `git for-each-ref` |
| `refs/remotes/origin/main` | `5b76462d6ae7fc555ff402c1123cd7859d784231` | `git for-each-ref` |
| `refs/remotes/origin/HEAD` | `5b76462…` | `git for-each-ref` |

The worktree is clean and the branch is published at the entry subject. This
continuation's predecessor receipt (E, W7/PUBLICATION) recorded the branch as
unpublished; that statement is **superseded**: `origin/act/…` exists at the
entry SHA and two CI runs (see §4) were triggered by it.

## 2. `main` — the `61e8b0d` versus `5b76462` discrepancy

Observed facts:

```
61e8b0d..5b76462   13 commits
   of which  61e8b0d..f6a8464   9 commits   (the continuation-D chain)
              f6a8464..5b76462   4 commits   (later D evidence commits)
```

`git reflog show main`:

```
802e546 main@{0}: merge act/ironkeeper-device-ownership-safety-01: Fast-forward
5b76462 main@{1}: merge act/ironkeeper-device-ownership-safety-01: Fast-forward
61e8b0d main@{2}: merge act/ironkeeper-device-ownership-safety-01: Fast-forward
```

Reconciliation:

* The continuation-D receipt and `w9-publication.md` state that `main` and
  `origin/main` both stayed at `61e8b0d`. That was true when written. It is
  **not true now**.
* The **remote** `origin/main` is `5b76462` — the remote default branch did
  advance through the continuation-D evidence commits. The predecessor's claim
  that main was not pushed is therefore stale with respect to the remote.
* The **local** `main` ref is `802e546`, i.e. it was fast-forwarded to the
  entry subject of this continuation by reflog entries `main@{0}`/`main@{1}`.
  This continuation did not perform those fast-forwards; they predate it. The
  remote `origin/main` was **not** advanced to `802e546` and is not claimed to
  be.
* Authoritative statement for this continuation: `origin/main = 5b76462`
  (13 commits after `61e8b0d`), local `main = 802e546` (a local
  fast-forward only). This ACT will not push `main` and will not advance it.

## 3. The seven-versus-nine commit accounting

The continuation-D receipt counts "the nine continuation-D commits, all
ancestors of `f6a8464`". Reading the graph:

* `61e8b0d..f6a8464` = **9** commits (`37c8fa0`, `229cfa0`, `f1eff71`,
  `0760a4c`, `0d312f0`, `e04c172`, `8290bf8`, `6248d5f`, `f6a8464`) — the
  figure the receipt states.
* Of those, **7** are implementation/documentation commits
  (`229cfa0`, `f1eff71`, `0760a4c`, `0d312f0`, `e04c172`, `8290bf8`,
  `6248d5f`) and **2** are evidence commits written by the same continuation
  (`37c8fa0`, `f6a8464`).
* `5b76462..802e546` = **9** commits, the continuation-E chain
  (`9fa2a1f`, `a690acd`, `ab4b6d2`, `c80c548`, `c09a634`, `7e46f5c`,
  `c1906b6`, `f15f85e`, `802e546`): 5 implementation, 1 documentation,
  1 board, 2 evidence.

So "seven" and "nine" are not in conflict: seven are the D
implementation/documentation commits and nine is the whole D chain including
its two evidence commits. The E chain is also nine. Both accounting figures
are preserved; neither is rewritten.

## 4. Failed native CI step diagnostics for the entry subject

Read with `gh run list`, `gh run view --json jobs`, `gh run view --job`. The
log bodies are **not retrievable with the available token**:
`gh run view --log-failed` answers `HTTP 403: Must have admin rights to
Repository`, `gh api .../actions/jobs/<id>/logs` answers the same, and
`gh run download` answers `HTTP 401: Requires authentication`. The failing
step names, their numbers and the job annotations are available and are
recorded; the log text is not, and is not invented below.

| Run | Workflow | Subject | Conclusion |
| --- | --- | --- | --- |
| `48716292105` | `ci` | `802e546` | in progress at first observation |
| `48716292134` | `kernel-qualification` | `802e546` | failure |

`ci` jobs (run `48716292105`):

| Job | Job id | Conclusion | Failing step |
| --- | --- | --- | --- |
| secret scan | — | success | — |
| validator qualification | — | success | — |
| libblkid provider (amd64) | `149751535243` | failure | step 10 "Compile the boundary against the target header" |
| libblkid provider (arm64) | `149751534980` | failure | step 10 "Compile the boundary against the target header" |
| build and test (amd64) | — | in progress | — |
| build and test (arm64) | — | in progress | — |

`kernel-qualification` jobs (run `48716292134`):

| Job | Job id | Conclusion | Failing step |
| --- | --- | --- | --- |
| kernel device-handle ABI (amd64) | `149751535484` | failure | step 10 "Run the native device-handle witnesses" |
| kernel device-handle ABI (arm64) | `149751534856` | failure | step 10 "Run the native device-handle witnesses" |

Annotations on both failed step classes are the generic `Process completed
with exit code 1.` The only other annotations are the Node-20 deprecation
warnings, which are not product findings.

Consequence for W6: the two failing step classes name the obligations to
close. The libblkid failure is inside the **compile of the boundary against
the real header** — the exact step the workstation cannot run — and the
kernel failure is inside **the native device-handle witnesses**. Both are
native-only evidence and neither can be substituted by a workstation run.

## 5. What this reconciliation changes

* The publication status in the E receipt is superseded: the branch is
  published and CI runs exist for `802e546`.
* `main`'s remote state is `5b76462`, not `61e8b0d`.
* The commit accounting is reconciled above without rewriting any
  predecessor figure or evidence file.
* No credential was investigated and no failed authentication was repeated
  beyond the single read-only probes named in §1 and §4.
