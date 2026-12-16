#!/usr/bin/env python3
"""The witness runner contract.

The predecessor runner accepted an output file if it merely contained

    grep -q "^passed: "   and   grep -q "failed: 0$"

which admits `passed: 0 failed: 0`, an incomplete witness population, duplicate
identities, contradictory results and more than one terminal summary. A runner
that accepts those cannot tell "everything passed" from "nothing ran".

This runner decides from an **expected manifest that is independent of the run
output**: the manifest names every witness the contract requires, so a missing
witness is a failure rather than an absence nobody notices.

Usage:
    witness_runner.py --output OUT --manifest MANIFEST [--exec-status N]
                      [--expect-fail ID[,ID...]]
    witness_runner.py --self-test        # exercises WR01-WR12
"""

import argparse
import re
import sys

SUMMARY_PASSED = re.compile(r"^passed: (\d+)$")
SUMMARY_FAILED = re.compile(r"^failed: (\d+)$")
# The incumbent witness footers publish both counts on ONE line:
#     `passed: 34  failed: 0`
# That is the grammar every historical dashboard transcript uses, so it is a
# valid terminal summary and must be recognised as exactly one summary. A runner
# that knew only the two-line form refused every correct population the moment it
# was wired into the real entry points; recognising the incumbent form keeps the
# historical transcript grammar authoritative instead of rewriting four witnesses
# to suit the verifier.
SUMMARY_COMBINED = re.compile(r"^passed: (\d+)\s+failed: (\d+)$")

RESULT_LINE = re.compile(r"^(\S+) (PASS|FAIL)(?: .*)?$")


class Verdict:
    def __init__(self):
        self.problems = []

    def fail(self, ident, reason):
        self.problems.append("%s: %s" % (ident, reason))

    def ok(self):
        return not self.problems


def parse(output, exec_status, manifest, expect_fail):
    """Return (verdict, details). Pure: no filesystem, no process access."""
    verdict = Verdict()

    if output.strip() == "":
        verdict.fail("WR01", "the output is empty, so nothing was established")
        return verdict, {"results": []}

    passed_lines = []
    failed_lines = []
    results = []
    # The incumbent transcript grammar for one result line:
    #     `ok   RC14  <detail>`   and   `FAIL S12  <detail>`
    # This is what the witnesses in this repository actually print. A runner that
    # knew only `<id> PASS` read every healthy population as empty and refused it,
    # which the first integration run demonstrated.
    incumbent_result = re.compile(r"^(ok|FAIL)\s+(\S+)")
    for line in output.splitlines():
        stripped = line.strip()
        match = SUMMARY_PASSED.match(stripped)
        if match:
            passed_lines.append(int(match.group(1)))
            continue
        match = SUMMARY_FAILED.match(stripped)
        if match:
            failed_lines.append(int(match.group(1)))
            continue
        match = SUMMARY_COMBINED.match(stripped)
        if match:
            # The incumbent one-line footer, treated as exactly one summary.
            # A repeated one-line footer is still two summaries, so WR07 fires.
            passed_lines.append(int(match.group(1)))
            failed_lines.append(int(match.group(2)))
            continue
        if stripped.startswith("passed:") or stripped.startswith("failed:"):
            verdict.fail("WR08", "malformed summary line: %r" % stripped)
            continue
        match = incumbent_result.match(stripped)
        if match:
            results.append((match.group(2),
                            "PASS" if match.group(1) == "ok" else "FAIL"))
            continue
        match = RESULT_LINE.match(stripped)
        if match:
            results.append((match.group(1), match.group(2)))

    # ---- WR07 / WR08: exactly one well-formed terminal summary ------------
    if len(passed_lines) != 1:
        verdict.fail("WR07", "expected exactly one 'passed:' summary, saw %d"
                     % len(passed_lines))
    if len(failed_lines) != 1:
        verdict.fail("WR07", "expected exactly one 'failed:' summary, saw %d"
                     % len(failed_lines))
    if not verdict.ok():
        return verdict, {"results": results}

    passed_count = passed_lines[0]
    failed_count = failed_lines[0]

    # ---- WR02: a run that reports nothing is not a passing run ------------
    if passed_count == 0 and failed_count == 0:
        verdict.fail("WR02", "the summary reports zero witnesses, which is not "
                             "a passing population")
        return verdict, {"results": results}

    expected = list(manifest)
    expected_set = set(expected)
    if len(expected_set) != len(expected):
        verdict.fail("WR04", "the manifest itself carries duplicate identities")

    observed_ids = [ident for ident, _ in results]
    seen = {}
    for ident, state in results:
        if ident in seen:
            if seen[ident] != state:
                verdict.fail("WR06", "identity %s is reported both %s and %s"
                             % (ident, seen[ident], state))
            else:
                verdict.fail("WR04", "identity %s is reported more than once"
                             % ident)
            continue
        seen[ident] = state

    missing = expected_set - set(observed_ids)
    if missing:
        verdict.fail("WR03", "mandatory witness(es) absent: %s"
                     % ", ".join(sorted(missing)))
    unexpected = set(observed_ids) - expected_set
    if unexpected:
        verdict.fail("WR05", "unexpected witness(es) present: %s"
                     % ", ".join(sorted(unexpected)))

    # ---- the summary must agree with the bodies it summarises -------------
    body_pass = sum(1 for _, state in results if state == "PASS")
    body_fail = sum(1 for _, state in results if state == "FAIL")
    if body_pass != passed_count:
        verdict.fail("WR06", "the summary claims %d PASS and the bodies carry %d"
                     % (passed_count, body_pass))
    if body_fail != failed_count:
        verdict.fail("WR06", "the summary claims %d FAIL and the bodies carry %d"
                     % (failed_count, body_fail))
    if len(results) != len(expected_set):
        verdict.fail("WR06", "%d results for %d manifest identities"
                     % (len(results), len(expected_set)))

    # ---- expected failures, by identity (WR10 / WR12) ---------------------
    should_fail = set(expect_fail)
    actual_fail = {ident for ident, state in results if state == "FAIL"}
    for ident in sorted(should_fail - actual_fail):
        verdict.fail("WR10", "expected %s to fail and it did not" % ident)
    for ident in sorted(actual_fail - should_fail):
        verdict.fail("WR10", "%s failed and no reversal expected it" % ident)

    # ---- WR09: the execution status must agree with the summary ----------
    if exec_status not in (0, None) and failed_count == 0:
        verdict.fail("WR09", "the execution exited %d while the summary claims "
                             "no failure" % exec_status)

    return verdict, {"passed": passed_count, "failed": failed_count,
                     "results": results}


def read_manifest(path):
    """One witness identity per line; blank lines and `#` comments ignored."""
    identities = []
    with open(path, "r", encoding="utf-8") as handle:
        for line in handle:
            entry = line.strip()
            if not entry or entry.startswith("#"):
                continue
            identities.append(entry)
    return identities


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output")
    parser.add_argument("--manifest")
    parser.add_argument("--exec-status", type=int, default=None)
    parser.add_argument("--expect-fail", default="")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args(argv)

    if args.self_test:
        return self_test()

    if not args.output or not args.manifest:
        parser.error("--output and --manifest are required")

    with open(args.output, "r", encoding="utf-8", errors="replace") as handle:
        output = handle.read()
    manifest = read_manifest(args.manifest)
    expect_fail = [entry for entry in args.expect_fail.split(",") if entry]

    verdict, details = parse(output, args.exec_status, manifest, expect_fail)
    if verdict.ok():
        print("RUNNER_VERDICT=ADMITTED passed=%d failed=%d manifest=%d"
              % (details["passed"], details["failed"], len(set(manifest))))
        return 0
    print("RUNNER_VERDICT=REFUSED")
    for problem in verdict.problems:
        print("  " + problem)
    return 1


def self_test():
    """WR01-WR12: the ten negative controls must be refused, two accepted."""
    manifest = ["A", "B"]
    cases = [
        ("WR01 empty output", "", [], None, False),
        ("WR02 zero-witness summary", "passed: 0\nfailed: 0\n", [], None, False),
        ("WR03 missing mandatory", "A PASS\npassed: 1\nfailed: 0\n", [],
         None, False),
        ("WR04 duplicate identity", "A PASS\nA PASS\npassed: 2\nfailed: 0\n",
         [], None, False),
        ("WR05 unexpected identity", "A PASS\nZ PASS\npassed: 2\nfailed: 0\n",
         [], None, False),
        ("WR06 contradictory states", "A PASS\nA FAIL\npassed: 1\nfailed: 1\n",
         ["A"], None, False),
        ("WR07 multiple summaries",
         "A PASS\nB PASS\npassed: 2\nfailed: 0\npassed: 2\nfailed: 0\n",
         [], None, False),
        ("WR08 malformed summary", "A PASS\nB PASS\npassed: two\nfailed: 0\n",
         [], None, False),
        ("WR09 non-zero execution", "A PASS\nB PASS\npassed: 2\nfailed: 0\n",
         [], 1, False),
        ("WR10 unrelated failure", "A PASS\nB FAIL\npassed: 1\nfailed: 1\n",
         ["A"], None, False),
        ("WR11 complete positive", "A PASS\nB PASS\npassed: 2\nfailed: 0\n",
         [], 0, True),
        ("WR12 expected reversal", "A PASS\nB FAIL\npassed: 1\nfailed: 1\n",
         ["B"], 1, True),
    ]

    failures = 0
    for label, output, expect_fail, exec_status, should_accept in cases:
        verdict, _ = parse(output, exec_status, manifest, expect_fail)
        accepted = verdict.ok()
        good = accepted == should_accept
        if not good:
            failures += 1
        print("%-28s %-6s expected %-8s %s"
              % (label, "ACCEPT" if accepted else "REFUSE",
                 "ACCEPT" if should_accept else "REFUSE",
                 "PASS" if good else "FAIL"))
        if not good:
            for problem in verdict.problems:
                print("        " + problem)

    print("passed: %d" % (len(cases) - failures))
    print("failed: %d" % failures)
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
