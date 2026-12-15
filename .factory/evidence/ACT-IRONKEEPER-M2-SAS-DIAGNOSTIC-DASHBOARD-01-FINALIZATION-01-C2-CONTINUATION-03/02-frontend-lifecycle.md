# W2 — Frontend lifecycle qualification (FL01–FL16 / L01–L16)

## Subject

The **actual production JavaScript asset**: the single `<script>` block of
`DashboardHtml`, re-extracted in this session from the current
`src/ironkeeper/service/dashboard.nim` through a compiled probe that prints
`DashboardHtml`. Nothing was hand-copied or rewritten.

```text
served document         85015 bytes, exactly 1 <script> block
served script           75700 bytes
served script sha256    f5ba400bc8bf8c4d2364afe67dbe875f32fa3e75bae0d0b07f08f1841f1b2696
```

That digest is byte-identical to the asset used for the F13 campaign, so the
F13 result and this one describe the same bytes.

## Harness

```text
frontend_shim.js  .factory/evidence/ACT-...-FINALIZATION-01/finalization-01/frontend_shim.js
served script     /tmp/served-script.js  (extracted from DashboardHtml)
witness           w2-lifecycle-witness.js (this directory)
runner            /System/Library/Frameworks/JavaScriptCore.framework/Versions/A/Helpers/jsc
raw log           w2-lifecycle-run.txt
```

No frontend logic is reimplemented. Every case calls production functions —
`appendDiagnosticPanel`, `openCorrectedInterpretation`, `renderDevices`,
`renderDetail`, `selectDevice`, `refresh`, `operationCard`, `terminalState`,
`diagCachePut/Get/Key` — and reads production state (`diagCache`,
`diagCacheOrder`, `ui`, `refreshGeneration`, `refreshing`). Deferred responses,
a deterministic clock and explicit completion ordering are supplied by the
established shim, not by the witness.

## Definition recovery

The predecessor recorded FL01–FL16 as `CARRIED_TO_W2` without definitions. The
consolidated property table in the ACT (L01–L16) is the authority; FL*n* and
L*n* name the same sixteen properties. Nothing was silently redefined, and no
property was dropped: 16 rows, 16 checks.

## Results — 16/16 PASS

| ID | Property | Result | Observed |
|---|---|---|---|
| L01 | Older detail cannot replace newer detail | PASS | newer applied+cached; older stale generation ignored |
| L02 | Older interpretation cannot replace newer | PASS | newer applied+cached; older ignored |
| L03 | Device A response cannot corrupt selected B | PASS | A confined to A's panel; B stays shown and selected |
| L04 | Replacement device does not inherit selection | PASS | `transient:8:32` dropped; nothing inherited |
| L05 | Stable selection survives compatible refresh | PASS | `wwn:CC` and its detail retained |
| L06 | Selected interpretation survives refresh | PASS | re-mount requests `/…/J-L06/interpretation` |
| L07 | Selected page survives refresh | PASS | re-mount requests `/…/J-L07/events/3` |
| L08 | Superseded derived refetched after TTL | PASS | expires at TTL, genuine re-request observed |
| L09 | Negative then valid response not poisoned | PASS | negative not retained; valid served |
| L10 | Cache hit updates LRU ordering | PASS | `A,B,C` → `B,C,A` |
| L11 | Cache hit does not renew TTL | PASS | hit at +3000 ms, null at +4500 ms |
| L12 | Eviction conserves cache and index | PASS | `cache=24 order=24`, six oldest evicted |
| L13 | Pagination after eviction/refetch | PASS | evicted page 2 refetched |
| L14 | Refresh remains single-flight | PASS | second refresh dropped (3/3 requests) |
| L15 | Timed-out/superseded refresh cannot overwrite | PASS | watchdog advanced generation; late answer not applied |
| L16 | Terminal receipt cannot regress to active | PASS | completed rendered `terminal`, not `active` |

Two harness defects were found and fixed **by observation**: L15 initially threw
because L14 deliberately leaves a refresh in flight, so L15's refresh was
correctly dropped and no deferred response existed; L15 now releases the prior
flight through the production watchdog. No production code was changed for W2.

## Scope limit (recorded, not glossed)

This is `JAVASCRIPT_LOGIC_QUALIFIED`. It does **not** establish real DOM
attachment, focus, layout, browser CSP enforcement or visual acceptance. Those
remain `REAL_BROWSER_INTERACTION_QUALIFIED` and belong to W7.
