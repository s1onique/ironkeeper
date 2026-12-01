# W1 — production authority boundary: status and witnesses

Subject under test: the working tree of `act/ironkeeper-device-ownership-safety-01`
at entry `981b5c77a6438b8846ab3ac91471a9abb591a42a` with the corrections of this
continuation applied. Runs were made on macOS 25.1.0 arm64, Nim 2.2.8, jschema at
`/tmp/ci-jschema/src`. No witness in this file claims native Linux execution.

## W1A — observation environment — CLOSED

Detailed command records: `w1a-observation-environment.md`.

### The enforced boundary

* `src/ironkeeper/storage/ownership/environment.nim` owns the value.
  `ObservationEnvironment` carries `origin`, `hostScope`, `visibilityScope`, the
  four roots, `standInForHost` and `description`. Only two constructors exist:
  `hostEnvironment()` (`origin = "host"`, both scopes true, host roots) and the
  seam-only `fixtureEnvironment(roots, standInForHost)` (`origin =
  "test-fixture"`).
* `establishesHostCoverage(environment)` is
  `environment.hostScope and environment.visibilityScope`. Whether the
  environment is this host is one question; whether the pass enumerated it
  completely is another, and both must hold before anything claims coverage of
  the host this process runs on.
* `classifyBackend` returns the environment for every ownership backend call
  site, so a backend is never consulted outside the environment of its pass.
* `src/ironkeeper/storage/ownership/collect.nim`: `CollectionRequest` carries a
  subject key, the operation identity, the policy identity, the provider set and
  the expected registration. Every observation root, synthetic node and fixture
  contribution is declared only under `when defined(ironkeeperTestSeams)`. The
  production entry `collectPassiveOwnership` derives its environment with
  `hostEnvironment()`; the seam entry `collectPassiveOwnershipFixture` requires
  the caller to name the whole environment and its host scope.
* A substituted environment must name every root, and two forms are refused: a
  partial substitution (fixture roots beside host roots, which would publish
  real-host udev, procfs or `zpool` answers next to a synthetic sysfs inventory)
  and a substitution naming the roots of the real host while claiming to be a
  fixture environment. Mixing synthetic sysfs with real-host backends is not
  expressible in the type.
* The sealed pass publishes the scope it read as two coverage obligations,
  `observation_environment` and `host_visibility`, and records the host-wide
  claim in `canonicalReport`, which is the material the collection digest is
  computed from. A consumer cannot re-scope a sealed pass after the fact.

### Witnesses executed

1. Production type-check refuses an authority-bearing root injection:
   `witnesses/c1_roots_probe.nim(7, 8) Error: undeclared field: 'roots' for type
   collect.CollectionRequest`; the same probe with `-d:ironkeeperTestSeams`
   type-checks clean.
2. The production CLI cannot mint authority from a substituted host:
   `build/ironkeeper device ownership --path <fixture>/dev/sdb --json` with all
   four observation roots pointed at the fixture refuses with
   `invalid_invocation` / `no device matches the selector '<fixture path>'`.
   Positive control: `build/ironkeeper-testing` on the same substituted host
   succeeds (exit 0, subject `8:16`), so the refusal belongs to the production
   artefact and not to a broken fixture.
3. Test-enabled synthetic observations remain usable: that fixture pass publishes
   `observation_environment = partial` with the reason "the pass read a
   substituted test environment, so it establishes no coverage of the host this
   process runs on", and `host_visibility = complete`; the ownership unit suite is
   green at 304 checks.
4. Restricted host visibility cannot establish host-wide coverage: a host-scoped
   pass with `completeView()` publishes `host_visibility = complete` and
   `hostWideCoverage = true`; the same host-scoped pass with `restrictedView()`
   namespaces publishes `host_visibility = partial` (reason naming the namespaces
   it could not enumerate) and `hostWideCoverage = false`. Mutation
   discriminators on the production predicate: dropping
   `not hasRestrictedVisibility(...)` → `FAIL storage-ownership (1 of 304 checks
   failed)`; forcing `establishesHostCoverage(environment)` to `true` →
   `FAIL storage-ownership (1 of 304 checks failed)`; restored →
   `ok storage-ownership (304 checks)`. No mutation was committed.
5. The production artefact carries no authority-injection seam: `strings
   build/ironkeeper | grep -cE 'test-fixture|rootsHostScope|fixturePassiveOwnership|collectPassiveOwnership|syntheticDeviceNodes'`
   → `0`.
6. Gates re-run after the change: the seam-enabled unit suites exit 0 (ownership
   304, provider-merge 17, zfs-real-interface 199, profiles 43, scsi-serial 39,
   storage 74, witness 82, strictjson 82, validator-adapter 51) and the storage
   CLI integration suite reports `ok storage-integration (179 checks)` with exit

### Source-confirmed findings about the entry subject

At `981b5c77` `CollectionRequest` carried `roots*: OwnershipRoots` as a
**production** field ("Where this invocation looks... an empty root means the
roots of the host it runs on"), so an arbitrary observation environment was a
production input of the collector. That field is gone; only the seam declares
roots.

The same probe was type-checked against the entry subject in a detached worktree
of `981b5c7` and reported no errors, while `grep` in that worktree showed
`roots*: OwnershipRoots` in the production part of `collect.nim`. The
counterexample therefore reproduced before the correction: at the entry subject a
caller could hand the production collector an arbitrary observation environment,
and at the corrected subject it cannot.

At the same subject the ownership guard read a seam-only request field:
`git show 981b5c7:src/ironkeeper/storage/safety/guard.nim` line 321 evaluates
`context.request.registration`, while `registration*` is declared under
`when defined(ironkeeperTestSeams)` in `collect.nim`. A `nim check` of that
subject in a detached worktree, without the seam, reported
`guard.nim(321,21) Error: undeclared field: 'registration' for type
collect.CollectionRequest` and the same error at line 323, so the ownership guard
did not compile as a production module at the entry subject. This continuation
replaced that read with the production expectation `expectedRegistration`; the
production type-check of `collect.nim`, `environment.nim`, `reconcile.nim`,
`cli/ownership.nim` and `guard.nim` now reports no errors.

### Limits of the W1A witnesses

* Executed on the macOS development host. The compile-time boundary, the
  published scope and the digest binding are host-independent; kernel-produced
  registrations, real udev data and real ZFS backends stay open under W4.
* The substituted-host CLI witness shows the production artefact cannot select or
  seal a fixture device. It does not exercise a Linux host under restricted
  namespaces, which remains a native qualification item.

## W1B — selection and active-effect authorization — NOT CLOSED

Established in this session (source only, no closure claim):

* `CollectionRequest.expectedRegistration` is an operator expectation, not an
  observation. The caller may constrain the registration its selection was
  authorised against; it may not state what the kernel registers, nor with what
  confidence. The caller-supplied observed `registration` field of the entry
  subject is removed.
* `collectSubjectOwnership` compares that expectation with its own fresh
  preliminary observation before the observation interval begins and before any
  active backend runs. A mismatch is an `inconsistent` refusal naming the subject,
  the expected registration and the observed one, and it publishes no pass
  identity and no digest.
* `storage/safety/guard.nim` evaluates the same expectation against the sealed
  collection's observed registration, so an operation authorised for one
  registration is refused when the pass observed another.

Outstanding before W1B may be recorded as closed: the mandatory A→B major:minor
counterexample witness, the zero probe-invocation-count witness, and the
descriptor-bound verification witness.

## W1C — one eligibility evaluator — NOT CLOSED

Not started in this session. A source-confirmed prerequisite: nothing under `src/`
imports `storage/safety/guard.nim`; the only consumer of `acquireGuard`,
`GuardContext` and `runGuarded` in the tree is
`tests/unit/storage_ownership_tests.nim`. The guard is therefore not yet part of
the production executable, so "exercise the real guard consumer boundary" first
means putting a production consumer behind it. At the entry subject the guard has
three evaluation sites — initial evaluation, post-acquisition revalidation and
consumer entry — that do not share one operation-specific eligibility evaluator,
and no witness exercises the consumer-entry boundary. The mandatory
discriminators (identity becomes ambiguous after selection, registration changes,
provider completeness becomes incomplete, a mandatory prerequisite becomes
unavailable, a positive blocker appears after acquisition, the policy version
changes, consumer entry cannot be bypassed) are unrun.

## W1D — collection and descriptor lifecycle — NOT CLOSED

Not started in this session. The entry subject reconciles the registration inside
the interval but does not reconcile subject identity at the end of the interval
before sealing authority; the claim that every failed attempt leaves no reusable
pending authority is unwitnessed, as is single-owner descriptor custody on the
normal, refusal and exception paths.

W1 stays open until W1A–W1D are all witnessed.
