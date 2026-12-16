#!/usr/bin/env python3
"""Containment assertion shared by the live qualification harnesses.

Every harness that writes a fixture or restarts a unit must first establish that
the target is the authorized isolated candidate. A run aimed at the production
unit, at a production state root, or at a directory whose ownership it cannot
establish would mutate evidence the campaign has no authority over, so the
target is verified first and the harness refuses before touching anything.

Usage:
    candidate_containment.py --ssh root@host --service irk-c2-final \
        --state /var/lib/irk-c2-final/state [--port 19188]

Exit status: 0 the target is the contained candidate; 1 it is not, with every
reason printed. Nothing is mutated by this script.
"""

import argparse
import subprocess
import sys

REQUIRED_UNIT_PROPERTIES = (("PrivateDevices", "yes"),
                            ("DevicePolicy", "closed"),
                            ("NoNewPrivileges", "yes"),
                            ("ProtectSystem", "strict"))
PRODUCTION_STATE_MARKERS = ("/var/lib/ironkeeper", "/run/ironkeeper",
                            "/etc/ironkeeper", "/var/lib/irk-c2-final/../ironkeeper")


def ssh(host, command):
    return subprocess.run(["ssh", "-F", "/dev/null", "-o", "BatchMode=yes",
                           "-o", "StrictHostKeyChecking=no", host, command],
                          capture_output=True, text=True)


def observe(host, command):
    """(ok, stdout): whether the observation was acquired at all."""
    result = ssh(host, command)
    if result.returncode != 0:
        return False, ""
    return True, result.stdout


def unit_property(host, service, prop):
    ok, out = observe(host, "systemctl show %s -p %s --value --no-pager"
                      % (service, prop))
    return ok, (out.strip() if ok else "")


def problems(host, service, state, port):
    """Every reason this target is not the authorized isolated candidate."""
    found = []
    ok, user = unit_property(host, service, "User")
    if not ok or user in ("", "root"):
        found.append("the unit does not run as an unprivileged identity (%r)"
                     % user)
    for prop, expected in REQUIRED_UNIT_PROPERTIES:
        ok, value = unit_property(host, service, prop)
        if not ok or value != expected:
            found.append("%s=%r, expected %r" % (prop, value, expected))
    ok, fragment = unit_property(host, service, "FragmentPath")
    if not ok or fragment != "/etc/systemd/system/%s.service" % service:
        found.append("the unit fragment is %r, expected the candidate's own"
                     % fragment)
    ok, resolved = observe(host, "readlink -f %s" % state)
    resolved = resolved.strip()
    if not ok or not resolved:
        found.append("the state root was not resolvable")
    elif resolved in PRODUCTION_STATE_MARKERS or "ironkeeper" in resolved:
        found.append("the state root %s is a production path" % resolved)
    elif not resolved.startswith("/var/lib/irk-"):
        found.append("the state root %s is not a candidate-owned path" % resolved)
    # The format is quoted: the command reaches a remote shell as one string,
    # and an unquoted format is word-split so the mode becomes a pathname.
    ok, stat_line = observe(host, "stat -c '%U %a' " + state)
    if not ok or not stat_line.strip():
        found.append("fixture ownership was not observable")
    else:
        fields = stat_line.split()
        if len(fields) != 2:
            found.append("fixture ownership was not parsable (%r)" % stat_line)
        else:
            owner, mode = fields
            if owner in ("", "UNKNOWN"):
                found.append("the fixture directory has no established owner")
            if mode[-1:] in ("2", "3", "6", "7"):
                found.append("the fixture directory is world-writable (mode %s)"
                             % mode)
    ok, listening = observe(host, "ss -lntp 2>/dev/null | grep -c ' 127.0.0.1:%d '"
                            % port)
    if not ok or listening.strip() in ("", "0"):
        found.append("nothing listens on 127.0.0.1:%d" % port)
    ok, exec_start = unit_property(host, service, "ExecStart")
    if not ok or not exec_start or service not in exec_start:
        found.append("the unit's executable identity was not observable")
    return found


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ssh", default="root@192.168.50.201")
    parser.add_argument("--service", default="irk-c2-final")
    parser.add_argument("--state", default="/var/lib/irk-c2-final/state")
    parser.add_argument("--port", type=int, default=19188)
    arguments = parser.parse_args()
    found = problems(arguments.ssh, arguments.service, arguments.state,
                     arguments.port)
    if found:
        for reason in found:
            print("CONTAINMENT REFUSED %s" % reason)
        return 1
    print("CONTAINMENT ADMITTED service=%s state=%s port=%d"
          % (arguments.service, arguments.state, arguments.port))
    return 0


if __name__ == "__main__":
    sys.exit(main())
