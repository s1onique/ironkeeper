# W3 — Freeze and qualify the successor

ACT: `IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01-C1`
Epic: IRK-19

## Subject

| item | value |
| --- | --- |
| implementation commit | `2df9a0fffbb3c47341cd5611731449c686a7f6d3` |
| tree | `8457c224b805975d39aac72d61fdb8b5f1007b9e` |
| commit subject | `dashboard: close residual receipt admission and harden the live qualification oracles` |
| tree state at qualification | clean (`git status --porcelain` = 0 lines) |
| entry head (conserved) | `bf4486cadcd7f08f0fc71aa1dc52dfda3e0ab760` |
| predecessor implementation | `91e69ec7ee386b90b8c4c25e4668bc7e88f37290` |

The subject was transferred from the workstation as a Git bundle
(`git bundle create … HEAD`, verified `The bundle records a complete history`),
fetched on the laboratory host as `HEAD:refs/heads/successor` and checked out.
The bundle's only recorded ref is `HEAD`; a fetch naming `refs/heads/successor`
in the *bundle* fails, which is the transfer defect observed earlier — it was an
argument error, not a repository defect.

## Qualification environment (laboratory host `root@192.168.50.201`, host `pve`)

| item | value |
| --- | --- |
| workspace | `/root/irk-succ` |
| kernel | `Linux 7.0.2-6-pve x86_64` |
| Nim (pinned) | `/root/nim-2.4.2/bin/nim` — `Nim Compiler Version 2.4.2 [Linux: amd64]` |
| Nimble (pinned) | `/root/nim-2.4.2/bin/nimble` — `nimble v0.26.2 compiled at 2026-11-13 06:38:39` |
| dependencies | `IRK_DEPS_PATH=/opt/nimdeps/jschema/src` |
| validator | `/root/irk-qual-tools/check-jsonschema` — `python -m check_jsonschema, version 0.31.2` |
| secret scanner | `/root/irk-qual-tools/gitleaks` — `8.30.1` |
| native backend | `IRK_BLKID=1` |

A provenance capture taken from a shell *without* the pinned `PATH` reported the
system `Nim Compiler Version 2.2.4`; that line is an artefact of the capturing
shell, not of the campaign. The corrected capture records the pinned toolchain by
absolute path and the resolver target (`nim_on_campaign_path=/root/nim-2.4.2/bin/nim`).
The campaign header itself records `nim=Nim Compiler Version 2.4.2 [Linux: amd64]`.

## Gate campaign

Command (single sequential campaign, `/root/irk-w3-campaign/run.sh`):

```sh
cd /root/irk-succ
export PATH=/root/nim-2.4.2/bin:/root/irk-qual-tools:$PATH
export IRK_DEPS_PATH=/opt/nimdeps/jschema/src
export IRK_BLKID=1
export GITLEAKS=/root/irk-qual-tools/gitleaks
export IRK_VALIDATOR=/root/irk-qual-tools/check-jsonschema
for g in gate_build_test gate_schema_drift gate_independent_check gate_secret_scan \
         gate_mutation_isolation gate_storage_non_vacuity \
         gate_requalification_decision gate_fault_injection; do
  bash tools/$g.sh
done
```

Raw log: `w3-gates-campaign.log` (2 100 lines, sha256
`161d94c6b0ae6eacc9b19f72cb1fe2ab3d29ab369699bbf81c57b106d2ff2c16`).

| # | gate (exact incumbent name) | exit | end (host time) | decisive evidence in the raw log |
| --- | --- | --- | --- | --- |
| 1 | `gate_build_test` | 0 | 16:17:55 | `gate: PASS build-test`; typecheck main/unit/contract/integration, `build`, `test-unit`, `test-contract`, `test-integration`, `test-isolation` (4 concurrent unit runs, 2 concurrent integration runs) |
| 2 | `gate_schema_drift` | 0 | 16:17:56 | `gate: ok schema-drift`, `gate: PASS schema-drift` |
| 3 | `gate_independent_check` | 0 | 16:18:03 | 12 metaschema checks; config/report/version/inventory/observation/evidence/schemaindex/validation generators and cross-checks; `truncated-report` (no unsupported PASS claim, truncation marked, exit 5); `error` (exit 3); `gate: PASS independent-check` |
| 4 | `gate_secret_scan` | 0 | 16:18:04 | `gate: scanner exit status = 0`, `gate: PASS secret-scan: no findings` |
| 5 | `gate_mutation_isolation` | 0 | 16:19:38 | 62 controlled cases each `the witness failed as expected`; `primary-tree-unchanged-before/after`; exit 0 |
| 6 | `gate_storage_non_vacuity` | 0 | 17:18:27 | `selection (complete inventory: every phase of this gate is selected)`; `mutations-retired (27 restored mutation(s) discharged)`; `restored-implementation (the suite is green)`; `accepted-executable-ironkeeper (sha256 e452f36…)`; `accepted-executable-ironkeeper-testing (sha256 a12e0838…)`; `restored-binaries`; `gate: PASS storage-non-vacuity` |
| 7 | `gate_requalification_decision` | 0 | 17:18:28 | `passed: 21  failed: 0`; `RESULT: PASS — the requalification decision is fail-closed` |
| 8 | `gate_fault_injection` | 0 | 17:18:29 | gate scripts present and executable; `no continue-on-error in the gate scripts`; 9 controlled secret-scan fixtures; schema-drift, build-test and independent-check failure controls all exit 1 |

Campaign conclusion line: `campaign done 2026-12-16T17:18:29+03:00`.
No gate reported `fail`, `skip` or `notrun`
(`grep -E "^gate: (fail|skip|notrun)"` → `NO_FAIL_SKIP`).

Note on digests: `gate_storage_non_vacuity` records the digests of the executables
*it* rebuilt inside its own mutation-restore cycle (`e452f36…`, `a12e0838…`). The
delivered production-profile candidate built afterwards from the clean tree at the
same commit is `f4fefdc0…` (below). The two digests belong to two different build
invocations; neither is presented as the other.

## Production-profile candidate (no test seams)

```sh
cd /root/irk-succ
IRK_QUALIFIED_BUILD=1 IRK_BLKID=1 tools/build.sh
```

Decisive build lines (`w3-production-build.log`, sha256
`f76350e212c810167bf6ffa12b8a606c01e2f48aa6bc7b83478dee18e24f208d`):

```text
==> libblkid backend requested: header , library -lblkid
==> embedded source subject: 2df9a0fffbb3c47341cd5611731449c686a7f6d3 (qualified=1, dirty=0)
==> building src/ironkeeper.nim -> build/ironkeeper
==> building src/ironkeeper.nim -> build/ironkeeper-testing
==> build complete
```

| property | observed value |
| --- | --- |
| executable | `/root/irk-succ/build/ironkeeper` |
| **executable SHA-256** | **`f4fefdc0be29f307249180621ea4f55d50d56d47e62eddbb0b0e7e92241ea082`** |
| test-enabled sibling SHA-256 | `62d62de613ed9d19d5de24a40a1518bfc550a73732f03bf56e1bc0b861d8a2d4` |
| file type | `ELF 64-bit LSB pie executable, x86-64, dynamically linked, not stripped` |
| native linkage | `libblkid.so.1 => /lib/x86_64-linux-gnu/libblkid.so.1` |
| metadata-writing interfaces referenced | `0` (`blkid_do_wipe`, `blkid_wipe_all` undefined-symbol scan) |
| self-reported variant | `build_variant=production`, `source_commit=2df9a0fffbb3c47341cd5611731449c686a7f6d3`, `source_qualified=true` |
| test seam presence | production `IRONKEEPER_TEST_TOOL_DIR` = 0 occurrences; testing build = 1 |

The seam scan is the non-vacuity control for "no testing seams": the same probe
finds the seam in `build/ironkeeper-testing`, so a zero count in the production
artefact is an observation about that artefact, not a probe that cannot see seams.

## Verdict

All eight mandatory incumbent gates were executed against the exact committed
subject `2df9a0f` and each terminated with exit 0; the production-profile candidate
without testing seams was built from that clean tree, its SHA-256 recorded, and its
native linkage and detector applicability verified on the artefact itself.
W3 is established. Staging (W4) proceeds on this exact artefact.

## Provenance files

| file | sha256 |
| --- | --- |
| `w3-gates-campaign.log` | `161d94c6b0ae6eacc9b19f72cb1fe2ab3d29ab369699bbf81c57b106d2ff2c16` |
| `w3-production-build.log` | `f76350e212c810167bf6ffa12b8a606c01e2f48aa6bc7b83478dee18e24f208d` |
| `w3-provenance.txt` | `1595db4de7a5ac0419e9cf1de4b907b91a028b78f99b3752c2312bda11bad3c9` |

These are copies of the laboratory-host files under `/root/irk-w3-campaign/`; the
host originals remain in place. A digest here is an integrity check of the copy,
not proof of who produced it.
