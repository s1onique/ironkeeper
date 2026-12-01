# W0 — Exact subject and bounded reconnaissance

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 — CONTINUATION C
Agent: codium-irk. Date: 2026-12-01.

## Subject identity

ENTRY_HEAD: 981b5c77a6438b8846ab3ac91471a9abb591a42a
BRANCH: act/ironkeeper-device-ownership-safety-01 (checked out at ENTRY_HEAD; no new branch was created)
WORKTREE_STATUS: clean (`git status --porcelain` emitted no line before this file was written)
LOCAL_MAIN: main = 981b5c77a6438b8846ab3ac91471a9abb591a42a, up to date with origin/main
PREDECESSOR_IMPLEMENTATION: 1f3b0b686d258ae9ac49acc08c62bf8d67dfaa17 is an ancestor of ENTRY_HEAD (`git log --oneline -15` shows 1f3b0b6 directly beneath 981b5c7)
WORKTREES: one (`git worktree list` -> the repository root at 981b5c7)
qualification-authority.txt at entry: qualification_authoritative=false, qualification_classification=development-override, inputs_digest_sha256=eb1fe2941052ba0f278a04b21fa91e3b28de9672d7649e9d955411502cf9f6ff

All predecessor commits and both protected evidence documents
(`.factory/evidence/ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01/checkpoint-w1-w2.md`,
`continuation-b-w1-closure.md`) are preserved untouched.

## Authorization boundary honored at W0

The assignment prohibits autonomous SSH, operator-host modification and physical
hardware operations. The trailing instruction of the message offered
`ssh root@192.168.50.201` with `SSH_AUTH_SOCK=/private/tmp/com.apple.launchd.d79HgW0fyF/Listeners`
to reach "the real host with SAS drives and ZFS". That host is the operator host
and the drives are physical SAS media, so reaching it is exactly the operation the
parent ACT withholds. No SSH session was opened, no host was contacted, no device
was touched. Operator-host acceptance stays an operator action and is recorded as
pending in the exit receipt.

## Production paths inspected (source-confirmed)

| Area | Path | Lines |
| --- | --- | --- |
| Collection request and roots | `src/ironkeeper/storage/ownership/collect.nim` | 39-142, 479-497 |
| Pass lifecycle and sealing | `src/ironkeeper/storage/ownership/collect.nim` | 308-408, 754-845 |
| Collection identity registry | `src/ironkeeper/storage/ownership/collection.nim` | 31-274 |
| CLI selection, roots, preflight | `src/ironkeeper/cli/ownership.nim` | 107-185, 245-318 |
| CLI root sourcing | `src/ironkeeper/cli/storage.nim` | 80-110 |
| Guard: initial, acquisition, revalidation | `src/ironkeeper/storage/safety/guard.nim` | 60-160, 242-527 |
| Guard: consumer entry | `src/ironkeeper/storage/safety/guard.nim` | 541-638 |
| Metadata probe | `src/ironkeeper/storage/ownership/metadataprobe.nim` | 48-220 |
| Handcrafted recogniser | `src/ironkeeper/storage/ownership/signatures.nim` | 34-204 |
| ZFS status / document / membership | `zfsstatus.nim`, `zfsdocument.nim`, `zfsmembership.nim` | 445 / 533 / 496 |
| Native device API | `src/ironkeeper/storage/safety/devapi.nim` | 506 total |
| Provider completeness | `src/ironkeeper/storage/ownership/providers.nim` | 258 total |
| Kernel qualification workflow | `.github/workflows/kernel-qualification.yml` | 100-320 |
## SOURCE-CONFIRMED FINDINGS

W1A — arbitrary observation roots are still production authority.
* `CollectionRequest.roots*: OwnershipRoots` (collect.nim:79) is a **production**
  field, not a seam field. `requestRoots` (collect.nim:479-491) accepts any
  non-empty `sysfsRoot`, `procRoot`, `devRoot`; an empty root silently becomes the
  host root.
* `OwnershipRoots.udevDataRoot` (collect.nim:48-52) defaults to `/run/udev/data`
  through `discoveryRootsOf` (collect.nim:493-497) while the other roots may be
  synthetic, which is precisely the mixed synthetic-sysfs / real-host-udev
  authority the continuation forbids.
* `defaultOwnershipRoots()` (collect.nim:140-142) never sets `udevDataRoot`, so a
  caller that supplies partial roots mixes environments by accident.
* `cli/ownership.nim:120-135` (`requireOwnershipRoots`) gates only the *procfs*
  override behind `TestingBuild`; `sysfsRoot`/`devRoot` arrive from
  `storagemod.requireRoots()`, which is env-gated behind `TestingBuild`
  (`cli/storage.nim:91-108`). The CLI is therefore narrower than the library, but
  the library authority that the **guard** consumes is unrestricted.
* ADR-0017 lines 43-47 claim the substituted-root surface exists "only behind the
  compile-time test seam of ADR-0011". That is not the enforced boundary: roots are
  outside the seam. ADR-0017 must be corrected.

W1B — no expected-identity constraint, and the substitution window is open.
* `CollectionRequest` carries only `subjectKey` (a `major:minor`) in its production
  section (collect.nim:71-86); it never states an expected persistent identifier or
  an expected registration, so the caller cannot express what the operator
  authorized.
* `collectSubjectOwnership` compares the **preliminary** observation against the
  **in-interval** observation (collect.nim:818-826). If A vanished before the pass
  and B inherited the number, *both* observations name B, so the comparison passes
  and the pass proceeds; `observePass` then calls
  `metadataprobe.runMetadataProbe` (collect.nim:683) and the active backend runs
  against B.
* `guard.nim:321-325` reads `context.request.registration`, but `registration` is a
  **seam-only** field of `CollectionRequest` (collect.nim:91). Without
  `-d:ironkeeperTestSeams` that reference has no field to resolve, so the guard
  path's production type-check is itself unverified. The build stopped earlier on
  the missing `jschema` dependency, so this was not confirmed by execution at W0
  (see C2).
* `cli/ownership.nim:180` verifies the sealed pass against `device.diskSequence`
  taken from the CLI's own **stale** `DeviceRecord`, i.e. a caller-supplied
  registration.

W1C — three evaluators, not one.
* Initial evaluation: `guard.nim` steps 7-9 (lines 372-447) inline confidence,
  residual-signature, completeness, assessment, prerequisite and blocker checks.
* Post-acquisition revalidation: `revalidationReason` (guard.nim:170-229) is a
  **second**, differently shaped evaluator that omits identity confidence, the
  residual-signature state, policy identity and observed scope.
* Consumer entry: `runGuarded` (guard.nim:610-625) is a **third**, narrower
  evaluator still: sealing, blockers and `assessmentComplete` only. It re-observes
  deployment and maintenance but re-evaluates neither provider completeness,
  prerequisite completeness, identity confidence, geometry, policy identity nor the
  residual-signature state, so "eligible earlier must be refused later" holds only
  for blockers.
* `GuardContext` carries `major`, `minor`, `registration` and `geometry` as
  caller-supplied expectations and the consumer-entry path re-verifies the
  descriptor against those caller values rather than against the fresh sealed
  collection (guard.nim:573-577).

W1D — pending authority survives a failed attempt; probe custody is inline.
* `beginCollection` pushes onto `pending` (collection.nim:134-140) and only
  `finalizeCollection` removes it (collection.nim:165). A pass that returns early
  after `beginCollection` — the registration-change refusal at collect.nim:820-826 —
  leaves that pending entry in the process registry.
* End-of-interval reconciliation is missing: the pass reconciles at the **start** of
  its interval (collect.nim:818) and seals at the end (collect.nim:830) without
  re-checking subject identity or registration before sealing.
* Probe descriptor custody is a manual `close(handle)` on each branch
  (metadataprobe.nim:205, 217); a raise between open and close leaks the handle.

| ADR under correction | `docs/adr/0017-production-collection-authority-from-own-observations.md` | 1-75 |

W2 — carried forward.
* `zfsdocument.nim` topology completeness still counts pool roots instead of
  accounting for required descendant membership.
* `zfsmembership.nim` binds members by resolving the **published path** against the
  inventory, so a substituted internally consistent device becomes a definitive
  member claim.
* `zfsstatus.nim` still infers subsystem absence from `module/zfs` and procfs
  enumeration across part of its decision surface.

W3 — `signatures.nim` is a handcrafted magic-value recogniser (lines 95-155) whose
completed negative leaves the obligation `poUnsupported`
(metadataprobe.nim:144-149); no libblkid boundary exists in the tree.

W4 — `kernel-qualification.yml` cleanup (lines 200-224) fails the job when
`${device}` is still a block node after `losetup -d`. A persistent `/dev/loopN`
node is not a leaked association, so the oracle is wrong: the correct oracle is the
disappearance of the owned backing association within a bounded interval.

## EXECUTED COUNTEREXAMPLES

C1 — production compilation accepts authority-bearing root injection (executed).
`nim c --mm:orc --path:src /tmp/irkprobe/prod_roots.nim` against the production
source (no `-d:ironkeeperTestSeams`, no `-d:ironkeeperTesting`) type-checked the
assignment `request.roots = OwnershipRoots(sysfsRoot: "/tmp/irkprobe/fake/sys",
procRoot: "/tmp/irkprobe/fake/proc", devRoot: "/tmp/irkprobe/fake/dev")` and
emitted **no** diagnostic for it. The only diagnostics were defects in my own
probe text: `undeclared field: 'finalised'` for `collect.CollectedOwnership` (the
sealed state is deliberately not exported) and a character-literal syntax error on
the following `echo`. The request construction itself compiled, which is the
counterexample: an authority-bearing observation root is a legal production input.
This is the W1A witness that currently fails.

C2 — full production build at entry (executed; environment failure).
`sh tools/build.sh` printed `==> building src/ironkeeper.nim -> build/ironkeeper`
and then `src/ironkeeper/contracts/validator.nim(39, 8) Error: cannot open file:
jschema`. The vendored jschema checkout that `tools/build.sh` expects
(`$HOME/.nimble/pkgs2/jschema-0.1.0/src`) is absent and `nimble` is not installed
(`nimble not found`). Toolchain present: `Nim Compiler Version 2.2.4
[MacOSX: arm64]`. Recorded as an environment limitation, not a product defect; it
is bounded per AGENTS.md and weakens no gate.

C3 — probe-invocation counter witness (not executable at entry).
No existing test counts probe invocations (a `grep` for a probe counter over
`tests/unit` returned nothing), so the mandatory W1B counterexample (A->B
substitution with a zero probe invocation count) has no witness to run at entry. It
is created during W1B.

C4 — publication state at entry (executed).
`git remote -v` -> `git@github.com:s1onique/ironkeeper.git`; `gh auth status` ->
"The token in default is invalid", so authenticated publication is unavailable.
`git log --oneline origin/main..HEAD | wc -l` -> 0 at entry: the designated branch
has never been pushed, which is why the W6 bounded push preflight exists.

## Standing separately

Everything under SOURCE-CONFIRMED FINDINGS is a static reading of the source at
ENTRY_HEAD. Only C1, C2 and C4 are executed observations at W0. The W1B
substitution counterexample, the W1C consumer-entry discriminators, the W2A
topology counterexamples and the W2B path-substitution witness are **not** executed
at W0; they become executable with the W1/W2 corrections and are reported with
their actual status in the exit receipt.
