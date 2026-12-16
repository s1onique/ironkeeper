# W6 — Qualification and closure convergence

ACT: ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01
EPIC: IRK-19 (M2)

## Identity

```text
ENTRY_HEAD=68219bd54dfa8f8932da7db7ae9242862236e5a7
ENTRY_TREE=3c14fff0cad049abfd5340a599372eb13bdfcca3
FINAL_IMPLEMENTATION_HEAD=91e69ec7ee386b90b8c4c25e4668bc7e88f37290
FINAL_IMPLEMENTATION_TREE=5759671a237b1deb2af575e293a242e8562ea46a
QUALIFICATION_SUBJECT=91e69ec7ee386b90b8c4c25e4668bc7e88f37290 (frozen; NATIVE GATES NOT EXECUTED)
EXECUTABLE_SHA256=(none built for this subject)
PREVIOUSLY-QUALIFIED ARTEFACT STILL SERVED=e0e8ecdef161fb2363b394e32199372a9e015fd33e473711b33f255354d5584e (e48c3f2a89)
FINAL_CLOSURE_HEAD=(this evidence commit)
FINAL_TREE=(this evidence commit)
FINAL_WORKTREE_STATUS=clean after the closure commit; before it, only this ACT's evidence directory was untracked
```

## W6.1 — Change-scope analysis

| File | Changed behaviour | Proposition | Incumbent gate/harness | Re-executed here |
|---|---|---|---|---|
| `src/ironkeeper/service/dashboard.nim` | canonical decimal equality; exact basis-point ratio (BigInt, producer's floor+clamp); presence-before-value coverage validation; admission requires a published exact quantity (no `hasCoverage || known(verdict)`) | F21/F22 → C214, C215 | surface + arithmetic witnesses, revocation campaign | surface 49/49, arithmetic 9/9, 23/23 reversals |
| `tests/operational/dashboard_witness/surface_witness.js` | RC20 made non-vacuous; RC33/RC34/RC35 added; roster 46→49 | C214, C215 | same | yes |
| `tests/operational/dashboard_witness/witness_runner.py` | WR09 engine-completion semantics; WR13 declaration multiplicity; WR14 post-summary results; WR16 positive roster | F24 → C216 | runner self-test, `prove_wr_entrypoints.sh` | 17/17 self-test, 12/12 proof |
| `run_surface_witness.sh`, `run_diagnostic_witness.sh`, `run_accessibility_witness.sh`, `run_arithmetic_witness.sh` | thread `IRK_EXPECT_FAIL` into the inner authority | F29 → C217 | `prove_innermost_entrypoints.sh` | 13/13 |
| `run_reversals.sh` | discrimination judged by the inner verdict; `NV-R04` re-aimed at both authorities; declarations extended for RC33/RC34 | F24/F29 → C216, C217 | reversal campaign | 23/23 admitted, source digest stable, 0 remnants |
| `run_pagination_http_campaign.py` | `EVENT_FIELD_TYPES`; presence → type → value order; no `dict.get()` presence test | F25 → C210 | HTTP campaign | 23/23, 2048 events / 41 pages |
| `rpc_positive_witness.py` | decode the first complete document on the channel | C218 | RPC witness | 17/17, three receipts |
| `probe_f31_submission.nim` | asserted R01–R12a, isolated fixtures | F31 → C219 | probe | 9/9 |
| `probe_f31_recovery.py`, `run_checkpoint_live_witness.py` (new) | service-level F31 and CP01–CP08 observation | C219, C212, C227 | candidate harnesses | 7/7 and 14/14 |

Conservation of unaffected evidence: the diagnostic and accessibility witness
populations, the pagination domain, the histogram oracle and the
`durabilityOf` unit witness were not modified, and their files are byte-identical
to the predecessor.

## W6.6 — Canonical acceptance ledger (C201–C233 retained, none redefined)

Disposition vocabulary is the incumbent one: `PASS`, `FAIL`, `BLOCKED`,
`NOT_EXECUTED`, `PENDING_OPERATOR`. `PASS` means the complete proposition is
established by an observation made in this ACT. Nothing is carried forward as a
PASS because the predecessor said so.

| ID | Disposition | Subject identity | Evidence / observation scope | Remaining obligation (owner) |
|---|---|---|---|---|
| C201 | PASS | entry `68219bd` | W0: entry head/tree/index, ancestry of `e48c3f2a89` | — |
| C202 | PASS | `e819ccb` | predecessor gate record conserved, unmodified | — |
| C203 | PASS | C2 evidence set | W0: six contradictions carried OPEN, none redefined | — |
| C204 | PASS | `irk-c2-final.service` | W0/W4: unit containment flags observed; candidate restarted only by the harness | re-observe after successor staging (agent) |
| C205 | PASS | production unit | W0/W4/W5: production untouched, digest stable | — |
| C206 | NOT_EXECUTED | `irk-c2-final.service` | no active reachability probe was re-run this ACT | re-run the ISO reachability probe (agent) |
| C207 | PASS | served candidate | campaign PG03/PG04b/PG05/PG06/PG12/PG14 refusals | — |
| C208 | PASS | `pagination-fixture.json` | 2 048 events, 41 pages, fixture unchanged | — |
| C209 | PASS | served candidate | PG16/PG19: 41 pages retrieved | — |
| C210 | PASS | served candidate | PG18/PG20/PG21 with the corrected exact-type oracle | successor re-run (agent) |
| C211 | NOT_EXECUTED | asset `e48c3f2` | diagnostic witness not re-run this ACT | re-run diagnostic 55/55 at successor (agent) |
| C212 | PASS | served candidate | CP01–CP08 live + CP-R1/CP-R2 restart conservation | successor re-run (agent) |
| C213 | NOT_EXECUTED | asset `e48c3f2` | accessibility witness not re-run; real browser operator-owned | re-run accessibility 16/16 (agent) |
| C214 | PASS | `91e69ec` (asset) | RC33 S01–S06, probe 6/6, surface 49/49 | — |
| C215 | PASS | `91e69ec` (asset) | RC34 exact magnitudes >2^53, ratio 4999, arithmetic 9/9 | — |
| C216 | PASS | `91e69ec` | WR09/WR13/WR14/WR16, self-test 17/17, 23/23 reversals | — |
| C217 | PASS | `91e69ec` | five entry points qualified, `prove_innermost_entrypoints.sh` 13/13 | — |
| C218 | PASS | served candidate | three positive RPC retrievals, 17/17 | — |
| C219 | NOT_EXECUTED | `91e69ec` + candidate | F31 R01–R12 established (9/9, 7/7); the whole C219 proposition spans F11–F31 and the service-level malformed-vs-absent projection contrast is not separately exhibited | exhibit the projection contrast; re-run at successor (agent) |
| C220 | PASS | `91e69ec7…` / tree `5759671a…` | implementation, witnesses and fixtures committed | — |
| C221 | NOT_EXECUTED | workstation / lab | no pinned toolchain on this workstation (`nimble` absent) | establish the pinned environment (agent) |
| C222 | NOT_EXECUTED | `91e69ec7…` | eight native gates not run | run all eight (agent) |
| C223 | NOT_EXECUTED | — | no successor artefact built | build and stage (agent) |
| C224 | NOT_EXECUTED | — | no successor artefact to inspect | — |
| C225 | NOT_EXECUTED | — | `127.0.0.1:19188` still serves `e0e8ecde…` | stage the successor (agent) |
| C226 | NOT_EXECUTED | — | HTTP/RPC campaigns ran at the served predecessor | re-run at successor (agent) |
| C227 | PASS | served candidate | CP-R1/CP-R2 + F31 restart conservation | successor re-run (agent) |
| C228 | NOT_EXECUTED | `irk-c2-final.service` | operator access not re-verified this ACT | re-verify after staging (agent) |
| C229 | PENDING_OPERATOR | served candidate | three screenshots recorded as partial operator evidence (W0.6) | remaining browser interactions (operator) |
| C230 | NOT_EXECUTED | this bundle | `git diff --check` clean; evidence manifest not regenerated | regenerate manifests (agent) |
| C231 | PASS | `EPICS.md` | action-record appended for IRK-19 | — |
| C232 | PASS | `ironkeeper.service` | executable `750e2255…`, `MainPID=1012017` unchanged | — |
| C233 | NOT_EXECUTED | lab host | eight synthetic candidate jobs created (CP01–CP07, f31-bad, f31-good) and not yet settled | settle or record retention (agent) |

```text
TOTAL_CONDITIONS=33
PASS=19
FAIL=0
NOT_EXECUTED=13
BLOCKED=0
PENDING_OPERATOR=1
```

19 + 0 + 13 + 0 + 1 = 33. The count reconciles exactly and is taken from the
table above, never asserted by prose.

## W6.3 — Qualification summary (executed)

```text
surface presentation        49/49 ADMITTED   (was 46/46; RC33-RC35 added)
arithmetic                  9/9  ADMITTED
diagnostic                  not re-run this ACT
accessibility               not re-run this ACT
inner reversals             23/23 DISCRIMINATED, source digest stable, 0 remnants
runner self-test            17/17
runner entry-point proof    12/12
five shell entry points     13/13
HTTP campaign               23/23, 2048 events / 41 pages, 0 type/value/presence/histogram mismatches
checkpoints CP01-CP08       14/14 live + restart conservation
F31 ingestion               9/9 asserted
F31 service boundary        7/7
positive RPC retrievals     17/17 (three receipts)
native gates                0/8 executed at this subject
successor artefact          none built
served candidate            e0e8ecde… (e48c3f2a89) — unchanged
```

## W6.4 — Evidence hygiene

`git diff --check` across the delivered range exits 0 after normalising one
trailing blank line introduced in `probe_f31_submission.nim`. No historical
evidence file, manifest entry or digest was modified by this ACT: the five
changed historical manifest entries reported by the review were **not touched**,
so no correction is claimed for them and none is silently recalculated. The
evidence bundle of this ACT is self-contained under
`.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01/`; it is not
yet listed in a regenerated `MANIFEST.sha256`, which is why C230 is
`NOT_EXECUTED`.

## W6.7 — Contained successor preview

Not staged. `127.0.0.1:19188` continues to serve the previously qualified
artefact `e0e8ecde…` built from `e48c3f2a89`. Nothing was replaced, so nothing
is represented as an accepted successor, and no rollback was needed. Production
was never a candidate for replacement.

## W6.8 — Operator handoff

```text
PREVIEW_ADDRESS=127.0.0.1:19188 (unchanged)
PREVIEW_SOURCE=e48c3f2a89f472d9122abab8a6afacc141b11c8c
PREVIEW_EXECUTABLE_SHA256=e0e8ecdef161fb2363b394e32199372a9e015fd33e473711b33f255354d5584e
SUCCESSOR_IDENTITY=91e69ec7ee386b90b8c4c25e4668bc7e88f37290 (not built, not staged)
PRODUCTION_DEPLOYMENT_AUTHORIZED=NO
```

Remaining browser observations are unchanged from W0.6 and remain the operator's:
grid/list toggle, fleet and transport filters, pagination controls, refresh and
selection conservation, keyboard/focus behaviour, event pagination and exact-LBA
presentation, diagnostic capability matrix interaction, responsive layout,
console/CSP/network behaviour. The three screenshots remain partial evidence, not
a PASS for C229.

## W6.9 — EPICS convergence

An action record was appended to `EPICS.md` naming the delivered corrections, the
`D2` terminal disposition, the frozen subject `91e69ec7…`, the unchanged preview
and the six still-unfinished product workstreams. No historical `D2`/`D4` entry
was rewritten into a `D1`.

## Terminal disposition

```text
IRONKEEPER_DASHBOARD_SERVING_CONTRACT_INCOMPLETE   (D2)
```

Why D2 and not D1: every in-scope implementation correction is delivered and its
focused witness passes, but the mandatory successor qualification observations are
genuinely unestablished — no successor executable was built from `91e69ec7`, the
eight native gates were not run at that subject, the successor was not staged, and
the HTTP/RPC/checkpoint campaigns therefore ran against the predecessor artefact.
D1 requires all of those, so D1 is not claimed.

Why not D4: D4 is mandatory when an in-scope implementation correction or focused
verification obligation remains unresolved. The six review findings (F21/F22,
F24, F25, F29, F31, checkpoints) were each reproduced, corrected and re-verified
in this ACT; none was abandoned.

Why not D3: no environmental, authorisation or repository boundary prevented the
delivered work; the missing toolchain is an unprovisioned qualification campaign,
which D2 names precisely.

Exact missing observations and their owner (all agent-owned):

1. Establish the pinned native environment and run all eight gates at
   `91e69ec7ee386b90b8c4c25e4668bc7e88f37290` (C221, C222).
2. Build the successor, record its executable digest, and stage it on
   `127.0.0.1:19188` under the existing containment (C223–C225).
3. Re-run the HTTP campaign, the CP01–CP08 harness, the F31 harness and the three
   RPC retrievals against that staged successor (C210, C212, C226, C227).
4. Re-run the diagnostic and accessibility witness populations and the ISO
   reachability probe at the successor (C206, C211, C213).
5. Regenerate the evidence manifests and settle the eight synthetic candidate
   jobs (C230, C233).
6. Exhibit the service-level malformed-versus-absent projection contrast (C219).

Operator-owned: the remaining browser interactions under C229.



## W6.2 — Subject freeze: what is and is not established

The implementation was frozen at `91e69ec7…` **after** every focused witness in
W1–W5 passed. That freeze is real: the commit contains exactly the files listed
above and its tree is `5759671a…`.

The **native qualification was not executed for this subject**:

- the eight mandatory gates (`tools/gate_*.sh`) were not run at `91e69ec7`;
- no candidate executable was built from `91e69ec7`, so no executable digest
  exists for it;
- the successor was therefore not staged on `127.0.0.1:19188`, and the byte and
  campaign observations recorded in W3/W4/W5 were taken against the artefact that
  *was* serving, namely `e0e8ecde…` (`e48c3f2a89`).

Reason, stated as an environment boundary rather than a product defect: this
workstation has no `nimble` and no pinned toolchain, so the repository build and
gate scripts cannot be driven here, and this ACT did not provision a lab
qualification campaign for the successor. No gate is waived or reported as
passing.
