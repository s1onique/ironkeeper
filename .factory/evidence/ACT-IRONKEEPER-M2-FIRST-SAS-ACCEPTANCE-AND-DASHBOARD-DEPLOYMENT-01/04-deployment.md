# 04 — production dashboard deployment (W3): DEPLOYED

**Status: deployed and verified on `2026-12-13T17:40:13Z`.** The
predecessor deferred this deployment because preconditions 1–2 were unmet
at the time; both became satisfied when the first physical worker
terminated at `2026-12-13T17:36:32Z` and its receipt was published. The
procedure below is the one the predecessor recorded, executed in order.
Nothing was rebuilt and no qualification was repeated, because the
artefact identity had not changed.

## Precondition ledger

| # | Precondition | Status at `2026-12-13T16:34:30Z` | Status at deployment |
|---|---|---|---|
| 1 | The first physical worker has terminated | **NOT SATISFIED** — `active (running)`, InvocationID `d7e1db4e91b0458498a12d1a3b0615c6`, MainPID `64546` | **satisfied** — unit `inactive`/`dead`, `MainPID=0`, `ps -p 64546` empty, `terminal.json` published `2026-12-13T17:36:32Z` |
| 2 | Worker custody and reservation are settled | **NOT SATISFIED** — the job holds `custody.json` and an active admission reservation on `8:144`; no terminal receipt is published | **satisfied** — job `completed`, `active_job_count = 0`, no worker process, request record carries `claimed_at: ""` |
| 3 | No other physical operation is active | satisfied — `active_job_count = 1`, and it is the campaign itself | **satisfied** — `active_job_count = 0`, `job_count = 3`, `findings` empty |
| 4 | Native Linux qualification passes | **satisfied** — see `03-native-dashboard-qualification.md` | **satisfied and not repeated** — the artefact digest is unchanged, so the qualification still applies to the deployed subject |
| 5 | The production artefact's source and digest are established | **satisfied** — commit `8a20f589a258a9e95d7dd3081190291d8f318def`, digest `aca024b4f96b8b63d5f91d5943028fb45f7ce6dd3f959f0b2f92a298d969c0b8` | **re-verified immediately before installation** — same digest, embedded commit string `8a20f589…` present, `d516ba2…` absent |

Restarting the control-plane service while the worker runs would be a
change to the supervision environment of an in-flight physical operation,
and the ACT forbids it. Deployment therefore waits for a terminal
receipt; the accepted implementation is intact and qualified.

## What is preserved for the deployment (recorded before any change)

| Item | Value |
|---|---|
| Incumbent executable | `/usr/local/bin/ironkeeper`, digest `d9a5fd83cd23c7e7e099f4481849b2728d4a511e0f88c061d9e3e373974ee948`, source commit `d516ba29cc6fb11148dfc99a146363e157277fd1` |
| Incumbent service | `ironkeeper.service`, started `2026-12-13T15:20:24Z`, `production` variant, control socket `/run/ironkeeper/control.sock`, dashboard `127.0.0.1:9187` |
| Service configuration | `/etc/ironkeeper/ironkeeper.json` (unchanged; its content is quoted verbatim in the session record and is not modified by this ACT) |
| Pinned executable of the running job | `/var/lib/ironkeeper/executables/d9a5fd83cd23c7e7e099f4481849b2728d4a511e0f88c061d9e3e373974ee948/ironkeeper`, `pin.json` source path `/usr/local/bin/ironkeeper` |
| Historical job records | `/var/lib/ironkeeper/jobs/job-20260101T000000Z-9001`, `…-9002` (fixture history) and `/var/lib/ironkeeper/jobs/job-20261213T153619Z-0001` (the campaign) |
| Operator maintenance authority | `/etc/ironkeeper/maintenance-scope.json`, digest `868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781`, window `2026-12-13T15:36:03Z..23:36:03Z`; prior documents preserved as `maintenance-scope.json.pre-first-physical-2026-12-13T15:36:03Z`, `.c2-prev`, `.saved`, `maintenance-scope.c1-campaign.json` |
| Detector qualification authority | `/var/lib/ironkeeper/qualification/residual-detectors.record` (4 records, unchanged) |
| Inventory at handoff | 15 physical devices, 8 SAS |
| Accepted artefact staged for deployment | `/root/irk-m2-fsa01/build/ironkeeper`, digest `aca024b4…0b8`, `production`, links `libblkid.so.1` |
| Preserved copy of the incumbent for rollback | the running binary remains at `/usr/local/bin/ironkeeper` **and** content-addressed at `/var/lib/ironkeeper/executables/d9a5fd83…ee948/ironkeeper`; deployment will additionally copy it to `/usr/local/lib/ironkeeper/custody/ironkeeper-d516ba2` before the atomic replace |

## The exact deployment procedure, authorised or not by the successor

1. Confirm the worker has terminated and `terminal.json` exists; read it
   and finish W1 first. A deployment that starts before the receipt exists
   cannot verify "correct terminal disposition, correct media verdict,
   actual final physical coverage".
2. Re-verify `sha256sum /root/irk-m2-fsa01/build/ironkeeper` =
   `aca024b4…0b8`, and that its embedded commit is
   `8a20f589a258a9e95d7dd3081190291d8f318def`.
3. `cp --preserve=mode,ownership /usr/local/bin/ironkeeper
   /usr/local/lib/ironkeeper/custody/ironkeeper-d516ba2` and record its
   digest.
4. Install atomically into the same directory as the target
   (`install -m 0755 … /usr/local/bin/.ironkeeper.new`, then `mv`), so the
   name never refers to a partial file.
5. `systemctl restart ironkeeper.service` — and nothing else.
6. Verify: unit `active`; `system.status` reports the new commit and
   digest; `production` variant; `ldd /usr/local/bin/ironkeeper` resolves
   `libblkid.so.1`; `curl` the dashboard for HTTP 200; the socket answers;
   inventory still 15 devices; the campaign job is visible with its
   terminal disposition, media verdict and final coverage; no new job was
   created; the receipt and checkpoint digests are unchanged.
7. If any step fails, restore `ironkeeper-d516ba2` over
   `/usr/local/bin/ironkeeper`, restart the service, and keep every job
   record, receipt and checkpoint.

The operator-facing URL after deployment is unchanged:
`http://127.0.0.1:9187/` on the host, reachable from a workstation with
`ssh -L 9187:127.0.0.1:9187 root@192.168.50.201`.

## Execution record (`2026-12-13T17:39:58Z`–`17:40:20Z`)

| Step | Action | Observed result |
|---|---|---|
| 1 | Confirm termination and read the receipt first | unit `inactive`/`dead`, `MainPID=0`, `terminal.json` present; W1 completed before any change (see `02-first-sas-result.md`) |
| 2 | Re-verify the staged artefact | `sha256sum /root/irk-m2-fsa01/build/ironkeeper` = `aca024b4f96b8b63d5f91d5943028fb45f7ce6dd3f959f0b2f92a298d969c0b8`; embedded commit `8a20f589a258a9e95d7dd3081190291d8f318def` present, `d516ba29…` absent; `ldd` resolves `libblkid.so.1` |
| 3 | Preserve the incumbent | `cp --preserve=mode,ownership /usr/local/bin/ironkeeper /usr/local/lib/ironkeeper/custody/ironkeeper-d516ba2` → digest `d9a5fd83cd23c7e7e099f4481849b2728d4a511e0f88c061d9e3e373974ee948`, mode `0755`, `3250584` bytes |
| 4 | Install atomically | `install -m 0755 … /usr/local/bin/.ironkeeper.new`, then `mv` over `/usr/local/bin/ironkeeper`; digest after the move = `aca024b4…0b8` |
| 5 | Restart only `ironkeeper.service` | `systemctl restart ironkeeper.service`; `active`/`running`, `MainPID 133248`, InvocationID `5460c6b01cea4309a31a46664491703f`, started `2026-12-13T17:40:13Z` |
| 6 | Verify | see the verification table below |
| 7 | Rollback taken? | **No** — every verification condition passed, so the preserved incumbent was not restored |

The worker unit, the maintenance window and the detector qualification record
were not touched. No job was submitted, resumed or replayed.

## Live verification after the restart

| Condition | Evidence | Result |
|---|---|---|
| Unit state | `systemctl show` → `ActiveState=active`, `SubState=running` | **pass** |
| Service identity | `system.status` (`2026-12-13T17:40:20Z`): `source.commit 8a20f589a258a9e95d7dd3081190291d8f318def`, `source.build_variant production`, `executable.path /usr/local/bin/ironkeeper`, `executable.digest aca024b4f96b8b63d5f91d5943028fb45f7ce6dd3f959f0b2f92a298d969c0b8`, `executable.failure ""` | **pass** |
| Startup journal | `source 8a20f589… (0.1.0-dev, production), executable aca024b4…` | **pass** |
| Dynamic linkage | `ldd /usr/local/bin/ironkeeper` names `libblkid.so.1` (1 match) | **pass** |
| Control socket | `/run/ironkeeper/control.sock` answers `system.status`, `job.status`, `attestation.report` | **pass** |
| Dashboard | `GET /` → HTTP `200`, `28631` bytes, sha256 `b71e8bc7e6d69666cc5bc8889ab54577baf271fc114425e6f79900561ae39156`; headings `IRONKEEPER`, `Active operations`, `Detected media`, `Historical operations` | **pass** |
| Dashboard API | `GET /api/v1/status` `200` (`29de8b80…`), `/api/v1/devices` `200` `19719` B (`f7e12877…`), `/api/v1/jobs` `200` `67471` B (`1ce257c1…`), `/api/v1/jobs/job-20261213T153619Z-0001` `200` `53475` B (`de42c9b2…`) | **pass** |
| Inventory | `device_count 15`, `inventory_complete true`, `findings` empty | **pass** |
| Job count | `job_count 3` — the campaign, `…-9001` and `…-9002`; `active_job_count 0`; **no new job** | **pass** |
| Receipt unchanged | `terminal.json` sha256 `09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a` (identical to the pre-deployment value) | **pass** |
| Checkpoint unchanged | `checkpoint.json` sha256 `8cc1cbd82755b97fb7098daa4af07416c4045fa136c465e234136227cf02ce0e` (identical) | **pass** |
| Operator authority conserved | `/etc/ironkeeper/maintenance-scope.json` sha256 `868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781` (unchanged) | **pass** |
| Detector qualification conserved | `/var/lib/ironkeeper/qualification/residual-detectors.record` sha256 `06f55ea21d0b5828c7312d559b9d07d0a5affcd457efd539ea6441b1c6868eb9`, `4` detector records, mtime `2026-12-12T15:06Z` (unchanged) | **pass** |
| Service configuration conserved | `/etc/ironkeeper/ironkeeper.json`: `allow_destructive_operations false`, `allow_tests_on_in_use_devices false`, `require_explicit_enrollment true` (unchanged) | **pass** |

## What the deployed dashboard now presents for the campaign

Read from the live `/api/v1/jobs/job-20261213T153619Z-0001` document
(`53475` bytes, sha256 `de42c9b21a5011fe5c374dd1dbd10c1d7a897674a219724f8973947dd142dca7`)
and the served HTML, i.e. from the deployed service, not from a copied state
root:

| Presentation | Value | Why it is correct |
|---|---|---|
| Physical disk identity | `sdj · IBM-EXS/IBM-ESXS ST9900805SS`, `naa.5000c50059ad07db`, `6XS362L10000B2399EB6`, key `8:144`, registration `18`, `900185481216` bytes, `protocol sas` | the live inventory and the operation name the same WWN; `association: identity_confirmed`, `basis: wwn`, reason "the world-wide name of the operation and of the device are the same", `present: true`, `observed_at 2026-12-13T17:40:13Z` |
| Execution state | `state: completed`, reason "recovered from the published terminal receipt: the execution completed with the media verdict INCOMPLETE (the media assessment is incomplete; the execution is not)" | execution state and assessment verdict are presented as **separate** facts, and the state is derived from the receipt rather than from the worker's exit |
| Media verdict | `terminal.verdict: INCOMPLETE`, `stage: TERMINAL`, `policy_version irk-media-qualification-policy-1`, one reason `mandatory_observation_missing` — "scsi.pending_defect_count was not observed at both points of the scan" | the original verdict is shown unmodified, with its reason, beside the execution state |
| Final coverage | `terminal.coverage`: `bytes_read 900185481216` of `capacity_bytes 900185481216`, `bytes_requested 900185481216`, `complete true`, `coverage_basis_points 10000`, `transfers 858484`, `direct_io true` | the **terminal** coverage is shown, not the `9900` bp live sample; the live progress block is still labelled as the last live sample (`17:36:21Z`) |
| Thermal | `terminal.thermal`: `122` observations, `29`–`31 °C`, approved limit `60 °C` | the receipt's own observations, none invented |
| Historical checkpoint | `checkpoint.durability.status: unverified`, reason "the terminal receipt acknowledges a durable publication without stating the identity of the publication it acknowledged, so the acknowledgement names no checkpoint and equal coverage is not accepted in its place" | **conservative**: this worker predates `publication_digest`, so the dashboard refuses to call the checkpoint durable even though the receipt acknowledges publication — it does not present an unverified acknowledgement as verified |
| Historical jobs | `job-20260101T000000Z-9001` and `…-9002` present as `abandoned` | a job without a receipt is shown as `abandoned`, not as `completed` |
| Automatic replay | none — `active_job_count 0`, `job_count 3`, `attempt 1` | the deployed service starts no operation; its own startup line says "no operation is started by the service" |

## Operator-facing URL

`http://127.0.0.1:9187/` on the host, reachable from a workstation with
`ssh -L 9187:127.0.0.1:9187 root@192.168.50.201`. The address is unchanged
by the deployment: the service still binds `127.0.0.1:9187`.

## Rollback position

No rollback was required. Had one been needed, the authoritative sources are
`/usr/local/lib/ironkeeper/custody/ironkeeper-d516ba2` (digest
`d9a5fd83cd23c7e7e099f4481849b2728d4a511e0f88c061d9e3e373974ee948`, created by
step 3 of this deployment) and the content-addressed pinned copy at
`/var/lib/ironkeeper/executables/d9a5fd83…ee948/ironkeeper`. Note honestly that
the pre-existing `/usr/local/bin/ironkeeper.prev-d516ba2` hashes to
`a4a1445171bb13b59b61628ef6012172932b8c27273f1b1e4209442a5fcf102a`, **not** to
`d9a5fd83…`, so despite its name it is not a copy of the incumbent executable
and must not be used as a rollback source.
