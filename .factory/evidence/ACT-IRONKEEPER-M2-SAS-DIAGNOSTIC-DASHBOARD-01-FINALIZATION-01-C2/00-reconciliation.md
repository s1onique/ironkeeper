# W0 — Repository reconciliation and qualification environment

Observed 2026-12-15. Every statement below came from a read-only command whose
output was consumed in this session. No production state was modified.

## 1. Repository identity

| Fact | Value |
|---|---|
| Repository | `ironkeeper` |
| Branch | `act/ironkeeper-device-ownership-safety-01` |
| ENTRY_HEAD | `b048b40d75fdb6da0ac6febadb6185ecebadc5ef` |
| ENTRY_HEAD tree | `7e3897a7a693469a2b1cd7f3f5c6c1103aa9b9e7` |
| Working tree | clean (`git status --porcelain` empty) |

`ENTRY_HEAD` equals `EXPECTED_ENTRY_HEAD`. No reconciliation halt is required.

## 2. Subject relationship

The four named subjects are on one linear history, in this order:

```text
0ee6313  PREVIOUS_REPORTED_SUBJECT
  |
ac9528d  docs(diagnostic): state spatial bucket and operating-time semantics
  |
2fe05f6  LATEST_NATIVE_W8_SUBJECT
  |
b048b40  ENTRY_HEAD (evidence-only)
```

`git merge-base --is-ancestor` confirms `0ee6313 -> 2fe05f6`,
`2fe05f6 -> b048b40` and `146f349 -> b048b40`. There is no divergence, no
rebase and no conflicting authority.

### Product-source differences

`git diff --stat 0ee6313 HEAD` over `src tools docs schemas deploy tests`:

```text
 docs/architecture/diagnostic-report-contract.md    |  30 ++
 src/ironkeeper/service/association.nim             |  18 +
 src/ironkeeper/service/dashboard.nim               | 396 ++++++-----
 src/ironkeeper/service/derivedevidence.nim         | 140 ++++--
 src/ironkeeper/service/diagnostic_view.nim         |  68 ++--
 src/ironkeeper/service/evidenceindex.nim           | 166 ++++++--
 src/ironkeeper/service/state.nim                   |  88 +++-
 tests/operational/__pycache__/w2_witness.cpython-312.pyc | Bin 0 -> 93058 bytes
 tests/operational/w2_witness.py                    | 126 ++++-
 tests/unit/diagnostic_visualization_tests.nim      |  30 +-
 tests/unit/service_evidence_finalization_tests.nim | 220 +++++++-
```

The committed `__pycache__/w2_witness.cpython-312.pyc` is a generated artifact
and is the R06 removal target (W3.2).

`git diff --stat 2fe05f6 b048b40` touches four files only, all under
`.factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-DASHBOARD-01/finalization-01/`:
`W8-NATIVE-QUALIFICATION.md`, `w8-native-build.log`, `w8-native-unit-suite.log`
and `w8-native-contract-suite.log`. `2fe05f6..ENTRY_HEAD` is therefore
evidence-only and adds no product source.

## 3. Existing native evidence and its subject binding

`.factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-DASHBOARD-01/finalization-01/W8-NATIVE-QUALIFICATION.md`
is bound to **`2fe05f6`**, not to `ENTRY_HEAD`. It records:

* `tools/build.sh` exit 0, `build/ironkeeper` 4,122,064 bytes;
* `build/unit_tests` and `build/contract_tests` exit 0;
* compiler **Nim 2.2.4** on the laboratory host — *not* the pinned 2.4.2;
* `check-jsonschema`: ABSENT on the host — independent schema validation was
  not executable;
* `gitleaks`: ABSENT on the host — secret scanning was not executable;
* the operational HTTP campaign and automated browser qualification were not
  executed.

Consequences for this ACT:

1. That evidence establishes only a 2.2.4 build-and-test outcome. It is **not**
   a substitute for the pinned native gate campaign (W4.3), and it must not be
   transferred to a new subject.
2. The same document asserts "The repository contains no separate epic-board
   file; the durable board is the task work ledger." That assertion is false:
   `EPICS.md` is present at the repository root (184,868 bytes at the time of
   observation). The epic board is reconciled in W3.2/W6.3.
3. The `check-jsonschema` and `gitleaks` absences recorded there were
   environment absences, not product defects. Both are remediated below.

## 4. Deployed executable identity

| Fact | Value |
|---|---|
| Service | `ironkeeper.service`, `active` |
| ExecStart | `/usr/local/bin/ironkeeper serve --config /etc/ironkeeper/ironkeeper.json` |
| Executable size | 3,729,192 bytes |
| Executable SHA-256 | `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1` |

The observed digest equals `DEPLOYED_SHA256` from the ACT entry authority.

## 5. Historical evidence digests

| Evidence | Path on the laboratory host | SHA-256 |
|---|---|---|
| Surface receipt, `job-20261213T153619Z-0001` | `jobs/job-20261213T153619Z-0001/terminal.json` (171,595 bytes) | `09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a` |
| Diagnostic receipt, `job-20261214T122710Z-0001` | `jobs/job-20261214T122710Z-0001/terminal.json` (65,065 bytes) | `61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f` |

Both digests equal the values in the ACT entry authority. The receipts are
immutable inputs and were only read.

## 6. Production maintenance authority

| Fact | Value |
|---|---|
| Record | `/var/lib/ironkeeper/qualification/residual-detectors.record` |
| SHA-256 | `9ca2dbe6f7aeb8ba19395c06f7ba1d4398844d3cba58fe1a0f3f7205a27da06c` |
| Format | `ironkeeper-qualification-record\t1` header plus 7 detector rows |
| Detector version | libblkid `2.41.5` |

Prior candidate and incumbent copies are retained under
`/root/irk-stage/{c1-146f349,detector-record-candidate,final-6c707c1}/` and
`/root/irk-w0-preserved/qualification/`. The record was not modified.

## 7. Production registry and worker roster

`/var/lib/ironkeeper/jobs` holds:

```text
job-20261214T122710Z-0001   diagnostic subject (job, authority, worker,
                            submission, manifest, custody, terminal, claim)
job-20261213T153619Z-0001   surface subject (same set, plus checkpoint,
                            progress and one attestation subtree)
job-20260101T000000Z-9001   fixture (job.json only)
job-20260101T000000Z-9002   fixture (job.json only)
```

`/var/lib/ironkeeper/requests` holds two maintenance-request documents
(`676cd143….json`, `e04a4164….json`). Both were left untouched.

## 8. Existing qualification-tool locations

| Location | Content |
|---|---|
| `/root/ironkeeper-staging/{0e1393a,0ee63130…,0f6244f…,1a27e14}` | previously staged artifacts, preserved |
| `/root/irk-w0-preserved/qualification/` | preserved incumbent detector record and digest |
| `/root/irk-stage/{c1-3a17e47,c1-146f349,final-6c707c1,detector-record-candidate*}` | prior staging and detector candidates |
| `/opt/nimdeps/jschema/src` | the `jschema` Nim dependency used as `IRK_DEPS_PATH` |
| `/opt/lsi`, `/opt/pcre1`, `/opt/irk-act02`, `/opt/irk-c2` | prior invocation-owned roots |
| `/root/gate-outs/` | prior gate output roots |

No global tool environment is created by this ACT.

## 9. Recovered pinned qualification environment

All tools were provisioned into one invocation-owned directory,
`/root/irk-c2f-tools`, on the laboratory host `192.168.50.201`
(`pve`, `x86_64`, Linux). Nothing was installed globally and the hypervisor's
package set was not touched.

### Nim 2.4.2 — `tools/install_nim_toolchain.sh`

The repository bootstrap was copied unmodified to the host and executed, so the
compiler arrives through the same code CI uses, with the repository's pinned
archive digest checked before extraction.

```text
command:  RUNNER_TEMP=/root/irk-c2f-tools/nimroot NIM_VERSION=2.4.2 \
          bash /root/irk-c2f-tools/install_nim_toolchain.sh
exit:     0
archive:  nim-2.4.2-linux_x64.tar.xz
digest:   0ee5b16e81852a956d4fddb4aa44b5958c645c992132fa43be45f489573ee325
          (sha256sum -c: OK, checked before extraction)
source:   https://nim-lang.org/download/nim-2.4.2-linux_x64.tar.xz
nim:      /root/irk-c2f-tools/nimroot/nim/nim-2.4.2/bin/nim
nim sha:  c03003752b4dba5bae4b9a6f8807dbf8961a92650815093cef6c1ab72966b006
version:  Nim Compiler Version 2.4.2 [Linux: amd64]
nimble:   /root/irk-c2f-tools/nimroot/nim/nim-2.4.2/bin/nimble (v0.26.2)
```

### check-jsonschema 0.31.2 — independent validator

`/usr/bin/python3` (3.13.5) on the host carries neither `pip` nor `ensurepip`,
so a virtual environment was created without pip and pip was bootstrapped into
**that venv only**.

```text
command:  python3 -m venv --without-pip /root/irk-c2f-tools/venv
          curl -fsSL -o get-pip.py https://bootstrap.pypa.io/get-pip.py
          ./venv/bin/python get-pip.py
          ./venv/bin/pip install check-jsonschema==0.31.2
exit:     0
exe:      /root/irk-c2f-tools/venv/bin/check-jsonschema
version:  check-jsonschema, version 0.31.2
module:   /root/irk-c2f-tools/venv/lib/python3.13/site-packages/check_jsonschema/__init__.py
source:   https://pypi.org/simple/check-jsonschema/
runtime:  Python 3.13.5
```

Resolved dependency identity (`pip freeze`):

```text
attrs==26.1.0                charset-normalizer==3.5.3   jsonschema-specifications==2025.9.1
certifi==2026.11.20          click==8.5.1                referencing==0.37.0
check-jsonschema==0.31.2     idna==3.22                  regress==2026.9.1
jsonschema==4.26.0           requests==2.34.2            rpds-py==2026.9.1
ruamel.yaml==0.18.17         ruamel.yaml.clib==0.2.15    urllib3==2.8.0
```

### gitleaks 8.30.1 — secret scanner

```text
command:  curl -fsSL -o gitleaks.tar.gz \
            https://github.com/gitleaks/gitleaks/releases/download/v8.30.1/gitleaks_8.30.1_linux_x64.tar.gz
          sha256sum -c   # 551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb: OK
          tar xzf gitleaks.tar.gz -C bin gitleaks
exit:     0
exe:      /root/irk-c2f-tools/bin/gitleaks
version:  8.30.1
sha256:   88f91962aa2f93ac6ab281d553b9e125f5197bbbce38f9f2437f7299c32e5509
source:   official GitHub release; archive digest checked against the
          release's own gitleaks_8.30.1_checksums.txt
size:     21,958,840 bytes
```

### Native dependency

```text
jschema:  /opt/nimdeps/jschema/src        (pre-existing; IRK_DEPS_PATH)
libblkid: /usr/lib/x86_64-linux-gnu/libblkid.so.1.1.0  (system, 396,256 bytes)
gcc:      14.2.0-19 (Debian 14.2.0-19)
arch:     x86_64 (linux_amd64)
```

### Effective PATH for the pinned campaign

```text
PATH=/root/irk-c2f-tools/nimroot/nim/nim-2.4.2/bin:/root/irk-c2f-tools/bin:/root/irk-c2f-tools/venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
```

`nim` resolves to the pinned 2.4.2 directory, `gitleaks` to the verified 8.30.1
binary and `check-jsonschema` to the 0.31.2 venv entry point. The unpinned
2.2.4 compiler remains at `/usr/local/bin/nim` and must never be selected; the
campaign passes `NIM` explicitly.

## 10. Required outcomes

```text
ENTRY_IDENTITY_RECONCILED        PASS  (sections 1-2)
PINNED_NIM_AVAILABLE             PASS  (section 9, Nim 2.4.2)
NATIVE_DEPENDENCIES_AVAILABLE    PASS  (section 9, jschema + libblkid + gcc)
INDEPENDENT_VALIDATOR_AVAILABLE  PASS  (section 9, check-jsonschema 0.31.2)
SECRET_SCANNER_AVAILABLE         PASS  (section 9, gitleaks 8.30.1)
INCUMBENT_STATE_CONSERVED        PASS  (sections 4-7; read only)
```

## 11. Residual limitations recorded here

* Browser automation is not yet established on either host. It is pursued once
  in W3.1; if it remains unavailable the disposition is
  `BROWSER_ACCEPTANCE_PENDING_OPERATOR`, never a claimed PASS.
* The existing W8 evidence is bound to `2fe05f6` under Nim 2.2.4 and is
  therefore not transferable to the final subject.
* The toolchain lives in an invocation-owned directory. A reusable
  qualification-toolchain location remains an operator decision and is not
  created here.

