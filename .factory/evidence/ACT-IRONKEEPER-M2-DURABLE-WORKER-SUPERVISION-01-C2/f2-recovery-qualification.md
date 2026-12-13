# F2 — Historical-evidence reconciliation qualification

ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01-C2 — FINALIZATION
Observed 2026-12-13 against the current reconciler on `root@192.168.50.201`
(Linux 7.0.2-6-pve, x86_64).

## This is not a newly executed interrupted native scan

This record qualifies the **incumbent reconciler** against a *genuine,
preserved* interrupted attempt produced by the **predecessor C2 campaign**. It
is a **historical-evidence reconciliation qualification**. It is **not** a new
fixture scan, **not** a new admission attempt, and **not** a physical operation.
The original final-subject live **Witness C remains unobserved**: substituting
this evidence for that gate requires an explicit operator decision.

No new fixture maintenance authority was materialised. No admission-retry
campaign was started. Nothing was resumed.

## The preserved evidence (read-only)

Job directory `/var/lib/irk-c2-state/jobs/job-20261213T135504Z-0001`:

| fact | observation |
| --- | --- |
| record state | `recovery_required` |
| terminal receipt | absent (`terminal.json` does not exist) |
| checkpoint | present, sequence `1`, `covered_bytes` `1048576`, capacity `2147483648`, source `periodic_progress` |
| device | key `7:4`, registration `50`, boot `b5665439-6b2f-461d-98ab-82d09852e409`, capacity `2147483648` |
| authority digest | `ee35aab70a1522affbe4d8cf18478ef4b69c2bba90623924dc0a56f242628be4` |
| worker | unit `ironkeeper-job-20261213T135504Z-0001.service`, invocation `f61b0c87c857400499c7b677065f2c74`, boot `b5665439-…`, pid `1954`, start ticks `48322209` |
| pinned executable | digest `757d92466b2393348006ee202f4170f7b74a0d543f1bbd97b89df1b0700b47c6` |
| worker absence | `systemctl is-active` = `failed`, `is-failed` = `failed`; no worker process |
| preserved digests | checkpoint `340cc043…d8a5`, job `c25da37c…0972`, manifest `c7b00dbd…a4f2` |

## The isolated mechanism

Harness `tests/unit/recovery_evidence_qualification.nim` (a test build; it
refuses to compile without `-d:ironkeeperTestSeams`, so its seam cannot reach a
production artefact). For each case it:

1. observes the historical worker absent (unit not active) before doing anything;
2. copies the job directory into a **fresh isolated registry**
   (`/var/lib/irk-f2iso-<case>`) and operates only on that copy;
3. relocates **only** the checkpoint's absolute `baseline.manifest` path into the
   isolated registry (the manifest bytes are copied unchanged, so its digest
   still binds) and clears the copy's mutable `progress.bytes_read` so that any
   coverage adoption is observable as a change;
4. calls the production `reconcileRecord` (which calls `adoptRecoveredCheckpoint`
   and `conservesIdentity`).

Every identity binding is preserved verbatim: job, attempt, medium,
registration, device boot, capacity, authority digest, worker
unit/invocation/boot and pinned executable digest. The historical evidence is
never written.

## Results (all three cases PASS)

```text
===== positive =====
the worker of the preserved attempt is genuinely absent            ok
the preserved attempt published no terminal receipt               ok
case = positive, state = recovery_required
progress_bytes_read = 1048576
the exact checkpoint coverage is adopted                          ok
the attempt is recovery_required, not a completion               ok
the reconciliation names the synchronised recovered checkpoint   ok
no terminal receipt was created                                    ok
the adoption is not a replay: no worker unit is active            ok
the durable record carries recovery_required                       ok
the durable coverage is conserved                                  ok
a second reconciliation does not resume or advance coverage       ok
RESULT = PASS (exit 0)

===== mismatch (worker invocation altered) =====
case = mismatch, state = abandoned, progress_bytes_read = (empty)
the mismatched worker invocation is refused                       ok
the attempt is not a completion and its coverage is not adopted   ok
the reconciliation states that the foreign coverage is not imported ok
no coverage was imported from the foreign checkpoint              ok
the durable record carries abandoned                              ok
RESULT = PASS (exit 0)

===== syncfail (required synchronisation failed) =====
case = syncfail, state = unresolved, progress_bytes_read = (empty)
the failed required synchronisation leaves the attempt unresolved  ok
the reconciliation names the unestablished durability             ok
the reconciliation states that no coverage is adopted             ok
no coverage was adopted across the failed synchronisation         ok
the durable record carries unresolved                             ok
RESULT = PASS (exit 0)
```

The positive run adopted exactly the checkpoint coverage (`1048576`), moved the
attempt to `recovery_required`, published no terminal receipt, started no
worker, and a second reconciliation neither resumed nor advanced it. The
mismatch run refused the altered invocation and imported no coverage
(`abandoned`). The synchronisation-failure run left the attempt `unresolved`
and adopted no coverage.

## Identity preservation and evidence immutability

The source checkpoint and the isolated positive copy were compared field by
field: `job_id`, `attempt`, `sequence`, `coverage_source`, `device`, `geometry`,
`coverage`, `authority`, `executable` and `worker` are **identical**; the only
difference is the isolated copy's `baseline.manifest` path, relocated into the
isolated registry. `baseline.manifest_digest` is unchanged
(`c7b00dbd…a4f2`). The historical record is still `recovery_required` with
`progress.bytes_read` `1048576`, and the preserved digests are as recorded
above — the authoritative evidence was not modified.

## Boundary

* Deployed architecture unchanged; native reader and ownership policy unchanged.
* No physical operation, no maintenance authority written, no storage admission.
* The original final-subject live Witness C remains unobserved. This record
  qualifies the reconciler on historical evidence and does **not** substitute
  for that gate without an explicit operator decision.
