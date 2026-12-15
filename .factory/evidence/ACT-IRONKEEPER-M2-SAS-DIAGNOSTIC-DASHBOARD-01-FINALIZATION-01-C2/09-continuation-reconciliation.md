# 09 — Continuation reconciliation

ACT: `ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-DASHBOARD-01-FINALIZATION-01-C2-CONTINUATION-01`
Parent: `ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-DASHBOARD-01-FINALIZATION-01-C2`
Recorded: 2026-12-15. This file **adds** to the predecessor bundle; nothing in
`00`–`08` was modified.

## 1. Entry identity

| Identity | Expected | Observed | Verdict |
| --- | --- | --- | --- |
| `HEAD` | `588e9ccfc51c36ccff0eb5ea90fc2b44ef480e8d` | same | reconciled |
| `tree` | `f3261238ad571e103b63c390ba457c2846fbc85e` | same | reconciled |
| branch | `act/ironkeeper-device-ownership-safety-01` | same | reconciled |
| worktree | 23 protected evidence files only | one untracked evidence directory, no tracked or staged change | reconciled |

Ancestry proven with `git merge-base --is-ancestor`: `b048b40` (predecessor
entry), `0ee6313` (previous dashboard subject), `0f6244f` (previous diagnostic
subject) and `146f349` (production source) are each ancestors of `588e9cc`. The
entry subject is therefore an evidence-only descendant of the predecessor
closure, and no product-source subtree had to be reconciled. No reset, stash,
clean, rebase or history rewrite was performed.

## 2. Predecessor evidence (conserved, not recreated)

All 23 files are present and unmodified. The full SHA-256 manifest was computed
and is reproduced below without editing any file:

```text
7ddda1a0…919b7  00-reconciliation.md
82dded69…5e1dda  01-event-oracle.md
c06a7545…e4c0a8  02-histogram-oracle.md
a7c0dce4…e45df8  03-bounded-retrieval.md
e6500d0e…2ae09e  04-cache-correction.md
a48cee0c…b2fd9a  05-browser-witness.md
ea41d514…925cf6  08-delivery-and-conservation.md
f17d3869…f136b   acceptance-results.json
a1a5dc4d…a408a   w1-controls-driver.py
c3f8dd9f…2b2968  w1-controls-run.txt
a9ff2511…7a47450 w1-green-run.txt
ec092652…acf91df w1-oracle-witness.py
0ceaa874…97bbd4  w1-partition-check.py
482dba43…45ded79 w1-partition-check.txt
065551fe…91d38f5 w1-red-probe.py
1c5edc14…5b8ece  w1-red-run.txt
7b4885dc…066f259 w2-b-remainder-run.txt
36b21d45…221bf3  w2-b-remainder-witness.nim
ee155864…84c8984 w2-b-witness-run.txt
ce898631…c388eef w2-c-witness-run.txt
ba98d89a…477e2   w2-c-witness.js
20dc3c51…583054  w2-html-probe-run.txt
534a91f9…e91445  w2-html-probe.nim
```

The digests are abridged in this table for reading; the unabridged values were
printed by `sha256sum` in the session and the files themselves were not touched.
`06-native-qualification.md` and `07-served-candidate.md` remain **unwritten**,
because the predecessor never obtained those verdicts. They are not synthesised
here: see section 4 and `acceptance-continuation.json`.

## 3. Settlement of the predecessor gate campaign (`/root/irk-c2-gates`)

The campaign ended (`summary.txt` closes with `DONE_ALL`) and no gate process
survives: `ps` shows no `gate_*`, `storage_non_vacuity`, `mutation` or
publication-probe process, and PID 1617899 no longer exists. Verdicts were read
from the gate output itself, not from a launcher exit code.

| Gate | Campaign result | Read from |
| --- | --- | --- |
| schema drift | `gate: PASS schema-drift` (exit 0, 12 schemas, no drift) | `schema_drift.log` |
| independent check | `gate: PASS independent-check` (exit 0) | `independent_check.log` |
| secret scan | `exit=1 gate: FAIL secret-scan: scanner is missing or not executable: gitleaks` — an environment PATH failure, **not** a product verdict | `secret_scan.log` |
| secret scan, pinned scanner | `gate: PASS secret-scan: no findings`, 363 commits, no leaks, exit 0 | `secret_scan.pinned.log` |
| mutation isolation | `exit=1`, 8 passed / 4 failed | `mutation_isolation.log` |
| mutation isolation at the entry subject | 7 passed / 5 failed | `mutation_entry.log` |
| storage non-vacuity | `gate: PASS storage-non-vacuity` (exit 0): 27 restored mutations discharged, restored executables `7371212c…` / `771369a4…`, primary tree unchanged before and after | `storage_non_vacuity.log` |
| requalification decision | `RESULT: PASS — the requalification decision is fail-closed`, 21/21 | `requalification_decision.log` |
| fault injection | `RESULT: PASS — every injected fault was detected`, 21/21 | `fault_injection.log` |

Predecessor AC29–AC31 are therefore settled as PASS / PASS / PASS on that
evidence, with the secret-scan campaign line recorded as an environment failure
that the pinned-scanner rerun resolved. Storage non-vacuity and the two tail
gates carry the subject `IRK_SOURCE_COMMIT=588e9cc…` in `run_rest.sh` /
`run_tail.sh`, and `/root/irk-c2-wt` was verified at `588e9cc` with a clean
tree. This continuation launched **no** duplicate campaign.

## 4. Mutation-isolation failure identities (recovered, not aggregated)

Entry subject `b048b40` (`mutation_entry.log`, 7 passed / 5 failed):

| Probe | Expected | Observed | Target classification |
| --- | --- | --- | --- |
| `interrupted-cleanup` | no disposable source tree left behind | `a disposable source tree was left behind: /tmp/tmp.LMeDXYirvj` | runner cleanup-identity defect |
| `publication-boundary` — "a campaign publishes from the restored sources after the last restoration" | the probe observes the campaign | `FAIL publication-probe: no git repository to take the sources from` | probe source-archive defect |
| `publication-boundary` — "a runner without a publication step is detected" | the probe detects it | same probe failure | probe source-archive defect |
| `publication-boundary` — "publication before the last restoration is detected" | the probe detects it | same probe failure | probe source-archive defect |
| `publication-boundary` — "publication after a failed mutation witness is detected" | the probe detects it | same probe failure | probe source-archive defect |

Successor subject `588e9cc` (`mutation_isolation.log`, 8 passed / 4 failed): the
`interrupted-cleanup` probe now passes and the same four `publication-boundary`
sub-probes fail with the identical inner diagnostic.

Reading the probe identifies the shared cause:
`tools/mutation_publication_probe.sh` archives its sandbox with
`git -C "$REPO" archive HEAD` and refuses to run when `$REPO/.git` is absent.
The `--repo` value the gate passes is the gate's repository root, but the probe
is executed **from the sandbox copy**, which has no `.git`. The four failures are
therefore reported by the probe's own source-archive step *before* the
publication invariant is observed at all. That is a runner/probe defect, not a
production publication defect. It is **not yet corrected**: `W3` was not
executed by this continuation (section 6).

## 5. Environment and production conservation

Pinned toolchain reused, not reprovisioned: `Nim Compiler Version 2.4.2
[Linux: amd64]` at `/root/irk-c2f-tools/nimroot/nim/nim-2.4.2/bin/nim`;
`check-jsonschema 0.31.2`; `gitleaks 8.30.1`;
`IRK_DEPS_PATH=/opt/nimdeps/jschema/src`; `IRK_BLKID=1`. No global installation
and no alternative environment was provisioned.

| Authority | Entry observation | Closing observation | Verdict |
| --- | --- | --- | --- |
| `/usr/local/bin/ironkeeper` | `750e2255756608ce…5d62b9e1`, 3 729 192 bytes | identical digest | unchanged |
| `ironkeeper.service` | active, `MainPID=1012017`, started 2026-12-14 15:26:03 MSK | identical PID and start instant | not restarted |
| listener | `127.0.0.1:9187` and `/run/ironkeeper/control.sock` held by pid 1012017 | identical | unchanged |
| detector record | `9ca2dbe6f7aeb8ba…a27da06c`, 919 bytes | identical digest | unchanged |
| maintenance authority | `/etc/ironkeeper/maintenance-scope.json`, subject `8:144`, expired 2026-12-13T23:36:03Z | `868c96cb00e45f58…e2209781`, identical | unchanged |
| surface receipt | `09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a` | identical | unchanged |
| diagnostic receipt | `61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f` | identical | unchanged |
| worker roster | production worker plus six pre-existing `ironkeeper-fixture` servers from earlier ACTs | identical | no worker started, stopped or submitted |

No physical device was opened, no diagnostic was submitted, no profile was
activated and no storage was admitted by this continuation.

## 6. What this continuation did **not** do

`W2` (histogram-oracle counterexamples H18–H24 and frontend lifecycle
FL01–FL16), `W3` (causal correction of the mutation-isolation failures above),
`W4` (the eight mandatory native gates at a final subject) and `W5` (staged
executable, isolated served campaign, restart conservation, browser handoff)
were **not executed**. No qualified successor exists, so no deployment or
rollback handoff can be prepared. `acceptance-continuation.json` records each of
them with the status `NOT_EXECUTED` and an explicit reason; nothing is reported
as PASS on the strength of intention, implementation presence or an unrelated
success.

What **was** established is `W0` (this reconciliation) and `W1`, recorded in
`10-bounded-read-and-cache.md`.

