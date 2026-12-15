#!/usr/bin/env python3
"""Reproduce the R01 and R02 false positives against the entry oracle.

The oracle under test is the **production** operational oracle, imported from
`tests/operational/w2_witness.py`. Nothing here reimplements it: the probe calls
`roster_failures` exactly as the live witness does and prints whether the
deliberate corruption was refused or silently accepted.

Exit status:
  0  every corruption was REFUSED (the oracle is complete)
  1  at least one corruption was ACCEPTED (a false positive exists)
"""
import importlib.util
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ORACLE = os.environ.get(
    "IRK_ORACLE",
    os.path.join(HERE, "..", "..", "..", "tests", "operational", "w2_witness.py"))
ORACLE = os.path.abspath(ORACLE)

spec = importlib.util.spec_from_file_location("irk_w2_oracle", ORACLE)
oracle = importlib.util.module_from_spec(spec)
spec.loader.exec_module(oracle)

accepted = []


def probe(label, failures, needle=None):
    """Record whether a corrupted document was refused."""
    joined = " | ".join(failures)
    if not failures:
        accepted.append(label)
        print("ACCEPTED  %-58s :: (no failure reported)" % label)
        return
    if needle is not None and needle not in joined:
        accepted.append(label)
        print("ACCEPTED  %-58s :: refused for the wrong reason: %s"
              % (label, joined[:120]))
        return
    print("REFUSED   %-58s :: %s" % (label, joined[:120]))


def receipt_with(events, **scan):
    """A receipt carrying one background-scan roster and nothing else."""
    background = {"outcome": "observed", "status": "ok",
                  "events_complete": True, "events": events}
    background.update(scan)
    return {"schema_version": 1, "background_scan": background}


EVENT = {"index": 0, "lba": "10", "sense_key": 3, "asc": 17, "ascq": 4,
         "reassign_status": "not_reassigned", "recovered": False,
         "unresolved": True, "accumulated_power_on_minutes": "1440"}

ALTERED = {"index": 0, "lba": "10", "sense_key": 0, "asc": 0, "ascq": 0,
           "reassign_status": "not_reassigned", "recovered": False,
           "unresolved": False, "accumulated_power_on_minutes": "1440"}


def detail(events, distributions=None):
    return {"events": {"page": 0, "page_count": 1, "events": events},
            "distributions": distributions if distributions is not None else {}}


print("R01 — the event oracle on a semantically altered event")
receipt = receipt_with([EVENT])
# The baseline supplies the distribution the entry oracle already checks, so
# that the baseline document is accepted and the only difference between the
# baseline and the corrupted document is the *semantic* event content.
full = detail([EVENT], {"lba_observations": 1,
                        "lba_buckets": [{"from_lba": "10", "to_lba": "10",
                                         "count": 1}]})
baseline = oracle.roster_failures(full, receipt, 50)
print("baseline (unmodified event)   :: %s"
      % ("accepted" if not baseline else " | ".join(baseline)))
altered = detail([ALTERED], {"lba_observations": 1,
                             "lba_buckets": [{"from_lba": "10",
                                              "to_lba": "10", "count": 1}]})
probe("R01 index/lba preserved, sense_key 3->0, asc 17->0, ascq 4->0, unresolved True->False",
      oracle.roster_failures(altered, receipt, 50))

print()
print("R02(a) — the histogram oracle on overlapping buckets that double-count")
receipt2 = receipt_with([{"index": 0, "lba": "10"},
                         {"index": 1, "lba": "20"}])
published = {"lba_observations": 2,
             "lba_buckets": [{"from_lba": "10", "to_lba": "10", "count": 1},
                             {"from_lba": "10", "to_lba": "10", "count": 1}]}
probe("R02(a) address 10 counted twice, address 20 omitted, total 2",
      oracle.roster_failures(detail(receipt2["background_scan"]["events"], published),
                             receipt2, 50))

print()
print("R02(b) — the histogram oracle with the observation total removed")
published2 = {"lba_buckets": [{"from_lba": "10", "to_lba": "20", "count": 2}]}
probe("R02(b) lba_observations removed entirely",
      oracle.roster_failures(detail(receipt2["background_scan"]["events"], published2),
                             receipt2, 50))

print()
if accepted:
    print("RESULT: %d false positive(s) reproduced against the entry oracle: %s"
          % (len(accepted), "; ".join(accepted)))
    sys.exit(1)
print("RESULT: no false positive; every corruption was refused")
sys.exit(0)
