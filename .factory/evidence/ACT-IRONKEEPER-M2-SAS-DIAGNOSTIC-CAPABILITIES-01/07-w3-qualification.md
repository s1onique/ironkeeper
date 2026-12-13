# W3 — Focused executable qualification (CONTINUATION-02)

Subject: `61ee61cf14d158c5a7159fd6db200933389c6556` on
`act/ironkeeper-device-ownership-safety-01`, working tree of this
continuation (uncommitted at the time of measurement).

No physical device was opened. No service was invoked. No historical
evidence was modified.

## 1. Where the witnesses live

All diagnostic witnesses are in `tests/unit/service_diagnostic_tests.nim` and
run against production procedures only: `runDiagnosticComposition`,
`runDiagnosticOperation`, `guardedTransport`, `newOperationGuard`,
`classifyReceipt`, `toJson`/`evidenceRefOf` and the production worker entry
point `runWorker`. Nothing reimplements a stage it is testing.

| suite | checks | what it pins |
| --- | --- | --- |
| `service-diagnostic/plan` | 7 | one authoritative 13-question plan, allocations, order, timeout |
| `service-diagnostic/guard` | 16 | the per-command admission guard asks nothing after authority is withdrawn |
| `service-diagnostic/boundary` | 11 | only planned commands reach the transport, in plan order |
| `service-diagnostic/executor` | 7 | the executor returns the composition's report and nothing else |
| `service-diagnostic/composition` | 29 | AC01–AC09, AC17 and the enumeration witnesses AC02/AC03/AC05 |
| `service-diagnostic/lifecycle` | 19 | AC10, AC12, AC13, AC15, AC16 |
| `service-diagnostic/dispatch` | 7 | AC14, measured where the worker custody identity exists (`/proc`) |

## 2. Native results

Measured on the laboratory host `root@192.168.50.201` (Linux 7.0.2-6-pve,
x86_64, native — no emulation) and on the workstation (darwin).

Focused diagnostic suite, Linux:

```
ok   service-diagnostic/plan (7 checks, 0 ms)
ok   service-diagnostic/guard (16 checks, 0 ms)
ok   service-diagnostic/boundary (11 checks, 0 ms)
ok   service-diagnostic/executor (7 checks, 0 ms)
ok   service-diagnostic/composition (29 checks, 5 ms)
ok   service-diagnostic/lifecycle (19 checks, 9 ms)
ok   service-diagnostic/dispatch (7 checks, 689 ms)
FOCUSED_EXIT=0
```

Aggregate unit suite, Linux (`tests/unit/all_unit_tests.nim`):

```
39 suites reported ok (grep -c '^ok ')
ok   validator-adapter (51 checks, 42 ms)
ok   unit-suites
AGGREGATE_EXIT=0
```

On the workstation the dispatch suite reports
`skip service-diagnostic/dispatch (worker custody requires /proc)`; the
worker's custody identity is a kernel fact that a host without `/proc` cannot
produce, so the witness is measured where the product runs rather than
approximated. Every other suite passes on both hosts.

Build flag set used for the unit witnesses (the project's own, from
`tools/build.sh`): `--mm:orc --hints:off -d:ironkeeperTestSeams --path:src
--path:tests/unit --path:.deps/jschema --passC:-I$PWD/src`.

## 3. Acceptance coverage

| AC | witness | where |
| --- | --- | --- |
| AC01 | composition returns observations + assessment + serialized evidence | `composition` |
| AC02 | ordinary enumeration survives the acquisition path and is honoured | `composition` |
| AC03 | SPF subpage enumeration survives the acquisition path and is honoured | `composition` |
| AC04 | incorrect SPF / odd-length complete subpage advertisement rejected | `composition`, protocol suite |
| AC05 | valid direct support survives a refused enumeration | `composition` |
| AC06 | validated and executed rosters identical, command by command | `composition` |
| AC07 | an absent pending-defect count cannot become observed | `composition` |
| AC08 | a truncated page never establishes completeness | `composition` |
| AC09 | duplicate / conflicting count parameters detected | `composition` |
| AC10 | a refused command is not counted as issued | `lifecycle` |
| AC11 | unsupported command and unsupported page stay distinct | `composition` |
| AC12 | actual cancellation is a cancelled terminal disposition | `lifecycle` |
| AC13 | completed + partial evidence survives reconciliation unchanged | `lifecycle` |
| AC14 | an actual worker dispatch cannot enter the surface reader | `dispatch` |
| AC15 | admission refusal keeps the provider rows and separate reasons | `lifecycle` |
| AC16 | the receipt survives serialization with its evidence intact | `lifecycle` |
| AC17 | per-command production timestamps and `cmd-N` evidence references | `composition` |
| AC18 | historical surface-read receipt and registry conserved | section 5 below |

## 4. Non-vacuity reversals

Each reversal was applied to the production source, built, run, and then
restored; the restore was verified by anchor count and, on the laboratory host,
by `sha256sum` of the patched file.

| reversal | what was disabled | witness that failed |
| --- | --- | --- |
| missing report finalization | `assess(result, plan)` removed from the composition | `the composition assessed the operation: expected 13 but got 0`; `the operation is complete ...: expected complete but got <empty>`; `the serialized document carries the assessment` |
| generic parser on enumeration | `if isEnumeration(record.page)` -> `if false` | `the ordinary enumeration survived the acquisition path`; `the supported-subpage enumeration survived the acquisition path` |
| divergent command plan | execution loop limited to `plan.questions[0 ..< 7]` | `the composition issued every planned question: expected 13 but got 7`; `every executed command is the validated command of the plan`; 10 composition checks in all |
| truncated evidence promoted | `truncatedPages > 0` dropped from the partial condition | `a truncated page never establishes completeness` |
| cancellation mapped to failed | `classifyDiagnosticReceipt`: `jsCancelled` -> `jsFailed` | `an observed cancellation is a cancelled execution: expected cancelled but got failed` |
| dispatch falling through | the `opSasDiagnostics` branch of `runWorker` -> `if false` | `the dispatch took the diagnostic branch: expected sas_diagnostics but got <no operation>`; `the refusal is the diagnostic one: expected to find diagnostic operation in the attestation manifest does not carry the explicit operator authorisation of the operation` |

The last reversal prints the surface path's own refusal text
("... of the operation") beside the diagnostic branch's
("... of the diagnostic operation"), so the two branches are distinguishable by
what they publish rather than only by which one was written first.

The six protocol-layer reversals accepted by the predecessor were not rerun:
no corresponding boundary was modified by this continuation beyond the
enumeration dispatch and the decoded-outcome assessment, both of which appear
in the table above.


## 5. AC18 — historical conservation

Repository: `git status --porcelain` shows exactly the ten source/test files of
this continuation plus this ACT's own `02-protocol-oracle.md`. No historical
evidence path is modified, and there is no deletion or rename anywhere:

```
$ git status --porcelain -- .factory/evidence | grep -v ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-CAPABILITIES-01
(no output)
$ git status --porcelain | grep -E '^(D|R)'
(no output)
```

Historical production state on the laboratory host (read-only observation with
`sha256sum`), to be compared again at delivery:

```
09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a  /var/lib/ironkeeper/jobs/job-20261213T153619Z-0001/terminal.json
ae897d411bd561a5fb1a0d9811e94ae3917dda30e8d8979a4e606f64fac76406  /var/lib/ironkeeper/jobs/job-20261213T153619Z-0001/job.json
0f8726f95026e2324b3e7366340dbb122cda23298564523ed5dc51f0aab9bdf9  /var/lib/ironkeeper/jobs/job-20260101T000000Z-9001/job.json
79a227cb4ed1a1ed63e4f0179a7403ba1c2fd8e1398314707d6027325201dbf5  /var/lib/ironkeeper/jobs/job-20260101T000000Z-9002/job.json
```

This continuation wrote nothing under `/var/lib/ironkeeper`: its only writes on
that host were the source snapshot under `/root/irk-diag-02` and the temporary
directories the witnesses create for themselves. The incumbent service was not
invoked and no job was submitted.

## 6. Defects the witnesses found (not merely restated)

* **AC07** — the assessment derived establishment from the *transport*
  outcome, so a page that answered without the quantity it was asked for
  counted as established. `assess` now derives it from the decoded
  measurement (`measurementOutcome`), and the quantity is named missing.
* **AC02/AC03** — the fixtures themselves were wrong: a log parameter is a
  two-byte code, a control byte, a length byte and its data, and the golden
  pages omitted the control byte. The corrected grammar is now measured
  against corrected fixtures.
* **AC14** — two host facts only a native run exposes: the worker's custody
  identity needs `/proc`, and `manifestField` **raises** on an absent
  `authorized` key instead of letting the diagnostic dispatch refuse. The
  witness now supplies an explicit `"authorized":"false"`.
* **AC06** — a divergent roster crashed the witness on an out-of-range index
  rather than reporting; the roster comparison is now bounded by both lengths
  and also asserts roster-length equality.

## 7. Residual observation (outside R01–R08)

`attestmod.manifestField` raises when the named field is absent, and
`runDiagnosticDispatch` calls it outside its `try` block, so a frozen manifest
that omits `authorized` terminates the worker with an unhandled exception
rather than publishing a refusal receipt. The dispatch therefore fails closed
in effect (nothing is executed) but not in form (no terminal disposition is
published). This is incumbent manifest plumbing shared with the surface path;
it is recorded here rather than changed, because it lies outside the eight
findings this continuation was authorised to correct.

