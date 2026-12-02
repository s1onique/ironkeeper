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
