# F05 — histogram-oracle counterexamples (H18–H24) and derived operating time

Subject: `da0543ff32ea161c8d5636c91826dbd7c9fd3e80` (tree
`c185543c138cb49eb37ddfca4c69c595fddfaed4`).
File under test: `tests/operational/w2_witness.py`.

Adjudicated on `ee87831` and again on `da0543f` — this record describes the
final state. Every value below was printed by the oracle itself; nothing here
is asserted from reading the source alone.

## Method

`partition_failures()`, `time_partition_failures()` and `_event_failures()` are
pure functions. A probe imported the **production module**, built a valid basis
from the module's own `expected_partition()` convention, altered exactly one
property, and asked the verifier whether it accepted the altered document. No
check was reimplemented.

Field names were taken from the producer
(`src/ironkeeper/service/diagnostic_view.nim:688-769`), not invented.

## Results

| Witness | Defect on the entry subject | Corrected behaviour observed |
|---|---|---|
| H18 | `lba_partition_mode` was only a branch selector, so any unrecognised string fell through to the observed-range branch and was accepted | refused: "states the unknown LBA partition mode 'bogus_mode'; the convention defines only medium_geometry, observed_range" |
| H19 | `bucket_count` was guarded by `if declared is not _MISSING and …`, so an absent count was tolerated | refused: "publishes no bucket_count, so it does not state how many intervals it claims" |
| H20 | a medium-geometry partition was verified against the domain the document asserted about itself | refused: "claims a medium-geometry partition and no independently established geometry is available to verify it" |
| H21 | `operating_time_partition_mode` was never read | refused: "states the operating-time partition mode 'bogus'; the convention defines only observed_range for accumulated minutes" |
| H22 | `operating_time_bucket_count` was never read | refused: "publishes no operating_time_bucket_count" |
| H23 | `operating_time_unparsed` was never read | refused: "publishes no operating_time_unparsed count" |
| H24 | — | **DISPROVEN AS ALREADY ESTABLISHED.** `roster_failures()` already reconciles `lba_unparsed` against the addresses the receipt could not parse. A presence check was added inside `partition_failures()`, then **removed** on recognising the pre-existing control, because duplicating an established invariant is forbidden. The removal is documented in a comment at that site. |

Valid converses returned `[]` (accepted) for both the LBA and operating-time
distributions, so the tightenings do not reject correct documents.

**H20 fail-closed consequence, recorded rather than hidden:** `partition_failures`
is called from `roster_failures` without geometry, and production emits only
`observed_range`, so no valid production document is refused. A genuine
medium-geometry document cannot yet be *accepted*, because no caller supplies
independent geometry. That is the intended fail-closed posture.

## Derived operating time

`_event_failures()` computed the derivation and guarded the whole comparison with
`if derived is not None:`. When the source minute count was absent, non-numeric
or negative, the check was **skipped entirely**, so a served event could assert
any `accumulated_power_on_hours` / `accumulated_power_on_remainder_minutes` with
no derivation behind it.

Corrected: when the source is not derivable the served event must assert
neither member, and asserting one is reported as
"asserts <member>=<value> although the receipt holds no derivable minute count".

Observed 7/7: `3660 → 61h/0m` and `59 → 0h/59m` accepted; absent, non-numeric
and negative sources with fabricated hours refused; `60/60 from 3660` refused
with "the convention requires '61'/'0'"; omitted derived members refused while
the source *is* derivable.

## Regression I caused, and fixed

The first run after these edits produced **32 PASS / 6 FAIL**:
H13, H14 (accepted), H14 (omitted domain end), H15 (accepted), H15
(unaccounted), H15 (miscounted). Two causes, both recorded here rather than
masked:

1. `_basis_document()` omitted `operating_time_partition_mode` and
   `operating_time_unparsed`, which production **always** emits
   (`diagnostic_view.nim:738,769`). The new mandatory checks therefore
   correctly rejected the oracle's own basis. The basis was fixed, not the
   checks.
2. The geometry controls relied on geometry the document asserted about itself.
   `geometry` is now threaded `roster_failures → partition_failures`, and those
   six controls pass an explicit independent geometry (`(0, max(...))`, `(low,
   high)`, `(0, 11)`). H20 was **not** weakened.

Final state: **38 PASS, 0 FAIL, exit 0** across E01–E15 and H01–H17 with
`python3 -m py_compile` clean.

## NOT EXECUTED

FL01–FL16 were not executed. The lifecycle campaign is driven by
`w2_witness.py main()`, which exits 2 without `IRONKEEPER_BIN` (test-seam build)
and further requires `PRODUCTION_AUTHORITY` and `W2_QUALIFIER_BIN`. Those exist
only on `root@192.168.50.201` with the pinned Nim 2.4.2 / ORC / `IRK_BLKID=1`
toolchain. This workstation is macOS with Nim 2.2.4 and no jschema.

The diagnostic visualization and operation presentation suites were likewise not
run. **W2 is not attested.** No unexecuted served campaign is reported as a pass.

## Reconciliation at continuation-03 (W0.2)

Re-read against the entry subject `da0543ff` rather than accepted on trust. The
re-verification was executed locally on this workstation against the production
oracle module; nothing below is inferred from the text above.

| Claim above | Re-observed | Result |
|---|---|---|
| the full control matrix passes 38/0 | `w1-controls-driver.py` → `controls executed: 38, failed: 0`, exit 0 | HOLDS verbatim |
| R01/R02 corruptions are refused | `w1-red-probe.py` → exit 0, every corruption REFUSED | HOLDS verbatim |
| `python3 -m py_compile` clean | `python3 -m py_compile tests/operational/w2_witness.py` → clean | HOLDS |
| H24's `lba_unparsed` control already exists | `roster_failures()` compares `lba_unparsed` to the addresses the receipt could not parse (`w2_witness.py:1804-1811`) | HOLDS for the LBA half |

**One claim is narrower than it reads, and is corrected here rather than left
standing.** The H24 row says only that a presence check inside
`partition_failures()` was redundant. That is true of the *LBA* member. It does
**not** establish the operating-time half: `time_partition_failures()` checks
that `operating_time_unparsed` is present and a non-negative integer
(`w2_witness.py:1662-1672`) and never compares it with a count derived from the
roster. A direct probe confirms the consequence:

```
H24b derived minutes: [1000, 1010, 1030] published unparsed: 0
H24b with operating_time_unparsed=0 -> failures: ACCEPTED (false negative)
```

So H24 is established for `lba_unparsed` and **outstanding** for
`operating_time_unparsed`. That gap is F15 of this ACT (`H24b`, `H24d`) and is
carried into W1; it is not claimed as closed here, and the sentence above is not
edited to hide it.
