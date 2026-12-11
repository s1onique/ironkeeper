# W0 — Reconcile authority and outstanding evidence

ACT: `ACT-IRONKEEPER-IRK05-NATIVE-QUALIFICATION-RECOVERY-01`
Predecessor: `ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E-C1`
(`PARTIAL_OWNERSHIP_SAFETY`)
Observation time: 2026-12-11 (local workstation clock; GitHub REST times below
are authoritative UTC and are quoted verbatim).

## 1. Repository and branch identity

| Fact | Observed value |
|---|---|
| `git rev-parse --show-toplevel` | `/Volumes/UserData/Users/chistyakov/Projects/SPbNIX/ironkeeper` |
| `git rev-parse --abbrev-ref HEAD` | `act/ironkeeper-device-ownership-safety-01` |
| Tracking | `origin/act/ironkeeper-device-ownership-safety-01` |
| `git status --porcelain` | empty — clean index and working tree, no untracked files |
| `origin` fetch URL | `git@github.com:s1onique/ironkeeper.git` |
| `origin` push URL | `git@github.com:s1onique/ironkeeper.git` |
| Local `main` | `802e546` (`ahead 9` of `origin/main`) |

Authority reconciles with the entry block of the ACT: the named repository and
the named branch are the ones checked out, and the tree is clean. No mutation
was performed before this reconciliation.

## 2. Local HEAD and remote HEAD

* Local HEAD: `4e2214acd1c38f12e1da204548754409f8cf463e` — equal to the
  "latest observed digest HEAD" in the entry authority.
* Remote HEAD by `git ls-remote`: **UNAVAILABLE**. Exact failure:

  ```text
  Load key "/Users/chistyakov/.ssh/id_rsa": Operation not permitted
  Load key "/Users/chistyakov/.ssh/id_ed25519": Operation not permitted
  git@github.com: Permission denied (publickey).
  fatal: Could not read remote repository.
  ```

  The sandbox refuses to read the SSH key material; that is a sandbox
  restriction and was **not** bypassed.
* `gh auth status`: `X Failed to log in to github.com account alexclear
  (default)` / `The token in default is invalid.` — no authenticated GitHub
  path.
* Remote HEAD by the public GitHub REST API (the repository is public,
  `"private": false`, so this read needs no credential): **AVAILABLE**. The
  workflow runs listed in §3 carry
  `"head_branch": "act/ironkeeper-device-ownership-safety-01"` and
  `"head_sha": "4e2214acd…"` for the newest pair, so the remote branch does
  contain `4e2214acd`. Remote and local branch tips agree.

**Consequence recorded once, not retried:** the push path is unavailable
(`publickey` refusal + invalid API token). W0 does not spend further rounds on
the same refused credential operation.

## 3. Commit relationship

`git log --oneline` and `git merge-base --is-ancestor`:

```text
802e546 (main tip)  evidence(irk05-e): record the W0 reconciliation and the corrected mutation accounting
  └─ f0f27a4        fix(irk05-e-c1): close the four production composition gaps
     └─ c783e5e     evidence(irk05-e-c1): record W0-W4 and the new mutation discriminators
        └─ 2cbbb34  tools(irk05-e-c1): register the four new non-vacuity phases before selection
           └─ 466fb2d  tools(irk05-e-c1): name the witness that catches the record mutation
              └─ c908fe6  evidence(irk05-e-c1): record the counterexample reproductions and the targeted gate PASS
                 └─ 6fc86fa  board(irk05-e-c1): record the composition closure and the native qualification hand-off
                    └─ 4e2214acd  evidence(...): record the terminal native failures at the published subject  (HEAD)
```

Verified predicates:

* `802e546` is an ancestor of `c908fe6` — true. It is the local `main` tip and
  the base the ACT branch was cut from.
* `f0f27a4` is an ancestor of `c908fe6` — true. This is the implementation
  correction commit of the predecessor.
* `466fb2d` is an ancestor of `4e2214acd` — true.
* `c908fe6` is an ancestor of `4e2214acd` — true.
* `git rev-list --count 802e546..HEAD` = 7.

`c908fe6` is the **published implementation subject**. The two documentation
commits after it (`6fc86fa` board, `4e2214acd` evidence) are the two commits the
ACT orders preserved; they remain in place and untouched.

## 4. Predecessor CI jobs — per-job verdict matrix

Read from the public GitHub REST API (`/actions/runs/{id}/jobs`), quoted as
observed.

### Workflow `48723729610` — `kernel-qualification`, `head_sha c908fe6`

Run `status: completed`, `conclusion: failure`, `run_attempt: 1`.

| Job ID | Name | Status | Conclusion |
|---|---|---|---|
| `149776094452` | kernel device-handle ABI (amd64) | completed | **failure** |
| `149776094071` | kernel device-handle ABI (arm64) | completed | **failure** |

### Workflow `48723729599` — `ci`, `head_sha c908fe6`

Run `status: in_progress`, `conclusion: null` → **nonterminal** as observed.

| Job ID | Name | Status | Conclusion |
|---|---|---|---|
| `149776094429` | secret scan | completed | success |
| `149776094423` | validator qualification | completed | success |
| `149776094343` | libblkid provider (amd64) | completed | **failure** |
| `149776094033` | libblkid provider (arm64) | completed | **failure** |
| `149776094403` | build and test (amd64) | **in_progress** | none |
| `149776094377` | build and test (arm64) | **in_progress** | none |

### Workflow `48724478241` — `kernel-qualification`, `head_sha 4e2214acd`

Run `status: completed`, `conclusion: failure` — the documentation-only commit
reproduces the same kernel failure, so the failure is not specific to the
`c908fe6` tree and is not a documentation artefact.

| Job ID | Name | Status | Conclusion |
|---|---|---|---|
| `149778551688` | kernel device-handle ABI (amd64) | completed | **failure** |
| `149778551255` | kernel device-handle ABI (arm64) | completed | **failure** |

### Workflow `48724478375` — `ci`, `head_sha 4e2214acd`

Run `status: in_progress`, `conclusion: null` → **nonterminal** as observed.

| Job ID | Name | Status | Conclusion |
|---|---|---|---|
| `149778552308` | secret scan | completed | success |
| `149778552387` | validator qualification | completed | success |
| `149778552216` | libblkid provider (amd64) | completed | **failure** |
| `149778552353` | libblkid provider (arm64) | completed | **failure** |
| `149778552399` | build and test (amd64) | **in_progress** | none |
| `149778551952` | build and test (arm64) | **in_progress** | none |

Predecessor verdict: **no mandatory native qualification job reached a passing
terminal state at the published subject.** The `build and test` jobs never
reached a terminal conclusion in either run and are recorded as nonterminal,
never as PASS.

### Diagnostics and artifacts

* Kernel compiler diagnostic: supplied independently by the reviewer
  (`src/ironkeeper/storage/safety/blkidapi.nim(775, 5) Error: undeclared
  identifier: 'c_known_format'`). Job **logs** under `/actions/runs/{id}/logs`
  are an authenticated endpoint; that read is refused for the reason §2
  records and was not retried.
* Artifacts, read from `/actions/runs/{id}/artifacts`:

  | Artifact ID | Name | Size | Expired |
  |---|---|---|---|
  | `16491281481` | `libblkid-qualification-amd64` | 3896 B | false |
  | `16491637567` | `libblkid-qualification-arm64` | 3898 B | false |

  `archive_download_url` is an authenticated endpoint; the download attempt and
  its outcome are recorded in §6. The kernel runs published **no** artifacts
  (`total_count: 0`), so no kernel log artifact exists to inspect.

## 5. Mutation inventory verdict at entry

* The gate is `tools/gate_storage_non_vacuity.sh`. It mutates a **disposable
  copy** of the source tree, reverses one critical check per phase, requires the
  corresponding witness to fail, restores, and re-runs the suite.
* `IRK_NONVACUITY_PHASES` selects phases; an unset value runs **every** phase.
  A selection that names an unknown phase fails the gate.
* The predecessor receipt
  (`.factory/evidence/ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E-C1/w5-verification.md`,
  section "The targeted run, and what it is not") states *"This is a targeted
  PASS, not a complete-inventory PASS. Thirty-seven phases were skipped by the
  selection."*

**Entry verdict: complete storage non-vacuity inventory NOT PASSED.** The
standing verdict is a targeted selection only. Under this ACT a targeted
selection may not be reported as an inventory PASS, and W3 owes a complete
(empty-selection) run.

## 6. Access failures preserved

| Operation | Outcome |
|---|---|
| `git ls-remote origin` | refused: `Permission denied (publickey)`; SSH key load `Operation not permitted` |
| `gh auth status` | invalid token for `alexclear` |
| `/actions/runs/{id}/logs` (job logs) | authenticated endpoint; not retrieved |
| artifact archive download | authenticated endpoint; recorded in `w0-artifact-access.log` |
| `main` | untouched, not advanced, not pushed |

These are recorded as **access failures**, not as product defects, and not as
evidence of anything about the implementation.

