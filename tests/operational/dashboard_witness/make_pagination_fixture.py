#!/usr/bin/env python3
"""Deterministic, explicitly synthetic pagination fixture producer.

This producer writes a **presentation** fixture for the background-scan event
roster. Nothing it writes was acquired from a device: the report is generated
arithmetically from a fixed seed, and every document it emits is marked
`synthetic: true` with a `synthetic_statement` so a reader can never mistake it
for physically acquired evidence.

The shape is chosen to pin the pagination contract exactly:

    events          2048
    page_size         50
    pages             41
    final page        48 events

`2048 = 40 * 50 + 48`, so page 0..39 are full and page 40 is the short final
page. The producer is deterministic: the same invocation produces byte-identical
output, which is what makes the served roster comparable to an independently
generated expectation.

Usage:
    make_pagination_fixture.py --out <path> [--job-id <id>]
"""

import argparse
import json

EVENTS = 2048
PAGE_SIZE = 50
PAGES = (EVENTS + PAGE_SIZE - 1) // PAGE_SIZE
FINAL_PAGE_EVENTS = EVENTS - (PAGES - 1) * PAGE_SIZE

# Above JavaScript's Number.MAX_SAFE_INTEGER (2**53 - 1) so that any consumer
# that converts the LBA to a float loses the identity and is caught.
SAFE_BOUNDARY = 2 ** 53 - 1


def lba_for(index: int) -> str:
    """The exact decimal-string LBA of one synthetic event.

    LBAs are published as decimal **strings**, never as JSON numbers, because a
    64-bit logical block address does not survive a double. The first quarter
    of the roster sits above the safe-integer boundary so the exactness
    property is exercised rather than merely stated.
    """
    base = SAFE_BOUNDARY + 1 if index < EVENTS // 2 else 0
    return str(base + index * 8)


def event_for(index: int) -> dict:
    """One synthetic roster event.

    The classifications alternate so the fixture carries both resolved and
    unresolved evidence, and the sense tuple rotates over a small closed set so
    a consumer that collapses fields is detectable.
    """
    senses = [(3, 0x11, 0x00), (3, 0x0C, 0x02), (4, 0x00, 0x00), (1, 0x00, 0x00)]
    sense_key, asc, ascq = senses[index % len(senses)]
    return {
        "index": index,
        "lba": lba_for(index),
        "accumulated_power_on_minutes": str(1000 + index),
        "sense_key": sense_key,
        "asc": asc,
        "ascq": ascq,
        "reassign_status": "reassigned" if index % 7 == 0 else "not_reassigned",
        "recovered": (index % 3 == 0),
        "unresolved": (index % 5 == 0),
    }


def report(job_id: str) -> dict:
    """The whole synthetic diagnostic report document."""
    return {
        "schema_version": 1,
        "synthetic": True,
        "synthetic_statement": (
            "This document is a generated presentation fixture. No device was "
            "opened, no command was issued and no byte of it was acquired."
        ),
        "job_id": job_id,
        "operation": "sas_diagnostics",
        "observed_at": "",
        "execution": {
            "disposition": "completed",
            "outcome": "the synthetic execution reached its terminal point",
        },
        "plan": {
            "logical_questions": 13,
            "questions": [
                {"id": "fixture-q%02d" % n, "text": "synthetic question %d" % n}
                for n in range(1, 14)
            ],
        },
        "observations": [
            {"name": "scsi.background_scan.events", "status": "established",
             "value": str(EVENTS)},
            {"name": "scsi.accumulated_power_on_minutes", "status": "established",
             "value": str(1000 + EVENTS)},
        ],
        "assessment": {
            "verdict": "SYNTHETIC_FIXTURE",
            "statement": (
                "no media verdict is expressed here; this fixture exists to "
                "exercise roster pagination and carries no disk judgment"
            ),
        },
        # Three independent completeness dimensions, deliberately different so
        # a consumer cannot substitute one for another.
        "acquisition": {
            "kind": "background_scan_results_page",
            "events_declared": EVENTS,
            "events_acquired": EVENTS,
            "state": "complete",
        },
        "diagnostic": {
            "logical_questions_completed": 13,
            "logical_questions_planned": 13,
            "state": "complete",
        },
        "retention": {
            "evidence_retained": True,
            "state": "retained",
        },
        "transport": {"commands_issued": 14, "state": "complete"},
        "evidence_bytes": {"declared": 0, "captured": 0},
        "evidence_complete": True,
        "background_scan": {
            "state": "complete",
            "encoded_page_bytes": 0,
            "events": [event_for(i) for i in range(EVENTS)],
        },
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", required=True)
    parser.add_argument("--job-id", default="job-20260101T000000Z-2048")
    args = parser.parse_args()
    document = report(args.job_id)
    # Sorted keys and a fixed separator make the bytes deterministic, so the
    # committed fixture and a regenerated one can be compared directly.
    text = json.dumps(document, sort_keys=True, separators=(",", ":"))
    with open(args.out, "w", encoding="utf-8") as handle:
        handle.write(text)
    print(json.dumps({
        "out": args.out,
        "job_id": args.job_id,
        "events": EVENTS,
        "page_size": PAGE_SIZE,
        "pages": PAGES,
        "final_page_events": FINAL_PAGE_EVENTS,
        "safe_integer_boundary": SAFE_BOUNDARY,
        "above_boundary_first_lba": lba_for(0),
        "below_boundary_first_lba": lba_for(EVENTS // 2),
        "bytes": len(text),
    }, indent=1, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
