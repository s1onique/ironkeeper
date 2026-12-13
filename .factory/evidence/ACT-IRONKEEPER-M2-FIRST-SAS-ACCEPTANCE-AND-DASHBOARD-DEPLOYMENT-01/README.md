# ACT-IRONKEEPER-M2-FIRST-SAS-ACCEPTANCE-AND-DASHBOARD-DEPLOYMENT-01

## Disposition

`FIRST_PHYSICAL_SAS_STILL_RUNNING`

The physical campaign's worker was observed alive and progressing at every
observation of this ACT, so terminal media acceptance and production
deployment are deferred. The native dashboard qualification **passed** on
the laboratory host at the exact accepted commit, and the accepted
artefact is staged with its identity established. Nothing was restarted,
signalled, replaced or opened, and no second physical operation was
started.

## Documents

| File | Work item | Result |
|---|---|---|
| `01-reconciliation.md` | W0 — reconcile the actual physical operation | reconciled; **worker running** |
| `02-first-sas-result.md` | W1 — first physical SAS evidence assessment | **deferred** (no terminal receipt) |
| `03-native-dashboard-qualification.md` | W2 — native dashboard qualification | **passed** (with two declared limitations) |
| `04-deployment.md` | W3 — production dashboard deployment | **deferred** (preconditions 1–2 unmet) |
| `05-fleet-readiness.md` | W4 — remaining SAS fleet and concurrency increment | reconciled; increment **named, not implemented** |

Large historical evidence is **not** duplicated here. The receipts,
checkpoints, logs and served documents are referenced by path and digest on
the host; only their identities and the observations drawn from them are
committed.

## Identities

| Subject | Identity |
|---|---|
| Repository branch / HEAD | `act/ironkeeper-device-ownership-safety-01` / `8a20f589a258a9e95d7dd3081190291d8f318def` |
| Accepted dashboard implementation | `05bac035`, `805e8fca`, `8a20f589` (entry HEAD contains all three) |
| Incumbent deployed implementation | commit `d516ba29cc6fb11148dfc99a146363e157277fd1`, executable digest `d9a5fd83cd23c7e7e099f4481849b2728d4a511e0f88c061d9e3e373974ee948` |
| Qualified native production artefact (staged, **not** deployed) | commit `8a20f589a258a9e95d7dd3081190291d8f318def`, digest `aca024b4f96b8b63d5f91d5943028fb45f7ce6dd3f959f0b2f92a298d969c0b8` |
| Physical job / worker unit | `job-20261213T153619Z-0001` / `ironkeeper-job-20261213T153619Z-0001.service`, InvocationID `d7e1db4e91b0458498a12d1a3b0615c6`, MainPID `64546` |
| Medium | `naa.5000c50059ad07db` / `6XS362L10000B2399EB6` / IBM-ESXS ST9900805SS / `900185481216` bytes, key `8:144`, registration `18` |
| Operator authority | `/etc/ironkeeper/maintenance-scope.json`, digest `868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781`, `2026-12-13T15:36:03Z..23:36:03Z` |

## Acceptance conditions — actual status

| Condition | Status |
|---|---|
| `PHYSICAL_JOB_IDENTITY_RECONCILED` | **MET** — job, worker invocation, boot id, pinned executable, medium, registration, capacity and authority agree across job record, checkpoint, custody, manifest, submission and pin |
| `PHYSICAL_TERMINAL_EVIDENCE_VERIFIED` | **NOT MET** — no terminal receipt exists (`attestation.report` error `1002`) |
| `SURFACE_COVERAGE_RECONCILED` | **NOT MET** — coverage is live progress (`505376931840` B at `16:34:30Z`), not terminal coverage |
| `SAS_TELEMETRY_ASSESSED` | **NOT MET** — the baseline is captured; the final observation is published only in the terminal receipt |
| `THERMAL_EVIDENCE_ASSESSED` | **NOT MET** — no temperature observation exists yet; the live field is absent by contract |
| `TERMINAL_CHECKPOINT_RECONCILED` | **NOT MET** — only the in-flight checkpoint (sequence `109`) exists |
| `MEDIA_VERDICT_INDEPENDENTLY_ASSESSED` | **NOT MET** — there is no verdict to assess yet; none was invented |
| `WORKER_CUSTODY_SETTLED` | **NOT MET** — the worker holds custody and the reservation |
| `NATIVE_DASHBOARD_QUALIFICATION` | **MET** — 30 suites, 0 failing; `dashboard-operation-presentation` 194; `dashboard-transport-badge` 36 (8 JS-host checks declared inconclusive); `service-durability` 193 on Linux |
| `EXACT_PRODUCTION_BUILD_IDENTITY` | **MET** — commit `8a20f589…`, digest `aca024b4…0b8`, `production`, `libblkid.so.1` linked, no writing interface, no test seams |
| `DASHBOARD_DEPLOYED` | **NOT MET** — deferred by W3 preconditions 1–2 |
| `HISTORICAL_EVIDENCE_CONSERVED` | **MET** — no receipt, checkpoint, job record, pinned executable or authority document was modified; the side-instance exercise used a copy |
| `NO_UNAUTHORIZED_REPLAY` | **MET** — no submission, resume, restart or replay occurred |
| `OPERATOR_AUTHORITY_CONSERVED` | **MET** — `maintenance-scope.json` unchanged (digest `868c96cb…09781`); no extension or revocation |
| `REMAINING_SAS_FLEET_RECONCILED` | **MET** — eight SAS disks reconciled by stable identity; seven unauthorised candidates named; firmware availability stated honestly |
| `EPIC_BOARD_UPDATED` | **MET** — `EPICS.md` carries this ACT's section with the actual observations |

A running operation does not satisfy terminal acceptance; an incomplete
observation does not become a media verdict; a served HTML document does
not establish browser acceptance.

## What a successor must do, in order

1. Re-observe the worker once it has terminated and read
   `attestation.report` (W1.1–W1.6). Do not restart, resume or replay.
2. Only if the receipt exists and the custody and reservation are settled,
   perform W3 per `04-deployment.md`.
3. Record the operator's browser acceptance separately; it is not
   established by anything in this bundle.
4. Raise the evaluator corrections identified by the W1.5 assessment as a
   **separate** backlog item; do not reopen the evaluator inside an
   acceptance ACT.
