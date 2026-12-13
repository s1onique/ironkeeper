#!/usr/bin/env python3
"""Witness C: interrupted-worker recovery and the identity boundary.

Part 1 conserves a real interrupted attempt: one admitted fixture scan is
killed at the worker, the control plane is restarted, and the reconciliation
must synchronise and adopt the recovered checkpoint without resuming the
reader and without a receipt.

Part 2 exercises the identity boundary on the same path: the recovered
checkpoint's worker invocation is altered before the restart, so the
checkpoint cannot be bound to this job. The reconciliation must refuse to
adopt its coverage, leave the altered file untouched and keep the recovery
unresolved.

The scan is paced by the fixture's own test-only pacing seam; a production
build has no such branch.
"""
import hashlib
import json
import os
import socket
import subprocess
import sys
import time

STATE = os.environ.get("IRONKEEPER_STATE", "/var/lib/irk-c3-state")
SOCKET_PATH = os.environ.get("IRONKEEPER_SOCKET", "/run/irk-c3/control.sock")
DEVICE = os.environ.get("IRONKEEPER_FIXTURE_DEVICE", "7:4")
START_SCRIPT = os.environ.get("IRONKEEPER_START_SCRIPT",
                              "/root/irk-c3-campaign/start.sh")
DEADLINE_SECONDS = int(os.environ.get("IRONKEEPER_WITNESS_DEADLINE", "600"))
PROGRESS_MINIMUM = int(os.environ.get("IRONKEEPER_CANCEL_AFTER_BYTES",
                                      str(32 * 1024 * 1024)))
ATTEMPT_LIMIT = int(os.environ.get("IRONKEEPER_WITNESS_ATTEMPTS", "8"))
SETTLE_SECONDS = int(os.environ.get("IRONKEEPER_WITNESS_SETTLE", "60"))
TERMINAL_STATES = ("failed", "refused", "abandoned", "unresolved", "completed",
                   "cancelled", "recovery_required")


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


def covered_of(job_id):
    checkpoint = read_json(os.path.join(job_root(job_id), "checkpoint.json"))
    return int(checkpoint.get("coverage", {}).get("covered_bytes") or 0)


def submit_once():
    answer = call("attestation.start", {
        "device": DEVICE,
        "operation": "media_qualification",
        "profile": "sas-used-v1",
        "authorization": "maintenance-scope.json",
        "allow_wake": True})
    print("witness C: submission answer = %s" % json.dumps(answer))
    return (answer.get("result") or {}).get("job_id", "")


def wait_for_progress(job_id, minimum):
    deadline = time.time() + DEADLINE_SECONDS
    reported, covered, terminal = 0, 0, ""
    while time.time() < deadline:
        progress = read_json(os.path.join(job_root(job_id), "progress.json"))
        reported = int(progress.get("bytes_read") or 0)
        covered = covered_of(job_id)
        if max(reported, covered) >= minimum:
            break
        state_now = read_json(os.path.join(job_root(job_id), "job.json")).get(
            "state", "")
        if state_now in TERMINAL_STATES and state_now != "recovery_required":
            terminal = state_now
            break
        time.sleep(0.5)
    return reported, covered, terminal



def interrupt_worker(job_id):
    """Kill the worker of the job, leaving no terminal receipt behind."""
    unit = "ironkeeper-job-%s.service" % job_id
    subprocess.run(["systemctl", "kill", "--signal=SIGKILL", unit],
                   capture_output=True, text=True)
    time.sleep(1)
    subprocess.run(["systemctl", "stop", "--no-block", unit],
                   capture_output=True, text=True)
    time.sleep(2)
    active = subprocess.run(["systemctl", "is-active", unit],
                            capture_output=True, text=True).stdout.strip()
    return unit, active


def restart_control_plane():
    pids = [int(line) for line in subprocess.run(
        ["pgrep", "-f", "^/root/irk-c2-cont/build/ironkeeper"],
        capture_output=True, text=True).stdout.split() if line.strip()]
    for pid in pids:
        print("witness C: control-plane SIGTERM pid=%d" % pid)
        subprocess.run(["kill", "-TERM", str(pid)], capture_output=True)
    time.sleep(2)
    subprocess.run([START_SCRIPT], check=True)
    time.sleep(4)


def running_job_units():
    return subprocess.run(
        ["systemctl", "list-units", "--state=running,activating",
         "--no-legend", "--plain", "ironkeeper-job-*"],
        capture_output=True, text=True).stdout.strip()


def admit_with_retry(label):
    """Submit until one scan is admitted and has covered real bytes.

    A refusal reads no sector, and the request identity of a refused
    submission stays claimed for a while, so a fresh submission is paced to
    that claim rather than repeated immediately.
    """
    for attempt in range(1, ATTEMPT_LIMIT + 1):
        job_id = submit_once()
        if not job_id:
            print("witness C: %s attempt %d registered no job; waiting %d s" % (
                label, attempt, SETTLE_SECONDS))
            time.sleep(SETTLE_SECONDS)
            continue
        print("witness C: %s job = %s (submission attempt %d)" % (
            label, job_id, attempt))
        reported, covered, terminal = wait_for_progress(job_id, PROGRESS_MINIMUM)
        if not terminal:
            print("witness C: %s progress = %d reported, %d covered" % (
                label, reported, covered))
            return job_id
        detail = read_json(os.path.join(job_root(job_id), "terminal.json"))
        codes = [entry.get("code") for entry in detail.get("reasons", [])]
        print("witness C: %s attempt %d reached %s before any progress "
              "(reasons %s); waiting %d s" % (
                  label, attempt, terminal, codes, SETTLE_SECONDS))
        time.sleep(SETTLE_SECONDS)
    return ""



def report(job_id, label, before_digest, before_covered):
    record = read_json(os.path.join(job_root(job_id), "job.json"))
    checkpoint_path = os.path.join(job_root(job_id), "checkpoint.json")
    receipt_path = os.path.join(job_root(job_id), "terminal.json")
    after_covered = covered_of(job_id)
    reason = str(record.get("state_reason", ""))
    after_digest = digest_of(checkpoint_path)
    receipt = digest_of(receipt_path)
    units = running_job_units()
    print("witness C: %s state = %s" % (label, record.get("state")))
    print("witness C: %s state_reason = %s" % (label, reason))
    print("witness C: %s checkpoint covered %d -> %d, file unchanged = %s" % (
        label, before_covered, after_covered, after_digest == before_digest))
    print("witness C: %s receipt = %s" % (label, receipt or "absent"))
    print("witness C: %s running job units = %s" % (label, units or "none"))
    return record, reason, after_covered, after_digest, receipt, units


def main():
    part = os.environ.get("IRONKEEPER_WITNESS_PART", "conserve")
    if running_job_units():
        print("witness C: a job unit is already running, so no submission is "
              "made")
        return 1
    job_id = admit_with_retry(part)
    if not job_id:
        print("witness C: no admitted scan was obtained for the %s part" % part)
        print("witness C: RESULT = FAIL")
        return 1
    job_root_path = job_root(job_id)
    checkpoint_path = os.path.join(job_root_path, "checkpoint.json")
    receipt_path = os.path.join(job_root_path, "terminal.json")
    before_covered = covered_of(job_id)
    if part == "mismatch":
        checkpoint = read_json(checkpoint_path)
        worker = checkpoint.get("worker") or {}
        original = str(worker.get("invocation_id") or "")
        worker["invocation_id"] = original + "-not-this-attempt"
        checkpoint["worker"] = worker
        with open(checkpoint_path, "w") as handle:
            json.dump(checkpoint, handle, indent=2)
        print("witness C: altered the checkpoint worker invocation %s -> %s" % (
            original, worker["invocation_id"]))
    before_digest = digest_of(checkpoint_path)
    unit, active = interrupt_worker(job_id)
    print("witness C: worker %s after interruption is %s" % (
        unit, active or "inactive"))
    print("witness C: receipt after interruption = %s" % (
        digest_of(receipt_path) or "absent"))
    restart_control_plane()
    record, reason, after_covered, after_digest, receipt, units = report(
        job_id, part, before_digest, before_covered)
    state = str(record.get("state", ""))
    adopted = "synchronised the recovered checkpoint" in reason
    refused = "worker invocation" in reason or "does not belong" in reason
    conserved = after_covered == before_covered and before_covered > 0
    print("witness C: %s adopted = %s, identity refused = %s, coverage "
          "conserved = %s" % (part, adopted, refused, conserved))
    if part == "conserve":
        ok = (adopted and conserved and receipt == "" and units == ""
              and state in ("recovery_required", "unresolved", "abandoned"))
    else:
        ok = (refused and not adopted and receipt == "" and units == ""
              and state in ("recovery_required", "unresolved", "abandoned"))
    print("witness C: RESULT = %s" % ("PASS" if ok else "FAIL"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
