#!/usr/bin/env python3
"""PG11 (established empty roster), PG15 (histograms) and PG17 (restart
conservation) against a serving instance.

PG17 is asserted by taking a digest of the whole served roster, restarting the
invocation-owned service, and taking the digest again: an HTTP 200 after a
restart is not conservation, an identical roster is.

The script never restarts a unit it does not own: it restarts the pid recorded
in --pid-file, which is the pid this campaign started.
"""

import argparse
import hashlib
import json
import os
import subprocess
import sys
import time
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
    try:
        with urllib.request.urlopen(url, timeout=30) as response:
            raw = response.read().decode("utf-8", "replace")
            try:
                return response.status, json.loads(raw)
            except ValueError:
                return response.status, None
    except urllib.error.HTTPError as error:
        raw = error.read().decode("utf-8", "replace")
        try:
            return error.code, json.loads(raw)
        except ValueError:
            return error.code, None
    except urllib.error.URLError:
        # A restarting service is briefly unreachable. Unreachable is not an
        # answer, so it is reported as status 0 and never as a result.
        return 0, None


def roster_digest(base, job, events, page_size):
    """A digest over every served event, in served order."""
    pages = (events + page_size - 1) // page_size
    accumulator = hashlib.sha256()
    total = 0
    for page in range(pages):
        status, body = get("%s/api/v1/diagnostics/%s/events/%d" % (base, job, page))
        if status != 200 or not isinstance(body, dict):
            return "", 0
        for item in (body.get("events") or {}).get("events", []):
            accumulator.update(json.dumps(item, sort_keys=True).encode())
            total += 1
    return accumulator.hexdigest(), total


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", required=True)
    parser.add_argument("--job", required=True)
    parser.add_argument("--empty-job", required=True)
    parser.add_argument("--pid-file", required=True)
    parser.add_argument("--argv", required=True,
                        help="the exact command line to restart, space separated")
    parser.add_argument("--events", type=int, default=2048)
    parser.add_argument("--page-size", type=int, default=50)
    args = parser.parse_args()

    base = args.base.rstrip("/")

    # ---- PG17 part 1: the roster before the restart -----------------------
    before, before_count = roster_digest(base, args.job, args.events, args.page_size)
    witness("PG17a", "the whole roster was served before the restart",
            before != "" and before_count == args.events,
            "%d events" % before_count)

    # ---- PG15 histograms conserve the independently known roster ----------
    # The document carries *two independent* histograms over the same roster,
    # so "conserves the roster" is a per-histogram statement: each one must
    # account for every event, and neither may stand in for the other.
    status, body = get("%s/api/v1/diagnostics/%s/events/0" % (base, args.job))
    distributions = (body or {}).get("distributions") or {}
    roster_size = distributions.get("roster_size")
    lba_observations = distributions.get("lba_observations")
    time_observations = distributions.get("operating_time_observations")
    witness("PG15", "each published histogram conserves the whole roster",
            roster_size == args.events and
            lba_observations == args.events and
            time_observations == args.events,
            "roster_size=%s lba=%s operating_time=%s"
            % (roster_size, lba_observations, time_observations))

    # ---- PG11 an established empty roster is served explicitly ------------
    status, body = get("%s/api/v1/diagnostics/%s/events/0" % (base, args.empty_job))
    block = (body or {}).get("events") or {}
    witness("PG11", "an empty roster serves page 0 with zero events",
            status == 200 and block.get("returned") == 0 and
            block.get("roster_state") == "empty",
            "%d returned=%s state=%s" % (status, block.get("returned"),
                                         block.get("roster_state")))
    status, body = get("%s/api/v1/diagnostics/%s/events/1" % (base, args.empty_job))
    witness("PG11b", "a page beyond an empty roster is out of range",
            status == 404 and (body or {}).get("error") == "page_out_of_range",
            "%d %s" % (status, (body or {}).get("error")))

    # ---- PG17 part 2: restart only the invocation-owned pid ---------------
    with open(args.pid_file) as handle:
        pid = int(handle.read().strip())
    os.kill(pid, 15)
    for _ in range(60):
        try:
            os.kill(pid, 0)
        except OSError:
            break
        time.sleep(0.25)
    command = args.argv.split()
    process = subprocess.Popen(command, cwd=os.path.dirname(args.pid_file) or ".",
                               stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL, start_new_session=True)
    with open(args.pid_file, "w") as handle:
        handle.write(str(process.pid))
    for _ in range(120):
        status, _unused = get("%s/api/v1/status" % base)
        if status == 200:
            break
        time.sleep(0.25)

    after, after_count = roster_digest(base, args.job, args.events, args.page_size)
    witness("PG17", "the exact roster is conserved across the restart",
            after == before and after_count == args.events,
            "%s/%s" % (before[:12], after[:12]))

    # the empty roster still behaves after the restart
    status, body = get("%s/api/v1/diagnostics/%s/events/0" % (base, args.empty_job))
    block = (body or {}).get("events") or {}
    witness("PG17b", "the empty-roster convention survives the restart",
            status == 200 and block.get("roster_state") == "empty",
            "%d state=%s" % (status, block.get("roster_state")))

    print("passed: %d" % passed)
    print("failed: %d" % failed)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
