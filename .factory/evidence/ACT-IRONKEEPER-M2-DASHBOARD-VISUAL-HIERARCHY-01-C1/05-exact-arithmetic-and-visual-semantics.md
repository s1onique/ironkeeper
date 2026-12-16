# 05 — Exact capacity arithmetic and visual semantics (F07, W4)

Subject: the embedded document in `src/ironkeeper/service/dashboard.nim`.

## 1. F07 reproduced — binary floating-point accumulation

Pre-correction `renderFleet()`:

```js
var rawBytes=0,withCapacity=0,withoutCapacity=0;
lastDevices.forEach(function(d){
 var c=Number(d.capacity_bytes);
 if(known(d.capacity_bytes)&&isFinite(c)&&c>0){rawBytes+=c;withCapacity++}
 else{withoutCapacity++}});
var tib=rawBytes/1099511627776,tb=rawBytes/1e12;
```

Two independent defects:

1. every published byte count was converted to a `Number` **before** summation, and
   the running total was a `Number`. A byte count passes 2^53 (9,007,199,254,740,992)
   as soon as the fleet holds a few devices, and from that point the sum silently
   loses low-order bytes. `Number("9007199254740993") + 1` evaluates to
   `9007199254740992` — the addition loses the byte it was given.
2. a capacity that was **not** a valid count (`"12.5"`, `"-3"`, `"1e9"`) was either
   silently coerced or counted as "no capacity", and the partial population was
   disclosed only in a `title` tooltip.

Disposition: **REPRODUCED_CORRECTED**.

## 2. The corrected arithmetic

The total is an exact decimal string from the first byte to the last; no
floating-point value ever stands between the published counts and the total.

| Helper | Contract |
|---|---|
| `exactCountText(v)` | a byte count only when `v` is a non-negative integer in decimal representation; `"12.5"`, `"-3"`, `"1e9"`, `""` are refused |
| `exactAddText(a,b)` | schoolbook decimal addition on two validated strings |
| `halveText(t)` | exact division by two, remainder carried |
| `exactTiBHundredths(t)` | `floor(total / 2^40 * 100)` by halving the scaled string forty times — truncation, never an overstatement |
| `tibTextFromHundredths(h)` | pure string formatting of the exact hundredths; no `Number` conversion of the total |

The metric now states, where it is read:

```
raw capacity - observed for 14 of 15 devices
```

and its `title` carries the **exact** byte total (`accumulated exactly
(<total> bytes)`), the number of devices that published no capacity, and the number
excluded as not a non-negative integer. A partial population is therefore visible in
the main metric, not hidden in a tooltip, and the label says `raw capacity` — never
usable, RAID or pool capacity.

## 3. Witness results (C1-AC23 … C1-AC26)

Executed with `tests/operational/dashboard_witness/run_arithmetic_witness.sh`, which
runs the asset extracted from `src/ironkeeper/service/dashboard.nim`. The capacity
values are synthetic counts chosen at and beyond the double-precision boundary; they
are fixtures, not observations of any device. Actual transcript:

```
ok   N01  two 1 TiB devices -> 2.00 TiB
ok   N02  exact=9007199254740994 float=9007199254740992
ok   N03  sum=18014398509481989
ok   N04  raw capacity - observed for 1 of 2 devices
ok   N05  1.00 TiB / raw detected capacity over 1 of 4 devices, accumulated exactly (1099511627776 by
ok   N06  1 TiB -> 1.00, 2 TiB + 1 byte -> 2.00
ok   N07  raw capacity - observed for 1 of 2 devices
ok   N08  coverage=100.00% verdict=Incomplete
ok   N09  attention sas badge=pill t-sas nvme badge=pill t-nvme
NOTE N10  the transport-colour contrast witnesses are Nim unit tests
NOTE N10  (tests/unit/dashboard_badge_tests.nim) executed by gate_build_test;
NOTE N10  they are NOT re-implemented here and are PENDING_GATE, not PASS.
passed: 9  failed: 0
```

| Witness | Requirement | Observed | Verdict |
|---|---|---|---|
| N01 | exact accumulation for ordinary capacities | two 1 TiB devices → `2.00 TiB` | PASS |
| N02 | exact accumulation above `Number.MAX_SAFE_INTEGER` | exact `9007199254740994`; the float path would give `9007199254740992` | PASS |
| N03 | several capacities whose sum exceeds safe precision | `18014398509481989` | PASS |
| N04 | missing capacity produces an explicit partial-population label | `raw capacity - observed for 1 of 2 devices` | PASS |
| N05 | invalid decimal representation does not enter the sum | only the valid `1 TiB` counted; three invalid values excluded and counted | PASS |
| N06 | display rounding conserves the underlying exact total | `1 TiB` → `1.00`; `2 TiB + 1 byte` → `2.00` (truncation, not inflation) | PASS |
| N07 | raw detected capacity is not labelled usable capacity | label starts `raw capacity`, contains no `usable`; title states `not usable pool capacity` | PASS |
| N08 | full coverage with `INCOMPLETE` remains two independent facts | `coverage=100.00%`, `verdict=Incomplete` | PASS |
| N09 | transport colours remain independent of status | an attention-flagged SAS device still gets `pill t-sas`; `nvme` → `pill t-nvme` | PASS |
| N10 | existing contrast witnesses remain green | **PENDING_GATE**: `tests/unit/dashboard_badge_tests.nim` is the oracle and is executed by `gate_build_test` at W6; it was not re-implemented here | PENDING_GATE |

### 3.1 A defect found by the witness population

N08 exercised `buildOverview()` on a device that has surface evidence and **no**
diagnostic evidence, and the real script threw:

```
TypeError: null is not an object (evaluating 'diagnosticChosen.execution_state')
```

The new Overview rows I added for F08 read `diagnosticChosen.execution_state`
guarded by the *surface* collection's `established` flag. With surface evidence
present and no diagnostic selection, the guard was true and the dereference failed.
It is now guarded by `diagnosticChosen` itself. The three earlier populations were
re-run afterwards and still pass unchanged (S 13/0, D 22/0, K 16/0), so the fix did
not move any other property.

This is recorded rather than quietly repaired because it is exactly the case the ACT
predicts: a presentation correction can introduce a new defect, and only execution
finds it.

## 4. Visual-semantics reconciliation

The documented colour contract is unchanged and the existing class selection was
inspected against it rather than redesigned.

| Colour | Meaning | Where it is decided |
|---|---|---|
| Green | established positive result or successful execution | `verdictClass()` for `SURFACE_ATTESTED`; operation `ok` pill for a terminal success |
| Amber | evidence limitation or attention | `verdictClass()` for `INCOMPLETE`/`CONDITIONAL`; attention band and `warn` tones |
| Red | established adverse condition or execution failure | `verdictClass()` for `REJECTED`/`REFUSED`/`CANCELLED`; failed/refused operation pill |
| Blue | active operation or informational measurement | the `active` operation card and the `active` fleet metric |
| Grey | unassessed, unavailable or not applicable | `dim` verdict class and every `unavailable` cell |

Transport colours are a **separate** axis: `transportBadge()` maps only the protocol
(`t-sas`, `t-sata`, `t-nvme`, `t-unknown`) and never reads a verdict, an attention
flag or an operation state (N09).

The coverage meter and the media verdict were reconciled with this contract: a full
coverage bar is coverage — an informational measurement — and never renders as a
green success. The verdict is its own row with its own class, so
`100.00%` beside `INCOMPLETE` reads as one complete read and one incomplete verdict
(N08), not as a clean bill of health. No composite health score and no fitness
ranking was introduced, and the stylesheet was not redesigned.

## 5. W4 acceptance state

```
C1-AC23 EXACT_CAPACITY_ARITHMETIC             PASS
C1-AC24 PARTIAL_CAPACITY_POPULATION_VISIBLE   PASS
C1-AC25 COVERAGE_AND_VERDICT_VISUALLY_DISTINCT PASS
C1-AC26 NUMERIC_WITNESSES_NON_VACUOUS         PASS (see 07-non-vacuity.md)
```

`N10` is `PENDING_GATE` and is not counted as a pass; it is settled by
`gate_build_test` at the frozen subject in W6, where
`tests/unit/dashboard_badge_tests.nim` measures the transport colours against the
declared theme.

Underlying execution evidence: the transcript in §3, produced by
`tests/operational/dashboard_witness/run_arithmetic_witness.sh`.
