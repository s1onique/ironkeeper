#!/usr/bin/env python3
"""Write a synthetic job whose worker identity names a *live* process.

The purpose is to witness the other half of restart recovery: a job whose
worker still exists (pid + the kernel start time of that process) must be
classified `unresolved`, not `abandoned`, because its custody is not
resolved. The pid alone would be ambiguous -- a reused pid must not be
mistaken for the worker -- so the start ticks are taken from
/proc/<pid>/stat, exactly as the service reads them.

The sleeper is deliberately orphaned when this script exits so that it
survives independently of the script and of the service restart.
"""
import json
import os
import subprocess

STATE = "/var/lib/ironkeeper/jobs"
JOB = "job-20260101T000000Z-9002"

sleeper = subprocess.Popen(["sleep", "600"])
with open("/proc/%d/stat" % sleeper.pid) as handle:
    fields = handle.read().rsplit(")", 1)[1].split()
start_ticks = fields[19]

root = os.path.join(STATE, JOB)
os.makedirs(root, exist_ok=True)
document = {
    "schema_version": 1,
    "job_id": JOB,
    "state": "accepted",
    "state_reason": "synthetic custody witness: the worker named here is still alive",
    "operator": "uid:0 pid:1",
    "device": {
        "key": "8:144",
        "wwn": "naa.5000c50059ad07db",
        "serial": "6XS362L10000B2399EB6",
        "model": "ST9900805SS",
        "registration": "18",
        "capacity_bytes": "900185481216",
    },
    "operation": "media_qualification",
    "policy_version": "irk-media-qualification-policy-1",
    "profile": "sas-used",
    "authority": {
        "path": "maintenance-scope.json",
        "digest": "",
        "operator": "lab",
        "expires_at": "",
    },
    "allow_wake": True,
    "source": {"version": "0.1.0-dev", "commit": "witness"},
    "executable": {"path": "", "digest": ""},
    "supervision": {
        "service_pid": 1,
        "worker_pid": sleeper.pid,
        "worker_start_ticks": start_ticks,
        "supervisor": "ironkeeper-service",
    },
    "created_at": "2026-01-01T00:00:00Z",
    "updated_at": "2026-01-01T00:00:00Z",
    "terminal_at": "",
    "progress": {"bytes_read": ""},
}
with open(os.path.join(root, "job.json"), "w") as handle:
    json.dump(document, handle, indent=2)
    handle.write("\n")

with open("/tmp/irk-custody-pid", "w") as handle:
    handle.write(str(sleeper.pid))

print("wrote %s naming live worker pid %d (start ticks %s)"
      % (JOB, sleeper.pid, start_ticks))
