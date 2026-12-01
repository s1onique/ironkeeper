# W5 — verification executed on the current subject

Subject: `ee3f870` plus the witness added in this segment (branch
`act/ironkeeper-device-ownership-safety-01`). Host: macOS arm64, Nim 2.2.4.
Nothing here is native Linux qualification: the native rows of W3 remain
unexecuted and are recorded as blocked on W3.

## Environment adaptation, stated because it changed how a gate was invoked

This session cannot create `~/.cache/nim` (`mkdir` returns `Operation not
permitted`), which is where the toolchain puts its nimcache by default. The first
invocation of the authoritative gate therefore failed with
`cannot create directory: …/.cache/nim/ironkeeper_r` — an environment failure, not
a product one. The gate exposes `NIM` as the toolchain path, so the gate was
re-run unchanged through a wrapper that adds exactly one switch,
`--nimcache:/tmp/irknimcache`. No gate flag, command or assertion was altered, and
no requirement was relaxed.

## Gates executed to a terminal conclusion

| Gate | Result |
| --- | --- |
| `tools/gate_build_test.sh` | **PASS** — typecheck-main, typecheck-unit, typecheck-contract, typecheck-integration, build, test-unit, test-contract, test-integration, test-isolation (4 concurrent unit runs, 2 concurrent integration runs) |
| `tools/gate_production_authority.sh` | **PASS** — production compilation refuses the authority-bearing observation roots; the test-enabled build still accepts the qualified synthetic environment (positive control) |
| `tools/gate_schema_drift.sh` | **PASS** — embedded schemas match the repository |

Logs: `build-test-pass.log`, `production-authority-pass.log`,
`schema-drift-pass.log`.

## Gate not concluded here

`tools/gate_storage_non_vacuity.sh` was started and exceeded a ten-minute bound
without reaching a terminal line; it was terminated. It mutates production sources
under an `EXIT` trap that restores them, and the worktree was confirmed clean
afterwards (`git status --porcelain` empty). Per the execution-environment rules
this is recorded as an **environment failure, not a product failure**, and the
gate it could not complete was not weakened or replaced with a claim. It has to run
on the Linux job, where it belongs.

Not run in this segment at all: the full mutation inventory, the secret-scan gate
(it needs its pinned scanner binary), the independent schema validator gate, and
the fault-injection gate. No PASS is claimed for any of them.

## Targeted mutation: the descriptor the probe is bound to

The W3 provider is only entered through a descriptor that has already been
verified against the object the pass resolved
(`metadataprobe.nim`, `verifyHandle` → refusal before any library call). A
targeted mutation was run against exactly that guard:

```
- if not verified.ok:
+ if false:
```

Executed in a throw-away worktree at the same commit, so the shared worktree was
never left mutated.

* **Before the witness** — the whole unit suite stayed **green**: 0 failing
  checks, exit 0 (`mutation-survives-descriptor-guard.log`). The guard was
  enforced by no test that runs on this host: the only substitution refusal in the
  provider suite sits behind the native availability gate, so in a build that links
  no library the guard could be deleted unnoticed. That is the failure mode AGENTS
  .md calls a test that proves only that its reimplementation agrees with itself,
  and it was real.
* **After the witness** — the same mutation fails: `FAIL storage-blkid-native (2 of
  14 checks failed)`, first failure
  `expected to find does not name the device in this build does not link libblkid,
  so the residual signature backend is unavailable` (`mutation-caught-descriptor-
  guard.log`, `mutation-with-witness.log`). The suite exits non-zero.

The witness added is `descriptorAuthorityWitnesses` in
`tests/unit/storage_blkid_native_tests.nim`: it hands the probe a path naming an
ordinary file while the pass resolved a device, and requires the refusal to be
attributed to the descriptor rather than to the absent backend —

```
blkid-authority: performed=false ok=false evidence=0 providers=1
  coverage=covPartial
  reason=the opened descriptor does not name the device the pass resolved:
         the opened descriptor is not a block device
```

so a build with no library reports **which** of its two independent reasons
applied, instead of collapsing "not authorised" into "backend absent". The
provider suite went from 6 to 14 checks (15 under mandatory mode, the extra one
being the mandatory-mode refusal itself).

## Mandatory-mode control on the same binary

`IRONKEEPER_BLKID_QUALIFICATION=mandatory` exits non-zero with exactly one failure,
the named library-absence refusal, while the new authority witness passes
(`mandatory-refusal-after-witness.log`). Absence of the library is still never
reported as a signature observation.
