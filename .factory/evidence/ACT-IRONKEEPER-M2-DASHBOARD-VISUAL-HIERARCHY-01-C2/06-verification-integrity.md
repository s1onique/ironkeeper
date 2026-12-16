# C2 - W5 / F17, F18 and F19: verification integrity

## Positive live RPC retrieval - NOT_EXECUTED

The only RPC work in this session was read-only and directed at *production*:
`system.status`, `inventory.list` and `job.list`, plus (against a scratch
instance) nothing at all through the control socket. `attestation.report` was
never exercised with a valid job on either historical identity, so C1-AC47's
narrowing stands: refusal was established historically, successful positive
retrieval was not, and it still is not.

No operation-starting method was sent at any point.

## Witness runner integrity - NOT_CORRECTED

The predecessor runner still admits `passed: 0 failed: 0` and an incomplete
population (`grep -q "^passed: "` plus `grep -q "failed: 0$"`). WR01-WR12 were
not implemented and the output-independent expected manifest was not written.
The witnesses in this ACT therefore print a summary in the same permissive form,
and their PASS counts are reported with that limitation stated rather than
being treated as a contract.

## Non-vacuity - PARTIAL

One causally discriminating control was executed, for W2: reversing the
out-of-range page guard made exactly PG04/PG04b fail and nothing else, and the
implementation was restored byte-for-byte (see 03).

The NV-S01/S02, NV-D01-D03, NV-C01, NV-F01, NV-R01, NV-N01, NV-I01 and NV-B01
population was NOT executed, and the predecessor NV04/NV05/NV11 identifier
mapping was not reconciled. C1-AC33 therefore remains withdrawn.

## NV identifier reconciliation (W5.1)

The predecessor used NV01-NV11 inconsistently (NV04 reversed prose rather than the
selection decision; NV05 was never executed; NV11 was reused). The C2 identifiers
are mapped below onto the property actually reversed, and the mapping is what the
reversal harness now reports.

Executed `run_reversals.sh` against source `d9e8bb67` and restored it byte-identical
(`restored_source_digest == accepted_source_digest`, `reversal_remnants 0`,
`all reversals discriminated`, exit 0).

| C2 ID | Property | Reversal | Discriminating witnesses | Status |
|---|---|---|---|---|
| NV-S01 | Surface receipt field suppression detected | NV01 (`value===true -> direct I/O` becomes `null`) | S01, S11, S12 fail | DISCRIMINATED |
| NV-S02 | Requested extent substitution detected | NV02 (`bytes_requested` becomes `capacity_bytes`) | S03 reports 900185481216 twice | DISCRIMINATED |
| NV-D01 | Original/derived evidence substitution detected | NV04 ("It is distinct" becomes "It is not distinct") | D06 fails | DISCRIMINATED |
| NV-N01 | Unsafe numeric conversion detected | NV09 (exact decimal sum becomes `String(Number(a)+Number(b))`) | N02 float=9007199254740992, N03 sum=18014398509481988 | DISCRIMINATED |
| NV-N01b | Absence promoted to established zero detected | NV03 (absent reader-error count becomes `"0"`) | S06 reports 0 | DISCRIMINATED |
| NV-F01 | Stale asynchronous focus/surface restoration detected | NV06 (all three `surfaceGen` guards removed), NV07 (restore target becomes non-focusable container) | S10 late answer reached abandoned panel; K05 fallback not a filter control | DISCRIMINATED |
| NV-A01 | Accessibility control target must exist | NV08 (`aria-controls` target renamed) | K10 fails | DISCRIMINATED |
| NV-D07 | Raw original receipt control must reach the receipt route | NV10 (route becomes `/events/0`) | D07 opened the events route instead | DISCRIMINATED |

Not yet reversed in this pass, and therefore NOT claimed as established:
NV-R01 (contradictory surface receipt identity), NV-C01 (wrong checkpoint publication
member), NV-D02 (wrong source receipt binding), NV-D03 (missing completeness promoted
to positive), NV-P01 (invalid pagination accepted), NV-P02 (duplicate/omitted event),
NV-I01 (effective isolation), NV-B01 (production/test seam detector).

Note on NV-D01: the predecessor recorded that its first NV04 attempt reversed a panel
heading that no witness asserted on. That attempt is recorded as mis-aimed rather than
as weakness of the implementation; the reversal above targets the claim itself.
