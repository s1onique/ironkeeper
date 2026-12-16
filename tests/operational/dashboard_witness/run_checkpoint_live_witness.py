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
import os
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


def observe_ssh(host, command):
    """(ok, stdout, detail): whether an observation was actually acquired.

    A command that could not be run is not a command that reported "unchanged".
    """
    result = ssh(host, command)
    if result.returncode != 0:
        return False, "", "observation failed (exit %d): %s" % (
            result.returncode,
            (result.stderr or "").strip().replace("\n", " ")[:160])
    return True, result.stdout, ""


HEX_DIGITS = "0123456789abcdef"


def is_digest(text):
    return (isinstance(text, str) and len(text) == 64
            and all(character in HEX_DIGITS for character in text))


def publication_digest_of(document):
    """The digest the terminal receipt acknowledged, read from its own document."""
    if not isinstance(document, dict):
        return None
    terminal = document.get("terminal")
    if not isinstance(terminal, dict):
        return None
    publication = terminal.get("checkpoint_publication")
    if not isinstance(publication, dict):
        return None
    return publication.get("publication_digest")


def digests_agree(independent, acknowledged):
    """Whether an independently computed digest is the acknowledged identity.

    A 64-character string is not an agreement: the digest computed from the
    publication bytes must be the digest the receipt bound, or the
    acknowledgement is unverified rather than verified.
    """
    return (is_digest(independent) and is_digest(acknowledged)
            and independent == acknowledged)


def acknowledgement_conserved(before, after, expected_names):
    """Whether every case was observed twice and its projection is unchanged.

    An empty observation set satisfies "all names agree" vacuously, so the set of
    names must be exactly the declared case population on both sides before any
    equality can mean anything.
    """
    if not before or not after:
        return False, "no complete observation"
    expected = set(expected_names)
    if set(before) != expected or set(after) != expected:
        return False, ("observed %r / %r, expected %r"
                       % (sorted(before), sorted(after), sorted(expected)))
    changed = [name for name in expected_names if before.get(name) != after.get(name)]
    return (not changed), ("changed: %s" % ", ".join(changed))


def publication_bytes_stable(acquired, recomputed, published):
    """Whether recomputed digests establish that the bytes were not rewritten."""
    if not acquired:
        return False, "the publication bytes were not observable"
    if not isinstance(recomputed, dict) or not published:
        return False, "no digest population was observed"
    if set(recomputed) != set(published):
        return False, "the digest population differs from the published one"
    changed = [name for name in published
               if recomputed.get(name) != published.get(name)]
    return (not changed), ("rewritten: %s" % ", ".join(changed))


def historical_preserved(before, after, acquired, evidence_before, evidence_after):
    """Whether the historical projection and the production evidence survived.

    Two failed reads are equal to each other, so preservation requires both
    observations to have been acquired and to have produced a document.
    """
    if not (isinstance(before, dict) and before):
        return False, "the historical projection was not read before the campaign"
    if not (isinstance(after, dict) and after):
        return False, "the historical projection was not read after the campaign"
    if before != after:
        return False, "the historical projection changed"
    if not acquired or not evidence_before.strip() or not evidence_after.strip():
        return False, "the production evidence was not observed on both sides"
    if evidence_before != evidence_after:
        return False, "the production evidence changed"
    return True, ""


VOLATILE_MEMBERS = ("device", "telemetry", "progress", "progress_published",
                    "updated_at")
REQUIRED_HISTORICAL_MEMBERS = ("job_id", "state", "checkpoint", "terminal",
                               "authority", "executable")


def stable_projection(document):
    """(ok, projection, detail): the historical job's own recorded state.

    The served document also carries live observations - the device, telemetry
    and the progress clock - which are re-read on every request; comparing whole
    documents across a restart therefore reports a difference that has nothing to
    do with the historical job. The members that record the job are compared, and
    they must be present: a projection that names none of them establishes
    nothing, and two such projections are equal only to each other.
    """
    if not isinstance(document, dict) or not document:
        return False, None, "the historical job was not observed"
    missing = [member for member in REQUIRED_HISTORICAL_MEMBERS
               if document.get(member) in (None, "", {}, [])]
    if missing:
        return False, None, ("the historical projection lacks %s"
                             % ", ".join(missing))
    keep = {key: value for key, value in document.items()
            if key not in VOLATILE_MEMBERS}
    return True, keep, ""


RECEIPT_READER = r'''
import hashlib, json, os, sys
state, job = sys.argv[1], sys.argv[2]
directory = os.path.join(state, "jobs", job)
try:
    with open(os.path.join(directory, "terminal.json"), "r", encoding="utf-8") as handle:
        terminal = json.load(handle)
    publication = terminal.get("checkpoint_publication") or {}
    with open(os.path.join(directory, "checkpoint.json"), "rb") as handle:
        independent = hashlib.sha256(handle.read()).hexdigest()
except (OSError, ValueError) as problem:
    print(json.dumps({"error": str(problem)}))
    raise SystemExit(0)
print(json.dumps({"acknowledged": publication.get("publication_digest"),
                  "independent": independent}))
'''


def publication_identity(host, state, job):
    """(ok, acknowledged, independent, detail) for one durable publication.

    The acknowledgement lives in the terminal receipt, which the service does not
    project; the digest is therefore read from the receipt itself and recomputed
    from the publication bytes on the host, so both sides of the comparison are
    observations of that job's own artefacts rather than of a rendering of them.
    """
    result = ssh(host, "python3 - %s %s" % (state, job), stdin_text=RECEIPT_READER)
    if result.returncode != 0 or not result.stdout.strip():
        return False, None, None, ("the publication artefacts were not observable"
                                   " (exit %d)" % result.returncode)
    try:
        parsed = json.loads(result.stdout.strip().splitlines()[-1])
    except ValueError:
        return False, None, None, "the publication artefacts were not parsable"
    if parsed.get("error"):
        return False, None, None, str(parsed["error"])
    return True, parsed.get("acknowledged"), parsed.get("independent"), ""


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
    """Restart the candidate and establish that it came back, or say why not.

    `systemctl restart` reports the *request*, and a single `is-active` sample
    reports whatever that moment happened to hold. The unit is therefore polled
    to `active`, and a restart that never reaches it is reported with the last
    observed state instead of a bare False.
    """
    ok, out, detail = observe_ssh(host, "systemctl restart %s" % service)
    if not ok:
        return False, detail
    deadline = time.time() + 60
    last = "not sampled"
    while time.time() < deadline:
        ok_state, state, state_detail = observe_ssh(
            host, "systemctl is-active %s" % service)
        last = state.strip() if ok_state else state_detail
        if ok_state and last == "active":
            return True, "active"
        time.sleep(0.5)
    return False, "the unit did not reach active within 60s (last: %s)" % last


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


def wait_ready(base, seconds=60):
    """Wait until the candidate answers its own listing, or report that it did not.

    The first request after a restart is refused while the unit is still coming
    back, and the tunnel needs a moment to exist. A fixed attempt count expired
    while the service was still starting, which reported a candidate that was in
    fact serving as unavailable; the budget is therefore a deadline.
    """
    deadline = time.time() + seconds
    while time.time() < deadline:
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
        historical_before_status, historical_before = get(
            base, "/api/v1/jobs/" + TEMPLATE)
        production_ok, production, production_detail = observe_ssh(
            arguments.ssh, evidence)
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        import candidate_containment
        # The target is verified BEFORE a fixture is written or the unit is
        # restarted: a production or unowned target is refused here, not
        # discovered by the damage it caused.
        containment = candidate_containment.problems(
            arguments.ssh, arguments.service, arguments.state, 19188)
        witness("CP00c",
                "the campaign target is the authorized isolated candidate",
                not containment, "; ".join(containment))
        if containment:
            print("refused before any fixture was written or the unit restarted")
            return 2
        digests = build_fixtures(arguments.ssh, arguments.state)

        restart_ok, restart_detail = restart(arguments.ssh, arguments.service)
        witness("CP00", "the isolated candidate restarted and serves",
                restart_ok and wait_ready(base),
                restart_detail if not restart_ok
                else "the candidate did not answer within the readiness deadline")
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
        cp03_status, cp03_document = get(base, "/api/v1/jobs/job-synthetic-cp03")
        identity_ok, cp03_acknowledged, cp03_independent, identity_detail = (
            publication_identity(arguments.ssh, arguments.state,
                                 "job-synthetic-cp03"))
        witness("CP02b",
                "the receipt acknowledges the digest independently computed from "
                "the publication bytes",
                cp03_status == 200 and identity_ok
                and digests_agree(cp03_independent, cp03_acknowledged),
                "independent=%r acknowledged=%r %s"
                % (cp03_independent, cp03_acknowledged, identity_detail))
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
        conserved, conserved_detail = acknowledgement_conserved(
            observed, after, [name for name, *_ in CASES])
        witness("CP-R1",
                "every case was observed before and after the restart and its "
                "availability, durability, covered bytes and publication sequence "
                "are identical",
                conserved, conserved_detail)
        rehash_command = (
            "python3 -c \"import hashlib,json;print(json.dumps({"
            "n: hashlib.sha256(open(%r+'/jobs/'+n+'/checkpoint.json','rb')"
            ".read()).hexdigest() for n in %r}))\""
            % (arguments.state, sorted(digests)))
        rehash_ok, rehash_out, rehash_detail = observe_ssh(
            arguments.ssh, rehash_command)
        recomputed = None
        if rehash_ok and rehash_out.strip():
            try:
                recomputed = json.loads(rehash_out)
            except ValueError:
                recomputed = None
        stable, stable_detail = publication_bytes_stable(
            rehash_ok, recomputed, digests)
        witness("CP-R2",
                "the publication bytes were not rewritten: every digest recomputed "
                "in the candidate's own state path equals the digest computed at "
                "publication",
                stable, stable_detail or rehash_detail)
        state_ok = (arguments.state.startswith("/var/lib/irk-")
                    and "ironkeeper" not in arguments.state)
        witness("CP-R2b",
                "the digest recomputation used a candidate-owned state path",
                state_ok, "state=%r" % arguments.state)
        historical_after_status, historical_after = get(
            base, "/api/v1/jobs/" + TEMPLATE)
        before_ok, before_stable, before_detail = stable_projection(historical_before)
        after_ok, after_stable, after_detail = stable_projection(historical_after)
        evidence_ok, evidence_after, evidence_detail = observe_ssh(
            arguments.ssh, evidence)
        preserved, preserved_detail = historical_preserved(
            before_stable if before_ok else None,
            after_stable if after_ok else None,
            evidence_ok, production, evidence_after)
        witness("CP08",
                "the historical job's own recorded projection is unchanged and "
                "production evidence is untouched, with the stable members "
                "required and both observations acquired",
                before_ok and after_ok and preserved,
                before_detail or after_detail or preserved_detail or evidence_detail)
        print("passed: %d  failed: %d" % (passed, failed))
        return 0 if failed == 0 else 1
    finally:
        tunnel.terminate()


if __name__ == "__main__":
    sys.exit(main())

