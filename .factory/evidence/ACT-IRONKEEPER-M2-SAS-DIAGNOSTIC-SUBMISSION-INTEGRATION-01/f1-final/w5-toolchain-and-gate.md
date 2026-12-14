# W5 — Pinned toolchain and the authoritative gate (F13, F14, F15)

## The repository's actual pin, reconciled at entry

| Source | Value |
|---|---|
| `.github/workflows/ci.yml` → `env.NIM_VERSION` | `2.4.2` |
| `.github/workflows/ci.yml` → `NIM_SHA256_AMD64` | `0ee5b16e81852a956d4fddb4aa44b5958c645c992132fa43be45f489573ee325` |
| `tools/install_nim_toolchain.sh` default | `2.4.2` |

So the pin is **2.4.2**, not the laboratory's preinstalled 2.2.4 and not a
free choice of my own. It was installed side-by-side in an invocation-owned
location with the incumbent verified acquisition mechanism
(`tools/install_nim_toolchain.sh`, sha256-verified official tarball), and the
incumbent verifier accepts it:

```text
$ IRK_NIM_TOOLCHAIN_DIR=/root/irk-w5/work/nim/nim-2.4.2/bin \
  PATH=/root/irk-w5/work/nim/nim-2.4.2/bin:$PATH bash tools/verify_nim_toolchain.sh
nim_path=/root/irk-w5/work/nim/nim-2.4.2/bin/nim
nimble_path=/root/irk-w5/work/nim/nim-2.4.2/bin/nimble
nim_version=2.4.2
verify_exit=0
```

The global compiler was not replaced and no repository compiler policy was
changed. (Note for operators: the verifier's override is the **`bin`**
directory, and the script needs `bash` — under `sh` its `[[` fails.)

## Recorded identity

```text
recorded_at_utc=2026-12-14T07:21:24Z
host=pve arch=x86_64 kernel=7.0.2-6-pve
compiler=Nim Compiler Version 2.4.2 [Linux: amd64], compiled at 2026-11-13
compiler_path=/root/irk-w5/work/nim/nim-2.4.2/bin/nim
compiler_sha256=c03003752b4dba5bae4b9a6f8807dbf8961a92650815093cef6c1ab72966b006
nimble_sha256=b46f146c87d16215cd78c06cdf677b66686fae1199abf68820465f60ffd65ffe
acquisition=tools/install_nim_toolchain.sh sha256=834a0a010033f40a27d9ff04733cf4d1a1721763e74ad17dff3df7ff545143d5
memory_manager=orc
flags.production=--mm:orc -d:release --opt:speed -d:ironkeeperBlkid --passC:-D_GNU_SOURCE --passC:-pthread --passL:-pthread --passL:-lblkid
flags.unit_tests=--mm:orc -d:ironkeeperTestSeams -d:ironkeeperBlkid
libblkid.linked=/lib/x86_64-linux-gnu/libblkid.so.1
libblkid.object=/usr/lib/x86_64-linux-gnu/libblkid.so.1.1.0
libblkid.object_sha256=116b712c143ac68bb59f6d8e32ed8e05e0772c730a9ba55ec544dd28916af58c
libblkid.writing_interfaces=0
dependency=.deps/jschema/jschema.nim sha256=97823ff49a7451ceb58e568aca816e0e0f217bd2eeeece16cad8a8641dc65f70
build/ironkeeper         sha256=a11c3a50d984d98f5b0cefd1aea378a219f8df77d0007e44b2f9d853d48a5070  3697168 bytes
build/ironkeeper-testing sha256=adeae3a87265517ea89eb9832cb0c2eb49c728df7d1a063b8b5df660ab80881a  3799848 bytes
```

The first campaign attempt truthfully refused with *"this build does not link
libblkid, so the residual signature backend is unavailable"* because the
artifacts had been built without `IRK_BLKID=1`. The authoritative recipe was
then used, and both variants link `libblkid.so.1` and reference **no** libblkid
metadata-writing interface (0 of them).

## The explicit-argument receipt workaround

`diagnosticReceipt*(execution, identity)` is called as
`diagnosticReceipt(execution, identity)` — both arguments passed explicitly and
positionally, with no reliance on a defaulted parameter or an inferred generic
type. The receipt signature and the call site were **not** changed by this
finalization, so the workaround shape is retained. I did not find a code comment
naming upstream issue #26247 in this tree, so the number is recorded here as the
ACT's reference rather than as a claim that the source cites it.

## Focused regressions at the final subject (pinned compiler)

| Suite | Result |
|---|---|
| transport containment | `ok service-diagnostic/transport (38 checks)` |
| qualification / ownership | `ok storage-ownership (530 checks)` |
| receipt | `ok service-diagnostic/receipt (18 checks)` |
| durability | `ok service-durability (209 checks, 5093 ms)` |
| focused receipt-crash witness (`tests/operational/w1_receipt_crash.sh`) | `worker_rc=3`, receipt published, `PASS: the production receipt constructor published a truthful receipt` |

The receipt-crash witness is the one that matters for the compiler question: the
pre-correction worker crashed in `identityOf` and published nothing; the pinned
2.4.2 build publishes a durable refusal receipt instead.

## The complete operational campaign (F14)

`w4-campaign-final.out`: **77 checks, 0 failed**, `campaign_exit=0`, with the
invocation-owned loop fixture and an invocation-owned MD array, and zero
invocation attachments left behind. Every W4.2 assertion is among those checks.

## The authoritative gate (F15)

```text
$ NIM=/root/irk-w5/work/nim/nim-2.4.2/bin/nim IRK_DEPS_PATH=…/.deps/jschema \
  IRK_BLKID=1 bash tools/gate_build_test.sh
=== type-check ===        gate: ok typecheck-main / -unit / -contract / -integration
=== build ===             gate: ok build
=== test suites ===       gate: ok test-unit / test-contract / test-integration
=== test isolation ===    gate: ok test-isolation: 4 concurrent runs of unit succeeded
                          gate: ok test-isolation: 2 concurrent runs of integration succeeded
                          gate: PASS test-isolation
gate: PASS build-test
GATE_EXIT=0
```

Integration and isolation are part of that gate and both pass.

## The additional incumbent gates — executed, and classified

The CI workflow treats these as mandatory as well, so they were run at the same
subject with the same pinned toolchain. Their results are reported as observed;
none is represented as PASS:

| Gate | Exit | Classification |
|---|---|---|
| `gate_schema_drift.sh` | 0 | **PASS** |
| `gate_ci_bootstrap.sh` | 0 | **PASS** |
| `gate_remote_schema_integrity.sh` | 0 | **PASS** |
| `gate_mutation_isolation.sh` | 1 | **environment failure** — `line 58: git: command not found`; `tar: This does not look like a tar archive` because the subject tree was transported without `.git` |
| `gate_requalification_decision.sh` | 1 | **environment failure** — `git: command not found` at lines 69, 70, 141; 20 checks passed, the one comparison that needs history could not run |
| `gate_fault_injection.sh` | 2 | **environment failure** — its own sub-checks pass (secret-scan and schema-drift inversions), then `git: command not found` at line 236 |
| `gate_independent_check.sh` | 1 | **environment failure** — `gate: FAIL independent-validator: executable not found: check-jsonschema` |
| `gate_secret_scan.sh` | 1 | **environment failure** — `gate: FAIL secret-scan: scanner is missing or not executable: gitleaks` |
| `gate_storage_non_vacuity.sh` | 1 | **unresolved environment failure** — the gate's own scratch tree fails to clean up (`rm: cannot remove '/tmp/tmp.…/nimcache': Directory not empty`) before it reaches a verdict |

Observations about this classification:

* The lab host has **no `git`**, and the subject tree used for the run carried no
  `.git`. Three of the gates build a temporary copy with `git archive` and
  therefore cannot start. That is an execution-environment gap.
* `check-jsonschema` and `gitleaks` are not installed on the lab host either.
* Per the engineering rules, an environment failure is recorded as an
  environment failure, not as a defect in the implementation, and the
  requirement it was meant to satisfy is **not** weakened or marked satisfied.
  Installing packages on the production hypervisor was outside this ACT's
  authority, and building substitute infrastructure to obtain a green verdict is
  expressly excluded, so no remediation was attempted.

The disposition consequence is stated plainly: `gate_build_test.sh` — the gate
the ACT names as authoritative, including integration and isolation — passes,
and the campaign, aggregate unit tests, focused regressions and receipt-crash
witness pass with the pinned compiler. The six gates above remain **unmet in
this environment**.

## W5 disposition

Established: the pin reconciled to 2.4.2 and installed side-by-side in an
invocation-owned location with the incumbent verified mechanism and accepted by
the incumbent verifier; the full toolchain, flag, library and dependency
identity recorded; the receipt-crash witness passing with the pinned compiler;
the focused regressions green; the complete operational campaign at 77/77; the
native aggregate unit suite green; and `tools/gate_build_test.sh` PASS including
integration and isolation. Six additional incumbent gates could not be executed
to a verdict in this environment and are recorded as environment failures, not
as passes.
