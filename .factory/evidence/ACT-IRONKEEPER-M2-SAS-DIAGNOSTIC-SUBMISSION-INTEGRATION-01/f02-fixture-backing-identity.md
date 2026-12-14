# F02 — fixture backing-file identity containment

Subject: `ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-SUBMISSION-INTEGRATION-01` /
FINALIZATION-C1, residual finding **F02**. Corrected against the entry worktree
and exercised on the isolated Linux amd64 host `192.168.50.201` with the pinned
Nim 2.4.2. All of this behaviour lives inside `when defined(ironkeeperTestSeams)`
in `src/ironkeeper/service/diagnostic_executor.nim`; a production build contains
none of it.

## 1. Accepted predecessor corrections (not repeated)

The final-component journal symlink protection, the bounded document read on the
bytes actually read, and the exclusion of the native transport in synthetic mode
are accepted as established and were not touched.

## 2. The remaining gap

The backing branch verified that the document's `backing` was a string, resolved
inside the canonical state root, and was a **regular file** as decided by the
opened descriptor. It also compared the *document's* `subject`/`registration`
with the operation's. It never compared the backing file with the **selected
fixture**: any regular file inside the invocation root was accepted as the
fixture's backing, so a document could claim one file was the loop device's
backing while the fixture was backed by another (or by nothing readable).

## 3. The bounded correction

* `fixtureBackingFile(fixture)` observes the backing file of the **selected
  fixture** through the incumbent mechanism - the kernel's own publication at
  `/sys/block/<name>/loop/backing_file`, the observation
  `inventory.fixtureBackedLoop` already makes. A fixture identity that is not a
  plain loop name and a fixture whose backing cannot be read are refusals.
* The backing branch now requires: the selected fixture identity
  (`IRONKEEPER_FIXTURE_AUTHORITY`) to be present; its backing to be observable;
  the observed backing to resolve inside the trusted state root; the document's
  canonical `backing` to equal it; and the **observed** backing (not the
  document's claim) to open as a regular file.
* A test-only seam, `installSeamFixtureBacking`, supplies the observation's
  *source* for a witness. It substitutes where the fixture-to-backing
  observation comes from, never what it means: the reconciliation stays on the
  production path. It is compiled out of a production build.

## 4. The parent-directory substitution boundary

The document is canonicalised and then opened by path, so a substitution of a
**parent** component between the two would carry the open outside the root. The
existing invocation-root ownership contract excludes that substitution, and the
exclusion is now **observed** instead of assumed:

* the document's own parent - the state root - is a directory owned by the
  invoking principal with no group or other write permission, so no other
  principal can add to, remove from or replace anything inside it;
* the root's entry in its parent is protected either because that parent is not
  writable by other principals, or because it carries the sticky bit, in which
  case only the entry's owner may remove or rename it - and the entry is the
  invocation's own.

The witness failed on its first run against the laboratory layout, because
`/tmp` is world-writable; that is the honest answer, and the witness was
corrected to state the actual POSIX guarantee (sticky protection of the entry)
rather than a permissive-parent assumption. No descriptor-relative sandbox was
introduced, and no production functionality was expanded.

## 5. Witnesses at the corrected tree

`tests/unit/service_diagnostic_tests.nim:transportContainmentWitnesses`, all
driving the production transport selection:

```text
ok   service-diagnostic/transport (73 checks, 44 ms)
```

New and changed checks:

| Check | Observation |
|---|---|
| a different regular file is refused as the fixture backing | a real second regular file inside the root is refused; the refusal names the selected fixture; the native probe stayed at zero |
| a backing binding that names a directory is refused | regularity decided by the opened descriptor of the **observed** backing |
| a backing binding with no selected fixture is refused | the claim has nothing to reconcile against |
| an unobservable fixture backing refuses the binding | a fixture whose backing cannot be observed cannot confirm the claim |
| the selected fixture's own backing binding answers | the positive path still works; native probe stayed at zero |
| the invocation root and its entry are not replaceable by another principal | the ownership contract, observed on the root and its parent |
| the parent-directory guarantee | root owned by the invoking principal and not group/other writable; parent either not group/other writable or sticky |

Every refusal asserts `nativeTransportEntriesObserved() == 0`, and the
non-vacuity control at the end of the suite (synthetic mode off) shows the probe
firing, so the zeros are evidence and not a dead instrument.

## 6. Non-vacuity

The fixture reconciliation was removed in place (the identity comparison
deleted), the suite rebuilt with the pinned toolchain and re-run:

```text
FAIL service-diagnostic/transport (2 of 73 checks failed)
  - T: a different regular file is refused as the fixture backing:
       expected sooCommandRefused but got sooCompleted
  - T: the wrong-regular-file refusal names the selected fixture: ...
reversed_exit=1
restored-identical
restored_exit=0
```

The reversal is the entry-state defect exactly: with the comparison gone, a
different regular file of the invocation answers the command as if it were the
fixture's backing.

## 7. Honest limits

* The kernel publication is the observation of a real loop device's backing
  file; in a unit witness the same observation is supplied through the seam, and
  the reconciliation itself is the production rule.
* This is not a general filesystem sandbox: it is the identity of one fixture's
  backing file and the containment that already existed.
