# F01 — mutation-runner repository representations (MR01–MR08)

Subject: `da0543ff32ea161c8d5636c91826dbd7c9fd3e80`.
Files under test: `tools/gate_mutation_isolation.sh`,
`tools/mutation_publication_probe.sh`.

## The defect

Both tools decided repository identity with a directory test:

```
tools/gate_mutation_isolation.sh:46   [ ! -d "$REPO_ROOT/.git" ]
tools/mutation_publication_probe.sh:88  [ ! -d "$REPO/.git" ]
```

A linked worktree stores `.git` as a **file**, so both refused a perfectly normal
checkout. Git is the authority here, not the filesystem shape of a metadata
entry, so both now ask Git:

- `git -C <root> rev-parse --show-toplevel` for repository identity;
- `git -C <root> rev-parse --verify 'HEAD^{commit}'` for a resolvable subject.

Each script's existing message and `exit 1` were preserved, and the already
correct `--repo "$REPO_ROOT"` propagation into the probe was left untouched.

`mutation_publication_probe.sh` additionally gained the MR07 check: when
`IRK_SOURCE_COMMIT` is supplied, the actual `git rev-parse HEAD` must equal it,
or the probe refuses. The check applies only when a subject is named, which is
what keeps MR08 usable from a metadata-free sandbox.

## Observed results

Every case was driven through the **actual script** against real repositories
created under `/tmp/w3`. No `.git` layout was emulated with empty files or
directories.

| ID | Representation | Observed |
|---|---|---|
| MR01 | ordinary clone, attached HEAD | guard passed; banner and pristine source digest `2e4cb93b…` printed |
| MR02 | real linked worktree (`git worktree add`; `.git` a FILE) | guard passed, campaign began |
| MR03 | detached HEAD | guard passed |
| MR04 | source archive, no Git metadata | refused: "no git repository to take the sources from" |
| MR05 | unborn HEAD (`git init`, no commit) | refused — the old `[ -d .git ]` test would have accepted it |
| MR06 | enclosing non-repository directory | refused |
| MR07a | `IRK_SOURCE_COMMIT` = actual HEAD `88ce2ad7…` | guard passed |
| MR07b | `IRK_SOURCE_COMMIT` = `0000…0000` | refused, naming both the actual and the requested subject |
| MR08 | metadata-free sandbox, correct authority named | accepted; sandbox runner path reported |

## Non-vacuity

A disposable copy of the probe was produced by substituting **only** the new
guard with the original `[ ! -d "$REPO/.git" ]` test, with an assertion that the
exact new text was present before replacing it. Run against the same real linked
worktree, that copy **FAILED** MR02 with "no git repository to take the sources
from".

The correction is therefore the cause of MR02's acceptance, and the witness is
not vacuous. The production scripts were never left in the reversed state.

`bash -n` passes for both scripts, and a grep for the directory test returns no
residual hit. Only the two guards and the new MR07 block were added: mutation
selection, the four publication-boundary probe conditions, interruption cleanup
and exit-code handling were neither modified nor reduced, and no synthetic PASS
marker or waived exit code was introduced.

## NOT EXECUTED

The full `gate_mutation_isolation.sh` campaign — the four publication-boundary
conditions and interruption-cleanup checks running end to end — was not executed
in this session, because it requires the pinned Nim 2.4.2 test-seam build on
`root@192.168.50.201`. W3.3 explicitly defers that expensive sweep; it remains
owed by W5 as part of the eight-gate matrix at the frozen subject. This record
does **not** claim the gate itself is green.

## Reconciliation at continuation-03 (W0.2)

The guard rows were re-executed at the entry subject `da0543ff` against real
disposable Git repositories created under `/tmp/w3/mr`, through the actual
`tools/mutation_publication_probe.sh`. Only the rows the harness reaches without
the pinned toolchain were re-run; the rest keep the status above.

| ID | Representation built here | Observed at continuation-03 |
|---|---|---|
| MR02 | real linked worktree (`git worktree add`) | guard passed; the campaign then stopped at the archive step because the disposable fixture carries no `tools/gate_storage_non_vacuity.sh`. **The guard is what this row asserts, and the guard accepted the linked worktree.** The fixture's missing runner is a fixture limitation, not a guard failure, and is not reported as a pass of the campaign. |
| MR05 | unborn HEAD (`git init`, no commit) | refused: "no git repository to take the sources from" |
| MR06 | enclosing non-repository directory | refused: "no git repository to take the sources from" |
| MR07b | `IRK_SOURCE_COMMIT` = `0000…0000` vs actual `8f7f2fec…` | refused, naming both the actual and the requested subject |
| MR01/MR03/MR04/MR07a/MR08 | not re-run | unchanged from the record above |

`bash -n` passes for both scripts, and a grep for the old
`[ ! -d "$REPO/.git" ]` directory test returns no residual hit at `da0543ff`.
The full campaign remains owed by W4/W5 at the frozen subject.

**MR09–MR12 are new in this ACT (F16).** The rows above establish that Git is
asked about repository identity; they do **not** establish that the discovered
top level is the *explicitly requested* root. `git rev-parse --show-toplevel`
succeeds for any enclosing repository, so an explicit nested directory inside a
valid enclosing repository currently resolves upward and is accepted. That gap
is F16 and is carried into W1.
