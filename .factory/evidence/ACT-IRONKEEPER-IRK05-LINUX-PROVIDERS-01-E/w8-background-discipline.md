# W8 — background execution discipline (observed)

Recorded: 2026-12-11T04:46:22Z

## Processes owned by this continuation

This continuation launched **no** nohup, no detached shell, no polling helper
and no sleep loop. Every long-running command was executed as a foreground
command through the tool harness and its terminal state was observed once
with a bounded wait; none was polled in a sleep loop.

Observed counts on this host at 2026-12-11T04:46:22Z:

```
nohup processes: 0
gate/mutation processes: 0
ironkeeper/gitleaks processes: 1
```

## Pre-existing processes this continuation does **not** own

Two process families predate this continuation and were **not** started by
it. They are recorded because leaving them out would misstate the host:

```
  PID  PPID STARTED                          ELAPSED COMMAND
 1369     1 Wed Dec  9 13:41:15 2026     01-18:05:07 sleep 2147483647
 7683     1 Wed Dec  9 13:42:06 2026     01-18:04:16 sleep 2147483647
  PID  PPID STARTED                          ELAPSED COMMAND
70203     1 Fri Nov 27 00:46:31 2026     14-06:59:51 /nix/store/gd5jx2ldmky6h0ai
```

* `sleep 2147483647` (two processes, started before this session) is an
  idle placeholder, not a polling helper of this programme.
* A `qemu-system-x86_64` machine started Fri Nov 27 2026 00:46:31 remains
  running with an ISO from /tmp/irk-toolchain and virtfs mounts of this
  repository. It belongs to an **earlier** ACT, not to this one: this
  continuation started no VM, no QEMU, no container and no emulation.
  It is recorded as an environment observation and was **not** used as
  evidence for any field of the exit receipt.

## CI hand-off

No CI run was submitted, because publication is unavailable (see the
blocked W7 item). No run identifier therefore exists, and none is claimed.
