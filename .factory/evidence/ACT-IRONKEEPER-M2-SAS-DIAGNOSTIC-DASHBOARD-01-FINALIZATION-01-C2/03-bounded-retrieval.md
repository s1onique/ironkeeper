# W2 — bounded retrieval and cache correction (partial)

This item is **not complete**. It records what was implemented and observed, and
names exactly what is missing, so the gap is not mistaken for a verdict.

## R03a — consolidated bounded receipt retrieval

`src/ironkeeper/service/state.nim`, two paths changed:

| Path | Before | After |
|---|---|---|
| `terminalReceiptBytes` | `getFileSize` check then `readFile` — the size taken before the read was not a bound on the bytes read | `atomic.observeFile(path, TerminalReceiptLimitBytes)`; absent, too-large and unobservable stay three distinct outcomes (`no_terminal_receipt`, `receipt_too_large`, `no_terminal_receipt`) |
| `derivedInterpretationDocument` | the receipt was read with an **unbounded** `readFile`, and the derived document with a size check then `readFile` | the binding is computed from exactly the bytes accepted under the receipt bound; the derived document is observed under `DerivedDocumentLimitBytes` with `absent` and `too_large` distinguished |

The incumbent bounded reader is reused, not reimplemented: no second
persistence framework was introduced, the symlink and path-containment
guarantees are untouched, and the original receipt is still never modified.

## R03b — bounded aggregate evidence cache

`src/ironkeeper/service/evidenceindex.nim` now has two explicit finite budgets:

```nim
IndexedReceiptEntryLimit* = 64
IndexedReceiptByteLimit* = 64 * 1024 * 1024
```

Justification recorded in the module: the largest admissible receipt is the
4 MiB bound, the largest witness roster is 2,048 events (a small fraction of one
receipt), and the expected registry holds a handful of receipts — 64 entries
covers the expected history several times over, while the byte budget caps the
process at sixteen maximum-size receipts.

Retention is measured, not estimated: `CachedReceipt.bytes` carries the accepted
byte count, `residentBytes` is kept equal to their sum, a last-use stamp table
orders eviction, and `evictToBounds` forgets the least-recently-used receipt
until both budgets hold. The receipt just read is never a candidate. Eviction
touches no durable evidence: the next refresh re-reads it and selects the same
evidence. `indexReport` publishes `entry_limit`, `resident_bytes` and
## Observed witnesses (executed)

`w2-b-witness-run.txt` — a Nim witness that imports the **production** modules
(`evidenceindex`, `atomic`) and uses disposable files under a temporary root:

```text
PASS B01 an absent receipt is absent, not an unreadable one
PASS B02 an unobservable receipt fails closed rather than absent
PASS B03 an oversized receipt is refused in named terms
PASS B05 an unchanged receipt is reused without a re-read
PASS B06 a replaced receipt is re-read and its new roster served
PASS B07 the replaced receipt was re-read, so its digest was recomputed
PASS B08 a malformed receipt is refused, not parsed partially
PASS B11 the entry count is bounded
PASS B12 the resident bytes are bounded
PASS B11/B12 every receipt was still served while it was read
PASS B13 an evicted receipt is re-read correctly after eviction
PASS B15 a 2,048-event receipt is retrievable whole
checks executed: 12, failed: 0
```

## Suite regression check (executed, discriminated)

`tools/build.sh` exit 0 under the workstation Nim 2.2.4 with
`IRK_DEPS_PATH=<repo>/.deps/jschema` and `HOME=/tmp/irk-home` (the default Nim
cache directory is unwritable in this sandbox). `./build/unit_tests` then ran:
every suite passed except `service-durability` (6 of 284 checks).

The failure was **discriminated, not assumed**: a pristine `git archive` of the
entry subject (`b048b40`) was built with the same toolchain and run, and it fails
identically (`FAIL service-durability (6 of 284 checks failed)`), with the failing
checks naming a supervision/unit-state observation and both `/proc`-dependent
suites skipped. It is an environment limitation of this macOS workstation, not a
regression from these changes.

## R04 — frontend derived-cache freshness (witnessed, see 04-cache-correction.md)

`src/ironkeeper/service/dashboard.nim` now distinguishes immutable originals
from supersedable derived interpretations:

* an original projection is reused without a clock;
* a derived interpretation is reused only inside an explicit
  `diagDerivedTtlMs = 4000` freshness contract and re-fetched after it, so an
  unavailable interpretation that becomes available, or a corrected
  interpretation that supersedes one, can replace what is on screen;
* a refused, absent, malformed or unbound derived answer is presented but
  **never retained**, so one failed fetch cannot become permanent;
* retention is bounded at `diagCacheLimit = 24` entries with least-recently-used
  eviction;
* the existing generation guards, the operator's selected device, expanded
  sections, chosen interpretation, current page, read-only interface and CSP are
  untouched.

Witnessed. The environment was probed rather than assumed: `node`, `jsc`,
`deno`, `bun` and `playwright` are absent, but `osascript -l JavaScript` (JXA)
evaluates correctly (`1+1` → `2`) and a DOM shim already exists in the
predecessor evidence directory, so the C01–C12 matrix ran against the **served**
script with a real RED/GREEN pair. The method, the paired output and the two
RED cases that were initially modelled wrongly are recorded in
`04-cache-correction.md` and `w2-c-witness-run.txt`.

## B04, B09, B10, B14 (executed, 10 checks, 0 failed)

Raw output: `w2-b-remainder-run.txt`. Witness: `w2-b-remainder-witness.nim`.
Fixture: a real `ServiceState` over a disposable state directory, so every
observation goes through `observeFile` or `derivedInterpretationDocument`.

```text
PASS B04 a receipt inside the bound is read whole
PASS B04 a receipt that grew past the bound is refused rather than truncated
PASS B09 an oversized derived artifact is stated as too_large
PASS B09 the original receipt is still offered beside it
PASS B09 absent and too_large remain distinct states
PASS B10 an unobservable receipt refuses the binding instead of serving it
PASS B10 no derived document is fabricated while the receipt cannot be read
PASS B14 the historical receipt is served before eviction
PASS B14 the aggregate cache stayed inside its bound
PASS B14 the historical receipt is still selectable after eviction
```

Two of these were written to be non-vacuous rather than green. B09 asserts that
`too_large` is a **distinct** state from `absent`, so a function that answered
"absent" to everything could not pass. B10 asserts both that the binding refuses
when the receipt cannot be read and that no derived document is fabricated in its
place, so the refusal is not merely an error return.

B04's scope is stated precisely: it exercises growth **between two
observations** (the second observation refuses rather than truncating), not
growth inside a single read. The single-read bound is what B03 establishes; the
digest is computed from exactly the accepted bytes, which B07 shows by recomputing
on re-read.

## Acceptance

```text
UNIFIED_BOUNDED_RECEIPT_RETRIEVAL          PASS  (B01-B15 all exercised; the
                                           index, the diagnostic projection, the
                                           original receipt and the derived
                                           binding all observe through
                                           atomic.observeFile)
DERIVED_BINDING_USES_ACCEPTED_BYTES        PASS  (B09, B10 + state.nim:1266
                                           digest computed from the accepted
                                           receipt bytes)
AGGREGATE_EVIDENCE_CACHE_BOUNDED           PASS  (B11 entry count, B12 resident
                                           bytes, B13 re-read after eviction,
                                           B14 historical selection survives
                                           eviction, B15 2,048 events whole)
DERIVED_CACHE_FRESHNESS_ESTABLISHED        PASS  (C01-C12, RED/GREEN pair —
                                           see 04-cache-correction.md)
NEGATIVE_RESPONSES_NOT_PERMANENTLY_CACHED  PASS  (C02, C12; RED on entry)
FRONTEND_CACHE_BOUNDED                     PASS  (C07 24/24; entry unbounded)
```
