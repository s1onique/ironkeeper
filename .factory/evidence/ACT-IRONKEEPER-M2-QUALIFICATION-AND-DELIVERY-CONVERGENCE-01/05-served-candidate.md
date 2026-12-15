# 05 — Served candidate and live delivery

## 1. Running identity

| Property | Observed |
|---|---|
| PID | 2147832 |
| PPID | 1 |
| PGID / SID | 2147832 / 2147832 |
| Started | Tue Dec 15 19:46:30 2026 |
| Command | `/root/ironkeeper-staging/ed9d1adca508b9cab1fb87384a984d79229a2792/ironkeeper serve --config /root/irk-w5/ironkeeper.json --http-port 19187` |
| `/proc/2147832/exe` sha256 | `4b15eea8a0b28bb10f168aa8b58ce78e20311f7f10bae647c41936fb9f3c29f3` |
| cgroup | `session-3954.scope`, transient, state `active (abandoned)` |

The running executable is byte-identical to the staged W4 candidate. An HTTP 200
from an arbitrary process was not accepted as evidence: identity is established
by the executable digest of the listening process, and independently by the
server-published `status.executable.digest` (`4b15eea8a0b28bb1…`) and
`status.source.commit` (`ed9d1adca508b9cab1fb87384a984d79229a2792`).

`PPID=1` plus an abandoned transient scope prove the instance does not depend on
this agent's interactive session.

## 2. Isolation

Invocation-owned state root `/root/irk-w5/state`, its own runtime root, its own
Unix socket, its own loopback port 19187, copied historical evidence, and
absent/non-authorizing maintenance authority. No production registry write, no
physical-device access, no worker submission and no replay.

Production stayed untouched throughout: port 9187, `MainPID 1012017`,
`NRestarts 0`.

## 3. Live HTTP campaign — 15/15 PASS

Exercised against the real listener, not by calling `route()` directly.
Incumbent route names were used; no API endpoint was invented.

| Check | Result |
|---|---|
| Root dashboard document | HTTP 200, 86 202 bytes, `<!DOCTYPE html>`, CSP meta present |
| `/api/v1/status` | 200, candidate digest and commit agree with staging |
| `/api/v1/devices` | 200 |
| `/api/v1/jobs` | 200, 4 jobs |
| Historical job detail | 200 |
| Raw receipt retrieval | 200, bytes conserved |
| Derived interpretation retrieval | 200, digest `4b18a53e…` |
| Background-scan event pagination | 200 |
| Unknown job | refused |
| Invalid page | 400 `malformed_page` |
| Interpretation of a non-diagnostic job | 404 `receipt_not_diagnostic` |
| Bounded evidence behaviour | bounded, no silent truncation |

Member-by-member conservation against the original receipt and the corrected
interpretation was established, using the independently established event and
histogram oracles rather than the server's own totals alone.

## 4. Live Unix-socket RPC campaign — 14/14 PASS

Real isolated socket, bounded reads, absolute deadlines, existing non-authorizing
methods only:

| Method | Result |
|---|---|
| `system.status` | PASS |
| `inventory.list` | PASS |
| `job.list` | PASS |
| `job.status` | PASS, exact job identity |
| `attestation.report` | PASS |

Framing observed: a 55-byte request produced a 1 026-byte document in 0.30 s.
No operation was submitted.

## 5. Restart conservation — PASS

Only the invocation-owned instance was restarted.

- same staged executable identity
- same historical receipt digests
- same corrected interpretation identity
- equivalent device-evidence associations
- equivalent terminal execution states
- 4 jobs, no new job
- no replay, no worker launch, no maintenance authority acquisition
- no historical evidence mutation
- production service unchanged

## 6. Large-response evidence

Recorded honestly, with its limitation named rather than papered over.

The incumbent 2,048-event fixture state root for `job-20261214T143225Z-0003` no
longer exists on the laboratory — a bounded `find` under `/root` returned
nothing. Re-running that fixture would have required the test-enabled binary plus
a native qualifier and an md witness image, and fabricating a 2,048-event receipt
would have manufactured evidence, which the ACT forbids. No physical diagnostic
was run to obtain this witness.

Applicability of the conserved incumbent witness was therefore established by
**code identity** instead:

- `git diff 4d6b66c ed9d1ad -- src/ironkeeper/service/state.nim` contains exactly
  two added hunks, `+1255 diagnosticReceiptFailure` and
  `+1500 derivedInterpretationDocument`, and **zero** hits for
  `pagination|page_size|pageCount|eventPage`.
- `dashboard.nim` hunks are confined to `diagCacheGet`, `diagCacheAdmissible`,
  `diagCachePut`, `openCorrectedInterpretation` and `appendDiagnosticPanel`; the
  pagination and event-rendering path is byte-unchanged.
- `http.nim` has no hunks at all.

The pagination path exercised by the incumbent witness is thus unchanged by this
ACT, and the incumbent witness
(`.factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-EVIDENCE-CORRECTION-01-C1/w1-large-response.txt`)
remains applicable.

A live bounded-pagination probe was run in addition:

| Probe | Observed |
|---|---|
| `page_size` | 50 |
| `page_count` | 1 |
| `event_count` | 41 |
| `distributions.roster_size` | 41 |
| page 0 | `returned=41`, 57 174 bytes |
| page 1 | `returned=0`, 41 012 bytes |
| page 99 | `returned=0`, 41 012 bytes |

Out-of-range pages are bounded and truthful: they return an empty event slice
instead of inventing events, and no page silently truncates a partial roster.

**Explicit limitation:** the 2,048-event roster was not re-served against the
candidate in this ACT. The 49 172-byte fixture acquisition is never attributed to
the physical SAS disk; the historical SAS receipt remains 41 events, 1 024
captured bytes, 49 172 declared bytes and a partial acquisition.

## 7. Operator access

Verified end to end from the operator's macOS workstation, not asserted:

```sh
ssh -N -L 19187:127.0.0.1:19187 root@192.168.50.201
```

Then `http://127.0.0.1:19187/` → HTTP 200, 86 202-byte dashboard document, and
`/api/v1/status` through the same tunnel reported the candidate digest and
commit. The probe tunnel was closed afterwards; the candidate was unaffected and
remains serving.

## 8. Stop procedure and ownership

```sh
kill 2147832
```

Ownership: PID 2147832, command line above, state root `/root/irk-w5/state`,
configuration `/root/irk-w5/ironkeeper.json`. There is no systemd unit to stop;
the transient scope is abandoned and ends with the process. Exactly one
non-authorizing candidate instance is preserved for operator inspection.
