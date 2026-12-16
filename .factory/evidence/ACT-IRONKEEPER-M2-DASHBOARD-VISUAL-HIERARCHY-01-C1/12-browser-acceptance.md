# 12 — Operator browser acceptance (W8)

## 1. State

```
BROWSER_ACCEPTANCE=PENDING_OPERATOR
BROWSER_ACCEPTED=false
PRODUCTION_DEPLOYMENT_AUTHORISED=false
```

No real browser was exercised. Every B-property below is therefore **unobserved**,
not passed. The JavaScriptCore witnesses establish logic properties only; they cannot
establish layout, visible focus indication, reflow or accessibility-tree correctness,
and no screenshot is supplied because none was taken.

## 2. The exact candidate to accept

| Property | Value |
|---|---|
| URL | `http://127.0.0.1:19188/` |
| executable | `/root/ironkeeper-staging/9d86f0ca06ac0c7e971c5164d961f6b8e0c101e8/ironkeeper` |
| SHA-256 | `0a81b1599a0a5684b079c7d21493da1cab19d4d6d4c247a03ed5d667d53ae8bd` |
| build ID | `eeb9ae5d20f9d5c17f84f08a522685a63ba1245d` |
| embedded subject | `9d86f0ca06ac0c7e971c5164d961f6b8e0c101e8` |
| variant | production, `source_qualified=true` |

Comparison partner: `http://127.0.0.1:19187/` (qualified predecessor, subject
`ed9d1adca508b9cab1fb87384a984d79229a2792`). Production `9187` is not part of this
comparison and must not be touched.

## 3. Access

```sh
ssh -N -o ExitOnForwardFailure=yes \
  -L 19187:127.0.0.1:19187 \
  -L 19188:127.0.0.1:19188 \
  root@192.168.50.201
```

Then open `http://127.0.0.1:19188/` and `http://127.0.0.1:19187/` side by side.

## 4. Acceptance checklist — all unobserved

| ID | Observation | State |
|---|---|---|
| B01 | Attention-requiring device immediately discoverable | PENDING_OPERATOR |
| B02 | Compact unassessed cards | PENDING_OPERATOR |
| B03 | Assessed device does not stretch neighbouring cards | PENDING_OPERATOR |
| B04 | Grid/list population equivalent | PENDING_OPERATOR |
| B05 | Filters and ordering work | PENDING_OPERATOR |
| B06 | Detail opens for the intended stable identity | PENDING_OPERATOR |
| B07 | Four tabs usable | PENDING_OPERATOR |
| B08 | Surface direct-I/O evidence visible | PENDING_OPERATOR |
| B09 | Coverage and verdict clearly separate | PENDING_OPERATOR |
| B10 | Original and corrected diagnostic evidence distinguishable | PENDING_OPERATOR |
| B11 | Pending-defect count shown truthfully | PENDING_OPERATOR |
| B12 | Capability matrix and lifetime telemetry accessible | PENDING_OPERATOR |
| B13 | Self-test and informational exceptions accessible | PENDING_OPERATOR |
| B14 | Histograms and pagination accessible | PENDING_OPERATOR |
| B15 | Raw original receipt accessible | PENDING_OPERATOR |
| B16 | Keyboard tab navigation works | PENDING_OPERATOR |
| B17 | Visible focus indication | PENDING_OPERATOR |
| B18 | Focus restored on detail close | PENDING_OPERATOR |
| B19 | Focus preserved across refresh | PENDING_OPERATOR |
| B20 | Desktop layout at 1440x900 and 1280x800 | PENDING_OPERATOR |
| B21 | Reflow at 768x1024 and 390x844 | PENDING_OPERATOR |
| B22 | No recurring browser console exception | PENDING_OPERATOR |
| B23 | No CSP violation | PENDING_OPERATOR |
| B24 | No external network dependency | PENDING_OPERATOR |

## 5. What the operator should know before starting

Two properties are *known* not to hold on this candidate, so they should not be read as
new findings during acceptance:

1. **Paging is bounded by type, not by range** — `events/9999` and `events/-1` are
   served rather than refused (`events/abc` is a `400`). See `11-live-served-candidate.md` §3.1.
2. **The large-response roster is not reproduced** — the served fixture paginates in
   6–7-event pages, not the historical 2,048 events at 50 per page. See §3.2.

Both belong to a later decision, not to this acceptance.

## 6. Acceptance state

```
C1-AC51 BROWSER_CHECKLIST_COMPLETE        PASS (24 entries, each with its required observation)
C1-AC52 EXACT_CANDIDATE_ACCESS_ESTABLISHED PASS (§2/§3: digest-bound)
C1-AC53 BROWSER_ACCEPTANCE_STATE_TRUTHFUL  PASS (PENDING_OPERATOR, no PASS claimed)
```
