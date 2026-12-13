# 04 — production dashboard deployment (W3): DEFERRED

**Status: not deployed. The accepted source implementation is not
failed, and the native qualification passed.** Deployment is deferred
because the ACT's own preconditions are not all satisfied.

## Precondition ledger

| # | Precondition | Status at `2026-12-13T16:34:30Z` |
|---|---|---|
| 1 | The first physical worker has terminated | **NOT SATISFIED** — `active (running)`, InvocationID `d7e1db4e91b0458498a12d1a3b0615c6`, MainPID `64546` |
| 2 | Worker custody and reservation are settled | **NOT SATISFIED** — the job holds `custody.json` and an active admission reservation on `8:144`; no terminal receipt is published |
| 3 | No other physical operation is active | satisfied — `active_job_count = 1`, and it is the campaign itself |
| 4 | Native Linux qualification passes | **satisfied** — see `03-native-dashboard-qualification.md` |
| 5 | The production artefact's source and digest are established | **satisfied** — commit `8a20f589a258a9e95d7dd3081190291d8f318def`, digest `aca024b4f96b8b63d5f91d5943028fb45f7ce6dd3f959f0b2f92a298d969c0b8` |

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
