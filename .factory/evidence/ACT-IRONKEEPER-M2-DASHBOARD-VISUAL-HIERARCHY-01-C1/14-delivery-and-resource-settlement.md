# 14 — Delivery and resource settlement (W9.5)

## 1. Terminal disposition

```
IRONKEEPER_DASHBOARD_VISUAL_HIERARCHY_SERVING_INCOMPLETE
```

This is disposition **D2**, not D1. The source corrections are complete and the
eight-gate native qualification passed at the frozen subject under the pinned
compiler, and one qualified artifact is staged and serving on 19188. What is *not*
established is a mandatory serving property: the large-response witness
(`C1-AC48`) is `NOT_EXECUTED` because its fixture was not recovered, and the
live HTTP campaign (`C1-AC46`) fails on one stated check — an out-of-range page is
served instead of refused.

D2 is the honest terminal state: "native qualification and artifact identity are
established but an isolated-serving, large-response, live API or restart requirement
remains unmet". Claiming D1 would require marking a check as passed that I did not
observe pass.

## 2. What was delivered

| Deliverable | Location |
|---|---|
| Frozen implementation + witnesses | commit `9d86f0ca06ac0c7e971c5164d961f6b8e0c101e8` |
| Native qualification record | `09-native-qualification.json` (8/8, Nim 2.4.2) |
| Qualified artifact | `/root/ironkeeper-staging/9d86f0ca…/ironkeeper` + `MANIFEST.sha256` |
| Serving candidate | `http://127.0.0.1:19188/` (pid 2526116) |
| Evidence bundle | this directory, with `MANIFEST.sha256` |

## 3. Resources preserved deliberately

* **Qualified predecessor on 19187** (pid 2147832, `4b15eea8…`) — untouched throughout.
* **Qualified successor on 19188** — installed and running.
* **Superseded preview artifact** `/root/ironkeeper-staging/e6435e1a…/ironkeeper`
  (`44300523…`) — preserved and marked not deployment-authorised; its evidence is
  not deleted.
* **Authoritative qualification logs** — `/root/irk-c1-campaign/campaign.log`
  (sha256 `ec60dc34…`), `campaign.preflight.log`, `/root/irk-c1-build.log`.
* **Production resources** — executable, service, job registry, both original
  receipts, detector record, maintenance authority, control socket.
* **Historical physical receipts** — untouched in production and conserved as copies
  in the predecessor evidence directory.

## 4. Resources settled

* The campaign and build were **foreground parts of an invocation that has ended**;
  the only long-running processes this ACT created are the listener on 19188 and the
  superseded 19187 instance, both deliberately kept.
* The **unqualified preview process** (pid 2411402) was terminated as its own
  replacement, by its listening-socket identity.
* Disposable reversal copies: `run_reversals.sh` creates its work directory under
  `mktemp -d`, removes each mutated copy, and asserts `reversal_remnants 0`. Nothing
  from a reversal survives.
* Candidate sockets and state are confined to `/root/irk-m2vh/` and its own
  `run/control.sock`.
* No host-wide package was installed; `gitleaks` and `check-jsonschema` were used from
  the invocation-owned `/tmp/w5tools`.
* Outdated fixture files, temporary caches and obsolete invocation sockets belonging
  to *other* ACTs were left alone: they are not this invocation's property.

## 5. Ledger settlement

Every outstanding obligation owned by this ACT was settled by a checkpoint plus host
verification of its artifact, except the two carried forward and named below. No
background job was left unobserved: the gate campaign was consumed through its
terminal `campaign done` line, and every local wait job was awaited to termination.

## 6. Obligations carried forward — not passes

| Obligation | State | Owner |
|---|---|---|
| Large-response serving witness (2,048 events) | `NOT_EXECUTED` | next ACT with the recovered fixture generator |
| Out-of-range page refusal | `FAIL` (recorded, not corrected — service code outside this ACT's scope) | backend decision |
| `NV05` derived-binding refusal at the server authority | `NOT_EXECUTED` | next ACT able to place a mismatched artifact |
| `UX01–UX22` population | `UNRECOVERED` | whoever can recover the definitions |
| Operator browser acceptance | `PENDING_OPERATOR` | the operator |

## 7. Acceptance state

```
C1-AC54 EVIDENCE_RECORDS_RECONCILED              PASS (this bundle)
C1-AC55 MANIFESTS_VERIFIED                       PASS (MANIFEST.sha256 reverified below)
C1-AC56 EPIC_BOARD_UPDATED                       PASS (EPICS.md in the same commit)
C1-AC57 AUTHORITATIVE_PRODUCTION_CONSERVATION    PASS (13-production-conservation.md)
C1-AC58 RESOURCE_AND_LEDGER_SETTLEMENT           PASS (§3-§5)
```
