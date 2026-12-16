# W5 — Closure obligations settled

ACT: `IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01-C1`
Epic: IRK-19
Canonical ledger reconciled: `.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2-FINALIZATION-CONTINUATION-01/acceptance-results.json` (updated in place — **no competing acceptance authority was created**).

## 1. Subject identity carried by this reconciliation

| item | value |
| --- | --- |
| entry head (conserved) | `bf4486cadcd7f08f0fc71aa1dc52dfda3e0ab760` |
| predecessor implementation (conserved) | `91e69ec7ee386b90b8c4c25e4668bc7e88f37290` |
| **final implementation commit** | **`2df9a0fffbb3c47341cd5611731449c686a7f6d3`** |
| tree | `8457c224b805975d39aac72d61fdb8b5f1007b9e` |
| qualified artefact | `f4fefdc0be29f307249180621ea4f55d50d56d47e62eddbb0b0e7e92241ea082` |
| served at | `127.0.0.1:19188` (`irk-c2-final.service`) |

Every condition that was previously dispositioned against the predecessor
(`e48c3f2a89…`, executable `e0e8ecde…`) is re-dispositioned against this subject.
The previous disposition is retained per condition under `prior`, so the
reconciliation is auditable rather than destructive.

## 2. The seven delivered-range whitespace errors — what was actually measured

`git diff --check 91e69ec7ee386b90b8c4c25e4668bc7e88f37290 2df9a0fffbb3c47341cd5611731449c686a7f6d3`
reports **five** occurrences, all of the same form (`new blank line at EOF`):

```text
.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01/W0-reconciliation.md:219
.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01/W1-surface-receipt.md:143
.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01/W2-reversal-authority.md:145
.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01/W4-checkpoints.md:125
.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01/W5-f31-recovery.md:150
```

A byte-level scan (`file.endswith(b"\n\n")`) over the same delivered range adds a
sixth, committed in the incumbent canonical ledger's own directory:
`.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2-FINALIZATION-CONTINUATION-01/01-entry-and-conservation.md`.

**Six occurrences were found, not seven.** The count the ACT states is not
reproduced, and the difference is reported rather than reconciled by inventing a
seventh file. `git diff --check` is clean for the entry-head → successor range
(`bf4486c..2df9a0f`), clean for the working tree and clean for the index, so this
ACT introduces none of its own.

Disposition: **deliberately retained, not rewritten.** Each occurrence is a single
trailing blank line at EOF — whitespace with no semantic content. Rewriting them
would change the committed bytes of historical evidence whose digests are recorded
in manifests and acceptance records, i.e. it would be exactly the in-place
modification of original evidence the repository rules forbid. The three properties
that matter are established instead: the defect is enumerated with exact locations
(this section), it is whitespace-only, and this ACT's own delivered files are clean.

## 3. The five historical manifest discrepancies — investigated, not manufactured

Every manifest under `.factory/evidence` was verified by recomputation:

```text
CONTINUATION-01                       entries=2   mismatches=0
SAS-DIAGNOSTIC-PHYSICAL-COMMISSIONING entries=24  mismatches=0
DASHBOARD-VISUAL-HIERARCHY-01-C1      entries=21  mismatches=0
DASHBOARD-VISUAL-HIERARCHY-01         entries=8   mismatches=0
QUALIFICATION-AND-DELIVERY-CONVERGENCE entries=9  mismatches=0
DASHBOARD-VISUAL-HIERARCHY-01-C2      entries=12  mismatches=0
SAS-DIAGNOSTIC-CAPABILITIES           entries=16  mismatches=0
```

No digest disagreement exists today, so the "five changed historical manifest
entries" cannot be reproduced as content drift: if five entries had changed, five
`sha256sum -c` failures would appear, and there are none. What *does* reproduce is
the other discrepancy class — **coverage**, files present but absent from the
manifest: `SAS-DIAGNOSTIC-PHYSICAL-COMMISSIONING-01` lists 24 of its files while
carrying more, and `SAS-DIAGNOSTIC-CAPABILITIES-01` omits 9. Those two directories
are historical and outside this ACT's subject; they are recorded as observed
coverage gaps rather than repaired by rewriting their manifests, because
regenerating a historical manifest to make it agree with today's directory would
manufacture agreement that the original delivery did not have.

For the bundle this ACT owns, coverage is made complete and verifiable (§5).

## 4. Owned engineering resources — settled individually

The eight previously created candidate fixture jobs were inventoried in the
contained candidate's own state root:

```text
/var/lib/irk-c2-final/state/jobs/job-synthetic-cp01
/var/lib/irk-c2-final/state/jobs/job-synthetic-cp03
/var/lib/irk-c2-final/state/jobs/job-synthetic-cp04
/var/lib/irk-c2-final/state/jobs/job-synthetic-cp05
/var/lib/irk-c2-final/state/jobs/job-synthetic-cp06
/var/lib/irk-c2-final/state/jobs/job-synthetic-cp07
/var/lib/irk-c2-final/state/jobs/job-synthetic-f31-bad
/var/lib/irk-c2-final/state/jobs/job-synthetic-f31-good
count=8
```

Disposition for each: **deliberately retained under explicit authority** — the
contained preview authority of `irk-c2-final.service`, whose only writable path is
`/var/lib/irk-c2-final` (ISO05). They are synthetic, candidate-owned, and are the
substrate the CP and F31 campaigns are re-runnable against; deleting them would
destroy the reproducibility of the campaigns just executed while removing nothing
from production.

Production is unaffected and was verified so: `ls /var/lib/ironkeeper/state/jobs |
grep -c synthetic` → **0**. No production job, receipt, checkpoint or socket was
written by this ACT, and `ironkeeper.service` remained active throughout (ISO15).

Other owned resources: the rollback artefact
`/usr/local/lib/irk-c2-final/ironkeeper.rollback-e0e8ecde` is **deliberately
retained** as the documented rollback point for the staged successor; the host
campaign directory `/root/irk-w3-campaign/` (gate log, production build log,
provenance, RPC and restart-conservation transcripts) is **retained** as raw
evidence, with workstation copies under this ACT's evidence directory.

## 5. Canonical ledger and authoritative manifest

The incumbent canonical ledger
`.../ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2-FINALIZATION-CONTINUATION-01/acceptance-results.json`
was **updated in place**: all 33 conditions C201–C233 carry a disposition against
the subject in §1, each with an `evidence_reference` naming the raw transcript that
establishes it, and each retains its previous disposition under `prior` so that the
predecessor-bound observation is auditable and no history is erased. `totals` is
recomputed from the conditions array by script, never asserted by prose.

The authoritative evidence manifest `MANIFEST.sha256` is generated for this ACT's
evidence directory over **every** file it contains (full coverage, no unlisted
file), and the canonical ledger directory's manifest is regenerated because the
ledger file it lists was legitimately updated by this ACT. Manifest coverage was
verified by the same walk that found the two historical gaps in §3.
