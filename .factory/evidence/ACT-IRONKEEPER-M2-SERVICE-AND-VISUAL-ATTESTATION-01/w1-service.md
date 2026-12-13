# W1 — The persistent native service

ACT-IRONKEEPER-M2-SERVICE-AND-VISUAL-ATTESTATION-01
Observed: 2026-12-13 on `root@192.168.50.201` (Linux `7.0.2-6-pve`, Nim 2.2.4)
Source subject of the service code: `14dce50d0c1def74bd17a3cbc822d30067e6932c`
(the build below is a later working tree; the committed identity is recorded in
`w5-deployment.md`)

## 1. What the service is

`ironkeeper serve --config <path>` runs one process that owns:

* the passive inventory of the host's physical block devices;
* the persistent job registry under `/var/lib/ironkeeper/jobs/`;
* the supervision of the worker subprocesses that execute a storage
  operation;
* the AF_UNIX control socket (`/run/ironkeeper/control.sock`, mode `0600`);
* the read-only dashboard on `127.0.0.1:9187`.

Modules (each under the module-size rule; no god object, no utility dump):

```
src/ironkeeper/service/atomic.nim       atomic publication, bounded strict reads
src/ironkeeper/service/jobs.nim         job record, progress, immutable receipt
src/ironkeeper/service/inventory.nim    passive device observation
src/ironkeeper/service/state.nim        the observations the surfaces read
src/ironkeeper/service/net.nim          sockets, poll, peer credentials
src/ironkeeper/service/workers.nim      worker identity, spawn, signal, reap
src/ironkeeper/service/operations.nim   prepare, start, cancel, recovery
src/ironkeeper/service/rpc.nim          the closed JSON-RPC vocabulary
src/ironkeeper/service/control.nim      control-socket connection machine
src/ironkeeper/service/http.nim         dashboard connection machine
src/ironkeeper/service/dashboard.nim    the embedded page
src/ironkeeper/service/daemon.nim       configuration, listeners, the loop
src/ironkeeper/service/worker.nim       the worker entry point
```

## 2. Concurrency and the two surfaces

One non-blocking `poll()` loop owns both listeners and every connection; the
inventory refresh and the worker reconciliation run on the same thread as
bounded periodic work. **No storage work runs in the loop**: an operation is
executed by a worker subprocess, which is why the dashboard and the control
socket stay answerable while a scan runs.

## 3. Observed startup (no operation, no device opened)

```
ironkeeper: listening on unix /run/ironkeeper/control.sock and tcp 127.0.0.1:9187
ironkeeper: source unknown (0.1.0-dev, production), executable ed779c49…
ironkeeper: 15 physical device(s) observed; no operation is started by the service
```

`srw------- 1 root root 0 Dec 13 14:13 /run/ironkeeper/control.sock`
— root-owned, mode `0600`, set before the first connection can be accepted.

`GET /api/v1/status` reported `"status": "running"`, `"device_count": 15`,
`"job_count": 0`, `"active_job_count": 0`, and the same executable digest the
process reported in its own log.

## 4. Restart recovery is truthful (focused witness)

A synthetic registry entry `job-20260101T000000Z-9001` was written in state
`accepted` with a worker pid that does not exist (`999999`) and no terminal
receipt, and the service was restarted. `job.list` then reported:

```
"state": "abandoned",
"state_reason": "no worker of this job remains and no terminal receipt was
  published: the worker process no longer exists; the job is not a completion
  and is not resumed",
"terminal": {"published": false, "reason": "…/terminal.json does not exist"}
```

Three properties are visible in one record: the job was **not** turned into a
completion, it was **not** restarted, and the absent receipt is stated as
absent rather than rendered as an empty success. The witness input is
`recovery-witness-job.json` in this bundle.

A worker that *is* still alive is treated as unresolved custody instead
(`reconcileRecord` → `jsUnresolved`, and the device is not re-claimable),
which is the same rule read from the other side.

## 5. Defects found and corrected while bringing the service up

* The control socket could not be re-bound after a `SIGKILL`: a socket file is
  not a regular file, so a `fileExists` check never removed the stale path.
  The bind now probes the socket (`connect`) and unlinks only a socket that
  does not answer, and refuses to bind over one that does.
* `bind`/`SocketHandle`/`Pid`/`Sigaction`/`Ucred` are the native names the
  Nim 2.2.4 standard library actually exposes; the module now uses those, with
  `struct ucred` declared at the boundary rather than assumed to be exported.
* `method` is a Nim keyword, so the RPC method name is `methodName`.

## 6. Not established here

* Worker execution of a real operation is exercised by the fixture witness of
  AC07/AC09/AC10, not by this document.
* The aggregate native unit suite is **not** reported as passing: the native
  libblkid `SIGSEGV` remains an open defect
  (`open-defect-libblkid-sigsegv.md`).
