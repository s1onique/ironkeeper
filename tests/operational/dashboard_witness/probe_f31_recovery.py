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


def observe(host, command):
    """Run one observation and state whether it was *acquired*.

    A non-zero exit is no observation at all. Returning an empty document for it
    is what let a failed SSH call become an empty claim roster that compared
    equal to another failed call and passed as conservation: absence of evidence
    must never be read as evidence of absence.
    """
    result = ssh(host, command)
    if result.returncode != 0:
        return False, None, "observation failed (exit %d): %s" % (
            result.returncode,
            (result.stderr or "").strip().replace("\n", " ")[:160])
    return True, result.stdout, ""


def unit_property(host, service, prop):
    """(ok, value, detail) for one systemd property of the candidate unit."""
    ok, out, detail = observe(host, "systemctl show %s -p %s --value --no-pager"
                              % (service, prop))
    if not ok:
        return False, None, detail
    return True, out.strip(), ""


def witness(ident, statement, ok, detail=""):
    global passed, failed
    if ok:
        passed += 1
        print("%s PASS %s" % (ident, statement))
    else:
        failed += 1
        print("%s FAIL %s%s" % (ident, statement,
                                " [%s]" % detail if detail else ""))


inconclusive_count = 0


def inconclusive(ident, statement, detail=""):
    """Report a property that could not be established.

    A property that was not observed is neither a pass nor a contradiction.
    Reporting it as a pass is exactly the failure this campaign repairs, so it
    gets its own disposition and its own count.
    """
    global inconclusive_count
    inconclusive_count += 1
    print("%s INCONCLUSIVE %s%s" % (ident, statement,
                                    " [%s]" % detail if detail else ""))


def grants_admission(document):
    """Whether anywhere in the projection an admission decision was granted.

    A malformed durable submission must not be presented as admitted evidence,
    so the campaign looks for the authority the service publishes when it does
    admit an operation, wherever in the document the member sits.
    """
    if isinstance(document, dict):
        for key, value in document.items():
            if key == "admission_decision" and value == "granted":
                return True
            if grants_admission(value):
                return True
        return False
    if isinstance(document, list):
        return any(grants_admission(value) for value in document)
    return False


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
    """Every request claim, by identity and digest: a reclamation changes this.

    Returns (ok, roster, detail). `ok` is False when the roster could not be
    observed at all, and also when the `requests` directory is absent: an absent
    directory says nothing about whether claims were reclaimed, while an empty
    roster in an existing directory is a real observation of "no claims". Folding
    either of them into `{}` is what let two failed calls compare equal.
    """
    command = ("python3 -c \"import hashlib,json,os;r='%s/requests';"
               "print(json.dumps(None if not os.path.isdir(r) else "
               "{n: hashlib.sha256(open(os.path.join(r,n),'rb').read()).hexdigest() "
               "for n in sorted(os.listdir(r))}))\"" % state)
    ok, out, detail = observe(host, command)
    if not ok:
        return False, None, detail
    try:
        roster = json.loads(out)
    except ValueError:
        return False, None, "the claim roster was not parsable"
    if roster is None:
        return False, None, "the requests directory does not exist, so nothing was observed"
    return True, roster, ""


def units(host, job):
    """(ok, count, detail): the worker units that exist for `job` right now."""
    ok, out, detail = observe(host, "systemctl list-units --all --no-legend "
                              "'ironkeeper-job-%s*' | wc -l" % job)
    if not ok:
        return False, None, detail
    text = out.strip()
    if not text.isdigit():
        return False, None, "worker-unit count was not a number: %r" % text[:60]
    return True, int(text), ""


def launch_decisions(host, service, job, since):
    """(ok, count, detail): what the service *decided* about `job` since `since`.

    A live worker unit is only the current state of one attempt. A replay
    decision, or a launch attempt that failed or has already exited, leaves no
    unit behind, so the absence of a unit is not proof that no replay was decided
    or launched. The service's own log is read for that reason, and the
    observation must succeed: an unreadable log establishes nothing, which is a
    different statement from a log that records nothing.
    """
    result = ssh(host, "journalctl -u %s --since '%s' --no-pager -o cat 2>/dev/null "
                 "| grep -c -- '%s'" % (service, since, job))
    text = (result.stdout or "").strip()
    # `grep -c` exits 1 when it matched nothing: that is a successful observation
    # of "no mention", not a failed observation.
    if result.returncode in (0, 1) and text.isdigit():
        return True, int(text), ""
    return False, None, ("the service log was not observable (exit %d): %s"
                         % (result.returncode,
                            (result.stderr or "").strip().replace("\n", " ")[:160]))


MANDATORY_NEIGHBOUR_MEMBERS = ("job_id", "state", "operation")


def neighbour_projection(read, expected_job):
    """(ok, projection, detail): the neighbouring job's own recorded state.

    A projection is established only by a successful read of a document that
    names the expected job and carries the members the job's state is recorded
    in. Two failed reads, two absent documents and two empty documents all
    compare equal to each other, so equality between them states nothing about
    the neighbour and none of them is admitted as an observation.
    """
    status, document = read
    if status != 200 or not isinstance(document, dict):
        return False, None, "the neighbouring job was not observed (status %s)" % status
    if document.get("job_id") != expected_job:
        return False, None, ("the neighbouring job's identity is %r, expected %r"
                             % (document.get("job_id"), expected_job))
    missing = [member for member in MANDATORY_NEIGHBOUR_MEMBERS
               if document.get(member) in (None, "", {}, [])]
    if missing:
        return False, None, ("the neighbouring job's document lacks %s"
                             % ", ".join(missing))
    keep = {key: document.get(key) for key in
            ("job_id", "state", "state_reason", "attempt", "operation", "device",
             "checkpoint", "terminal", "authority", "executable")}
    keep.pop("device", None)
    return True, keep, ""


def conserved(before, after):
    """Whether two neighbour observations establish conservation.

    Both must have been acquired, and both must concern the expected job: a
    comparison of two failures, or of two absences, is not a conservation
    result. The detail names which side failed so a refusal is attributable.
    """
    if not before[0]:
        return False, "no before observation: " + before[2]
    if not after[0]:
        return False, "no after observation: " + after[2]
    if before[1] != after[1]:
        return False, "the neighbouring job's projection changed"
    return True, ""


def restart(host, service):
    """(ok, detail): a *successful* restart, established by the service itself.

    The exit status of `systemctl restart` is not the restart. The unit must come
    back active with the same authoritative identity and a new MainPID before the
    restart can be said to have happened; a service that failed to come back
    leaves the recovery campaign without a subject.
    """
    ok, pid_before, detail = unit_property(host, service, "MainPID")
    if not ok:
        return False, "the unit was not observable before the restart: " + detail
    result = ssh(host, "systemctl restart %s" % service)
    if result.returncode != 0:
        return False, ("systemctl restart exited %d: %s"
                       % (result.returncode,
                          (result.stderr or "").strip().replace("\n", " ")[:160]))
    deadline = time.time() + 60
    while time.time() < deadline:
        ok_state, state, _ = unit_property(host, service, "ActiveState")
        ok_pid, pid, _ = unit_property(host, service, "MainPID")
        if (ok_state and ok_pid and state == "active" and pid.isdigit()
                and int(pid) > 0 and pid != pid_before):
            return True, "restarted: MainPID %s -> %s" % (pid_before, pid)
        time.sleep(0.5)
    return False, "the unit did not return active with a new MainPID within 60s"


def containment(host, service, state):
    """Problems that would make this target something other than the candidate.

    Every fixture this probe writes and the restart it performs are aimed at a
    candidate-owned directory and a contained unit. A run against a production
    unit, a production state root or a service without containment would mutate
    evidence this campaign has no authority over, so the target is verified
    *before* anything is built and the run is refused if any check is unmet.
    """
    problems = []
    ok, user, detail = unit_property(host, service, "User")
    if not ok or user in ("", "root"):
        problems.append("the unit does not run as an unprivileged identity (%s)"
                        % (user or detail))
    for prop, expected in (("PrivateDevices", "yes"), ("DevicePolicy", "closed"),
                           ("NoNewPrivileges", "yes")):
        ok, value, detail = unit_property(host, service, prop)
        if not ok or value != expected:
            problems.append("%s=%s, expected %s" % (prop, value or detail, expected))
    ok, fragment, detail = unit_property(host, service, "FragmentPath")
    if not ok or fragment != "/etc/systemd/system/%s.service" % service:
        problems.append("the unit fragment is %s" % (fragment or detail))
    ok, real, detail = observe(host, "readlink -f %s" % state)
    if not ok or not real.strip():
        problems.append("the state root was not resolvable (%s)" % detail)
    else:
        resolved = real.strip()
        if not resolved.startswith("/var/lib/irk-") or "ironkeeper" in resolved:
            problems.append("the state root %s is not candidate-owned" % resolved)
    ok, owner, detail = observe(host, "stat -c %%U:%%G %s" % state)
    if not ok or not owner.strip():
        problems.append("fixture ownership was not observable (%s)" % detail)
    return problems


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
    absent = "job-synthetic-f31-absent"
    problems = containment(arguments.ssh, arguments.service, arguments.state)
    witness("F31-R00", "the campaign target is the authorized isolated candidate",
            not problems, "; ".join(problems))
    if problems:
        # Refused BEFORE any fixture is written or the unit is restarted.
        print("passed: %d  failed: %d  inconclusive: %d"
          % (passed, failed, inconclusive_count))
        return 2
    neighbour_before = neighbour_projection(
        get(base, "/api/v1/jobs/" + TEMPLATE), TEMPLATE)
    ok_claims_before, roster_before, claims_before_detail = claims(
        arguments.ssh, arguments.state)
    built = ssh(arguments.ssh, "python3 - %s %s %s %s"
                % (arguments.state, TEMPLATE, BAD, GOOD), stdin_text=REMOTE)
    witness("F31-R11a", "candidate-owned jobs were built",
            built.returncode == 0 and "built" in built.stdout,
            (built.stderr or "").strip()[:200])
    ok_since, since, _ = observe(arguments.ssh, "date -Is")
    restarted, restart_detail = restart(arguments.ssh, arguments.service)
    witness("F31-R11restart", "the candidate restarted successfully",
            restarted, restart_detail)
    for _ in range(120):
        if get(base, "/api/v1/status")[0] == 200:
            break
        time.sleep(0.5)
    status, listing = get(base, "/api/v1/status")
    witness("F31-R11", "the candidate service remains available after "
            "ingesting a malformed durable submission",
            status == 200 and isinstance(listing, dict), "status=%s" % status)
    ok_claims_after, roster_after, claims_after_detail = claims(
        arguments.ssh, arguments.state)
    if not (ok_claims_before and ok_claims_after):
        # Two unobserved rosters compare equal to each other, so comparing them
        # would be a comparison of two absences and not a result.
        inconclusive("F31-R08", "the request claim roster was not observable, "
                     "so no conservation is claimed",
                     claims_before_detail or claims_after_detail)
    else:
        witness("F31-R08", "no request claim was reclaimed or created by the "
                "malformed record, and both rosters were observed",
                roster_before == roster_after,
                "the request claim roster changed across the recovery")
    ok_units, unit_count, unit_detail = units(arguments.ssh, BAD)
    ok_log, mentions, log_detail = launch_decisions(
        arguments.ssh, arguments.service, BAD,
        since.strip() if ok_since else "1 hour ago")
    witness("F31-R09", "no worker unit exists for the malformed job AND the "
            "service recorded no replay decision or launch attempt for it",
            ok_units and unit_count == 0 and ok_log and mentions == 0,
            "; ".join(part for part in (unit_detail, log_detail) if part)
            or "units=%s log_mentions=%s" % (unit_count, mentions))
    neighbour_after = neighbour_projection(
        get(base, "/api/v1/jobs/" + TEMPLATE), TEMPLATE)
    kept, kept_detail = conserved(neighbour_before, neighbour_after)
    witness("F31-R10", "the valid neighbouring job's identity, recorded state and "
            "checkpoint projection are unchanged, both observations acquired",
            kept, kept_detail)
    good_status, good_document = get(base, "/api/v1/jobs/" + GOOD)
    witness("F31-R12", "a valid isolated submission is served on the authorized "
            "recovery path",
            good_status == 200 and isinstance(good_document, dict)
            and good_document.get("job_id") == GOOD, "status=%s" % good_status)
    bad_status, bad_document = get(base, "/api/v1/jobs/" + BAD)
    absent_status, absent_document = get(base, "/api/v1/jobs/" + absent)
    witness("F31-R12b", "the malformed durable submission is answered without "
            "being presented as admitted evidence",
            isinstance(bad_document, dict) and bad_status < 500
            and not grants_admission(bad_document),
            "status=%s" % bad_status)
    witness("F31-R13", "the service distinguishes a malformed durable submission "
            "from an absent job: the absent job is 404 with no document, while "
            "the malformed job is answered with a document that names it and "
            "grants it no admission",
            absent_status == 404 and absent_document is None
            and isinstance(bad_document, dict) and bad_status != absent_status
            and bad_document.get("job_id") == BAD
            and not grants_admission(bad_document),
            "malformed=%s absent=%s" % (bad_status, absent_status))
    print("passed: %d  failed: %d  inconclusive: %d"
          % (passed, failed, inconclusive_count))
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
