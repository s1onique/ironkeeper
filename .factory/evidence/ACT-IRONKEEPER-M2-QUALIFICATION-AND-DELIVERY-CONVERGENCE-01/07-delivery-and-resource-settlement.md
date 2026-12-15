# 07 — Delivery and resource settlement

## 1. Terminal disposition

`IRONKEEPER_DIAGNOSTIC_DASHBOARD_READY_FOR_OPERATOR_ACCEPTANCE`

A qualified, staged production executable is running in an isolated
non-authorizing candidate environment and is accessible to the operator.
Browser acceptance is pending operator execution. No production deployment was
authorized or performed.

## 2. What the operator receives

| Item | Value |
|---|---|
| Candidate executable | `/root/ironkeeper-staging/ed9d1adca508b9cab1fb87384a984d79229a2792/ironkeeper` |
| SHA-256 | `4b15eea8a0b28bb10f168aa8b58ce78e20311f7f10bae647c41936fb9f3c29f3` |
| Source commit | `ed9d1adca508b9cab1fb87384a984d79229a2792` |
| Running PID | 2147832 |
| Tunnel | `ssh -N -L 19187:127.0.0.1:19187 root@192.168.50.201` |
| URL | `http://127.0.0.1:19187/` |
| Stop | `kill 2147832` |

## 3. Production conservation

Re-observed at closure and compared with the W0 baseline.

| Item | W0 | Closure | Verdict |
|---|---|---|---|
| `/usr/local/bin/ironkeeper` sha256 | `750e2255…62b9e1` | identical | conserved |
| `ActiveState` | `active` | `active` | conserved |
| `MainPID` | 1012017 | 1012017 | conserved |
| `NRestarts` | 0 | 0 | conserved |
| `ExecMainStartTimestamp` | Mon 2026-12-14 15:26:03 MSK | unchanged | conserved |
| Surface receipt | `09a38300…55f36a` | identical | conserved |
| Diagnostic receipt | `61cbc4a2…ec548f` | identical | conserved |
| Residual-detector record | `9ca2dbe6…27da06c` | identical | conserved |
| Maintenance authority | `868c96cb…e2209781` | identical | conserved |
| Job registry | 4 jobs | 4 jobs | conserved |
| Active worker units | 0 | 0 | conserved |

No production executable replacement, no service restart, no physical device
opening, no diagnostic command, no scanning or waking, no maintenance authority
materialisation, no storage admission, no historical receipt change. Legitimate
external operator activity would have been recorded separately; none changed the
observed identities.

The residual-detector record path is
`/var/lib/ironkeeper/qualification/residual-detectors.record`; its digest is
unchanged from the W0 observation.

## 4. Evidence bundle

`.factory/evidence/ACT-IRONKEEPER-M2-QUALIFICATION-AND-DELIVERY-CONVERGENCE-01/`

```text
00-entry-and-conservation.md
01-mutation-isolation-causal-account.md
02-review-findings.json
03-final-subject-and-gates.json
04-staged-artifact.md
05-served-candidate.md
06-browser-acceptance.md
07-delivery-and-resource-settlement.md
acceptance-results.json
MANIFEST.sha256
```

Raw authoritative logs and existing witness sources are referenced rather than
duplicated, and no retrospective log was manufactured.

## 5. Resource settlement

### Settled (invocation-owned, this ACT)

| Resource | Size | Reason |
|---|---|---|
| `/root/irk-w4b-tmp` | 284 M | seven predecessor-run disposable roots orphaned by the provenance-by-location defect |
| `/root/irk-w1-verify` | 9.5 M | disposable detached worktree used for W1/W2 edits |
| `/root/irk-w1-repro` | 112 M | W1 reproduction sandbox |

The orphaned roots under `/root/irk-w4b-tmp` are exactly the artefacts the
mutation-runner defect produced; their existence was the observed symptom and
they are removed only now that the causal account is recorded.

### Preserved

| Resource | Reason |
|---|---|
| `/root/ironkeeper-staging/ed9d1ad…/` | the single qualified candidate plus MANIFEST, gate matrix, handoff |
| `/root/ironkeeper-staging/0e1393a`, `0ee63130…`, `0f6244f7…`, `1a27e14` | marked SUPERSEDED, retained for inspectability, unauthorized for deployment |
| `/root/irk-w5` | candidate state root, configuration and stop procedure |
| `/root/irk-final-build` | build provenance for the staged executable |
| `/root/irk-w3-campaign-ed9d1ad` | authoritative gate execution logs for the final subject |
| `/root/irk-w4-campaign-4d6b66c` | authoritative terminal logs for the settled predecessor campaign |
| live candidate PID 2147832 | the single operator-accessible instance |

`/root`, `/tmp`, production state and unrelated worktrees were not broadly
cleaned. No destructive recursive deletion was performed against anything other
than the three named invocation-owned trees.

## 6. Outstanding background results

Exactly zero. The only long-running process this ACT owns is the operator
candidate, which is a delivered service, not an outstanding observation. All
qualification campaigns reached their authoritative terminal conclusions before
being relied upon.

## 7. Deployment status

- Production deployment: **pending operator approval**
- Physical commissioning: **pending**
- `GO_OWNERSHIP_SAFETY`: **not claimed by this ACT**

Source qualification is not physical-device acceptance, and this record does not
describe it as such.
