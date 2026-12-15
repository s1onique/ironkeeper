#!/usr/bin/env python3
"""The RED/GREEN witness of the R01 event oracle and the R02 partition oracle.

The oracle under test is the **production** operational oracle, imported from
`tests/operational/w2_witness.py`. Nothing is reimplemented here: the witness
builds an *accepted* served document through the oracle's own basis helper,
corrupts exactly one aspect of it, and requires the oracle to refuse it.

Because the same script runs against the entry oracle (extracted from git) and
against the corrected oracle, the difference between the two runs is the
correction and nothing else.

Usage:
  IRK_ORACLE=<path to w2_witness.py> python3 w1-oracle-witness.py

Exit status:
  0  every corruption was refused (GREEN)
  1  a corruption was accepted, or refused for the wrong reason (RED)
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

CORRECTED = hasattr(oracle, "_basis_document")
failed = []

EVENT = {"index": 1, "lba": "10", "sense_key": 3, "asc": 17, "ascq": 4,
         "reassign_status": "recovered_via_rewrite_in_place", "recovered": True,
         "unresolved": True, "accumulated_power_on_minutes": "1440"}


def receipt_of(roster):
    return {"schema_version": 1,
            "background_scan": {"outcome": "observed", "status": "ok",
                                "events_complete": True, "events": roster}}


def document_of(roster, page_size=50):
    """An accepted served document, built by the oracle where it can.

    The corrected oracle knows the documented partition convention, so it builds
    the basis itself. The entry oracle knows only the roster and a bucket array,
    so the entry-shaped basis is supplied here.
    """
    if CORRECTED:
        return oracle._basis_document(roster, page_size)
    addresses = [int(row["lba"]) for row in roster]
    low, high = min(addresses), max(addresses)
    span = high - low
    intervals = []
    if span == 0:
        intervals = [(low, high)]
    else:
        count = min(12, span)
        for index in range(count):
            first = low + (index * span) // count
            last = high if index + 1 == count else low + ((index + 1) * span) // count - 1
            intervals.append((first, last))
    return {"events": {"page": 0, "page_size": page_size, "page_count": 1,
                       "events": json.loads(json.dumps(roster))},
            "distributions": {
                "lba_observations": len(addresses),
                "lba_buckets": [
                    {"from_lba": str(first), "to_lba": str(last),
                     "count": sum(1 for value in addresses
                                  if first <= value <= last)}
                    for first, last in intervals]}}


def probe(label, receipt, document, needle):
    failures = oracle.roster_failures(document, receipt, 50)
    joined = " | ".join(failures)
    if not failures:
        failed.append(label)
        print("ACCEPTED  %-56s :: (no failure reported)" % label)
    elif needle not in joined:
        failed.append(label)
        print("WRONG-REASON %-52s :: %s" % (label, joined[:150]))
    else:
        print("REFUSED   %-56s :: %s" % (label, joined[:110]))


roster = [EVENT]
receipt = receipt_of(roster)
basis = document_of(roster)
baseline = oracle.roster_failures(basis, receipt, 50)
print("baseline (unmodified document) :: %s"
      % ("accepted" if not baseline else " | ".join(baseline)[:200]))
if baseline:
    failed.append("baseline")

print()
print("R01 - the event oracle on a semantically altered event")
altered = json.loads(json.dumps(basis))
row = altered["events"]["events"][0]
row.update({"sense_key": 0, "asc": 0, "ascq": 0, "unresolved": False})
probe("R01 index/lba preserved; sense_key, asc, ascq, unresolved replaced",
      receipt, altered, "sense_key")

print()
print("R02(a) - overlapping intervals that double-count and omit")
pair = [{"index": 1, "lba": "10", "accumulated_power_on_minutes": "100",
         "sense_key": 3, "asc": 17, "ascq": 4,
         "reassign_status": "not_reassigned", "recovered": False,
         "unresolved": True},
        {"index": 2, "lba": "20", "accumulated_power_on_minutes": "200",
         "sense_key": 3, "asc": 17, "ascq": 4,
         "reassign_status": "not_reassigned", "recovered": False,
         "unresolved": True}]
pair_receipt = receipt_of(pair)
pair_basis = document_of(pair)
pair_basis["distributions"]["lba_buckets"] = [
    {"from_lba": "10", "to_lba": "10", "count": 1},
    {"from_lba": "10", "to_lba": "10", "count": 1}]
probe("R02(a) address 10 counted twice, address 20 omitted, total 2",
      pair_receipt, pair_basis, "more than once")

print()
print("R02(b) - the observation total removed")
missing_total = json.loads(json.dumps(pair_basis))
missing_total["distributions"]["lba_buckets"] = [
    {"from_lba": "10", "to_lba": "20", "count": 2}]
missing_total["distributions"].pop("lba_observations", None)
probe("R02(b) lba_observations removed entirely",
      pair_receipt, missing_total, "no lba_observations total")

print()
print("oracle under test: %s (%s)" % (ORACLE,
                                      "corrected" if CORRECTED else "entry"))
if failed:
    print("RESULT: RED - %d witness(es) not refused for the intended reason: %s"
          % (len(failed), "; ".join(failed)))
    sys.exit(1)
print("RESULT: GREEN - the baseline is accepted and every corruption is "
      "refused for its intended reason")
sys.exit(0)
