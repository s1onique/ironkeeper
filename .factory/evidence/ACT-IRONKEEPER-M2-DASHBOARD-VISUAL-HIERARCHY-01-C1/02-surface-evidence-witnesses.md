# 02 — Surface evidence fidelity (F02, W1)

Subject of the correction: the embedded dashboard document in
`src/ironkeeper/service/dashboard.nim`.

## 1. F02 reproduced (C1-AC05)

Static reading alone is not a disposition, so the defect was reproduced by
executing the production `buildSurface()` against an established surface
projection. Before the correction it satisfied four independent wrong claims:

| Reproduction | Pre-correction source | Observed effect |
|---|---|---|
| Requested extent substituted | `["requested bytes",m.capacity_bytes]` | the requested extent was rendered as the device capacity, so a partial-length request was displayed as a whole-device request |
| direct I/O hard-coded unavailable | `["direct I/O",null]` | an established `direct_io=true` never appeared |
| Reader errors hard-coded unavailable | `["reader errors",null]` | no distinction existed between an established zero, an established non-zero and an absent count |
| Blanket absence assertion | `"A direct I/O mode is not published by this receipt…"`, `"A reader-error count is not published by this receipt."` | the page claimed the *receipt* lacked a field the *projection* merely did not carry, and claimed it for both fields at once |
| Blanket checkpoint claim | `"the receipt publishes no durable-coverage figure"` | an established checkpoint coverage and its publication record were both discarded |

The authoritative acquisition document contradicts the first, second and fifth
claims. The original receipt of `job-20261213T153619Z-0001`, retrieved through
the existing bounded endpoint (`/api/v1/diagnostics/<job>/receipt`), contains:

```json
"coverage":{"capacity_bytes":900185481216,"bytes_read":900185481216,
            "bytes_requested":900185481216,"complete":true,
            "coverage_basis_points":10000,"transfers":858484,"direct_io":true}
"checkpoint_publication":{"acknowledged":true,
            "coverage_source":"terminal_outcome","covered_bytes":"900185481216"}
```

`direct_io`, `bytes_requested` and the checkpoint publication are published by
the receipt and were suppressed by the presentation. The compact projection
(`evidenceMeasurements()` in `src/ironkeeper/service/diagnostic_view.nim`)
carries `bytes_read`, `capacity_bytes`, `coverage_*`, `transfers`, `timing`,
`thermal_*`, the counters and the background scan — and deliberately **not**
`direct_io`, `bytes_requested` or the checkpoint publication. The distinction
between "the projection omits it" and "the receipt lacks it" was therefore the
actual production seam, and the correction is made at that seam.

Disposition: **REPRODUCED_CORRECTED**.

## 2. The correction

Correction is confined to the presentation boundary. No receipt parser, no new
API family, no new acquisition path and no new persisted interpretation was
introduced; the immutable original receipt is read through the endpoint the
detail region already used.

1. `buildSurface()` renders the compact projection without substituting values:
   `covered bytes`, `capacity`, coverage, completeness, duration, throughput,
   transfers, thermal range/observations/limit, defects, non-medium errors,
   verdict and observation instant. The requested extent and the direct-I/O mode
   are no longer asserted in the projection table at all.
2. A **receipt-backed section** reads the original receipt once per job and
   renders `requested bytes`, `capacity stated by the receipt`, `direct I/O`,
   `reader errors`, `checkpoint covered bytes`, `checkpoint coverage source`,
   `checkpoint publication digest`, `receipt verdict` and `receipt stage`.
   Every figure keeps its exact decimal string, with the unit-scaled figure
   offered beside it (`exactBytesText`), so a 64-bit byte count is never routed
   through a JavaScript `Number` for display.
3. Three-valued presentation is explicit: `directIoText()` distinguishes
   `true` (direct I/O), `false` (buffered — direct I/O disabled) and absence
   (unavailable). `readerErrorText()` renders an established `0` as `0` and an
   absent member as unavailable.
4. Coverage and verdict stay two separate rows, with an explicit statement that
   full coverage does not change the verdict.
5. A summary generation guard (`ui.surfaceGen`) rejects a late answer for a
   previous selection, and the receipt is additionally refused unless it names
   the requested job (`receiptNamesJob`), so a document for another job is never
   rendered against this device.
6. Retrieval failure is explicit and retryable: the failure is stated, the
   projection values remain visible, and a `retry the original receipt` control
   re-issues the same bounded request.
7. `checkpoint publication digest` is rendered only when the receipt publishes
   one. A publication recorded without its digest states that acknowledged
   durability is **not** established from it; no digest is reconstructed.

## 3. The witness harness (executed, not reimplemented)

```
tests/operational/dashboard_witness/
  extract_dashboard_asset.py   extracts the real <script> block from dashboard.nim
  frontend_shim.js             recovered incumbent DOM shim (minimal DOM)
  surface_witness.js           S01-S12
  run_surface_witness.sh       assembles shim + real asset + witnesses, executes
```

The harness does **not** contain a copy of the dashboard.
`extract_dashboard_asset.py` reads the `DashboardTemplate` literal and derives
the transport-badge table from `TransportBadges` in the same file, so the
executed script is the production script and follows it. The receipts are
explicit fixtures except where the conserved historical receipt is used; that
receipt was copied byte-for-byte and its digest re-verified before the run:

```
.sha256 of surface-receipt-job-20261213T153619Z-0001.json
 09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a
```

## 4. Witness results (C1-AC06, C1-AC07, C1-AC08, C1-AC09)

Actual transcript of
`bash tests/operational/dashboard_witness/run_surface_witness.sh /tmp/surface-witness.out`:

```
ok   S01  direct I/O
ok   S02  buffered - direct I/O is disabled / unavailable
ok   S03  100000000000 (93.1 GiB) / 900185481216 (838.4 GiB)
ok   S04  0
ok   S05  7
ok   S06  unavailable
ok   S07  900185481216 (838.4 GiB) / terminal_outcome
ok   S08  unavailable
ok   S09  100.00% / Incomplete / INCOMPLETE
ok   S10  late answer did not reach the abandoned panel
ok   S10b a document naming another job is not rendered against this device
ok   S11  the original receipt could not be read: no rou / retry=true
ok   S12  direct I/O / 900185481216 (838.4 GiB) / INCOMPLETE
passed: 13  failed: 0
```

| Witness | Requirement | Observed | Verdict |
|---|---|---|---|
| S01 | established `direct_io=true` rendered | `direct I/O` | PASS |
| S02 | explicit `false` distinguishable from unavailable | `buffered - direct I/O is disabled` vs `unavailable` | PASS |
| S03 | requested extent not replaced by capacity | `100000000000 (93.1 GiB)` vs capacity `900185481216 (838.4 GiB)` | PASS |
| S04 | established reader-error zero rendered as zero | `0` | PASS |
| S05 | established non-zero reader-error count | `7` | PASS |
| S06 | absent reader-error count stays unavailable | `unavailable` (not `0`) | PASS |
| S07 | validated historical checkpoint coverage visible | `900185481216 (838.4 GiB)`, source `terminal_outcome` | PASS |
| S08 | missing publication digest does not establish durability | digest `unavailable` + "acknowledged durability is not established" | PASS |
| S09 | full coverage does not change `INCOMPLETE` to PASS | `100.00%` / `Incomplete` / `INCOMPLETE` | PASS |
| S10 | late response cannot contaminate the current device | abandoned panel kept "reading the original receipt…" and received no rows | PASS |
| S10b (supporting) | a document naming another job is refused | "does not identify … as the operation it describes" | PASS |
| S11 | retrieval failure explicit and retryable | failure stated, retry present, retry rendered `direct I/O` | PASS |
| S12 | historical physical receipt renders its direct-I/O evidence | `direct I/O / 900185481216 (838.4 GiB) / INCOMPLETE` | PASS |

`S10b` does not substitute for `S10`: it pins the independent binding property
that the generation guard alone would not establish.

### 4.1 Two defects found by executing the witness

Both were found by running the population, not by reading it, and both are kept
in the record rather than quietly fixed:

1. the first run rendered `[object Object]` for `bytes_requested` and for
   `checkpoint.covered_bytes`. That was a defect in the *new production code*:
   `receiptExact()` read a scalar member through the object helper. The helper
   now reads the member from the object directly. S03, S07 and S12 are the
   witnesses that discriminate it.
2. the second run showed that S02, S04, S05, S07, S10 and S11 were reading the
   previous document. The production receipt cache is correct to reuse a
   published receipt; the *witness* has to start from a cold cache when it
   changes the served document, exactly as a fresh page load would. This is a
   property of the witness, and it is stated at the call site.

### 4.2 Fixtures are labelled as fixtures

`fixtureReceipt()` writes `"fixture":"synthetic - not a physical acquisition"`
into every synthetic document. The historical receipt is the only non-fixture
document, it is identified by its conserved digest, and it is named as the
historical acquisition in S12. No synthetic document is presented as physical
evidence.

## 5. Scope conservation

- Protected subtrees unchanged (`schemas 05ceda8c…`, `tools 7a672273…`); the
  correction touches only the embedded document.
- No receipt parser, acquisition mechanism, API family or persisted
  interpretation authority was added.
- The bounded receipt endpoint, the positive-admission cache, the 24-entry
  frontend LRU and the negative-cache semantics are untouched. The receipt is
  read lazily, once per job, under a new bounded map of 8 entries that admits an
  entry only when the response names the requested job.
- No physical device was opened and no new operation was submitted.

## 6. W1 acceptance state

```
C1-AC05 F02_CAUSALLY_REPRODUCED_OR_DISPROVEN     PASS (REPRODUCED_CORRECTED)
C1-AC06 SURFACE_RECEIPT_VALUES_CONSERVED         PASS
C1-AC07 REQUESTED_EXTENT_DISTINCT_FROM_CAPACITY  PASS
C1-AC08 MISSING_OBSERVATIONS_TRUTHFUL            PASS
C1-AC09 SURFACE_WITNESSES_NON_VACUOUS            PASS (see 07-non-vacuity.md)
```

Underlying execution evidence: the transcript in §4, produced by
`tests/operational/dashboard_witness/run_surface_witness.sh` against the asset
extracted from `src/ironkeeper/service/dashboard.nim`.
