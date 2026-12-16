# 00 — Entry identity, predecessor settlement and pinned toolchain (W0)

ACT: `ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C1`
Observed: 2026-12-16, against the working repository and the laboratory host
`root@192.168.50.201` (host `pve`, `x86_64`).

Every value below is a direct observation, not a restatement of a report.

## 1. Repository identity (C1-AC01)

| Property | Expected at entry | Observed | Verdict |
|---|---|---|---|
| Branch | `act/ironkeeper-device-ownership-safety-01` | `act/ironkeeper-device-ownership-safety-01` | MATCH |
| HEAD | `096e821b3b15843440a76189490ffe6eb0b5b0f0` | `096e821b3b15843440a76189490ffe6eb0b5b0f0` | MATCH |
| Entry tree | — | `86ca881783ecb7f84e4c9057626db6cb70464978` | RECORDED |
| `schemas` subtree | `05ceda8c2ecc2cee2eba83161fb136f13acef7ca` | `05ceda8c2ecc2cee2eba83161fb136f13acef7ca` | MATCH |
| `tools` subtree | `7a6722738cc6f6718d2a4f7ed5b88a38002c72c5` | `7a6722738cc6f6718d2a4f7ed5b88a38002c72c5` | MATCH |
| Working tree | clean | `git status --porcelain` → empty | MATCH |

Predecessor implementation subject `e6435e1a24dc15b88aaf9df68515ef5959c6f22e`
resolves to tree `c85ef5c906693e8ca0ed059b612597c4cdd604ac`, matching the
authorized predecessor tree. The predecessor also conserves both protected
subtrees (`schemas = 05ceda8c…`, `tools = 7a672273…`), so entry and predecessor
agree on the protected boundary.

HEAD has not advanced beyond the authorized entry commit; no intervening work
needs reconciliation and no reset, rebase or stash was performed.

```
git rev-parse --abbrev-ref HEAD   → act/ironkeeper-device-ownership-safety-01
git rev-parse HEAD                → 096e821b3b15843440a76189490ffe6eb0b5b0f0
git rev-parse HEAD^{tree}         → 86ca881783ecb7f84e4c9057626db6cb70464978
git rev-parse HEAD:schemas        → 05ceda8c2ecc2cee2eba83161fb136f13acef7ca
git rev-parse HEAD:tools          → 7a6722738cc6f6718d2a4f7ed5b88a38002c72c5
git rev-parse e6435e1^{tree}      → c85ef5c906693e8ca0ed059b612597c4cdd604ac
```

## 2. Production baseline (C1-AC02)

| Property | Expected | Observed | Verdict |
|---|---|---|---|
| `/usr/local/bin/ironkeeper` SHA-256 | `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1` | `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1` | MATCH |
| MainPID | 1012017 (historical) | `1012017` | MATCH |
| ActiveState / SubState | running | `active` / `running` | MATCH |
| ExecMainStartTimestamp | — | `Mon 2026-12-14 15:26:03 MSK` | RECORDED |
| ExecStart | config `/etc/ironkeeper/ironkeeper.json` | `{ path=/usr/local/bin/ironkeeper ; argv[]=/usr/local/bin/ironkeeper serve --config /etc/ironkeeper/ironkeeper.json }` | MATCH |
| FragmentPath | — | `/etc/systemd/system/ironkeeper.service` | RECORDED |
| Listener 9187 | pid 1012017 | `LISTEN 127.0.0.1:9187 users:(("ironkeeper",pid=1012017,fd=4))` | MATCH |

Comparison candidates, reobserved from `/proc/<pid>/exe` rather than from a
report:

| Instance | Port | PID | `/proc/<pid>/exe` SHA-256 | Expected prefix | Verdict |
|---|---:|---:|---|---|---|
| Qualified predecessor | 19187 | 2147832 | `4b15eea8a0b28bb10f168aa8b58ce78e20311f7f10bae647c41936fb9f3c29f3` | `4b15eea8` | MATCH |
| Visual hierarchy preview | 19188 | 2411402 | `44300523559b85f5e46213acd3c3307abd1cb1c264de72098c5e98c5d0e94526` | `44300523` | MATCH |

Candidate command lines:

```
2147832 /root/ironkeeper-staging/ed9d1adca508b9cab1fb87384a984d79229a2792/ironkeeper serve --config /root/irk-w5/ironkeeper.json --http-port 19187
2411402 /root/ironkeeper-staging/e6435e1a24dc15b88aaf9df68515ef5959c6f22e/ironkeeper serve --config /root/irk-m2vh/ironkeeper.json --http-port 19188
```

### 2.1 Evidence conservation (authoritative production paths)

| Artefact | Authoritative path | Observed SHA-256 | Expected prefix | Verdict |
|---|---|---|---|---|
| Maintenance authority | `/etc/ironkeeper/maintenance-scope.json` | `868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781` | `868c96cb` | MATCH |
| Detector qualification record | `/var/lib/ironkeeper/qualification/residual-detectors.record` | `9ca2dbe6f7aeb8ba19395c06f7ba1d4398844d3cba58fe1a0f3f7205a27da06c` | `9ca2dbe6` | MATCH |

Maintenance authority validity: `issued_at 2026-12-13T15:36:03Z`,
`expires_at 2026-12-13T23:36:03Z` — **expired** at observation time. The digest
is conserved; no renewal was performed (prohibited by §2.3).

### 2.2 Job registry and worker roster

`/var/lib/ironkeeper/jobs/` contains exactly four jobs:

```
job-20260101T000000Z-9001   (fixture-era)
job-20260101T000000Z-9002   (fixture-era)
job-20261213T153619Z-0001   first physical surface qualification
job-20261214T122710Z-0001   first physical SAS diagnostic
```

The surface job manifest corroborates the authorized acquisition identity:

```json
{"campaign_id":"job-20261213T153619Z-0001","profile":"sas-used-v1",
 "authorized":"true","operation":"media_qualification",
 "policy_version":"irk-media-qualification-policy-1",
 "authority_digest":"868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781",
 "wwn":"naa.5000c50059ad07db","serial":"6XS362L10000B2399EB6"}
```

Live processes at observation time (no worker was spawned by this ACT):

```
1012017  /usr/local/bin/ironkeeper serve --config /etc/ironkeeper/ironkeeper.json
2147832  /root/ironkeeper-staging/ed9d1adca.../ironkeeper serve --config /root/irk-w5/ironkeeper.json --http-port 19187
2411402  /root/ironkeeper-staging/e6435e1a.../ironkeeper serve --config /root/irk-m2vh/ironkeeper.json --http-port 19188
4127354 / 4128312 / 4130811 / 4131141 / 4132575 / 4132802   ironkeeper-fixture serve (ports 9189–9194, pre-existing)
```

No new job was submitted, no physical device was opened and no worker was
created during W0.

### 2.3 Outstanding qualification processes

At observation time no gate campaign process remained: the predecessor campaign
had reached its terminal line (§3). The only `irk`-owned long-lived processes are
the three `serve` instances above plus six pre-existing fixture instances.

### 2.4 Stage directories

```
/root/ironkeeper-staging/e6435e1a24dc15b88aaf9df68515ef5959c6f22e/
    ironkeeper                         (only file; no MANIFEST, no HANDOFF)
/root/ironkeeper-staging/ed9d1adca508b9cab1fb87384a984d79229a2792/
    ironkeeper, ironkeeper-reinterpret, interpretation.json,
    original-receipt-immutable-copy.json, reconciled-candidate-residual-detectors.record,
    gate-matrix.json, MANIFEST.sha256, HANDOFF.md
```

## 3. Predecessor gate campaign settlement (C1-AC03)

Campaign: `/root/irk-m2vh-campaign-e6435e1/`
Log: `campaign.log` (251 928 bytes, SHA-256
`8f7465ca199eb258dafa7572cba3393061fed584b6513b3652876835728e8402`).

| Property | Observed |
|---|---|
| Subject | `e6435e1a24dc15b88aaf9df68515ef5959c6f22e` (`campaign start … subject=`) |
| Started | `2026-12-16T03:16:02+03:00` |
| Terminal line | `campaign done 2026-12-16T04:18:56+03:00` |
| Worktree | `/root/irk-m2vh-e6435e1` |
| Compiler | **Nim 2.2.4** — `Hint: used config file '/root/nim-2.2.4/config/nim.cfg'` |
| Environment | `IRK_DEPS_PATH=/opt/nimdeps/jschema/src`, `IRK_BLKID=1` |

Per-gate terminal exits as recorded in `campaign.log`:

| Gate | First exit | Finish | Resolution |
|---|---|---|---|
| `gate_build_test` | rc=0 | 03:19:12 | PASS_EXECUTED |
| `gate_schema_drift` | rc=0 | 03:19:14 | PASS_EXECUTED |
| `gate_independent_check` | **rc=1** | 03:19:14 | `gate: FAIL independent-validator: executable not found: check-jsonschema` |
| `gate_secret_scan` | **rc=1** | 03:19:14 | `gate: FAIL secret-scan: scanner is missing or not executable: gitleaks` |
| `gate_mutation_isolation` | rc=0 | 03:20:45 | PASS_EXECUTED (13 checks) |
| `gate_storage_non_vacuity` | rc=0 | **04:18:54** | PASS_EXECUTED |
| `gate_requalification_decision` | rc=0 | 04:18:55 | PASS_EXECUTED |
| `gate_fault_injection` | rc=0 | 04:18:56 | PASS_EXECUTED — `passed: 21 failed: 0` |

The two rc=1 exits were **tool-resolution failures in the invocation**, not
product failures. They were re-executed with explicit tool paths:

- `gate_independent_check.rerun.log` → `gate: PASS independent-check`
- `gate_secret_scan.rerun2.log` → `gate: PASS secret-scan: no findings`
  (`380 commits scanned`, `~13929543 bytes (13.93 MB)`, `no leaks found`)

Settlement of the three previously unsettled gates:

```
gate_storage_non_vacuity        → rc=0 at 2026-12-16T04:18:54+03:00   (terminal)
gate_requalification_decision   → rc=0 at 2026-12-16T04:18:55+03:00   (terminal)
gate_fault_injection            → rc=0 at 2026-12-16T04:18:56+03:00   (terminal)
```

**Label applied to the whole campaign:**

```
HISTORICAL_COMPILER_2_2_4_EVIDENCE
NOT_APPLICABLE_TO_PINNED_2_4_2_QUALIFICATION
```

The campaign subject is the predecessor commit, its compiler is 2.2.4, and its
two rc=1 tool-resolution exits are preserved as first-attempt outcomes rather
than erased. None of these eight outcomes can be carried into the final
qualification of the corrected subject.

### 3.1 Consequence for the predecessor evidence record (F09 input)

The predecessor evidence committed at `096e821` (file timestamps 04:02) states
`storage_non_vacuity = IN_PROGRESS_NO_TERMINAL_RESULT` and
`requalification_decision / fault_injection = NOT_STARTED`, and states that "six
gates have terminal results". At authoring time (04:02) that was true; the
campaign reached its terminal line at 04:18:56, sixteen minutes later. The
statement is therefore **stale, not fabricated** — a timestamp-boundary defect in
the record, not a false claim about execution. It is superseded here by the
terminal exits above, and the raw log is preserved unedited.

The predecessor record's "five versus six terminal gate results" assertion is
reconciled by the table above: the campaign produced eight terminal exits, of
which six were rc=0 on the first attempt and two were rc=1 on tool resolution and
rc=0 on explicit re-execution.

## 4. Pinned toolchain (C1-AC04)

| Requirement | Observed | Verdict |
|---|---|---|
| Nim 2.4.2 | `/root/irk-c2/nim/nim/nim-2.4.2/bin/nim` → `Nim Compiler Version 2.4.2 [Linux: amd64]`, `Compiled at 2026-11-13` | AVAILABLE |
| Nim 2.4.2 digest | `c03003752b4dba5bae4b9a6f8807dbf8961a92650815093cef6c1ab72966b006` | RECORDED |
| ORC | `ironkeeper.nimble` invokes every compile step with `--mm:orc`; the pin is in the repository contract and was not modified | MATCH |
| Dependencies | `IRK_DEPS_PATH=/opt/nimdeps/jschema/src`; that root contains `jschema.nim` and `jschema/`, which is what `import jschema` resolves to (`src/ironkeeper/contracts/validator.nim:39`, `src/ironkeeper/qualification/providers.nim:18`) | VERIFIED IMPORT ROOT |
| `check-jsonschema` 0.31.2 | `/tmp/w5tools/check-jsonschema` (wrapper exec'ing `python3 -m check_jsonschema`), `--version` → `python -m check_jsonschema, version 0.31.2`, SHA-256 `3fc0916868904cdd9fdd7950f1e4728083a000a395e357753fea9b3b7013c95f` | AVAILABLE |
| `gitleaks` 8.30.1 | `/tmp/w5tools/gitleaks`, `version` → `8.30.1`, SHA-256 `88f91962aa2f93ac6ab281d553b9e125f5197bbbce38f9f2437f7299c32e5509` | AVAILABLE |
| `IRK_BLKID=1` | `tools/build.sh` honours it (lines 58–68, 310); the predecessor campaign exported it | AVAILABLE |

Environment deviations recorded, not resolved by substitution:

- the host default `nim` on PATH is `/usr/local/bin/nim` = **2.2.4**. The pinned
  2.4.2 compiler exists but is **not** the default resolution. Every subsequent
  gate invocation must therefore put `/root/irk-c2/nim/nim/nim-2.4.2/bin` first
  on PATH; a bare `nim` would silently reproduce the F01 defect.
- the two validators live in `/tmp/w5tools`, an invocation-owned directory from
  an earlier ACT. `gate_secret_scan.sh:37` tests `[ -x "$GITLEAKS" ]` against the
  value it is given, so `GITLEAKS` must be passed as an absolute path.

No global package was installed, no toolchain pin was modified and no alternative
dependency manager was introduced.

## 5. W0 acceptance state

```
C1-AC01 ENTRY_IDENTITY_RECONCILED            PASS
C1-AC02 PRODUCTION_BASELINE_REOBSERVED       PASS
C1-AC03 PREDECESSOR_CAMPAIGN_RECONCILED      PASS
C1-AC04 PINNED_TOOLCHAIN_ESTABLISHED         PASS
```

Underlying execution evidence: the SSH observations quoted verbatim in §1–§4
(`sha256sum`, `systemctl show`, `ss -lntp`, `/proc/<pid>/exe`, `nim --version`,
`check-jsonschema --version`, `gitleaks version`, `grep` of `campaign.log`).

## 6. Environment deviation carried forward

The SSH transport to `root@192.168.50.201` requires the forwarded agent socket
(`SSH_AUTH_SOCK=/private/tmp/com.apple.launchd.LRR0BiG0mj/Listeners`); direct
key-file loading is refused by the execution sandbox
(`Load key ".../id_rsa": Operation not permitted`). This is an environment
property of the execution session, not a product defect, and it is recorded so
that a later continuation can reproduce the observations without re-diagnosing
the transport.
