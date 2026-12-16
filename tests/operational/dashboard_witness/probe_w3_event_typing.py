#!/usr/bin/env python3
"""W3 focused probe: the exact event-typing oracle of the HTTP campaign.

Exercises the ACTUAL `roster_differences()` of
`run_pagination_http_campaign.py` (imported, not reimplemented) with controlled
expected/observed pairs. Ordinary Python equality is not the contract: `0 ==
False`, `0 == 0.0` and `False == 0` are all true, and `dict.get()` cannot tell an
absent member from one that is present and null.

An expected roster that omits a mandatory field is an invalid oracle input and
must be refused; it may never be turned into an acceptable expectation.
"""

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import run_pagination_http_campaign as campaign  # noqa: E402

BASE = {
    "index": 0,
    "lba": "9007199254740992",
    "accumulated_power_on_minutes": "1000",
    "sense_key": 3,
    "asc": 17,
    "ascq": 0,
    "reassign_status": "reassigned",
    "recovered": True,
    "unresolved": True,
}


def event(**overrides):
    item = dict(BASE)
    item.update(overrides)
    return item


def without(field):
    item = dict(BASE)
    item.pop(field)
    return item


CASES = [
    ("J01", "expected index 0, served index false", [event()],
     [event(index=False)], False),
    ("J02", "expected sense_key 0, served 0.0", [event(sense_key=0)],
     [event(sense_key=0.0)], False),
    ("J03", "expected recovered false, served 0", [event(recovered=False)],
     [event(recovered=0)], False),
    ("J04", "expected roster omits asc, served asc null", [without("asc")],
     [event(asc=None)], False),
    ("J05", "expected asc 17, served asc absent", [event()],
     [without("asc")], False),
    ("J06", "expected index 0, served index \"0\"", [event()],
     [event(index="0")], False),
    ("J07", "identical rosters", [event()], [event()], True),
    ("J08", "identical rosters beyond the safe integer range", [event()],
     [event()], True),
]


def main():
    mismatches = 0
    for ident, statement, expected, observed, should_accept in CASES:
        problems = campaign.roster_differences(observed, expected)
        accepted = not problems
        ok = accepted == should_accept
        if not ok:
            mismatches += 1
        print("%s expected=%s observed=%s %s :: %s%s"
              % (ident, "ADMIT" if should_accept else "REFUSE",
                 "ADMIT" if accepted else "REFUSE", "OK" if ok else "MISMATCH",
                 statement,
                 "" if not problems else " [%s]" % problems[0]))
    print("W3-PROBE-TOTAL cases=%d mismatches=%d" % (len(CASES), mismatches))
    return 0 if mismatches == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
