# W0 — finalization-c1 reconciliation

Captured 2026-12-14T10:5xZ against the entry worktree on the workstation and a
fresh invocation-owned Linux tree on `root@192.168.50.201`. Every identity below
was re-observed in this session, not inherited from the predecessor note.

## Entry and predecessor custody

```text
branch=act/ironkeeper-device-ownership-safety-01
head=e7ccfc70a32e0321bc214f666e3ddd48bd408b20
tree=c111e0bb4b962b7da6c9d9866e67ee17a864b616
worktree=clean (git status --porcelain=v1 empty)
predecessor_implementation=6c707c1abc1d2eb7cf4ec499e112813300f7b474
predecessor_tree=12c8bea0f9cd5fc2f95712fd2819b9e03fbd4f91  (direct parent of HEAD)
```

## Staged executable, staged detector record, deployed incumbent

```text
staged_executable=/root/irk-stage/final-6c707c1/ironkeeper
staged_executable_sha256=a11c3a50d984d98f5b0cefd1aea378a219f8df77d0007e44b2f9d853d48a5070
staged_executable_size=3697168
staged_detector_record=/root/irk-stage/final-6c707c1/residual-detectors.record
staged_detector_record_sha256=9ca2dbe6f7aeb8ba19395c06f7ba1d4398844d3cba58fe1a0f3f7205a27da06c
staged_detector_record_size=919
staged_detector_record_content=ironkeeper-qualification-record\t1 + 7 qualification lines
deployed_incumbent=/usr/local/bin/ironkeeper
deployed_incumbent_sha256=107a3dadb740850ce7a169769c5a192e5ce4978ecf33e0a8cdecd8e23d332303
deployed_service=ironkeeper.service active/running MainPID=369830 InvocationID=a0cceda3084045b7ba5edb2eeb21a9c9
```

Neither the staged artefact nor the deployed incumbent was replaced, restarted or
modified. No deployment and no physical-device operation was performed.

## Toolchain pin — reconciled, then exercised through the incumbent mechanism

| Source | Value |
|---|---|
| `.github/workflows/ci.yml` → `env.NIM_VERSION` | `2.4.2` |
| `.github/workflows/ci.yml` → `NIM_SHA256_AMD64` | `0ee5b16e81852a956d4fddb4aa44b5958c645c992132fa43be45f489573ee325` |
| `.github/workflows/ci.yml` → `NIM_SHA256_ARM64` | `58e86d84e679d003ec04320b2411cd10aefd942132f9eaf6c583012b22be3595` |
| `tools/install_nim_toolchain.sh` default | `2.4.2` |
| `tools/verify_nim_toolchain.sh` default | `2.4.2` |

Installed side-by-side, invocation-owned, with the incumbent acquisition script
(`RUNNER_TEMP=/root/irk-c1/tmp bash tools/install_nim_toolchain.sh`):

```text
nim_version=2.4.2
Nim Compiler Version 2.4.2 [Linux: amd64]
install_exit=0
nim_bin=/root/irk-c1/tmp/nim/nim-2.4.2/bin
```

The preinstalled laboratory compiler was not replaced and the pinned tarball was
digest-verified by the script before extraction.

## Environment — reconciled, and the missing prerequisites supplied locally

The laboratory host is a Proxmox node: no GitHub Actions runner, no `git`, no
`gitleaks`, no `check-jsonschema`, and no `pip`/`ensurepip`. Nothing was installed
globally on the hypervisor; every prerequisite was supplied inside the
invocation-owned root `/root/irk-c1`:

```text
git        2.47.3   extracted from the Debian package into /root/irk-c1/sysroot (dpkg -x, no dpkg -i)
gitleaks   8.30.1   /root/irk-c1/bin/gitleaks, sha256 551f6fc8… verified before extraction
nim        2.4.2    /root/irk-c1/tmp/nim/nim-2.4.2/bin via tools/install_nim_toolchain.sh
repo       /root/irk-c1/repo  clone of the entry history from an invocation-owned bundle
```

## The six unresolved mandatory gates — re-observed at the entry subject

| Gate | Exit | Observation |
|---|---|---|
| `gate_requalification_decision.sh` | 0 | **PASS** — `passed: 21 failed: 0`, `RESULT: PASS — the requalification decision is fail-closed`, once `git` is available. The predecessor's failure was the absent `git`, not the decision. |
| `gate_secret_scan.sh` | 0 | **PASS** — pinned scanner 8.30.1, `334 commits scanned`, `no leaks found`, `gate: PASS secret-scan: no findings`. The predecessor's failure was the absent scanner. |
| `gate_independent_check.sh` | 1 | **prerequisite unmet** — `gate: FAIL independent-validator: executable not found: check-jsonschema`. The independent validator is still not provisioned. |
| `gate_storage_non_vacuity.sh` | 1 | **reproduced failure, not an environment excuse** — the gate stops before any mutation verdict with `rm: cannot remove '/tmp/tmp.yVkJxTuJNJ/nimcache': Directory not empty`, exit 1, at the first phase after `gate: ok primary-tree-unchanged-before`. Reproduced twice on a fresh tree, so the predecessor's classification is confirmed as a reproduced gate-lifecycle defect requiring a root cause (W5). |
| `gate_fault_injection.sh` | 0 | **PASS** — `passed: 19 failed: 0`, `RESULT: PASS — every injected fault was detected by the production gate`, including the `secret-scan` inversions and the `git archive` sandbox check, once `git` and the pinned scanner exist. The predecessor's failure was the absent `git`. |
| `gate_mutation_isolation.sh` | not yet verdict-bearing | its sandbox is created with `git archive HEAD`, which now works; the sandbox then runs the real non-vacuity runner, whose lifecycle defect is reproduced above. Its verdict belongs to W5 and is not claimed here. |

## W0 disposition

Entry and predecessor custody conserved; the three artefact identities re-hashed
and unchanged; the pin reconciled from the repository's own sources and exercised
with the incumbent acquisition mechanism; the environment gaps measured rather
than declared; and the six unresolved gates named exactly, two of which already
pass once their missing prerequisite exists, one requiring the independent
validator, and one reproduced as a real lifecycle defect.
