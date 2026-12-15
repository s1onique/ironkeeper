# 00 — Entry reconciliation and conservation

Subject: `ACT-IRONKEEPER-M2-QUALIFICATION-AND-DELIVERY-CONVERGENCE-01`
Entry disposition carried in: `IRONKEEPER_DIAGNOSTIC_DASHBOARD_NATIVE_QUALIFICATION_INCOMPLETE`

## 1. Repository entry identity

| Item | Observed |
|---|---|
| Branch | `act/ironkeeper-device-ownership-safety-01` |
| Entry HEAD | `4d6b66c6e8e804a214557c7f5ccacdd736188051` |
| Entry tree | `91c393aee8fb180b477231dd8785300f211d0142` |

The four frozen subtree identities were reconciled **through Git**, not from
the ACT document's assertions. All four prefixes matched the declared values:

| Subtree | Declared | Observed at entry |
|---|---|---|
| src | `dae65b77` | `dae65b77` |
| tests | `7b1c1e96` | `7b1c1e96` |
| schemas | `05ceda8c` | `05ceda8c` |
| tools | `8bd97880` | `8bd97880` |

`ENTRY_IDENTITY_RECONCILED`.

## 2. Existing campaign settlement

Campaign: `/root/irk-w4-campaign-4d6b66c`

Supervisor state file recorded `CAMPAIGN_DONE` with `clean_before yes` and
`clean_after yes`. The subordinate `gate_storage_non_vacuity.sh` run reached a
terminal, non-synthetic conclusion:

| Field | Value |
|---|---|
| Exit status | `0` |
| Wall time | 58 m 32 s |
| Mutations retired | 27 |
| Verdict | PASS |

This **corrects the predecessor disposition**. The predecessor recorded
`storage-non-vacuity = UNOBSERVED`; the authoritative terminal output shows the
gate actually *executed and passed*. An absence of `FAIL` lines was not treated
as PASS: the pass is carried by the gate's own exit status and its
restoration/mutation accounting, which were read from its terminal output.

No duplicate campaign was launched. `EXISTING_CAMPAIGN_RECONCILED`,
`NO_DUPLICATE_CAMPAIGN`.

## 3. Predecessor qualification matrix

Reconciled from retained authoritative evidence. The six successful gates were
**not** re-executed merely to establish W0.

| Gate | Predecessor state |
|---|---|
| `gate_build_test.sh` | PASS |
| `gate_schema_drift.sh` | PASS |
| `gate_independent_check.sh` | PASS |
| `gate_secret_scan.sh` | PASS |
| `gate_requalification_decision.sh` | PASS |
| `gate_fault_injection.sh` | PASS |
| `gate_mutation_isolation.sh` | **FAIL** |
| `gate_storage_non_vacuity.sh` | **PASS** (predecessor said UNOBSERVED — corrected here) |

`PREDECESSOR_GATE_MATRIX_ESTABLISHED`.

## 4. Pinned environment preflight

Validated by executing the actual binaries, not by reading configuration:

| Component | Observed | Required |
|---|---|---|
| Platform | Linux amd64 | Linux amd64 |
| Nim | 2.4.2 | 2.4.2 (no 2.2.4 substitution) |
| GC | ORC | ORC |
| check-jsonschema | 0.31.2 | 0.31.2 |
| gitleaks | 8.30.1 | 8.30.1 |
| jschema include | `/opt/nimdeps/jschema/src` | same |
| Native production qualification | `IRK_BLKID=1` | same |

`PINNED_ENVIRONMENT_AVAILABLE`.

## 5. Production baseline (entry observation)

| Item | Observed at entry | Observed at closure |
|---|---|---|
| `/usr/local/bin/ironkeeper` sha256 | `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1` | identical |
| `ironkeeper.service` ActiveState | `active` | `active` |
| `MainPID` | `1012017` | `1012017` |
| `NRestarts` | `0` | `0` |
| `ExecMainStartTimestamp` | Mon 2026-12-14 15:26:03 MSK | unchanged |
| Surface receipt `job-20261213T153619Z-0001` | `09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a` | identical |
| Diagnostic receipt `job-20261214T122710Z-0001` | `61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f` | identical |
| Residual-detector record | `9ca2dbe6f7aeb8ba19395c06f7ba1d4398844d3cba58fe1a0f3f7205a27da06c` | identical |
| Maintenance authority | `868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781` | identical |
| Job registry population | 4 jobs | 4 jobs |
| Active worker units `ironkeeper-job-*` | 0 | 0 |

Digests are compared as byte identities. Receipt existence alone was never
treated as digest conservation. Production was never restarted, replaced or
written to during this ACT. `PRODUCTION_BASELINE_DIGESTS_OBSERVED`.

Residual-detector record location:
`/var/lib/ironkeeper/qualification/residual-detectors.record`.
