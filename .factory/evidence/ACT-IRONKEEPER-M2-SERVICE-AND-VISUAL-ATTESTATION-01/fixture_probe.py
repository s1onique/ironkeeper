#!/usr/bin/env python3
"""Prepare an invocation-owned loop fixture and a fixture authority for it.

The point of the probe is *admission*, not scanning: it establishes whether an
invocation-owned fixture can enter the service's physical path at all. The
authority document written here covers only the loop device created here, is
backed up and restored by the caller, and confers nothing on any real disk.

  fixture_probe.py setup    create the file, attach the loop, write authority
  fixture_probe.py teardown detach the loop, restore the previous authority
"""
import json
import os
import shutil
import subprocess
import sys

IMAGE = "/var/lib/ironkeeper-fixture/fixture.img"
AUTHORITY = "/etc/ironkeeper/maintenance-scope.json"
BACKUP = "/etc/ironkeeper/maintenance-scope.json.w7-backup"
LOOP = "/tmp/irk-w7-loop"


def setup():
    if shutil.which("losetup") is None:
        print("losetup is not available")
        return 1
    os.makedirs(os.path.dirname(IMAGE), exist_ok=True)
    size = os.environ.get("FIXTURE_SIZE", "8G")
    with open(IMAGE, "wb") as handle:
        handle.truncate(0)
    subprocess.check_call(["truncate", "-s", size, IMAGE])
    name = subprocess.check_output(
        ["losetup", "--find", "--show", IMAGE]).decode().strip()
    with open(LOOP, "w") as handle:
        handle.write(name)
    kernel = os.path.basename(name)
    with open("/sys/block/%s/dev" % kernel) as handle:
        key = handle.read().strip()
    with open("/sys/block/%s/diskseq" % kernel) as handle:
        diskseq = handle.read().strip()
    if not os.path.exists(BACKUP):
        shutil.copy2(AUTHORITY, BACKUP)
    document = {
        "schema_version": "2",
        "subject_key": key,
        "registration": diskseq,
        "operations": ["media_qualification"],
        "policy_version": "irk-media-qualification-policy-1",
        "exclusion_mechanism": "kernel-exclusive-claim",
        "issued_at": subprocess.check_output(
            ["date", "-u", "-d", "-2 minutes",
             "+%Y-%m-%dT%H:%M:%SZ"]).decode().strip(),
        "starts_at": subprocess.check_output(
            ["date", "-u", "-d", "-1 minute",
             "+%Y-%m-%dT%H:%M:%SZ"]).decode().strip(),
        "expires_at": subprocess.check_output(
            ["date", "-u", "-d", "+2 hours",
             "+%Y-%m-%dT%H:%M:%SZ"]).decode().strip(),
        "operator": "act-m2-service-w7-fixture",
        "reason": "invocation-owned 8 MiB loop fixture: admission probe only, "
                  "no physical media is touched",
    }
    with open(AUTHORITY, "w") as handle:
        json.dump(document, handle)
        handle.write("\n")
    print("fixture %s key %s diskseq %s" % (name, key, diskseq))
    return 0


def teardown():
    if os.path.exists(LOOP):
        with open(LOOP) as handle:
            name = handle.read().strip()
        subprocess.call(["losetup", "-d", name])
        os.remove(LOOP)
    if os.path.exists(BACKUP):
        shutil.copy2(BACKUP, AUTHORITY)
        os.remove(BACKUP)
    if os.path.exists(IMAGE):
        os.remove(IMAGE)
    print("fixture removed, previous authority restored")
    return 0


sys.exit(setup() if sys.argv[1:2] == ["setup"] else teardown())
