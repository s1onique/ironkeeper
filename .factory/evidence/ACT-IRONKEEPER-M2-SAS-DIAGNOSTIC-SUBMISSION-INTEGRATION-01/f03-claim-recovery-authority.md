# F03 — fail-closed request-claim recovery

Subject: `ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-SUBMISSION-INTEGRATION-01` /
FINALIZATION-C1, residual finding **F03**. Corrected against the entry worktree
and exercised on the isolated Linux amd64 host `192.168.50.201` with the pinned
Nim 2.4.2. No production service was restarted, no worker unit was submitted on
the host, and no physical device was opened.

## 1. The residual defect

`fileExists()` was still the discriminator for both the job record and the
submission intent:

```nim
if not fileExists(paths.record):            return (rcsUnpublished, ...)
if not fileExists(submissionPath(...)):     return (rcsUnsubmitted, ...)
elif fileExists(requestIndexPath(...)):     ...      # the claim index
not fileExists(path)                                 # the removal verification
```

`fileExists` answers a boolean, and the boolean is false for `ENOENT`, for
`EACCES`, for `ELOOP`, for an I/O error and for an object that is not a regular
file alike. A permission-denied or otherwise unobservable record therefore read
as "never published" and the operator's authorisation was reclaimed on it; a
directory in place of a document read the same way.

The second defect is in the supervision contract. `classifySubmission` reaches
`usRejected` for a **completed** `systemd-run` run with a non-zero status. That
is the **client's** error code. A `systemd-run` whose reply is lost after the
manager accepted the start job is indistinguishable, from the client side, from
a refusal - so a non-zero client exit does not by itself establish that no unit
was created, and the previous classification consumed the authorisation on it.

## 2. The corrected boundary

* **`service/atomic.nim`** gains the typed filesystem observation
  `observeFile(path, limit): FileObservation` with
  `fokAbsent | fokPresent | fokUnobservable`. Absence requires the `errno` of
  `stat` to be `ENOENT`; every other failure, and an object that is not a
  regular file, is `fokUnobservable`; `fokPresent` carries the bytes read under
  the existing bound.
* **`service/operations.nim`** uses it for all three decisions:
  * the record: absent → `unpublished`; unobservable → `unresolved` (preserved);
    present but unreadable/malformed → `unresolved` (preserved);
  * the submission intent: absent → `unsubmitted`, but **an acknowledged worker
    identity takes precedence** and makes a missing intent contradictory
    evidence, which is preserved; unobservable → preserved; malformed →
    preserved;
  * the claim index: only a confirmed absence permits claiming; an entry that
    exists, is a directory, or cannot be observed is refused and left untouched;
  * the removal verification: `unobservable` is not evidence of removal.
* **`usRejected` is reconciled with the manager, not with the client.** Before a
  refusal is treated as conclusive, the **unit** is observed
  (`readUnitState(unitName(jobId))`): a unit that exists preserves the claim, a
  unit whose state cannot be observed preserves it, and only a unit systemd
  reports as not existing permits `rcsRefused`. `usSubmitted` remains `owned`
  and `usPending`/`usUnresolved` remain preserved. The serialization authority
  (one `poll()` loop, `O_CREAT|O_EXCL` claim) is untouched; no concurrency
  architecture was introduced.
* **`service/units.nim`** gains one test-only seam (`installSeamUnitObservation`,
  `clearSeamUnitObservations`) that substitutes *where* the unit observation
  comes from; the classification of the resulting state stays on the production
  path, and a production build always asks systemd.

## 3. Mandatory witnesses

`tests/unit/service_durability_tests.nim:witnessOrphanedClaimReclaim`, over the
production actions (`claimRequest`, `publishRecord`, `publishSubmissionOnce`,
`updateSubmission`, `classifyRequestClaim`, `claimIsOrphaned`,
`reclaimOrphanedClaim`, `attachJobs`, `recoverJobs`):

| # | Witness | Result |
|---|---|---|
| 1 | confirmed absence of the record before publication permits recovery | `unpublished` → reclaimed → re-claimable |
| 2 | confirmed absence of the intent before submission permits recovery | `unsubmitted` → reclaimed → the retry works |
| 3 | unobservable record preserves the claim | `ELOOP` record → `unresolved`, not reclaimed |
| 4 | unobservable intent preserves the claim | `ELOOP` intent → `unresolved`, not reclaimed |
| 5 | unexpected object at either path preserves the claim | directory at the record path and at the intent path → `unresolved`, not reclaimed |
| 6 | acknowledged worker identity with a missing intent preserves the claim | `unresolved`, reason names the contradiction |
| 7 | pending / unresolved supervisor submission preserves the claim | `unresolved`; restart leaves `jsUnresolved`; never replayed |
| 8 | replacement claim remains conserved | a reclaim decided about another job removes nothing |
| + | a client refusal whose unit exists or cannot be observed | `unresolved`, never reclaimed |
| + | a refusal with an acknowledged worker identity | `unresolved`, never reclaimed |
| + | the conclusively refused pre-worker retry (predecessor witness) | reclaimed, re-submittable |

```text
ok   service-durability (280 checks, 4402 ms)
```

All predecessor durability and replay witnesses are retained unchanged in the
same suite and run inside the same 280 checks.

## 4. Non-vacuity

Each correction was disabled in place, rebuilt with the pinned toolchain and
re-run; the source was restored, verified byte-identical and re-run green.

| Reversal | Result |
|---|---|
| **R1** every `stat` failure is treated as absence (the `fileExists` discriminator) | `4 of 280 checks failed`: the unobservable record and the unobservable intent are classified as absent and reclaimed |
| **R2** a completed non-zero client run is treated as a conclusive refusal (the unit is not observed) | `6 of 280 checks failed`: the existing unit and the unobservable unit both stop preserving the claim |
| **R3** a missing intent overrides an acknowledged worker identity | `3 of 280 checks failed`: an acknowledged worker with no intent is reclaimed |
| restoration | `restored-identical`, `ok service-durability (280 checks, 4402 ms)` |

## 5. Honest limits

* The recovery boundaries are exercised as the **durable states** an
  interruption leaves, produced by the same production publication actions in
  the same order `startJob` uses, and through the production restart
  reconciliation. A live control-plane kill was not performed: submitting a
  worker unit would modify the host, which this ACT does not authorise. The
  live restart behaviour is the predecessor's operational restart witness, and
  it is re-run at the final subject in W5 where the campaign allows it.
* The unit observation is `systemctl show` in production. A witness supplies the
  same observation through the test seam, which is compiled out of the
  production artefact; the classification of a found/absent/unobservable unit is
  the production rule in both cases.
* One deliberate behavioural consequence is recorded rather than hidden: a
  refusal can now be reclaimed **only** with a manager-side statement that the
  unit does not exist. A refusal on a host whose unit state cannot be observed
  keeps the claim and requires an operator, which is the fail-closed direction.
