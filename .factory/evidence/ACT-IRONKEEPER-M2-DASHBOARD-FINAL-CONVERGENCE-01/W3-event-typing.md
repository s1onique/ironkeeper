# W3 — F25: exact event typing, field presence, and the actual HTTP campaign

ACT: ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01
Entry subject: `68219bd54dfa8f8932da7db7ae9242862236e5a7`
Incumbent machinery reused: `run_pagination_http_campaign.py` (its own
`roster_differences()`, `histogram_differences()` and PG01–PG21 population) and
the committed deterministic fixture `pagination-fixture.json`. No second
histogram oracle and no second campaign were created.

## W3.1 — The incumbent oracle's false equivalences reproduced (RED)

Driver: `probe_w3_event_typing.py`, which imports the campaign module and calls
the **actual** `roster_differences()`. Expectations are the fixture's own event
shape; only the member under test is changed.

```text
J01 expected=REFUSE observed=ADMIT MISMATCH :: expected index 0, served index false
J02 expected=REFUSE observed=ADMIT MISMATCH :: expected sense_key 0, served 0.0
J03 expected=REFUSE observed=ADMIT MISMATCH :: expected recovered false, served 0
J04 expected=REFUSE observed=ADMIT MISMATCH :: expected roster omits asc, served asc null
J05 expected=REFUSE observed=REFUSE OK :: expected asc 17, served asc absent
J06 expected=REFUSE observed=REFUSE OK :: expected index 0, served index "0"
J07 expected=ADMIT  observed=ADMIT  OK :: identical rosters
J08 expected=ADMIT  observed=ADMIT  OK :: identical rosters beyond the safe integer range
W3-PROBE-TOTAL cases=8 mismatches=4
```

Cause, in `roster_differences()`: `got.get(field) != want.get(field)`. Python's
`==` is representation-blind (`0 == False`, `0 == 0.0`, `False == 0`), and
`dict.get()` cannot distinguish an absent member from one that is present and
`null`. An expected roster that omitted a mandatory field therefore became an
acceptable oracle input, and an observed event could change representation —
the exact defect F25 records — while the comparison reported equality.

## W3.2 — Correction at the comparator

`EVENT_FIELD_TYPES` declares the authoritative type of every conserved field from
the producer's own vocabulary: `index`, `sense_key`, `asc`, `ascq` are integers;
`lba` and `accumulated_power_on_minutes` are exact decimal strings;
`reassign_status` is a closed-vocabulary string; `recovered` and `unresolved` are
Booleans. `roster_differences()` then establishes, per mandatory field, in this
order:

1. present in the expected roster (a missing expectation is refused as an
   invalid oracle input, never read as `None`);
2. expected value has the contract type (`type(x) is T`, so `True` is not an
   `int` and `0` is not a `bool`);
3. present in the observed event;
4. observed value has the contract type;
5. exact value equality.

Optional fields keep their own schema: this comparator covers the conserved
population only, and `dict.get()` is no longer used as a presence test anywhere in
it.

Observed after the correction:

```text
J01 … J04 REFUSE (mismatch reported as "has type bool/float/int, contract requires …")
J05 … J06 REFUSE (absent member / wrong type)
J07 … J08 ADMIT (identical rosters, including lba beyond 2^53 as an exact string)
W3-PROBE-TOTAL cases=8 mismatches=0
```

## W3.4 — The actual 2 048-event / 41-page campaign, repeated with the strict oracle

Subject served: `127.0.0.1:19188` on the lab host (`irk-c2-final.service`,
artifact sha256 `e0e8ecde…`, built from `e48c3f2a89`), reached from the
workstation through `ssh -L 19288:127.0.0.1:19188` — the campaign runs over real
HTTP/TCP, not against a projection function.

```text
$ python3 tests/operational/dashboard_witness/run_pagination_http_campaign.py \
    --base http://127.0.0.1:19288 --job job-20260101T000000Z-2048 \
    --fixture tests/operational/dashboard_witness/pagination-fixture.json
PG19 PASS the fixture is the independent authority for 2048 events over 41 pages
PG16 PASS all 41 pages were retrieved over actual HTTP
PG07 PASS every served page publishes the identity it served
PG01 PASS every full page serves exactly 50 events
PG02 PASS the final page serves exactly 48 events
PG18 PASS every served event equals the independent expectation field for field
PG08 PASS no event is duplicated across the served pages
PG09 PASS no event is omitted and the order is the roster order
PG10 PASS every served LBA is an exact decimal string
PG20 PASS the published lba distribution equals the independent expectation
PG21 PASS the published accumulated_power_on_minutes distribution equals the independent expectation
PG03/PG04/PG04b/PG05.*/PG06.* PASS refusals for negative, out-of-range and non-canonical lexemes
PG12/PG14 PASS unknown job and unknown receipt refused
PG13 NOT_ESTABLISHED no non-diagnostic job was supplied
passed: 23
failed: 0            (exit 0)
```

Conservation counters required by W3.4, each established by the witness named:

| Counter | Required | Observed | Witness |
|---|---|---|---|
| EXPECTED_EVENTS / OBSERVED_EVENTS | 2048 / 2048 | 2048 / 2048 (40×50 + 48) | PG19, PG01, PG02 |
| EXPECTED_PAGES / OBSERVED_PAGES | 41 / 41 | 41 / 41 | PG19, PG16 |
| MISSING_EVENTS | 0 | 0 | PG09 |
| DUPLICATE_EVENTS | 0 | 0 | PG08 |
| UNEXPECTED_EVENTS | 0 | 0 | PG07, PG16 |
| EVENT_TYPE_MISMATCHES | 0 | 0 | PG18 (exact type per field) |
| EVENT_VALUE_MISMATCHES | 0 | 0 | PG18 |
| FIELD_PRESENCE_MISMATCHES | 0 | 0 | PG18 (presence before value) |
| HISTOGRAM_MISMATCHES | 0 | 0 | PG20, PG21 |

`PG13` remains `NOT_ESTABLISHED` because no non-diagnostic job was supplied to
this invocation; it is reported as unestablished, not as a pass.

The expectations are the committed deterministic fixture, never the service
response: `load_expected()` refuses a fixture that does not declare itself
synthetic, so the roster cannot be derived from the answer it judges.

Boundaries of this observation, stated plainly:

- It qualifies the **served predecessor artifact** (`e0e8ecde` / `e48c3f2a89`)
  with the corrected oracle. It is not successor qualification; the successor
  built from this ACT must be re-campaign'd in W6 after the subject freeze.
- Restart conservation (before/after restart) is not claimed here; it belongs to
  W4.4/W6.3 and is not established by this table.

## W3 exit gate

- C210's proposition (exact LBA, types and actual published histogram semantics
  conserved) is now established by an oracle that distinguishes integer, Boolean
  and floating-point representations and refuses an incomplete expected roster.
- The predecessor did **not** return malformed event types, and this ACT does not
  claim it did: the defect was the comparator, and the served bytes pass the
  stricter comparator unchanged.
- The histogram oracle, its independent expectations and the pagination domain are
  conserved, not redesigned.

Remaining obligation for W3: re-execution of this same campaign against the frozen
successor (W6.3), plus restart conservation (W4.4).


`histogram()`, `histogram_differences()`, the buckets derived from the fixture,
the population cross-check, the boundary witnesses PG01–PG04b and the pagination
domain were not modified. The correction is confined to the event field
comparator.
