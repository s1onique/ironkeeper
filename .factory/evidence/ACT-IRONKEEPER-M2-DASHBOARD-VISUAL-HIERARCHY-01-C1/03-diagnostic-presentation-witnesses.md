# 03 — Diagnostic presentation conservation (F03, F08, W2)

Subject: the embedded document in `src/ironkeeper/service/dashboard.nim`.

## 1. Capability inventory and its actual reachability (C1-AC10)

Each seam was traced to its callers rather than assumed to be lost. The
inventory below is the result of that trace, and it separates "built but not
reachable" from "reachable and working".

| Seam | Defined | Caller before the correction | Disposition |
|---|---|---|---|
| `appendDiagnosticPanel` | 1482 | **none** | built, unreachable from every tab |
| `renderDiagnosticPanel` | 1153 | `appendDiagnosticPanel` only | unreachable with its parent |
| `renderDerivedPanel` | 1300 | `mountCorrected` (2004), `openCorrectedInterpretation` (926) | reachable |
| `mountCorrected` | 1994 | `buildDiagnostics` (2065) | reachable |
| `openCorrectedInterpretation` | 906 | Evidence tab control (2111) | reachable |
| `appendEvidenceDetail` | 1563 | `buildEvidence` (2101, 2102) | reachable |

`appendDiagnosticPanel` is the seam that carries the detailed report: the
capability matrix, the lifetime telemetry, the self-test history, the
informational exceptions, the background-scan history, the address and
operating-time distributions, the bounded event table with its pagination, the
bounded raw-receipt inspector and the control that opens the complete original
receipt. `renderDiagnosticPanel` had exactly one caller, its parent, so the whole
capability set became unreachable at the moment the parent lost its invocation.

Reproduction: `grep -n "appendDiagnosticPanel("` over the source returned the
definition at 1482 and no invocation anywhere in the document. That is the F03
defect, established by inspection **and** by executing the tab: with the report
unmounted, `buildDiagnostics` produced no capability matrix, no telemetry, no
self-test history and no exceptions (D01–D04 failed in that state).

Disposition: **REPRODUCED_CORRECTED**. The correction is one mount, placed in
`buildDiagnostics` where the report belongs, with the reason recorded at the call
site. No second diagnostic presentation system was introduced.

## 2. F08 — the completeness dimensions conflated

Before the correction the Overview tab published a single row:

```js
rows.push(["Diagnostic evidence completeness",diagnosticCompleteness(diagnostic)]);
...
function diagnosticCompleteness(collection){
 var scan=measurementOf(selectedOf(collection)).background_scan||{};
 if(known(scan.evidence_state)){return humanLabel(scan.evidence_state)}
 return "Established"}
```

That is exactly the conflation the ACT names: the state of **one captured
results page** was presented as the **diagnostic evidence completeness of the
device**, and a truncated page therefore read as a verdict about the whole
diagnostic acquisition.

Corrected presentation separates five dimensions, each on its own row:

| Row | Source | Meaning |
|---|---|---|
| `Surface coverage` | surface measurement (`coverage_basis_points`) | how much of the medium was read |
| `Media verdict` | surface receipt classification | what that reading supports |
| `Execution disposition` | diagnostic attempt `execution_state` | how the operation ended |
| `Diagnostic evidence` | retention: `background_scan.captured_bytes` vs `declared_total_bytes`, else `captured_responses` vs `issued_commands` | how much of the acquisition was retained |
| `Question roster` | `evidence_counts` | measured questions of issued questions, with captured responses |
| `Background-scan acquisition` | `background_scan.evidence_state` | the state of that one captured page |
| `Pending-defect count` | `pending_defect_count_observed` | the count only when it was observed |
| `Evidence origin` | presentation | this page performed no observation |

`diagnosticEvidenceState()` cannot read the background-scan state by
construction; `backgroundScanText()` cannot read anything else. D12-independent
proves the independence at the function level rather than through a single
fixture: with a complete capture (`49172` of `49172` bytes, `14` of `14`
responses) and a `malformed` scan page, the diagnostic evidence row stays
`Established` while the background-scan row stays `Malformed`.

Disposition: **REPRODUCED_CORRECTED**.

## 3. The truthful historical summary

For the known historical SAS disk, the presentation now states the intended
truthful summary, and the values are those of the conserved documents:

```
Surface coverage:       100.00%
Media verdict:          Incomplete
Diagnostic evidence:    Partial evidence
Background-scan acquisition: Malformed
Pending-defect count:   Unavailable
Evidence origin:        Historical observation
Interpretation:         Corrected offline interpretation
```

The original classification of the captured background page as malformed is
preserved in the original evidence and is still shown — as the background-scan
acquisition state, where it belongs. The pending-defect count stays unavailable
because the subpage capability was not observed; it is never inferred from the
background-scan event count (D17).

## 4. Witness results (C1-AC11 … C1-AC16)

Executed with `tests/operational/dashboard_witness/run_diagnostic_witness.sh`,
which concatenates the recovered shim, the asset extracted from
`src/ironkeeper/service/dashboard.nim`, the conserved served documents of
`job-20261214T122710Z-0001` and `diagnostic_witness.js`. The documents are the
service's own projections (`diag-projection.json`, `diag-interpretation.json`,
`diag-events1.json`); the original receipt is conserved separately with SHA-256
`61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f`.

Actual transcript:

```
ok   D01  capability matrix heading=true
ok   D02  lifetime telemetry heading=true
ok   D03  self-test heading=true
ok   D04  exceptions heading=true
ok   D01-mount  the report mounted and accepted the served projection
ok   D05  original classification heading present
ok   D06  corrected interpretation is presented as distinct evidence
ok   D07  opened=["/api/v1/diagnostics/job-20261214T122710Z-0001/receipt"]
ok   D08  address histogram present
ok   D09  operating-time histogram present
ok   D10  page 1 of 1 - 41 of 41 events
ok   D11  surface coverage=100.00% diagnostic evidence=Partial evidence
ok   D12  background-scan=Malformed diagnostic evidence=Partial evidence
ok   D12-independent  a complete capture stays 'Established' while the scan page stays 'Malformed'
ok   D13  original execution disposition=succeeded
ok   D14  a document bound to another job, or naming a non-digest, is not admitted
ok   D15  an absent derived report leaves the original summary standing
ok   D16  a malformed derived report is never admitted to the positive cache
ok   D17  pending-defect count=unavailable
ok   D18  media verdict=Incomplete
ok   D19  the superseded answer did not replace the current one
ok   D20  projection requests before=2 after=2
passed: 22  failed: 0
```

| Witness | Requirement | Observed | Verdict |
|---|---|---|---|
| D01 | capability matrix reachable | rendered from the real projection | PASS |
| D02 | lifetime telemetry reachable | rendered | PASS |
| D03 | self-test history reachable | rendered | PASS |
| D04 | informational exceptions reachable | rendered | PASS |
| D05 | original acquisition classification visible | "As acquired — original classification" | PASS |
| D06 | corrected interpretation visibly distinguished | separate section stating it is distinct from the original classification | PASS |
| D07 | raw original receipt reachable by a real control | the control opened `/api/v1/diagnostics/<job>/receipt` | PASS |
| D08 | background-scan address histogram reachable | "LBA distribution" rendered | PASS |
| D09 | operating-time histogram reachable | "Operating-time distribution" rendered with minutes | PASS |
| D10 | event pagination reachable | `page 1 of 1 - 41 of 41 events` with pager controls | PASS |
| D11 | partial acquisition is not incomplete surface coverage | coverage `100.00%` beside diagnostic evidence `Partial evidence` | PASS |
| D12 | background-scan completeness is not diagnostic completeness | `Malformed` vs `Partial evidence`, independent at function level | PASS |
| D13 | a correctly bound derived report changes only its own presentation | original `execution` stays `succeeded` | PASS |
| D14 | a report bound to another job, or naming a non-digest, is refused | not admitted to the cache | PASS (see §4.1) |
| D15 | absent corrected report leaves a truthful original summary | original classification stands | PASS |
| D16 | malformed corrected report not admitted to the positive cache | not admitted | PASS |
| D17 | pending-defect count remains unavailable | `unavailable` | PASS |
| D18 | no new media verdict is produced | `Incomplete`, the surface verdict, unchanged by the derived panel | PASS |
| D19 | selection/load change rejects a stale response | the superseded answer did not replace the current one | PASS |
| D20 | repeated opening does not create unbounded requests | request count unchanged (`2` → `2`) | PASS |

### 4.1 Scope boundary recorded, not smoothed over

`D14` originally asserted that a *well-shaped but wrong* receipt digest is refused
by the frontend. Executing it showed the opposite, and correctly so:
`diagCacheAdmissible()` checks the **job binding** and the **digest shape**
(sixty-four lowercase hex characters), because `diagDigestShape()` documents that
the frontend holds no copy of the receipt bytes and must not claim to have
verified the digest cryptographically. Digest **equality** is the server's
authority; the client cannot establish it. D14 therefore now pins the two
properties the frontend does own (job binding, digest shape), and digest equality
is carried to the live served check in W7 instead of being asserted here.

## 5. Cache and bounded-acquisition contracts conserved

- the 24-entry frontend LRU (`diagCache`, `diagCacheLimit`) and its
  least-recently-used eviction are untouched;
- positive admission still requires `available===true` and the requested job
  identity for an original, and `state==="bound"` plus job binding plus digest
  shape for a derived document;
- a refused, absent, malformed or unbound answer is presented but never retained,
  so a transient negative cannot become permanent (D15, D16);
- `appendDiagnosticPanel` keeps its own generation counter, so a superseded load
  cannot overwrite the current one (D19);
- the page, the interpretation choice and the expanded/collapsed state of each
  control survive a refresh (`ui.diagPage`, `ui.diagChoice`, `ui.open`);
- the events route is the paginated projection, and `/receipt` is reached only
  through the explicit control (D07) — never by the projection loader.

## 6. W2 acceptance state

```
C1-AC10 PREDECESSOR_CAPABILITY_MATRIX_RECONCILED          PASS
C1-AC11 ALL_ESTABLISHED_DIAGNOSTIC_CAPABILITIES_REACHABLE PASS
C1-AC12 ORIGINAL_AND_DERIVED_EVIDENCE_DISTINCT            PASS
C1-AC13 DIAGNOSTIC_COMPLETENESS_DIMENSIONS_DISTINCT       PASS
C1-AC14 BOUNDED_RAW_EVIDENCE_ACCESS                       PASS
C1-AC15 DIAGNOSTIC_CACHE_CONTRACT_CONSERVED               PASS
C1-AC16 DIAGNOSTIC_WITNESSES_NON_VACUOUS                  PASS (see 07-non-vacuity.md)
```

Underlying execution evidence: the transcript in §4, produced by
`tests/operational/dashboard_witness/run_diagnostic_witness.sh`.
