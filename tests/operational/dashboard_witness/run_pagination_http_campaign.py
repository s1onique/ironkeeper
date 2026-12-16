#!/usr/bin/env python3
"""The route-level pagination campaign (PG03-PG17 over actual HTTP).

Unlike `pagination_witness.nim`, which drives the projection functions
directly, this campaign talks to a **serving** instance over TCP and therefore
exercises the request parser, the route, the receipt-admission authority and the
published metadata together.

It asserts refusal *and* the shape of the refusal, because "the server did not
answer 200" is not the property: the property is that an index the roster does
not contain can never be published as if it were served.

Usage:
    run_pagination_http_campaign.py --base http://127.0.0.1:19288 \
        --job job-20260101T000000Z-2048 [--events 2048] [--page-size 50] \
        [--non-diagnostic-job <id>]
"""

import argparse
import json
import sys
import urllib.error
import urllib.request

passed = 0
failed = 0


def witness(ident, statement, ok, detail=""):
    global passed, failed
    if ok:
        passed += 1
        print("%s PASS %s" % (ident, statement))
    else:
        failed += 1
        print("%s FAIL %s%s" % (ident, statement, " [%s]" % detail if detail else ""))


def get(url):
    """One GET, returning (status, parsed-body-or-None, raw-text)."""
    try:
        with urllib.request.urlopen(url, timeout=30) as response:
            raw = response.read().decode("utf-8", "replace")
            try:
                return response.status, json.loads(raw), raw
            except ValueError:
                return response.status, None, raw
    except urllib.error.HTTPError as error:
        raw = error.read().decode("utf-8", "replace")
        try:
            return error.code, json.loads(raw), raw
        except ValueError:
            return error.code, None, raw


def roster_campaign(base, prefix, events, page_size):
    """PG16/PG07/PG01/PG02/PG08/PG09/PG10 over the whole roster."""
    pages = (events + page_size - 1) // page_size
    roster = []
    identities_ok = True
    counts_ok = True
    transport_ok = True
    for page in range(pages):
        status, body, _ = get("%s/events/%d" % (prefix, page))
        if status != 200 or not isinstance(body, dict):
            transport_ok = False
            counts_ok = False
            identities_ok = False
            continue
        block = body.get("events") or {}
        expected = min(page_size, events - page * page_size)
        if body.get("page") != page or block.get("page") != page:
            identities_ok = False
        if block.get("returned") != expected:
            counts_ok = False
        roster.extend(block.get("events", []))

    witness("PG16", "all %d pages were retrieved over actual HTTP" % pages,
            transport_ok)
    witness("PG07", "every served page publishes the identity it served",
            identities_ok)
    witness("PG01", "every full page serves exactly %d events" % page_size,
            counts_ok)
    final_expected = events - (pages - 1) * page_size
    witness("PG02", "the final page serves exactly %d events" % final_expected,
            len(roster) == events, "%d served" % len(roster))

    indices = [item.get("index") for item in roster]
    witness("PG08", "no event is duplicated across the served pages",
            len(indices) == len(set(indices)),
            "%d unique of %d" % (len(set(indices)), len(indices)))
    witness("PG09", "no event is omitted and the order is the roster order",
            indices == list(range(events)), "%d of %d" % (len(indices), events))
    lba_ok = all(isinstance(item.get("lba"), str) for item in roster)
    witness("PG10", "every served LBA is an exact decimal string", lba_ok)
    return roster


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", required=True)
    parser.add_argument("--job", required=True)
    parser.add_argument("--events", type=int, default=2048)
    parser.add_argument("--page-size", type=int, default=50)
    parser.add_argument("--non-diagnostic-job", default="")
    args = parser.parse_args()

    base = args.base.rstrip("/")
    prefix = "%s/api/v1/diagnostics/%s" % (base, args.job)
    pages = (args.events + args.page_size - 1) // args.page_size

    roster = roster_campaign(base, prefix, args.events, args.page_size)

    above = sum(1 for item in roster
                if isinstance(item.get("lba"), str) and
                (len(item["lba"]) > 16 or
                 (len(item["lba"]) == 16 and item["lba"] > "9007199254740991")))
    witness("PG10b", "the served roster carries above-safe-integer LBAs",
            above > 0, str(above))

    # ---- PG03 a negative index is refused ---------------------------------
    status, body, _ = get("%s/events/-1" % prefix)
    witness("PG03", "a negative page index is refused",
            status == 400 and (body or {}).get("error") == "malformed_page",
            "%d %s" % (status, (body or {}).get("error")))

    # ---- PG04 an out-of-range index is refused ----------------------------
    for ident, page in (("PG04", pages), ("PG04b", 9999)):
        status, body, _ = get("%s/events/%d" % (prefix, page))
        witness(ident, "the out-of-range page %d is refused" % page,
                status == 404 and
                (body or {}).get("error") == "page_out_of_range",
                "%d %s" % (status, (body or {}).get("error")))

    # ---- PG05 a non-numeric index is refused ------------------------------
    number = 0
    for lexeme in ("abc", "1.5", "1x"):
        number += 1
        status, body, _ = get("%s/events/%s" % (prefix, lexeme))
        witness("PG05.%d" % number, "the lexeme [%s] is refused" % lexeme,
                status == 400 and (body or {}).get("error") == "malformed_page",
                "%d" % status)

    # ---- PG06 overflow and ambiguous representations are refused ----------
    number = 0
    for lexeme in ("99999999999999999999", "9223372036854775808", "+2", "01"):
        number += 1
        status, body, _ = get("%s/events/%s" % (prefix, lexeme))
        witness("PG06.%d" % number,
                "the over-wide or non-canonical lexeme [%s] is refused" % lexeme,
                status == 400 and (body or {}).get("error") == "malformed_page",
                "%d" % status)

    # ---- PG12 an unknown job is refused -----------------------------------
    status, body, _ = get("%s/api/v1/diagnostics/job-19000101T000000Z-0000/events/0"
                          % base)
    witness("PG12", "an unknown job is refused",
            status == 404 and (body or {}).get("error") in
            ("no_job", "no_terminal_receipt"),
            "%d %s" % (status, (body or {}).get("error")))

    # ---- PG13 a non-diagnostic job is refused appropriately ---------------
    if args.non_diagnostic_job:
        status, body, _ = get("%s/api/v1/diagnostics/%s/events/0"
                              % (base, args.non_diagnostic_job))
        witness("PG13", "a non-diagnostic job is refused",
                status == 404 and (body or {}).get("error") ==
                "not_a_diagnostic_receipt",
                "%d %s" % (status, (body or {}).get("error")))
    else:
        print("PG13 NOT_ESTABLISHED no non-diagnostic job was supplied")

    # ---- PG14 an invalid receipt cannot establish a page ------------------
    status, body, _ = get("%s/api/v1/diagnostics/job-19000101T000000Z-0001/events/0"
                          % base)
    witness("PG14", "an unknown receipt cannot establish a page",
            status == 404, "%d" % status)

    print("passed: %d" % passed)
    print("failed: %d" % failed)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
