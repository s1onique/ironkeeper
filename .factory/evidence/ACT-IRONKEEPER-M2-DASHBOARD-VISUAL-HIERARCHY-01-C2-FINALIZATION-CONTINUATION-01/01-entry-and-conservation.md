# W0 — Entry reconciliation and conservation

ACT: ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2-FINALIZATION-CONTINUATION-01
Parent: ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2-FINALIZATION
Observed: 2026-12-16 (lab host clock 2026-12-16T09:11:46Z)
Phase status: W0 COMPLETE

## Entry identity (actual, resolved from Git)

| Fact | Expected by ACT | Observed | Verdict |
|---|---|---|---|
| HEAD | prefix `bd7c251` | `bd7c251b70e43e3986747ba92989a32c59aa41db` | match |
| HEAD tree | — | `b8d84399c867be055cbc3fb32827d3e2fb0d1f48` | recorded |
| Branch | `act/ironkeeper-device-ownership-safety-01` | `act/ironkeeper-device-ownership-safety-01` | match |
| Historical subject | `e819ccb105db968a890756605e3f128442d44540` | present; `merge-base --is-ancestor` = true | ancestor |
| Historical tree | `72aef7573aa33a017e0bbf06748b84f3dcaa17db` | `72aef7573aa33a017e0bbf06748b84f3dcaa17db` | match |

HEAD did not advance beyond the expected prefix, so no advance reconciliation
was required. Two evidence-only commits sit between the historical subject
and HEAD: `cc16155` (w6 eight-gate record) and `bd7c251` (w7 staged/served).

## Dirty worktree conservation

21 paths, exactly as the ACT reported: 14 modified tracked, 7 untracked, none
staged, worktree `git diff --check` clean. Blob identities of the actual bytes;
nothing was reset, stashed, rebased or rewritten.

| Blob | Path |
|---|---|
| `bc192606337ef9d9407c3a0b01e1dfb8b7ca3fc4` | .factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2/08-artifact-and-served-candidate.md |
| `5cf66c0eea12186801eec1dd5a7c444b89509dd6` | .factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2/09-browser-and-handoff.md |
| `19159be3956a76895be2f611ba3c0bd2ef739fca` | src/ironkeeper/service/dashboard.nim |
| `9b0a074ebf2380f7004eb12e4cd3f7e35f098427` | tests/operational/dashboard_witness/diagnostic_witness.js |
| `a544a8cfe2957d3f1f861a1569865b3d892a70e9` | tests/operational/dashboard_witness/extract_dashboard_asset.py |
| `44268707859379d0365a93fd1a40f49f82823931` | tests/operational/dashboard_witness/run_accessibility_witness.sh |
| `5d905f14b03c10bbad8378455863197242130f52` | tests/operational/dashboard_witness/run_arithmetic_witness.sh |
| `508edc56cabc89384271b2fa11ef8dbde8cef3b1` | tests/operational/dashboard_witness/run_diagnostic_witness.sh |
| `cdb132387eb5976afd7faa10f0f5b3c6533f27fc` | tests/operational/dashboard_witness/run_pagination_http_campaign.py |
| `0a6216ecb9abb635adbb7b3b3c8b515530787d0d` | tests/operational/dashboard_witness/run_reversals.sh |
| `5756fb9d8915c2ccaefa5ab34ba62eb045f0959b` | tests/operational/dashboard_witness/run_surface_witness.sh |
| `8e7511ea766a650da8aee9b3c4eb9d03546d9458` | tests/operational/dashboard_witness/surface_witness.js |
| `b65508cc816cd8598c719609ea6561d23f6609b1` | tests/operational/dashboard_witness/witness_runner.py |
| `c4eb65480cc629b3fc33148dec4dd504896bb45f` | tests/unit/dashboard_operation_tests.nim |
| `55e0d3a19eabacefe422f0ee22811c94dc817de1` | .factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2-FINALIZATION/01-review-dispositions.json |
| `5959c51d9f1810581120882909c435235d5394db` | .factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2-FINALIZATION/acceptance-results.json |
| `6b8fc79b39f878ed03b670105765d8f964608690` | tests/operational/dashboard_witness/expected-accessibility.txt |
| `d41cdc09f6c41cf9867c5e47ad8655fa9c6e77e0` | tests/operational/dashboard_witness/expected-arithmetic.txt |
| `d1f3940c6a94d52448925918f0386e81f8d6e61a` | tests/operational/dashboard_witness/expected-diagnostic.txt |
| `92732fcd5bbf90f172e2cebff17dae4a7b644407` | tests/operational/dashboard_witness/expected-reversals.txt |
| `be452b55e29f750ed676b589f88908079361baa7` | tests/operational/dashboard_witness/expected-surface.txt |

The ACT's expected path list reconciles exactly against actual status: no
unexpected paths were present and none was discarded.

## Production baseline (observed directly, not from candidate copies)

| Item | Expected by ACT | Observed | Verdict |
|---|---|---|---|
| Executable SHA-256 | `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1` | identical | match |
| Size / mtime | — | 3729192 bytes, 2026-12-14 15:26:03 +0300 | recorded |
| Service | `ironkeeper.service` | `active`/`running`, `FragmentPath=/etc/systemd/system/ironkeeper.service` | match |
| ExecStart | `serve --config /etc/ironkeeper/ironkeeper.json` | `/usr/local/bin/ironkeeper serve --config /etc/ironkeeper/ironkeeper.json` | match |
| MainPID | 1012017 (not process authority) | 1012017; `ActiveEnterTimestamp=2026-12-14 15:26:03 MSK` | recorded |
| HTTP | `127.0.0.1:9187` | LISTEN 127.0.0.1:9187 owned by pid 1012017 | match |
| State / config | `/var/lib/ironkeeper` / `/etc/ironkeeper` | both present; state dirs `jobs executables qualification requests run staging` | match |
| Control socket | `/run/ironkeeper/control.sock` | `srw------- root root`, created 2026-12-14 15:26 | match |

Registry roster actually present: `job-20261213T153619Z-0001` (10 members
including `attestation-job-20261213T153619Z-0001-8:144`, `checkpoint.json`,
`terminal.json`), `job-20261214T122710Z-0001` (8 members incl.
`terminal.json`), `job-20260101T000000Z-9001`, `job-20260101T000000Z-9002`
(`job.json` only — synthetic placeholders). Historical failed
`ironkeeper-job-*` units are retained but are not process authority.

## Protected evidence (original production files, hashed in place)

| Object | Path | Expected | Observed | Verdict |
|---|---|---|---|---|
| Surface receipt | jobs/job-20261213T153619Z-0001/terminal.json | `09a38300…f36a` | identical | match |
| Diagnostic receipt | jobs/job-20261214T122710Z-0001/terminal.json | `61cbc4a2…548f` | identical | match |
| Surface checkpoint | jobs/job-20261213T153619Z-0001/checkpoint.json | `8cc1cbd8…0e0e` | identical | match |
| Seven-entry detector record | qualification/residual-detectors.record | `9ca2dbe6…a06c` | identical | match |
| Expired maintenance authority | jobs/job-20261213T153619Z-0001/authority.json | `868c96cb…9781` | identical | match |

No protected object was modified, no device was opened and no physical
telemetry was acquired.

## Preview candidate identity

| Fact | Expected by ACT | Observed | Verdict |
|---|---|---|---|
| Unit | `irk-c2-final.service` | same, `active`/`running` | match |
| Port | 19188 | LISTEN 127.0.0.1:19188, pid 2686081 | match |
| Executable | relocated below `/usr/local/lib/irk-c2-final/` | `/usr/local/lib/irk-c2-final/ironkeeper`, digest `f1734ab9…da1f` | match |
| Run identity | `irk-c2final` UID 997 / GID 989 | `Uid: 997`, `Gid: 989` | match |
| Capabilities | empty | `CapEff: 0000000000000000` | match |
| NoNewPrivs / Seccomp | present | `NoNewPrivs: 1`, `Seccomp: 2` | match |
| Unit hardening | — | `ProtectSystem=strict`, `ReadWritePaths=/var/lib/irk-c2-final`, `NoNewPrivileges=yes` | recorded |
| Port 19187 | retired — verify, do not restart | no listener on 19187 | confirmed retired |

## Partial acceptance matrix — preserved as historical

The parent's partial matrix (16 PASS, 2 FAIL, 14 NOT_EXECUTED,
1 PENDING_OPERATOR) is retained unchanged under
`.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2-FINALIZATION/`.
It is historical, not authoritative final acceptance. The unsupported
C214 / C216 / C217 claims are withdrawn pending actual evidence: C214 is
re-decided in W2, C216/C217 in W3, and the superseding C201–C233 matrix is
regenerated in W6.

The eight-gate PASS at `e819ccb` under Nim 2.4.2 is accepted as historical,
subject-bound evidence after this reconciliation. It was not re-run in W0 and
does not extend to uncommitted successor changes.

## Exit

Entry reconciled; dirty work conserved byte-for-byte; production baseline
observed directly; predecessor qualification conserved; candidate containment
identity matches expectation. W0 exit met — proceeding to W1 (F23, F28).

