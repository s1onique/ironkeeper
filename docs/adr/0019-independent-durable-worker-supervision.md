# ADR-0019: Independent, durable worker supervision

* **Status:** Accepted
* **Date:** 2026-12-13
* **Milestone:** M2 — Service and visual attestation
* **Deciders:** Ironkeeper maintainers
* **Supersedes:** the fork/`setsid`/`exec` worker submission of
  [ADR-0005](0005-durable-job-lifecycle-and-restart-reconciliation.md) as the
  **execution mechanism** of a long operation. ADR-0005's durable lifecycle
  and its restart-reconciliation obligation stand unchanged.

## Context

A media qualification reads every byte of a multi-terabyte device and takes
hours. The control plane that submits it is a systemd service that is
restarted by upgrades, by `systemctl restart`, and by systemd itself when it
crashes.

Until this decision the worker was a `fork()` child of the control plane that
called `setsid()`. That is an adequate *process* boundary and an inadequate
*supervision* boundary:

* `setsid()` changes the session, not the cgroup. The worker therefore lived
  in `ironkeeper.service`'s own cgroup, and that unit's `KillMode=mixed`
  killed it on every stop, restart and crash of the control plane.
* Nothing outside the control plane knew the worker existed. A control-plane
  crash left a process running with no supervisor, no unit identity, no
  invocation identity and no boot identity - an orphan that the next start
  could only classify by a historical pid, which the kernel reuses.

The consequence was measured, not assumed: the AMENDMENT-01 gap analysis at
commit `0da90cc` records that `CONTROL_PLANE_RESTART_SURVIVAL` and
`CONTROL_PLANE_CRASH_SURVIVAL` cannot pass on that architecture because the
worker is inside the thing being restarted.

## Decision

* An Ironkeeper attestation is executed by an **independent transient systemd
  service** per job, in the dedicated `ironkeeper-jobs.slice`:
  `ironkeeper-job-<job>.service`.
* The control plane remains `ironkeeper.service`. It owns the **submission**,
  the durable records and the evidence. systemd owns the **supervision**.
* The worker is the existing `ironkeeper service-worker --job <directory>`
  entry point. No second execution path and no new worker type is introduced.
* The unit is submitted by a small native adapter
  (`src/ironkeeper/service/units.nim`) that invokes `/usr/bin/systemd-run`
  and `/usr/bin/systemctl` through the bounded execution boundary with a
  **structured argument vector**. There is no shell, and no caller-provided
  unit name, property, command, executable path or file-system path.
* A worker unit declares **no** `PartOf=`, `BindsTo=`, `Requires=` or other
  dependency on the control plane. The control plane's `KillMode` is **not**
  weakened: it stays `mixed`, and it no longer matters to the worker because
  the worker is not in that cgroup.
* The unit is created with `Restart=no` and with `RuntimeMaxSec` derived from
  the remaining lifetime of the operator's maintenance authority, so no
  worker can outlive the authority it was admitted under.
* The containment of a worker is **written out explicitly** in the unit
  properties. A transient unit does not inherit the control-plane service's
  `[Service]` section, so hardening that was implicit would silently vanish.
  The properties are those of the control plane, with `PrivateDevices=`,
  `ProcSubset=`, `ProtectProc=` and `CapabilityBoundingSet=` deliberately
  absent for the same documented reasons.
* The unit identity - unit name, slice, invocation id, boot id and the
  `MainPID` systemd reported - is **persisted with the job** before the job is
  reported as accepted, and it is what reconciliation uses. A historical pid
  is corroboration, never identity.

## Rationale

The alternative - keeping the fork and weakening the control plane's
`KillMode` to `none` or `process` - trades a real containment guarantee for
the appearance of durability. It leaves a worker in the control plane's
cgroup with no supervisor that can observe it, restart accounting that never
sees its exit, and no boot-scoped identity at all.

A transient unit gives exactly the three properties the amendment requires
and nothing else: its own cgroup, a supervisor that is not the control plane,
and an identity (`InvocationID`, `MainPID`, boot) that survives the control
plane and can be reconciled against. `Restart=no` keeps the incumbent
prohibition on automatic replay: systemd supervises the worker's lifetime, it
does not resume a scan nobody authorised to resume.

## Consequences

* `ironkeeper-jobs.slice` is part of the deployment and must exist (or be
  creatable by systemd, which it is for a slice unit).
* The control plane can no longer reap its workers, and no longer needs to:
  `daemon.nim` stops nothing at shutdown. An operator's `systemctl restart
  ironkeeper.service` is therefore safe for a running operation.
* Cancellation is `systemctl stop <unit>`: it reaches the unit's main process
  as `SIGTERM` (`KillMode=mixed`), which the worker already observes as a
  cancellation at its next transfer boundary.
* Untrusted input cannot reach the unit name: it is derived from a job
  identity validated against a closed grammar.
* A transient unit's environment is not inherited from the control plane.
  The only environment a submission forwards is the test-build fixture
  authority, and that forwarding is compiled out of the production artefact.
* Reconciliation becomes a systemd question, which is addressed by
  [ADR-0020](0020-durable-checkpoints-and-exclusive-worker-custody.md).
