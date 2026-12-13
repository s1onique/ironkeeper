# W5 — Deployment under systemd

ACT-IRONKEEPER-M2-SERVICE-AND-VISUAL-ATTESTATION-01
Observed: 2026-12-13 on `root@192.168.50.201` (Proxmox VE host, systemd)

## 1. The artefact and its identity

```
source commit   da2a33572cb635e36dfac91f82e0ffdc2253902e
build           nim c -d:release -d:ironkeeperSourceCommit=<commit>
                     --opt:speed --mm:orc   (no ironkeeperTesting,
                     no ironkeeperTestSeams)
installed at    /usr/local/bin/ironkeeper        mode 0755
sha256          47ab13c0579758361bf96602bdc41dac63c3e215c6999584bdbd3df690b78ac4
```

The commit is a **build input** compiled in by `-d:ironkeeperSourceCommit`, not
a runtime guess, and the digest is computed over the bytes of the running
executable (`/proc/self/exe`). The service reports both itself:

```
"source": {"version":"0.1.0-dev","commit":"da2a335…","build_variant":"production"}
"executable": {"path":"/usr/local/bin/ironkeeper","digest":"47ab13c0…","failure":""}
```

## 2. Files installed

```
/usr/local/bin/ironkeeper                      0755 root:root
/etc/systemd/system/ironkeeper.service         0644 root:root
/etc/systemd/system/multi-user.target.wants/ironkeeper.service -> …
/etc/ironkeeper/ironkeeper.json                the existing strict-read config
/run/ironkeeper/        RuntimeDirectory, created and removed by systemd
/var/lib/ironkeeper/    StateDirectory, persistent
```

`/etc/ironkeeper/` and the config file are the incumbent ones; the service
validates them through the existing strict reader and
`schemas/v1/config.schema.json` + `validateConfigSemantics` and refuses to
start on a document it cannot validate.

## 3. The unit, and the key it got wrong

[`deploy/ironkeeper.service`](../../../deploy/ironkeeper.service) is committed
with the deployment. Effective settings as systemd reports them:

```
Restart=on-failure          RestartSec=2s        StartLimitIntervalUSec=1min
StartLimitBurst=5           KillMode=mixed       TimeoutStopUSec=30s
RuntimeDirectory=ironkeeper StateDirectory=ironkeeper
UMask=0077                  NoNewPrivileges=yes  ProtectSystem=strict
PrivateDevices=no           RestrictAddressFamilies=AF_INET AF_NETLINK AF_UNIX
ReadWritePaths=/var/lib/ironkeeper
```

The journal caught a defect in my own unit: `StartLimitIntervalSec` had been
written into `[Service]`, where systemd silently ignores it
(`Unknown key 'StartLimitIntervalSec' in section [Service], ignoring`). It now
lives in `[Unit]` and the key verifies as effective. That is the reason the
journal is read rather than assumed.

Hardening is chosen so that it cannot invalidate the safety authority's
evidence:

* `PrivateDevices=no` — hiding `/dev` would make device acquisition impossible
  and would invalidate every ownership observation. Observed inside the
  sandbox: `/proc/<pid>/root/dev/sda` is a visible `brw-rw----` block device.
* no `ProcSubset` and no `CapabilityBoundingSet` restriction — the guard reads
  mounts and process state from `/proc` and must be able to prove what it
  opened.
* `ProtectSystem=strict` with the single writable path being the state
  directory, so a receipt cannot be written anywhere else.
* `NoNewPrivileges=1` and `Seccomp: 2` (filter) confirmed in
  `/proc/<pid>/status`.

## 4. Verification, point by point

```
1. active/enabled      systemctl is-active → active
                       systemctl is-enabled → enabled
2. control socket      srw------- 1 root root  /run/ironkeeper/control.sock
3. RPC status          {"status":"running","device_count":15, commit, digest}
4. HTTP dashboard      GET / → 200 ; /api/v1/status → 200, "production"
5. actual disks        15 device cards' worth of records in /api/v1/devices
6. no automatic scan   journal: "15 physical device(s) observed; no operation
                       is started by the service"; zero `service-worker`
                       children (`ps` with a pattern that cannot match the
                       inspecting command); the registry holds only the two
                       synthetic witness jobs, both `abandoned`
7. responsiveness      pending: exercised with a worker in AC08
```

No unintended listener: the service holds exactly one TCP listener,
`127.0.0.1:9187`, and the AF_UNIX control socket. No other interface is bound.

## 5. Restart, replay and shutdown

`Restart=on-failure` restarts the **process**; recovery re-reads the registry
and classifies it (W4), so a restart cannot replay a disk operation. The
bounded shutdown is `KillMode=mixed` + `TimeoutStopSec=30s` + `SendSIGKILL`,
which sends SIGTERM to the service and then kills the whole group so that a
worker cannot survive as an orphan holding a device. A `systemctl restart`
during this work printed `ironkeeper: stopped` and deactivated cleanly inside
a second.

## 6. Not established here

Point 7 (HTTP and RPC responsive *during* a native worker operation) needs a
worker, and the fixture exercise that provides one is the acceptance item.
This document makes no claim about it.
