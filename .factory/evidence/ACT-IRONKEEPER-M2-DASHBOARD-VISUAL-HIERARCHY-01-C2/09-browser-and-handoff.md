# C2 - W8: browser disposition and operator handoff

BROWSER_ACCEPTANCE=PENDING_OPERATOR

No browser was exercised. No screenshot was taken or fabricated, no browser
tooling was installed, and no B01-B24 observation is claimed. A JavaScriptCore
or DOM-shim result is not a browser observation and none is offered.

## Comparison URLs as they actually stand

```text
http://127.0.0.1:19187/   -> incumbent comparison instance, sha 4b15eea8..., UNCHANGED
http://127.0.0.1:19188/   -> incumbent successor,            sha 0a81b159..., UNCHANGED
```

Both still answer. Both are, however, unconfined root services on loopback (see
02-isolation.md). The operator is told this plainly: they are not isolated, and
the ACT's own condition for keeping an unconfined non-production root service
exposed is not satisfied by a listening-scope argument.

## SSH forwarding (unchanged from the ACT)

```sh
ssh -N -o ExitOnForwardFailure=yes   -L 19187:127.0.0.1:19187   -L 19188:127.0.0.1:19188   root@192.168.50.201
```

## Stop procedure

Neither preview is a systemd unit, so there is no `systemctl stop` that names
them. Stopping one requires reconciling the executable and start identity first:

```sh
# identify, then stop the exact process - never a bare historical pid
readlink /proc/<pid>/exe            # must be /root/ironkeeper-staging/9d86f0c.../ironkeeper
sha256sum /proc/<pid>/exe           # must be 0a81b159... for 19188
kill <pid>
```

A pid taken from this document is not authority; it must be reconciled at the
time of use. Production (`ironkeeper.service`, 9187) must never be signalled.

## Why no successor was served

A replacement on 19188 would have meant exposing a second unconfined root
service, which the ACT forbids as a substitute for enforced isolation. The
correct order is isolation first (W1), then serving (W7). W1 was blocked, so
serving was not attempted.
