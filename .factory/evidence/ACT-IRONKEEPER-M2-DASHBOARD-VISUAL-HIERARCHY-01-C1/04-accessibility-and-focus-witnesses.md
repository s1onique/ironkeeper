# 04 — Accessibility and focus lifecycle (F05, F06, W3)

Subject: the embedded document in `src/ironkeeper/service/dashboard.nim`, with
the witness shim in `tests/operational/dashboard_witness/frontend_shim.js`.

## 1. F05 reproduced — focus restoration targeted a non-focusable card

Pre-correction `closeDetail()`:

```js
var id="device-"+String(previous||"").replace(/[^A-Za-z0-9_-]/g,"-");
var target=document.getElementById(id);
if(!target&&document.querySelector){target=document.querySelector("#devices .card")}
if(target&&target.focus){target.focus()}
```

`device-<key>` is a `div.card`, and so is `#devices .card`. A `div` without a
`tabindex` cannot take focus, so `focus()` on it does nothing and the focus stays
where the removal left it — in a browser, on `document.body`. The fallback was
worse than nothing: when the original card was gone it aimed at *the first card in
the grid*, which is an unrelated device.

Reproduction: with the DOM shim's `focus()` recording the target, a close from a
grid card left the activation target non-existent, and the pre-correction code had
no attribute that identified the invoking control at all — so no restoration could
have been correct. Disposition: **REPRODUCED_CORRECTED**.

## 2. The corrected focus lifecycle

1. Every opening control names the device by its **stable identity**
   (`data-device-key`): the grid card's `View details`, the attention band's
   `View details`, the list-mode device button, and the operation-navigation
   control on a busy card.
2. `selectDevice()` records the invoking control, and only when that control names
   the same identity that is being selected.
3. `closeDetail()` calls `restoreDetailFocus(previous, opener)`, which restores in
   exactly three steps:

| Step | Target | Guard |
|---|---|---|
| 1 | the original invoking control | it is still connected to the document **and** still names the device that was open |
| 2 | that device's control in the current view | found by stable identity (`[data-device-key="…"]`), never by kernel name |
| 3 | documented focusable fallback | the first filter control (`#filters .chip`), a real `button` |

A card is never a target, a detached node is never a target, and the body is never
an intended target.

## 3. F06 reproduced — inactive tabs named panels that did not exist

Pre-correction `selectTab()` wrote `host.textContent=""` and then created **one**
panel for the selected tab only. Every tab carried
`aria-controls="detail-panel-<name>"`, so three of the four references named
nothing whenever a different tab was selected. Disposition:
**REPRODUCED_CORRECTED**.

Correction: the four panel containers are created once, when the detail region is
built, and never removed. A tab that is not selected has an empty, hidden panel
with `hidden` set and `tabIndex=-1`; the selected tab's panel is the only visible
one and the only one that is populated. The association is satisfied by the
container, so no evidence is preloaded to satisfy ARIA.

Roving tabindex is preserved: exactly one tab has `tabIndex=0`, the rest `-1`, and
arrow/Home/End navigation moves both the selection and the focus.

## 4. Refresh-safe interaction (W3.2)

The three-second refresh rebuilds the inventory and, when a device is open, the
detail region. Two mechanisms keep the operator's place:

- the inventory refresh preserves the selected identity, the grid/list mode, the
  filters, the ordering and the open detail (all in `ui`, re-applied on render);
- the detail rebuild preserves the focused control through a **focus key**:
  `focusSignature()` records `data-focus-key` before the rebuild and
  `restoreFocusSignature()` re-applies it afterwards. Tab buttons carry
  `tab:<name>` and the event pager carries `events-prev` / `events-next`.

A key with no surviving equivalent is not invented: focus is left where the browser
puts it. The incumbent generation guard is unchanged, and no second refresh loop
was introduced.

## 5. Keyboard-operable navigation (W3.4)

The active-operation navigation was a `span.link` with `role="button"` and
`tabindex="-1"`: reachable by pointer only. It is now a real `button` with
`type="button"`, an `aria-label`, and the device's stable identity attached, so
device→operation navigation is operable from the keyboard and the focus lifecycle
can still find it. No operation-starting, cancel or destructive control was added.

## 6. Witness results (C1-AC17 … C1-AC20, C1-AC22)

Executed with `tests/operational/dashboard_witness/run_accessibility_witness.sh`,
which runs the asset extracted from `src/ironkeeper/service/dashboard.nim` with the
recovered shim. Actual transcript:

```
ok   K01  restored to a BUTTON naming wwn:naa.A
ok   K02  restored to wwn:naa.A
ok   K03  restored to wwn:naa.B
ok   K04  restored to wwn:naa.A
ok   K05  fallback is a filter control: transport
ok   K06  replacement control was not focused; focus key=null
ok   K07  filter focus preserved across a refresh
ok   K08  tab focus restored to tab:surface
ok   K09  pagination focus restored to events-next
ok   K10  4 tabs, every aria-controls target exists
ok   K11  4 panels, every aria-labelledby target exists
ok   K12  1 selected, 1 visible
ok   K13  ArrowRight selected tab:surface
ok   K14  End->tab:evidence Home->tab:overview
ok   K15  requests after first open=1, after re-activation=1
ok   K16  operation control tag=BUTTON type=button
passed: 16  failed: 0
```

| Witness | Requirement | Observed | Verdict |
|---|---|---|---|
| K01 | grid opener restores focus on close | a `BUTTON` naming `wwn:naa.A` | PASS |
| K02 | list opener restores focus on close | `wwn:naa.A` | PASS |
| K03 | attention opener restores focus on close | `wwn:naa.B` | PASS |
| K04 | operation-origin navigation restores a valid target | `wwn:naa.A` | PASS |
| K05 | removed device uses documented fallback | the first filter control (`transport`) | PASS |
| K06 | replacement device does not inherit focus identity | no device key; fallback chosen | PASS |
| K07 | refresh preserves filter focus | same chip still focused | PASS |
| K08 | refresh preserves tab focus | `tab:surface` restored | PASS |
| K09 | refresh preserves pagination focus | `events-next` restored | PASS |
| K10 | all `aria-controls` targets exist | 4 tabs, all resolve | PASS |
| K11 | all `aria-labelledby` targets exist | 4 panels, all resolve | PASS |
| K12 | exactly one selected tab and visible panel | 1 and 1, and they agree | PASS |
| K13 | arrow navigation follows tab order | `ArrowRight` → `tab:surface` | PASS |
| K14 | Home and End work | `End` → `tab:evidence`, `Home` → `tab:overview` | PASS |
| K15 | tab activation issues no duplicate evidence requests | 1 request, unchanged on re-activation | PASS |
| K16 | operation navigation is keyboard operable | real `BUTTON`, `type=button` | PASS |

## 7. Shim fidelity — what had to be corrected before the witnesses could be trusted

Three gaps were found by running the population. Each was a defect of the *shim*,
and each mattered, because a shim that is kinder than a browser manufactures
passes:

1. `hasAttribute` was absent, so the dashboard's own control classification threw
   and the harness never reached the witnesses.
2. `document.createTextNode` was absent, so the fleet metric could not be rendered.
3. **the important one**: `textContent=""` cleared `childNodes` but left every
   removed child's `parentNode` pointing at its old parent, and the selector engine
   understood only bare `#id`, `.class` and tag selectors. That combination let a
   *detached* control pass as "still connected", which is precisely the withdrawn
   predecessor claim ("a shim preserving detached nodes proves focus conservation").
   The shim now detaches children on removal and resolves attribute and
   descendant-compound selectors, so `stillConnected()` and
   `[data-device-key="…"]` are exercised as a browser would exercise them.

After that correction K01–K03 pass through the **stable-identity equivalent** in
the rebuilt view, not through a resurrected stale node; K05 falls back to the
documented filter control because the attribute selector no longer matches a
detached card.

## 8. Real-browser limitation (C1-AC21)

A DOM shim establishes *logic* properties: which control is chosen, which
association resolves, which tab is selected, which request is issued. It does
**not** establish:

- real-browser focus behaviour (that `focus()` on the chosen control actually moves
  the activation focus, including across a rebuild);
- layout, hit-target size and overflow;
- visible focus indication (contrast of the focus ring);
- the accessibility tree a screen reader consumes.

Those remain unobserved by this ACT and are carried in the operator checklist
(B16–B19, B22–B24) as `PENDING_OPERATOR`. No claim of browser acceptance is made
here.

## 9. W3 acceptance state

```
C1-AC17 FOCUS_TARGET_LOGIC_CORRECTED          PASS
C1-AC18 REFRESH_INTERACTION_CONSERVATION      PASS
C1-AC19 ARIA_ASSOCIATIONS_VALID               PASS
C1-AC20 KEYBOARD_NAVIGATION_LOGIC_QUALIFIED   PASS
C1-AC21 REAL_BROWSER_LIMITATION_RECORDED      PASS (see §8)
C1-AC22 ACCESSIBILITY_WITNESSES_NON_VACUOUS   PASS (see 07-non-vacuity.md)
```

Underlying execution evidence: the transcript in §6, produced by
`tests/operational/dashboard_witness/run_accessibility_witness.sh`.
