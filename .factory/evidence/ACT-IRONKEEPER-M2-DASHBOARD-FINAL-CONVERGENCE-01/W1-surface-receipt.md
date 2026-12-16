# W1 — F21/F22: canonical arithmetic and authoritative receipt admission

ACT: ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01
Entry subject: `68219bd54dfa8f8932da7db7ae9242862236e5a7`
Predecessor implementation: `e48c3f2a89f472d9122abab8a6afacc141b11c8c`
Incumbent machinery reused: `extract_dashboard_asset.py`, `frontend_shim.js`,
`surface_witness.js`, `witness_runner.py`, `expected-surface.txt`,
`run_surface_witness.sh`, `run_arithmetic_witness.sh`. Engine: JavaScriptCore
(`.../JavaScriptCore.framework/Versions/A/Helpers/jsc`) — the same engine the
predecessor witnesses used. No new verification framework was created.

## W1.1 — Residual defects reproduced before any edit (RED)

New focused probe (`probe_w1_receipts.js`, runner `run_w1_receipt_probe.sh`)
drives the **production** admission path only: `receiptCachePut` / `receiptCacheGet`
from the extracted `dashboard.nim` asset. Every case sits inside an otherwise
valid surface envelope (`campaign_id`, `stage: TERMINAL`, `verdict: INCOMPLETE`),
so a refusal cannot come from the family or identity test.

Observed at `68219bd` **before** the correction:

```text
W1-CASE S01 expected=REFUSE observed=REFUSE OK :: empty object inside a valid envelope
W1-CASE S02 expected=REFUSE observed=ADMIT MISMATCH :: coverage replaced by {complete:true} only
W1-CASE S03 expected=REFUSE observed=ADMIT MISMATCH :: complete receipt, malformed basis points "oops"
W1-CASE S04 expected=REFUSE observed=REFUSE OK :: capacity "100", read "50", basis points "9999"
W1-CASE S05 expected=ADMIT observed=REFUSE MISMATCH :: capacity "0010", read "10", basis points "10000"
W1-CASE S06 expected=ADMIT observed=REFUSE MISMATCH :: capacity "10", read "10", basis points "010000"
W1-PROBE-TOTAL cases=6 mismatches=4
W1-PROBE-FAIL
```

Four of the six review counterexamples reproduced. S01 and S04 were already
refused (S04 only because the `complete` flag forced equality of raw spellings),
so they are retained as controls rather than dropped.

Root causes located in `src/ironkeeper/service/dashboard.nim`:

1. `surfaceEvidenceEstablished()` ended `return hasCoverage||known(doc.verdict)` —
   the **existence** of a coverage object, or a verdict string alone, was treated
   as established evidence. It carried no quantity and no semantic contract.
2. `surfaceCoverageConsistent()` derived quantities with `exactIntegerText()` and
   then treated the empty string as *absent*. A published but malformed quantity
   (`"oops"`) therefore skipped every check its presence was subject to.
3. Completion consistency compared raw spellings (`read!==capacity`,
   `basis!=="10000"`), so canonical equals (`"0010"`/`"10"`, `"010000"`/`"10000"`)
   were called contradictions while ordering used `canonicalDigits`. The
   canonicalisation existed only in the ordering path.
4. No basis-point/covered-byte ratio agreement existed at all, so `9999` basis
   points for half the surface was accepted whenever completion was disclaimed.

## W1.2/W1.3/W1.4 — Correction delivered

All four corrections are at the existing production admission boundary; no new
validator was introduced.

| Change | Location | Serves |
|---|---|---|
| `exactDecimalEqual(a,b)` — equality by canonical magnitude, same canonicalisation as the ordering path | `dashboard.nim` (after `exactDecimalGreater`) | W1.2 canonical semantics for equality/completion consistency |
| `basisPointExpectation(read, capacity)` — `floor(read*10000/capacity)` clamped to 10000, computed with `BigInt` on exact decimal magnitudes | `dashboard.nim` | W1.2 exact integer semantics beyond 2^53, no floating point; W1.4 basis-point/ratio agreement under the incumbent rule (`storage/attestation/surface.nim` `coverageOf`) |
| Presence-before-value validation of `capacity_bytes`, `bytes_read`, `coverage_basis_points` and of the `complete` member's type; malformed quantity is a contradiction, not an absence | `surfaceCoverageConsistent()` | W1.3 "a malformed quantity must not bypass a check"; W1.4 |
| Canonical completion consistency and ratio agreement | `surfaceCoverageConsistent()` | W1.4 |
| `surfaceEvidenceEstablished()` now requires a non-array coverage object publishing **at least one** exact quantity (`capacity_bytes`, `bytes_read`, `bytes_requested`, `coverage_basis_points`, `transfers`); the `|| known(doc.verdict)` authority substitution is gone | `surfaceEvidenceEstablished()` | W1.3 admission is derived from the quantity contract, not from member existence or a verdict string |

The rounding convention was **not** invented: `basisPointExpectation` reproduces
`coverageOf` (`read * 10000 div capacity`, clamped). `BigInt` keeps the check
exact above the safe integer range; no `Number` and no floating-point comparison
enters an authoritative byte-count decision. Input grammar was not narrowed: the
established decimal-string contract (`/^[0-9]+$/`, any magnitude) is unchanged.

## W1.5 — RC20 historical compatibility repaired

The rejected compatibility witness was
`historical === null || rcSurfaceAdmits(historical)` — an absent fixture produced
PASS. It is replaced in `surface_witness.js` by a witness that requires the
fixture to exist, to carry the expected identity (`campaign_id === JOB`), to
retain its preserved coverage statement (`coverage.complete === true`), and to
survive the real admission path; the supported synthetic receipt must also be
admitted. Failures are reported as problems, never as PASS.

Non-vacuity demonstrated by execution: with the fixture absent
(`RECEIPT=/tmp/w1-absent-receipt.json` containing `null`), the run does not
produce a passing transcript — it aborts with
`Exception: TypeError: null is not an object (evaluating 'rcCopy.campaign_id = OTHER_JOB')`
and the runner exits 3 (refused). Before this repair the same absence produced
`RC20` PASS. Original historical receipt bytes are untouched: the fixture is read
from
`.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C1/surface-receipt-job-20261213T153619Z-0001.json`
and was not modified.

## W1.6 — Focused witnesses added, affected witnesses re-executed

Added to the incumbent population (no parallel runner, no reimplementation):

| Witness | Discriminates |
|---|---|
| `RC33` | the residual admission matrix: empty object, `{complete:true}`, malformed `"oops"` basis points, `9999` for half the surface (with and without a completion claim), `"0010"`/`"10"`, `"010000"`/`"10000"` |
| `RC34` | above-safe-integer self-consistency, the incumbent ratio at `9007199254740993` (correct `4999` admitted, contradictory `9999` refused), valid partial coverage, a fractional byte count, an unsafe `Number` byte count, plus direct `basisPointExpectation` assertions |
| `RC35` | complete surface coverage with an independent `INCOMPLETE` qualification verdict is admitted and its verdict is not rewritten |

`expected-surface.txt` roster updated accordingly (46 → 49 declared identities).

Results after the correction (GREEN):

```text
$ tests/operational/dashboard_witness/run_w1_receipt_probe.sh …
W1-CASE S01 expected=REFUSE observed=REFUSE OK
W1-CASE S02 expected=REFUSE observed=REFUSE OK
W1-CASE S03 expected=REFUSE observed=REFUSE OK
W1-CASE S04 expected=REFUSE observed=REFUSE OK
W1-CASE S05 expected=ADMIT  observed=ADMIT  OK
W1-CASE S06 expected=ADMIT  observed=ADMIT  OK
W1-PROBE-CASES=6 MISMATCHES=0
W1-PROBE-PASS

$ tests/operational/dashboard_witness/run_surface_witness.sh …
passed: 49  failed: 0
RUNNER_VERDICT=ADMITTED passed=49 failed=0 manifest=49

$ tests/operational/dashboard_witness/run_arithmetic_witness.sh …
passed: 9  failed: 0
RUNNER_VERDICT=ADMITTED passed=9 failed=0 manifest=9
```

The arithmetic suite (`N09` etc.) is unchanged and still ADMITTED, so the
presentation-boundary arithmetic that F21/F22 originally concerned is not
regressed.

## W1 exit gate

- C214 (semantic surface receipt positive admission) and C215 (exact numeric
  representation and decimal comparison) have their original propositions
  established by the observations above: positive admission now requires a
  published quantity that satisfies the exact contract, and decimal equality and
  ratio comparison are canonical and exact.
- Every independently reproduced residual counterexample is reversed (S02, S03,
  S05, S06 red → green); S01/S04 remain refused as controls.
- No historical compatibility claim depends on absent evidence: RC20 now fails
  rather than passes when the fixture is missing.

Remaining obligation for W1: none. Native compilation of the corrected
`dashboard.nim` and the full eight-gate sweep belong to W6 subject freeze.

