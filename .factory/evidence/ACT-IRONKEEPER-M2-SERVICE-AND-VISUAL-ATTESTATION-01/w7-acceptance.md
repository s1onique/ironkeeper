# W7 — Focused acceptance

ACT-IRONKEEPER-M2-SERVICE-AND-VISUAL-ATTESTATION-01
Observed: 2026-12-13 on `root@192.168.50.201`
Deployed artefact at the end of this work: source
`da2a33572cb635e36dfac91f82e0ffdc2253902e` plus the W7 fix below,
`/usr/local/bin/ironkeeper` sha256
`f3c6b6fd4b6f916020400a9078475906e4fcb7e4c1ccd3fc75d7c8cd5b05ca72`

| # | condition | outcome | evidence |
| --- | --- | --- | --- |
| AC01 | native production service starts | **met** | `systemctl is-active` → active, `is-enabled` → enabled; journal shows start, listener, source and "15 physical device(s) observed; no operation is started by the service" |
| AC02 | inventory over RPC and HTTP | **met** | `inventory.list` and `/api/v1/devices` both carry the same 15 devices (8 sas, 5 sata, 2 nvme) |
| AC03 | dashboard represents actual disks | **met as served content; visual check not performed** | GET / 200, one `</html>`, CSP present, zero `innerHTML`, six state classes, cards render wwn/serial/model/capacity/temperature/smart/usage/ownership/eligibility/operation from live data |
| AC04 | unauthorised caller cannot submit | **met, non-vacuously** | at 0600 `nobody` gets EACCES; with the socket widened to 0666 the in-service `SO_PEERCRED` check returns 1001 *before* any dispatch; mode restored |
| AC05 | missing maintenance authority ⇒ refusal | **met** | `attestation.prepare`/`start` refuse 1002 naming the mismatch ("covers the device 7:4, which is not the selected device 8:144") |
| AC06 | accepted job continues after client disconnection | **met** | the submitting client closes its socket as `attestation.start` returns; the job then advanced to a terminal state with no client attached (fixture instance), and the custody witness showed a worker continuing to own the job across service restarts |
| AC07 | native fixture worker produces actual monotonic byte progress | **NOT MET — disclosed** | see §2 |
| AC08 | HTTP and RPC stay responsive during the worker | **met** | measured during a live worker: RPC `system.status` 0.1–0.2 ms, HTTP `/api/v1/status` 516–531 ms |
| AC09 | cancellation preserves truthful coverage | **NOT MET for a running scan — disclosed** | see §2; the reachable half is met (a terminal job cannot be cancelled into a second outcome) |
| AC10 | worker failure cannot produce a positive attestation | **met** | worker SIGKILLed the instant it became visible → job `abandoned`, `attestation.report` refused 1002 "has published no terminal receipt" with the missing file named |
| AC11 | restart conserves history, no replay | **met** | dead worker ⇒ `abandoned`, live worker ⇒ `accepted` ("the worker is alive and has published no coverage yet"), nothing resumed, conflicting custody refused 1002 |
| AC12 | production executable carries no active fixture authority | **met** | deployed bytes contain 0 occurrences of the fixture root (the fixture build contains 1); the production inventory admitted 0 loop devices while one existed |
| AC13 | physical operation only through authorised service execution | **boundary met, positive half pending approval** | no `ironkeeper attest run` was invoked in this ACT; the socket is the only path that was tried; it refuses the physical candidate without device-specific authority; the worker is service-owned (`executable: /root/irk-svc/build/ironkeeper-fixture`, supervisor `ironkeeper-service`) |

## 1. How the fixture was reached at all

The service admits only devices the passive inventory classifies as physical, so
an invocation-owned loop fixture is invisible to it — which is the correct,
fail-closed answer, and was observed first: with `/dev/loop4` attached, the
production inventory listed **0** loop entries and both calls refused
("no physical device matches loop-fixture", "no physical device matches 7:0").

To exercise the worker machinery without touching a real disk, one narrow seam
was added to `observeInventory`:

```nim
when defined(ironkeeperTestSeams):
  const FixtureBackingRoot {.strdefine: "ironkeeperFixtureRoot".} = …

proc fixtureBackedLoop(device: DeviceRecord): bool =
  when defined(ironkeeperTestSeams):
    ... a loop device whose sysfs backing_file lies under that root
  else:
    discard device
    false
```

It is compiled only into a build given `-d:ironkeeperTestSeams`, it admits only
a loop device whose backing file lies under the fixture root, and a production
build compiles the body to `false`. The fixture ran as a **second instance** on
its own state directory (`/var/lib/ironkeeper-fixture`), socket
(`/run/ironkeeper-fixture/control.sock`) and port (9188), so the deployed
instance and its registry were never involved. Afterwards the loop was
detached, the image and the fixture state were removed, the fixture config was
deleted, and the operator's maintenance document was restored.

## 2. The two conditions that are not met, and why

**AC07 — monotonic byte progress.** The submission was accepted, the worker was
spawned and ran the real admission path, and the worker **refused** with a
truthful, durable receipt:

```
"stage": "ADMITTED", "verdict": "REFUSED",
"admission_decision": "indeterminate",
"coverage": {"bytes_read": 0, "capacity_bytes": 0, "complete": false, ...},
"reasons": [{"code": "guard_refused", ...}]
"media_qualification": {"decision": "indeterminate",
  "reasons": ["the media-qualification policy was not evaluated: the operation
   did not reach the boundary at which the verified descriptor and the
   admission reservation are held"]}
```

The reasons are the guard's own: the residual metadata of the subject has not
been probed because this build does not link libblkid (the open defect), the
mandatory ownership evidence is therefore incomplete, and **the identity
confidence of a loop device is unresolved**, so the guard has no authoritative
persistent identity to bind an attestation to.

That refusal is correct, and it is why AC07 is unmet rather than failed: a loop
device cannot pass an identity gate that exists to stop an attestation being
bound to the wrong device. Producing byte progress therefore requires a device
the guard admits — a real SAS disk with authoritative identity and observable
health — which is exactly what operator authority for the physical candidate
would unlock (W6). No fabricated progress was produced to satisfy the
condition, and no guard refusal was bypassed.

**AC09 — cancellation of a running scan.** The same gate means no operation
reaches the scanning stage, so there is no coverage to retain. The reachable
half was observed instead: a terminal job cannot be cancelled into a second
outcome (`job.cancel` → 1002 "already terminal; its receipt is immutable"), and
a killed worker leaves no receipt at all.

## 3. Defect found on the critical path and corrected

Every submission through the socket was refused before the guard ran:

```
terminal.json: {"error": "unknown attestation profile: sas-used",
                "service_disposition": "refused"}
```

The service defaulted the profile to the literal `"sas-used"`, while the
attestation vocabulary's own constant is `SasUsedProfile = "sas-used-v1"`. The
service and the worker therefore disagreed about a frozen field of the
manifest, and **the deployed production binary carried the same defect** — the
native operation path could admit nothing at all, physical or otherwise.

The default is now the imported constant rather than a hand-written string, so
the two cannot drift again. After the correction the worker reached the guard
and produced the REFUSED receipt quoted above; before it, the receipt carried
no admission decision at all. The deployed binary was rebuilt with the fix and
reinstalled (`f3c6b6fd…`), and the service restarted under systemd.

That correction is the substantive result of this acceptance item: without it,
the service's whole operation path was inert.

## 4. Terminal disposition

`IRONKEEPER_SERVICE_RUNNING_OPERATOR_AUTHORIZATION_PENDING`

The service is active and enabled, the dashboard represents the 15 real disks
with unavailable values shown as unavailable, the control socket answers every
method, the worker machinery is exercised and truthful, and the physical
candidate is refused **only** for want of a maintenance authority that covers
it. AC07 and AC09 remain outstanding and are named as outstanding; they are not
claimed.

## 5. Terminal account

**Source and executable.** Committed source `a84986b` on branch
`act/ironkeeper-device-ownership-safety-01` (containing `da2a335`, which is the
commit compiled into the running service, plus the W7 profile fix).
Deployed: `/usr/local/bin/ironkeeper`, sha256
`f3c6b6fd4b6f916020400a9078475906e4fcb7e4c1ccd3fc75d7c8cd5b05ca72`. The service
reports its own identity over RPC and HTTP.

**systemd.** `ironkeeper.service`: active, enabled. Hardening as reported by
`systemctl show`: NoNewPrivileges=yes, ProtectSystem=strict, ReadWritePaths
limited to the state directory, PrivateDevices=no (the safety authority must
see the real block devices), KillMode=mixed, TimeoutStopUSec=30s,
Restart=on-failure.

**Web.** Served on the host loopback only: `http://127.0.0.1:9187/`. From an
operator workstation:

```
ssh -N -L 9187:127.0.0.1:9187 root@192.168.50.201
# then open http://127.0.0.1:9187/
```

**Devices.** 15 physical disks: 8 SAS, 5 SATA, 2 NVMe. SMART is
`not_observed` for all of them by design (the passive inventory opens no
device), and the dashboard renders that as unavailable rather than healthy.

**Control socket.** `/run/ironkeeper/control.sock`, `srw-------`, root:root.

**RPC methods.** `system.status`, `inventory.list`, `device.inspect`,
`attestation.prepare`, `attestation.start`, `job.list`, `job.status`,
`job.cancel`, `attestation.report` — newline-delimited JSON-RPC 2.0 over
AF_UNIX, bounds: 64 KiB request, 24 connections, 15 s idle deadline.

**Operator authorisation procedure.** Write `/etc/ironkeeper/maintenance-scope.json`
covering exactly `subject_key: 8:144`, `registration: 18`,
`operations: ["media_qualification"]`, with `issued_at` not later than
`starts_at`, an expiry inside the authorised maintenance window, the named
operator and the wake decision. The service evaluates that document through
the incumbent authority boundary at submission time and again in the worker.
Then, as root on the host:

```
ironkeeper-socket rpc:  python3 rpc.py attestation.prepare '{"device":"naa.5000c50059ad07db","operation":"media_qualification","allow_wake":true}'
                        python3 rpc.py attestation.start   '{"device":"naa.5000c50059ad07db","operation":"media_qualification","allow_wake":true}'
```

(or the equivalent JSON-RPC on the socket). Acceptance means submission; the
guard's decision appears in `job.status` and in the terminal receipt.

**Job identity and progress.** No physical job was launched: the authority
installed on the host covers `7:4`, not the candidate `8:144`, and the service
refused both `attestation.prepare` and `attestation.start` with that reason.
The only jobs in the production registry are the two synthetic restart
witnesses, both `abandoned`.

**Commands.**

```
systemctl status ironkeeper
journalctl -u ironkeeper -f
python3 rpc.py job.list
python3 rpc.py job.cancel '{"job_id":"<id>"}'
python3 rpc.py attestation.report '{"job_id":"<id>"}'
```

**Remaining concrete blockers.**

1. A fresh operator maintenance authorisation covering `naa.5000c50059ad07db`
   (registration 18), including participation and wake approval — without it
   the guard must refuse, and it does.
2. AC07/AC09 remain outstanding for that reason: byte progress and
   cancellation of a live scan need a device the guard admits.
3. The native libblkid SIGSEGV remains an open qualification defect; it is
   also one of the reasons the fixture was refused admission.


