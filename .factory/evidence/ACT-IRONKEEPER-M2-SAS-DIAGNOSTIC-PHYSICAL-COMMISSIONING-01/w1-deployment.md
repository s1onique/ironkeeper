# W1 — Operator-authorised deployment

Host `192.168.50.201`. Raw observations: `w1-deployment.txt` (installation log
followed by the verification transcript).

## 1. Authority

Deployment was held in W0 pending explicit approval and was performed only
after the operator answered, verbatim:

> Approved — deploy the successor and restart ironkeeper.service only

The approval names both halves of the authorised action — the deploy and the
single-unit restart — and nothing else was done: no rebuild, no package
install, no unit-file edit, no configuration change, no physical command.

## 2. Preserved incumbent (rollback)

`started_at_utc=2026-12-14T12:26:03Z`

```
/root/irk-stage/rollback-pre-c1-146f349-20261214T122600Z/
107a3dadb740850ce7a169769c5a192e5ce4978ecf33e0a8cdecd8e23d332303  ironkeeper.incumbent
06f55ea21d0b5828c7312d559b9d07d0a5affcd457efd539ea6441b1c6868eb9  residual-detectors.record.incumbent
```

The incumbent executable (`da0d60ae…` / `107a3dad…`) and the installed
four-entry qualification record are copied byte-for-byte with a
`SHA256SUMS` manifest beside them, so a rollback is a two-file restore. The
predecessor stage `/root/irk-stage/c1-3a17e47` and the staged superseded
`final-6c707c1` remain in place and untouched.

## 3. Atomic installation

Both files were installed the incumbent way — write to a sibling temporary
name on the *same* filesystem, then `rename(2)` over the target — so a reader
never observes a partially written executable or record:

```
install -o root -g root -m 0755 /root/irk-stage/c1-146f349/ironkeeper \
        /usr/local/bin/.ironkeeper.new
install -o root -g root -m 0644 /root/irk-stage/c1-146f349/residual-detectors.record \
        /var/lib/ironkeeper/qualification/.residual-detectors.record.new
mv -f /usr/local/bin/.ironkeeper.new /usr/local/bin/ironkeeper
mv -f /var/lib/ironkeeper/qualification/.residual-detectors.record.new \
      /var/lib/ironkeeper/qualification/residual-detectors.record
```

Installed digests, read back from the live paths:

```
750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1  /usr/local/bin/ironkeeper
9ca2dbe6f7aeb8ba19395c06f7ba1d4398844d3cba58fe1a0f3f7205a27da06c  /var/lib/ironkeeper/qualification/residual-detectors.record
```

Both equal the staged digests exactly. The record installed is the conserved
seven-entry superset of the same util-linux 2.41.5 qualification that W0
established as the applicable one; the four-entry incumbent record is the
preserved rollback artefact.

`systemctl restart ironkeeper.service` — `restart_exit=0`, `is-active` →
`active`. No other unit was started, stopped or reloaded.

## 4. Verification

**Live executable digest and embedded source commit.** The service process
reports itself from the bytes it is running:

```
/usr/local/bin/ironkeeper version --json
  build_variant: production
  source_commit: 146f3498ca062f79c390e47d7fee819ea19a92cc
  source_qualified: true
```

and the journal for the new invocation:

```
ironkeeper[1012017]: ironkeeper: source 146f3498ca062f79c390e47d7fee819ea19a92cc
  (0.1.0-dev, production), executable 750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1
```

The API agrees on both: `source.commit = 146f3498…`, `executable.digest =
750e2255…`, `executable.failure = ""`.

**Control socket.** `/run/ironkeeper/control.sock`, `srw------- root root`,
recreated at 15:26 — the runtime directory was recreated by the same unit
start, and the service logged `listening on unix
/run/ironkeeper/control.sock and tcp 127.0.0.1:9187`.

**HTTP API.** `GET /api/v1/status` → `status: running`, `role: service`,
`started_at 2026-12-14T12:26:03Z`, `findings: []`, dashboard
`127.0.0.1:9187`.

**Inventory completeness.** `inventory_complete: true`,
`inventory_observed_at 2026-12-14T12:26:03Z`, `inventory_failure: ""`,
`device_count: 15` — the same fifteen physical devices the incumbent
observed, so the successor's inventory is complete on this host.

**Historical registry conservation.** All three job directories survive with
unchanged bytes, and the completed job's whole custody chain is intact:

```
job-20260101T000000Z-9001   job-20260101T000000Z-9002   job-20261213T153619Z-0001
terminal.json 09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a
job.json      ae897d411bd561a5fb1a0d9811e94ae3917dda30e8d8979a4e606f64fac76406
custody.json  2f24c95fc530be5f47b18b9222c55ff9c1b97b003936171d16cd19c6473a7b59
worker.json   b920b2ab599abc7167b0018ff593ff4df56af8fbab15c104c16dcd7fa40bccd4
submission.json cca76d30e3e997fa7329a1039f815442adcede266f14c2fa17864c13d6f7e265
requests/676cd143….json 90038a00039fca31f41ef85e70980c4fd9041fbad83b0519802b96d593770034
```

The job list still reports exactly the same three jobs in the same states
(`completed`, `abandoned`, `abandoned`); `job_count: 3`,
`active_job_count: 0`.

**Absence of unauthorised replay.** The restart created no job: the
`find … -newermt "2026-12-14 12:26:00 UTC"` scan over
`/var/lib/ironkeeper/jobs` returned nothing, and the unit list still shows the
same 47 loaded job units with no new transient unit. The journal records
`no operation is started by the service`. Recovering the process resumed no
physical scan — the media verdict of the historical job is untouched and
still `INCOMPLETE`.

## Verdict

W1 completes. The exact qualified successor is installed atomically, only
`ironkeeper.service` was restarted, the live executable digest and embedded
source commit are `750e2255…` / `146f3498…`, the control socket and HTTP API
answer, inventory is complete over 15 devices, every historical receipt is
conserved byte-for-byte, and no operation was replayed. No rollback was
needed; the rollback artefacts remain available.
