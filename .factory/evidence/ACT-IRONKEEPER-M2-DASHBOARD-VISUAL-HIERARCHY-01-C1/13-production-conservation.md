# 13 — Authoritative production conservation (W9.4)

Every value below was read from the **production** paths themselves. No candidate
copy stands in for an original, and no digest was inferred from a manifest.

## 1. Production executable and service

| Property | Entry authority | Re-observed at W9 |
|---|---|---|
| `/usr/local/bin/ironkeeper` SHA-256 | `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1` | `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1` |
| `ironkeeper.service` MainPID | 1012017 | `1012017` |
| `NRestarts` | 0 | `0` |
| `ActiveEnterTimestamp` | — | `Mon 2026-12-14 15:26:03 MSK` |
| listener 9187 | production | `127.0.0.1:9187 pid=1012017` |

The production service was not restarted, replaced or signalled at any point in this
ACT. `NRestarts=0` and an unchanged `ActiveEnterTimestamp` are the evidence for that,
not a promise.

## 2. Original evidence, re-hashed in place

| Document | Path | SHA-256 | Matches entry authority |
|---|---|---|---|
| First physical surface receipt | `/var/lib/ironkeeper/jobs/job-20261213T153619Z-0001/terminal.json` | `09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a` | **yes** |
| First physical SAS diagnostic receipt | `/var/lib/ironkeeper/jobs/job-20261214T122710Z-0001/terminal.json` | `61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f` | **yes** |
| Surface checkpoint | `…/job-20261213T153619Z-0001/checkpoint.json` | `8cc1cbd82755b97fb7098daa4af07416c4045fa136c465e234136227cf02ce0e` | unchanged |

The candidate's copies of these two jobs carry the same `checkpoint.json` digest,
which confirms the candidate was serving copies and that the copies agree with the
originals. The originals remain the authority.

## 3. Authority and qualification material

| Document | Path | SHA-256 | State |
|---|---|---|---|
| Detector qualification record | `/var/lib/ironkeeper/qualification/residual-detectors.record` | `9ca2dbe6f7aeb8ba19395c06f7ba1d4398844d3cba58fe1a0f3f7205a27da06c` | unchanged, matches `9ca2dbe6…` |
| Installed maintenance authority | `/etc/ironkeeper/maintenance-scope.json` | `868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781` | matches `868c96cb…`, `expires_at 2026-12-13T23:36:03Z` — **expired** |

No maintenance authority was materialised, renewed or consumed. No detector record
was installed, activated or edited; its original bytes are untouched. The
applicability of the existing seven-entry record to this build is therefore a
statement about a *conserved* record, not about a fresh campaign.

## 4. Job registry and worker roster

```
/var/lib/ironkeeper/jobs: 4 entries
  job-20260101T000000Z-9001
  job-20260101T000000Z-9002
  job-20261213T153619Z-0001
  job-20261214T122710Z-0001
```

Unchanged. No job was submitted, cancelled, replayed or advanced by this ACT, and no
worker process exists on the host. The two `9001`/`9002` entries are the long-standing
fixtures; the two `2026…` entries are the historical physical operations.

## 5. What changed on the host, and what did not

Changed (all invocation-owned and explicitly authorised):

* `/root/irk-c1-9d86f0c/` — the clean checkout of the frozen subject.
* `/root/irk-c1-campaign/` — the campaign log and the transcription script.
* `/root/irk-c1-build.log` — the qualified build log.
* `/root/ironkeeper-staging/9d86f0ca…/` — the staged qualified artifact.
* listener `127.0.0.1:19188` — now the qualified successor instead of the preview
  (pid 2411402 → 2525690 → 2526116 across the restart-conservation step).
* `/root/irk-m2vh/log/serve.log` — the candidate's own log, appended to.

Not changed: the production executable, the production service, its start timestamp,
the production job registry, both original receipts, the checkpoint, the detector
record, the maintenance authority, the production control socket, and the qualified
predecessor on 19187 (pid 2147832 throughout).

## 6. Acceptance state

```
C1-AC50 PRODUCTION_CONSERVATION   PASS (§1-§4)
C1-AC57 AUTHORITATIVE_PRODUCTION_CONSERVATION PASS (§1-§4: every digest re-read from production)
```
