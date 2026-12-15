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


def observe_identity(device):
    """Re-observe the identity of an existing attachment this invocation owns.

    The identity is the key and disk sequence the authority names. It is read
    from the registration that is already in place; it is **never** obtained by
    registering a second loop over the same image, because two attachments to
    one backing file are two live registrations and one of them would be settled
    only by a wildcard this harness must not run. Opening the image read-only
    during seeding does not change the key or the disk sequence, so re-reading
    them is the correct way to bind the authority to the identity submitted.
    """
    backing = subprocess.run(["losetup", "--output", "BACK-FILE", "--noheadings",
                              device], capture_output=True, text=True,
                             check=True).stdout.strip()
    if os.path.realpath(backing) != os.path.realpath(FIXTURE_IMAGE):
        raise RuntimeError("the loop %s is no longer backed by the invocation "
                           "image %s" % (device, FIXTURE_IMAGE))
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


def write_transport(key, seq, bodies=None, allocation_limited=False):
    """Write the independently specified response document of the fixture.

    The transport in the worker is a test-build-only seam. It checks the
    subject and registration below against the admitted operation and refuses
    every command when they do not match. It records each command it receives
    in JOURNAL; the witness compares that journal with the intended roster.

    `allocation_limited` is stated only by a document that models a
    variable-length device: the response literal is then the device's whole
    page and the transport answers the validated allocation with its prefix,
    exactly as a device with a larger page does. A document that omits the
    flag keeps the incumbent rule - a literal larger than the allocation
    contradicts the command it answers.
    """
    document = {"subject": key, "registration": seq,
                "responses": dict(PAGE_BODIES) if bodies is None else bodies}
    if allocation_limited:
        document["allocation_limited"] = True
    with open(TRANSPORT, "w") as handle:
        json.dump(document, handle, indent=1, sort_keys=True)
        handle.write("\n")
    try:
        os.unlink(JOURNAL)
    except OSError:
        pass


LARGE_EVENTS = 2048
LARGE_TOTAL = 49172
LARGE_OPERATING_MINUTES = 3600


def large_scan_page():
    """The realistic complete background-scan page of exactly 49,172 bytes.

    A four-byte header declaring 49,168 payload bytes, the twelve-byte status
    parameter and 2,048 ordinary twenty-byte event parameters, each with its
    own parameter code. Every parameter is written at its defined length and
    the run ends exactly on the declared boundary, so the page is
    protocol-correct rather than padded with oversized filler.

    The chronology is the protocol's own: an event timestamp is **accumulated
    power-on minutes**, not hours, and no event may claim to have happened after
    the accumulated operating time the status parameter reports. The status
    parameter reports LARGE_OPERATING_MINUTES = 3600 minutes, and the events are
    stamped 1..2,048 minutes, so every timestamp is distinct and inside that
    window.
    """
    payload = bytearray()
    payload += bytes.fromhex("0000" + "03" + "0c"
                             + LARGE_OPERATING_MINUTES.to_bytes(4, "big").hex()
                             + "00" + "00" + "0001" + "ffff" + "0000")
    for index in range(1, LARGE_EVENTS + 1):
        payload += bytes([(index >> 8) & 0xFF, index & 0xFF, 0x03, 0x14])
        payload += index.to_bytes(4, "big")
        payload += bytes([0x51, 0x17, 0x01, 0x30, 0x00, 0x00, 0x00, 0x00])
        payload += (index * 8 + 0x1000).to_bytes(8, "big")
    header = bytes([0x15, 0x00, (len(payload) >> 8) & 0xFF,
                    len(payload) & 0xFF])
    return (header + payload).hex()


def large_event_lba(index):
    """The block address the page above writes for one event."""
    return str(index * 8 + 0x1000)


RPC_MAX_RESPONSE_BYTES = 8 * 1024 * 1024
RPC_DEADLINE_SECONDS = 180


def validate_rpc(document):
    """Refuse a response that is not a complete JSON-RPC 2.0 document."""
    if not isinstance(document, dict):
        raise RuntimeError("the JSON-RPC response is not a document")
    if document.get("jsonrpc") != "2.0":
        raise RuntimeError("the JSON-RPC response does not state protocol 2.0")
    if "result" not in document and "error" not in document:
        raise RuntimeError("the JSON-RPC response carries neither result nor error")
    # A response states one outcome. A document carrying both is not a
    # superset of the answer: it is two contradictory answers in one frame, and
    # a reader that takes either one is guessing.
    if "result" in document and "error" in document:
        raise RuntimeError("the JSON-RPC response carries both result and error")
    return document


def rpc(method, params):
    """One JSON-RPC call over the control socket, with a bounded reader.

    The reader states its three limits explicitly, because a reader that waits
    for "a chunk" is how a large response is silently truncated and how a
    defective client is mistaken for a service defect:

      * the response may never exceed RPC_MAX_RESPONSE_BYTES;
      * the whole exchange has one absolute monotonic deadline;
      * a frame is complete only when the whole document parses, whatever the
        socket chunk boundaries were - the receipt of the realistic 49,172-byte
        page is a roughly 467 KB document, and a newline inside a preserved
        payload string is not the end of the frame.
    """
    request = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method,
                          "params": params}) + chr(10)
    client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    deadline = time.monotonic() + RPC_DEADLINE_SECONDS
    buffer = b""
    try:
        client.connect(SOCK)
        client.sendall(request.encode())
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise RuntimeError(
                    "the JSON-RPC response to %s exceeded its %ds deadline after %d bytes"
                    % (method, RPC_DEADLINE_SECONDS, len(buffer)))
            client.settimeout(remaining)
            try:
                chunk = client.recv(65536)
            except socket.timeout:
                raise RuntimeError(
                    "the JSON-RPC response to %s timed out after %d bytes"
                    % (method, len(buffer)))
            if not chunk:
                break
            buffer += chunk
            if len(buffer) > RPC_MAX_RESPONSE_BYTES:
                raise RuntimeError(
                    "the JSON-RPC response to %s exceeded the %d byte bound"
                    % (method, RPC_MAX_RESPONSE_BYTES))
            try:
                document = json.loads(buffer.decode())
            except (UnicodeDecodeError, json.JSONDecodeError):
                continue
            return validate_rpc(document)
        try:
            document = json.loads(buffer.decode())
        except (UnicodeDecodeError, json.JSONDecodeError) as error:
            raise RuntimeError(
                "the JSON-RPC response to %s ended incomplete after %d bytes: %s"
                % (method, len(buffer), error))
        return validate_rpc(document)
    finally:
        client.close()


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
    # A startup that never answered is settled here and not abandoned to the
    # caller: the process this invocation started is stopped before the failure
    # propagates, so a partial startup leaves no live service behind.
    stop_service(process)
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


def worker_roster(registry):
    """The worker identity of every job in the registry, in registry order.

    Each entry is the job's submitted unit and its systemd InvocationID, read
    from the job's own `worker.json`. A journal, registry or roster change a
    replay must not cause is therefore visible as a difference of this list.
    """
    roster = []
    for job_id in registry:
        path = os.path.join(STATE, "jobs", job_id, "worker.json")
        if not os.path.exists(path):
            continue
        identity = json.load(open(path))
        roster.append({"job_id": job_id, "unit": identity.get("unit", ""),
                       "invocation_id": identity.get("invocation_id", "")})
    return roster


def http_matches_receipt(job_id):
    """The served diagnostic projection equals the authoritative receipt (R02).

    This is an identity check, not a similarity check. The HTTP surface must
    publish the receipt's own members; a projection that reformats, rounds or
    silently drops a member makes a different statement about the same
    evidence, and the witness refuses it. The derived parts are checked against
    the roster they claim to come from, so a chart and its table cannot drift
    apart from the receipt either.
    """
    if not job_id:
        check("the HTTP projection identity could not be attempted", False)
        return
    path = os.path.join(job_dir(job_id), "terminal.json")
    check("the served job has a durable terminal receipt", os.path.exists(path),
          path)
    if not os.path.exists(path):
        return
    receipt = json.load(open(path))
    served = http("/api/v1/jobs/" + job_id)
    terminal = served.get("terminal", {})
    check("the served job states its terminal receipt is published",
          terminal.get("published") is True, str(terminal.get("published")))
    report = terminal.get("diagnostic_report")
    check("the served job carries the diagnostic report",
          isinstance(report, dict), str(type(report).__name__))
    if not isinstance(report, dict):
        return
    hollow = sorted(key for key in report if key not in receipt)
    check("every served report member exists in the receipt", not hollow,
          ",".join(hollow)[:200])
    drifted = sorted(key for key in report
                     if key in receipt and report[key] != receipt[key])
    check("every served report member equals the receipt member", not drifted,
          ",".join(drifted)[:200])
    detail = http("/api/v1/diagnostics/" + job_id)
    check("the served diagnostic detail is available",
          detail.get("available") is True, str(detail.get("available")))
    scan = receipt.get("background_scan") or {}
    roster = scan.get("events") or []
    acquisition = detail.get("acquisition") or {}
    check("the served acquisition summary counts the receipt's decoded roster",
          acquisition.get("event_count") == len(roster),
          "%s vs %d" % (acquisition.get("event_count"), len(roster)))
    check("the served evidence state is one of the five distinct states",
          acquisition.get("evidence_state") in
          ("absent", "empty", "partial", "malformed", "complete"),
          str(acquisition.get("evidence_state")))
    check("the served acquisition completeness is not a byte comparison",
          "captured_bytes / declared_bytes" in
          str(acquisition.get("acquisition_scope", "")),
          str(acquisition.get("acquisition_scope"))[:120])
    page = detail.get("events") or {}
    page_size = page.get("page_size") or 50
    served_full = list(page.get("events") or [])
    declared_pages = page.get("page_count") or 1
    for number in range(1, declared_pages):
        body = http("/api/v1/diagnostics/" + job_id + "/events/" + str(number))
        part = body.get("events") or {}
        if part.get("page") != number:
            check("the served roster page %d is the page it claims" % number,
                  False, str(part.get("page")))
        served_full.extend(part.get("events") or [])
    check("the served roster reconstructs every page of the receipt",
          len(served_full) == len(roster),
          "%d of %d" % (len(served_full), len(roster)))
    distributions = detail.get("distributions") or {}
    check("the served distributions describe the same roster",
          distributions.get("roster_size") == len(roster),
          str(distributions.get("roster_size")))
    provenance = detail.get("provenance") or {}
    check("the served detail separates original evidence from its projection",
          provenance.get("original") == "terminal_receipt"
          and provenance.get("derived") == "service_projection",
          json.dumps(provenance)[:200])
    # The strengthened oracle: the served report must be the receipt's report
    # **bidirectionally** (no omitted member, no hollow member, no drift) and the
    # served roster must reconstruct the receipt's own roster with conserving
    # distributions. The negative controls below then corrupt copies of these
    # same documents and require the validators to refuse each one.
    failures = projection_failures(report, receipt)
    check("the served report is the receipt's own report, bidirectionally",
          not failures, " | ".join(failures)[:300])
    roster_issues = roster_failures(detail, receipt, page_size, served_full)
    check("the served roster reconstructs the receipt's own roster",
          not roster_issues, " | ".join(roster_issues)[:300])
    artifact_path = os.path.join(job_dir(job_id), "interpretation.json")
    artifact = json.load(open(artifact_path)) if os.path.exists(artifact_path) else None
    served_interpretation = http("/api/v1/diagnostics/" + job_id + "/interpretation")
    derived_issues = interpretation_failures(
        served_interpretation, artifact, sha(path), job_id)
    check("the served corrected interpretation is bound to this receipt",
          not derived_issues, " | ".join(derived_issues)[:300])
    negative_controls(receipt, page_size, sha(path))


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
    # Cleanup protection is installed **before the first resource mutation**.
    # Whatever happens below - a failed registration, a qualifier that does not
    # exit zero, a service that never answers, an exception in any witness - the
    # finally settles the two invocation-owned resources this harness can leak:
    # the loop attachment and the service process. The invocation root itself is
    # retained as evidence; only an attachment still backed by this invocation's
    # image is detached, and only the process this invocation started is stopped.
    globals()["LOOP"] = None
    globals()["SERVICE"] = None
    try:
        # Exclusive creation: an existing invocation root is never reused, and
        # an existing state root is never recursively deleted.
        os.makedirs(W)
        os.makedirs(STATE)
        os.makedirs(os.path.dirname(AUTH))
        with open(FIXTURE_IMAGE, "xb") as image:
            image.truncate(8 * 1024 * 1024)
        print("invocation root %s" % W, flush=True)
        # The invocation-owned fixture is registered **exactly once**. Its
        # identity is what the maintenance authority names; the seeding below
        # opens the same image read-only and never re-registers the loop, so a
        # second attachment is never created.
        device, name, key, seq = loop_identity()
        globals()["LOOP"] = device
        print("fixture %s (%s) key %s registration %s"
              % (device, name, key, seq), flush=True)
        with open(CFG, "w") as handle:
            json.dump({"schema_version": 1,
                       "daemon": {"state_directory": STATE, "socket_path": SOCK},
                       "safety": {"require_explicit_enrollment": True,
                                  "allow_destructive_operations": False,
                                  "allow_tests_on_in_use_devices": False}},
                      handle, indent=1)
            handle.write("\n")
        # The guard must consume **actual qualified residual-detector results**,
        # so the invocation-owned state root is seeded by running the incumbent
        # native qualification over the producer-created media into that root.
        # This is a separate authority from the production record: nothing is
        # installed into the live service.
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
            # The qualifier's **exit status** is checked, not merely the
            # existence of its output record: a record left behind by a failed
            # run is not a qualification.
            check("the native qualifier exited successfully",
                  seeded.returncode == 0, seeded.stderr[-400:])
            record = os.path.join(STATE, "qualification",
                                  "residual-detectors.record")
            check("the invocation state root carries a qualified detector record",
                  os.path.exists(record), seeded.stderr[-200:])
        # The seeding opened the image read-only, which does not change the
        # registration, so the identity the authority names is re-observed from
        # the **same** attachment. No second loop is registered.
        device, name, key, seq = observe_identity(globals()["LOOP"])
        print("fixture %s (%s) key %s registration %s after seeding"
              % (device, name, key, seq), flush=True)
        write_authority(key, seq, OPS)
        # The durable request identity covers the authority digest, so the exact
        # bytes the positive submission was admitted under are preserved. A
        # witness that later rewrites the document with a fresh window mints a
        # *different* identity, and the "identical" replay would be a new
        # request by contract.
        globals()["POSITIVE_AUTHORITY_TEXT"] = open(AUTH).read()
        write_transport(key, seq)
        check("the campaign authority is not the production document",
              os.path.realpath(AUTH) != os.path.realpath(PRODUCTION_AUTHORITY), AUTH)
        print("diagnostic authority written, sha256 %s" % sha(AUTH), flush=True)
        check("the production authority is unchanged before the campaign",
              sha(PRODUCTION_AUTHORITY) == production_digest,
              sha(PRODUCTION_AUTHORITY))
        globals()["SERVICE"] = start_service(name)
        positive(key)
        check("the production authority is unchanged during the campaign",
              sha(PRODUCTION_AUTHORITY) == production_digest,
              sha(PRODUCTION_AUTHORITY))
        duplicate_active(key, seq)
        negatives(key, seq)
        conserve(name, globals().get("POSITIVE_IDENTITY", {}))
        large_response(key, seq, name)
        http_matches_receipt(globals().get("POSITIVE_JOB"))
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
        # The invocation-owned attachment is detached only if it is still backed
        # by this invocation's image, and the invocation root is retained as
        # evidence of what the campaign did - it is never recursively deleted.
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
    globals()["POSITIVE_IDENTITY"] = evidence_identity(job_id, key, path)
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
    # The journal is the **operational entry observation** of the diagnostic
    # executor: a surface read speaks no fixture transport, so a non-empty
    # journal equal to the diagnostic roster can only have been produced by the
    # diagnostic executor having been entered for this real job. It complements
    # the production dispatch witness (the unit test that proves the worker's
    # closed executor table selects the diagnostic executor) with an observation
    # taken from the operational run itself.
    check("the diagnostic executor was the operational entry point of the job",
          journal == intended and receipt.get("operation") == "sas_diagnostics",
          "operation=%s, %d issued, %d intended"
          % (receipt.get("operation"), len(journal), len(intended)))
    check("the terminal state was classified from the receipt",
          status["state"] in TERMINAL, status["state"])
    # The absence of a surface read is paired with the positive entry above, so
    # it is not vacuous: the entry observation proves the diagnostic executor
    # ran, and these check that no artefact of the surface reader reached the
    # job.
    check("no surface-scan checkpoint was published for the diagnostic",
          not os.path.exists(os.path.join(directory, "checkpoint.json")))
    check("no surface-reader evidence reached the job, though the diagnostic executor did",
          bool(journal) and not any("surface" in f for f in os.listdir(directory)),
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


def unit_live_identity(unit):
    """What systemd reports as live for one unit.

    The identity of a running worker is the unit's "active" ActiveState, the
    InvocationID the unit was started under and the MainPID supervising it.
    The identity is read from systemd, the supervisor, and never from the job
    record the control plane wrote: a record that says "accepted" is not
    evidence that a worker is alive.
    """
    text = subprocess.run(["systemctl", "show", "-p", "ActiveState",
                           "-p", "InvocationID", "-p", "MainPID", unit],
                          capture_output=True, text=True).stdout
    fields = {}
    for line in text.splitlines():
        if "=" in line:
            key, value = line.split("=", 1)
            fields[key] = value
    return fields


def pid_is_alive(pid):
    """Whether a positive pid still denotes a running process."""
    if pid <= 0:
        return False
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def duplicate_active(key, seq):
    """A bounded fixture-controlled operation is actually active.

    The fixture transport sleeps before answering, so the first worker is
    still in its roster when the second request arrives. The second request is
    a different request (the wake decision differs), but it names the same
    subject, so it must be refused by the active-operation reservation rather
    than submitted as a second worker.

    The witness does not infer liveness from the durable record: it reads the
    unit from systemd, checks that the unit is **active** under the recorded
    InvocationID with a live MainPID, that the durable job record names the
    same live invocation, and that the request reservation of the running job
    is still held. Only then is the duplicate attempted, and its refusal is
    asserted to be the active-operation authority itself - not a generic error
    code and not a missing reservation.
    """
    write_authority(key, seq, OPS)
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
    if not active:
        return
    identity = json.load(open(os.path.join(directory, "worker.json")))
    record = json.load(open(os.path.join(directory, "job.json")))
    supervision = record.get("supervision", {})
    # ---- the first worker is genuinely alive, with the recorded identity ------
    live = unit_live_identity(identity["unit"])
    main_pid = 0
    if live.get("MainPID", "0").isdigit():
        main_pid = int(live["MainPID"])
    check("the first worker's unit is active under the recorded InvocationID",
          live.get("ActiveState") == "active"
          and live.get("InvocationID") == identity["invocation_id"]
          and pid_is_alive(main_pid),
          "state=%s invocation=%s pid=%s"
          % (live.get("ActiveState"), live.get("InvocationID"),
             live.get("MainPID")))
    # The durable job record and the worker identity name the **same live
    # invocation**: the unit and the systemd InvocationID agree, so the record
    # is bound to the unit systemd is actually running. The two documents
    # legitimately differ in their `supervisor` field and that difference is not
    # a disagreement: the durable job record names the process that supervises
    # the *job* (the service, `ironkeeper-service`), while the worker identity
    # names what supervises the *worker unit* (`systemd`). The systemd
    # supervision is therefore asserted on the worker identity, which is the
    # document that states it, and the equality that matters here - unit and
    # InvocationID between the durable record and the live worker - is compared
    # across both.
    check("the durable record names the same live invocation",
          supervision.get("invocation_id") == identity["invocation_id"]
          and supervision.get("unit") == identity["unit"]
          and identity.get("supervisor") == "systemd"
          and record.get("state") in ("accepted", "running"),
          "%s %s" % (record.get("state"), supervision.get("invocation_id", "")))
    # ---- the reservation of the running operation is still held ---------------
    request_identity = record.get("request_identity", "")
    reservation = os.path.join(STATE, "requests", request_identity + ".json")
    check("the active operation still holds its request reservation",
          request_identity != "" and os.path.exists(reservation),
          reservation)
    before_duplicate = job_count()
    duplicate = submit(key, allow_wake=False)
    print("  duplicate answered: " +
          json.dumps(duplicate.get("error", duplicate))[:300], flush=True)
    duplicate_data = str(duplicate.get("error", {}).get("data", ""))
    check("a second active operation for the same subject is refused",
          "error" in duplicate and duplicate["error"].get("code") == 1002
          and job_count() == before_duplicate,
          "%d -> %d" % (before_duplicate, job_count()))
    check("the duplicate is refused by the active-operation authority",
          "a physical operation is already active" in duplicate_data
          and job_id in duplicate_data,
          duplicate_data[:200])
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
    # only authority that can refuse it. Its absence is **established** before
    # it is used, not assumed: the witness proves that no kernel device number
    # names it (sysfs) and that the service inventory does not list it, so the
    # refusal that follows can only be the resolver's, not a coincidence of an
    # unknown subject that a real device happens to match.
    unknown = "240:0"
    sysfs_present = os.path.exists("/sys/dev/block/" + unknown)
    inventory = rpc("inventory.list", {})
    listed = [device.get("key", "") for device in
              inventory.get("result", {}).get("devices", [])]
    check("the unknown subject is absent from sysfs before it is used",
          not sysfs_present, "/sys/dev/block/" + unknown)
    check("the unknown subject is absent from the inventory before it is used",
          unknown not in listed, ",".join(listed)[:200])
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
    # The wrong-authority control names **another synthetic subject**, never a
    # physical disk key: the point is that the authority's subject differs from
    # the submitted one, and a real disk number would make the control touch a
    # device this campaign must never name. Major 241 is unused exactly like 240.
    write_authority("241:0", seq, OPS)
    expect_refusal("an authority that names another subject", key,
                   expect="is not the selected device")
    write_authority(key, "999999", OPS)
    expect_refusal("an authority that names another registration", key,
                   expect="was issued for the registration")
    write_authority(key, seq, OPS)


def large_response(key, seq, name):
    """Carry a realistic 49,172-byte page through the production boundary.

    The fixture transport is declared `allocation_limited`, so the planned
    1,024-byte command is answered with the prefix of the page and the one
    length-driven expansion with the whole page - the same two-command shape
    the physical capture established. The witness then reads the durable
    receipt, the control socket and the HTTP surface and requires each of them
    to conserve the event roster exactly.
    """
    page = large_scan_page()
    check("the realistic page is 49,172 bytes", len(page) // 2 == LARGE_TOTAL,
          str(len(page) // 2))
    bodies = dict(PAGE_BODIES)
    bodies["LOG SENSE 0X15/0X00"] = page
    write_transport(key, seq, bodies, allocation_limited=True)
    write_authority(key, seq, OPS)
    answer = submit(key)
    check("the large-response submission is accepted", "result" in answer,
          json.dumps(answer)[:300])
    if "result" not in answer:
        return
    job_id = answer["result"]["job_id"]
    print("  accepted large-response job %s" % job_id, flush=True)
    wait_terminal(job_id)
    path = os.path.join(job_dir(job_id), "terminal.json")
    check("the large-response job published a terminal receipt",
          os.path.exists(path))
    if not os.path.exists(path):
        return
    receipt = json.load(open(path))
    evidence = receipt.get("command_evidence", [])
    check("the receipt carries both responses of the expanded question",
          len(evidence) == len(PAGE_BODIES) + 1, "%d rows" % len(evidence))
    expansion = [row for row in evidence
                 if row.get("question") == "background_scan"
                 and row.get("attempt") == 2]
    check("the receipt records the one issued expansion",
          len(expansion) == 1, "%d rows" % len(expansion))
    if expansion:
        row = expansion[0]
        check("the expansion retained the whole declared response",
              row.get("raw_bytes") == LARGE_TOTAL
              and row.get("available_length") == LARGE_TOTAL
              and row.get("truncated") is False,
              "%s/%s/%s" % (row.get("raw_bytes"), row.get("available_length"),
                            row.get("truncated")))
        check("the expansion preserved the whole response literal",
              len(row.get("raw_hex", "")) == LARGE_TOTAL * 2,
              str(len(row.get("raw_hex", ""))))
    scan = receipt.get("background_scan", {})
    events = scan.get("events", [])
    check("the receipt conserves every background-scan event",
          len(events) == LARGE_EVENTS, "%d events" % len(events))
    check("the receipt states the event roster is complete",
          scan.get("events_complete") is True, str(scan.get("events_complete")))
    conserved = len(events) == LARGE_EVENTS and all(
        event.get("lba") == large_event_lba(index + 1)
        for index, event in enumerate(events))
    check("the receipt keeps every event address in order", conserved,
          "" if conserved else str(events[:2]))
    journal = [line.strip().upper() for line in open(JOURNAL)]
    check("the fixture transport received the roster and one expansion",
          len(journal) == len(PAGE_BODIES) + 1, "%d commands" % len(journal))
    over_socket = rpc("attestation.report", {"job_id": job_id})
    check("the large-response receipt is retrievable over the control socket",
          "result" in over_socket and over_socket["result"] == receipt,
          json.dumps(over_socket.get("error", {}))[:200])
    served = http("/api/v1/jobs/" + job_id).get("terminal", {})
    view = served.get("diagnostic_report", {}).get("background_scan", {})
    check("the large-response roster is conserved over HTTP",
          served.get("published") is True
          and len(view.get("events", [])) == LARGE_EVENTS
          and [event.get("lba") for event in view.get("events", [])]
          == [event.get("lba") for event in events],
          "%d events" % len(view.get("events", [])))
    check("the large-response execution completed",
          served.get("execution", {}).get("disposition") == "completed",
          str(served.get("execution", {}).get("disposition")))
    # The chronology the synthetic page carries is the protocol's own unit:
    # accumulated power-on minutes, not hours, and no event may claim to have
    # happened after the accumulated operating time the status parameter
    # reports. These 2,048 events are a synthetic fixture roster: they are not
    # observations taken from the physical SAS device, and nothing here claims
    # they are.
    def event_minutes(event):
        value = event.get("accumulated_power_on_minutes",
                          event.get("power_on_minutes"))
        return int(value) if value is not None else -1

    minutes = [event_minutes(event) for event in events]
    check("every synthetic event is stamped in accumulated power-on minutes",
          bool(minutes) and all(0 <= value <= LARGE_OPERATING_MINUTES
                                for value in minutes),
          "%s..%s" % (min(minutes), max(minutes)) if minutes else "none")
    check("the synthetic chronology uses distinct event timestamps",
          len(set(minutes)) == LARGE_EVENTS, "%d distinct" % len(set(minutes)))
    # ---- the same job, across the restart boundary ---------------------------
    # The identity is captured here, for **this** job, and the conservation
    # witness is handed it: the large response is conserved against its own
    # evidence, never against the ordinary positive job.
    identity = evidence_identity(job_id, key, path)
    print("  large-response evidence identity: job %s, unit %s, invocation %s,"
          " executable %s, receipt sha256 %s, journal position %d"
          % (identity["job_id"], identity["worker_unit"],
             identity["worker_invocation_id"], identity["executable_digest"],
             identity["receipt_digest"], identity["journal_position"]), flush=True)
    check("the large-response witness retains the job's two attempt identities",
          identity["attempts"] == [1, 2], str(identity["attempts"]))
    check("the large-response witness pins the executable it ran",
          bool(identity["executable_path"])
          and identity["executable_digest"] == sha(identity["executable_path"]),
          identity["executable_path"])
    conserve(name, identity)


def sha_text(text):
    """The sha256 of a text, for identities that live inside a document."""
    return hashlib.sha256(text.encode()).hexdigest()


def evidence_identity(job_id, device, receipt_path):
    """The complete evidence identity of one job.

    A conservation witness must be able to name everything it conserves, and it
    must never verify one operation against another operation's job. This record
    carries the job id, the durable request identity, the attempt identities the
    receipt recorded, the worker unit and its systemd InvocationID, the pinned
    executable, the receipt path and digest, the transport journal position and
    the registry and invocation roster at the moment the evidence was captured.
    """
    directory = job_dir(job_id)
    submission = json.load(open(os.path.join(directory, "submission.json")))
    worker = json.load(open(os.path.join(directory, "worker.json")))
    receipt = json.load(open(receipt_path))
    registry = sorted(os.listdir(os.path.join(STATE, "jobs")))
    executable = submission.get("executable", {})
    attempts = sorted({row.get("attempt") for row in receipt.get("command_evidence", [])
                       if row.get("attempt") is not None})
    literals = {}
    for row in receipt.get("command_evidence", []):
        raw = row.get("raw_hex", "")
        if raw:
            literals[str(row.get("attempt")) + ":" + str(row.get("id"))] = sha_text(raw)
    return {"job_id": job_id, "device": device,
            "request_identity": sha(os.path.join(directory, "submission.json")),
            "attempts": attempts,
            "worker_unit": worker.get("unit", ""),
            "worker_invocation_id": worker.get("invocation_id", ""),
            "executable_path": executable.get("path", ""),
            "executable_digest": executable.get("digest", ""),
            "receipt_path": receipt_path, "receipt_digest": sha(receipt_path),
            "journal_position": journal_calls(), "registry": registry,
            "roster": worker_roster(registry), "authority_text": open(AUTH).read(),
            "receipt": receipt, "raw_literals": literals}


def conserve(name, identity):
    """One job's evidence survives a control-plane restart and a replay.

    The witness is parameterised by the job and its evidence identity, so it
    conserves the job it names and never an ordinary job standing in for a
    different operation. It conserves the exact terminal disposition, the
    receipt bytes and digest, the RPC and HTTP retrievals and every raw response
    literal; then it replays the identical request and requires that nothing
    durable moved.
    """
    job_id = identity.get("job_id")
    if not job_id:
        check("the restart conservation could not be attempted", False)
        return
    digest = identity.get("receipt_digest")
    path = identity.get("receipt_path") or os.path.join(job_dir(job_id),
                                                        "terminal.json")
    preserved = json.load(open(path))
    # The identity was captured when the evidence was produced. If it no longer
    # describes the durable state, this witness conserves something other than
    # the job it names.
    registry_now = sorted(os.listdir(os.path.join(STATE, "jobs")))
    check("the conservation witness names a job the registry still carries",
          job_id in registry_now, "%d jobs" % len(registry_now))
    roster_now = worker_roster(registry_now)
    # The campaign deliberately creates further jobs (a duplicate-active
    # submission and the negative probes) between the moment this job's evidence
    # was captured and the moment it is conserved, so the witness does not
    # require the registry to be unchanged since capture. It requires that the
    # identity still describes **this job**: the same worker unit and the same
    # systemd InvocationID, which is what a replay must never disturb.
    current = [entry for entry in roster_now if entry["job_id"] == job_id]
    recorded = [entry for entry in identity.get("roster", [])
                if entry["job_id"] == job_id]
    check("the conservation witness's job still has the worker identity it recorded",
          bool(current) and current == recorded, str(current)[:200])
    check("the conservation witness names the job's own worker unit and invocation",
          any(entry["job_id"] == job_id
              and entry["unit"] == identity.get("worker_unit")
              and entry["invocation_id"] == identity.get("worker_invocation_id")
              for entry in roster_now),
          str(identity.get("worker_unit")) + " "
          + str(identity.get("worker_invocation_id")))
    # The durable identities a replay must not disturb: the journal the fixture
    # transport actually wrote, the jobs registry, each job's worker identity and
    # the roster of submitted units, snapshotted before the restart.
    journal_before = journal_calls()
    registry_before = registry_now
    roster_before = roster_now
    stop_service(globals()["SERVICE"])
    globals()["SERVICE"] = start_service(name)
    status = rpc("job.status", {"job_id": job_id})
    # The restart must conserve the **exact** terminal state, not merely a
    # terminal one.
    check("the restarted control plane conserves the exact terminal state",
          "result" in status and status["result"]["state"] == "completed",
          json.dumps(status.get("result", status))[:200])
    check("the terminal receipt is byte-identical across the restart",
          os.path.exists(path) and sha(path) == digest)
    report = rpc("attestation.report", {"job_id": job_id})
    check("the receipt retrieved after the restart equals the preserved receipt",
          "result" in report and report["result"] == preserved,
          json.dumps(report.get("error", report))[:200])
    # The large response itself has to cross the restart boundary. The raw
    # response literals are compared by digest, so a truncated or re-encoded
    # acquisition is visible even when the event roster happens to match.
    after = json.load(open(path))
    literals_after = {}
    for row in after.get("command_evidence", []):
        raw = row.get("raw_hex", "")
        if raw:
            literals_after[str(row.get("attempt")) + ":" + str(row.get("id"))] = sha_text(raw)
    check("every raw acquisition response is conserved across the restart",
          literals_after == identity.get("raw_literals", {}),
          "%d literals" % len(literals_after))
    served = http("/api/v1/jobs/" + job_id).get("terminal", {})
    view = served.get("diagnostic_report", {}).get("background_scan", {})
    receipt_events = preserved.get("background_scan", {}).get("events", [])
    check("the HTTP surface preserves the complete diagnostic report after the restart",
          served.get("published") is True
          and len(view.get("events", [])) == len(receipt_events)
          and [event.get("lba") for event in view.get("events", [])]
          == [event.get("lba") for event in receipt_events],
          "%d of %d events" % (len(view.get("events", [])), len(receipt_events)))
    # ---- a replay, not a new maintenance window ----
    #
    # The durable request identity covers the authority digest, so the exact
    # bytes the submission was admitted under are restored before the replay.
    with open(AUTH, "w") as handle:
        handle.write(identity.get("authority_text", ""))
    before = job_count()
    replay = rpc("attestation.start", {"device": identity.get("device"),
                                       "operation": "sas_diagnostics",
                                       "profile": "sas-used-v1",
                                       "authorization": "maintenance-scope.json",
                                       "allow_wake": True})
    print("  replay answered: " + json.dumps(replay.get("error", replay))[:300], flush=True)
    check("an identical request is not replayed into a second worker",
          "error" in replay and job_count() == before,
          "%d -> %d" % (before, job_count()))
    registry_after = sorted(os.listdir(os.path.join(STATE, "jobs")))
    roster_after = worker_roster(registry_after)
    check("the replay wrote no command to the fixture transport journal",
          journal_calls() == journal_before,
          "%d -> %d" % (journal_before, journal_calls()))
    check("the replay left the jobs registry unchanged",
          registry_after == registry_before,
          "%d -> %d" % (len(registry_before), len(registry_after)))
    check("the replay left every worker identity unchanged",
          roster_after == roster_before, str(roster_after)[:200])
    check("the replay left the invocation roster unchanged",
          [entry["invocation_id"] for entry in roster_after]
          == [entry["invocation_id"] for entry in roster_before],
          str([entry["invocation_id"] for entry in roster_after])[:200])


# ---- the declared projection contract --------------------------------------
# The report members the service declares it publishes (its `DiagnosticMembers`
# constant), copied from the receipt rather than recomputed. The witness
# requires exactly these, so a member the service stops serving fails here
# instead of quietly passing a subset comparison.
REQUIRED_REPORT_MEMBERS = (
    "schema_version", "subject", "observed_at", "plan", "capabilities",
    "observations", "pending_defects", "self_test_history", "error_counters",
    "non_medium_errors", "temperature", "lifetime", "port_inventory",
    "limitations", "evidence_bytes", "evidence_complete", "assessment",
    "informational_exceptions", "self_test_slots", "self_test_established",
    "self_test_unused_slots", "evidence_semantics")

# ---- the event contract ----------------------------------------------------
# Every member of an event that carries meaning, derived from the receipt the
# operation wrote (its own decoder output) and from the projection contract in
# `docs/architecture/diagnostic-report-contract.md`. The earlier roster was
# `("index", "lba")`, which established only that the *place* was unchanged: an
# event whose sense key, ASC, ASCQ and unresolved flag had all been replaced was
# accepted because its address still matched.
EVENT_IDENTITY_FIELDS = ("index", "lba", "accumulated_power_on_minutes")
EVENT_MEASUREMENTS = ("sense_key", "asc", "ascq", "reassign_status",
                      "recovered", "unresolved")
REQUIRED_EVENT_FIELDS = EVENT_IDENTITY_FIELDS + EVENT_MEASUREMENTS
# The members the projection *derives* from the accumulated minute count. They
# are checked against an independently computed derivation rather than copied
# from the projection, so the oracle can still disagree with it.
DERIVED_EVENT_FIELDS = ("accumulated_power_on_hours",
                        "accumulated_power_on_remainder_minutes")
NOMINAL_BUCKET_COUNT = 12


# These members of the contract are **derived** by the service from the receipt
# rather than copied out of it: the self-test slot totals, the evidence
# semantics, the port inventory and the informational-exceptions reading are
# computations over preserved bytes. They must be present, but comparing them
# with the receipt would compare a computation with its input, so they are
# required and not equality-compared.
DERIVED_REPORT_MEMBERS = frozenset([
    "informational_exceptions", "self_test_slots", "self_test_established",
    "self_test_unused_slots", "evidence_semantics", "port_inventory"])


def projection_failures(report, receipt):
    """The reasons a served diagnostic report is not the receipt's own report.

    The comparison is **bidirectional**, which the earlier equality check was
    not: every member the contract declares must be present, every **copied**
    member must equal the receipt's, and a served member that is neither copied
    nor derived is refused as hollow. A one-directional check over only the
    members that happened to be served passes when a required member is simply
    omitted.
    """
    failures = []
    if not isinstance(report, dict):
        return ["the served diagnostic report is not a document"]
    missing = [name for name in REQUIRED_REPORT_MEMBERS if name not in report]
    if missing:
        failures.append("the served report omits required member(s): %s"
                        % ",".join(missing))
    hollow = sorted(name for name in report
                    if name not in receipt
                    and name not in DERIVED_REPORT_MEMBERS)
    if hollow:
        failures.append("the served report publishes member(s) the receipt "
                        "does not carry and the contract does not derive: %s"
                        % ",".join(hollow))
    drifted = sorted(name for name in report
                     if name in receipt
                     and name not in DERIVED_REPORT_MEMBERS
                     and report[name] != receipt[name])
    if drifted:
        failures.append("the served report drifts from the receipt at: %s"
                        % ",".join(drifted))
    return failures


_MISSING = object()


def _identity(row):
    return (row.get("index"), row.get("lba"))


def _state(value):
    """The state of one event member, with absence kept apart from zero.

    A missing member, an explicit `null`, an observed zero and an observed
    non-zero are four different statements about the same event. Comparing
    values alone collapses the first three, so the type *and* the value are
    compared: `False` and `0` are the same object to Python's `==`.
    """
    if value is _MISSING:
        return ("missing",)
    if value is None:
        return ("null",)
    return ("value", type(value).__name__, value)


def _derived_hours(minutes_text):
    """The whole hours and remainder minutes of an exact minute count.

    Derived from the published convention - accumulated power-on time is
    preserved in minutes and hours are an explicit division whose remainder is
    kept - and deliberately **not** from the projection's implementation, so the
    two can disagree.
    """
    if not isinstance(minutes_text, str) or not minutes_text.isdigit():
        return None
    total = int(minutes_text)
    return (str(total // 60), str(total % 60))


def _show(value):
    """A readable rendering that keeps absence distinct from any value."""
    return "missing" if value is _MISSING else repr(value)


def _event_failures(served, expected, position):
    """The semantic differences between one served event and the receipt's."""
    problems = []
    for name in REQUIRED_EVENT_FIELDS:
        served_state = _state(served.get(name, _MISSING))
        expected_state = _state(expected.get(name, _MISSING))
        if served_state == expected_state:
            continue
        problems.append("served event %d carries %s=%s where the receipt holds "
                        "%s" % (position, name, _show(served.get(name, _MISSING)),
                                _show(expected.get(name, _MISSING))))
    # The derived members are checked against an independent derivation.
    derived = _derived_hours(expected.get("accumulated_power_on_minutes"))
    if derived is None:
        # The source minute count is absent, non-numeric or otherwise not
        # derivable, so no derived hours can be established at all. A served event
        # that nevertheless asserts derived members is publishing a fabrication,
        # and absence of the source must never be read as agreement with whatever
        # the projection happened to print.
        for name in ("accumulated_power_on_hours",
                     "accumulated_power_on_remainder_minutes"):
            if name in served:
                problems.append("served event %d asserts %s=%s although the "
                                "receipt holds no derivable minute count"
                                % (position, name, _show(served[name])))
    else:
        served_hours = served.get("accumulated_power_on_hours", _MISSING)
        served_rest = served.get("accumulated_power_on_remainder_minutes",
                                 _MISSING)
        if served_hours != derived[0] or served_rest != derived[1]:
            problems.append("served event %d derives %r/%r from %s minutes and "
                            "the convention requires %r/%r"
                            % (position, served_hours, served_rest,
                               expected.get("accumulated_power_on_minutes"),
                               derived[0], derived[1]))
    return problems


def _parse_address(text):
    """The exact integer of a decimal LBA, or None when it is not one.

    The distribution oracle recomputes counts from these integers, so a malformed
    address is excluded rather than coerced to zero.
    """
    if not isinstance(text, str) or not text.isdigit():
        return None
    try:
        return int(text)
    except ValueError:
        return None


def expected_partition(lowest, highest, nominal=NOMINAL_BUCKET_COUNT):
    """The partition the documented convention requires for a domain.

    Derived from the convention alone: the count is the nominal count capped by
    the domain width so that no interval is empty, the boundary offsets are
    ``floor(i * span / count)``, interval ``i`` is ``[boundary[i],
    boundary[i+1] - 1]`` and the final interval ends at the domain maximum.
    Python integers are unbounded, so a 64-bit address is never rounded.

    The oracle must be able to *disagree* with the service, so nothing here is
    read from the document under test.
    """
    span = highest - lowest
    count = min(nominal, max(span, 1))
    intervals = []
    for index in range(count):
        first = lowest + (index * span) // count
        if index + 1 < count:
            last = lowest + ((index + 1) * span) // count - 1
        else:
            last = highest
        intervals.append((first, last))
    return intervals


def _brief(intervals):
    return "[" + ", ".join("%d..%d" % pair for pair in intervals) + "]"


def partition_failures(distributions, addresses, label="the LBA distribution",
                       geometry=None):
    """The reasons a published partition is not the required partition.

    Two equalities are required, and neither is available by counting inside the
    published intervals:

    * ``EXPECTED_PARTITION == PUBLISHED_PARTITION`` - the intervals themselves,
      derived here from the receipt's own roster;
    * ``EXPECTED_OBSERVATION_ASSIGNMENT == PUBLISHED_OBSERVATION_ASSIGNMENT`` -
      every observed address assigned to exactly one published interval.

    Counting observations inside the published intervals - the earlier oracle -
    cannot detect a wrong partition: with the interval ``[10,10]`` published
    twice and address 20 outside both, the double count and the omission cancel
    and the total still conserves.
    """
    failures = []
    observed = distributions.get("lba_observations", _MISSING)
    if observed is _MISSING:
        failures.append("%s publishes no lba_observations total; a conservation "
                        "total must never silently default" % label)
    buckets = distributions.get("lba_buckets")
    if not isinstance(buckets, list):
        failures.append("%s publishes no lba_buckets array" % label)
        return failures
    published = []
    for position, bucket in enumerate(buckets):
        if not isinstance(bucket, dict):
            failures.append("%s interval %d is not an object" % (label, position))
            return failures
        low = _parse_address(bucket.get("from_lba"))
        high = _parse_address(bucket.get("to_lba"))
        count = bucket.get("count")
        if low is None or high is None:
            failures.append("%s interval %d does not publish exact decimal "
                            "boundaries" % (label, position))
            return failures
        if isinstance(count, bool) or not isinstance(count, int):
            failures.append("%s interval %d publishes no integer count"
                            % (label, position))
            return failures
        published.append((low, high, count))
    if observed is not _MISSING and observed != len(addresses):
        failures.append("%s claims %r observed addresses while the receipt holds "
                        "%d" % (label, observed, len(addresses)))
    # H24 is already established by the existing independent control in
    # roster_failures, which reconciles lba_unparsed against the addresses the
    # receipt actually could not parse. Adding a second check here would duplicate
    # that invariant without proving anything further, so none is added.
    if not addresses:
        if published:
            failures.append("%s publishes %d interval(s) for an addressless "
                            "roster" % (label, len(published)))
        return failures
    seen = set()
    for position, (low, high, _) in enumerate(published):
        if low > high:
            failures.append("%s interval %d is an empty range %d..%d"
                            % (label, position, low, high))
        if (low, high) in seen:
            failures.append("%s publishes the interval %d..%d more than once"
                            % (label, low, high))
        seen.add((low, high))
        if position:
            previous = published[position - 1][1]
            if low <= previous:
                failures.append("%s interval %d (%d..%d) overlaps the previous "
                                "interval ending at %d"
                                % (label, position, low, high, previous))
            elif low != previous + 1:
                failures.append("%s has a gap between %d and %d"
                                % (label, previous, low))
    # ---- the partition the documented convention requires -------------------
    # H18: the partition-mode vocabulary is CLOSED. An unrecognised mode is not
    # evidence of the observed-range convention; accepting it would let a document
    # pick a partition no documented convention authorises simply by naming a mode
    # nobody defines. The mode is validated before it is used to choose a branch.
    documented_lba_modes = ("medium_geometry", "observed_range")
    mode = distributions.get("lba_partition_mode", _MISSING)
    if mode is _MISSING:
        failures.append("%s does not state which partition mode it is in"
                        % label)
        mode = "observed_range"
    elif mode not in documented_lba_modes:
        failures.append("%s states the unknown LBA partition mode %r; the "
                        "convention defines only %s"
                        % (label, mode, ", ".join(documented_lba_modes)))
        mode = "observed_range"
    if mode == "medium_geometry":
        # H20: a document under verification may not establish its own geometry.
        # Self-asserted boundaries are not independent authority - a document could
        # declare a geometry, partition to that same declaration, and be accepted
        # purely for being internally consistent. Geometry is therefore supplied by
        # the caller from independent historical evidence, and a geometry-based
        # partition is refused outright when no such evidence is available.
        if geometry is None:
            failures.append("%s claims a medium-geometry partition and no "
                            "independently established geometry is available to "
                            "verify it" % label)
            return failures
        geometry_low, geometry_high = geometry
        domain_low = _parse_address(distributions.get("lba_domain_from"))
        domain_high = _parse_address(distributions.get("lba_domain_to"))
        if domain_low is None or domain_high is None:
            failures.append("%s claims medium geometry without publishing the "
                            "domain boundaries" % label)
            return failures
        if (domain_low, domain_high) != (geometry_low, geometry_high):
            failures.append("%s asserts the domain %d..%d while the independent "
                            "geometry is %d..%d"
                            % (label, domain_low, domain_high,
                               geometry_low, geometry_high))
            return failures
        inside = [value for value in addresses
                  if domain_low <= value <= domain_high]
        outside = len(addresses) - len(inside)
        reported = distributions.get("lba_out_of_range", _MISSING)
        if reported is _MISSING:
            failures.append("%s claims medium geometry without accounting for "
                            "out-of-range observations" % label)
        elif reported != outside:
            failures.append("%s reports %r out-of-range addresses while %d lie "
                            "outside the domain %d..%d"
                            % (label, reported, outside, domain_low, domain_high))
        expected = expected_partition(domain_low, domain_high)
        assigned_source = inside
    else:
        domain_low = min(addresses)
        domain_high = max(addresses)
        expected = expected_partition(domain_low, domain_high)
        assigned_source = addresses
        if distributions.get("lba_out_of_range", 0) not in (0, _MISSING):
            failures.append("%s claims out-of-range observations in a partition "
                            "over the observed range, where nothing can be out "
                            "of range" % label)
    published_intervals = [(low, high) for low, high, _ in published]
    if published_intervals != expected:
        failures.append("%s publishes the partition %s and the convention "
                        "requires %s for the domain %d..%d"
                        % (label, _brief(published_intervals), _brief(expected),
                           domain_low, domain_high))
    if published and published[0][0] != domain_low:
        failures.append("%s starts at %d and its domain starts at %d"
                        % (label, published[0][0], domain_low))
    if published and published[-1][1] != domain_high:
        failures.append("%s final interval ends at %d and its domain ends at %d"
                        % (label, published[-1][1], domain_high))
    # H19: the interval count is mandatory metadata, not an optional convenience.
    # A document that publishes intervals but omits their count has not stated what
    # it claims to have published, and a checker that only compares the value when
    # it happens to be present cannot tell that omission from a correct document.
    declared = distributions.get("bucket_count", _MISSING)
    if declared is _MISSING:
        failures.append("%s publishes no bucket_count, so it does not state how "
                        "many intervals it claims" % label)
    elif not isinstance(declared, int) or isinstance(declared, bool):
        failures.append("%s declares bucket_count %r, which is not an integer"
                        % (label, declared))
    elif declared != len(published):
        failures.append("%s declares %r intervals and publishes %d"
                        % (label, declared, len(published)))
    # ---- the assignment the published partition performs --------------------
    assigned = 0
    for position, (low, high, count) in enumerate(published):
        independent = sum(1 for value in assigned_source if low <= value <= high)
        if count != independent:
            failures.append("%s interval %d (%d..%d) reports %d observations and "
                            "the receipt holds %d"
                            % (label, position, low, high, count, independent))
        assigned += independent
    if assigned != len(assigned_source):
        failures.append("%s assigns %d of %d observed addresses"
                        % (label, assigned, len(assigned_source)))
    return failures


def time_partition_failures(distributions, minutes, unparsed=None,
                           label="the operating-time distribution"):
    """The reasons a published operating-time partition is not the required one.

    The same convention governs accumulated power-on minutes: the intervals are
    non-empty, disjoint and cover the observed minute range, every observation is
    assigned exactly once, and the source unit stays minutes. The total must be
    published; a missing total is a failure, never a default.
    """
    failures = []
    observed = distributions.get("operating_time_observations", _MISSING)
    if observed is _MISSING:
        failures.append("%s publishes no operating_time_observations total; a "
                        "conservation total must never silently default" % label)
    elif observed != len(minutes):
        failures.append("%s claims %r observed minutes while the receipt holds %d"
                        % (label, observed, len(minutes)))
    # H21: the operating-time partition-mode vocabulary is closed as well.
    # Accumulated power-on minutes are not an address space, so no medium geometry
    # can authorise a minute partition: the only documented mode is the observed
    # range. An unrecognised mode is refused rather than treated as that default.
    time_mode = distributions.get("operating_time_partition_mode", _MISSING)
    if time_mode is _MISSING:
        failures.append("%s does not state which operating-time partition mode it "
                        "is in" % label)
    elif time_mode != "observed_range":
        failures.append("%s states the operating-time partition mode %r; the "
                        "convention defines only observed_range for accumulated "
                        "minutes" % (label, time_mode))
    # H23: the unparsed-minute count is mandatory. Absence of a count is not a
    # count of zero: a document that omits it has not stated how many observed
    # minutes it could not read, and a checker that defaults it to zero would
    # accept a roster whose coverage it never established.
    reported_unparsed = distributions.get("operating_time_unparsed", _MISSING)
    if reported_unparsed is _MISSING:
        failures.append("%s publishes no operating_time_unparsed count" % label)
    elif isinstance(reported_unparsed, bool) or \
            not isinstance(reported_unparsed, int) or reported_unparsed < 0:
        failures.append("%s declares operating_time_unparsed %r, which is not a "
                        "non-negative integer" % (label, reported_unparsed))
    elif unparsed is not None and reported_unparsed != unparsed:
        # H24b/H24d: a non-negative integer is not enough. The published count
        # must be the number of observations the receipt actually could not
        # parse, derived here from the roster. Without this comparison a
        # document can publish any non-negative integer - most damagingly zero -
        # and the coverage it failed to account for is silently accepted.
        failures.append("%s reports %r unparseable minute observations while "
                        "the receipt holds %d"
                        % (label, reported_unparsed, unparsed))
    buckets = distributions.get("operating_time_buckets")
    if not isinstance(buckets, list):
        failures.append("%s publishes no operating_time_buckets array" % label)
        return failures
    published = []
    for position, bucket in enumerate(buckets):
        if not isinstance(bucket, dict):
            failures.append("%s interval %d is not an object" % (label, position))
            return failures
        low = _parse_address(bucket.get("from_minutes"))
        high = _parse_address(bucket.get("to_minutes"))
        count = bucket.get("count")
        if low is None or high is None or isinstance(count, bool) or \
                not isinstance(count, int):
            failures.append("%s interval %d does not publish exact minute "
                            "boundaries and an integer count"
                            % (label, position))
            return failures
        published.append((low, high, count))
    # H22: the interval count is mandatory metadata for the minute partition as
    # well, and it must agree with the intervals actually published. Production
    # emits this field even for an empty roster, so its absence is a malformed
    # document rather than an empty distribution.
    declared_count = distributions.get("operating_time_bucket_count", _MISSING)
    if declared_count is _MISSING:
        failures.append("%s publishes no operating_time_bucket_count, so it does "
                        "not state how many minute intervals it claims" % label)
    elif isinstance(declared_count, bool) or not isinstance(declared_count, int):
        failures.append("%s declares operating_time_bucket_count %r, which is not "
                        "an integer" % (label, declared_count))
    elif declared_count != len(published):
        failures.append("%s declares %r minute intervals and publishes %d"
                        % (label, declared_count, len(published)))
    if not minutes:
        if published:
            failures.append("%s publishes %d interval(s) for an empty minute "
                            "roster" % (label, len(published)))
        return failures
    for position, (low, high, _) in enumerate(published):
        if low > high:
            failures.append("%s interval %d is an empty range %d..%d"
                            % (label, position, low, high))
        if position:
            previous = published[position - 1][1]
            if low <= previous:
                failures.append("%s interval %d (%d..%d) overlaps the previous "
                                "interval ending at %d"
                                % (label, position, low, high, previous))
            elif low != previous + 1:
                failures.append("%s has a gap between %d and %d"
                                % (label, previous, low))
    expected = expected_partition(min(minutes), max(minutes))
    published_intervals = [(low, high) for low, high, _ in published]
    if published_intervals != expected:
        failures.append("%s publishes the partition %s and the convention "
                        "requires %s for the minute range %d..%d"
                        % (label, _brief(published_intervals), _brief(expected),
                           min(minutes), max(minutes)))
    assigned = 0
    for position, (low, high, count) in enumerate(published):
        independent = sum(1 for value in minutes if low <= value <= high)
        if count != independent:
            failures.append("%s interval %d (%d..%d) reports %d observations and "
                            "the receipt holds %d"
                            % (label, position, low, high, count, independent))
        assigned += independent
    if assigned != len(minutes):
        failures.append("%s assigns %d of %d observed minutes"
                        % (label, assigned, len(minutes)))
    return failures


def roster_failures(detail, receipt, page_size, served_full=None, geometry=None):
    """The reasons the served event roster is not the receipt's own roster.

    The oracle reconstructs the **whole** roster, not its first page: a shortened
    prefix and a full roster with one changed event are both refused. Every
    served event is required to carry the contract's required fields, and the
    published distribution is recomputed independently from the receipt's own
    addresses rather than trusted because it agrees with the response's
    self-reported observation count.
    """
    failures = []
    scan = receipt.get("background_scan") or {}
    roster = scan.get("events") or []
    page = detail.get("events") or {}
    if served_full is not None:
        served = list(served_full)
    else:
        served = page.get("events") or []
    expected_pages = (len(roster) + page_size - 1) // page_size if roster else 0
    if page.get("page_count") != max(expected_pages, 1):
        failures.append("the served page count is %s while %d events need %d"
                        % (page.get("page_count"), len(roster),
                           max(expected_pages, 1)))
    if page.get("page") != 0:
        failures.append("the served first page is page %s, not page zero"
                        % page.get("page"))
    if not served and roster:
        failures.append("the served page is empty while the roster is not")
    if len(served) != len(roster):
        failures.append("the served roster reconstructs %d of %d events"
                        % (len(served), len(roster)))
    if [_identity(row) for row in served] != [_identity(row) for row in roster]:
        failures.append("the served roster is not the roster's own")
    # ---- every semantically relevant member of every event ------------------
    # The identity comparison above establishes only that each event sits in the
    # same place. It says nothing about what the event *reports*, so the sense
    # key, ASC, ASCQ, reassignment observation, recovery state and unresolved
    # state are compared member by member, with absence kept apart from zero.
    for position, (row, expected) in enumerate(zip(served, roster)):
        missing = [name for name in REQUIRED_EVENT_FIELDS if name not in row]
        if missing:
            failures.append("served event %d omits required field(s) %s"
                            % (position, ",".join(missing)))
        failures.extend(_event_failures(row, expected, position))
    # ---- the distributions, verified as partitions --------------------------
    # The published interval *roster* is verified, not merely the counts inside
    # it: the partition is derived independently from the receipt's own
    # addresses and compared with the one the service published.
    distributions = detail.get("distributions") or {}
    addresses = []
    unparsed = 0
    for row in roster:
        value = _parse_address(row.get("lba"))
        if value is None:
            unparsed += 1
        else:
            addresses.append(value)
    failures.extend(partition_failures(distributions, addresses,
                                      geometry=geometry))
    reported_unparsed = distributions.get("lba_unparsed", _MISSING)
    if reported_unparsed is _MISSING:
        failures.append("the distribution publishes no lba_unparsed count, so an "
                        "excluded address is not accounted for")
    elif reported_unparsed != unparsed:
        failures.append("the distribution reports %r unparsed addresses while "
                        "the receipt holds %d"
                        % (reported_unparsed, unparsed))
    minutes = []
    unparsed_minutes = 0
    for row in roster:
        value = _parse_address(row.get("accumulated_power_on_minutes"))
        if value is None:
            unparsed_minutes += 1
        else:
            minutes.append(value)
    failures.extend(time_partition_failures(distributions, minutes,
                                            unparsed=unparsed_minutes))
    return failures


def interpretation_failures(document, artifact, receipt_digest, job_id):
    """The reasons a served corrected interpretation is not bound to its receipt.

    The interpretation is derived evidence: it must name the exact receipt it
    was produced from, belong to the job the route names, agree with the
    authoritative derived artifact field for field, and never present itself as
    a fresh physical observation.
    """
    failures = []
    if not isinstance(document, dict):
        return ["the served interpretation is not a document"]
    if document.get("origin") != "offline_reinterpretation":
        failures.append("the served document does not state the offline "
                        "reinterpretation origin, so it is not derived evidence")
    binding = document.get("binding") or {}
    if binding.get("source_receipt_sha256") != receipt_digest:
        failures.append("the served interpretation names the source receipt %r, "
                        "not %r" % (binding.get("source_receipt_sha256"),
                                    receipt_digest))
    original = document.get("original") or {}
    if job_id and original.get("job_id") != job_id:
        failures.append("the served interpretation belongs to job %r and the "
                        "route names %r" % (original.get("job_id"), job_id))
    if original.get("modified") is not False:
        failures.append("the served interpretation does not state that the "
                        "original receipt was left unmodified")
    if "acquired_at" in document:
        failures.append("the corrected interpretation is presented as a fresh "
                        "physical observation")
    if document.get("state") != "bound":
        failures.append("the served interpretation does not state it is bound")
    # The four distinguishable provenance facts the corrected binder publishes:
    # the serving service identity, the decoder identity, the asserted decoder
    # commit and the verified receipt binding, each established separately.
    if binding.get("receipt_binding_verified") is not True:
        failures.append("the served interpretation does not verify that it was "
                        "bound to its receipt")
    if not binding.get("service_identity"):
        failures.append("the served interpretation omits the serving service "
                        "identity")
    if not binding.get("decoder_identity"):
        failures.append("the served interpretation omits the decoder identity")
    if binding.get("decoder_asserted_commit_established") is not True:
        failures.append("the served interpretation does not establish the "
                        "decoder's asserted commit")
    if not binding.get("interpretation_timestamp"):
        failures.append("the served interpretation omits its interpretation "
                        "timestamp")
    if binding.get("interpretation_timestamp_established") is not True:
        failures.append("the served interpretation does not establish its "
                        "interpretation timestamp")
    if binding.get("chronology_established") is not True:
        failures.append("the served interpretation does not establish its "
                        "chronology against the receipt")
    if binding.get("chronology_consistent") is False:
        failures.append("the served interpretation's chronology contradicts "
                        "the receipt")
    if artifact is not None:
        expected = artifact.get("corrected_observations") or {}
        served = document.get("corrected_observations") or {}
        if served != expected:
            failures.append("the served corrected observations are not the "
                            "derived artifact's own")
        for name in ("background_scan", "pending_defects",
                     "informational_exceptions", "self_test"):
            if name not in served:
                failures.append("the served corrected observations omit %s"
                                % name)
    return failures


def _served_roster(roster):
    """The roster as the projection publishes it, with the derived hours.

    The projection derives hours and remainder minutes from the accumulated
    minute count; the receipt does not carry them. The basis therefore adds the
    two derived members, computed by the oracle's own derivation.
    """
    served = []
    for row in roster:
        item = dict(row)
        derived = _derived_hours(row.get("accumulated_power_on_minutes"))
        if derived is not None:
            item["accumulated_power_on_hours"] = derived[0]
            item["accumulated_power_on_remainder_minutes"] = derived[1]
        served.append(item)
    return served


def _basis_document(roster, page_size=50):
    """A correctly served detail document for a receipt roster.

    Built from the receipt and from the documented convention - never from the
    service - so that a control which corrupts it is the only difference between
    an accepted document and a refused one.
    """
    served = _served_roster(roster)
    addresses = [value for value in
                 (_parse_address(row.get("lba")) for row in roster)
                 if value is not None]
    minutes = [value for value in
               (_parse_address(row.get("accumulated_power_on_minutes"))
                for row in roster) if value is not None]
    distributions = {"lba_observations": len(addresses),
                     "lba_unparsed": len(roster) - len(addresses),
                     "lba_partition_mode": "observed_range",
                     "operating_time_observations": len(minutes)}
    if addresses:
        intervals = expected_partition(min(addresses), max(addresses))
        distributions["bucket_count"] = len(intervals)
        distributions["lba_buckets"] = [
            {"from_lba": str(low), "to_lba": str(high),
             "count": sum(1 for value in addresses if low <= value <= high)}
            for low, high in intervals]
    else:
        distributions["bucket_count"] = 0
        distributions["lba_buckets"] = []
    # The operating-time metadata production always publishes. A basis that omits
    # it would now be (correctly) refused, so the oracle's own basis states it.
    # The unparsed count is the number of observations the roster could not
    # parse, derived here exactly as production derives it - a constant zero
    # would be a basis that its own independent comparison must refuse.
    distributions["operating_time_partition_mode"] = "observed_range"
    distributions["operating_time_unparsed"] = len(roster) - len(minutes)
    if minutes:
        intervals = expected_partition(min(minutes), max(minutes))
        distributions["operating_time_bucket_count"] = len(intervals)
        distributions["operating_time_buckets"] = [
            {"from_minutes": str(low), "to_minutes": str(high),
             "count": sum(1 for value in minutes if low <= value <= high)}
            for low, high in intervals]
    else:
        distributions["operating_time_buckets"] = []
    pages = (len(served) + page_size - 1) // page_size if served else 1
    return {"events": {"page": 0, "page_size": page_size, "page_count": pages,
                       "events": served},
            "distributions": distributions}


def _synthetic_receipt(addresses, minutes=None):
    """A receipt whose roster carries exactly these addresses.

    Used where a control needs a specific geometry (one distinct address, a
    narrower domain than the nominal bucket count, the maximum 64-bit address)
    that a historical receipt does not happen to contain.
    """
    if minutes is None:
        minutes = [1000 + index for index in range(len(addresses))]
    events = []
    for index, address in enumerate(addresses):
        events.append({"index": index + 1, "lba": str(address),
                       "accumulated_power_on_minutes": str(minutes[index]),
                       "sense_key": 3, "asc": 17, "ascq": 4,
                       "reassign_status": "recovered_via_rewrite_in_place",
                       "recovered": True, "unresolved": False})
    return {"schema_version": 1,
            "background_scan": {"outcome": "observed",
                                "events_complete": True, "events": events}}


def event_and_partition_controls(receipt, page_size):
    """E01-E15 and H01-H17: each corruption must be refused for its own reason.

    Every control mutates the correctly built basis document, so it exercises the
    same validator the live witness uses. A control that is accepted, or refused
    for a reason other than the intended one, fails.
    """
    print("---- event semantic and partition controls ----", flush=True)
    roster = (receipt.get("background_scan") or {}).get("events") or []
    basis = _basis_document(roster, page_size)

    def refused(label, failures, needle):
        joined = " | ".join(failures)
        check(label + " is refused for its intended reason",
              bool(failures) and needle in joined, joined[:260])

    def accepted(label, failures):
        joined = " | ".join(failures)
        check(label + " is accepted", not failures, joined[:260])

    def corrupt(change, document=None):
        target = json.loads(json.dumps(document if document is not None
                                       else basis))
        change(target)
        return roster_failures(target, receipt, page_size)

    accepted("the basis document itself", roster_failures(basis, receipt,
                                                         page_size))
    first = basis["events"]["events"][0] if basis["events"]["events"] else {}

    def alter(name, value):
        def apply(document):
            document["events"]["events"][0][name] = value
        return apply

    # E01-E03: the three sense bytes, each independently.
    if isinstance(first.get("sense_key"), int):
        refused("E01 a changed sense key",
                corrupt(alter("sense_key", first["sense_key"] + 1)), "sense_key")
    if isinstance(first.get("asc"), int):
        refused("E02 a changed ASC",
                corrupt(alter("asc", first["asc"] + 1)), "asc=")
    if isinstance(first.get("ascq"), int):
        refused("E03 a changed ASCQ",
                corrupt(alter("ascq", first["ascq"] + 1)), "ascq=")
    # E04/E05: the two status flags, independently.
    if isinstance(first.get("unresolved"), bool):
        refused("E04 a changed unresolved state",
                corrupt(alter("unresolved", not first["unresolved"])),
                "unresolved=")
    if isinstance(first.get("recovered"), bool):
        refused("E05 a changed recovery state",
                corrupt(alter("recovered", not first["recovered"])), "recovered=")
    # E06: the reassignment observation.
    refused("E06 a changed reassignment observation",
            corrupt(alter("reassign_status", "reassigned_altered")),
            "reassign_status=")

    # E07: the accumulated operating time, altered together with the derived
    # members so that the operating-time change is the only difference.
    def alter_minutes(document):
        row = document["events"]["events"][0]
        changed = str(int(row["accumulated_power_on_minutes"]) + 1)
        derived = _derived_hours(changed)
        row["accumulated_power_on_minutes"] = changed
        row["accumulated_power_on_hours"] = derived[0]
        row["accumulated_power_on_remainder_minutes"] = derived[1]
    refused("E07 a changed operating time",
            corrupt(alter_minutes), "accumulated_power_on_minutes=")
    # E08: the exact address.
    refused("E08 a changed exact LBA",
            corrupt(alter("lba", str(int(first.get("lba") or "0") + 1))),
            "not the roster's own")
    # E09: a mandatory member removed.
    def remove_member(document):
        document["events"]["events"][0].pop("sense_key", None)
    refused("E09 a missing mandatory member", corrupt(remove_member),
            "omits required field")
    # E10: `null` where the receipt observed a zero. Absence of evidence is not
    # evidence of zero, and neither is the reverse.
    zero = _synthetic_receipt([10], [0])
    zero_basis = _basis_document(zero["background_scan"]["events"], page_size)
    zero_basis["events"]["events"][0]["asc"] = None
    zero_basis["events"]["events"][0]["sense_key"] = 0
    zero_receipt = json.loads(json.dumps(zero))
    zero_receipt["background_scan"]["events"][0]["sense_key"] = 0
    zero_receipt["background_scan"]["events"][0]["asc"] = 0
    zero_receipt["background_scan"]["events"][0]["ascq"] = 0
    zero_basis["events"]["events"][0]["asc"] = None
    refused("E10 a null substituted for an observed zero",
            roster_failures(zero_basis, zero_receipt, page_size), "asc=None")

    # E11: the order of the roster changed.
    if len(basis["events"]["events"]) > 1:
        def swap(document):
            rows = document["events"]["events"]
            rows[0], rows[1] = rows[1], rows[0]
        refused("E11 an altered event ordering", corrupt(swap),
                "not the roster's own")
        # E12: one event replaced by a duplicate of another.
        def duplicate(document):
            rows = document["events"]["events"]
            rows[1] = json.loads(json.dumps(rows[0]))
        refused("E12 a duplicated event", corrupt(duplicate),
                "not the roster's own")
        # E13: one event omitted.
        def omit(document):
            document["events"]["events"].pop()
        refused("E13 an omitted event", corrupt(omit), "reconstructs")

    # E14: an event altered at a page boundary.
    boundary_receipt = _synthetic_receipt(list(range(10, 130)))
    boundary_roster = boundary_receipt["background_scan"]["events"]
    boundary_basis = _basis_document(boundary_roster, page_size)
    whole = []
    for start in range(0, len(boundary_roster), page_size):
        part = boundary_basis["events"].copy()
        part["page"] = start // page_size
        part["events"] = boundary_basis["events"]["events"][start:start + page_size]
        whole.extend(part["events"])
    whole[page_size]["sense_key"] = 7
    refused("E14 an event altered across a pagination boundary",
            roster_failures(boundary_basis, boundary_receipt, page_size, whole),
            "sense_key")

    # E15: integer precision loss. The exact decimal address is compared as text,
    # so a value rounded through a floating point number is a different address.
    big = 9007199254740993
    big_receipt = _synthetic_receipt([big])
    big_basis = _basis_document(big_receipt["background_scan"]["events"],
                                page_size)
    big_basis["events"]["events"][0]["lba"] = str(int(float(big)))
    refused("E15 integer precision loss in an address",
            roster_failures(big_basis, big_receipt, page_size),
            "not the roster's own")

    # ---- H01-H17: the distribution partition -------------------------------
    if len(basis["distributions"]["lba_buckets"]) > 1:
        def duplicate_bucket(document):
            buckets = document["distributions"]["lba_buckets"]
            buckets[1] = json.loads(json.dumps(buckets[0]))
        refused("H01 a duplicated interval", corrupt(duplicate_bucket),
                "more than once")

        def overlap_bucket(document):
            buckets = document["distributions"]["lba_buckets"]
            buckets[1]["from_lba"] = buckets[0]["to_lba"]
        refused("H02 an overlapping interval", corrupt(overlap_bucket), "overlaps")

        def gap_bucket(document):
            buckets = document["distributions"]["lba_buckets"]
            buckets[1]["from_lba"] = str(int(buckets[0]["to_lba"]) + 2)
        refused("H03 a gap in the partition", corrupt(gap_bucket), "gap")

        def omit_observation(document):
            document["distributions"]["lba_buckets"][0]["count"] -= 1
        refused("H04 an omitted observation", corrupt(omit_observation),
                "reports")

        def double_assign(document):
            buckets = document["distributions"]["lba_buckets"]
            buckets[0]["count"] += 1
            buckets[1]["count"] -= 1
        refused("H05 a duplicated observation assignment",
                corrupt(double_assign), "reports")

    def drop_total(document):
        document["distributions"].pop("lba_observations", None)
    refused("H06 a missing observation total", corrupt(drop_total),
            "no lba_observations total")

    def wrong_total(document):
        document["distributions"]["lba_observations"] += 1
    refused("H07 an incorrect published total", corrupt(wrong_total), "claims")

    def wrong_final(document):
        buckets = document["distributions"]["lba_buckets"]
        buckets[-1]["to_lba"] = str(int(buckets[-1]["to_lba"]) + 1)
    refused("H08 an incorrect final boundary", corrupt(wrong_final),
            "final interval ends")

    # H09/H11: one distinct address - the degenerate domain. The correct
    # partition is one interval; two identical intervals are refused.
    single = _synthetic_receipt([777, 777])
    single_basis = _basis_document(single["background_scan"]["events"], page_size)
    accepted("H09/H11 a one-address domain partitioned as one interval",
             roster_failures(single_basis, single, page_size))
    single_basis["distributions"]["lba_buckets"].append(
        dict(single_basis["distributions"]["lba_buckets"][0]))
    single_basis["distributions"]["bucket_count"] += 1
    refused("H09 a degenerate domain padded with a duplicate interval",
            roster_failures(single_basis, single, page_size), "more than once")

    # H10: a domain narrower than the nominal bucket count publishes fewer
    # intervals, and the padded form is refused.
    narrow = _synthetic_receipt([10, 12, 14])
    narrow_basis = _basis_document(narrow["background_scan"]["events"], page_size)
    accepted("H10 a narrow domain partitioned into non-empty intervals",
             roster_failures(narrow_basis, narrow, page_size))
    padded = json.loads(json.dumps(narrow_basis))
    padded["distributions"]["bucket_count"] = 4
    padded["distributions"]["lba_buckets"] = [
        {"from_lba": "10", "to_lba": "10", "count": 1},
        {"from_lba": "10", "to_lba": "10", "count": 1},
        {"from_lba": "12", "to_lba": "12", "count": 1},
        {"from_lba": "14", "to_lba": "14", "count": 1}]
    refused("H10 a narrow domain padded with overlapping empty intervals",
            roster_failures(padded, narrow, page_size), "more than once")

    # H12: the maximum representable address, exactly, with no rounding.
    maximum = 18446744073709551615
    top = _synthetic_receipt([0, maximum])
    top_basis = _basis_document(top["background_scan"]["events"], page_size)
    accepted("H12 the maximum representable address is partitioned exactly",
             roster_failures(top_basis, top, page_size))
    rounded = json.loads(json.dumps(top_basis))
    rounded["distributions"]["lba_buckets"][-1]["to_lba"] = str(int(float(maximum)))
    refused("H12 a final boundary rounded through a float",
            roster_failures(rounded, top, page_size), "final interval ends")

    # H13: unknown geometry must say so. A document that claims an established
    # geometry without publishing the domain cannot be verified.
    addresses = [value for value in (_parse_address(row.get("lba"))
                                     for row in roster) if value is not None]
    claims = json.loads(json.dumps(basis))
    claims["distributions"]["lba_partition_mode"] = "medium_geometry"
    geometry_span = (0, max(max(addresses), 11)) if addresses else (0, 11)
    refused("H13 a geometry claim with no published domain",
            roster_failures(claims, receipt, page_size,
                            geometry=geometry_span),
            "without publishing the domain boundaries")

    # H14: established geometry - the declared partition must cover its domain.
    if addresses:
        geometry = json.loads(json.dumps(basis))
        domain = geometry["distributions"]
        low, high = 0, max(max(addresses), 11)
        intervals = expected_partition(low, high)
        domain["lba_partition_mode"] = "medium_geometry"
        domain["lba_domain_from"] = str(low)
        domain["lba_domain_to"] = str(high)
        domain["lba_out_of_range"] = 0
        domain["bucket_count"] = len(intervals)
        domain["lba_buckets"] = [
            {"from_lba": str(first), "to_lba": str(last),
             "count": sum(1 for value in addresses if first <= value <= last)}
            for first, last in intervals]
        accepted("H14 an established geometry partitioned over its domain",
                 roster_failures(geometry, receipt, page_size,
                                 geometry=(low, high)))
        broken = json.loads(json.dumps(geometry))
        broken["distributions"]["lba_buckets"].pop()
        refused("H14 a geometry partition that omits the domain end",
                roster_failures(broken, receipt, page_size,
                                geometry=(low, high)),
                "publishes the partition")

    # H15: an address outside the established geometry stays out of range and is
    # reported, never clamped into the nearest interval.
    beyond = _synthetic_receipt([10, 1050])
    beyond_basis = _basis_document(beyond["background_scan"]["events"], page_size)
    inside = [value for value in (10,) if 0 <= value <= 11]
    intervals = expected_partition(0, 11)
    beyond_basis["distributions"]["lba_partition_mode"] = "medium_geometry"
    beyond_basis["distributions"]["lba_domain_from"] = "0"
    beyond_basis["distributions"]["lba_domain_to"] = "11"
    beyond_basis["distributions"]["bucket_count"] = len(intervals)
    beyond_basis["distributions"]["lba_buckets"] = [
        {"from_lba": str(first), "to_lba": str(last),
         "count": sum(1 for value in inside if first <= value <= last)}
        for first, last in intervals]
    beyond_basis["distributions"]["lba_out_of_range"] = 1
    accepted("H15 an out-of-range address is reported, not clamped",
             roster_failures(beyond_basis, beyond, page_size,
                             geometry=(0, 11)))
    silent = json.loads(json.dumps(beyond_basis))
    silent["distributions"].pop("lba_out_of_range", None)
    refused("H15 an out-of-range address left unaccounted",
            roster_failures(silent, beyond, page_size, geometry=(0, 11)),
            "without accounting")
    miscounted = json.loads(json.dumps(beyond_basis))
    miscounted["distributions"]["lba_out_of_range"] = 2
    refused("H15 a miscounted out-of-range observation",
            roster_failures(miscounted, beyond, page_size, geometry=(0, 11)),
            "out-of-range addresses")

    # H16: the operating-time distribution is a partition too.
    if basis["distributions"]["operating_time_buckets"]:
        def alter_minutes_bucket(document):
            document["distributions"]["operating_time_buckets"][0]["count"] -= 1
        refused("H16 an operating-time distribution mismatch",
                corrupt(alter_minutes_bucket), "operating-time distribution")

    # H17: a partition that conserves the total but is not the required one.
    def shift_partition(document):
        buckets = document["distributions"]["lba_buckets"]
        if len(buckets) > 1:
            buckets[0]["to_lba"] = str(int(buckets[0]["to_lba"]) - 1)
            buckets[1]["from_lba"] = str(int(buckets[0]["to_lba"]) + 1)
    refused("H17 a count-conserving but incorrect partition",
            corrupt(shift_partition), "publishes the partition")


def negative_controls(receipt, page_size, digest):
    """I01-I07: each deliberate corruption must be refused for its own reason.

    Every control below feeds a **mutated** copy of an accepted document to the
    same validator the live witness uses, so a control cannot pass by exercising
    a different code path than the one that guards the service. A control that
    is accepted, or refused for a reason other than the intended one, fails.
    """
    print("---- negative controls ----", flush=True)
    report = {name: receipt.get(name) for name in REQUIRED_REPORT_MEMBERS}
    detail = {"events": {"page": 0, "page_count": 1,
                         "events": (receipt.get("background_scan") or {})
                         .get("events") or []},
              "distributions": {}}
    check("negative basis: the unmodified report is accepted",
          projection_failures(report, receipt) == [],
          " | ".join(projection_failures(report, receipt))[:200])

    def refused(label, failures, needle):
        joined = " | ".join(failures)
        check(label + " is refused for its intended reason",
              bool(failures) and needle in joined, joined[:220])

    # I01: a required original report member is removed.
    i01 = dict(report)
    i01.pop("informational_exceptions", None)
    refused("I01 a removed required report member",
            projection_failures(i01, receipt), "omits required member")

    # I02: an empty page answers a non-empty expected roster.
    i02 = json.loads(json.dumps(detail))
    i02["events"]["events"] = []
    refused("I02 an empty page for a non-empty roster",
            roster_failures(i02, receipt, page_size), "page is empty")

    # I03: an event identity is changed.
    i03 = json.loads(json.dumps(detail))
    if i03["events"]["events"]:
        i03["events"]["events"][0]["index"] = 999999
    refused("I03 a changed event identity",
            roster_failures(i03, receipt, page_size), "not the roster's own")

    # I04: an exact LBA is changed.
    i04 = json.loads(json.dumps(detail))
    if i04["events"]["events"]:
        row = i04["events"]["events"][0]
        row["lba"] = str(int(row.get("lba") or 0) + 1)
    refused("I04 a changed exact LBA",
            roster_failures(i04, receipt, page_size), "not the roster's own")

    # I05: a distribution count is altered.
    roster = (receipt.get("background_scan") or {}).get("events") or []
    i05 = {"events": {"page": 0, "page_count": 1, "events": roster},
           "distributions": {"lba_observations": max(len(roster), 1),
                             "lba_buckets": [{"from_lba": "0", "to_lba": "1",
                                              "count": max(len(roster), 1) + 1}]}}
    refused("I05 an altered distribution count",
            roster_failures(i05, receipt, page_size), "conserves")

    # I06: a derived artifact names the wrong source digest.
    artifact = {"corrected_observations": {"background_scan": {"events": 1}}}
    bound = {"origin": "offline_reinterpretation",
             "original": {"job_id": "job-x", "modified": False},
             "binding": {"source_receipt_sha256": "0" * 64},
             "corrected_observations": artifact["corrected_observations"]}
    refused("I06 a derived artifact with the wrong source digest",
            interpretation_failures(bound, artifact, digest, "job-x"),
            "names the source receipt")

    # I07: evidence is attributed to the wrong stable device identity.
    i07 = dict(report)
    i07["subject"] = {"wwn": "naa.deadbeef"}
    refused("I07 evidence attributed to the wrong stable identity",
            projection_failures(i07, receipt), "drifts from the receipt")

    # E01-E15 and H01-H17: the semantic event roster and the partition itself.
    # These exercise the same validators the live witness uses, on corruptions
    # of documents that are otherwise accepted.
    event_and_partition_controls(receipt, page_size)


SERVICE = None
if __name__ == "__main__":
    sys.exit(main())

