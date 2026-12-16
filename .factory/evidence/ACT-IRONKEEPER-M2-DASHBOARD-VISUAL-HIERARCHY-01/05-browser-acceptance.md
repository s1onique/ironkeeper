# 05 — Browser acceptance

```text
BROWSER_ACCEPTANCE=PENDING_OPERATOR
```

No authorised browser automation exists in this environment: the workstation
has no node, no Playwright and no headless browser. JavaScriptCore with a DOM
shim was used to execute the real embedded script, but the ACT is explicit that
JavaScriptCore or a DOM shim does not establish real visual layout, focus, DOM
lifecycle or CSP enforcement. Real-browser evidence was therefore not obtained
and is not claimed.

Screenshots: **none captured**. The `screenshots/` directory is intentionally
absent rather than filled with mockups.

## UX01–UX22 dispositions

| ID | Disposition | Basis |
|---|---|---|
| UX01 | PASS | fleet counters read from the real projections executed against the real document |
| UX02 | PASS | attention-first ordering executed; reversing `deviceOrderRank` moved the head from `sdj` to `nvme0n1`, so the check discriminates |
| UX03 | PASS | cards render each field once; duplicates live in the detail region |
| UX04 | PASS (structural) | `align-items:start` plus zero evidence blocks inside cards; rendered pixel height PENDING_OPERATOR |
| UX05 | PASS | grid and list draw from one filtered population; equivalence executed |
| UX06 | PASS | sort, filters and view mode survive a compatible refresh |
| UX07 | PASS | detail opens for the exact selected identity |
| UX08 | PASS | replacement device did not inherit stale detail; stable identity authoritative |
| UX09 | PASS | all four tabs expose applicable evidence |
| UX10 | PASS | coverage and media verdict rendered from separate fields |
| UX11 | PASS | unavailable observations stay unavailable; never zero |
| UX12 | PASS | historical observations labelled historical |
| UX13 | PASS | corrected interpretation visually distinguished and labelled |
| UX14 | PASS | background acquisition distinguished from surface coverage |
| UX15 | RETAINED-NOT-RE-EXERCISED | unchanged code plus passing document assertions; not claimed as freshly executed |
| UX16 | RETAINED-NOT-RE-EXERCISED | terminal precedence assertions pass; behaviour not re-exercised end to end |
| UX17 | RETAINED-NOT-RE-EXERCISED | no diagnostic surface progress bar by construction |
| UX18 | PASS | bounded raw evidence access |
| UX19 | PARTIAL | tab roles, roving tabindex, arrow/Home/End and focus restoration executed; visible focus ring needs a browser |
| UX20 | UNEXECUTED | PENDING_OPERATOR |
| UX21 | UNEXECUTED | console/CSP/network behaviour PENDING_OPERATOR |
| UX22 | PASS | attention device appears before ordinary inventory, above the fold by ordering |

## Large-response witness

```text
HISTORICAL_LARGE_RESPONSE_EVIDENCE=CONSERVED
FINAL_SUBJECT_LARGE_RESPONSE_RESERVING=NOT_EXECUTED
```

The 2048-event / 41-page fixture was **not executed**: the existing fixture
generator was not available in this environment. This is a declared residual
limitation. It is not a PASS and not a gate waiver, and no synthetic substitute
was presented as recovered physical evidence.

## What the operator should check first

1. Card geometry at 1440×900 and 1280×800 — assessed and unassessed cards must
   share one footprint.
2. `sdj` discoverability without scrolling past fourteen unassessed devices.
3. The four tabs by keyboard only: arrows, Home, End, and focus returning to the
   invoking control on close.
4. Reflow at 768×1024 and 390×844 — no uncontrolled page-wide horizontal scroll.
5. Console and CSP: no violations, no external requests.
