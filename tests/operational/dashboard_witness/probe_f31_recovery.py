#!/usr/bin/env python3
"""F31 service-level recovery witnesses (R08-R12) against the isolated candidate.

The ingestion half of F31 (R01-R07, R12a) is asserted by
`probe_f31_submission.nim`. What that probe cannot establish is what the SERVICE
does when a durable job carries a malformed submission: whether it reclaims a
claim it was never entitled to, whether it replays an operation, and whether its
neighbours and its own availability survive. Those are observed here, at the
contained candidate's binding, with candidate-owned synthetic jobs only.

Usage: probe_f31_recovery.py --ssh root@host --service irk-c2-final --port 19292
"""

import argparse
import json
import subprocess
import sys
import time
import urllib.error
import urllib.request

passed = 0
failed = 0
TEMPLATE = "job-20260101T000000Z-2048"
BAD = "job-synthetic-f31-bad"
GOOD = "job-synthetic-f31-good"

REMOTE = r'''
import json, os, shutil, sys
state, template, bad, good = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
jobs = os.path.join(state, "jobs")
source = os.path.join(jobs, template)

def rewrite(node, old, new):
    if isinstance(node, dict):
        return {key: rewrite(value, old, new) for key, value in node.items()}
    if isinstance(node, list):
        return [rewrite(value, old, new) for value in node]
    if isinstance(node, str) and old in node:
        return node.replace(old, new)
    return node

for name, mode in ((bad, "malformed"), (good, "valid")):
    target = os.path.join(jobs, name)
    if os.path.isdir(target):
        shutil.rmtree(target)
    shutil.copytree(source, target)
    for member in ("job.json", "submission.json", "checkpoint.json", "terminal.json"):
        path = os.path.join(target, member)
        if not os.path.isfile(path):
            continue
        with open(path, "r", encoding="utf-8") as handle:
            document = json.load(handle)
        document = rewrite(document, template, name)
        if member in ("job.json", "submission.json", "terminal.json"):
            document["job_id"] = name
        if member == "submission.json" and mode == "malformed":
            document.pop("authority", None)
        with open(path, "w", encoding="utf-8") as handle:
            json.dump(document, handle, indent=2, sort_keys=True); handle.write("\n")
print("built")
'''


def ssh(host, command, stdin_text=None):
    return subprocess.run(["ssh", "-F", "/dev/null", "-o", "BatchMode=yes",
                           "-o", "StrictHostKeyChecking=no", host, command],
                          input=stdin_text, capture_output=True, text=True)


def witness(ident, statement, ok, detail=""):
    global passed, failed
    if ok:
        passed += 1
        print("%s PASS %s" % (ident, statement))
    else:
        failed += 1
        print("%s FAIL %s%s" % (ident, statement,
                                " [%s]" % detail if detail else ""))


def get(host, path):
    """One read of the candidate's own binding, taken ON the host where it
    listens. An SSH port-forward is an extra failure mode that has nothing to do
    with the property under test; the first attempts failed on the forward while
    the service was active and serving."""
    command = ("curl -s -m 15 -w '\\n%{http_code}' http://127.0.0.1:19188" + path)
    result = ssh(host, command)
    if result.returncode != 0 or not result.stdout:
        return 0, None
    body, _, code = result.stdout.rpartition("\n")
    try:
        status = int(code.strip())
    except ValueError:
        return 0, None
    if status != 200:
        return status, None
    try:
        return status, json.loads(body)
    except ValueError:
        return status, None


def claims(host, state):
    """Every request claim, by identity and digest: a reclamation changes this."""
    command = ("python3 -c \"import hashlib,json,os;r='%s/requests';"
               "print(json.dumps({n: hashlib.sha256(open(os.path.join(r,n),'rb')"
               ".read()).hexdigest() for n in sorted(os.listdir(r))} if "
               "os.path.isdir(r) else {}))\"" % state)
    return json.loads(ssh(host, command).stdout or "{}")


def units(host, job):
    return ssh(host, "systemctl list-units --all --no-legend "
               "'ironkeeper-job-%s*' | wc -l" % job).stdout.strip()


def _neighbour_state(read):
    """The neighbouring job's own job state and evidence projection.

    The served document also carries a live `device` observation, re-read on every
    request; comparing whole documents across a restart therefore reported a
    difference that had nothing to do with the malformed neighbour (measured: the
    only differing member was `device`, 666 569 bytes on both sides). The
    property under test - a valid neighbouring job is unaffected - is stated on
    the members that carry that job's identity, recorded state and checkpoint
    evidence.
    """
    status, document = read
    if status != 200 or not isinstance(document, dict):
        return (status, None)
    keep = {key: document.get(key) for key in
            ("job_id", "state", "state_reason", "attempt", "operation", "device",
             "checkpoint", "terminal", "authority", "executable")}
    keep.pop("device", None)
    return (status, keep)


def open_tunnel(ssh_target, port):
    return subprocess.Popen(
        ["ssh", "-F", "/dev/null", "-o", "BatchMode=yes",
         "-o", "StrictHostKeyChecking=no", "-o", "ExitOnForwardFailure=yes",
         "-N", "-L", "%d:127.0.0.1:19188" % port, ssh_target],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ssh", default="root@192.168.50.201")
    parser.add_argument("--service", default="irk-c2-final")
    parser.add_argument("--state", default="/var/lib/irk-c2-final/state")
    parser.add_argument("--port", type=int, default=19292)
    arguments = parser.parse_args()
    base = arguments.ssh
    tunnel = None
    try:
        neighbour_before = get(base, "/api/v1/jobs/" + TEMPLATE)
        claims_before = claims(arguments.ssh, arguments.state)
        built = ssh(arguments.ssh, "python3 - %s %s %s %s"
                    % (arguments.state, TEMPLATE, BAD, GOOD), stdin_text=REMOTE)
        witness("F31-R11a", "candidate-owned jobs were built",
                built.returncode == 0 and "built" in built.stdout,
                built.stderr.strip()[:200])
        ssh(arguments.ssh, "systemctl restart %s" % arguments.service)
        for _ in range(120):
            if get(base, "/api/v1/status")[0] == 200:
                break
            time.sleep(0.5)
        status, listing = get(base, "/api/v1/status")
        witness("F31-R11", "the candidate service remains available after "
                "ingesting a malformed durable submission",
                status == 200 and isinstance(listing, dict),
                "status=%s" % status)
        witness("F31-R08", "no request claim was reclaimed or created by the "
                "malformed record",
                claims(arguments.ssh, arguments.state) == claims_before, "")
        witness("F31-R09", "no worker unit exists for the malformed job, so no "
                "operation was replayed across the restart",
                units(arguments.ssh, BAD) == "0", units(arguments.ssh, BAD))
        witness("F31-R10", "the valid neighbouring job's job identity, recorded "
                "state and checkpoint projection are unchanged",
                _neighbour_state(get(base, "/api/v1/jobs/" + TEMPLATE))
                == _neighbour_state(neighbour_before), "")
        good_status, good_document = get(base, "/api/v1/jobs/" + GOOD)
        bad_status, _ = get(base, "/api/v1/jobs/" + BAD)
        witness("F31-R12", "a valid isolated submission is served on the "
                "authorized recovery path",
                good_status == 200 and isinstance(good_document, dict)
                and good_document.get("job_id") == GOOD,
                "status=%s" % good_status)
        witness("F31-R12b", "the malformed job is answered with a contract "
                "response rather than a crash", bad_status in (200, 404, 409, 422),
                "status=%s" % bad_status)
        print("passed: %d  failed: %d" % (passed, failed))
        return 0 if failed == 0 else 1
    finally:
        if tunnel:
            tunnel.terminate()


if __name__ == "__main__":
    sys.exit(main())

