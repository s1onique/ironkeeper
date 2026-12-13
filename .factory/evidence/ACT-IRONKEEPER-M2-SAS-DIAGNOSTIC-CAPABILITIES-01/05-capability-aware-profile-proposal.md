# 05 — `sas-used-v2`: capability-aware media qualification (PROPOSED)

Status: **proposed — operator approval required before activation.**
Profile identifier: `sas-used-v2`. Predecessor: `sas-used-v1`
(`irk-media-qualification-policy-1`), which remains the only active profile.
This document proposes policy; nothing here activates it, and no observation
produced by this ACT changes any `sas-used-v1` verdict.

## 1. Why a successor is needed

`sas-used-v1` makes the dedicated pending-defect count a **mandatory gauge**
observed at both points of a surface scan. In `job-20261213T153619Z-0001`
(WWN `naa.5000c50059ad07db`) the gauge was unavailable at both points and the
profile returned `INCOMPLETE`, which was correct. The successor must keep that
discipline while answering two questions the predecessor cannot: is the
capability **absent by design**, or is the observation **missing for a
fixable reason**; and, if genuinely absent, which **explicitly scoped**
alternative is strong enough, and what does it fail to prove.

## 2. Evidence dimensions (independent, never summed)

| # | Dimension | Source | Independent because |
|---|---|---|---|
| 1 | Surface readability | campaign coverage | a read is not a diagnostic log |
| 2 | Device-reported health | smart status / IE log | the device's opinion, not a measurement |
| 3 | Grown defect stability | grown list, baseline vs final | never substitutes for pending defects |
| 4 | Error-counter stability | read/write/verify logs | cumulative history, not campaign damage |
| 5 | SAS transport stability | 8 PHY counters | a link fault is not a medium fault |
| 6 | Thermal behaviour | temperature log | a gauge, not an error |
| 7 | Pending-defect assessment | dedicated `0x15/0x01` | the quantity the predecessor made mandatory |
| 8 | Background-scan evidence | `0x15/0x00` | a different question with a different answer |
| 9 | Lifetime diagnostics | `0x0e`, `0x06`, `0x02/0x03/0x05` | history, not deterioration |
| 10 | Extended self-test history | `0x10`, read only | recorded past, no test started now |
| 11 | Diagnostic completeness | the diagnostic document | says what was asked, not what was found |

Execution lifecycle, media assessment, evidence durability and storage
admission stay four separate things (ADR-0018).

## 3. Decision table (proposed)

| Evidence condition | Proposed treatment |
|---|---|
| Dedicated count observed at both required points | Evaluate the actual values; zero and positive are both conclusions |
| Positive pending-defect count | Adverse media evidence, whatever the surface read showed |
| Dedicated capability explicitly unsupported (command-specific sense, raw evidence preserved) | The dimension is `not_applicable_by_capability`; consider §4. Never `pass` |
| Advertised but collection failed | Incomplete evidence: the capability is not absent, the observation is |
| Capability unknown (transport failure, timeout, permission denial) | Incomplete evidence |
| Dedicated response malformed or truncated | Incomplete evidence |
| Valid background-scan evidence with unresolved defects | Adverse media evidence |
| Background-scan evidence valid but incomplete | Conditional at best; never a substitute for the count |
| No dedicated capability and no adequate alternative | Incomplete evidence |
| Surface read succeeds but diagnostic evidence is missing | **No automatic full media acceptance** |

## 4. The alternative-evidence path (only when the page is unsupported)

Admissible only if **all** hold:

1. **Scope** — it states which failure mode it can reveal (blocks the device
   has found, not blocks it has not looked at).
2. **Timing** — its timestamps bracket the surface read, or the proposal is
   explicitly a **current-state only** assessment.
3. **Completeness** — the page is complete (not truncated) and the capability
   is `observed_unsupported` with command-specific sense preserved, not
   merely "no data".
4. **Limitation** — it does **not** claim to be the pending-defect count.
   Background-scan events record what a scan found, on its own schedule and
   coverage; they are semantically different.

## 5. What the profile must not do

* No universal threshold for lifetime corrected-error counts.
* A decreasing counter is a **discontinuity** (reset, wrap, replacement),
  never negative growth.
* No unknown becomes a zero; no missing capability becomes a pass.
* No dependency on the unimplemented multi-device authority architecture.

## 6. Historical reassessment (the `sdj` campaign)

A later diagnostic observation may **supplement** the completed campaign only
as a **new evidence object**, never as a rewrite:

* it references the immutable terminal receipt by digest
  (`job-20261213T153619Z-0001`) and the new diagnostic report by digest;
* it re-establishes the stable medium identity (WWN `naa.5000c50059ad07db`,
  serial `6XS362L10000B2399EB6`, key `8:144`, registration at observation);
* it preserves the scan's own baseline/final timestamps and states the new
  observation's actual timestamp separately;
* it states which conclusions concern the **original scan** and which concern
  the **current diagnostic observation**;
* it distinguishes a missing historical baseline from a newly observed
  current value, and **never fabricates** a baseline or final pair;
* it preserves the original `INCOMPLETE` verdict, which is not re-opened;
* because `sas-used-v1`'s pending-defect criterion requires **paired**
  observations around a surface scan, a later single diagnostic command
  **cannot** satisfy it. The supplement is therefore labelled
  **current-state only**, and it cannot convert the historical verdict.
