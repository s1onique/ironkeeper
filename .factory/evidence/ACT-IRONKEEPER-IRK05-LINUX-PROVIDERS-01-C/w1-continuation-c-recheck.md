# W1 — production authority boundary, continuation C recheck

Tested source identity: `0bdad923175718e9afcff5576e1f29482ea3536c` (branch `act/ironkeeper-device-ownership-safety-01`).
Build and suites were rebuilt against this tree.

## The defect this session found and fixed

The working tree carried an **uncommitted** modification to
`src/ironkeeper/storage/safety/maintenance.nim` that replaced the maintenance-window subject
check `if scope.subjectKey != subject:` with `if false:`, disabling the guard's
maintenance-authority subject boundary.

Executed evidence **before** the fix (`build/unit_tests`, exit 1):

```
FAIL storage-ownership (5 of 396 checks failed)
  - T: expected a window over another device does not authorise this device
  - T: the refusal names the device the window does not cover: expected to find not the selected device 8:99 in 
  - T: the refusal names the device the window does not cover: expected to find not the selected device 8:99 in the exclusive acquisition of .../missing-block-device failed: No such file or directory
  - T: expected the guard never reached the descriptor for a subject the window does not cover
  - T: a refused maintenance authority caused no collection: expected 18 but got 19
```

A window issued for one device was carrying the guard to the acquisition of a
**different** device: exactly the consumer-entry bypass W1C forbids. The check was
restored and the file returned to its committed state (`git diff --exit-code` on that
path is clean).

## Executed evidence **after** the fix

```
ok   storage-witness (82 checks, 3420 ms)
ok   strictjson (82 checks, 67 ms)
ok   validator-adapter (51 checks, 28 ms)
ok   unit-suites
exit=0
```

Full unit suite: exit 0, all 22 suites ok, `ok storage-ownership (396 checks)`.
Contract suite: `ok contract-suites`, exit 0. Integration suite: `ok integration-suites`, exit 0.

## W1A — observation environment

```
gate: PASS production-authority: a production compilation refuses the authority-bearing observation roots
gate: PASS production-authority: the test-enabled build still accepts the qualified synthetic environment (positive control)
gate: PASS production-authority
```

* **Production compilation refuses arbitrary authority-bearing root injection.**
  A **type** boundary, not a runtime check: `CollectionRequest.roots` and
  `rootsHostScope` exist only under `when defined(ironkeeperTestSeams)`, so a
  production build has no field to inject into and the probe does not compile at
  all (`undeclared field: 'roots'`).
* **The test-enabled build still accepts the qualified synthetic environment.**
  The second phase is the positive control: without it the first phase would pass
  on a probe that failed to compile for any reason at all.
* **Restricted or incomplete host visibility cannot establish host-wide coverage.**
  `establishesHostCoverage` requires `visibilityScope`; a fixture environment is
  never host-scoped, so a pass at a fixture publishes fixture scope and
  establishes no host-wide coverage (`ownership/environment.nim:131`).
* **A production CLI cannot mint host execution authority from a fixture host.**
  `requireOwnershipRoots` returns the host defaults in a production build
  (`cli/ownership.nim:135-142`); the request carries no roots at all
  (`cli/ownership.nim:201-206` is inside the test seam).

## W1B — selection versus observed identity

The request carries **constraints**, never assertions: `expectedRegistration`,
`expectedIdentityKind` and `expectedIdentityValue` state what the authorized
selection *expected*; the pass publishes what it *observed*
(`ownership/collect.nim:97-123`).

The reconciliation runs at **three** points, each before any active backend:

1. `preliminaryConflict` — before the pass is begun (`collect.nim:1044`);
2. `intervalConflict` — inside the interval, before `observePass` (`collect.nim:1112`);
3. `closing` — at the end of the interval, before sealing (`collect.nim:1128`).

The mandatory counterexample is a **live witness**, not a report field:
`tests/unit/storage_ownership_tests.nim:1247-1300`. The CLI selected the device at
8:16 and the operator authorized its bounded metadata read; that device then
disappeared and another inherited its number. The pass refuses, and:

* `no collection pass is minted for the substituted subject` (ordinal <= 0);
* `no digest of a collection pass is published for it`;
* `no sealed ownership report is published for it`;
* **`the metadata backend was never entered for the substituted subject` —
  `metadataprobe.probeInvocationCount() == 0`.** The refusal precedes the first byte.

The stronger form (the inheriting device also inherited the registration) is
refused by the persistent identifier. The **positive control** at the end enters the
backend exactly once, so the zero counts above are not vacuous.

## W1C — one eligibility evaluator

`assessEligibility` (`safety/guard.nim:203`) is the **single** evaluator, called at
all three boundaries:

* initial evaluation — `guard.nim:552`;
* post-acquisition revalidation — `guard.nim:369`;
* consumer entry — `guard.nim:752`.

It is **operation specific** (`requiredProviders(isIntrusive(intent.operation))`),
and every input comes from the fresh sealed collection: the policy version, the
subject, the registration, the observed execution scope, the identity confidence,
the residual-metadata obligation, the three completenesses and the blockers.
A stale CLI `DeviceRecord` field and a caller-supplied boolean are not inputs.

The mandatory discriminators are live witnesses:

| Discriminator | Witness |
|---|---|
| Identity becomes ambiguous after initial selection | `storage_ownership_tests.nim:1593` |
| Registration changes | `storage_ownership_tests.nim:1118` |
| Provider completeness becomes incomplete | `storage_ownership_tests.nim:1962` |
| Mandatory prerequisite becomes unavailable | `storage_ownership_tests.nim:302` (intrusive prerequisite set) |
| Positive blocker appears after acquisition | `storage_ownership_tests.nim:1928` |
| Policy version changes | `storage_ownership_tests.nim:1553` |
| Consumer-entry evaluation cannot be bypassed | `storage_ownership_tests.nim:2004-2010` |

The consumer-entry boundary is exercised through the **real** `runGuarded`
consumer, not through a report field.

## W1D — collection and descriptor lifecycle

* **Subject identity is reconciled at the end of the observation interval before
  sealing.** `authorityAtIntervalEnd` re-observes the environment and the pass
  refuses to seal if the subject is gone or its registration changed
  (`collect.nim:1128-1146`; witness `storage_ownership_tests.nim:1118`).
* **Every unsuccessful collection attempt leaves no reusable pending authority.**
  The begun pass owns a pending identity and the `defer` block retires it on every
  path that does not seal (`collect.nim:1093-1097`); witness
  `storage_ownership_tests.nim:1130` and `:1138` (`pendingPasses()`).
* **Every opened descriptor has exactly one responsible owner and guaranteed
  cleanup.** The exclusive descriptor is released and a closed descriptor is refused
  (`storage_devicehandle_tests.nim:406`, `:412`, `:415`); the descriptor of a
  consumer that raised was closed **exactly once** and no fixture descriptor
  survived the exception (`storage_ownership_tests.nim:1990-1993`).
* **Positively established findings are preserved when an acquisition later fails.**
  A cut-short probe preserves its positive finding as a blocker
  (`storage_ownership_tests.nim:2186-2189`), and a pass refused at the end of its
  interval preserves the providers it completed (`storage_ownership_tests.nim:1128`).

## Verdict

W1A, W1B, W1C and W1D are witnessed at the tested source identity above.
The boundary is a source-and-compilation boundary and claims nothing native.

The `if false:` regression that this session found was an **uncommitted**
working-tree modification. It was restored to the committed state rather than
committed as a change, so the recorded history of `maintenance.nim` was never
altered and no safety check was weakened in the published branch.
