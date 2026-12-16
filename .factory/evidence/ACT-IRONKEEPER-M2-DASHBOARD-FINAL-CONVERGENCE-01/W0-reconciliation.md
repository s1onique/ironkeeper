# W0 — Reconciliation and entry authority

ACT: ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01
EPIC: IRK-19 (M2)
Phase status: W0 COMPLETE
Observed: 2026-12-16. Every value below is a read-back from Git, from a
committed evidence file, or from a read-only SSH observation on the lab host
(`pve`, clock read back as `2026-12-16T12:05:05Z`). Nothing here is inherited
from a prose claim.

## W0.1 — Repository identity

| Fact | Observed value |
|---|---|
| ENTRY_BRANCH | `act/ironkeeper-device-ownership-safety-01` |
| ENTRY_HEAD | `68219bd54dfa8f8932da7db7ae9242862236e5a7` |
| ENTRY_TREE | `3c14fff0cad049abfd5340a599372eb13bdfcca3` |
| ENTRY_WORKTREE_STATUS | clean — `git status --porcelain` returned 0 paths |
| ENTRY_INDEX_STATE | empty — 0 staged paths (`git diff --cached --stat` empty) |
| PREDECESSOR_IMPLEMENTATION_HEAD | `e48c3f2a89f472d9122abab8a6afacc141b11c8c` (`2026-12-16 12:33:40 +0300`) |
| PREDECESSOR_IMPLEMENTATION_TREE | `444d46ec1f7299305586679341cf741b5e358b62` |
| PREDECESSOR_CLOSURE_HEAD | `e106a2e9bc6e996b96fcaf3110c581708e3ca79d` (`2026-12-16 13:52:09 +0300`, tree `3144b2910ee93395f50fa832c9f426012d65c879`) |
| PREDECESSOR_IMPLEMENTATION_ACT | `ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2-FINALIZATION-CONTINUATION-01` (owner of the C201–C233 matrix and of the `e48c3f2` freeze) |
| PREDECESSOR_CLOSURE_ACT | `ACT-IRONKEEPER-M2-QUALIFICATION-AND-DELIVERY-CONVERGENCE-01` (owner of `e106a2e`, the W6 closure and handoff) |

`git rev-parse e48c3f2a89^{tree}` = `444d46ec1f7299305586679341cf741b5e358b62`,
which is the tree the predecessor ledger records as
`final_implementation_tree`: the ledger's claim reconciles with Git.

Reconciliation of the two commits above the predecessor implementation:
`git merge-base --is-ancestor e48c3f2a89 HEAD` = true, and
`git log --ancestry-path e48c3f2..HEAD` yields exactly `e106a2e` (evidence-only
W6 closure) and `68219bd` (evidence-only: parent finalization bundle preserved).
Neither touches `src/`, `tests/`, `tools/` or `schemas/`, so the predecessor
implementation subject is exactly `e48c3f2a89` with tree `444d46ec`. Nothing was
reset, stashed, rebased or discarded. Entry authority is therefore established at
`68219bd54dfa8f8932da7db7ae9242862236e5a7`.

## W0.2 — Acceptance authority (C201–C233 recovered)

Source read directly: `.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2-FINALIZATION-CONTINUATION-01/acceptance-results.json`
— 33 conditions, `totals` = 32 PASS + 1 PENDING_OPERATOR. Propositions below are
transcribed from the ledger's `definition` field, not redefined.

| ID | Proposition (verbatim) | Predecessor | Successor requirement |
|---|---|---|---|
| C201 | Entry subject reconciled and dirty implementation conserved | PASS (`bd7c251b`) | restate against this ACT's entry head |
| C202 | Predecessor qualification conserved | PASS (`e819ccb`) | conserve; limitation "applies to e819ccb only" |
| C203 | Historical acceptance claims reconciled | PASS | reconcile against the 2026-12-16 review |
| C204 | Enforced preview isolation established | PASS (`irk-c2-final.service`) | re-establish for successor staging |
| C205 | Production state and socket protected | PASS | re-observe after staging |
| C206 | Physical devices, production authority and privileged IPC/worker launch inaccessible | PASS | re-observe |
| C207 | Pagination domain, including absent/empty rosters, enforced | PASS | conserve |
| C208 | Deterministic 2048-event fixture committed | PASS | conserve fixture bytes |
| C209 | Complete 41-page roster served and conserved at final subject | PASS | re-execute at successor subject |
| C210 | Exact LBA, types and actual published histogram semantics conserved | PASS | **OPEN**: comparator unsound (F25, W3) |
| C211 | Authoritative independent diagnostic dimensions | PASS | conserve |
| C212 | Checkpoint publication member and validated acknowledgement correct | PASS with disclosed unexecuted observation | **OPEN**: CP01–CP06 live (W4) |
| C213 | Asynchronous focus restoration corrected | PASS | conserve; real-browser part operator-owned (C229) |
| C214 | Semantic surface receipt positive admission validated | PASS | **OPEN**: residual counterexamples (F21/F22, W1) |
| C215 | Exact numeric representation and decimal comparison | PASS | **OPEN**: residual counterexamples (F21/F22, W1) |
| C216 | Mandatory causal controls established | PASS | **OPEN**: inner reversal authority (F24/F29, W2) |
| C217 | Complete unique witness roster through real entry points and inner reversals | PASS | **OPEN**: five shell entry points (F29, W2) |
| C218 | Positive historical and synthetic RPC retrieval | PASS | verify the three required positive receipts (W5.5) |
| C219 | F11-F20 settled including F21-F31 residual corrections; F31 recovery and service safety established | PASS with disclosed unexecuted observation | **OPEN**: asserted recovery witnesses (F31, W5) |
| C220 | Final source, witnesses, fixtures committed and frozen | PASS (`e48c3f2a89`) | re-freeze the successor subject |
| C221 | Pinned native environment established | PASS | re-establish (`IRK_VALIDATOR`, `GITLEAKS`) |
| C222 | All eight mandatory gates applicable and PASS | PASS (8/8) | re-execute after implementation change |
| C223 | Exact qualified artifact built and staged | PASS (`e0e8ecde`) | rebuild for the successor |
| C224 | Native linkage, detector applicability and seam exclusion | PASS | re-observe |
| C225 | Exact qualified successor serving under effective containment | PASS | re-stage |
| C226 | Actual HTTP and RPC campaign PASS | PASS | re-execute with the corrected oracle |
| C227 | Actual complete restart conservation | PASS with disclosed unexecuted observation | **OPEN**: restart conservation incl. CP01–CP08 (W4.4) |
| C228 | Operator access established | PASS | re-verify after staging |
| C229 | Browser disposition truthful | PENDING_OPERATOR | operator-owned; screenshots recorded in W0.6 |
| C230 | Evidence JSON and manifests valid | PASS | resolve changed manifest entries and whitespace (W6.4) |
| C231 | EPICS updated and evidence committed | PASS | update for this ACT |
| C232 | Authoritative production conservation established | PASS (`ironkeeper.service`) | re-verify no change |
| C233 | Owned engineering resources and results settled | PASS | settle |

### Contradictions carried into this ACT (not resolved by restatement)

1. **C212** is PASS while its own `remaining_limitation` discloses that
   CP01–CP06 "were not exercised live through the served projection". A PASS
   with an unexecuted mandatory observation is not established. OPEN.
2. **C227** is PASS while disclosing that "CP01-CP06 checkpoint classifications
   were not re-observed after restart". OPEN.
3. **C219** is PASS while disclosing that the malformed-versus-absent durable
   submission distinction "was not exhibited live". OPEN.
4. **C210** is PASS while the comparator establishes neither event types nor
   field presence (F25). OPEN.
5. **C214/C215** are PASS while residual decimal and admission counterexamples
   remain reproducible (F21/F22). OPEN.
6. **C216/C217** are PASS while the reversal helper accepts a non-zero exit plus
   a deduplicated failure set (F24) and the five shell entry points were never
   exercised (F29). OPEN.

No failed or partial proposition is redefined into an easier one. The successor
ledger (W6.6) keeps all 33 identities.

## W0.3 — Predecessor evidence conservation

Predecessor observations, recorded as historical facts and **not** inherited as
successor qualifications.

| Observation | Predecessor value | Recorded in |
|---|---|---|
| Native gates | 8/8 PASS, 0 failed, 0 unobserved, 0 waived | `ACT-IRONKEEPER-M2-QUALIFICATION-AND-DELIVERY-CONVERGENCE-01/03-final-subject-and-gates.json` → `aggregate` |
| Gate roster | `gate_build_test`, `gate_schema_drift`, `gate_independent_check`, `gate_secret_scan`, `gate_mutation_isolation`, `gate_storage_non_vacuity`, `gate_requalification_decision`, `gate_fault_injection` — each `EXECUTED`, `PASS`, exit 0 | same file, `gates[]` |
| Surface witnesses | 46 identities (roster file 49 lines = 3 header lines + 46) | `tests/operational/dashboard_witness/expected-surface.txt` |
| Diagnostic witnesses | 55 (58 − 3 header lines) | `expected-diagnostic.txt` |
| Accessibility witnesses | 16 (19 − 3) | `expected-accessibility.txt` |
| Arithmetic witnesses | 9 (12 − 3) | `expected-arithmetic.txt` |
| Reversal controls | 23 (26 − 3) | `expected-reversals.txt` |
| HTTP events / pages | 2048 events / 41 pages | `pagination-fixture.json` (deterministic) + predecessor campaign |
| Production restarts | 0 | predecessor conservation records |

The roster header lines were read back and are declarative, not results
("The declared witness population of surface_witness.js. Authored from the
witness declarations, never from observed output"). The predecessor's
46/46, 55/55, 16/16, 9/9, 23/23 claims are therefore arithmetically consistent
with the committed rosters; that consistency is a reconciliation, not a rerun.

## W0.4 — Operational conservation snapshot (read-only, lab host `pve`)

Observed over SSH as `root@192.168.50.201` using read-only commands only
(`systemctl show|cat|list-units`, `ss`, `sha256sum`, `ls`, `find`).

| Fact | Observed value |
|---|---|
| Production unit | `ironkeeper.service` — active (running), `MainPID=1012017` |
| Production executable | `/usr/local/bin/ironkeeper`, sha256 `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1` |
| Production invocation | `/usr/local/bin/ironkeeper serve --config /etc/ironkeeper/ironkeeper.json` |
| Production state root | `/var/lib/ironkeeper` (`jobs`, `qualification`, `staging`, `executables`, `requests`, `run`) |
| Durable job identities (4) | `job-20260101T000000Z-9001`, `job-20260101T000000Z-9002`, `job-20261213T153619Z-0001`, `job-20261214T122710Z-0001` |
| Historical checkpoint digest | `jobs/job-20261213T153619Z-0001/checkpoint.json` sha256 `8cc1cbd82755b97fb7098daa4af07416c4045fa136c465e234136227cf02ce0e` |
| Worker unit identities | 50+ `ironkeeper-job-<id>.service` units, `failed`/inactive since 2026-12-13/14; `ironkeeper-fixture.service` inactive; `irk-c2-candidate.service` inactive |
| Contained preview unit | `irk-c2-final.service` — active (running), `MainPID=2847199`, active since `2026-12-16 13:50:03 MSK` |
| Preview binding | `127.0.0.1:19188` — `LISTEN`, owner `ironkeeper` pid 2847199 |
| Preview executable | `/usr/local/lib/irk-c2-final/ironkeeper`, sha256 `e0e8ecdef161fb2363b394e32199372a9e015fd33e473711b33f255354d5584e`, 4 300 792 bytes |
| Preview state root | `/var/lib/irk-c2-final/state/jobs` — `job-20260101T000000Z-2048`, `job-20261213T153619Z-0001`, `job-20261214T122710Z-0001` |
| Preview containment | `User=irk-c2final`, `PrivateDevices=yes`, `DevicePolicy=closed`, `ProtectSystem=strict`, `ProtectHome=yes`, `InaccessiblePaths=/var/lib/ironkeeper /run/ironkeeper /etc/ironkeeper /run/systemd/private /run/dbus/system_bus_socket`, `CapabilityBoundingSet=` (empty), `NoNewPrivileges=yes` |

Production executable digest and MainPID match the predecessor record
(`acceptance-results.json.production_conserved.executable_sha256` =
`750e2255…`, `main_pid` = 1012017): production is unchanged at entry. The preview
still serves the qualified predecessor artifact `e0e8ecde` built from `e48c3f2a89`.

### Operator screenshot values (historical observations, not live oracles)

`SOURCE=e48c3f2a89`, `PREVIEW_PORT=19188`, `DEVICES=15`, `SAS=8`, `SATA=5`,
`NVME=2`, `ACTIVE_OPERATIONS=0`, `TOTAL_OPERATIONS=3`,
`SURFACE_EVIDENCE_DEVICES=1`, `DIAGNOSTIC_EVIDENCE_DEVICES=1`,
`UNASSESSED_DEVICES=14`, `NEEDS_ATTENTION=1`.

Recorded as operator observations of the predecessor inventory presentation. They
are not required to stay numerically identical if legitimate external changes
alter inventory; what must be conserved is the underlying authority (production
state, historical receipts and checkpoints), and that is conserved above.

## W0.5 — Preview identity reconciliation: what `production` denotes

The header pill is rendered at `src/ironkeeper/service/dashboard.nim:2564-2565`:

```nim
sourcePill.textContent="source "+(commit||"unreported")+
   (known(src.build_variant)?" \u00b7 "+src.build_variant:"")
```

`src.build_variant` is `BuildVariant` from `src/ironkeeper/core/version.nim:35`
(`when TestingBuild: "testing" else: "production"`), documented in
`src/ironkeeper/contracts/schemaregistry.nim:1944-1947` as "The build variant of
this binary. A production build has no test seams; a test-enabled build honours
the controlled fixture seams", enumerated `production`/`testing`.

Verdict: `production` denotes the **build profile** (no test seams). It is not an
execution mode, not a deployment classification and not production deployment
authority. The label is truthful — the qualified artifact's recorded
`variant` is `production` — and it is documented, so it is conserved unchanged.
Nothing in this ACT infers deployment authority from a presentation string; the
`source` half of the pill is separately titled at
`dashboard.nim:83` ("the commit embedded in the running executable").

## W0.6 — Operator visual evidence

The three operator screenshots are recorded as operator evidence for the
**predecessor** inventory presentation at `e48c3f2a89` served on
`127.0.0.1:19188`.

Established by the screenshots: fleet summary cards render; 15 devices are listed
with transport-specific badges (SAS 8 / SATA 5 / NVMe 2); attention-first
ordering is visible; active/recent/historical operation separation renders with 0
active and 3 total; the source pill reads `source e48c3f2a89 · production`; the
instance pill reads `127.0.0.1:19188`.

Still unobserved (operator-owned, not established by a still image, therefore not
claimed): grid/list toggle, fleet and transport filter interaction, pagination
controls, refresh and selection conservation, keyboard/focus behaviour, event
pagination and exact-LBA presentation, diagnostic capability matrix interaction,
responsive layout, and console/CSP/network behaviour. C229 is consequently **not**
marked PASS here. It remains PENDING_OPERATOR, consistent with
`ACT-IRONKEEPER-M2-QUALIFICATION-AND-DELIVERY-CONVERGENCE-01/06-browser-acceptance.md`,
which records that no real browser is automatable in this environment (the
frontend witness runs on JavaScriptCore, an engine, not a browser).

## W0 exit gate

- Repository authority: reconciled. Entry head/tree/index/worktree recorded; the
  two commits above the precedent implementation are evidence-only;
  `e48c3f2a89` is an ancestor of the entry head and its tree is `444d46ec…`.
- Predecessor evidence: conserved and recorded, explicitly not inherited.
- Current scope: the six bounded packages W1–W6, mapped onto the C201–C233
  identities, with six contradictions carried as OPEN.
- Operational conservation: production unit, executable digest, state root,
  durable jobs, historical checkpoint digest, and preview binding/executable
  recorded; production unchanged at entry (digest and MainPID match).

W0 PASSES. No speculative implementation was performed before this closure.

