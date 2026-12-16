# 06 — Delivery and settlement

## Production conservation (observed, not asserted)

| Requirement | Observed |
|---|---|
| `production_executable_unchanged=true` | `/usr/local/bin/ironkeeper` still SHA256 `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1` |
| `production_restart_by_ACT=false` | MainPID `1012017` before and after every measurement; `ActiveEnterTimestamp` identical |
| `historical_receipts_unchanged=true` | both receipt digests match over HTTP from the candidate |
| `maintenance_authority_unchanged=true` | scope remains expired `2026-12-13T23:36:03Z`; not renewed |
| `detector_record_unchanged=true` | `9ca2dbe6…` unchanged |
| `physical_operations=0` | no physical operation was invoked |
| `device_wake_operations=0` | no wake was requested |
| `unauthorized_workers=0` | job population unchanged (`ec37bbea…` before and after restart) |
| `unauthorized_replay=0` | no replay |
| `profile_activation=false` | no profile activated |
| `storage_admission=false` | no admission |

No legitimate external operator activity was observed that changed any expected
identity during this ACT.

## Deployment handoff — prepared, NOT executed

Production deployment requires separate authorisation. The procedure is:

1. Verify the successor executable SHA256 `44300523…` and the detector record.
2. Reconcile production workers and custody; confirm no active operation.
3. Preserve the incumbent `/usr/local/bin/ironkeeper` (SHA256 `750e2255…`).
4. Atomically install the successor over the production path.
5. Restart `ironkeeper.service` only.
6. Verify running identity (`system.status` → commit, variant, executable) and API.
7. Re-verify both historical receipt digests.
8. Hand the interface to the operator for browser acceptance.
9. **Rollback**: restore the preserved `750e2255…` binary, restart
   `ironkeeper.service` only, then re-verify executable digest, MainPID and both
   receipt digests.

## EPICS

Recorded in `EPICS.md` at the repository root.

## Resource settlement

Preserved deliberately:

- Both comparison candidates: predecessor pid `2147832` on 19187, successor pid
  `2411402` on 19188.
- The qualified staging directory
  `/root/ironkeeper-staging/e6435e1a24dc15b88aaf9df68515ef5959c6f22e/`.
- The toolchain: `/opt/nimdeps/jschema`, `/usr/local/bin/nim`, `/tmp/w5tools`.
- The authoritative campaign log
  `/root/irk-m2vh-campaign-e6435e1/campaign.log`.

No broad process kill, filesystem-wide cleanup or `git clean` was performed.

Outstanding background results: **one** — the gate campaign, whose
`gate_storage_non_vacuity`, `gate_requalification_decision` and
`gate_fault_injection` had not reached terminal verdicts. It is durable and
self-continuing; no duplicate campaign was launched.

## Terminal position

Delivery is complete: a qualified-shaped artifact built from the frozen subject
is staged and actually serving on 19188 with its own state, config, runtime,
socket and logs, verified over live HTTP and RPC, and it survives its own
restart with production untouched.

Native qualification is **not** complete: three of the eight mandatory gates had
no terminal result. The honest disposition is therefore

```text
IRONKEEPER_DASHBOARD_VISUAL_HIERARCHY_NATIVE_QUALIFICATION_INCOMPLETE
```

with the campaign identity and continuation procedure recorded in
`03-native-qualification.json`. No gate was waived, no PASS was carried forward
by assumption, and no eight-gate PASS is claimed.
