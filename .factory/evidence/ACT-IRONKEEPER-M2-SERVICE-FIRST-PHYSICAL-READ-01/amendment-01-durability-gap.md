# AMENDMENT-01 — durability gap analysis at commit 0da90cc

Parent ACT: ACT-IRONKEEPER-M2-SERVICE-FIRST-PHYSICAL-READ-01
Recorded: 2026-12-13 against the deployed subject
`0da90ccce7d77a9addc7bad1e07c2ffc1149fc47` (executable `df8e2502…`)

This document records the **facts of the current architecture** against each
requirement of AMENDMENT-01. It is a gap analysis, not a completion claim:
none of A1–A5 is implemented, and no acceptance condition of the amendment is
claimed as passed.

## A1 — independent worker supervision: NOT SATISFIED

`startJob` starts the worker through `spawnWorker`
(`src/ironkeeper/service/workers.nim:92-113`): a `fork()`, a `setsid()`, a
redirection of the standard streams into the job directory and an `execv()` of
the same executable with `service-worker --job <dir>`.

* The child **inherits the control plane's cgroup**. `setsid()` changes the
  session, not the cgroup, so the worker lives in `ironkeeper.service`'s own
  cgroup.
* `deploy/ironkeeper.service` sets `KillMode=mixed`, `TimeoutStopSec=30s` and
  `SendSIGKILL=yes`, so stopping or restarting the control plane sends SIGTERM
  to the main process and then **kills the remaining processes of the
  cgroup**, which includes an admitted worker.
* There is no `ironkeeper-jobs.slice`, no per-job unit, no unit name, no
  systemd invocation identity, and no way for the control plane to submit,
  observe or stop a unit. Cancellation is a `SIGTERM` to the recorded pid
  (`workers.nim:125-134`): a correct cancellation mechanism, but not an
  independently supervised one.

Consequence: `CONTROL_PLANE_RESTART_SURVIVAL` and
`CONTROL_PLANE_CRASH_SURVIVAL` cannot pass on this architecture, because the
worker is inside the thing being restarted.

## A2 — durable submission and executable identity: PARTIALLY SATISFIED

* Satisfied by `0da90cc`: the durable job record is published **before** any
  worker exists (`service/operations.nim`: record publication precedes
  `spawnWorker`), and `worker.json` records pid, kernel start ticks, executable
  path and executable digest.
* Not satisfied: there is no **intended worker-unit identity** to persist,
  because there is no unit. The worker executable is the service's own path
  (`state.executablePath`), `/usr/local/bin/ironkeeper`, a path an upgrade
  overwrites in place; there is no content-addressed or versioned pin, so an
  upgrade can replace the implementation associated with a running or
  recoverable job.

## A3 — persistent checkpoint contract: NOT SATISFIED

`publishProgressSnapshot` (`service/worker.nim`) publishes `progress.json`
through `publishAtomic` (`service/atomic.nim:40-68`), which writes a temporary
file, calls `flushFile`, and `moveFile`s it into place.

* There is **no `fsync` of the file** and **no `fsync` of the containing
  directory**, so after a host crash the renamed snapshot is not durable.
* The snapshot has no checkpoint sequence, no attempt number, no contiguous
  covered range, no next aligned offset, no baseline-evidence identity, no
  authority identity or expiry and no pinned executable identity.
* The publication interval is the incumbent 5-second human interval, not the
  ~30-second durable checkpoint interval the amendment requires.
* Nothing today can establish completed coverage from a checkpoint, and there
  is no `RECOVERY_REQUIRED` state: an interrupted worker is classified
  `abandoned` or `unresolved` by `reconcileRecord`.

## A4 — control-plane reconciliation: NOT SATISFIED for units

`recoverJobs` / `superviseJobs` (`service/operations.nim`) reconcile a persisted
record against **pid + kernel start ticks** only (`processAlive`), plus the
published terminal receipt. A live worker keeps its custody and is reported
`accepted`; a gone worker becomes `abandoned` or `unresolved`; nothing is
replayed. That is truthful, but it uses a historical pid as the process
identity, which the amendment rules out as insufficient, and it has no systemd
unit or invocation identity to reconcile against.

## A5 — mandatory executable acceptance: NOT PERFORMED

The fixture composition that would carry the acceptance is qualified and was
exercised in step 2 of this ACT (8 GiB fixture coverage; cancellation keeping
27 262 976 bytes). The amendment's decisive sequence — restart the control
plane **while a fixture scan is progressing** and observe the same job, the same
worker identity and increasing coverage — was **not** run, because on the
current architecture the restart kills the worker by cgroup.

## A6 — physical launch: BLOCKED

Two prerequisites are unmet, and neither may be fabricated:

1. **No operator authorization.** The approval request for ADR-0018 and the
   eight-hour read-only campaign on `naa.5000c50059ad07db` (operation
   `media_qualification`, profile `sas-used-v1`, policy
   `irk-media-qualification-policy-1`, exclusion `kernel-exclusive-claim`,
   `allow_wake`) was answered with this amendment, not with an approval. The
   live maintenance document names an expired fixture scope (`7:3`/`37`,
   window ended `2026-12-13T07:02:37Z`) and does not cover the candidate, so no
   submission for `8:144`/`18` can be admitted, and **no authority document
   was written for the candidate**.
2. **The amendment's own durability gate** (`CONTROL_PLANE_RESTART_SURVIVAL`,
   `CONTROL_PLANE_CRASH_SURVIVAL`, `JOB_IDENTITY_CONSERVATION`,
   `WORKER_IDENTITY_CONSERVATION`, `COVERAGE_CONTINUITY`,
   `DURABLE_CHECKPOINT_PUBLICATION`, `DUPLICATE_WORKER_PREVENTION`) cannot pass
   before A1–A4 exist.

No physical scan was started, and nothing on the candidate was opened, read or
written.

## Implementation shape the amendment requires (not started)

| requirement | bounded change |
| --- | --- |
| A1 | a `service/units.nim` boundary that submits `systemd-run --unit=ironkeeper-job-<id> --slice=ironkeeper-jobs.slice` with the existing worker entry point, reads `InvocationID`/`MainPID` from `systemctl show`, and stops the unit for cancellation; the control-plane unit keeps its own hardening because it no longer owns the worker |
| A2 | publish `submission.json` (job id, intended unit name, pinned executable path) **before** submission; pin the executable under a content-addressed path (`<digest>/ironkeeper`) and run the unit from it; make repeated submission of the same job id idempotent by checking the recorded unit |
| A3 | `checkpoint.json` with `sequence`, `attempt`, `covered_bytes`, `next_offset`, `capacity`, `registration`, `boot_id`, baseline-evidence identity, authority identity and expiry, pinned executable; `fsync` file **and** directory; never advance `covered_bytes` before the bytes were read |
| A4 | reconcile the record's unit by `InvocationID` **and** `MainPID`; live unit → keep running, keep coverage and elapsed; absent unit → keep the last checkpoint and publish `RECOVERY_REQUIRED` (or the truthful terminal disposition) without ever inferring completion |
| A5 | the acceptance sequence on a loop fixture: progressing scan → `systemctl restart ironkeeper.service` → same job id, same unit/`InvocationID`, coverage strictly increasing → then `kill -9` of the control plane → same checks → then cancel and preserve the coverage |

Each of these needs its own regression witness and its own non-vacuity
demonstration, and A1 changes which module owns a process, which is an ADR
(durable worker supervision) rather than an incidental edit. It was not
implemented in this ACT, and the deployed control plane was deliberately left
on the architecture it was qualified on rather than migrated half-way while a
campaign is pending.
