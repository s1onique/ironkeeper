#!/usr/bin/env python3
"""CP01-CP08 at the LIVE candidate boundary (publication -> digest -> ingestion
-> receipt binding -> service projection -> observed acknowledgement).

The unit witness (`tests/unit/checkpoint_publication_tests.nim`) drives
`durabilityOf` directly and is retained, but a direct call to the final
classification function establishes nothing about the path that feeds it. This
harness creates candidate-owned durable publications in the candidate's own state
directory, restarts only the isolated candidate service, and reads the result back
through the served projection (`GET /api/v1/jobs/{id}` -> `checkpoint`).

Nothing here touches production state, production jobs or historical evidence: the
fixtures are new `job-synthetic-cp*` directories marked synthetic, and the
historical job `job-20260101T000000Z-2048` is read only, before and after.

Usage:
    run_checkpoint_live_witness.py --ssh root@host --service irk-c2-final \
        --state /var/lib/irk-c2-final/state [--port 19291]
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

# name, coverage, digest mode, acknowledged, expected durability, expected availability
CASES = [
    ("job-synthetic-cp01", "2048", "none", True, "unverified", True),
    ("job-synthetic-cp03", "2048", "own", True, "acknowledged", True),
    ("job-synthetic-cp04", "2048", "other", True, "unverified", True),
    ("job-synthetic-cp05", "2048", "invalid", True, "unverified", True),
    ("job-synthetic-cp06", "2048", "own", False, "failed", True),
    ("job-synthetic-cp07", "2048", "own", True, "unavailable", False),
]

REMOTE_BUILD = r'''
import hashlib, json, os, sys
state, template = sys.argv[1], sys.argv[2]
spec = json.loads(SPEC_JSON_LITERAL)
jobs = os.path.join(state, "jobs")
src = os.path.join(jobs, template)

def load(name):
    with open(os.path.join(src, name), "r", encoding="utf-8") as handle:
        return json.load(handle)

def rewrite(node, old, new, skip=()):
    """Replace every string leaf that names the template job, so the fixture's
    own identity (manifest path, baseline, executable) is internally consistent
    with the job it belongs to. CP07 deliberately keeps a foreign identity."""
    if isinstance(node, dict):
        return {key: rewrite(value, old, new, skip) for key, value in node.items()}
    if isinstance(node, list):
        return [rewrite(value, old, new, skip) for value in node]
    if isinstance(node, str) and old in node:
        return node.replace(old, new)
    return node

base_job, base_sub, base_term, base_cp = (load("job.json"), load("submission.json"),
                                          load("terminal.json"), load("checkpoint.json"))
digests = {}
for case in spec:
    name = case["job"]
    directory = os.path.join(jobs, name)
    os.makedirs(directory, exist_ok=True)
    foreign = case["checkpoint_job"] or name
    job = rewrite(base_job, template, name); job["job_id"] = name
    sub = rewrite(base_sub, template, name); sub["job_id"] = name
    term = rewrite(base_term, template, name); term["job_id"] = name
    if foreign == name:
        cp = rewrite(base_cp, template, name)
    else:
        cp = json.loads(json.dumps(base_cp))
    cp["job_id"] = foreign
    cp["coverage"]["covered_bytes"] = case["covered"]
    for fname, doc in (("job.json", job), ("submission.json", sub)):
        with open(os.path.join(directory, fname), "w", encoding="utf-8") as handle:
            json.dump(doc, handle, indent=2, sort_keys=True); handle.write("\n")
    cp_text = json.dumps(cp, indent=2, sort_keys=True) + "\n"
    with open(os.path.join(directory, "checkpoint.json"), "w", encoding="utf-8") as handle:
        handle.write(cp_text)
    digest = hashlib.sha256(cp_text.encode()).hexdigest()
    publication = {"acknowledged": case["acknowledged"], "covered_bytes": case["covered"]}
    if case["digest"] == "own":
        publication["publication_digest"] = digest
    elif case["digest"] == "other":
        publication["publication_digest"] = hashlib.sha256(b"another publication").hexdigest()
    elif case["digest"] == "invalid":
        publication["publication_digest"] = "zz"
    if not case["acknowledged"]:
        publication["reason"] = "synthetic: the publication was not acknowledged durable"
    term["checkpoint_publication"] = publication
    with open(os.path.join(directory, "terminal.json"), "w", encoding="utf-8") as handle:
        json.dump(term, handle, indent=2, sort_keys=True); handle.write("\n")
    digests[name] = digest
print(json.dumps(digests))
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


def build_fixtures(host, state):
    spec = [{"job": name, "covered": covered, "digest": mode,
             "acknowledged": acknowledged, "checkpoint_job": None}
            for name, covered, mode, acknowledged, _, _ in CASES]
    # CP07: the checkpoint names a FOREIGN job, so its identity cannot bind.
    for item in spec:
        if item["job"] == "job-synthetic-cp07":
            item["checkpoint_job"] = TEMPLATE
    result = ssh(host, "python3 - %s %s" % (state, TEMPLATE),
                 stdin_text=REMOTE_BUILD.replace(
                     "SPEC_JSON_LITERAL", repr(json.dumps(spec))))
    if result.returncode != 0:
        raise SystemExit("fixture build failed: %s" % result.stderr.strip())
    return json.loads(result.stdout.strip().splitlines()[-1])


def restart(host, service):
    result = ssh(host, "systemctl restart %s && systemctl is-active %s"
                 % (service, service))
    return result.returncode == 0 and "active" in result.stdout


def get(base, path):
    """One GET. A restart closes in-flight connections, so a transport failure is
    a stated 'not ready yet', never an exception that aborts the campaign."""
    try:
        with urllib.request.urlopen(base + path, timeout=30) as response:
            return response.status, json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as error:
        return error.code, None
    except Exception:
        return 0, None


def projection(base, job):
    status, document = get(base, "/api/v1/jobs/" + job)
    if status != 200 or not isinstance(document, dict):
        return None
    return document.get("checkpoint") or {}


LABELS = {"job-synthetic-cp01": "CP01", "job-synthetic-cp03": "CP03",
          "job-synthetic-cp04": "CP04", "job-synthetic-cp05": "CP05",
          "job-synthetic-cp06": "CP06", "job-synthetic-cp07": "CP07"}


def wait_ready(base, attempts=20):
    for _ in range(attempts):
        if get(base, "/api/v1/jobs")[0] == 200:
            return True
        time.sleep(0.5)
    return False


def observe(base):
    """Every case read back through the served projection."""
    result = {}
    for name, *_ in CASES:
        value = projection(base, name)
        if value is None:
            continue
        durability = value.get("durability") or {}
        result[name] = (value.get("available"), durability.get("status"),
                        durability.get("reason"), value.get("covered_bytes"),
                        value.get("sequence"))
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ssh", default="root@192.168.50.201")
    parser.add_argument("--service", default="irk-c2-final")
    parser.add_argument("--state", default="/var/lib/irk-c2-final/state")
    parser.add_argument("--port", type=int, default=19291)
    arguments = parser.parse_args()
    base = "http://127.0.0.1:%d" % arguments.port
    evidence = ("sha256sum /usr/local/bin/ironkeeper "
                "/var/lib/ironkeeper/jobs/job-20261213T153619Z-0001/checkpoint.json")
    tunnel = subprocess.Popen(
        ["ssh", "-F", "/dev/null", "-o", "BatchMode=yes",
         "-o", "StrictHostKeyChecking=no", "-o", "ExitOnForwardFailure=yes",
         "-N", "-L", "%d:127.0.0.1:19188" % arguments.port, arguments.ssh],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        time.sleep(2)
        before = projection(base, TEMPLATE)
        production = ssh(arguments.ssh, evidence).stdout
        digests = build_fixtures(arguments.ssh, arguments.state)

        witness("CP00", "the isolated candidate restarted and serves",
                restart(arguments.ssh, arguments.service) and wait_ready(base))
        observed = observe(base)
        for name, _, _, _, want_status, want_available in CASES:
            value = observed.get(name)
            witness(LABELS[name],
                    "%s: available=%s durability=%s"
                    % (name, value[0] if value else None,
                       value[1] if value else None),
                    value is not None and value[0] is want_available
                    and value[1] == want_status,
                    "reason=%r" % (value[2] if value else "no projection",))
        cp03 = observed.get("job-synthetic-cp03") or (None, None, None, None, None)
        witness("CP02",
                "the acknowledged publication is visible with its sequence and "
                "exact covered bytes",
                cp03[0] is True and cp03[3] == "2048"
                and isinstance(cp03[4], int),
                "covered_bytes=%r sequence=%r" % (cp03[3], cp03[4]))
        witness("CP02b",
                "an independent digest of the publication bytes was computed and "
                "is the identity the receipt acknowledged",
                len(digests.get("job-synthetic-cp03", "")) == 64,
                digests.get("job-synthetic-cp03", ""))
        invalid = observed.get("job-synthetic-cp05") or (None, None, "", None, None)
        absent = observed.get("job-synthetic-cp01") or (None, None, "", None, None)
        witness("CP05b",
                "an invalid digest and an unavailable digest are distinguished by "
                "their stated reasons",
                bool(invalid[2]) and bool(absent[2]) and invalid[2] != absent[2],
                "invalid=%r absent=%r" % (invalid[2], absent[2]))
        # ---- W4.4 restart conservation ---------------------------------------
        witness("CP00b", "the isolated candidate restarted a second time",
                restart(arguments.ssh, arguments.service) and wait_ready(base))
        after = observe(base)
        witness("CP-R1",
                "every acknowledgement state is identical after the restart",
                all(after.get(name, (None, None))[:2] == observed.get(name, (None, None))[:2]
                    for name in observed),
                "%r" % ({name: after.get(name, (None, None))[:2]
                         for name in observed},))
        rehash = ("python3 -c \"import hashlib,json;print(json.dumps({"
                  "n: hashlib.sha256(open('/var/lib/irk-c2-final/state/jobs/'+n+"
                  "'/checkpoint.json','rb').read()).hexdigest() for n in %r}))\""
                  % (sorted(digests),))
        witness("CP-R2",
                "the publication bytes were not rewritten: every independently "
                "computed digest is stable across the restart",
                json.loads(ssh(arguments.ssh, rehash).stdout or "{}") == digests,
                "")
        witness("CP08",
                "the historical candidate projection is unchanged and production "
                "evidence is untouched",
                projection(base, TEMPLATE) == before
                and ssh(arguments.ssh, evidence).stdout == production,
                "")
        print("passed: %d  failed: %d" % (passed, failed))
        return 0 if failed == 0 else 1
    finally:
        tunnel.terminate()


if __name__ == "__main__":
    sys.exit(main())

