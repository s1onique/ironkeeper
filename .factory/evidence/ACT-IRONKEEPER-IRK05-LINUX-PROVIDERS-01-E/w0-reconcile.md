# W0 — reconciliation and the corrected mutation accounting

Recorded: 2026-12-11T04:48:30Z

## Repository state

At **entry** (before any change of this ACT) the worktree was clean and the
HEAD was the entry subject. The values below are the entry state; the current
tip of the ACT branch is listed separately.

```
entry HEAD:      5b76462d6ae7fc555ff402c1123cd7859d784231
expected ENTRY_HEAD: 5b76462d6ae7fc555ff402c1123cd7859d784231
entry worktree:  clean (git status --porcelain printed nothing)
branch:          act/ironkeeper-device-ownership-safety-01
upstream:        origin/act/ironkeeper-device-ownership-safety-01
upstream sha at entry: 5b76462d6ae7fc555ff402c1123cd7859d784231
main:            5b76462d6ae7fc555ff402c1123cd7859d784231
origin/main:     5b76462d6ae7fc555ff402c1123cd7859d784231
```

`main` and `origin/main` are both at the ENTRY_HEAD sha: this ACT did not
advance main.

> **Note on how this file was produced.** The block above is stated from the
> entry observation, not regenerated mechanically. A first mechanical capture
> recorded the worktree as dirty and the HEAD as a later commit, because the
> capture ran *after* this ACT's implementation commits and while this very
> file was untracked. That output was wrong about the entry state and has been
> replaced rather than kept: an entry condition recorded after the fact is not
> the entry condition.


## Existing CI runs for the published subject 5b76462

Inspected through the authenticated GitHub CLI (`gh run list --commit`,
`gh run view --json jobs`); `git fetch` itself is refused on this host with
`Permission denied (publickey)`.

```
workflow              run id        conclusion
ci                    48708107242   failure
kernel-qualification  48708107323   failure
ci                    47968448101   failure
kernel-qualification  47968448442   failure
```

Job outcomes observed on run 48708107242: secret scan success,
validator qualification success, build and test (amd64) failure, build and
test (arm64) failure, libblkid provider (amd64) failure, libblkid provider
(arm64) failure. On 48708107323 both kernel device-handle ABI jobs failed.
**No successful qualification exists for the published subject**, and none
of these is reported as one. No additional qualification was launched: no
successful gate was repeated to regenerate evidence.

## The corrected mutation accounting

Read from the preserved terminal log
`.factory/evidence/ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-D/gates/storage-non-vacuity-terminal-run.log`,
whose sha256 is
`144ac25abe234ec59bb95fd82e4ba9df5ae275e1accf28a071ef4fa86f08a1c7`.
The file was read, **not modified**: no portion of the predecessor evidence
was altered.

| Quantity | Count |
| --- | --- |
| Successful mutation discriminators | **40** |
| Failed integration mutation discriminators | **3** (`acquisition-separation`, `scope-coverage`, `production-seam`) |
| Successful restoration checks | **2** (`restored-binaries`, `restored-implementation`) |
| Successful primary-tree isolation checks | **2** (`primary-tree-unchanged-before`, `primary-tree-unchanged-after`) |
| **Overall terminal verdict** | **FAIL** |

The arithmetic reconciles exactly: the terminal log contains 44 `gate: ok`
lines = 40 mutation discriminators + 2 restoration checks + 2 primary-tree
checks, and 4 `gate: FAIL` lines = the 3 failed integration discriminators
plus the terminal summary line. The gate script itself declares exactly 40
`expect_unit_failure` label invocations and 3
`expect_integration_failure` label invocations.

The predecessor exit receipt (`...-D/exit-receipt-D.md`) had stated 44
mutations and 43 discriminators; that count is superseded by the reading
above.

## The three failures, as observed

Each of the three failed integration discriminators reported
`FAIL <suite> (1 of 1 checks failed)` with the single check
`expected the binary under test exists` for the path
`<disposable tree>/source/build/ironkeeper` or
`.../source/build/ironkeeper-testing`. That is an executable-location
defect, not the behaviour the mutation was meant to weaken, and it is what
W1 repairs.
