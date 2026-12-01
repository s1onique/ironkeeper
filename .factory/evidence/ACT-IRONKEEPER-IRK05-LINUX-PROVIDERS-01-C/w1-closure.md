# W1 - the production ownership-authority boundary (Continuation C)

Subject: `act/ironkeeper-device-ownership-safety-01`. Re-verified against
`981b5c77a6438b8846ab3ac91471a9abb591a42a` (ENTRY_HEAD),
`1f3b0b686d258ae9ac49acc08c62bf8d67dfaa17` (Continuation B) and the current
tree after `c8b79d5` (the libblkid residual-signature provider). The W1
production paths are unchanged by `c8b79d5`; only the metadata backend behind
`metadataprobe.nim` changed, and the W1B witness that counts entries into that
backend still reports zero entries for a refused subject.

Continuation B claimed W1 closure. This document records the boundary as it is
enforced in the tree now, and separates **source-confirmed enforcement** from
**executed witnesses** and from what remains **unmet**.

## W1A - the observation environment

Source-confirmed enforcement:

* `storage/ownership/collect.nim:124-136` - `CollectionRequest.roots` and
  `rootsHostScope` exist **only** under `when defined(ironkeeperTestSeams)`. A
  production `CollectionRequest` has no observation-root field at all, so an
  authority-bearing root injection is a type error, not a runtime policy.
* `collect.nim:572-577, 583-605` - the roots of a pass come from
  `environmentOf(request)`; without the seam the environment **is** the host
  (`storage/ownership/environment.nim:76`).
* `collect.nim:1024-1033` - a substitution that covers only part of the
  environment is refused as incoherent: a pass may not complete a synthetic
  sysfs tree from real-host udev, procfs or ZFS state.
* `environment.nim:97, 110` - a substituted environment publishes
  `origin: "test-fixture"` and `hostScope: false` unless the witness declares
  that the fixture stands for the host, so a fixture pass publishes fixture
  scope.
* `cli/ownership.nim:121-141` (`requireOwnershipRoots`) - the **advisory** roots
  of the selection stage: a production build returns the host defaults and reads
  no environment variable; the substitution variables are read only under
  `ironkeeperTestSeams`. `cli/ownership.nim:201-206` - only a seam build hands
  roots to a pass.
* `cli/storage.nim:90-110` (`requireRoots`) - the same rule for discovery: a
  production binary uses the real roots and does not read
  `IRONKEEPER_SYSFS_ROOT`, `IRONKEEPER_DEV_ROOT` or `IRONKEEPER_UDEV_ROOT`.
* `docs/adr/0017-production-collection-authority-from-own-observations.md`
  states exactly this enforced boundary: the request carries no observation
  roots, alternative roots exist only in a seam build, a substitution replaces
  the environment **as one value**, and a caller that hands roots to a
  production collector does not type-check.

Executed witnesses:

* `tools/gate_production_authority.sh` - **new in this continuation**. It
  compiles one probe that performs the review counterexample
  (`request.roots.sysfsRoot = <fixture>`) and requires opposite results: the
  production type-check must be refused *for the right reason*
  (`undeclared field: 'roots'`), and the seam type-check must succeed as the
  positive control. Executed at this subject:

  ```
  gate: PASS production-authority: a production compilation refuses the
         authority-bearing observation roots
  gate: PASS production-authority: the test-enabled build still accepts the
         qualified synthetic environment (positive control)
  gate: PASS production-authority
  ```

* `tests/integration/storage_cli_tests.nim:929-977` - the compiled **production**
  binary is given `IRONKEEPER_TEST_TOOL_DIR`, `IRONKEEPER_SYSFS_ROOT`,
  `IRONKEEPER_DEV_ROOT` and `IRONKEEPER_UDEV_ROOT` pointing at the fixture host.
  It executes no fixture tool, reports no fixture path, and identifies itself as
  `build_variant: production`; the positive control is the test-enabled binary,
  which does execute the marker and does find the fixture device. Executed:
  `storage-integration (179 checks)` ok.
* `tests/unit/storage_ownership_tests.nim:1355-1400` - restricted host
  visibility is measured separately from the environment that was read:
  `a pass whose view of the host was restricted publishes no host-wide view`,
  `the restricted view is published as a partial obligation`, `the published
  origin of a fixture pass is the fixture`, `a host-scoped pass with a
  restricted view establishes no host-wide coverage`. Executed:
  `storage-ownership (382 checks)` ok.

## W1B - selection and active-effect authorization

Source-confirmed enforcement:

* `collect.nim:97-116` - a request carries **expectations only**:
  `expectedRegistration`, `expectedIdentityKind`, `expectedIdentityValue`. The
  observed identity, its confidence and the registration are published by the
  pass itself (`collect.nim:72-95, 1039-1040`).
* `collect.nim:1041-1050` - the expectation is reconciled against the
  collector's own fresh preliminary inventory **before the pass begins**, and
  therefore before any active backend can run.
* `collect.nim:1114-1123` - the same reconciliation runs again against the
  observation **inside** the interval, still before the metadata probe is
  entered.
* `collect.nim:1127-1153` - the interval closes with a re-observation of the
  subject; a registration change or a disappearance returns the observations
  **unsealed**.
* `ownership/metadataprobe.nim:303-328` - the opened descriptor is verified
  against the device the pass resolved, with mandatory geometry, before the
  first byte is read; a substituted descriptor is refused and closed.

Executed witnesses (`tests/unit/storage_ownership_tests.nim:1096-1205`):

* `a subject that took over the number of the authorized device is refused`,
  naming the observed registration `77` against the authorized `42`;
* `no collection pass is minted for the substituted subject`, `no digest of a
  collection pass is published for it`, `and no sealed ownership report is
  published for it`;
* `the metadata backend was never entered for the substituted subject` -
  `metadataprobe.probeInvocationCount()` is **zero**;
* `a subject that inherited the registration as well is still refused` - the
  persistent identifier the authorization was made against separates the two
  devices, the refusal names both the observed and the expected identifier, and
  the counter is still zero (`and the metadata backend was never entered for it
  either`);
* the positive control: `the pass whose expectation matches the fresh
  observation finalises` and `the positive control entered the metadata backend
  exactly once` - without it the zeros would prove only that a counter had
  never been read;
* `a subject whose persistent identity was not observed is refused`, with the
  counter still zero.

Executed at this subject inside `storage-ownership (382 checks)` ok, and the
counter semantics survive the W3 replacement of the backend: the counter counts
entries into the metadata backend, and the backend is now the libblkid boundary.

## W1C - one eligibility evaluator

Source-confirmed enforcement:

* `safety/guard.nim:203-318` - `assessEligibility(report, intent, subject,
  registration, boundary)` is the **one** operation-specific evaluator. Its
  inputs are the policy version (`236-238`), the subject and registration of the
  sealed collection (`241-250`), the observed execution scope (`257-260`), the
  identity confidence (`263-267`), the residual-metadata obligation
  (`276-283`), the three completenesses (`292-309`) and the positive blockers
  (`315-317`). No caller-supplied boolean and no stale CLI record field is an
  input; the required provider set follows `isIntrusive(intent.operation)`
  (`292`).
* The same procedure runs at all three boundaries: initial evaluation
  (`guard.nim:551-553`), post-acquisition revalidation (`guard.nim:366-377`,
  inside `revalidationReason`) and immediately before consumer entry
  (`guard.nim:753-769`). Entry first verifies that the evidence at the boundary
  is a collection this process finalised (`guard.nim:735-740`), so a capability
  cannot carry an old report into a new operation.
* Geometry and the registration of the **descriptor** are established by
  `verifyHandle` at the same three boundaries, because only the kernel states
  them (`guard.nim:363-364, 574-599, 726-734`).

Executed discriminators against the real guard boundary (`acquireGuard`,
`runGuarded`, `isAuthorized`, `revalidationReason`):

* identity became ambiguous after selection: `a refresh that lost the
  authoritative identity revalidates nothing` (`storage_ownership_tests.nim:1704-1709`);
* registration changed: `:492`, `:703`, `:1159`, and the end-of-interval
  witness at `:997-1005`;
* provider completeness became incomplete: `an incomplete refresh revalidates
  nothing` (`:1731-1735`) and `the consumer is refused when a mandatory
  obligation became unavailable after the acquisition` (`:1846-1855`);
* mandatory prerequisite unavailable: `a refresh that left the residual metadata
  unprobed revalidates nothing` (`:1712-1719`) and `the same pass revalidates
  nothing for an intrusive operation whose prerequisites are open` (`:1700-1706`);
* positive blocker appeared after acquisition: `the consumer is refused when a
  positive blocker appeared after the acquisition`, refusal names the ownership
  that appeared at the consumer boundary, and the refused capability is revoked
  (`:1796-1820`);
* policy version changed: `an intent that names another policy revalidates
  nothing` (`:1724-1728`), `the guard refuses a policy version it does not
  enforce` (`:1437`), `a window issued under another policy version does not
  authorise` (`:716`);
* consumer entry cannot be bypassed: `the consumer boundary refuses an ungranted
  guard`, `the consumer of an ungranted guard did not run`, `the consumer still
  did not run` (`:1888-1894`) and `the refused second entry ran no consumer`
  (`:1789`).

The isolated build contributes only the kernel's ABI answer for one fixture
descriptor (`installSeamDescriptor`); it contributes no report, no capability
and no verdict, and a production build compiles none of it.

## W1D - collection and descriptor lifecycle

Source-confirmed enforcement:

* `collect.nim:1127-1153` - the observation interval closes with a re-observation
  of the subject **before** the pass is sealed. A changed registration or a
  vanished subject returns the observations with `finalised: false` and a named
  failure, while the provider results completed up to that point are preserved
  in the returned report.
* `collect.nim:1089-1099` - a `defer` retires the pending identity of every pass
  that does not seal, including a pass abandoned through an exception, so an
  unsuccessful attempt leaves no reusable pending authority.
* `safety/devicehandle.nim` - one descriptor, one responsible owner:
  `acquireReadOnly`, `verifyHandle`, `close`, with the same verified handle
  re-verified at acquisition and before consumer entry.
* `ownership/metadataprobe.nim:337-346` - an unresolved probe keeps descriptor
  custody instead of closing it underneath a worker that may still be reading,
  and reports itself incomplete rather than reporting a clean finish.

Executed witnesses:

* end-of-interval reconciliation (`storage_ownership_tests.nim:990-1023`):
  `a subject re-registered at the end of the interval seals nothing`,
  `and the refusal says the subject was no longer there when the interval
  closed`, `the refusal places the change at the end of the interval of the
  pass`, `the refusal names the two generations it observed` (`from 42 to 77`),
  `the refusal preserves the providers the pass completed`, `a pass refused at
  the end of its interval leaves nothing pending` (`pendingPasses()` unchanged);
  the positive control is `a subject that keeps one registration through the
  interval seals`;
* descriptor ownership and cleanup at the real consumer boundary
  (`:1773-1878`): `seamDescriptorOpens` and `seamDescriptorCloses` are equal
  after a granted run and after a refusal at entry, and
  `seamDescriptorLive(...) == 0` in every case - including the consumer that
  raised an exception (`the consumer boundary closes the descriptor it acquired
  when the consumer raises`);
* preserved findings after a later failure: `the metadata provider keeps the
  signatures it found before it was cut short`, `and keeps the ones it found
  after a chain failed` (`storage_ownership_tests.nim:1534-1566`, executed with
  the W3 backend).

## Verification executed for this closure

| Gate | Result |
| --- | --- |
| `nim check` of `ownership/metadataprobe.nim`, `safety/blkidapi.nim` | no errors |
| unit suite built with `-d:ironkeeperTestSeams` | `unit-suites` ok; `storage-ownership` 382 checks; run exit 0 |
| integration suite | `integration` 102, `storage-integration` 179, `storage-profiles` 101 checks; run exit 0 |
| `tools/gate_production_authority.sh` | PASS - production refusal with the right reason + seam positive control |

Log: `.factory/evidence/irk05-c/unit-suite-after-blkid-integration.log`.

## What this document does **not** claim

* No native host-scope witness is executed here. The W1 witnesses run on a
  macOS workstation against fixtures; `hostScope` on a fixture pass is a witness
  declaration, not an observation of a real host. Native amd64/arm64 execution
  is W4 work and is recorded separately as pending.
* Operator acceptance on the operator host has not been performed.
* The W1C consumer-boundary witnesses run in the seam build; the production
  artefact contains no seam, which is what
  `tools/gate_production_authority.sh` and the compiled-CLI isolation witness
  establish.

W1A-W1D are closed at the source and witness level on this subject: each
mandatory witness named in the assignment exists as a test that exercises a
production procedure, and each was executed. W1 closure is claimed only at that
level; native and operator qualification remain open and are recorded under
W4/W7.
