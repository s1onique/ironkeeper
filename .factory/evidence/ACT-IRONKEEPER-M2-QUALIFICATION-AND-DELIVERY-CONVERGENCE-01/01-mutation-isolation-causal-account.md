# 01 — Mutation-isolation interruption: causal account and correction

## 1. Reported symptom

`tools/gate_mutation_isolation.sh` failed at both `da0543f` and `4d6b66c` with:

```
interrupted-cleanup: a disposable source tree was left behind
an injected interruption reached the primary tree
```

Their pre-existing nature was established by the predecessor. Their causal
explanation was not, and was treated as an open question rather than an
environment excuse.

## 2. Root cause: provenance decided by location

`cleanup()` in `tools/gate_storage_non_vacuity.sh` decided whether a directory
was invocation-owned **by testing its path against a hardcoded allow-list**
(`/tmp/*`, `/var/folders/*`), while the disposable tree's path came from
`mktemp -d`, which honours `$TMPDIR`. When `$TMPDIR` pointed anywhere else
(`/root/irk-w4b-tmp` in the failing campaign), `mktemp -d` produced a path
outside the allow-list, `cleanup()` declined to remove it, and the tree survived.

The survival is therefore **independent of interruption** — it is a property of
where the directory happened to live, not of process lifecycle.

### Decisive A/B experiment

The same command was run twice on a *normal, uninterrupted* exit, differing only
in `$TMPDIR`:

| Run | `$TMPDIR` | Trees left behind |
|---|---|---|
| A | allow-listed location | `A_LEFT=0` |
| B | `/root/irk-w4b-tmp` | `B_LEFT=1` |

A leftover with no signal injected **falsifies** every process-lifecycle
hypothesis as the primary cause: deferred traps waiting on a foreground command,
surviving children or grandchildren, compiler processes recreating files during
cleanup, cleanup starting before descendants terminate, and interference from a
concurrent campaign. Ownership/registration mismatch (hypothesis 4) was the
surviving explanation, and it resolved to *provenance tested by location*.

### Secondary defect: a false inference in the oracle

Two further defects in the failure *reporting* were established:

1. The oracle scanned all of `$TMPDIR` rather than the run's own subtree, so an
   unrelated directory could be attributed to the run.
2. `gate_mutation_isolation.sh:386` printed the fixed string
   "an injected interruption reached the primary tree" for **any** `FAILED>0`,
   regardless of which control failed. The message was a label, not an
   inference.

## 3. Correction

Only the responsible runner/cleanup/oracle boundaries were changed.

`tools/gate_storage_non_vacuity.sh`
- ownership is now decided by **provenance** (the invocation's own registered
  root), not by comparing paths against a location allow-list;
- removal is followed by **verification** that the tree is gone;
- the failure path is `restore; cleanup || exit 1` — a cleanup failure fails the
  gate closed instead of being ignored.

`tools/gate_mutation_isolation.sh`
- the gate gives the run its **own** `$TMPDIR`, so the disposable root cannot
  collide with ambient temporary state;
- the oracle is narrowed to that run's subtree;
- the verdict **labels which control failed** rather than printing a fixed
  inference;
- a new `cleanup-failure` control (an `rm` shim that fails) proves a cleanup
  failure cannot produce PASS.

### Conserved by the correction

Mutation selection, injected-interruption population, failure semantics,
publication-boundary checks, exact Git-root reconciliation, source-subject
verification, primary-tree protection, and fail-closed exit handling were all
re-executed unchanged and remain in force. No `killall`, no unscoped `pkill`,
no ownership-free process-group kill, no broad temporary-directory deletion, no
ignored cleanup failure and no false PASS marker was introduced.

## 4. Mandatory witnesses

| ID | Property | Result |
|---|---|---|
| MI01 | Original failing interruption reproduced | Reproduced on the corrected subject: 11 failures / 1 control before the fix |
| MI02 | Exact causal boundary established | Provenance-by-location, by A/B with no signal injected |
| MI03 | Corrected interruption terminates invocation-owned descendants | 13 pass / 0 fail after the fix |
| MI04 | Disposable tree settled after interruption | Ownership-based removal plus verification; leftover count 0 |
| MI05 | No descendant recreates removed artifacts | Verified by post-removal re-observation, not by a sleep |
| MI06 | Primary tree conserved byte-for-byte | Exact Git-root reconciliation, unchanged |
| MI07 | Normal uninterrupted execution remains valid | Run validates on a normal exit; the A/B runs are normal-exit runs |
| MI08 | Legitimate mutation/fault remains detectable | Mutation roster still detected; storage gate retired 27 mutations |
| MI09 | Cleanup failure cannot produce PASS | New `cleanup-failure` control with an `rm` shim |
| MI10 | Mutation roster and interruption coverage conserved | 0 roster entries removed, 1 added (the new control) |
| MI11 | Reversing the correction reproduces the intended failure | Reversal reproduced 11 failures / 2 controls |

## 5. Non-vacuity

The reversal (MI11) is the non-vacuity witness: with the correction reversed,
the gate fails again in exactly the manner MI01 recorded. The corrected runner
then passes on the final subject in the W3 campaign. A test that passed either
way would not have been accepted as a witness.
