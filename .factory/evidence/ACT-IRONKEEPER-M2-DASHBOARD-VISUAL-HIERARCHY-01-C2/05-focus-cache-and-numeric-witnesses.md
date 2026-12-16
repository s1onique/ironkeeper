# C2 - W4 / F15 and F16: interaction lifecycle, receipt cache, exact arithmetic

DISPOSITION: NOT_EXECUTED (all three properties)

## F15 asynchronous focus race - NOT_EXECUTED

No delayed-response fixture was built and no FO01-FO15 witness was run. The
sequence the ACT requires (start a refresh with Surface focused, hold the
response, change tab or device, release the response, observe the restored
focus) was never exercised, so no claim is made about where the restoration
context is captured, whether a stale focus signature can override a later
operator decision, or whether pager/filter focus survives a rebuild.

A DOM shim could only establish interaction logic in any case; it could not
establish real-browser focus movement, focus-ring visibility, layout or the
accessibility tree. Nothing of that kind is claimed.

## F16 surface receipt cache admission - NOT_EXECUTED

RC01-RC18 were not run. No claim is made that a semantically invalid document
is refused, that contradictory job identifiers are refused, that a diagnostic
receipt is refused as a surface receipt, that an invalid positive response is
retried rather than retained, that occupancy is bounded, or that eviction is
described truthfully (an insertion-order eviction is not an LRU and no such
claim is made).

## Exact numeric boundary - NOT_EXECUTED

RC13-RC18 were not run. One related property *was* established incidentally by
the W2 witnesses: served LBAs are exact decimal strings and values above
9007199254740991 are carried without float conversion (PG10/PG10b). That is a
serving property; it is not the frontend admission property this workstream
owes, and it is not offered as a substitute.

## W4 executed population (this session)

Suites as executed: `run_surface_witness.sh` passed 32 / failed 0; `run_diagnostic_witness.sh`
passed 46 / failed 0; `run_reversals.sh` all reversals discriminated, restored source digest
identical, 0 remnants.

### F15 focus race - REPRODUCED AND CORRECTED

First attempt at FO02/FO04 passed **vacuously**: `restoreFocusSignature` resolves its target
through `document.querySelector`, which delegates to the body, so a detached panel made every
restore find nothing. The witness was green because nothing was restored. The panel is now
appended to the document body before the assertions.

With the lookup real, the defect appeared:

```text
FAIL FO02  a stale signature did not override the operator: events-next
FAIL FO04  focus moved outside the detail is not dragged back: events-next
```

Correction (`dashboard.nim`, `restoreFocusSignature`): restoration now requires that the
operator's current keyed focus still equals the captured signature. A different key means the
operator decided during the refresh and that decision wins; a focus that left the region is not
reclaimed. Re-run: FO02 and FO04 green, suite 43/0 at that point.

Causal control `NV-F01` disables the guard (`if(currentKey!==signature){return}` ->
`if(false){return}`) and breaks **exactly** FO02 and FO04, nothing else.

### F16 surface receipt cache - TWO DEFECTS REPRODUCED AND CORRECTED

```text
FAIL RC03  contradictory identifiers admitted=true
FAIL RC04  a diagnostic receipt admitted as surface=true
```

`receiptNamesJob` accepted a document when *any* identifier matched (an OR over
`campaign_id`/`service_job_id`), and performed no receipt-family check. Correction: admission
requires every authoritative identifier present to name the requested job, and refuses a
document naming a diagnostic operation. Neither is satisfied by absence. Re-run: 32/0.

### FO population

| ID | State |
|---|---|
| FO00, FO01, FO01b | witnessed (pager controls carry keys; capture/restore of an unchanged decision) |
| FO02, FO04 | witnessed after correction |
| FO03 | witnessed (operator selection survives a held answer) |
| FO13 | witnessed (no surviving equivalent invents nothing) |
| FO14 | witnessed (single flight: 3 requests, then 0) |
| FO15 | witnessed (no unsolicited receipt fetch) |
| FO05, FO06 | reused from K05/K06 - same invariant, not duplicated |
| FO07, FO08, FO09, FO10, FO11, FO12 | **NOT EXECUTED** |

### RC population

RC01-RC10, RC10b witnessed; RC11 reused from S10/S10b; RC12 witnessed (cache churn leaves the
served original byte-identical, 152904 characters); RC13 exact max safe integer; RC14 an unsafe
Number is **not** presented as exact (9007199254740993 renders 9007199254740992); RC15 exact
decimal string above the safe range survives; RC16 invalid decimals refused; RC17 exact sum above
the safe range; RC18 partial capacity population disclosed (population in the visible label,
exclusion reason in the title).

Two witness-side defects found and corrected while writing these, neither a product defect:
RC18 initially asserted on `textContent` for text the renderer places in a `title` attribute, and
the first correction crashed the transcript (exit 3) by calling `walk()`, a helper that belongs to
the diagnostic witness. A crash is not evidence and that run is not counted.
