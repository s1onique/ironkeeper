# W5 — native durability campaign: what was established and what blocks it

ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01
Observed: 2026-12-13 on `root@192.168.50.201` (Linux 7.0.2-6-pve, x86_64)

This document does **not** claim the acceptance oracle. The decisive witness —
an admitted native scan continuing across a control-plane restart and a crash —
was not obtained, because the fixture device is refused at admission by this
build while the entry-HEAD build of the same source admits it.

## 1. Supervision established live (not simulated)

Each was a real transient unit under `ironkeeper-jobs.slice`, created through
`systemd-run` by the adapter, with a real systemd invocation identity, a real
`MainPID` and a pinned content-addressed executable
(`<state>/executables/<sha256>/ironkeeper`):

| job | InvocationID | outcome |
| --- | --- | --- |
| `job-20261213T121427Z-0002` | `041b516ba6044a8a8fcca3d23a629af9` | refused (admission) |
| `job-20261213T121556Z-0001` | `ec2ab661e1f5453e827e2f78901723a3` | refused (admission) |
| `job-20261213T121812Z-0001` | `d768b87b992947b8a559fc840b9c4cab` | refused (admission) |
| `job-20261213T122101Z-0004` | `bc3e022e81614154aa2cc98f00da6b31` | refused (admission) |
| `job-20261213T122157Z-0001` | `25f8d34e243c4d9b946e32bba5d80118` | refused (admission) |
| `job-20261213T122303Z-0002` | `6e207eb5e1f14cfebb82e5fb0ad3e195` | refused (admission) |
| `job-20261213T122457Z-0001` | `8c8afbcb7cbb4acfb5471d5c0b6dc18c` | refused (admission) |
| `job-20261213T122543Z-0003` | `59577916b1a343819ab750ec7f84b41d` | refused (admission) |
| `job-20261213T122724Z-0002` | `73d26d71b68448f99619ae850b7b4bd8` | refused (admission) |

Every job published a durable submission record before submission, every one
reconciled back to a terminal receipt, and no second worker was ever started
for one job. No worker read a byte, so no durability condition is claimed.

## 2. Defects found and fixed by the live runs

* **Reservation namespace not reopened in the unit.** A transient unit
  inherits no environment, so the worker resolved its state root to
  `/var/lib/ironkeeper` and the reservation open failed `EROFS`. Fixed in
  `units.nim`: the unit is told the trusted state root explicitly
  (`--setenv=IRONKEEPER_STATE_ROOT=…`) and the derived reservation directory
  (`<state>/run/ironkeeper/locks`) is reopened explicitly, with a `static`
  assertion tying it to `AdmissionLockDirectory`. Witnessed in
  `service_units_tests.nim`.
* **PrivateTmp hides the host's mount namespaces.** The guard decides whether
  the subject has a live consumer by reading the host's mount namespaces.
  `PrivateTmp=` is removed from the worker unit, matching the control plane
  unit's documented rule that hardening must not hide what the safety
  authority must observe.


## 3. The blocker, localised

Same device (`loop4`, `7:4`, registration 50, 2 GiB loop fixture), same scope
(`media_qualification`, `irk-media-qualification-policy-1`,
`kernel-exclusive-claim`, `allow_wake=true`), same RPC path:

| subject | result |
| --- | --- |
| predecessor build `2281748e…` | **admitted**, read all 2147483648 bytes, 2048 direct-IO transfers |
| entry HEAD `9069bc5` build `faa5e5e8…` | **admitted**, read begins (1 MiB at first snapshot); reproduced at 12:29:03Z |
| this ACT's build `21d36074…` | **refused** at the post-acquisition revalidation: 0 missing / 3 unresolved / 0 contradictory providers, 0 bytes |

Excluded by direct experiment on the real path: containment and sandbox (the
refusal reproduces with the worker executed outside any unit); `PrivateTmp`
and `ProtectSystem` (refused with `PrivateTmp=no`, and with no sandbox at
all); the state root (refused on a brand-new root and on the head-state root
where the entry-HEAD build admitted); the prepared job record and manifest
(field-by-field identical to an admitted job's apart from per-invocation
identity fields); the admission reservation (`prepare` on a fresh root creates
no lock file, and removing a stale lock changed nothing); the custody and
durable-checkpoint publications (disabled in variants v1 and v2); the
test-only pacing seam in `surface.nim` (variant v4 uses entry HEAD's file);
`atomic.nim` (purely additive); storage, ownership, guard and collection code
(byte-identical to entry HEAD).

So the refusal follows this ACT's change set inside the `service` modules while
the observation path is unchanged. The guard's per-provider table is published
in no receipt, so the three unresolved providers cannot yet be named from
evidence; naming them is the first step of the continuation.

## 4. What a continuation must do

1. Name the three unresolved providers and identify which service-module
   change alters the evidence the worker presents.
2. Only then run the campaign sequence: increasing coverage, graceful
   `systemctl restart`, `SIGKILL` of the control-plane main process, duplicate
   submission, real checkpoint observation, cancellation, restart, no replay.
3. Deploy nothing until that campaign passes.

## 5. Laboratory state left behind

* `ironkeeper-fixture.service` runs this ACT's build against
  `/var/lib/ironkeeper-fixture/campaign-state` on port 9189.
* Transient comparison instances `irk-head`, `irk-head2`, `irk-pred`,
  `irk-mine`, `irk-plain`, `irk-probe`, `irk-v4` remain loaded (`--collect`
  transient units; none holds a device).
* `/etc/ironkeeper/maintenance-scope.json` names `7:4` / registration `50` for
  `media_qualification` with a bounded window; the operator's own document is
  conserved at `/root/maintenance-scope.operator-backup.json` and must be
  restored before any physical continuation.
* No physical device was opened, no pool was touched, no reboot or power-loss
  fault was injected.
