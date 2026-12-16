# C2 - W2 / F12: pagination domain and the large-response witness

DISPOSITION: REPRODUCED_CORRECTED (C207, C208, C209, C210 established)

## Reproduction (incumbent candidate, port 19188)

Real route `/api/v1/diagnostics/{job}/events/{page}`:

```text
-1   -> 200  events.page=-1     SERVED with the invalid identity published
9999 -> 200  events.page=9999   SERVED with the invalid identity published
+2   -> 200  events.page=2      silently normalised
01   -> 200  events.page=1      silently normalised
abc  -> 400  ; 1.5 -> 400 ; 99999999999999999999 -> 400
```

A first probe that used the frontend path `/diagnostics/...` returned 404 for
every page and proved nothing; it is not counted.

## Correction (commit 2356870ac7a316c3cb5f89f697e050dee0f3a249)

* `diagnostic_view.parsePageIndex` - canonical unsigned decimal only; empty,
  signed, non-decimal, leading-zero and over-wide lexemes refused with a reason.
* `backgroundScanPage` publishes `roster_state` (absent / empty / present); an
  established empty roster serves page 0 explicitly and is never conflated with
  an absent one.
* `state.diagnosticDocument` refuses `page<0`, `page>=pageCount` and `page!=0`
  on an empty roster as `page_out_of_range` before publishing.
* `http.route` answers 400 `malformed_page` or 404 `page_out_of_range`; nothing
  is clamped into a success.

## Deterministic fixture (repository custody)

`tests/operational/dashboard_witness/make_pagination_fixture.py` ->
`pagination-fixture.json` (358758 B): events 2048, page_size 50, pages 41,
final page 48; LBAs as exact decimal strings with half above 9007199254740991
(first above-boundary 9007199254740992); operating-time minutes; sense tuples;
reassign/recovered/unresolved; separate acquisition/diagnostic/retention/
transport completeness; SYNTHETIC_FIXTURE assessment with no media verdict.
Deterministic: two runs, identical SHA-256
dce199a2e6b29380573dba7206a2c37cbf4a27b40013dfea269d18d18c9b160e.

The document is marked `synthetic: true` and states that no device was opened
and no byte was acquired. It is never described as physically acquired.

## Witnesses (all executed, Nim 2.4.2 / Linux amd64)

| Population | Result |
|---|---|
| `pagination_witness.nim` (production functions) | passed 29 / failed 0 |
| `run_pagination_http_campaign.py` (real HTTP) | passed 21 / failed 0 |
| `run_restart_conservation.py` (HTTP + restart) | passed 6 / failed 0 |

Covered: PG01 full pages, PG02 final 48, PG03 negative, PG04/PG04b out-of-range
(41 and 9999), PG05 non-numeric, PG06 overflow and `+2`/`01`, PG07 identity
agreement, PG08 no duplicates, PG09 no omissions in roster order, PG10 exact
decimal LBA, PG10b above-safe-integer present, PG11/L11b empty roster,
PG12 unknown job, PG13 non-diagnostic job, PG14 unknown receipt, PG15 both
independent histograms (lba_observations and operating_time_observations both
2048), PG16 all 41 pages over HTTP, PG17 identical roster digest across restart,
PG17b empty-roster convention survives restart.

## Non-vacuity

Reversing only the out-of-range guard (`page >= pageCount` ->
`page >= pageCount + 999999`) made exactly PG04 and PG04b fail (HTTP 200 instead
of 404) with 19 other witnesses still passing: the check is load-bearing and no
unrelated functionality was broken to manufacture RED. Restored byte-for-byte
(state.nim SHA-256 8001230720e7ff24a41530475f0c7ad865ab2314b2f2231d585a3b134491a5f2,
reversal marker count 0) and re-run to 21/0.

## Honest limitation

The served 2048-event roster was produced by replacing `background_scan.events`
in a *copy* of the real diagnostic receipt and renaming the job. The served
document is therefore a derived presentation copy: it is not physically
acquired evidence and it is not the conserved production original. PG16 is
asserted against a scratch build of commit 2356870 with IRK_BLKID unset, which
is a witness fixture, not a qualified release artifact.
