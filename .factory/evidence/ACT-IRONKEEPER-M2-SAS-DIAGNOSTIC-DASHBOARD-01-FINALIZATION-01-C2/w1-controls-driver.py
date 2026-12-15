#!/usr/bin/env python3
"""Run the oracle's own E01-E15 and H01-H17 controls against a realistic roster.

The controls are the production oracle's (`event_and_partition_controls`), not a
reimplementation. The roster is synthetic and shaped like a decoded
background-scan page: a spread of addresses, operating times and sense bytes.

Exit status:
  0  every control behaved as required
  1  at least one control did not
"""
import importlib.util
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ORACLE = os.path.abspath(os.environ.get(
    "IRK_ORACLE",
    os.path.join(HERE, "..", "..", "..", "tests", "operational",
                 "w2_witness.py")))

spec = importlib.util.spec_from_file_location("irk_w2_oracle", ORACLE)
oracle = importlib.util.module_from_spec(spec)
spec.loader.exec_module(oracle)

EVENTS = 41
roster = []
for index in range(EVENTS):
    roster.append({
        "index": index + 1,
        "accumulated_power_on_minutes": str(2015131 - index * 37),
        "lba": str(1424034 + index * 9973),
        "sense_key": 1 if index % 3 else 3,
        "asc": 23 if index % 3 else 17,
        "ascq": 1 if index % 3 else 4,
        "reassign_status": "recovered_via_rewrite_in_place",
        "recovered": True,
        "unresolved": index % 7 == 0,
    })

receipt = {"schema_version": 1,
           "background_scan": {"outcome": "observed", "status": "ok",
                               "events_complete": True, "events": roster}}

before = len(oracle.results)
oracle.event_and_partition_controls(receipt, 50)
ran = oracle.results[before:]
failures = [name for name, ok, _ in ran if not ok]

print()
print("controls executed: %d, failed: %d" % (len(ran), len(failures)))
if failures:
    for name in failures:
        print("FAILED: " + name)
    sys.exit(1)
if len(ran) < 30:
    print("FAILED: only %d controls ran; the matrix requires the E and H set"
          % len(ran))
    sys.exit(1)
print("RESULT: GREEN - the full event and partition control matrix passes")
sys.exit(0)
