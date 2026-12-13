#!/usr/bin/env python3
"""Witness B: an admitted, progressing scan cancelled through the socket.

Submits one `media_qualification` of the loop fixture, waits until the reader
has really covered bytes, cancels the job through the control plane, waits for
the terminal disposition, and prints the service state, the receipt's verdict
and coverage and the terminal checkpoint's coverage. It then restarts the
control plane and reads the same documents back, so restart conservation and
the absence of a replay are observed rather than assumed.

The scan is paced by the fixture's own test-only pacing seam; a production
build has no such branch.
"""
import hashlib
import json
import os
import signal
import socket
import subprocess
import sys
import time

STATE = os.environ.get("IRONKEEPER_STATE", "/var/lib/irk-c3-state")
SOCKET_PATH = os.environ.get("IRONKEEPER_SOCKET", "/run/irk-c3/control.sock")
DEVICE = os.environ.get("IRONKEEPER_FIXTURE_DEVICE", "7:4")
DEADLINE_SECONDS = int(os.environ.get("IRONKEEPER_WITNESS_DEADLINE", "600"))
START_SCRIPT = os.environ.get("IRONKEEPER_START_SCRIPT",
                              "/root/irk-c3-campaign/start.sh")
PROGRESS_MINIMUM = int(os.environ.get("IRONKEEPER_CANCEL_AFTER_BYTES",
                                      str(8 * 1024 * 1024)))
ATTEMPT_LIMIT = int(os.environ.get("IRONKEEPER_WITNESS_ATTEMPTS", "5"))
SETTLE_SECONDS = int(os.environ.get("IRONKEEPER_WITNESS_SETTLE", "20"))


def call(method, params=None, request_id=1):
    connection = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    connection.settimeout(30)
    connection.connect(SOCKET_PATH)
    payload = json.dumps({"jsonrpc": "2.0", "id": request_id,
                          "method": method, "params": params or {}})
    connection.sendall((payload + "\n").encode())
    data = b""
    while not data.endswith(b"\n"):
        chunk = connection.recv(65536)
        if not chunk:
            break
        data += chunk
    connection.close()
    return json.loads(data.decode())


def read_json(path):
    try:
        with open(path) as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return {}


def digest_of(path):
    try:
        with open(path, "rb") as handle:
            return hashlib.sha256(handle.read()).hexdigest()
    except OSError:
        return ""


def job_root(job_id):
    return os.path.join(STATE, "jobs", job_id)


def coverage_of(job_id):
    progress = read_json(os.path.join(job_root(job_id), "progress.json"))
    checkpoint = read_json(os.path.join(job_root(job_id), "checkpoint.json"))
    return (int(progress.get("bytes_read") or 0),
            int(checkpoint.get("coverage", {}).get("covered_bytes") or 0))


def wait_terminal(job_id):
    deadline = time.time() + DEADLINE_SECONDS
    last = ""
    while time.time() < deadline:
        state = read_json(os.path.join(job_root(job_id), "job.json")).get(
            "state", "")
        if state and state != last:
            print("witness B: observed state %s at %s" % (
                state, time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())),
                flush=True)
            last = state
        if state in ("completed", "failed", "cancelled", "refused",
                     "abandoned", "unresolved"):
            return state
        time.sleep(1)
    return last


def service_pids():
    output = subprocess.run(
        ["pgrep", "-f", "^/root/irk-c2-cont/build/ironkeeper"],
        capture_output=True, text=True).stdout
    return [int(line) for line in output.split() if line.strip()]


def wait_for_idle_workers(timeout=90):
    """Wait until no job unit is loaded, then let the plane settle.

    A job unit's processes exit when the previous scan reaches its terminal
    state. The ownership collector enumerates mount namespaces, and a process
    that disappears inside that enumeration makes the namespace provider
    `partial`, which fails the ownership guard closed. Submitting only once the
    worker plane is quiet keeps the observation window free of unrelated
    teardown.
    """
    deadline = time.time() + timeout
    while time.time() < deadline:
        listed = subprocess.run(
            ["systemctl", "list-units", "--state=running,activating",
             "--no-legend", "--plain", "ironkeeper-job-*"],
            capture_output=True, text=True).stdout
        if not listed.strip():
            return True
        time.sleep(2)
    return False


def submit_once():
    answer = call("attestation.start", {
        "device": DEVICE,
        "operation": "media_qualification",
        "profile": "sas-used-v1",
        "authorization": "maintenance-scope.json",
        "allow_wake": True})
    print("witness B: submission answer = %s" % json.dumps(answer))
    return (answer.get("result") or {}).get("job_id", "")


def wait_for_progress(job_id, minimum):
    deadline = time.time() + DEADLINE_SECONDS
    reported, covered, terminal = 0, 0, ""
    while time.time() < deadline:
        reported, covered = coverage_of(job_id)
        if max(reported, covered) >= minimum:
            break
        state_now = read_json(os.path.join(job_root(job_id), "job.json")).get(
            "state", "")
        if state_now in ("failed", "refused", "abandoned", "unresolved",
                         "completed", "cancelled"):
            terminal = state_now
            break
        time.sleep(0.5)
    return reported, covered, terminal


def main():
    if not wait_for_idle_workers():
        print("witness B: no active job unit quieted down; submitting anyway")
    time.sleep(4)
    job_id, early, reported, covered = "", "", 0, 0
    for attempt in range(1, ATTEMPT_LIMIT + 1):
        job_id = submit_once()
        if not job_id:
            job_id = ""
            time.sleep(SETTLE_SECONDS)
            continue
        print("witness B: job = %s (submission attempt %d)" % (job_id, attempt))
        reported, covered, early = wait_for_progress(job_id, PROGRESS_MINIMUM)
        if not early:
            break
        detail = read_json(os.path.join(job_root(job_id), "terminal.json"))
        codes = [entry.get("code") for entry in detail.get("reasons", [])]
        print("witness B: attempt %d reached %s before any progress (reasons "
              "%s); a refusal reads no sector, so a fresh submission is made "
              "after %d s" % (attempt, early, codes, SETTLE_SECONDS))
        job_id, early = "", ""
        time.sleep(SETTLE_SECONDS)
    if not job_id or early:
        print("witness B: no admitted progressing scan was obtained")
        print("witness B: RESULT = FAIL")
        return 1
    print("witness B: progress before the cancellation = %d reported, %d "
          "covered" % (reported, covered))
    cancelled = call("job.cancel", {"job_id": job_id})
    print("witness B: cancellation answer = %s" % json.dumps(cancelled))
    wait_terminal(job_id)
    job = read_json(os.path.join(job_root(job_id), "job.json"))
    receipt_path = os.path.join(job_root(job_id), "terminal.json")
    receipt = read_json(receipt_path)
    checkpoint = read_json(os.path.join(job_root(job_id), "checkpoint.json"))
    receipt_coverage = receipt.get("coverage", {})
    checkpoint_coverage = checkpoint.get("coverage", {})
    receipt_digest = digest_of(receipt_path)
    print("witness B: state = %s" % job.get("state"))
    print("witness B: state_reason = %s" % job.get("state_reason"))
    print("witness B: receipt_digest = %s" % receipt_digest)
    print("witness B: verdict = %s" % receipt.get("verdict"))
    print("witness B: service_disposition = %s" %
          receipt.get("service_disposition"))
    print("witness B: receipt_coverage = %s of %s complete=%s transfers=%s" % (
        receipt_coverage.get("bytes_read"),
        receipt_coverage.get("capacity_bytes"),
        receipt_coverage.get("complete"),
        receipt_coverage.get("transfers")))
    print("witness B: checkpoint_sequence = %s covered = %s complete = %s "
          "source = %s" % (checkpoint.get("sequence"),
                           checkpoint_coverage.get("covered_bytes"),
                           checkpoint_coverage.get("complete"),
                           checkpoint.get("coverage_source")))
    print("witness B: checkpoint_worker = %s" %
          json.dumps(checkpoint.get("worker", {})))
    print("witness B: reasons = %s" %
          [reason.get("code") for reason in receipt.get("reasons", [])])
    equal = (str(receipt_coverage.get("bytes_read")) ==
             str(checkpoint_coverage.get("covered_bytes")))
    print("witness B: checkpoint_equals_receipt = %s" % equal)
    # ---- restart conservation and no replay ----------------------------------
    for pid in service_pids():
        print("witness B: control-plane SIGTERM pid=%d" % pid)
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError:
            pass
    time.sleep(2)
    subprocess.run([START_SCRIPT], check=True)
    time.sleep(3)
    status = call("system.status")
    soundness = status.get("result") or {}
    after_state = read_json(
        os.path.join(job_root(job_id), "job.json")).get("state", "")
    after_receipt = digest_of(receipt_path)
    after_checkpoint = read_json(
        os.path.join(job_root(job_id), "checkpoint.json"))
    units = subprocess.run(["systemctl", "list-units", "--all", "--no-legend",
                            "ironkeeper-job-%s.service" % job_id],
                           capture_output=True, text=True).stdout.strip()
    print("witness B: after restart service status = %s, jobs = %s" % (
        soundness.get("status"), soundness.get("job_count")))
    print("witness B: after restart state = %s" % after_state)
    print("witness B: after restart receipt_digest = %s (unchanged=%s)" % (
        after_receipt, after_receipt == receipt_digest))
    print("witness B: after restart checkpoint_sequence = %s" %
          after_checkpoint.get("sequence"))
    print("witness B: job units after restart = %s" % (units or "none"))
    replay = bool(units) and " active " in units
    print("witness B: no replay = %s" % (not replay))
    ok = (job.get("state") == "cancelled" and
          receipt.get("verdict") == "CANCELLED" and equal and
          after_state == "cancelled" and after_receipt == receipt_digest and
          not replay)
    print("witness B: RESULT = %s" % ("PASS" if ok else "FAIL"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
