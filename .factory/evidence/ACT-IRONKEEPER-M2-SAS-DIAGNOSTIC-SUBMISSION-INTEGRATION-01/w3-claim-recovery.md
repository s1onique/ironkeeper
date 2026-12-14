# W3 — Request-claim recovery conservation

Subject: `ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-SUBMISSION-INTEGRATION-01` /
FINALIZATION-C1, work item W3. Corrections were made against the entry worktree
(`e7ccfc70`, tree `c111e0bb`) and exercised on the isolated Linux amd64 host
`192.168.50.201` in `/root/irk-c1/work` with the repository-pinned Nim 2.4.2
(`/root/irk-c1/tmp/nim/nim-2.4.2`). No production service was touched and no
worker unit was submitted during this work.

## 1. The publication and reclamation order that was inspected

`service/operations.nim:startJob` publishes, in this order, and each step is a
durable side effect of the previous one:

| step | action | durable effect |
|---|---|---|
| 1 | `claimRequest` | `requests/<request-identity>.json`, exclusive (`O_EXCL`) |
| 2 | `writeJobArtifacts` | `jobs/<job>/manifest.json`, `jobs/<job>/authority.json` |
| 3 | `pinExecutable` | `executables/<digest>/ironkeeper` (content addressed) |
| 4 | `publishRecord` | `jobs/<job>/record.json` (`jsAccepted`, names the unit) |
| 5 | `publishSubmissionOnce` | `jobs/<job>/submission.json` (`pending`) |
| 6 | `submitWorker` → `systemd-run` | the worker unit |
| 7 | `updateSubmission` | the observed outcome (`submitted`/`rejected`/`unresolved`) |

Reclamation is `reclaimOrphanedClaim`, called from `startJob` when the request
identity already has an owner, and `recoverJobs`/`reconcileRecord` is the restart
reconciliation that classifies what a previous control plane left behind.

## 2. Is concurrent publication excluded?

Established from the code, not assumed:

* The control plane is a **single `poll()` loop in one process**
  (`daemon.nim:runService`), and `startJob` runs inline in that loop. Two
  submissions cannot interleave inside this process.
* The claim itself is an **exclusive creation** (`publishExclusive`,
  `O_CREAT|O_EXCL`), so two publishers cannot both hold one request identity even
  across processes; the loser is refused by the kernel.
* The service is one systemd unit over one state directory, and no second
  control plane is authorised by the repository's supervision contract, so a
  *concurrent* publisher is not a supported state.

Therefore the reachable recovery question is not "two publishers at once" but
"what does the durable state left by one interrupted publisher mean". That is the
question the correction answers.

## 3. Reproduced defects

Three reachable defects were reproduced at the entry implementation.

### D1 — a conclusively refused pre-worker submission burned the authorisation

`claimIsOrphaned` was `not fileExists(record)`. A submission that `systemd-run`
**refused** (a completed client run with a non-zero status → `usRejected` →
submission `rejected`, job `failed`, no invocation, no pid) published a record,
so its claim was never reclaimed and the identical request was refused forever
as *"the request was already submitted as the job …; a request identity launches
one worker"* — although the durable evidence proves no unit was created and no
worker started. The request identity is fixed by the authorisation and the
subject, so an identical retry can never mint a different identity: the
operator's authorisation window was consumed by a refusal that executed nothing.

### D2 — the reclaim removed whatever claim was at the path

`reclaimOrphanedClaim` classified one job and then removed
`requestIndexPath(stateDirectory, requestIdentity)` without establishing that the
entry still named that job. A claim that a publisher had replaced by the time the
action ran was taken away from the publisher that owned it.

### D3 — `ENOENT` was conflated with an unreadable or unresolved claim

`requestOwner` reports `ok == false` for an absent claim, an unreadable claim and
a claim that names no job alike, and `startJob` treated every `ok == false` as
"no claim" and went on to re-claim. The re-claim then failed exclusively with a
reason that named neither the unresolved state nor the evidence, so an operator
was told "the request identity could not be claimed" about a claim that exists.

## 4. Bounded correction

`service/operations.nim` only. No record format changed, no new dependency, no
concurrency mechanism.

* `RequestClaimState`
  (`rcsAbsent|rcsOwned|rcsUnpublished|rcsUnsubmitted|rcsRefused|rcsUnresolved`)
  and `classifyRequestClaim`, which derives the state from the durable evidence
  the persistence contract makes conclusive:

  | evidence | state | reclaimed? |
  |---|---|---|
  | no record | `unpublished` | yes — the record precedes the submission |
  | record, no submission intent | `unsubmitted` | yes — the intent precedes `systemd-run` |
  | submission `rejected`, no acknowledged worker | `refused` | yes — the manager answered |
  | submission `pending`/`unresolved` | `unresolved` | **no** — the client may have been running |
  | submission `submitted` | `owned` | **no** |
  | record or intent unreadable | `unresolved` | **no** — an unreadable record is not an absent record |

* `ReclaimableClaimStates = {rcsUnpublished, rcsUnsubmitted, rcsRefused}` is the
  only set the reclaim acts on; `claimIsOrphaned` is now that classification.
* `reclaimOrphanedClaim` removes the entry only when the classification is
  reclaimable **and** the entry still names the job the decision was made about
  **and** the removal succeeded; otherwise it returns `false` and removes
  nothing.
* `startJob` branches on the classification: `owned` → refuse the duplicate
  (unchanged); `unresolved` → refuse and **preserve** the claim, naming the
  reason; reclaimable → reclaim and continue. A claim index that exists but
  cannot be read as a claim is refused as unresolved instead of being re-claimed
  over, so `ENOENT` is distinguished from unreadable or unobservable state.

`startJob`'s claim removal on a failed artefact/pin/record/intent publication is
retained: those paths remove the claim they themselves just created and published
no submission intent, which `classifyRequestClaim` independently classifies as
`unsubmitted`.

## 5. Witnesses (production boundaries)

`tests/unit/service_durability_tests.nim:witnessOrphanedClaimReclaim`, rewritten.
It exercises the durable evidence of each boundary through the production actions
(`claimRequest`, `publishRecord`, `publishSubmissionOnce`, `updateSubmission`,
`classifyRequestClaim`, `claimIsOrphaned`, `reclaimOrphanedClaim`) and the
production restart reconciliation (`initState` + `attachJobs` + `recoverJobs`):

1. claim, no record → `unpublished` → reclaimed → re-claimable;
2. record, no submission intent → `unsubmitted` → reclaimed → the retry works;
3. `rejected` submission, no worker identity → `refused` → reclaimed → **the
   authorisation the manager refused can be submitted again** (D1);
4. `pending` and `unresolved` submissions → `unresolved` → preserved, the
   duplicate is still refused, and the restart leaves the job `jsUnresolved`
   with the claim still present (a worker launch cannot be excluded);
   4c. `submitted` submission → `owned` → never reclaimed;
5. a claim naming another job → the reclaim removes nothing and the
   replacement's claim is intact (D2);
6. an absent index entry versus a garbage index entry → the entry is not
   re-claimed over and is left byte-identical (D3).

Run at the corrected tree:

```
ok   service-durability (241 checks, 3532 ms)
```

The predecessor witnesses for replay, restart, terminal conservation, checkpoint
durability, pinning and ambiguous submission are retained unchanged in the same
suite and run inside the same 241 checks.

## 6. Reversal witnesses (non-vacuity)

Each correction was disabled in place, rebuilt, and the witness re-run; the
implementation was then restored and verified byte-identical
(`cmp … && echo restored-byte-identical`).

**R1 — classification reversed to `not fileExists(record)`** (the entry
discriminator): `FAIL service-durability (5 of 241 checks failed)`

```
  - T: expected a job without a submission intent is reclaimable
  - T: expected the request of the partial publication can be retried
  - T: expected a conclusively refused submission does not burn the authorisation
  - T: expected the refused submission's claim is reclaimed
  - T: expected the authorisation the manager refused can be submitted again
```

**R2 — replacement re-verification removed from the reclaim**:
`FAIL service-durability (3 of 241 checks failed)`

```
  - T: expected a reclaim decided about another job removes nothing
  - T: expected the claim still names the publisher that replaced it
  - T: expected the replacement's claim was not taken away
```

Restored: `restored-byte-identical`, `ok service-durability (241 checks, 3541 ms)`.

## 7. Honest limits of this evidence

* The five interruption states are exercised as the **durable states the
  interruption leaves**, produced by the same production publication actions, in
  the same order `startJob` uses. No live control plane was killed for this
  witness. The live kill/restart behaviour is the predecessor's operational
  restart witness, which is retained and is re-run in W5 at the final subject.
  This account claims no more than that.
* The `systemd-run` boundary was not entered by this work: the witnesses stop at
  the durable submission record, which is exactly what a refused submission
  leaves behind. `submitWorker` itself is unchanged.
* Nothing here starts, resumes or cancels an operation, and no device is opened.
