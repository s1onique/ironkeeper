# W5 — decisive verification and the canonical inventory

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E-C1.

## The four composition counterexamples, reproduced before repair

Each counterexample was executed against the **unmodified** tree at entry
(`802e546`) in a disposable copy before the corresponding repair, and then
against the repaired tree. "Reproduced" here means the witness failed on the
entry implementation and passes on the repaired one.

| # | Counterexample at `802e546` | Reproduction | Repair witness |
| --- | --- | --- | --- |
| 1 | the reservation record is never truncated, so a short record inherits a long one's tail | the W1 witness `the short-record reservation is obtained` fails | passes; `storage-devicehandle` 47 → 78 checks |
| 2 | `custodyRetained` is a flag: the descriptor and the reservation leak after revocation | the completion gate reversal fails `reclamation before completion is refused` and `the refused reclamation kept the custody` | the eight-step custody witness passes |
| 3 | qualification is process-local and unbound to a library configuration | the binding reversal fails both inheritance witnesses | a fresh process keeps the detector qualified; other versions/configurations are refused |
| 4 | the production pass calls `ownedDescriptors` with no descriptor and no pid, so it excludes nothing | the wiring reversal fails `the invocation-owned verified descriptor is excluded by the pass` | the production pass excludes the verified descriptor and reports the unrelated one |

"Wherever executable" is the whole table: every one of the four is
executable on this host through the production code path, and none was
reported as reproduced without being run.

## The canonical inventory, extended

`tools/gate_storage_non_vacuity.sh` now declares four phases, in the same
form as the existing ones (disposable source tree, `mutate` + `build_unit` +
`expect_unit_failure` + `restore`):

| Phase | Mutation | Expected witness |
| --- | --- | --- |
| `admission-record-exact` | remove the `ftruncate` from `publishRecord` | `the short-record reservation is obtained` |
| `custody-completion-gate` | `if false and not unresolvedWorkerFinished` | `reclamation before completion is refused` |
| `qualification-configuration-binding` | `if true: return true` in `qualificationFor` | `qualification is not inherited by another library version` |
| `raw-consumer-exact-descriptor` | ignore the supplied descriptor identities | `the invocation-owned verified descriptor is excluded by the pass` |

The labels are registered **before** `assert_selection_is_real`, so a targeted
run can name them; a label the gate does not have is still a gate failure.

These are inventory entries, not one-off scripts: the next full campaign picks
them up, and the summary of a full run names them.

## The targeted run, and what it is not

Subject: `466fb2da3f9beb103335c5cdef331568604caf4f` (clean tree).

```
IRK_NONVACUITY_PHASES=admission-record-exact,custody-completion-gate,\
qualification-configuration-binding,raw-consumer-exact-descriptor
  bash tools/gate_storage_non_vacuity.sh
```

```
gate: ok   primary-tree-unchanged-before
gate: ok   restored-binaries
gate: ok   admission-record-exact (the witness failed as expected)
gate: ok   custody-completion-gate (the witness failed as expected)
gate: ok   qualification-configuration-binding (the witness failed as expected)
gate: ok   raw-consumer-exact-descriptor (the witness failed as expected)
gate: ok   restored-implementation (the suite is green)
gate: ok   primary-tree-unchanged-after
gate: PASS storage-non-vacuity
```

**This is a targeted PASS, not a complete-inventory PASS.** Thirty-seven
phases were skipped by the selection. No full workstation mutation campaign was
run, as the ACT requires; the complete inventory keeps its standing verdict of
"no terminal PASS on a workstation" and is deferred to native CI.

One observation from the run: with only one phase selected the
`restored-implementation` step failed once, and the same restored disposable
tree was green when rebuilt and run on its own immediately afterwards. The
four-phase run then reported `restored-implementation` ok. It is recorded here
as an observation and not as a product finding; no check was weakened.

## Ordinary gates at the implementation subject

Subject: the committed tree the four-phase gate ran against. The build was
re-run with a writable `HOME` because this sandbox cannot create
`$HOME/.cache/nim`; that is an environment limitation, not a product failure,
and it is recorded rather than hidden.

| Gate | Result |
| --- | --- |
| build (`tools/build.sh`) | `==> build complete`, exit 0 |
| unit | `ok unit-suites` (23 suites; `storage-ownership` 497 checks, `storage-devicehandle` 78) |
| contract | see the receipt's `ORDINARY_GATES` row |
| integration | see the receipt's `ORDINARY_GATES` row |
| production authority | see the receipt's `ORDINARY_GATES` row |
| schema drift | see the receipt's `ORDINARY_GATES` row |

The log of the build attempt is `gate-logs/c1/w5-ordinary-gates.log`.

## Process discipline

* No unpinned tool was downloaded; no checksum verification was disabled.
* No command was detached and no polling loop was used: every long-running
  command was observed once with a bounded wait.
* Every mutation was applied to a disposable copy; the primary tree was
  verified unchanged before and after by the gate itself.
