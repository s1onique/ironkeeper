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

REQUIRED_EVENT_FIELDS = ("index", "lba")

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


def _identity(row):
    return (row.get("index"), row.get("lba"))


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


def roster_failures(detail, receipt, page_size, served_full=None):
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
    for position, row in enumerate(served):
        missing = [name for name in REQUIRED_EVENT_FIELDS if name not in row]
        if missing:
            failures.append("served event %d omits required field(s) %s"
                            % (position, ",".join(missing)))
    # Independent distribution: recount from the receipt's own addresses.
    distributions = detail.get("distributions") or {}
    addresses = []
    for row in roster:
        value = _parse_address(row.get("lba"))
        if value is not None:
            addresses.append(value)
    observed = len(addresses)
    served_observed = distributions.get("lba_observations")
    if isinstance(served_observed, int) and served_observed != observed:
        failures.append("the distribution claims %d observed addresses while "
                        "the receipt holds %d" % (served_observed, observed))
    buckets = distributions.get("lba_buckets") or []
    conserved = 0
    for bucket in buckets:
        if not isinstance(bucket, dict):
            failures.append("a published bucket is not an object")
            continue
        conserved += bucket.get("count", 0)
        low = _parse_address(bucket.get("from_lba"))
        high = _parse_address(bucket.get("to_lba"))
        if low is None or high is None:
            continue
        independent = sum(1 for value in addresses if low <= value <= high)
        if bucket.get("count") != independent:
            failures.append("the bucket %s..%s conserves %s but the receipt "
                            "holds %d" % (bucket.get("from_lba"),
                                          bucket.get("to_lba"),
                                          bucket.get("count"), independent))
    if conserved != observed:
        failures.append("the distribution conserves %d of %d observed addresses"
                        % (conserved, observed))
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


SERVICE = None
if __name__ == "__main__":
    sys.exit(main())

