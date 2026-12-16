# W6 — Operator handoff

ACT: `IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01-C1`
Epic: IRK-19
Handoff written against the preview state verified at the close of this ACT:
`irk-c2-final.service` **active**, MainPID `2997135`, `/api/v1/jobs` → HTTP **200**,
`ironkeeper.service` (production) **active**.

## 1. Exact qualified successor source identity

| item | value |
| --- | --- |
| **implementation commit** | **`2df9a0fffbb3c47341cd5611731449c686a7f6d3`** |
| **implementation tree** | **`8457c224b805975d39aac72d61fdb8b5f1007b9e`** |
| commit subject | `dashboard: close residual receipt admission and harden the live qualification oracles` |
| tree state when qualified | clean (`git status --porcelain` = 0 lines) |
| entry head (conserved) | `bf4486cadcd7f08f0fc71aa1dc52dfda3e0ab760` |
| predecessor implementation (conserved) | `91e69ec7ee386b90b8c4c25e4668bc7e88f37290` |
| evidence commit (this ACT, evidence + EPICS + ledger only) | `66d3a6362cdb42765de25b03ecf12774ed1c6fef`, tree `d7b24a32e19a1a91a23c0d1364d5127271fa0ff6` |

The qualified subject is `2df9a0f`. The later evidence commit changes only
`.factory/evidence/…` and `EPICS.md`; no production source file was touched after
the freeze, and the qualified artefact was not rebuilt or restaged.

## 2. Executable SHA-256

| item | value |
| --- | --- |
| **executable SHA-256** | **`f4fefdc0be29f307249180621ea4f55d50d56d47e62eddbb0b0e7e92241ea082`** |
| deployed path | `/usr/local/lib/irk-c2-final/ironkeeper` |
| self-report | `build_variant=production`, `source_commit=2df9a0fffbb3c47341cd5611731449c686a7f6d3`, `source_qualified=true` |
| native linkage | resolves `libblkid.so.1` → `/lib/x86_64-linux-gnu/libblkid.so.1` |
| metadata-writing interfaces | **0** (`blkid_do_wipe`, `blkid_wipe_all` undefined-symbol scan) |
| testing seams | **0** `IRONKEEPER_TEST_TOOL_DIR` occurrences (the test-enabled sibling carries 1 — the non-vacuity control) |
| rollback artefact | `/usr/local/lib/irk-c2-final/ironkeeper.rollback-e0e8ecde` (sha256 `e0e8ecdef161fb2363b394e32199372a9e015fd33e473711b33f255354d5584e`) |

## 3. Preview address

```text
http://127.0.0.1:19188/
```

Operator access:

```sh
ssh -N -o ExitOnForwardFailure=yes -L 19188:127.0.0.1:19188 root@192.168.50.201
```

- unit: `irk-c2-final.service` (contained preview authority; unchanged definition)
- unix control socket: `/run/irk-c2-final/control.sock`
- state root: `/var/lib/irk-c2-final` (the only writable path — ISO05)
- stop procedure: `systemctl stop irk-c2-final.service` (identity-scoped; never
  signal a historical PID)
- rollback: `cp -p /usr/local/lib/irk-c2-final/ironkeeper.rollback-e0e8ecde
  /usr/local/lib/irk-c2-final/ironkeeper && systemctl restart irk-c2-final`
- never touch `ironkeeper.service`, port `9187`, or any production path.

Effective containment at handoff (ISO01–ISO15, `passed: 15  failed: 0`): empty
`CapEff`/`CapBnd`; `NoNewPrivs=1`; 9 seccomp filters; production state
`/var/lib/ironkeeper` masked; production socket `/run/ironkeeper/control.sock`
masked **and refusing a real connection**; `/etc/ironkeeper` masked;
`DevicePolicy=closed` with no device node except `/dev/null`; systemd private and
D-Bus sockets masked; 5 descriptors, none reaching production state/config or a
block device; listener scope only `127.0.0.1:19188`; `ironkeeper.service` still
active. Six dimensions remain `UNSET` and are **not** claimed as hardening:
`ProtectKernelTunables`, `ProtectKernelModules`, `ProtectControlGroups`,
`LockPersonality`, `MemoryDenyWriteExecute`, `RemoveIPC`.

## 4. Native gate results — all eight, at this exact subject

Executed on the laboratory host (`pve`, Linux x86_64) in `/root/irk-succ` under the
pinned toolchain: Nim `2.4.2` (`/root/nim-2.4.2/bin/nim`), nimble `0.26.2`,
`IRK_DEPS_PATH=/opt/nimdeps/jschema/src`, `IRK_BLKID=1`,
`check-jsonschema 0.31.2`, `gitleaks 8.30.1`.

| # | gate | exit | decisive evidence |
| --- | --- | --- | --- |
| 1 | `gate_build_test` | 0 | `gate: PASS build-test`; typecheck main/unit/contract/integration, build, unit, contract, integration, isolation (4 concurrent unit runs, 2 concurrent integration runs) |
| 2 | `gate_schema_drift` | 0 | `gate: PASS schema-drift` |
| 3 | `gate_independent_check` | 0 | 12 metaschema checks; config/report/version/inventory/observation/evidence/schemaindex/validation generators and cross-checks; truncated report exit 5 with no unsupported PASS claim; error report exit 3 |
| 4 | `gate_secret_scan` | 0 | `gate: scanner exit status = 0`, `PASS secret-scan: no findings` |
| 5 | `gate_mutation_isolation` | 0 | 62 controlled witnesses each `the witness failed as expected`; primary tree unchanged before and after |
| 6 | `gate_storage_non_vacuity` | 0 | `27 restored mutation(s) discharged`; restored suite green; accepted executables re-verified; `PASS storage-non-vacuity` |
| 7 | `gate_requalification_decision` | 0 | `passed: 21  failed: 0`; `PASS — the requalification decision is fail-closed` |
| 8 | `gate_fault_injection` | 0 | every injected fault detected by the production gate; 9 controlled secret-scan fixtures; drift/build/validation failure controls exit 1 |

Campaign conclusion: `campaign done 2026-12-16T17:18:29+03:00`, with no `fail`,
`skip` or `notrun` gate line. Raw log:
`w3-gates-campaign.log` (2 100 lines).

## 5. Integrated campaign results — against the served successor

| campaign | result |
| --- | --- |
| surface witnesses | 49 passed / 0 failed |
| arithmetic witnesses | 9 passed / 0 failed (N10 stays `PENDING_GATE`, not PASS) |
| diagnostic population | 55 passed / 0 failed |
| accessibility population | 16 passed / 0 failed |
| reversals / entry points | 23/23 admitted, all discriminated; WR 12/0; inner 13/0 |
| real-HTTP pagination | 23 passed / 0 failed — 2 048 events over 41 pages, field-for-field against the independent fixture, both histograms equal to independently computed expectations, exact decimal LBAs, no duplication or omission, every refusal case |
| checkpoints CP01–CP08 (+CP00c) | 16 passed / 0 failed — containment admission, independent digest agreement, before/after identity, byte stability, historical projection preserved |
| F31 ingestion + recovery | 9 passed / **0 failed** / **1 inconclusive** |
| positive RPC receipts | 27 passed / 0 failed — every request id answered, three receipts verified |
| ISO containment (read-only) | 15 passed / 0 failed |
| restart conservation | substantive projection conserved across a unit restart |

Campaign transcripts: `w4-*.out`, `w4-restart-conservation.txt`,
`w5-entrypoints-*.out` in this directory.

## 6. Canonical acceptance totals

From the reconciled incumbent ledger
(`…C2-FINALIZATION-CONTINUATION-01/acceptance-results.json`, totals computed from the
conditions array by script):

```text
total 33   PASS 32   FAIL 0   BLOCKED 0   NOT_EXECUTED 0   PENDING_OPERATOR 1
```

`C229` is the `PENDING_OPERATOR` condition. **This handoff does not self-attest
C229.** No browser was exercised by this ACT: the supplied screenshots remain
partial predecessor visual evidence, the JavaScriptCore witnesses are not browser
acceptance, and no `B01`–`B24` observation is claimed.

## 7. Remaining operator-only browser observations

The operator owns exactly these, against `http://127.0.0.1:19188/`:

1. Open the dashboard and confirm the served page renders with the successor's
   visual hierarchy (frozen visual design — no redesign is authorised).
2. Exercise the browser interaction dispositions that the JS witnesses cannot
   establish: focus restoration after an asynchronous operation, and the
   reachability/tab-order behaviour in a real browser engine.
3. Record the `B01`–`B24` observations with the exact artefact identity
   `f4fefdc0be29f307249180621ea4f55d50d56d47e62eddbb0b0e7e92241ea082` and then
   disposition `C229` in the canonical ledger.

## 8. What is explicitly NOT authorised or claimed

- **Production deployment is not authorised.** `ironkeeper.service` was not
  restarted, upgraded, replaced or signalled; production jobs, receipts, checkpoints,
  sockets and configuration were not written.
- **No physical SAS qualification was started** in this ACT; no device was opened
  and no privileged worker was launched.
- Terminal disposition for this ACT remains bounded by D1–D4: every agent-owned
  correction and qualification obligation is established with executable evidence,
  and only the operator-owned browser gate (`C229`) remains where permitted.
- Limitations carried openly: `F31-R08` is `INCONCLUSIVE` (request-claim roster
  directory absent, so no conservation is claimed), `PG13` is `NOT_ESTABLISHED` (no
  served job publishes a diagnostic classification), six historical
  trailing-blank-line whitespace occurrences are retained rather than rewritten, and
  the two historical manifest coverage gaps are recorded rather than repaired.
