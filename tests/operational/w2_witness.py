#!/usr/bin/env python3
"""The operational witness of the sas_diagnostics submission.

Every step below drives the service the way an operator does: one JSON-RPC
request over the real AF_UNIX control socket, then the surfaces the service
publishes. Nothing here constructs a job record, calls the executor, invokes a
worker or writes a receipt: the only process this script starts is the service
itself, and the worker is started by that service through systemd.

The subject is an invocation-owned loop-backed fixture. The fixture supplies no
device answers of its own; a test-build transport document, bound to the exact
fixture subject and registration, supplies the independently specified response
bytes that the production composition decodes. The document and the transport
are compiled out of a production build. No physical device is opened.
"""
import datetime
import hashlib
import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import time
import urllib.request

BIN = os.environ.get("IRONKEEPER_BIN", "")
PRODUCTION_AUTHORITY = "/etc/ironkeeper/maintenance-scope.json"
# Every resource of a campaign is owned by the invocation that created it,
# under a root created exclusively for it. An existing root is never reused:
# a reused root is one whose contents and ownership this invocation cannot
# vouch for, and a witness cannot prove anything about resources it borrowed.
BASE = os.environ.get("W2_BASE", "/var/lib/ironkeeper-fixture")
INVOCATION = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
# The invocation root must lie **inside** the fixture backing root the service
# admits (inventory.fixtureBackedLoop): a loop device whose backing file is
# outside that root is not a candidate at all, so the campaign could never
# reach the guard. The subdirectory is still created exclusively by this
# invocation and is never reused.
W = os.path.join(BASE, "irk-w2-inv-" + INVOCATION)
# The maintenance authority is observed from a root this invocation owns. The
# production document is read only to record its digest; it is never written,
# replaced, renamed or restored by this harness.
AUTHORITY_ROOT = W + "/authority-root"
AUTH = AUTHORITY_ROOT + "/etc/ironkeeper/maintenance-scope.json"
STATE = W + "/state"
SOCK = W + "/control.sock"
CFG = W + "/config.json"
PORT = int(os.environ.get("W2_HTTP_PORT", "8099"))
LOG = W + "/service.log"
TRANSPORT = STATE + "/diagnostic-transport.json"
JOURNAL = STATE + "/diagnostic-transport.journal"
FIXTURE_IMAGE = W + "/fixture.img"
OPS = ["sas_diagnostics"]
results = []

# The golden bodies of the thirteen planned questions. They are the same
# production decoder inputs the focused composition suite uses: a four-byte
# header and a run of log parameters. The advertisement is self-consistent with
# the pages that answer it.
PAGE_BODIES = {
    "LOG SENSE 0X00/0X00": "0000000a" + "020305060d0e1015182f",
    "LOG SENSE 0X00/0XFF":
        "40ff0016" + "0200030005000600" + "0d000e001000" + "1500150118002f00",
    "LOG SENSE 0X02/0X00": "0200" + "0008" + "0000" + "00" + "04" + "0000002a",
    "LOG SENSE 0X03/0X00": "0300" + "0008" + "0000" + "00" + "04" + "0000002b",
    "LOG SENSE 0X05/0X00": "0500" + "0008" + "0000" + "00" + "04" + "0000002c",
    "LOG SENSE 0X06/0X00": "0600" + "0008" + "0000" + "00" + "04" + "00000007",
    "LOG SENSE 0X0D/0X00": "0d00" + "0006" + "0000" + "00" + "02" + "0023",
    "LOG SENSE 0X0E/0X00":
        "0e00" + "0010" + "0004" + "00" + "04" + "000003e8" +
        "0006" + "00" + "04" + "00000bb8",
    "LOG SENSE 0X10/0X00":
        "1000" + "0014" + "0001" + "00" + "10" + "10" + "00" + "03e8" +
        "ffffffffffffffff" + "00" + "00" + "00" + "00",
    "LOG SENSE 0X15/0X00":
        "1500" + "0010" + "0000" + "00" + "0c" + "00000e10" + "00" + "00" +
        "0001" + "ffff" + "0000",
    "LOG SENSE 0X15/0X01": "5501" + "0008" + "0000" + "00" + "04" + "00000000",
    "LOG SENSE 0X18/0X00": "1800" + "0008" + "0007" + "00" + "04" + "00000000",
    "LOG SENSE 0X2F/0X00": "2f00" + "0008" + "0001" + "00" + "04" + "00000000",
}


def check(name, ok, detail=""):
    results.append((name, bool(ok), detail))
    print(("PASS " if ok else "FAIL ") + name + ((" :: " + detail) if detail else ""), flush=True)


def now():
    return datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)


def iso(moment):
    return moment.strftime("%Y-%m-%dT%H:%M:%SZ")


def sha(path):
    with open(path, "rb") as handle:
        return hashlib.sha256(handle.read()).hexdigest()


def loop_identity():
    """Register the invocation-owned fixture image and report its identity.

    The image is a file this invocation created under its own root. No
    externally supplied device selector is accepted: a selector would let the
    witness be pointed at a physical disk, which is exactly what this campaign
    must never do. The registration is verified to be backed by this
    invocation's image before the device is used.
    """
    device = subprocess.run(["losetup", "--find", "--show", FIXTURE_IMAGE],
                            capture_output=True, text=True,
                            check=True).stdout.strip()
    backing = subprocess.run(["losetup", "--output", "BACK-FILE", "--noheadings",
                              device], capture_output=True, text=True,
                             check=True).stdout.strip()
    if os.path.realpath(backing) != os.path.realpath(FIXTURE_IMAGE):
        subprocess.run(["losetup", "-d", device], capture_output=True, text=True)
        raise RuntimeError("the loop %s is not backed by the invocation image %s"
                           % (device, FIXTURE_IMAGE))
    name = os.path.basename(device)
    key = open("/sys/block/%s/dev" % name).read().strip()
    seq = open("/sys/block/%s/diskseq" % name).read().strip()
    return device, name, key, seq


def detach_owned_loop(device):
    """Detach a loop only when it is still backed by this invocation's image."""
    try:
        backing = subprocess.run(["losetup", "--output", "BACK-FILE",
                                  "--noheadings", device],
                                 capture_output=True, text=True,
                                 check=True).stdout.strip()
    except subprocess.CalledProcessError:
        return
    if os.path.realpath(backing) != os.path.realpath(FIXTURE_IMAGE):
        print("REFUSED detaching %s: it is not backed by the invocation image"
              % device, flush=True)
        return
    subprocess.run(["losetup", "-d", device], capture_output=True, text=True)


def write_authority(key, seq, operations, minutes=10, start_offset=0):
    moment = now()
    start = moment + datetime.timedelta(minutes=start_offset)
    document = {
        "schema_version": "2",
        "subject_key": key,
        "registration": seq,
        "operations": operations,
        "policy_version": "irk-ownership-policy-1",
        "issued_at": iso(start),
        "starts_at": iso(start),
        "expires_at": iso(start + datetime.timedelta(minutes=minutes)),
        "exclusion_mechanism": "kernel-exclusive-claim",
        "operator": "operator-act-sas-diagnostic-submission-integration-01",
        "reason": "synthetic operational witness of the sas_diagnostics submission path over the invocation-owned loop fixture %s registration %s" % (key, seq),
    }
    with open(AUTH, "w") as handle:
        json.dump(document, handle, indent=1)
        handle.write("\n")
    return document


def write_transport(key, seq):
    """Write the independently specified response document of the fixture.

    The transport in the worker is a test-build-only seam. It checks the
    subject and registration below against the admitted operation and refuses
    every command when they do not match. It records each command it receives
    in JOURNAL; the witness compares that journal with the intended roster.
    """
    document = {"subject": key, "registration": seq,
                "responses": {name: body for name, body in PAGE_BODIES.items()}}
    with open(TRANSPORT, "w") as handle:
        json.dump(document, handle, indent=1, sort_keys=True)
        handle.write("\n")
    try:
        os.unlink(JOURNAL)
    except OSError:
        pass


def rpc(method, params):
    client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    client.settimeout(60)
    client.connect(SOCK)
    client.sendall((json.dumps({"jsonrpc": "2.0", "id": 1, "method": method,
                                "params": params}) + "\n").encode())
    buffer = b""
    while not buffer.endswith(b"\n"):
        chunk = client.recv(65536)
        if not chunk:
            break
        buffer += chunk
    client.close()
    return json.loads(buffer.decode())


def http(path):
    with urllib.request.urlopen("http://127.0.0.1:%d%s" % (PORT, path), timeout=30) as response:
        return json.loads(response.read().decode())


def start_service(name):
    environment = dict(os.environ)
    environment["IRONKEEPER_FIXTURE_AUTHORITY"] = name
    # The service observes the maintenance authority from the **invocation's**
    # root, through the test-build-only location seam. The production document
    # is not on any path this service reads.
    environment["IRONKEEPER_TEST_AUTHORITY_ROOT"] = AUTHORITY_ROOT
    environment["IRONKEEPER_STATE_ROOT"] = STATE
    environment["IRONKEEPER_TEST_DIAGNOSTIC_TRANSPORT"] = TRANSPORT
    environment["IRONKEEPER_TEST_DIAGNOSTIC_JOURNAL"] = JOURNAL
    environment["IRONKEEPER_TEST_DIAGNOSTIC_DELAY_MS"] = \
        os.environ.get("W2_DIAGNOSTIC_DELAY_MS", "250")
    handle = open(LOG, "a")
    process = subprocess.Popen([BIN, "serve", "--config", CFG,
                                "--http-address", "127.0.0.1",
                                "--http-port", str(PORT)],
                               stdout=handle, stderr=handle, env=environment,
                               start_new_session=True)
    deadline = time.time() + 60
    while time.time() < deadline:
        if os.path.exists(SOCK):
            try:
                rpc("system.status", {})
                return process
            except (OSError, ValueError):
                pass
        time.sleep(0.2)
    raise RuntimeError("the isolated service did not answer on %s" % SOCK)


def stop_service(process):
    try:
        os.killpg(os.getpgid(process.pid), signal.SIGTERM)
    except OSError:
        process.terminate()
    try:
        process.wait(timeout=30)
    except subprocess.TimeoutExpired:
        os.killpg(os.getpgid(process.pid), signal.SIGKILL)


TERMINAL = {"completed", "failed", "refused", "cancelled", "abandoned",
            "unresolved", "recovery_required"}


def wait_terminal(job_id, seconds=180):
    deadline = time.time() + seconds
    last = None
    while time.time() < deadline:
        answer = rpc("job.status", {"job_id": job_id})
        if "result" in answer:
            state = answer["result"]["state"]
            if state != last:
                print("  job %s is %s" % (job_id, state), flush=True)
                last = state
            if state in TERMINAL:
                return answer["result"]
        time.sleep(0.5)
    raise RuntimeError("the job %s reached no terminal state" % job_id)


def job_dir(job_id):
    return os.path.join(STATE, "jobs", job_id)


def submit(device, operation="sas_diagnostics", profile="sas-used-v1",
           authorization="maintenance-scope.json", allow_wake=True):
    return rpc("attestation.start", {"device": device, "operation": operation,
                                     "profile": profile,
                                     "authorization": authorization,
                                     "allow_wake": allow_wake})


def job_count():
    directory = os.path.join(STATE, "jobs")
    if not os.path.isdir(directory):
        return 0
    return len(os.listdir(directory))


def main():
    if not BIN or not os.path.exists(BIN):
        print("FAIL: set IRONKEEPER_BIN to the test-seam service build", flush=True)
        return 2
    if not os.path.exists(PRODUCTION_AUTHORITY):
        print("FAIL: the production maintenance authority is absent", flush=True)
        return 2
    # The production document is **observed, never written**. Its digest is
    # taken before, during and after the campaign: a single matching final
    # digest would not show that it was not replaced and restored in between.
    production_digest = sha(PRODUCTION_AUTHORITY)
    print("production authority %s sha256 %s"
          % (PRODUCTION_AUTHORITY, production_digest), flush=True)
    os.makedirs(BASE, exist_ok=True)
    # Exclusive creation: an existing invocation root is never reused, and an
    # existing state root is never recursively deleted.
    os.makedirs(W)
    os.makedirs(STATE)
    os.makedirs(os.path.dirname(AUTH))
    with open(FIXTURE_IMAGE, "xb") as image:
        image.truncate(8 * 1024 * 1024)
    print("invocation root %s" % W, flush=True)
    device, name, key, seq = loop_identity()
    globals()["LOOP"] = device
    print("fixture %s (%s) key %s registration %s" % (device, name, key, seq), flush=True)
    with open(CFG, "w") as handle:
        json.dump({"schema_version": 1,
                   "daemon": {"state_directory": STATE, "socket_path": SOCK},
                   "safety": {"require_explicit_enrollment": True,
                              "allow_destructive_operations": False,
                              "allow_tests_on_in_use_devices": False}},
                  handle, indent=1)
        handle.write("\n")
    # The guard must consume **actual qualified residual-detector results**, so
    # the invocation-owned state root is seeded by running the incumbent native
    # qualification over the producer-created media into that root. This is a
    # separate authority from the production record: nothing is installed into
    # the live service.
    qualifier = os.environ.get("W2_QUALIFIER_BIN", "")
    if qualifier:
        witnesses = [
            "--witness=zfs_member:zfs_member:/root/irk-zfs-witness.img",
            "--witness=LVM2_member:LVM2_member:/root/irk-lvm-witness.img",
        ]
        md = os.environ.get("W2_MD_WITNESS", "")
        if md:
            witnesses.append("--witness=linux_raid_member:linux_raid_member:" + md)
        seeded = subprocess.run([qualifier, "--state-root=" + STATE,
                                 "--blank=" + FIXTURE_IMAGE] + witnesses,
                                capture_output=True, text=True)
        print(seeded.stdout, flush=True)
        record = os.path.join(STATE, "qualification", "residual-detectors.record")
        check("the invocation state root carries a qualified detector record",
              os.path.exists(record),
              seeded.stderr[-200:] if seeded.returncode != 0 else "")
    # The qualification campaign opens the fixture and may re-register the
    # loop, so the identity the authority names is re-observed after seeding:
    # the authority must name the identity that is actually submitted.
    device, name, key, seq = loop_identity()
    globals()["LOOP"] = device
    print("fixture %s (%s) key %s registration %s after seeding" % (device, name, key, seq), flush=True)
    write_authority(key, seq, OPS)
    # The durable request identity covers the authority digest, so the exact
    # bytes the positive submission was admitted under are preserved. A witness
    # that later rewrites the document with a fresh window mints a *different*
    # identity, and the "identical" replay would be a new request by contract.
    globals()["POSITIVE_AUTHORITY_TEXT"] = open(AUTH).read()
    write_transport(key, seq)
    check("the campaign authority is not the production document",
          os.path.realpath(AUTH) != os.path.realpath(PRODUCTION_AUTHORITY), AUTH)
    print("diagnostic authority written, sha256 %s" % sha(AUTH), flush=True)
    check("the production authority is unchanged before the campaign",
          sha(PRODUCTION_AUTHORITY) == production_digest,
          sha(PRODUCTION_AUTHORITY))
    globals()["SERVICE"] = start_service(name)
    try:
        positive(key)
        check("the production authority is unchanged during the campaign",
              sha(PRODUCTION_AUTHORITY) == production_digest,
              sha(PRODUCTION_AUTHORITY))
        duplicate_active(key, seq)
        negatives(key, seq)
        conserve(name)
    finally:
        if globals().get("SERVICE") is not None:
            stop_service(globals()["SERVICE"])
        # The production document was never written, so there is nothing to
        # restore. Its digest is re-established as the last observation of the
        # campaign; a restore step here would be the very write this harness
        # must not perform.
        check("the production authority is unchanged after the campaign",
              sha(PRODUCTION_AUTHORITY) == production_digest,
              sha(PRODUCTION_AUTHORITY))
        if globals().get("LOOP"):
            detach_owned_loop(globals()["LOOP"])
    failed = [label for label, ok, _ in results if not ok]
    print("\n%d checks, %d failed" % (len(results), len(failed)), flush=True)
    for label in failed:
        print("  FAILED: " + label, flush=True)
    return 1 if failed else 0


def positive(key):
    before = job_count()
    answer = submit(key)
    check("the diagnostic submission is accepted over the control socket",
          "result" in answer, json.dumps(answer))
    if "result" not in answer:
        return
    job_id = answer["result"]["job_id"]
    globals()["POSITIVE_JOB"] = job_id
    globals()["KEY"] = key
    print("  accepted job %s" % job_id, flush=True)
    directory = job_dir(job_id)
    record = json.load(open(os.path.join(directory, "job.json")))
    manifest = json.load(open(os.path.join(directory, "manifest.json")))
    submission = json.load(open(os.path.join(directory, "submission.json")))
    check("the durable job record carries the diagnostic operation",
          record["operation"] == "sas_diagnostics", record["operation"])
    check("the durable job record carries the diagnostic policy version",
          record["policy_version"] == "irk-ownership-policy-1", record["policy_version"])
    check("the frozen manifest carries the diagnostic operation",
          manifest["operation"] == "sas_diagnostics", manifest["operation"])
    check("the frozen manifest carries the explicit wake decision and authorisation",
          manifest["authorized"] == "true" and record.get("allow_wake") is True,
          str(manifest.get("authorized")) + " " + str(record.get("allow_wake")))
    check("the durable submission carries the diagnostic request",
          submission["request"]["operation"] == "sas_diagnostics",
          str(submission["request"].get("operation")))
    check("the durable submission names a submitted unit",
          submission["submission"]["state"] in ("submitted", "pending")
          and submission["unit"].startswith("ironkeeper-job-"),
          submission["submission"]["state"] + " " + submission["unit"])
    identity = json.load(open(os.path.join(directory, "worker.json")))
    check("the worker is an independently supervised systemd unit",
          identity["supervisor"] == "systemd" and len(identity["invocation_id"]) > 0,
          identity["unit"] + " " + identity["invocation_id"])
    check("the worker runs the pinned executable",
          os.path.exists(submission["executable"]["path"])
          and submission["executable"]["digest"] == sha(submission["executable"]["path"]),
          submission["executable"]["path"])
    unit = subprocess.run(["systemctl", "show", "-p", "Id", "-p", "InvocationID",
                           identity["unit"]], capture_output=True, text=True).stdout
    check("systemd knows the unit and invocation the submission recorded",
          "InvocationID=" + identity["invocation_id"] in unit,
          unit.strip().replace("\n", " "))
    status = wait_terminal(job_id)
    path = os.path.join(directory, "terminal.json")
    check("an immutable terminal receipt was published", os.path.exists(path))
    receipt = json.load(open(path))
    globals()["POSITIVE_RECEIPT_DIGEST"] = sha(path)
    check("the receipt states the diagnostic operation",
          receipt.get("operation") == "sas_diagnostics", str(receipt.get("operation")))
    evidence = receipt.get("command_evidence", [])
    check("the receipt carries every command evidence row",
          len(evidence) == len(PAGE_BODIES), "%d rows" % len(evidence))
    check("the execution asked every planned question",
          receipt.get("execution", {}).get("questions_asked") == len(PAGE_BODIES),
          str(receipt.get("execution", {}).get("questions_asked")))
    check("the positive fixture produced complete diagnostic evidence",
          receipt.get("assessment", {}).get("completeness") == "complete",
          str(receipt.get("assessment", {}).get("completeness")))
    journal = [line.strip().upper() for line in open(JOURNAL)]
    intended = [name.upper() for name in PAGE_BODIES]
    check("the fixture transport received the intended command roster",
          journal == intended,
          "%d issued, %d intended" % (len(journal), len(intended)))
    check("the terminal state was classified from the receipt",
          status["state"] in TERMINAL, status["state"])
    check("no surface-scan checkpoint was published for the diagnostic",
          not os.path.exists(os.path.join(directory, "checkpoint.json")))
    check("no surface-reader evidence reached the job",
          not any("surface" in f for f in os.listdir(directory)),
          ",".join(sorted(os.listdir(directory))))
    report = rpc("attestation.report", {"job_id": job_id})
    check("attestation.report returns the same receipt over the socket",
          "result" in report and report["result"] == receipt)
    over_http = http("/api/v1/jobs/" + job_id)
    # The HTTP surface publishes the job view: the terminal projection carries
    # the **derived** execution classification (its own `classifyReceipt` of the
    # receipt) and copies the diagnostic report members of the receipt
    # verbatim. The evidence therefore has to be matched the way it is served -
    # the published marker, the derived disposition, and every report member the
    # view publishes compared against the durable receipt - and the comparison
    # fails closed when the view published no member at all.
    served = over_http.get("terminal", {})
    report_view = served.get("diagnostic_report", {})
    shared = [name for name in report_view if name in receipt]
    disposition = served.get("execution", {}).get("disposition")
    check("the same diagnostic evidence is retrievable over HTTP",
          served.get("published") is True and bool(shared) and
          all(report_view[name] == receipt[name] for name in shared) and
          disposition == "completed",
          "published=%s members=%s disposition=%s"
          % (served.get("published"), ",".join(sorted(shared)), disposition))
    jobs = http("/api/v1/jobs")


def journal_calls():
    """How many commands the fixture transport actually received."""
    try:
        with open(JOURNAL) as handle:
            return len([line for line in handle if line.strip()])
    except FileNotFoundError:
        return 0


def expect_refusal(label, key, operation="sas_diagnostics", profile="sas-used-v1",
                   authorization="maintenance-scope.json", expect=""):
    """One causal negative: a matched baseline, one mutated prerequisite.

    The baseline is the accepted positive submission of the same campaign. The
    assertion is *not* a generic error code: the refusal has to name the
    authority that rejected it, it has to create no durable job, and it has to
    leave the diagnostic transport with exactly the commands it already had -
    a submission refused before admission can never have reached the transport.
    """
    before = job_count()
    calls = journal_calls()
    answer = submit(key, operation, profile, authorization)
    refused = "error" in answer and answer["error"].get("code") == 1002
    accepted = "result" in answer and bool(answer["result"].get("job_id"))
    data = str(answer.get("error", {}).get("data", ""))
    check(label + ": refused before any worker was submitted",
          refused and not accepted, json.dumps(answer.get("error", answer)))
    check(label + ": refused by the expected authority",
          expect != "" and expect in data, data[:200])
    check(label + ": no durable job was created", job_count() == before,
          "%d -> %d" % (before, job_count()))
    check(label + ": the diagnostic transport received no command",
          journal_calls() == calls, "%d -> %d" % (calls, journal_calls()))
    return answer


def duplicate_active(key, seq):
    """A bounded fixture-controlled operation is actually active.

    The fixture transport sleeps before answering, so the first worker is
    still in its roster when the second request arrives. The second request is
    a different request (the wake decision differs), but it names the same
    subject, so it must be refused by the active-operation reservation rather
    than submitted as a second worker.
    """
    write_authority(key, seq, OPS)
    before = job_count()
    answer = submit(key)
    check("the fixture-controlled active submission is accepted",
          "result" in answer, json.dumps(answer))
    if "result" not in answer:
        return
    job_id = answer["result"]["job_id"]
    directory = job_dir(job_id)
    deadline = time.time() + 30
    active = False
    last = None
    while time.time() < deadline:
        if os.path.exists(os.path.join(directory, "worker.json")):
            active = True
            break
        status = rpc("job.status", {"job_id": job_id})
        last = status.get("result", {}).get("state")
        time.sleep(0.1)
    check("the first operation reached an active worker before the duplicate",
          active, str(last))
    before_duplicate = job_count()
    duplicate = submit(key, allow_wake=False)
    print("  duplicate answered: " +
          json.dumps(duplicate.get("error", duplicate))[:300], flush=True)
    check("a second active operation for the same subject is refused",
          "error" in duplicate and duplicate["error"].get("code") == 1002
          and job_count() == before_duplicate,
          "%d -> %d" % (before_duplicate, job_count()))
    status = wait_terminal(job_id)
    check("the bounded active fixture operation reached a terminal state",
          status["state"] in TERMINAL, status["state"])


def negatives(key, seq):
    expect_refusal("an operation outside the closed vocabulary", key,
                   operation="sas_diagnostics_v2",
                   expect="is not in the closed operation vocabulary")
    expect_refusal("an operation this build has no executor for", key,
                   operation="passive_inventory",
                   expect="is not implemented by this service")
    # A subject no device can have: major 240 is unused, so the resolver is the
    # only authority that can refuse it. The authority covers that synthetic
    # subject, so a refusal for a scope mismatch would name a different
    # authority and would fail this assertion.
    unknown = "240:0"
    write_authority(unknown, seq, OPS)
    expect_refusal("a subject that is not in the inventory", unknown,
                   expect="no physical device matches")
    os.unlink(AUTH)
    expect_refusal("a submission with no maintenance authority", key,
                   expect="the maintenance authority was not observed")
    write_authority(key, seq, OPS, minutes=10, start_offset=-120)
    expect_refusal("a submission under an expired authority", key,
                   expect="the maintenance authority expired")
    write_authority(key, seq, ["media_qualification"])
    expect_refusal("an authority that names another operation", key,
                   expect="does not include sas_diagnostics")
    write_authority("8:144", seq, OPS)
    expect_refusal("an authority that names another subject", key,
                   expect="is not the selected device")
    write_authority(key, "999999", OPS)
    expect_refusal("an authority that names another registration", key,
                   expect="was issued for the registration")
    write_authority(key, seq, OPS)


def conserve(name):
    job_id = globals().get("POSITIVE_JOB")
    digest = globals().get("POSITIVE_RECEIPT_DIGEST")
    if not job_id:
        check("the restart conservation could not be attempted", False)
        return
    stop_service(globals()["SERVICE"])
    globals()["SERVICE"] = start_service(name)
    status = rpc("job.status", {"job_id": job_id})
    check("the restarted control plane conserves the terminal disposition",
          "result" in status and status["result"]["state"] in TERMINAL,
          json.dumps(status.get("result", status))[:200])
    path = os.path.join(job_dir(job_id), "terminal.json")
    check("the terminal receipt is unchanged across the restart",
          os.path.exists(path) and sha(path) == digest)
    report = rpc("attestation.report", {"job_id": job_id})
    check("the receipt is still retrievable after the restart", "result" in report)
    # ---- a replay, not a new maintenance window -------------------------------
    #
    # The durable request identity covers the authority digest. The negative
    # table rewrites the authority document with fresh windows, so the exact
    # bytes the positive submission was admitted under are restored before the
    # replay. Without this restoration the "identical" request carries a new
    # digest, is a *different* request by contract, and a second worker is the
    # documented behaviour rather than a replay.
    with open(AUTH, "w") as handle:
        handle.write(globals()["POSITIVE_AUTHORITY_TEXT"])
    before = job_count()
    replay = rpc("attestation.start", {"device": globals()["KEY"],
                                       "operation": "sas_diagnostics",
                                       "profile": "sas-used-v1",
                                       "authorization": "maintenance-scope.json",
                                       "allow_wake": True})
    print("  replay answered: " + json.dumps(replay.get("error", replay))[:300], flush=True)
    check("an identical request is not replayed into a second worker",
          "error" in replay and job_count() == before,
          "%d -> %d" % (before, job_count()))


SERVICE = None
if __name__ == "__main__":
    sys.exit(main())

