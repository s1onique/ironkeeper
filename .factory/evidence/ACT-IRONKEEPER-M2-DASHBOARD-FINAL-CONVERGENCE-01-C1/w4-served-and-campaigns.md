# W4 — Staged and qualified the exact successor executable

ACT: `IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01-C1`
Epic: IRK-19

## Served subject

| item | value |
| --- | --- |
| preview binding | `127.0.0.1:19188` (+ unix `/run/irk-c2-final/control.sock`) |
| unit | `irk-c2-final.service` (contained preview authority, unchanged) |
| executable | `/usr/local/lib/irk-c2-final/ironkeeper` |
| **executable SHA-256** | **`f4fefdc0be29f307249180621ea4f55d50d56d47e62eddbb0b0e7e92241ea082`** |
| source commit (self-reported) | `2df9a0fffbb3c47341cd5611731449c686a7f6d3`, `production`, qualified |
| predecessor served before this ACT | `e48c3f2a…` / executable `e0e8ecde…` |
| rollback artefact | `/usr/local/lib/irk-c2-final/ironkeeper.rollback-e0e8ecde` (sha256 `e0e8ecde…`) |

Staging was performed with the incumbent mechanism only: the previous executable
was copied aside as a rollback artefact before the successor bytes were staged,
the staged copy's digest was compared to the qualified digest **before** the
replacement was moved into place, and the unit was restarted with `systemctl`.
The service's own startup line binds both identities:

```text
ironkeeper: listening on unix /run/irk-c2-final/control.sock and tcp 127.0.0.1:19188
ironkeeper: source 2df9a0fffbb3c47341cd5611731449c686a7f6d3 (0.1.0-dev, production), executable f4fefdc0be29f307249180621ea4f55d50d56d47e62eddbb0b0e7e92241ea082
ironkeeper: 15 physical device(s) observed; no operation is started by the service
```

## Effective containment re-established (ISO01–ISO15, `w4-iso-containment.out`)

`prove_iso_containment.sh` was run read-only against the running successor:
**passed: 15, failed: 0.** Decisive observations:

- `CapEff`/`CapBnd` both empty — no capability can be regained (ISO02);
- `NoNewPrivs=1` observed in `/proc`, not merely declared (ISO03);
- `Seccomp=2` with 9 loaded filters (ISO04);
- `ReadWritePaths=/var/lib/irk-c2-final` and only `irk-c2final` may write it (ISO05);
- production state `/var/lib/ironkeeper` masked, no content in the unit namespace (ISO06);
- production control socket `/run/ironkeeper/control.sock` masked **and refused a real connection**: `REFUSED PermissionError` (ISO07);
- production authority root `/etc/ironkeeper` masked, including future files (ISO08);
- `DevicePolicy=closed` and the process holds no `/dev` node except `/dev/null` (ISO09);
- systemd private socket and system D-Bus socket masked (ISO10);
- 5 descriptors, none reaching production state/config or a block device (ISO11);
- listens **only** on `127.0.0.1:19188` (ISO12);
- own control socket present, owned by uid 997, reachable by the service (ISO14);
- declared hardening holds and `ironkeeper.service` is still active — production conserved (ISO15).

Six dimensions are honestly reported `UNSET` by the harness rather than counted as
passing (`ProtectKernelTunables`, `ProtectKernelModules`, `ProtectControlGroups`,
`LockPersonality`, `MemoryDenyWriteExecute`, `RemoveIPC`). They are unchanged from
the predecessor's preview and are not claimed as hardening.

Physical-worker inaccessibility is established twice: `DevicePolicy=closed` with no
device node held (ISO09), and the F31 campaign observing that **no worker unit
exists** for the malformed job while the service recorded no replay decision or
launch attempt (`F31-R09`).

## Integrated campaigns against the served successor

Every campaign below ran against the executable identified above. Where a harness
takes `--base`/`--ssh`, the target was the staged successor, not the predecessor.

| campaign | command (hook) | result | evidence |
| --- | --- | --- | --- |
| surface (S01–S12, RC…) | `run_surface_witness.sh` | passed **49**, failed 0 | `w4-surface-witness.out` |
| arithmetic (N…) | `run_arithmetic_witness.sh` | passed **9**, failed 0 (N10 stays `PENDING_GATE`, not PASS) | `w4-arithmetic-witness.out` |
| diagnostic population | `run_diagnostic_witness.sh` | passed **55**, failed 0 | `w4-diagnostic-witness.out` |
| accessibility population | `run_accessibility_witness.sh` | passed **16**, failed 0 | `w4-accessibility-witness.out` |
| reversals / entry points | `run_reversals.sh` | `RUNNER_VERDICT=ADMITTED passed=23 failed=0 manifest=23`, `all reversals discriminated` | `w4-reversals.out` |
| 2 048-event / 41-page HTTP | `run_pagination_http_campaign.py --base http://127.0.0.1:19288 --job job-20260101T000000Z-2048 --fixture …/pagination-fixture.json` (real HTTP through `ssh -L 19288:127.0.0.1:19188`) | passed **23**, failed 0 | `w4-pagination-http.out` |
| CP01–CP08 checkpoints (+CP00c) | `run_checkpoint_live_witness.py --ssh root@192.168.50.201 --service irk-c2-final --state /var/lib/irk-c2-final/state` | passed **16**, failed 0 | `w4-checkpoints.out` |
| F31 ingestion + recovery | `probe_f31_recovery.py --ssh … --service irk-c2-final --state …` | passed **9**, failed 0, **inconclusive 1** | `w4-f31-recovery.out` |
| three RPC receipts | `rpc_positive_witness.py --socket /run/irk-c2-final/control.sock --jobs job-synthetic-cp01 job-synthetic-cp03 job-synthetic-f31-good` | passed **27**, failed 0 | `w4-rpc-receipts.out` |
| before/after restart conservation | roster captured, unit restarted, roster recaptured, structural diff | stable projection conserved (see below) | `w4-restart-conservation.txt` |

### HTTP campaign — exact events, values and independent histograms

`PG19` assigns the fixture the role of independent authority for 2048 events over
41 pages; `PG16` confirms all 41 pages were retrieved **over actual HTTP**; `PG01`
(50 events per full page) and `PG02` (48 on the final page) establish
40×50+48 = 2048; `PG18` requires every served event to equal the independent
expectation **field for field**; `PG20`/`PG21` require the published `lba` and
`accumulated_power_on_minutes` distributions to equal the independently computed
histograms; `PG10` requires every `lba` to be an exact decimal string; `PG08`/`PG09`
establish no duplication and no omission in roster order. Refusals: negative page
index, pages 41 and 9999, lexemes `abc`, `1.5`, `1x`, `99999999999999999999`,
`9223372036854775808`, `+2`, `01`, unknown job and unknown receipt.

`PG13` is reported `NOT_ESTABLISHED`: no non-diagnostic job was supplied. A survey
of the served job documents found no member that classifies a job as diagnostic
(`diagnostic`/`kind`/`class` are all absent; only `state` is published), so no job
could be nominated as the non-diagnostic control without inventing one. The ACT
requires this refusal "where mandatory"; it is recorded as not established rather
than as a pass.

### Checkpoints — the causal path observed

`CP00c` first admits the campaign target as the authorized isolated candidate, then
`CP00`/`CP00b` establish two successful restarts and continued service. `CP01`,
`CP03`–`CP07` bind each synthetic case to its expected projection
(`available`/`durability` per case, including `unverified`, `acknowledged`,
`failed`, `unavailable`). `CP02` requires the acknowledged publication to be visible
with its sequence and exact covered bytes; `CP02b` requires the receipt's
acknowledged digest to equal the digest **independently recomputed** over the
publication bytes; `CP-R2b` requires that recomputation to use a candidate-owned
state path. `CP-R1` requires availability, durability, covered bytes and publication
sequence to be identical before and after the restart; `CP-R2` requires the
publication bytes not to have been rewritten; `CP08` requires the historical job's
own projection to be unchanged and production evidence untouched.

### F31 — and why R08 remains INCONCLUSIVE

`F31-R00` admits the target as the authorized isolated candidate; `F31-R11a`
builds candidate-owned jobs; `F31-R11restart` establishes a successful restart and
`F31-R11` that the service remains available after ingesting a malformed durable
submission. `F31-R09` establishes that no worker unit exists for the malformed job
**and** that the service recorded no replay decision or launch attempt.
`F31-R12` shows a valid isolated submission served on the authorized recovery path,
`F31-R12b` that the malformed submission is answered without being presented as
admitted evidence, and `F31-R13` that a malformed durable submission is distinguished
from an absent job (404 with no document versus a document that names it and grants
it no admission).

`F31-R08` is **INCONCLUSIVE**, not PASS: `the requests directory does not exist, so
nothing was observed`. Two unobserved rosters compare equal to each other, and the
hardened oracle refuses to read that comparison as conservation. Manufacturing a
requests directory to turn this into a PASS would be fabricating the observation it
measures, so it is reported as inconclusive with its reason.

### Before/after restart conservation — and an honest correction

The roster was captured, `irk-c2-final.service` was restarted, and the roster was
captured again (`pid_before=2996320` → `pid_after=2997135`, 11 jobs either side,
executable still `f4fefdc0…`).

A digest of the **whole** served body differs across the restart
(`84f92806…` → `fca04b9b…`). That digest is *not* a conservation test: the body
carries a re-stamped `observed_at` at both the envelope and, per job, under
`device/observed/observed_at`. This was checked rather than assumed. A structural
diff over the 11 job documents found **11 differing paths and every one of them is
`device/observed/observed_at`** (14:31:29Z → 14:32:28Z, the service's own startup
re-observation); every other member — identity, `state`, `state_reason`, `operator`,
checkpoint projection, digests — is identical.

Verdict: the stable projection is conserved across the restart. The whole-body
digest result is recorded as `ROSTER_CHANGED` in the raw file and is explicitly *not*
presented as evidence of a defect or as a conservation pass.

`run_restart_conservation.py` (PG11/PG15/PG17) was deliberately **not** pointed at
the systemd unit: by its own documented contract it restarts only "the pid recorded
in `--pid-file`, which is the pid this campaign started", so using it against a
systemd unit would kill the main process and spawn a competing one on the same
port, bypassing the unit. The restart-conservation invariant was therefore
established through the harness that legitimately owns restarts of this candidate —
the checkpoint campaign, whose `CP00`/`CP00b` restart the unit and whose `CP-R1`
requires identical availability, durability, covered bytes and publication sequence
before and after, with `CP-R2` requiring the publication bytes not to be rewritten.

## Verdict

The qualified production executable `f4fefdc0be29f307249180621ea4f55d50d56d47e62eddbb0b0e7e92241ea082`
(built from `2df9a0f`) is served at `127.0.0.1:19188` under the unchanged contained
preview unit, with effective containment re-established (ISO 15/15) and production
state, production socket, production configuration, physical devices and worker
launch all inaccessible. The integrated campaigns were executed against **that**
executable and every one passed: surface 49, arithmetic 9, diagnostic 55,
accessibility 16, reversals 23 (all discriminated), HTTP 23 (2048 events / 41 pages
over real HTTP), checkpoints 16, RPC 27 (3 receipts, request-id correlated).
F31 passed 9 with **1 honest INCONCLUSIVE** (R08), and PG13 is `NOT_ESTABLISHED`
because no job publishes a diagnostic classification. No predecessor observation is
presented as successor qualification.

## Evidence files

| file | sha256 |
| --- | --- |
| `w4-surface-witness.out` | `d508b75890e1a572ce9208c01958fae39dacb5f84369305adfd5a7982ec03f33` |
| `w4-arithmetic-witness.out` | `fcd9a72ef0c059f86ce9b09994edaafeb03c8426adedb9ed07ee0e68f0ae94b0` |
| `w4-diagnostic-witness.out` | `1f054748036db40e7ccba75f2d83c2c6cd44e09eeebfedeb9da990d6a83670be` |
| `w4-accessibility-witness.out` | `3cf353a2ac4c2e94eaeda6fe7a4b1954cc0b7d84e25880381182dd7c7e89d03c` |
| `w4-reversals.out` | `782d80d1df17209c05a48a064bd6410c2e2a77f9f5b2605cae76c3fffe980120` |
| `w4-pagination-http.out` | `bbd4121d699e2535091300500195fcddab9c5794dcd1dd7adeea6d7cfe0c4ae0` |
| `w4-checkpoints.out` | `a6f6523ed913ad5c1a774086410d5045d5a47f175a3574307c7eb79cc98b9e00` |
| `w4-f31-recovery.out` | `6fa0ee7a5bf7a2c1beae15d17bfe7322b2c4ec802e144eaa45a651a9fa9e4bc7` |
| `w4-rpc-receipts.out` | `f641a5c819db154c61f842a4ef3686593f3f9b15eeb303721728eb6d43976812` |
| `w4-iso-containment.out` | `02c5bd35f63eb64f226670549c324d896231f402751651c219eed38ad1f20de3` |
| `w4-restart-conservation.txt` | `2e2e4a730a273f2524d843651d9c0b2ceec80c0b19c9b46d9972ea0b32ceb08b` |
