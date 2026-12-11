# W3 — Complete storage non-vacuity inventory verdict

## Verdict

**NOT PASSED. Not executed.** The complete inventory has no PASS at any subject
of this ACT, and the targeted selection of the predecessor is not substituted
for it.

| Question | Answer |
|---|---|
| Is there a complete-inventory PASS at the corrected subject `8582223`? | **No** |
| Is there a complete-inventory PASS at the entry subject `4e2214acd`? | **No** — the standing verdict is a targeted selection (37 phases skipped) |
| Was the complete inventory attempted? | Yes, twice, locally; both attempts are recorded |
| Why did it not run? | Environment failure: the gate refuses to execute its first phase here (`nice(5) failed: operation not permitted`), and no native Linux runner is reachable |
| Is any phase reported as PASS? | **None.** No phase ran, so no phase is claimed |

## The gate, and what "complete" means

`tools/gate_storage_non_vacuity.sh` reverses one critical check per phase in a
**disposable copy** of the source tree, requires the corresponding witness to
fail, restores the copy, and re-runs the suite at the end. `IRK_NONVACUITY_PHASES`
selects phases; an **unset** value runs the entire inventory. A selection naming
an unknown phase fails the gate, so a typo cannot silently reduce the campaign.

The complete inventory is therefore a full-inventory verdict only when the
selection is empty. The predecessor ran a selection (its own receipt says
*"This is a targeted PASS, not a complete-inventory PASS. Thirty-seven phases
were skipped by the selection."*), so its verdict does not carry.

## The two attempts

Full transcript: `w3-inventory-attempt.log`.

| Attempt | Change from the previous attempt | Outcome |
|---|---|---|
| 1 | run against the working tree | `primary-tree-unchanged-before` refusal, because the tree carried this ACT's own uncommitted changes (the gate is right to refuse: it will not certify a tree it cannot identify). `GATE_EXIT=1` |
| 2 | after committing `8582223` so the tree is clean, and with `GATE_LOG_DIR` created | `gate: ok primary-tree-unchanged-before`, then the run stops at the first phase (`identity-conflict`) with `GATE_EXIT=1` and no phase output |

Attempt 2 is the decisive one: the tree identity was fixed, and the run still
cannot reach a phase. The environment refusal visible in the same session is
`nice(5) failed: operation not permitted` — the sandbox does not permit the
scheduling-precedence change the gate performs when it builds a mutated copy.

Two substantially different remediation attempts were made, which is the ACT's
bound. Further attempts would be repeated polling of a refused environment
operation, not evidence collection.

## What is preserved, and what is explicitly not claimed

* **Preserved:** the gate itself is unchanged by this ACT. Its disposable-copy
  discipline, its primary-tree guard, its witness-phrase requirement and its
  selection assertion are all intact, and no phase was removed or weakened.
* **Preserved:** `tools/native_compile_step.sh` (W2) does not touch the gate, the
  mutation inventory or the suites.
* **Not claimed:** any inventory PASS, any per-phase PASS, and any inference
  from the predecessor's targeted run.
* **Still owed:** the complete inventory on a native Linux runner (amd64 and
  arm64), which is the same authority every other mandatory native row in
  `w3-native-ci-matrix.md` requires. It is blocked by the same push refusal, so
  it is one obligation, not two.

## Why this is not treated as a product defect

The refusal is environmental: a sandbox policy on process scheduling, in a
script this ACT did not modify, on a host that is not one of the qualified
execution environments. Recording it as a defect in the implementation would
misattribute an environment failure — and recording it as a PASS would be
exactly the substitution the ACT forbids.
