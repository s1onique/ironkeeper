# W4 — publication and the first native CI observation at the final subject

## Publication actually happened, and it was bounded

Earlier in this continuation a bounded push preflight failed, because the SSH identity files
under `~/.ssh` are unreadable in this session (`Load key "…id_ed25519": Operation not permitted`,
then `git@github.com: Permission denied (publickey)`). The operator's assignment supplies an agent
socket, and with that socket authentication resolves. So the preflight was repeated first, read-only,
and only then the real push:

```sh
git push --dry-run -u origin act/ironkeeper-device-ownership-safety-01   # exit 0, "[new branch]"
git push -u origin act/ironkeeper-device-ownership-safety-01             # exit 0
git ls-remote origin refs/heads/main refs/heads/act/…-01
```

Observed after the push:

| Ref | SHA |
|---|---|
| `refs/heads/main` | `981b5c77a6438b8846ab3ac91471a9abb591a42a` — **unchanged, equal to `ENTRY_HEAD`** |
| `refs/heads/act/ironkeeper-device-ownership-safety-01` | `10db553038eab1e3aa06d19e2074d8f328ff4b81` — equal to the local tip |

`main` was never advanced, nothing was merged, no release or deployment occurred, and
`01a5ccd6fda120aff2060b73bc3be53b89558f61` (the tested source subject) is an ancestor of the pushed
tip (`git merge-base --is-ancestor` succeeds). What was published is source plus evidence commits;
the CI verdicts below therefore belong to a tree whose `src/`, `tests/` and `tools/` content is
exactly `01a5ccd`.

## The runs that the push started

Both workflows triggered at head_sha `10db55303…`, read from the public GitHub REST API without
credentials (`gh` is present but its stored token is invalid, so **job logs were not downloaded and
no log content is claimed** — the conclusions, job names, runner labels, step names and annotations
are what the API answers unauthenticated):

| Workflow | Run | Run id | Conclusion |
|---|---|---|---|
| `kernel-qualification` | #5 | `46835339410` | **completed / failure** |
| `ci` | #122 | `46835339330` | in progress at the time of writing; conclusion recorded below when terminal |

## kernel-qualification — terminal, and it fails identically at the entry point

Both jobs reached a terminal conclusion on GitHub-hosted runners of the requested architecture
(`ubuntu-24.04` and `ubuntu-24.04-arm`, i.e. native amd64 and native arm64 — no emulation):

```
kernel device-handle ABI (arm64)  completed failure   runner GitHub Actions 1000020072 [ubuntu-24.04-arm]
   step: Run the native device-handle witnesses     -> failure
   step: Clean up the invocation-owned block device -> failure
kernel device-handle ABI (amd64)  completed failure   runner GitHub Actions 1000020075 [ubuntu-24.04]
   step: Run the native device-handle witnesses     -> failure
   step: Clean up the invocation-owned block device -> failure
```

Annotations for both check runs add nothing beyond `Process completed with exit code 1` at job lines
39 and 87, plus the runner's Node.js-20 deprecation warning.

**This failure is not introduced by this branch.** The differential was taken at the entry point:

* `kernel-qualification` at `main`/`981b5c7…` (= `ENTRY_HEAD`), run `46614039997`: the same two
  steps fail on both architectures.
* The workflow has **never** passed: runs #1 `20191c9a…`, #2 `9441b110…`, #3 `461f9a83…`,
  #4 `981b5c7…`, #5 `10db553…` — all `completed/failure`.

So the native kernel device-handle witnesses remain **unqualified**, and the honest classification
is a pre-existing qualification-pipeline failure at the entry point rather than a regression from
`01a5ccd`. Per the project rules the requirement is not weakened and the row is not reported as
passing: the loop-fixture allocation, the independent kernel-produced expectations and the ABI
witnesses have still never produced a green terminal result, on any commit.

## ci — the discriminator between "inherited" and "introduced"

`ci` at `main`/`981b5c7…` (run #121, id `46614039458`) **also failed**, at `Type-check, build and
test` on both architectures, while the immediately preceding `main` run #120 at `461f9a8…` succeeded.
That means the entry HEAD itself carried a native build/test failure — the very build-contract defect
this continuation addressed in `c23913a`. Run #122 at the published tip is therefore the
discriminator: if it passes where #121 failed, the branch fixes a native failure that existed at
entry; if it fails, the failure is inherited and must be reported as unmet.

*(Verdict of #122 recorded below once terminal; recorded as pending rather than assumed here.)*

## Custody

One watcher process polled the API every 30 s for these two runs and stopped at their conclusion;
no workflow was re-run, cancelled or re-attempted; no job log was fabricated. Raw watcher output:
session file `/tmp/irk05c_ci_watch.log`. API responses for the differentials: session files
`/tmp/irk05c_kernel_jobs.json`, `/tmp/irk05c_checkruns.json`.


## Job-level detail read while the quota allowed, and the second push

Job-level conclusions read from run `46835339330` (ci #122, at `10db553…`), recorded as of the
reading rather than as a final verdict for that run:

| Job | Runner | State |
|---|---|---|
| validator qualification | `ubuntu-24.04` | **completed / success** |
| secret scan | `ubuntu-24.04` | **completed / success** — the Linux scan the local run could not stand in for |
| build and test (amd64) | `ubuntu-24.04` | **completed / success** |
| build and test (arm64) | `ubuntu-24.04-arm` | in progress at this reading |
| libblkid provider (amd64) | `ubuntu-24.04` | **completed / failure** — see `w3a-native-symbol-contract-and-oracle-fix.md` |
| libblkid provider (arm64) | `ubuntu-24.04-arm` | **completed / failure** — same step |

That build-and-test result is the discriminator described above: the same job failed at
`main`/`ENTRY_HEAD` (`981b5c7…`, run `46614039458`) and succeeds here, so the branch's build-contract
work repaired a native failure that predated it.

The libblkid diagnosis produced a gate correction (`6297e7d`), which was pushed and started:

| Workflow | Run | Run id | Conclusion |
|---|---|---|---|
| `kernel-qualification` | #6 at `6297e7d` | `46836980256` | **completed / failure** (pre-existing, same two steps) |
| `ci` | #123 at `6297e7d` | `46836980191` | in progress at last reading; verdict below |

Quota note, because it constrains what could be read: the unauthenticated REST core allowance is
60 requests per hour per source address and was exhausted while watching the first run
(`HTTP Error 403: rate limit exceeded`, `/rate_limit` reporting `remaining 0`). The watcher was
allowed to stop on its own rather than retried in a loop, and the remaining reads were deferred to
the quota reset. No credential was sought for the API: the operator-supplied SSH agent authenticates
`git`, not REST, and credential reconnaissance is out of scope.

## Reading the pipeline without a token, and the second oracle defect

The REST allowance stayed exhausted, so the run and job **pages** were read instead — they carry the
step records as markup (`<check-step data-name="…" data-number="…" data-conclusion="…">`), which is
terminal information obtained without a credential and without inventing anything. Step-level
conclusions for the libblkid matrix of ci #123 at `6297e7d…`, identical on both architectures
(jobs `143307747435`, `143307747991`):

| Step | Conclusion |
|---|---|
| 5 Record the native contract before the build dependency | success |
| 6 Install the build dependency and the fixture producers | success |
| 7 Record the native contract after the build dependency | **success — the correction works** |
| 8 Resolve pinned dependencies | success |
| 9 Type-check the build without the library | **failure** |
| 10 Compile the boundary against the target header | skipped |
| 11 Verify the linkage of the produced artefact | skipped |
| 12 Allocate the invocation-owned device for the member-format rows | skipped |
| 13 Run the native libblkid witnesses | skipped |
| 14 Release the invocation-owned device | success |
| 15 Prove that mandatory mode refuses a build without the library | skipped |

The uploaded contract evidence grew from 917/918 bytes to **3.97 KB** on both architectures
(`libblkid-qualification-amd64` `sha256:2f172a9a9d68aada1bdfe054dee43846b8c666d5e47e404e8df739af33a4a2d2`,
`libblkid-qualification-arm64` `sha256:6a12b5ae1a608eee9e5c5ba3bfffd28f723daf5ce3e008cf192f1440a70b3188`)
— the symbol read-backs and the contract records are now being produced. Digests are integrity
records of the uploaded bytes, not provenance claims.

Step 9's failure was then reproduced on the workstation rather than guessed at. Its script runs
`nim check` on `tests/unit/all_unit_tests.nim` with **no** define and fails on any `Error:` line:

```
without -d:ironkeeperTestSeams : exit 1, 81 Error: lines
    Error: undeclared identifier: 'simulateCaptureFailure'   (tests/unit/storage_coverage_tests.nim:28,298,300 …)
with    -d:ironkeeperTestSeams : exit 0, 0 Error: lines, SuccessX
```

So the step conflated two absences: the unit suite needs the **test seams** to compile at all, and
what that step is supposed to withhold is the **library**. A check that cannot compile is not the
library-absent build of anything. The correction (`519cb65`) adds `-d:ironkeeperTestSeams` while
still omitting `ironkeeperBlkid`, and prints the define set into the log so the path being qualified
is auditable. Nothing was weakened: the `Error:` assertion, the later `-d:ironkeeperBlkid` compile,
the `ldd` linkage read-back and the zero-count assertion on `blkid_do_wipe`/`blkid_wipe_all` remain.


## The run at `519cb65` — both oracle fixes confirmed, the witnesses themselves fail

Pushing `519cb65` started two runs, read to their terminal conclusions from the public run and job
pages (the API allowance was still exhausted at that moment):

* `ci` run **`46838309916`** — six jobs: `143312155151`, `143312155418`, `143312155584`,
  `143312155619`, `143312155642`, `143312155650`.
* `kernel-qualification` run **`46838309901`** — two jobs: `143312155250`, `143312155720`.

`libblkid-qualification` matrix, step-level conclusions (amd64 job `143312155418`, arm64 job
`143312155619`, identical):

| Step | Conclusion |
|---|---|
| 5 Record the native contract before the build dependency | success |
| 6 Install the build dependency and the fixture producers | success |
| 7 Record the native contract after the build dependency | success |
| 8 Resolve pinned dependencies | success |
| 9 Type-check the build without the library | **success — the second correction works** |
| 10 Compile the boundary against the target header | success |
| 11 Verify the linkage of the produced artefact | success |
| 12 Allocate the invocation-owned device for the member-format rows | success |
| 13 Run the native libblkid witnesses | **failure — `Process completed with exit code 1`** |
| 14 Release the invocation-owned device | failure |
| 15 Prove that mandatory mode refuses a build without the library | skipped |
| 16 Record the qualification in the job summary | success |
| 17 Upload the qualification evidence | success |

The other four `ci` jobs at this commit — secret scan, validator qualification, and `build and test`
on `ubuntu-24.04` and `ubuntu-24.04-arm` — reported no failing step. The run conclusion is still
failure, entirely because of the libblkid job.

`kernel-qualification`, both architectures (jobs `143312155250`, `143312155720`, identical):

| Step | Conclusion |
|---|---|
| 6 Allocate the invocation-owned block device | success |
| 7 Verify the allocation identity | success |
| 8 Record the independent expectations of the fixture | success |
| 9 Run the native device-handle witnesses | **failure** |
| 10 Prove that the mandatory qualification refuses an absent fixture | skipped |
| 11 Clean up the invocation-owned block device | failure |
| 12 Collect diagnostics | success |

What this separates, honestly:

* The two **CI oracle** corrections did what they were meant to. The symbol-contract step and the
  library-absent type-check step now pass, the boundary compiles against the runner's real
  `<blkid/blkid.h>`, the produced artefact's linkage read-back passes, and the invocation-owned loop
  association is allocated successfully — all on both architectures. That converts `W3A`
  (dependency and native contract) and the linkage half of `W3` from "stated" to "observed natively".
* The **witness execution** steps fail on both workflows. Nothing in this session establishes *why*:
  the step body is not in the public page markup, the only annotation exposed is
  `Process completed with exit code 1`, log endpoints return an auth redirect, and the uploaded
  evidence artefacts need an authenticated download. The failures are therefore recorded as native
  qualification failures, and the gates were not weakened to move them.
* Both workflows share a suspicious shape — allocation and identity succeed, the witness step exits
  1, and the following owned-cleanup step reports failure. That is a concrete, cheap question for
  the next visit with a token: whether the cleanup step's failure is a teardown defect (its own
  oracle, or an unset state variable after the witness step died) rather than a leftover
  association. `W4`'s cleanup oracle was corrected locally at `9127991` and has never been observed
  passing natively.
* `Prove that mandatory mode refuses a build without the library` and
  `Prove that the mandatory qualification refuses an absent fixture` are **skipped** in every failing
  run, so the mandatory-mode refusal witnesses remain unexecuted in CI even though they pass locally
  (the local witness for mandatory libblkid refusal, and `gate_requalification_decision.sh` exit 0,
  are documented separately and are not substitutes).

## Differential across the published commits

| Subject | `ci` | `kernel-qualification` |
|---|---|---|
| `main` / ENTRY_HEAD `981b5c7` | (no libblkid job existed yet) | run `46614039997` — failure |
| `10db553` (branch, W1–W4 source) | #122 `46835339330` — amd64 build-test **success**, arm64 build-test success, secret scan success, validator qualification success, libblkid both arches failure at step 7 | #5 `46835339410` — failure both arches |
| `6297e7d` (symbol oracle fix) | #123 `46836980191` — libblkid both arches failure at step 9, steps 5–8 success | #6 `46836980256` — failure both arches |
| `519cb65` (type-check oracle fix) | #124 `46838309916` — four jobs success, libblkid both arches failure at step 13 | #7 `46838309901` — failure both arches |

The branch fixed the native `build and test` failure that ENTRY_HEAD had (`820c7b8`, recorded in
`w4-native-ci-published-run.md` above), and it did not introduce the kernel-qualification failure,
which is present at `main`. Both native gaps remain open, and `W3`/`W3-native` stay open until the
libblkid witness rows and the device-handle witness rows pass on the authorized runners.


## The evidence-only push `0a203e2` — the same failures, which is itself information

Pushing the evidence commit `0a203e2` (documentation only — no source, test or gate file changed)
started `ci` run **`46841873350`** and `kernel-qualification` run **`46841873358`**. Reading their
job pages gives step conclusions identical to `519cb65`:

* `ci` `46841873350`, libblkid matrix jobs `143324279371` and `143324279958` — steps 1–12 success,
  step 13 `Run the native libblkid witnesses` **failure**, step 14 `Release the invocation-owned
  device` **failure**, step 15 skipped. The other job pages read from this run
  (`143324279716`, `143324279821`) reported no failing step.
* `kernel-qualification` `46841873358`, jobs `143324278538` and `143324279485` — step 9
  `Run the native device-handle witnesses` **failure**, step 10 skipped, step 11 owned-device cleanup
  **failure**, all other steps success.

Because the subject difference between `519cb65` and `0a203e2` is documentation only, the two
identical failures are a **reproducibility** observation rather than a new one: the witness-step
failures are stable across pushes and do not depend on the source edit that was in flight. At the
moment this run was read, the `ci` run page still reported `currently running` for the
`build and test` matrix nodes, so the *run-level* conclusion of `46841873350` was not yet terminal;
the job-level libblkid conclusions above are terminal, and the run-level conclusion is recorded as
in progress rather than inferred.


## Terminal conclusion of `46841873350` and the fourth repetition at `3159e42`

`ci` run `46841873350` reached a terminal conclusion on the later reading: the run page reports
`completed successfully` for the non-libblkid jobs and `failed` overall, matching the job-level
reading above. No conclusion was carried forward from the earlier in-progress snapshot.

Pushing `3159e42` (again documentation only) started `ci` run **`46843896673`** and
`kernel-qualification` run **`46843896812`**, read at job level:

* `46843896673`: libblkid jobs `143331160991` (amd64) and `143331161537` (arm64) fail identically —
  steps 1–12 success, step 13 `Run the native libblkid witnesses` failure, step 14 release failure,
  step 15 skipped; jobs `143331161405` and `143331161548` reported no failing step. The run page still
  showed `currently running` for remaining nodes at reading time, so its run-level conclusion is not
  claimed here.
* `46843896812`: terminal, both jobs (`143331161292`, `143331161741`) failing at step 9 with step 10
  skipped and step 11 cleanup failing — the same shape as at `981b5c7`, `10db553`, `6297e7d` and
  `519cb65`.

Four pushes, two architectures, identical failures. The libblkid witness failure and the kernel
device-handle witness failure are therefore stable and reproducible, and neither is an artifact of the
source edits: the last two subjects changed only `.github/workflows/ci.yml` and documentation. What
remains unknown is the *cause*, which needs the step bodies — that is the single blocking prerequisite
for the next ACT, and it needs a credential this session did not have.

