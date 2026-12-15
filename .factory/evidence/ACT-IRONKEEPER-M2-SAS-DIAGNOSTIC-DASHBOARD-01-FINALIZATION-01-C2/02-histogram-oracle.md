# W1.2 — R02: independent distribution verification

## What the entry oracle established

The entry oracle counted observations **inside the intervals the service
published** and required the total to conserve:

```python
independent = sum(1 for value in addresses if low <= value <= high)
if bucket.get("count") != independent: ...
if conserved != observed: ...
```

It never derived the interval roster itself, so a partition could be wrong and
still pass: two intervals `[10,10]` count address 10 twice, address 20 falls
outside both, the double count and the omission cancel, and the total is still
`2`. A missing `lba_observations` was likewise accepted because the check only
ran `if isinstance(served_observed, int)`.

## RED reproduction against the entry implementation

```text
R02(a) - overlapping intervals that double-count and omit
ACCEPTED  R02(a) address 10 counted twice, address 20 omitted, total 2 :: (no failure reported)

R02(b) - the observation total removed
ACCEPTED  R02(b) lba_observations removed entirely :: (no failure reported)
```

## The production correction

`src/ironkeeper/service/diagnostic_view.nim` now partitions through one
documented convention (`PartitionConvention`, with `DistributionBuckets` a
**nominal maximum**):

```nim
let span = highest - lowest
let count = min(uint64(DistributionBuckets), max(span, 1'u64))
for index in 0'u64 ..< count:
  let firstOffset = scaledBoundary(span, count, index)
  var lastOffset = span
  if index + 1'u64 < count:
    lastOffset = scaledBoundary(span, count, index + 1'u64) - 1'u64
  result.add DistributionInterval(first: lowest + firstOffset,
                                  last: lowest + lastOffset)
```

Removed behaviour:

* the `endOffset = startOffset; emptyInterval = true` branch, which published
  `[10,10]` twice for a domain narrower than twelve;
* the fixed twelve-interval operating-time loop, which published intervals
  beyond the observed minute range and counted half-open (`value < from + width`)
  against inclusive boundaries;
* the silently wrapping minute parser (`value = value * 10 + digit` with no
  range check), now `minutesOf` returning `(ok, value)` and refusing an
  out-of-range count rather than wrapping it into a different interval.

The projection also publishes the convention and the actual interval count:
`bucket_count`, `partition_convention`, `lba_partition_mode`,
`operating_time_bucket_count`, `operating_time_partition_mode` and
`operating_time_unparsed`.

## GREEN: production partition == independently derived partition

`w1-partition-check.py` derives `expected_partition` from the convention alone
and compares it with what the production module prints for seven rosters
(`/tmp/irk-w1/partition_probe.nim`, which imports the production module):

```text
pair     10 interval(s) conserved 2 address(es) OK
single    1 interval(s) conserved 2 address(es) OK
narrow    4 interval(s) conserved 3 address(es) OK
maximum  12 interval(s) conserved 2 address(es) OK
even     12 interval(s) conserved 2 address(es) OK
one       1 interval(s) conserved 1 address(es) OK
spread   12 interval(s) conserved 41 address(es) OK

RESULT: GREEN - the production partition is the independently derived
partition for all 7 rosters
```

The `pair` roster is the review's counterexample: addresses `[10, 20]` now
produce ten non-empty intervals covering `10..20`, counting `1` and `1`.

## The independent oracle

```python
def expected_partition(lowest, highest, nominal=NOMINAL_BUCKET_COUNT):
    span = highest - lowest
    count = min(nominal, max(span, 1))
    intervals = []
    for index in range(count):
        first = lowest + (index * span) // count
        last = highest if index + 1 == count else lowest + ((index + 1) * span) // count - 1
        intervals.append((first, last))
    return intervals
```

`partition_failures` requires both equalities and the structural properties:

* `EXPECTED_PARTITION == PUBLISHED_PARTITION`;
* `EXPECTED_OBSERVATION_ASSIGNMENT == PUBLISHED_OBSERVATION_ASSIGNMENT`;
* `lba_observations` present and equal to the parsed address count;
* `lba_unparsed` present and equal to the unparsed count;
* `bucket_count` equal to the published interval count;
* no empty interval, no duplicated interval, no overlap, no gap;
* first boundary at the domain start, final boundary at the domain end;
* for `medium_geometry`, a published domain and an `lba_out_of_range` count.

`time_partition_failures` applies the same rule to the operating-time
distribution, with `operating_time_observations` as its mandatory total.

## The negative control matrix (H01–H17)

Part of the same 38-control campaign; all pass:

| ID | Control | Outcome |
|---|---|---|
| H01 | duplicated interval | REFUSED (`more than once`) |
| H02 | overlapping interval | REFUSED (`overlaps`) |
| H03 | gap in the partition | REFUSED (`gap`) |
| H04 | omitted observation | REFUSED (`reports`) |
| H05 | duplicated observation assignment | REFUSED (`reports`) |
| H06 | missing observation total | REFUSED (`no lba_observations total`) |
| H07 | incorrect published total | REFUSED (`claims`) |
| H08 | incorrect final boundary | REFUSED (`final interval ends`) |
| H09 | one distinct address | one interval ACCEPTED; duplicate padding REFUSED |
| H10 | fewer addresses than nominal buckets | non-empty partition ACCEPTED; padded form REFUSED |
| H11 | identical minimum and maximum | ACCEPTED (one interval, count 2) |
| H12 | maximum representable LBA | exact ACCEPTED; float-rounded boundary REFUSED |
| H13 | unknown geometry | a claim with no domain REFUSED |
| H14 | established geometry | correct domain partition ACCEPTED; truncated domain REFUSED |
| H15 | out-of-range address | reported ACCEPTED; unaccounted and miscounted REFUSED |
| H16 | operating-time distribution mismatch | REFUSED (`operating-time distribution`) |
| H17 | count-conserving but incorrect partition | REFUSED (`publishes the partition`) |

## Acceptance

```text
HISTOGRAM_PARTITION_CORRECT    PASS  (production == derived, 7/7 rosters)
HISTOGRAM_ORACLE_INDEPENDENT   PASS  (derived, never read from the document)
HISTOGRAM_ORACLE_NON_VACUOUS   PASS  (both entry counterexamples now refused)
```

## Residual limitations

* The existing unit witnesses `U21`–`U33` remain valid: a span of twelve or
  more still yields twelve intervals, a one-address roster yields one, and the
  final boundary still ends at the maximum address. Their authoritative
  execution is the pinned gate in W4.
* The geometry mode is specified and verified by the oracle, but the projection
  publishes only `observed_range`, because a receipt establishes no historically
  applicable medium geometry. That is recorded as a limitation rather than
  implemented speculatively.
