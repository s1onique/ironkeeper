#!/usr/bin/env python3
"""Witness A: one admitted fixture scan through the Unix socket.

Submits one `media_qualification` of the loop fixture (7:4) to the corrected
control plane, waits for the terminal disposition, and prints what the
authoritative documents say: the service state, the immutable receipt's verdict
and coverage, the terminal checkpoint's coverage and its publication record.

The client authorises nothing. Admission is decided by the worker.
"""
import hashlib
import json
import os
import socket
import sys
import time

STATE = os.environ.get("IRONKEEPER_STATE", "/var/lib/irk-c3-state")
SOCKET_PATH = os.environ.get("IRONKEEPER_SOCKET", "/run/irk-c3/control.sock")
DEVICE = os.environ.get("IRONKEEPER_FIXTURE_DEVICE", "7:4")
DEADLINE_SECONDS = int(os.environ.get("IRONKEEPER_WITNESS_DEADLINE", "900"))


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


def job_document(job_id):
    path = os.path.join(STATE, "jobs", job_id, "job.json")
    try:
        with open(path) as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return {}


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


def submit():
    answer = call("attestation.start", {
        "device": DEVICE,
        "operation": "media_qualification",
        "profile": "sas-used-v1",
        "authorization": "maintenance-scope.json",
        "allow_wake": True})
    result = answer.get("result") or {}
    return answer, result.get("job_id", "")


def wait_terminal(job_id):
    deadline = time.time() + DEADLINE_SECONDS
    last = ""
    while time.time() < deadline:
        state = job_document(job_id).get("state", "")
        if state and state != last:
            print("witness A: observed state %s at %s" % (state, time.strftime(
                "%Y-%m-%dT%H:%M:%SZ", time.gmtime())), flush=True)
            last = state
        if state in ("completed", "failed", "cancelled", "refused",
                     "abandoned", "unresolved"):
            return state
        time.sleep(1)
    return last


def main():
    answer, job_id = submit()
    print("witness A: submission answer = %s" % json.dumps(answer))
    if not job_id:
        return 1
    print("witness A: job = %s" % job_id)
    wait_terminal(job_id)
    job = job_document(job_id)
    root = os.path.join(STATE, "jobs", job_id)
    receipt_path = os.path.join(root, "terminal.json")
    receipt = read_json(receipt_path)
    checkpoint = read_json(os.path.join(root, "checkpoint.json"))
    coverage = receipt.get("coverage", {})
    checkpoint_coverage = checkpoint.get("coverage", {})
    print("witness A: state = %s" % job.get("state"))
    print("witness A: state_reason = %s" % job.get("state_reason"))
    print("witness A: receipt_digest = %s" % digest_of(receipt_path))
    print("witness A: verdict = %s" % receipt.get("verdict"))
    print("witness A: service_disposition = %s" %
          receipt.get("service_disposition"))
    print("witness A: receipt_coverage = %s of %s complete=%s transfers=%s "
          "direct_io=%s" % (coverage.get("bytes_read"),
                            coverage.get("capacity_bytes"),
                            coverage.get("complete"),
                            coverage.get("transfers"),
                            coverage.get("direct_io")))
    print("witness A: checkpoint_publication = %s" %
          json.dumps(receipt.get("checkpoint_publication", {})))
    print("witness A: checkpoint_sequence = %s covered = %s complete = %s "
          "source = %s" % (checkpoint.get("sequence"),
                           checkpoint_coverage.get("covered_bytes"),
                           checkpoint_coverage.get("complete"),
                           checkpoint.get("coverage_source")))
    print("witness A: checkpoint_worker = %s" %
          json.dumps(checkpoint.get("worker", {})))
    print("witness A: reasons = %s" %
          [reason.get("code") for reason in receipt.get("reasons", [])])
    print("witness A: media_qualification = %s" %
          json.dumps(receipt.get("media_qualification", {}))[:400])
    print("witness A: storage_admission = %s" %
          json.dumps(receipt.get("storage_admission", {}))[:200])
    equal = (str(coverage.get("bytes_read")) ==
             str(checkpoint_coverage.get("covered_bytes")))
    print("witness A: checkpoint_equals_receipt = %s" % equal)
    return 0 if job.get("state") == "completed" and equal else 1


if __name__ == "__main__":
    sys.exit(main())
