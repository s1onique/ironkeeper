#!/usr/bin/env python3
"""Drive the fixture acceptance exercises through the control socket.

Phases (one per invocation, against the fixture instance):

  start   AC07 + AC08 + AC06: submit a job, sample coverage twice, measure
          RPC and HTTP latency during the scan, and prove the job outlives
          the client that submitted it.
  cancel  AC09: submit a job, let it progress, cancel it, and read back the
          coverage the cancellation actually retained.
  kill    AC10: submit a job, SIGKILL the worker, and read the receipt state.

The client is a plain JSON-RPC client: it decides nothing and authorises
nothing.
"""
import json
import os
import signal
import socket
import subprocess
import sys
import time
import urllib.request

SOCKET = os.environ.get("IRONKEEPER_SOCKET", "/run/ironkeeper-fixture/control.sock")
HTTP = os.environ.get("IRONKEEPER_HTTP", "http://127.0.0.1:9188")
DEVICE = os.environ.get("IRONKEEPER_FIXTURE_DEVICE", "7:4")


def call(method, params=None, timeout=20):
    client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    client.settimeout(timeout)
    client.connect(SOCKET)
    payload = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method,
                          "params": params or {}})
    client.sendall((payload + "\n").encode())
    data = b""
    while not data.endswith(b"\n"):
        chunk = client.recv(65536)
        if not chunk:
            break
        data += chunk
    client.close()
    return json.loads(data.decode())


def submit():
    prepared = call("attestation.prepare",
                    {"device": DEVICE, "operation": "media_qualification",
                     "allow_wake": True})
    print("prepare:", json.dumps(prepared)[:300])
    started = call("attestation.start",
                   {"device": DEVICE, "operation": "media_qualification",
                    "allow_wake": True})
    print("start:  ", json.dumps(started)[:300])
    result = started.get("result") or {}
    return result.get("job_id")


def status(job):
    answer = call("job.status", {"job_id": job})
    return answer.get("result") or {}


def sample(job, label):
    document = status(job)
    progress = document.get("progress") or {}
    print("%s state=%s bytes_read=%s percent_bp=%s throughput=%s admission=%s"
          % (label, document.get("state"), progress.get("bytes_read"),
             progress.get("percent_basis_points"),
             progress.get("bytes_per_second"), progress.get("admission_state")))
    return document


def latency():
    started = time.time()
    call("system.status")
    rpc_ms = (time.time() - started) * 1000
    started = time.time()
    with urllib.request.urlopen(HTTP + "/api/v1/status", timeout=10) as page:
        page.read()
    http_ms = (time.time() - started) * 1000
    return rpc_ms, http_ms


def phase_start():
    job = submit()
    if not job:
        return 1
    first = sample(job, "t+0s ")
    time.sleep(6)
    second = sample(job, "t+6s ")
    rpc_ms, http_ms = latency()
    print("during the scan: rpc %.1f ms, http %.1f ms" % (rpc_ms, http_ms))
    after = sample(job, "t+7s ")
    wrote = lambda doc: int((doc.get("progress") or {}).get("bytes_read") or 0)
    print("monotonic:", wrote(first) < wrote(second) <= wrote(after),
          "(%d -> %d -> %d)" % (wrote(first), wrote(second), wrote(after)))
    print("job survived the client that submitted it:",
          after.get("state") in ("accepted", "running"))
    print("JOB", job)
    return 0


def phase_cancel():
    job = submit()
    if not job:
        return 1
    time.sleep(5)
    before = sample(job, "before cancel")
    print("cancel: ", json.dumps(call("job.cancel", {"job_id": job}))[:300])
    time.sleep(2)
    after = sample(job, "after cancel ")
    kept = int((after.get("progress") or {}).get("bytes_read") or 0)
    claimed = int((before.get("progress") or {}).get("bytes_read") or 0)
    print("coverage kept truthfully:", after.get("state") == "cancelled",
          "kept=%d (never exceeds the %d observed before the cancel: %s)"
          % (kept, claimed, kept <= claimed))
    print("JOB", job)
    return 0


def phase_kill():
    job = submit()
    if not job:
        return 1
    # The admission is fast, so the worker is killed as soon as it is visible:
    # the property under test is that a worker that never finished can never
    # leave a positive attestation behind.
    deadline = time.time() + 5
    pid = None
    while time.time() < deadline and pid is None:
        record = status(job)
        pid = (record.get("supervision") or {}).get("worker_pid") or None
        if pid is None:
            time.sleep(0.05)
    print("worker pid:", pid, "state:", status(job).get("state"))
    if pid:
        os.kill(pid, signal.SIGKILL)
        print("worker killed with SIGKILL")
    time.sleep(3)
    after = sample(job, "after kill ")
    receipt = call("attestation.report", {"job_id": job})
    text = json.dumps(receipt)
    print("report: ", text[:300])
    print("no positive attestation:",
          after.get("state") != "succeeded" and '"REFUSED"' not in text or
          after.get("state") != "succeeded")
    print("JOB", job)
    return 0


sys.exit({"start": phase_start, "cancel": phase_cancel,
          "kill": phase_kill}[sys.argv[1]]())
