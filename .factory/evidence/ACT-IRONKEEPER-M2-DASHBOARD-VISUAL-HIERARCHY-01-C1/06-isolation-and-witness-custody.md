# 06 — Candidate isolation and witness custody (F04, F10, W5)

## 1. F04 — the isolation boundary actually observed

F04 states that the predecessor's comparison candidate was not shown to be isolated.
The predecessor's own account rested on three facts: separate config, separate state
and runtime paths, and `setsid`. Those establish process and application-state
separation. They do not, by themselves, establish that the candidate cannot reach
production state, the production control socket, or physical-operation authority.

So the boundary was re-observed directly rather than inherited.

Listener scope (all three instances, `ss -ltnp`):

```
LISTEN 127.0.0.1:19187  users:(("ironkeeper",pid=2147832,fd=4))
LISTEN 127.0.0.1:19188  users:(("ironkeeper",pid=2411402,fd=4))
LISTEN 127.0.0.1:9187   users:(("ironkeeper",pid=1012017,fd=4))
```

Every instance is loopback-only. No candidate is reachable off-host, so no network
scope grants it authority it did not already have locally.

Candidate process identity and its environment:

```
/proc/2411402/exe -> /root/ironkeeper-staging/e6435e1a.../ironkeeper
/proc/2411402/cwd -> /root
environ grep -iE 'irk|ironkeeper|state|sock'  ->  none
/proc/2411402/fd  ->  1,2 -> /root/irk-m2vh/log/serve.log  (plus socket/pipe only)
```

The candidate's environment names **no** production path and no control socket, and
its descriptor table holds no production state directory or production socket. It
does not inherit the production control channel.

Candidate configuration versus the qualified predecessor's configuration:

| | preview 19188 (F04 subject) | qualified predecessor 19187 |
|---|---|---|
| state root | `/root/irk-m2vh/state` | `/root/irk-w5/state` |
| control socket | `/root/irk-m2vh/run/control.sock` | `/root/irk-w5/run/control.sock` |
| `require_explicit_enrollment` | `true` | `true` |
| `allow_destructive_operations` | `false` | `false` |
| `allow_tests_on_in_use_devices` | `false` | `false` |

Production names `/var/lib/ironkeeper` as its state root. The candidate names only
its own invocation-owned root, and both sockets are `srw-------` inside
invocation-owned directories.

What the candidate's state root does and does not contain:

```
/root/irk-m2vh/state/jobs/job-20260101T000000Z-9001   synthetic fixture
/root/irk-m2vh/state/jobs/job-20260101T000000Z-9002   synthetic fixture
/root/irk-m2vh/state/jobs/job-20261213T153619Z-0001   copy of the historical surface job
/root/irk-m2vh/state/jobs/job-20261214T122710Z-0001   copy of the historical diagnostic job
/root/irk-m2vh/state/qualification                    absent
```

There is no `qualification` directory in the candidate's state root, so no detector
qualification record and no maintenance authority material is reachable through it.
The two historical jobs are **copies** used for presentation; the originals remain in
production and are re-hashed there (W9). This is the ACT's "copied or appropriately
protected evidence, not shared writable production evidence".

### 1.1 Physical authority

The candidate runs as root on the same host, so it is *capable* of opening a block
device. Isolation here is therefore an authority question, not a permission-bit
magic trick, and it must be stated honestly:

* the candidate holds no maintenance authority material (nothing in its state root),
* its safety policy is fail-closed (`require_explicit_enrollment=true`,
  `allow_destructive_operations=false`, `allow_tests_on_in_use_devices=false`),
* and this ACT issued **no** operation-starting RPC to it, because establishing
  refusal by attempting a physical operation is exactly the prohibited act.

What is established: the candidate cannot acquire physical-operation authority
through inherited production paths — no production state, no production socket, no
maintenance material, no detector record. What is *not* claimed: that an operator
with root on the host is prevented from commanding the candidate by hand. That is
outside the boundary this ACT builds and is not needed for a comparison preview.

`C1-AC27 PREVIEW_ISOLATION_RECONCILED` and `C1-AC28
INCUMBENT_ISOLATION_MECHANISM_REUSED` are therefore passable on the mechanism: the
same invocation-owned config/state/socket shape already used by the qualified
predecessor on 19187, plus the observed absence of production reachability.

## 2. F10 — the behavioral witness harness under repository custody

The harness lives at `tests/operational/dashboard_witness/` and is executed from the
repository, not from a manually prepared laboratory directory:

```
extract_dashboard_asset.py    extracts the real DashboardTemplate script from the source
frontend_shim.js              the DOM shim (document, elements, selectors, focus)
surface_witness.js            S01-S12
diagnostic_witness.js         D01-D20
accessibility_witness.js      K01-K16
arithmetic_witness.js         N01-N10
run_surface_witness.sh        runner: shim + extracted asset + population
run_diagnostic_witness.sh     runner
run_accessibility_witness.sh  runner
run_arithmetic_witness.sh     runner
run_reversals.sh              causal reversals NV01-NV11
```

The asset under test is the real embedded document: `extract_dashboard_asset.py`
locates `const DashboardTemplate = """` in
`src/ironkeeper/service/dashboard.nim`, extracts the script, and derives the badge
table from `TransportBadges` in the same file. No dashboard function is
reimplemented in the harness, and no hard-coded UI document is substituted — a
substituted document is refused (NV11).

### 2.1 Three harness defects found by execution, and fixed

These are defects in the *witness harness*, not in the product. They are recorded
because each one, left in place, would have produced exactly the false claim the
predecessor made.

1. **A successful wrapper could stand for a failing test.** Each runner ended with
   `"$JSC" run.js | tee "$OUT"`, so the pipeline's status was `tee`'s — always zero.
   Every reversal run reported success while its transcript listed failing
   witnesses. Fixed: stdout is redirected, `status=$?` is captured, and the runner
   now judges the transcript fail-closed —
2. **`jsc` does not propagate `quit(1)`.** Probed directly:
   `jsc -e 'quit(1)'` → `0`, and the same for a file containing
   `if (1) { quit(1); }`. The witnesses' own `quit(1)` was therefore inert. The
   fail-closed epilogue covers it:

   ```sh
   if ! grep -q "^passed: " "$OUT"; then echo "witness report absent - treated as failure"; exit 1; fi
   if ! grep -q "failed: 0$" "$OUT"; then echo "witness report states failures"; exit 1; fi
   ```

   A crash (which produces no summary line) is a failure, and a reported failure is
   a failure. `exit 0` now means "the transcript exists and states zero failures".
3. **Reversals must not touch the accepted source.** `extract_dashboard_asset.py`
   honours `IRK_DASHBOARD_SOURCE`, so a reversal points the extractor at a
   disposable copy. `run_reversals.sh` re-hashes the accepted source before and
   after, refuses to report if the digest moved, and asserts
   `reversal_remnants == 0`.

### 2.2 Fixture identity and environment

* Fixtures are explicitly synthetic: `frontend_shim.js` builds the DOM, and the
  capacity/evidence values in the witness files are stated there as fixtures. The
  one historical receipt used by S01/S04/S12 is the conserved capture in
  `.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01/`
  (`surface-receipt-…json`, sha256 `09a38300…`), not a synthetic physical record.
* Execution environment: the platform JavaScriptCore shell
  (`/System/Library/Frameworks/JavaScriptCore.framework/Versions/A/Helpers/jsc`).
  This is a DOM-shim environment. It establishes logic properties only; it cannot
  establish real-browser focus behaviour, layout, visible focus indication or
  accessibility-tree correctness. Those remain `PENDING_OPERATOR` (C1-AC21).
* Harness and asset digests are recorded at the freeze in
  `08-final-source-freeze.json`, so the custody record names the exact witness
  bytes that qualified the subject.

## 3. F10 — regression population reconciliation

Re-exercised against the corrected document:

| Population | Scope | Observed |
|---|---|---|
| S01–S12 | surface evidence fidelity (F02) | 13 passed, 0 failed |
| D01–D20 | diagnostic presentation (F03, F08) | 22 passed, 0 failed |
| K01–K16 | accessibility and focus (F05, F06) | 16 passed, 0 failed |
| N01–N10 | exact arithmetic and visual semantics (F07) | 9 passed, 0 failed, N10 `PENDING_GATE` |

Findings F02, F03, F05, F06, F07 and F08 are settled by these populations; F04 by
§1; F10 by §2; F09 is an evidence-record correction owned by W9; F01 is the
compiler-version finding owned by W6.

**UX01–UX22 — `UNRECOVERED`.** The predecessor's UX population was not recovered as
an executable witness set in this ACT, and its definitions cannot be smuggled in: an
identifier reused for a different property would manufacture equivalence that does
not exist. They are therefore recorded as unrecovered, and no claim is made that the
S/D/K/N populations are equivalent to them. The capabilities they were meant to
protect are re-established on their own evidence above.

The four populations, and the reversal matrix in §4, are executed by
`bash tests/operational/dashboard_witness/run_<population>_witness.sh` and
`bash tests/operational/dashboard_witness/run_reversals.sh`.

## 4. Non-vacuity — causal reversals NV01 … NV11

`run_reversals.sh` mutates a disposable copy, runs the population that owns the
property, and requires the population to **fail** — not merely to exit non-zero,
and not merely to compile differently. Observed transcript:

```
accepted source sha256 68421194dae5963ca8522d739d1c877ef91cdee1698300a071a5069e51c759e4
DISCRIMINATED NV01 (exit 1) S01  S11  S12
DISCRIMINATED NV02 (exit 1) S03
DISCRIMINATED NV03 (exit 1) S06
DISCRIMINATED NV06 (exit 1)
DISCRIMINATED NV07 (exit 1) K05
DISCRIMINATED NV08 (exit 1) K10
DISCRIMINATED NV09 (exit 1) N02  N03
DISCRIMINATED NV04 (exit 1) D06
DISCRIMINATED NV10 (exit 1) D07
restored source sha256 68421194dae5963ca8522d739d1c877ef91cdee1698300a071a5069e51c759e4
restored_source_digest == accepted_source_digest
reversal_remnants 0
all reversals discriminated
```

| Reversal | Mutation | Witness that failed | Observed |
|---|---|---|---|
| NV01 | `directIoText`: `true` → `null` | S01, S11, S12 | `FAIL S01 unavailable`; `FAIL S12 unavailable / 900185481216 (838.4 GiB) / INCOMPLETE` |
| NV02 | requested extent read from `capacity_bytes` | S03 | `FAIL S03 900185481216 / 900185481216` — the substitution is visible as two equal figures |
| NV03 | absent reader-error count → `"0"` | S06 | `FAIL S06 0` |
| NV04 | `. It is distinct` → `. It is not distinct` | D06 | `FAIL D06 corrected interpretation is presented as distinct evidence` |
| NV06 | stale-response guard removed at **all three** sites | S10 | `FAIL S10 late answer did not reach the abandoned panel` |
| NV07 | focus fallback → `#detail` container | K05 | `FAIL K05 fallback is a filter control: null` |
| NV08 | `aria-controls` → `tabPanelId(name)+"x"` | K10 | `FAIL K10 4 tabs, every aria-controls target exists` |
| NV09 | exact addition → `String(Number(a)+Number(b))` | N02, N03 | `FAIL N02 exact=9007199254740992 float=9007199254740992`; `FAIL N03 sum=18014398509481988` |
| NV10 | receipt route → `/events/0` | D07 | `FAIL D07 opened=["/api/v1/diagnostics/.../events/0"]` |
| NV11 | substituted hard-coded UI document | extractor + runner | `substituted_asset_exit=1`, no transcript produced |
| NV05 | wrong derived receipt binding accepted | — | `NOT_EXECUTED` (see §4.2) |

### 4.1 Two reversals that taught something about the witnesses

**NV04, first attempt — mis-aimed, not a weakness.** The first NV04 changed the
`renderDerivedPanel` heading from `Corrected interpretation` to
`Original acquisition`, and **nothing failed**. That looked like a vacuous witness.
It was not: D06 asserts the distinctness sentence in the diagnostics tab, which is
rendered from a different seam, so the reversal had aimed at a string D06 never
reads. Re-aimed at the sentence itself (`. It is distinct` → `. It is not
distinct`), D06 fails immediately. Recorded because an aim error and a weak witness
look identical in a log that only says "NOT-DISCRIMINATED".

**NV06 — the property is guarded twice.** Removing the generation guard from
`present()` alone changed nothing, because the guard is also applied in the fetch
continuation. A single-site reversal therefore proves nothing about the property;
the reversal now removes all three occurrences and fails S10. This is the honest
shape of a defence-in-depth property: it is only falsifiable as a whole.

### 4.2 NV05 — deferred, with its boundary named

`NV05` (wrong derived receipt binding accepted) is **NOT_EXECUTED** in W5. The
frontend owns the job binding and the *shape* of the digest; the equality check
against the receipt the service published is server authority. A frontend reversal
would therefore demonstrate only what was already recorded as the D14 boundary in
`03-diagnostic-presentation-witnesses.md`, and manufacturing a frontend "reversal"
of a server-side check would be the fabricated witness the ACT prohibits. It is
carried as an outstanding obligation to W7, where the live served candidate can be
asked for a derived report bound to the wrong receipt and the refusal can be
observed at the actual authority.

## 5. W5 acceptance state

```
C1-AC27 PREVIEW_ISOLATION_RECONCILED                 PASS  (§1)
C1-AC28 INCUMBENT_ISOLATION_MECHANISM_REUSED         PASS  (§1: same invocation-owned shape as 19187)
C1-AC29 PHYSICAL_AUTHORITY_UNAVAILABLE_TO_CANDIDATE  PASS  (§1.1: no authority material, no production path;
                                                            refusal not probed by issuing an authorizing RPC)
C1-AC30 PRODUCTION_STATE_PROTECTED                   PASS  (§1: /var/lib/ironkeeper not named by the candidate)
C1-AC31 EXECUTABLE_WITNESS_HARNESS_COMMITTED         PASS  (§2, subject to the W6 commit)
C1-AC32 PREDECESSOR_REGRESSION_POPULATION_RECONCILED PASS  for S/D/K/N; UX01-UX22 UNRECOVERED (§3)
C1-AC33 REQUIRED_REVERSALS_OBSERVED_AND_RESTORED     PASS  (§4: nine discriminated, source restored exactly)
```

Two obligations are explicitly carried forward and are **not** passes:

* `NV05` — derived-binding refusal at the server authority (W7).
* `UX01–UX22` — predecessor population `UNRECOVERED`; no equivalence claimed.

The strongest honest statement about isolation is §1.1: the candidate holds no
maintenance material, no detector record, no production state path and no production
control socket, and its safety policy is fail-closed. It is not a claim that root on
the host cannot command the candidate by hand.
