# W2 — The Unix-socket control plane

ACT-IRONKEEPER-M2-SERVICE-AND-VISUAL-ATTESTATION-01
Observed: 2026-12-13 on `root@192.168.50.201`, service executable
`ac7ecf6e2f64555f67f7c366e66f9fdeedb1e2ed3f2cc25d02e24b459a18cf48`

## 1. The endpoint

```
$ ls -l /run/ironkeeper/control.sock
srw------- 1 root root 0 Dec 13 14:14 /run/ironkeeper/control.sock
```

AF_UNIX / SOCK_STREAM, mode `0600`, owned by the service account. The file is
created by the service before the first request can be accepted; the mode is
set immediately after `bind` and before `listen`, so there is no window in
which a foreign process could connect.

## 2. Framing and the closed vocabulary

Newline-delimited JSON-RPC 2.0, one request per line, one response per line.
Two requests written on a single connection produced two responses
(92 lines of pretty-printed JSON, two `"id"` keys).

The vocabulary is closed and implemented in `rpc.nim`:

`system.status`, `inventory.list`, `device.inspect`, `attestation.prepare`,
`attestation.start`, `job.list`, `job.status`, `job.cancel`,
`attestation.report`.

Every method was exercised against the running service. There is no method
that runs a command, names an executable, or reads a caller-chosen path: the
caller names a device (stable identity), an operation from the closed set and
a profile; the maintenance document is located by configuration, and the
worker is the service's own executable.

## 3. Observed answers

| request | observed answer |
| --- | --- |
| `system.status` | `status: "running"`, `device_count: 15`, executable digest, source identity |
| `inventory.list` | 15 devices with identity, protocol, capacity, registration, SMART availability |
| `device.inspect` `naa.5000c50059ad07db` | kernel `sdj`, serial `6XS362L10000B2399EB6`, `ST9900805SS`, `sas`, `900185481216`, registration `18`, `identity_confidence: authoritative`, `usage.state: no_mount_observed`, `smart.health: not_observed` with the reason that the passive inventory opens no device |
| `attestation.prepare` | refused `1002`: "the maintenance authority covers the device 7:3, which is not the selected device 8:144" |
| `attestation.start` | refused `1002` for the same reason — the device is not the one the authority covers |
| `job.list` | the registry, including the `abandoned` recovery witness |
| `job.status` unknown id | `1003`: "no job … is registered" |
| `job.cancel` terminal job | `1002`: "already terminal; its receipt is immutable" |
| `attestation.report` job without receipt | `1002`: "has published no terminal receipt", with the missing file named |

Two of these are the W2 safety properties read directly: a job that has no
receipt reports **absent**, not empty-success, and a terminal job cannot be
cancelled into a second outcome.

## 4. Refusals are explicit and bounded

```
malformed JSON          → -32700 "the request is not valid JSON"
unknown method          → -32601 "the method no.such.method is not in the vocabulary of this service"
70 KiB request          → -32700, the connection refused the request and was closed
idle 17 s               → -32600 "the request deadline expired"  (deadline 15 s)
socket after that       → still serving `system.status`
```

Bounds in force (`state.nim`): `MaxConnections = 24`, `MaxRequestBytes = 64 *
1024`, `DefaultRequestDeadlineSeconds = 15`.

## 5. Peer authority (AC04), established non-vacuously

The caller's authority is the kernel's own account of the peer (`SO_PEERCRED`),
not a field the caller supplies. Two independent layers were observed:

```
socket mode 0600, caller `nobody`   → PermissionError: [Errno 13] Permission denied
socket widened to 0666, same caller → {"code": 1001, "message": "the caller is not authorised to use the control socket"}
socket restored to 0600            → srw------- root root
```

The second line is the non-vacuity demonstration: the filesystem mode was
deliberately opened to prove the **in-service** credential check refuses a
non-root peer on its own, then restored. A caller that cannot present
credentials the kernel will vouch for is refused before any method dispatch,
so it cannot reach `attestation.start` at all.

## 6. Defects found by these probes and corrected

* **The request deadline could never fire.** `lastActivity` was refreshed on
  every wake-up, including an `EAGAIN` read that produced no byte, so an idle
  peer held a descriptor for ever. Activity is now advanced only when a read
  actually produced bytes; the deadline was then observed firing at 17 s.
* **A large request was drained 4 KiB per tick.** A 70 KiB request took more
  than the client's patience because the connection machine read once per
  500 ms pass. Reads now drain in a bounded number of rounds per pass, so the
  oversized request is refused in about one tick instead of ~17 passes.

Before the fix, both probes timed out at the client with no answer; after it,
both are answered explicitly. That is the regression witness for these two
corrections.

## 7. Not established here

Nothing in this document is evidence that an operation was *admitted*: every
`attestation.*` call was refused, which is the correct answer for the
authority that is currently installed (it covers `7:3`, the predecessor's loop
fixture). Buying a fresh authority is W6.
