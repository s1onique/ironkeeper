# ACT-IRONKEEPER-M2-FIRST-SAS-ACCEPTANCE-AND-DASHBOARD-DEPLOYMENT-01

## Disposition

`FIRST_PHYSICAL_SAS_TERMINAL_RESULT_ASSESSED_AND_DASHBOARD_DEPLOYED`

The physical campaign terminated at `2026-12-13T17:36:32Z` and published a
terminal receipt; its media verdict is **`INCOMPLETE`** and is preserved
unmodified. The first physical SAS surface of `900185481216` bytes was read
end to end with zero uncorrected read or verify errors; the verdict is
`INCOMPLETE` because one mandatory device-provided gauge
(`scsi.pending_defect_count`) was unavailable at both ends of the scan — an
unavailable device capability, not a media deficiency. The native dashboard
qualification passed at the exact accepted commit, and the qualified
artefact (`aca024b4…0b8`, source `8a20f589…`) is now **deployed and
verified** on the laboratory host.

Nothing was rebuilt, no qualification was repeated (the artefact identity
had not changed), no second physical operation was started, and no
evaluator correction was made.

## Documents

| File | Work item | Result |
|---|---|---|
| `01-reconciliation.md` | W0 — reconcile the actual physical operation | reconciled at handoff; **worker running** at that time |
| `02-first-sas-result.md` | W1 — first physical SAS evidence assessment | **executed** — execution `completed`, media verdict `INCOMPLETE`, full comparison, thermal extremes, checkpoint reconciliation, independent engineering assessment |
| `03-native-dashboard-qualification.md` | W2 — native dashboard qualification | **passed** (with two declared limitations) |
| `04-deployment.md` | W3 — production dashboard deployment | **deployed and verified** at `2026-12-13T17:40:13Z` |
| `05-fleet-readiness.md` | W4 — remaining SAS fleet and concurrency increment | reconciled; increment **named, not implemented** |
| `receipts/` | W1 — exported records | the complete original terminal receipt and the `attestation.report` response, byte-identical to the host |

Large historical evidence is **not** duplicated here. The receipts,
checkpoints, logs and served documents are referenced by path and digest on
the host; only their identities and the observations drawn from them are
committed — with one deliberate exception, the complete terminal receipt,
exported at the operator's request for review.


## Identities

| Subject | Identity |
|---|---|
| Repository branch / HEAD (entry) | `act/ironkeeper-device-ownership-safety-01` / `7c6f2acc6d0c74a47b292baaf9669c8a49563e83` |
| Accepted dashboard implementation | `05bac035`, `805e8fca`, `8a20f589` (entry HEAD contains all three) |
| Former incumbent implementation (replaced) | commit `d516ba29cc6fb11148dfc99a146363e157277fd1`, executable digest `d9a5fd83cd23c7e7e099f4481849b2728d4a511e0f88c061d9e3e373974ee948`, preserved at `/usr/local/lib/ironkeeper/custody/ironkeeper-d516ba2` |
| **Deployed** production implementation | commit `8a20f589a258a9e95d7dd3081190291d8f318def`, executable digest `aca024b4f96b8b63d5f91d5943028fb45f7ce6dd3f959f0b2f92a298d969c0b8`, `/usr/local/bin/ironkeeper`, deployed `2026-12-13T17:40:13Z` |
| Physical job / worker unit | `job-20261213T153619Z-0001` / `ironkeeper-job-20261213T153619Z-0001.service`, InvocationID `d7e1db4e91b0458498a12d1a3b0615c6`, MainPID `64546`, terminal `2026-12-13T17:36:32Z` |
| Medium | `naa.5000c50059ad07db` / `6XS362L10000B2399EB6` / IBM-ESXS ST9900805SS / `900185481216` bytes, key `8:144`, registration `18`, `sdj` |
| Operator authority | `/etc/ironkeeper/maintenance-scope.json`, digest `868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781`, `2026-12-13T15:36:03Z..23:36:03Z` |

## Acceptance conditions — actual status

| Condition | Status |
|---|---|
| `PHYSICAL_JOB_IDENTITY_RECONCILED` | **MET** — job, worker invocation, boot id, pinned executable, medium, registration, capacity and authority agree across job record, checkpoint, custody, manifest, submission and pin |
| `PHYSICAL_TERMINAL_EVIDENCE_VERIFIED` | **MET** — `terminal.json` published `2026-12-13T17:36:32Z`, `171595` bytes, sha256 `09a38300…f36a`, claimed once via `terminal.json.claim`; `attestation.report` answers with the same document |
| `SURFACE_COVERAGE_RECONCILED` | **MET** — terminal coverage `900185481216` B read of `900185481216` requested, `complete true`, `10000` bp, `858484` transfers, `direct_io true` |
| `SAS_TELEMETRY_ASSESSED` | **MET** — 15 comparisons, 7 mandatory: 14 `unchanged`, exactly one `unknown` (`scsi.pending_defect_count` unavailable at both points) |
| `THERMAL_EVIDENCE_ASSESSED` | **MET** — 122/122 observations `observed`, `29`–`31 °C` against an approved `60 °C`, all `within_limit` |
| `TERMINAL_CHECKPOINT_RECONCILED` | **MET** — sequence `240`, `stage terminal`, `coverage_source terminal_outcome`, `covered_bytes = next_offset = capacity`, publication `acknowledged true`; `publication_digest` historically absent and not manufactured |
| `MEDIA_VERDICT_INDEPENDENTLY_ASSESSED` | **MET** — the receipt's `INCOMPLETE` is preserved and independently assessed: no media deficiency observed, the cause is an unavailable device gauge |
| `WORKER_CUSTODY_SETTLED` | **MET** — worker process absent, unit `inactive`, job `completed`, `active_job_count 0` |
| `NATIVE_DASHBOARD_QUALIFICATION` | **MET, with declared limitations** — 30 suites, 0 failing; `dashboard-operation-presentation` 194; `dashboard-transport-badge` 36, of which the **8 checks that execute the served `transportBadge()` in a JavaScript host remain inconclusive** (no `node`/`osascript` on that host); `service-durability` 193 on Linux |
| `EXACT_PRODUCTION_BUILD_IDENTITY` | **MET** — commit `8a20f589…`, digest `aca024b4…0b8`, `production`, `libblkid.so.1` linked, no writing interface, no test seams; re-verified on the host immediately before installation |
| `DASHBOARD_DEPLOYED` | **MET** — installed atomically and `ironkeeper.service` restarted; live identity, inventory, socket, dashboard and the campaign's terminal presentation verified |
| `HISTORICAL_EVIDENCE_CONSERVED` | **MET** — receipt sha256 `09a38300…` and checkpoint sha256 `8cc1cbd8…` unchanged across the deployment; job records and pinned executables untouched |
| `NO_UNAUTHORIZED_REPLAY` | **MET** — no submission, resume or replay; `job_count 3`, `active_job_count 0`, `attempt 1` |
| `OPERATOR_AUTHORITY_CONSERVED` | **MET** — `maintenance-scope.json` unchanged (digest `868c96cb…09781`); no extension or revocation |
| `REMAINING_SAS_FLEET_RECONCILED` | **MET** — eight SAS disks reconciled by stable identity; seven unauthorised candidates named; firmware availability stated honestly |
| `EPIC_BOARD_UPDATED` | **MET** — `EPICS.md` carries this ACT's section with the actual observations |

## Not established by this bundle

* **Browser acceptance is still outstanding.** The deployed dashboard serves
  HTTP `200` and its API documents are verified, but no operator has yet
  confirmed the rendered page in a browser. A served HTML document and a
  verified JSON document do not establish browser acceptance.
* **The eight JavaScript-host `transportBadge()` checks remain
  inconclusive.** They were not executed because no JavaScript host exists on
  the qualification machine; they are neither passing nor failing, and the
  deployment does not change their status.
* **The medium is not qualified for reuse.** The verdict is `INCOMPLETE` and
  `storage_admission` / `pool_approval` are `not_granted`. The engineering
  assessment that no degradation was observed is not a qualification.

## What a successor must do, in order

1. Record the operator's browser acceptance separately against the deployed
   service; it is not established by anything in this bundle.
2. Decide, as a **separate** backlog item, whether `scsi.pending_defect_count`
   availability and the missing `publication_digest` in this worker generation
   warrant an evaluator/worker correction. Do not reopen the evaluator inside
   an acceptance ACT.
3. Treat the seven unauthorised SAS candidates as unauthorised until an
   authority document names each of them.
