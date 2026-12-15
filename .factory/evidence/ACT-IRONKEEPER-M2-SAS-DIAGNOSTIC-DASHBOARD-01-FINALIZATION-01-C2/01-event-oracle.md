# W1.1 — R01: the event oracle is semantically complete

## What the entry oracle established

`tests/operational/w2_witness.py` reconstructed the paginated roster and
compared each served event with the receipt's by `(index, lba)` only:

```python
REQUIRED_EVENT_FIELDS = ("index", "lba")

def _identity(row):
    return (row.get("index"), row.get("lba"))
```

That is a comparison of position, not of meaning. An event whose sense key,
ASC, ASCQ and unresolved state had all been replaced still matched its address
and was accepted.

## RED reproduction against the entry implementation

`w1-oracle-witness.py` imports the oracle and builds an **accepted** basis
document, corrupts exactly one aspect of it, and requires the oracle to refuse
it. Run against the entry oracle extracted from git
(`git show HEAD:tests/operational/w2_witness.py`):

```text
baseline (unmodified document) :: accepted

R01 - the event oracle on a semantically altered event
ACCEPTED  R01 index/lba preserved; sense_key, asc, ascq, unresolved replaced :: (no failure reported)

R02(a) - overlapping intervals that double-count and omit
ACCEPTED  R02(a) address 10 counted twice, address 20 omitted, total 2 :: (no failure reported)

R02(b) - the observation total removed
ACCEPTED  R02(b) lba_observations removed entirely :: (no failure reported)

RESULT: RED - 3 witness(es) not refused for the intended reason
red_exit=1
```

The baseline is accepted and the corrupted document is also accepted, so the
acceptance is a false positive and not an artifact of the fixture. The same
three counterexamples are recorded in `w1-red-probe.py` and `w1-red-run.txt`.

## The correction

The field roster was derived from the receipt the operation actually writes —
one event of `job-20261214T122710Z-0001` carries `index`,
`accumulated_power_on_minutes`, `lba`, `sense_key`, `asc`, `ascq`,
`reassign_status`, `recovered`, `unresolved` — and from the projection
contract, which additionally publishes two **derived** members
(`accumulated_power_on_hours`, `accumulated_power_on_remainder_minutes`).

```python
EVENT_IDENTITY_FIELDS = ("index", "lba", "accumulated_power_on_minutes")
EVENT_MEASUREMENTS = ("sense_key", "asc", "ascq", "reassign_status",
                      "recovered", "unresolved")
REQUIRED_EVENT_FIELDS = EVENT_IDENTITY_FIELDS + EVENT_MEASUREMENTS
```

The comparison keeps six states apart through `_state`:

```text
missing            a member the served event does not carry
null               an explicit null
value+type+value   an observed value, with its JSON type
```

The type is part of the comparison because Python's `==` makes `False` and `0`
the same object, which would erase the difference between an observed zero and
an observed false. Large integers are compared as exact decimal text, so a
64-bit address is never routed through a float.

The two derived members are checked against an **independent derivation** of
the published convention (whole hours plus remainder minutes), not against the
production transformation:

```python
def _derived_hours(minutes_text):
    total = int(minutes_text)
    return (str(total // 60), str(total % 60))
```

## GREEN

```text
baseline (unmodified document) :: accepted

R01 - the event oracle on a semantically altered event
REFUSED   R01 index/lba preserved; sense_key, asc, ascq, unresolved replaced ::
          served event 0 carries sense_key=0 where the receipt holds 3 |
          served event 0 carries asc=0 where the receipt holds 17
green_exit=0
```

## The negative control matrix (E01–E15)

`event_and_partition_controls` is called from `negative_controls`, so it runs
inside the live operational witness on the same validators the service is
guarded by. Executed against a synthetic 41-event roster shaped like the
historical page (`w1-controls-driver.py`, `w1-controls-run.txt`):

```text
controls executed: 38, failed: 0
RESULT: GREEN - the full event and partition control matrix passes
```

| ID | Control | Outcome |
|---|---|---|
| E01 | altered sense key | REFUSED (`sense_key`) |
| E02 | altered ASC | REFUSED (`asc=`) |
| E03 | altered ASCQ | REFUSED (`ascq=`) |
| E04 | altered unresolved state | REFUSED (`unresolved=`) |
| E05 | altered recovery state | REFUSED (`recovered=`) |
| E06 | altered reassignment observation | REFUSED (`reassign_status=`) |
| E07 | altered operating time | REFUSED (`accumulated_power_on_minutes=`) |
| E08 | altered exact LBA | REFUSED (`not the roster's own`) |
| E09 | missing mandatory member | REFUSED (`omits required field`) |
| E10 | null substituted for an observed zero | REFUSED (`asc=None`) |
| E11 | altered event ordering | REFUSED (`not the roster's own`) |
| E12 | duplicated event | REFUSED (`not the roster's own`) |
| E13 | omitted event | REFUSED (`reconstructs`) |
| E14 | altered event across a pagination boundary | REFUSED (`sense_key`) |
| E15 | integer precision loss | REFUSED (`not the roster's own`) |

The control that preserves the whole `(index, lba)` roster while changing
adverse diagnostic evidence is E01–E07: each changes one semantic member of an
event whose identity is untouched, which is exactly the case the entry oracle
accepted.

## Acceptance

```text
EVENT_ORACLE_SEMANTICALLY_COMPLETE   PASS
EVENT_ORACLE_NON_VACUOUS             PASS  (RED accepts, GREEN refuses the
                                           same document; 38 controls pass)
```

## Residual limitation

The controls run against a synthetic roster in this bounded campaign. The live
operational witness (`tests/operational/w2_witness.py`) runs the same controls
against the historical receipt when the isolated candidate is exercised in W5,
so the roster-specific behaviour is re-established there rather than assumed
from here.
