# 11 — The live served candidate (W7.4 – W7.7)

## 1. What is serving on 19188

Only the unqualified preview was replaced. Its identity was reconciled *before* it
was touched:

```
cmdline : /root/ironkeeper-staging/e6435e1a.../ironkeeper serve --config /root/irk-m2vh/ironkeeper.json --http-port 19188
exe     : /root/ironkeeper-staging/e6435e1a.../ironkeeper   (sha256 44300523...)
owner   : pid 2411402, listening on 127.0.0.1:19188
```

That exact PID was terminated through its own listening-socket identity (no
`pgrep | kill` pipeline), the port was observed free, and the successor was started
with the same isolated configuration:

```
/root/ironkeeper-staging/9d86f0ca06ac0c7e971c5164d961f6b8e0c101e8/ironkeeper \
  serve --config /root/irk-m2vh/ironkeeper.json --http-port 19188
```

Listener state afterwards:

```
127.0.0.1:19187  pid=2147832   (qualified predecessor, untouched)
127.0.0.1:19188  pid=2525690   -> exe .../9d86f0ca.../ironkeeper, sha256 prefix 0a81b159
127.0.0.1:9187   pid=1012017   (production, untouched)
```

## 2. Live HTTP results (against the real listener, not `route()`)

| Route | Status | Bytes |
|---|---:|---:|
| `/` | 200 | 139872 |
| `/index.html` | 200 | 139872 |
| `/api/v1/status` | 200 | 924 |
| `/api/v1/devices` | 200 | 54730 |
| `/api/v1/jobs` | 200 | 148406 |
| receipt — `job-20261213T153619Z-0001` (surface) | 200 | 171595 |
| receipt — `job-20261214T122710Z-0001` (diagnostic) | 200 | 65065 |
| interpretation — diagnostic job | 200 | 23491 |
| interpretation — surface job | 404 | 72 |
| events — diagnostic job | 200 | 57174 |
| events — surface job | 404 | 74 |
| unknown job | 404 | — |
| path traversal `..%2f..%2fetc%2fpasswd` | 404 | — |
| non-numeric page `events/abc` | 400 | — |

The two 404s on the surface job are correct, not failures: that job has no
diagnostic report and no corrected interpretation, and the service says so rather
than inventing one.

## 3. Two things this candidate does *not* do — recorded, not smoothed

### 3.1 An out-of-range page is served, not refused

```
events/9999 -> 200  page field 9999  events 7
events/-1   -> 200  page field -1    events 7
events/abc  -> 400
```

A non-numeric page is refused with `400`, but an out-of-range or negative page
returns a normal page of events with the requested page echoed back. The route is
therefore **bounded by type, not by range**.

This is recorded as a finding with its reproduction. It is *not* corrected here: the
pagination route is service code, and §2.2 of the ACT protects the diagnostic
acquisition and decoding boundary from this ACT's edits. Changing paging semantics
to satisfy a witness would be exactly the out-of-scope correction the ACT tells me to
report instead of performing. `C1-AC46` is therefore recorded as **partial**: every
required route answered, but "invalid page refusal" holds only for the non-numeric
case.

### 3.2 The historical large-response fixture is not reproduced

The earlier native operational witness established a 49,172-byte report with 2,048
events at 50 per page across 41 pages. The diagnostic job served by this candidate
paginates in pages of 6–7 events (page 0 → 6, page 59 → 7), so its roster is roughly
an order of magnitude smaller and its page geometry is different.

The fixture that produced the 2,048-event roster was not recovered. Per W7.6:

```
HISTORICAL_LARGE_RESPONSE_EVIDENCE=CONSERVED
FINAL_SUBJECT_LARGE_RESPONSE_REEXERCISED=false
```

`C1-AC48` is **NOT_EXECUTED** and stays visible in the acceptance matrix. Generating
a synthetic 2,048-event fixture now and presenting it as a re-exercised native
witness would be the manufactured PASS the ACT forbids; the conserved historical
evidence is cited instead, and it belongs to an earlier subject.

## 4. Live RPC results (Unix socket, non-authorising methods only)

Socket `/root/irk-m2vh/run/control.sock`, the candidate's own:

| Method | Result |
|---|---|
| `system.status` | `result.status = "running"`, role `service` |
| `inventory.list` | `complete = true` |
| `job.list` | job roster returned |
| `job.status {job_id: …-0001}` | `state = "completed"`, recovered from the published checkpoint |
| `attestation.report` (no job) | error `1003` — `"no job is registered"` |
| `no.such.method` | error `-32601` — not in the vocabulary |
| malformed body (`not json at all\n`) | error `-32700` — `"the request is not valid JSON"` |
| unterminated frame (no `\n`) | no reply within 10 s — the newline is the frame delimiter |

No operation-starting RPC was issued. The refusals above are all non-authorising,
and the socket is the candidate's own, never the production control socket.

## 5. Restart conservation

The successor alone was restarted (pid `2525690` → `2526116`):

```
exe after restart : /root/ironkeeper-staging/9d86f0ca.../ironkeeper  (sha256 0a81b159)
jobs before = 4   jobs after = 4
authority.json  sha256 868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781  (unchanged)
checkpoint.json sha256 8cc1cbd82755b97fb7098daa4af07416c4045fa136c465e234136227cf02ce0e  (unchanged)
/api/v1/status -> 200 ; / -> 200
production 9187 pid 1012017 unchanged ; predecessor 19187 pid 2147832 unchanged
```

No job was submitted, replayed or advanced by the restart, and no worker appeared.

## 6. NV05 — the one reversal still not executable

`NV05` (a derived report bound to the wrong receipt being accepted) remains
`NOT_EXECUTED`. Observing that refusal live would require placing a deliberately
mismatched interpretation artifact where the service would read it — writing into
protected service state. The refusal lives in code the ACT forbids me to modify, and
the observation would require an unauthorised write, so the obligation stays open and
visible rather than being manufactured by a frontend proxy.

## 7. Acceptance state

```
C1-AC45 ISOLATED_SUCCESSOR_SERVING_ON_19188    PASS  (§1)
C1-AC46 LIVE_HTTP_CAMPAIGN_PASS                PARTIAL (§2/§3.1: all routes answered; page refusal only for non-numeric)
C1-AC47 LIVE_RPC_CAMPAIGN_PASS                 PASS  (§4)
C1-AC48 LARGE_RESPONSE_WITNESS_PASS            NOT_EXECUTED (§3.2)
C1-AC49 CANDIDATE_RESTART_CONSERVATION         PASS  (§5)
C1-AC50 PRODUCTION_CONSERVATION                PASS  (§1/§5; re-observed in 13-production-conservation.md)
```

The comparison the operator is invited to make is therefore a real one — two live
instances, both loopback, different binaries — with two specific properties
explicitly not claimed: bounded paging by range, and the large-response roster.
