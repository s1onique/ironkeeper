# 07 — Non-vacuity (W5.4, §16)

Full transcripts, mutations and the two reversals that taught something about the
witnesses are in `06-isolation-and-witness-custody.md` §4. This record is the matrix
and its honest edges.

## 1. Results

```
accepted source sha256 68421194dae5963ca8522d739d1c877ef91cdee1698300a071a5069e51c759e4
DISCRIMINATED NV01 (S01, S11, S12)   hard-coded unavailable hides established direct I/O
DISCRIMINATED NV02 (S03)             capacity substitution corrupts the requested extent
DISCRIMINATED NV03 (S06)             absent reader-error count becomes a fabricated zero
DISCRIMINATED NV04 (D06)             original and derived classification conflated
DISCRIMINATED NV06 (S10)             late response replaces the current device's evidence
DISCRIMINATED NV07 (K05)             non-focusable restoration target selected
DISCRIMINATED NV08 (K10)             inactive tab references a nonexistent panel
DISCRIMINATED NV09 (N02, N03)        unsafe floating-point capacity accumulation
DISCRIMINATED NV10 (D07)             original receipt control no longer reaches the receipt
restored source sha256 68421194dae5963ca8522d739d1c877ef91cdee1698300a071a5069e51c759e4
restored_source_digest == accepted_source_digest
reversal_remnants 0
all reversals discriminated
```

Every reversal ran against a **disposable copy** selected through
`IRK_DASHBOARD_SOURCE`; the accepted tree was re-hashed before and after and the
script refuses to report if the digest moved.

## 2. The two edges, stated plainly

* **NV04 — first attempt was mis-aimed.** Reversing the `renderDerivedPanel` heading
  changed nothing, because D06 asserts a sentence rendered from a different seam.
  That is an aim error, not evidence that the witness is vacuous; re-aimed at the
  distinctness claim, D06 fails immediately.
* **NV06 — the guard exists three times.** Removing one copy of the generation guard
  changed nothing: the property is defence-in-depth and is only falsifiable as a
  whole. The reversal now removes all three and S10 fails.

Both are recorded because a log that only says `NOT-DISCRIMINATED` cannot distinguish
"the witness is weak" from "the reversal missed".

## 3. Not executed

| Reversal | State | Why |
|---|---|---|
| NV05 | `NOT_EXECUTED` | digest equality is server authority; observing the refusal requires writing a mismatched artifact into protected service state |
| NV11 | executed as a control | a substituted hard-coded UI document is refused: `substituted_asset_exit=1`, no transcript produced |
| UX01–UX22 | `UNRECOVERED` | definitions not recovered as executable witnesses; no equivalence to S/D/K/N claimed |

## 4. Acceptance state

```
C1-AC26 NUMERIC_WITNESSES_NON_VACUOUS       PASS  (NV09, N02/N03)
C1-AC33 REQUIRED_REVERSALS_OBSERVED_AND_RESTORED PASS (§1, nine discriminated, exact restoration)
C1-AC09 SURFACE_WITNESSES_NON_VACUOUS       PASS  (NV01, NV02, NV03, NV06)
C1-AC16 DIAGNOSTIC_WITNESSES_NON_VACUOUS    PASS  (NV04, NV10) ; NV05 open
C1-AC22 ACCESSIBILITY_WITNESSES_NON_VACUOUS PASS  (NV07, NV08)
```
