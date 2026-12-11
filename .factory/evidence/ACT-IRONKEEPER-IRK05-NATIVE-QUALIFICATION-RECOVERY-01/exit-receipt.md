# Exit receipt — ACT-IRONKEEPER-IRK05-NATIVE-QUALIFICATION-RECOVERY-01

## Terminal disposition

**`NATIVE_COMPILE_REPAIRED_QUALIFICATION_PENDING`**

The reproduced native compilation defect is repaired and the repair is
demonstrated executively. The mandatory native qualifications are **not**
obtained: the corrected subject cannot be published and no native Linux
execution authority exists in this session (see §5). No mandatory witness is
reported as PASS. `GO_OWNERSHIP_SAFETY` is explicitly **not** claimed.

## 1. Identities

| Role | Identity |
|---|---|
| Entry HEAD | `4e2214acd1c38f12e1da204548754409f8cf463e` |
| Branch | `act/ironkeeper-device-ownership-safety-01` (existing; no branch created) |
| Predecessor published implementation subject | `c908fe6a922e145d539d1807334e63ed208bd3e7` |
| Implementation subject of this ACT | `8582223` (`fix(irk05-native-recovery): compile the native boundary in declaration order`) |
| Native-qualified subject | **none** — no native run exists at `8582223` |
| Documentation closure | the commit that publishes this receipt and the board entry (HEAD after the closure commit; recorded in the terminal account) |
| Range base | `802e5463dc948d4b3039e68171d390f8df28423c` (local `main` tip; ancestor of the ACT branch) |
| Implementation range | `802e546..8582223`, 8 subjects |
| Implementation-range digest | `git diff 802e546 8582223 \| sha256` = `1562925b93677b83d47235d2204d391c812fdec338e69d0cfd13e204c675ac37` |
| Correction-range digest | `git diff c908fe6 8582223 \| sha256` = `4ad2670e5a533caf31d764c3370b2e8eba81ef3c23523bcc44fa7a187fbc37c9` |

The two documentation commits after `c908fe6` (`6fc86fa` board, `4e2214acd`
evidence) are preserved untouched; `8582223` sits on top of them.

A digest is an integrity check of the quoted range. It is not proof of
provenance and is not described as one.

## 2. Reproduced defect and minimal repair

Reproduced, not assumed:

```text
src/ironkeeper/storage/safety/blkidapi.nim(775, 5) Error: undeclared identifier: 'c_known_format'
```

Reproduced through a real compiler invocation of the failing configuration
(`--os:linux --compileOnly:on -d:ironkeeperBlkid`), which activates
`when BlkidBoundaryCompiled:` and fails in Nim's semantic phase — the same
phase, the same diagnostic and the same source position the review reported
from kernel jobs `149776094452` / `149776094071`.

The repair is declaration order only, in two places:

* `proc c_known_format` moved above `proc detectorSupported` (its first use);
* `proc jobFinished` moved above `proc unresolvedWorkerFinished` (its first
  use) — the adjacent native-only defect of the same class, **exposed only
  after the first repair**, which would have produced the next red job.

No signature, call site, C helper, compiler flag, provider contract or
fail-closed behaviour changed. 29 lines added, 14 removed, of which 11/9 are
explanatory comments.

## 3. RED / GREEN

| Run | Evidence | Result |
|---|---|---|
| RED at entry `4e2214acd` | `w1-native-compile-red.log` | `(775, 5) Error: undeclared identifier: 'c_known_format'`, `EXIT_STATUS=1` |
| GREEN at the correction | `w1-native-compile-green.log` | `EXIT_STATUS=0`, `BUILD_GREEN`, zero `undeclared identifier` lines |
| Ordinary no-libblkid configuration | (recorded in `w1-native-compile.md`) | `nim check --os:linux` → exit 0 |
| Absent backend still refuses | `w1-absent-backend.log` | `bkUnavailable`, `performed=false`, `configuration_available=false` |

Exact environment of the RED/GREEN runs: `Darwin 23.6.0 arm64`,
`Nim Compiler Version 2.2.4 [MacOSX: arm64]`, `--compileOnly:on` (Linux
semantic analysis and code generation, no Linux C compiler invoked). The C
compilation against `<blkid/blkid.h>` is **not** claimed by these runs.

## 4. CI diagnostic visibility (W2)

`tools/native_compile_step.sh` is now the reporting path of both native
compilation steps (`ci.yml` libblkid provider, `kernel-qualification.yml`
kernel device-handle). It captures the compiler's exit status, preserves stdout
and stderr in the log the job uploads, annotates a bounded slice (annotations
answer without a credential on a public repository), writes the same slice to
the step summary and to `<log>.failure.txt`, and exits with the compiler's own
status. It does not weaken any check: a log carrying `Error:` fails the step
even when the compiler exited 0.

Bounded negative control: `w2-diagnostics-negative-control.md` and
`w2-negative-control.log` — a failing compilation gives step exit 1 with its
diagnostic preserved and **no** success marker (0 occurrences); the corrected
configuration gives exit 0 and the explicit success marker.

## 5. Native CI matrix — runs and jobs

No new run exists at `8582223`: the push is refused (`w3-publish-attempt.log`:

```text
git@github.com: Permission denied (publickey).
fatal: Could not read remote repository.
```

) and the API token is invalid. Artifact download answers `401 Requires
authentication` (`w0-artifact-access.log`). Every mandatory row is therefore
**UNAVAILABLE**, per architecture, in `w3-native-ci-matrix.md`; none is PASS.

Predecessor runs observed (public REST, quoted as observed):

| Run | Workflow | Subject | Run verdict | Jobs |
|---|---|---|---|---|
| `48723729610` | `kernel-qualification` | `c908fe6` | failure | `149776094452` amd64 failure, `149776094071` arm64 failure |
| `48723729599` | `ci` | `c908fe6` | in_progress (nonterminal) | libblkid `149776094343` amd64 failure, `149776094033` arm64 failure; build-and-test `149776094403`/`149776094377` nonterminal; secret scan `149776094429` success; validator `149776094423` success |
| `48724478241` | `kernel-qualification` | `4e2214acd` | failure | `149778551688` amd64 failure, `149778551255` arm64 failure |
| `48724478375` | `ci` | `4e2214acd` | in_progress (nonterminal) | libblkid `149778552216` amd64 failure, `149778552353` arm64 failure; build-and-test nonterminal; secret scan and validator success |

The first decisive failure for every affected architecture and class is the
`c_known_format` diagnostic at line 775 (and, once that is repaired,
`jobFinished` at line 932), classified from actual compiler output.

## 6. Complete mutation inventory verdict

**NOT PASSED — not executed.** No inventory PASS exists at any subject of this
ACT. The two local attempts are in `w3-inventory-attempt.log`; the second ran on
a clean tree and still could not reach its first phase (the environment refuses
the scheduling-precedence change: `nice(5) failed: operation not permitted`).
Classified as an **environment failure**, bounded to two remediation attempts.
No targeted selection is substituted for the complete inventory, and no phase is
reported as PASS. See `w3-mutation-inventory.md`.

## 7. Remaining obligations

1. **Publish `8582223`** to `act/ironkeeper-device-ownership-safety-01` and
   observe `ci` and `kernel-qualification` to terminal conclusions — this needs a
   working push credential, which this session does not have.
2. **Native compilation on amd64 and arm64** against the real
   `<blkid/blkid.h>` (`ldd`/`nm` linkage verification included).
3. **Kernel device-handle witnesses** on both architectures.
4. **Native libblkid witnesses** (blank, partition table, ext4, swap, lvm-pv,
   md-member) and the declared `zfs-label` gap, on both architectures.
5. **Mandatory absent-fixture and absent-library refusals**, both architectures.
6. **Complete storage non-vacuity inventory**, both architectures.
7. **Ordinary build and test**, secret scan and validator qualification at the
   corrected subject.
8. **Native ZFS qualification** — untouched by this ACT and independently
   outstanding.
9. **`LAB-IRK-OWNERSHIP-SAFETY-01`** — operator acceptance on real hardware,
   independently outstanding.

IRK-06 remains blocked.

## 8. Unsupported or unavailable items, recorded explicitly

* **LEAMAS analyzer:** no LEAMAS analyzer is installed or available in this
  session; no analyzer verdict is claimed.
* **Gate-summary binding:** no CI gate summary exists for `8582223`, because no
  run exists. The workflow now writes bounded failure summaries to
  `$GITHUB_STEP_SUMMARY`, but that binding is unproven natively and is claimed
  only as implemented, not as observed.
* **Job logs and artifact contents:** unavailable (credential refused); the
  access failures are preserved in `w0-reconcile.md` §6 and
  `w0-artifact-access.log`.
* **`git ls-remote`:** refused; the remote branch tip was reconciled through the
  public REST API instead.

## 9. Conservation statement

* No branch was created; no reset, rebase, history rewrite, stash or unrelated
  cleanup was performed; nothing was merged, released or deployed.
* `main` was not advanced, not amended and not pushed. It remains at `802e546`.
* All predecessor corrections (including `f0f27a4` and the two documentation
  commits after `c908fe6`) are preserved.
* No admission rule, provider-completeness rule, custody rule or fail-closed
  behaviour was weakened. The mutation gate, its phases and its guards are
  unmodified.
* No physical disk was opened, no loop device was allocated, no production pool
  was touched: the only artefacts created by this ACT are source, workflow and
  evidence text, a disposable `/tmp` probe, and the `/tmp` mutation working
  directories the gate creates and removes itself.
* No credentials were read, created, modified or bypassed. The refused sandbox
  operations were recorded and not worked around.
* IRK-06 was not started.

