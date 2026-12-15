# 00 — Entry reconciliation (W0)

ACT: `ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-DASHBOARD-01-FINALIZATION-01-C2-CONTINUATION-03`
Predecessor disposition: `IRONKEEPER_DIAGNOSTIC_DASHBOARD_CORRECTION_INCOMPLETE`.

## W0.1 — Repository identity and ancestry

Observed, not assumed:

| Fact | Observed value |
|---|---|
| branch | `act/ironkeeper-device-ownership-safety-01` |
| HEAD | `da0543ff32ea161c8d5636c91826dbd7c9fd3e80` |
| tree | `c185543c138cb49eb37ddfca4c69c595fddfaed4` |
| entry head matches ACT | yes |
| entry tree matches ACT | yes |
| tracked tree clean | yes — the only entries in `git status --porcelain` were the two untracked authored files named by W0.2 |
| commits `588e9cc~1..da0543f` | 10 |

Linear ancestry was proven with `git merge-base --is-ancestor` at each link, not
read off a log listing:

```
588e9cc → bf25ed1 → a0f5ae5 → 112ddbb → ee87831 → da0543f    ANCESTRY_LINEAR_OK
```

## W0.2 — The two outstanding authored files

Both files existed untracked at entry and were **not** recreated:

```
?? .factory/evidence/...-C2-CONTINUATION-02/02-oracle-counterexamples.md
?? .factory/evidence/...-C2-CONTINUATION-02/04-mutation-runner.md
```

Their assertions were reconciled with actual execution before committing, and
the reconciliation is written into each file rather than into a new summary:

* `02-oracle-counterexamples.md` — the 38/0 control matrix, the R01/R02
  refusals and the clean `py_compile` were all re-executed and hold verbatim.
  The **H24 row was found narrower than it reads**: `lba_unparsed` is genuinely
  reconciled by `roster_failures()` (`w2_witness.py:1804-1811`), but
  `operating_time_unparsed` is only type-checked (`w2_witness.py:1662-1672`) and
  is never compared with a derived count. A direct probe returned
  `ACCEPTED (false negative)`. That gap is **F15 of this ACT** and is carried to
  W1; it is not claimed closed.
* `04-mutation-runner.md` — MR02/MR05/MR06/MR07b were re-executed through the
  actual `tools/mutation_publication_probe.sh` against real disposable Git
  repositories under `/tmp/w3/mr`. The refusals reproduce exactly. The MR02
  linked-worktree **guard** accepts; the campaign then stops at the archive step
  because the disposable fixture carries no runner, and that is recorded as a
  fixture limitation rather than as a campaign pass. The record also states that
  MR09–MR12 are new and unestablished — that is F16.


No reset, stash, rebase or history rewrite was performed.


## W0.3 — Hygiene ruling

```text
RAW_CAPTURED_EVIDENCE_IMMUTABLE=true
AUTHORED_CONTENT_WHITESPACE_ENFORCED=true
BLANKET_EVIDENCE_EXEMPTION_AUTHORIZED=false
```

Both reported violations were in **authored Markdown accounts**, so neither is a
raw-capture exception. Each was corrected at the byte level with no substantive
change:

| Path | Line | Defect | Correction | sha256 before → after |
|---|---:|---|---|---|
| `...C2/00-reconciliation.md` | 265 | trailing blank line at EOF | reduced to a single final newline (1 byte removed) | `7ddda1a0…0919b7` → `368b0bae…d18459` |
| `...C2/05-browser-witness.md` | 70 | one trailing space after `…` | trailing space removed (1 byte removed) | `a48cee0c…b2fd9a` → `eff9309e…522dd7` |

No raw log, receipt or captured output was touched. A scan of every `*.md` in
both evidence directories after the correction reports **no** remaining
trailing-whitespace hit, so no file is withheld and no exemption is claimed.

## W0.4 — Recovered R01–R04 definitions

Recovered from the committed evidence directory
`ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-DASHBOARD-01-FINALIZATION-01-C2/`, by exact
path. No filesystem-wide reconnaissance was performed.

| Reversal | Meaning | Evidence authority (sha256) | Associated sources |
|---|---|---|---|
| R01 | Event semantic conservation | `01-event-oracle.md` `82dded69…4c5e1dda` | `w1-oracle-witness.py`, `w1-red-probe.py` |
| R02 | Independent histogram verification | `02-histogram-oracle.md` `c06a7545…7b8e4c0a8` | `w1-controls-driver.py`, `w1-partition-check.py` |
| R03 | Bounded retrieval and aggregate receipt-cache conservation | `03-bounded-retrieval.md` `a7c0dce4…419e45df8` | `w2-b-witness.nim`, `w2-b-remainder-witness.nim` |
| R04 | Frontend freshness and negative-response retention | `04-cache-correction.md` `e6500d0e…b2ae09e97` | `w2-c-witness.js` |

The definitions are recovered. **Final implementation qualification remains
mandatory** and is W2 of this ACT; recovery is not qualification.

## W0.5 — Acceptance reconciliation

`acceptance-reconciliation.json` in this directory is one append-only successor
record covering the historical namespaces plus F01–F16, R01–R04, FL01–FL16 and
the Section 3 RC01–RC34 namespace.

```text
AC_PARENT_01_46          46   meanings: HISTORICAL_DEFINITION_UNRECOVERED (statuses conserved verbatim)
AC_CONTINUATION_01_70    70   meanings: recovered from the recorded condition_id
RC_CONTINUATION_02_38    38   meanings: recovered for RC01-RC34; superseded by the Section 3 namespace
findings_F01_F16         16
reversals_R01_R04         4
frontend_lifecycle       16
release_conditions       34
```

Two deliberate limitations are recorded rather than papered over:

1. `acceptance-results.json` records **only a status per AC identifier** and no
   statement of what each condition requires. Those 46 identifiers are conserved
   with their statuses and marked `HISTORICAL_DEFINITION_UNRECOVERED`; no meaning
   was invented for them. Per the ACT this is a recorded outcome, not a blocker.
2. No condition is counted twice. AC01–AC70 conditions that were not PASS are
   re-adjudicated under the Section 3 RC namespace, and that supersession is
   stated per row.

**No historical file was modified to produce this record.** Every digest in the
matrix is of the conserved file as it stands at `da0543ff`.

## Production identities re-observed at entry

Read from `root@192.168.50.201`, not copied from the ACT:

| Identity | Expected | Observed |
|---|---|---|
| production executable sha256 | `750e2255…d62b9e1` | `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1` — matches |
| production executable size | — | `3729192` |
| `ironkeeper.service` | — | `active`; `NRestarts=0`; `ActiveEnterTimestamp=Mon 2026-12-14 15:26:03 MSK` |
| `/run/ironkeeper/control.sock` | present | present (`test -S` true) |
| HTTP listener | `127.0.0.1:9187` | `LISTEN … 127.0.0.1:9187 users:(("ironkeeper",pid=1012017,fd=4))` |
| detector record sha256 | `9ca2dbe6…27da06c` | `9ca2dbe6f7aeb8ba19395c06f7ba1d4398844d3cba58fe1a0f3f7205a27da06c` — matches |
| maintenance authority sha256 | `868c96cb…e2209781` | `868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781` — matches |
| historical jobs present | `job-20261213T153619Z-0001`, `job-20261214T122710Z-0001` | both present under `/var/lib/ironkeeper/jobs` |

No legitimate operator activity was observed to have changed production state,
so there was no provenance to reconcile and no older authority to restore.

## W0 verdict

```text
ENTRY_HEAD_AND_TREE_RECONCILED=true
ANCESTRY_LINEAR=true
OUTSTANDING_AUTHORED_EVIDENCE_COMMITTED=true
HYGIENE_VIOLATIONS_CORRECTED=2
BLANKET_EVIDENCE_EXEMPTION_CLAIMED=false
R01_R04_DEFINITIONS_RECOVERED=4
SUCCESSOR_ACCEPTANCE_RECONCILIATION_CREATED=true
PRODUCTION_IDENTITIES_RECONCILED=true
```
