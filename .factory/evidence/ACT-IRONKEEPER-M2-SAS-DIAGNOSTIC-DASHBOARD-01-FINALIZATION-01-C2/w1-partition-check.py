#!/usr/bin/env python3
"""Compare the production partition with the independently derived partition.

Reads the JSON lines the Nim probe prints, derives the required partition from
the documented convention (through the oracle's own `expected_partition`) and
requires the published partition, the assignment and the totals to agree.
"""
import importlib.util
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ORACLE = os.path.abspath(os.path.join(
    HERE, "..", "..", "..", "tests", "operational", "w2_witness.py"))
spec = importlib.util.spec_from_file_location("irk_w2_oracle", ORACLE)
oracle = importlib.util.module_from_spec(spec)
spec.loader.exec_module(oracle)

failures = []
lines = 0
for raw in sys.stdin:
    raw = raw.strip()
    if not raw:
        continue
    record = json.loads(raw)
    lines += 1
    name = record["name"]
    addresses = [int(text) for text in record["addresses"]]
    distributions = record["distributions"]
    published = [(int(bucket["from_lba"]), int(bucket["to_lba"]),
                  bucket["count"]) for bucket in distributions["lba_buckets"]]
    expected = oracle.expected_partition(min(addresses), max(addresses))
    if [(low, high) for low, high, _ in published] != expected:
        failures.append("%s: published %s, expected %s"
                        % (name, [(l, h) for l, h, _ in published], expected))
    total = 0
    for low, high, count in published:
        independent = sum(1 for value in addresses if low <= value <= high)
        if count != independent:
            failures.append("%s: interval %d..%d publishes %d, %d observed"
                            % (name, low, high, count, independent))
        total += count
    if distributions.get("lba_observations") != len(addresses):
        failures.append("%s: lba_observations is %r, %d addresses observed"
                        % (name, distributions.get("lba_observations"),
                           len(addresses)))
    if total != len(addresses):
        failures.append("%s: the intervals conserve %d of %d addresses"
                        % (name, total, len(addresses)))
    if distributions.get("bucket_count") != len(published):
        failures.append("%s: bucket_count is %r and %d intervals are published"
                        % (name, distributions.get("bucket_count"),
                           len(published)))
    for low, high, _ in published:
        if low > high:
            failures.append("%s: interval %d..%d is empty" % (name, low, high))
    print("%-8s %2d interval(s) conserved %d address(es) %s"
          % (name, len(published), total,
             "OK" if not failures else ""))

print()
if lines == 0:
    print("FAILED: the probe produced no output")
    sys.exit(1)
if failures:
    for failure in failures:
        print("FAILED: " + failure)
    sys.exit(1)
print("RESULT: GREEN - the production partition is the independently derived "
      "partition for all %d rosters" % lines)
sys.exit(0)
