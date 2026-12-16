# 00 — Entry and conservation

ACT: `ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01`
Repository: `ironkeeper`
Branch: `act/ironkeeper-device-ownership-safety-01`

## Entry identity

| Identity | Value |
|---|---|
| Entry commit | `36feba7477cf8a3d5207beb25262945f172969ab` |
| Entry tree | `e1f9f9b34a335e40d770ab949b182dd8e0d8e50b` |
| Entry `src` | `025a0e8feff446d9f981c060c549179407a75cf3` |
| Entry `tests` | `90c7c10f067610547563916c6e160259ed8a9239` |
| Entry `schemas` | `05ceda8c2ecc2cee2eba83161fb136f13acef7ca` |
| Entry `tools` | `7a6722738cc6f6718d2a4f7ed5b88a38002c72c5` |

The expected entry head `36feba7` resolves to the full commit above. `src`
and `tests` were expected to change in this ACT; `schemas` and `tools`
were not.

## W0.1 — Candidate and production reconciliation

| Object | Identity | State at entry |
|---|---|---|
| Incumbent production | `/usr/local/bin/ironkeeper`, SHA256 `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1` | running, MainPID `1012017`, started `2026-12-14 15:26:03 MSK` |
| Qualified predecessor candidate | `/root/ironkeeper-staging/ed9d1adca508b9cab1fb87384a984d79229a2792/ironkeeper`, SHA256 `4b15eea8a0b28bb10f168aa8b58ce78e20311f7f10bae647c41936fb9f3c29f3` | running, pid `2147832`, `--http-port 19187`, state `/root/irk-w5/state`, socket `/root/irk-w5/run/control.sock` |
| Successor port | `19188` | free at entry, reserved for this ACT |

Production was not restarted by this ACT, at entry or since. The
predecessor remained running and was used as the comparison surface for
the whole presentation workstream; it was not substituted by any other
binary.

Protected historical evidence, re-observed at entry:

| Object | Identity | State |
|---|---|---|
| Surface job | `job-20261213T153619Z-0001` | present |
| Surface receipt | `09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a` | digest matches |
| Diagnostic job | `job-20261214T122710Z-0001` | present |
| Diagnostic receipt | `61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f` | digest matches |
| Detector qualification record | `9ca2dbe6…` | present, unchanged |
| Maintenance authority | scope expired `2026-12-13T23:36:03Z` | not renewed by this ACT |

## W0.2 — Evidence repair

The closure document
`.factory/evidence/ACT-IRONKEEPER-M2-QUALIFICATION-AND-DELIVERY-CONVERGENCE-01/03-final-subject-and-gates.json`
contained an unevaluated JavaScript expression in a JSON string:

```javascript
"tree": "2aa5a4eb2ad1e39f0d7e0e4e6c4b3cfbb6adf52c".slice(0, 8)
```

The value it attempted to compute was a truncation of a commit id, not a
tree id, so the supplied value was wrong as well as unparseable. The
real tree of the closure subject was resolved independently from Git as
`2aa5a4ebd646b3f1e0c3e24b4c883079e3482de3` and serialised as valid
JSON. Every JSON document in that bundle was then parsed, the manifest
was regenerated and every listed checksum verified clean.

Committed separately, evidence only, as `be946a4`. No executable was
rebuilt and no gate was rerun for this repair, because the defect was
serialisation, not subject identity.

## W0.3 — Conserved limitation

```text
HISTORICAL_LARGE_RESPONSE_EVIDENCE=CONSERVED
FINAL_SUBJECT_LARGE_RESPONSE_RESERVING=NOT_EXECUTED
```

This limitation is carried forward unchanged and is restated in
`05-browser-acceptance.md`. No retrospective PASS was manufactured.

## Final implementation identity

| Identity | Value |
|---|---|
| Final implementation commit | `e6435e1a24dc15b88aaf9df68515ef5959c6f22e` |
| Final tree | `c85ef5c906693e8ca0ed059b612597c4cdd604ac` |
| Final `src` | `a406d4426af5d0b7e6d170e1b4bf88cbe4fb2ae5` |
| Final `tests` | `cbfecf9ef28a2704cfcfa9dc094cbe243e49d083` |
| Final `schemas` | `05ceda8c2ecc2cee2eba83161fb136f13acef7ca` |
| Final `tools` | `7a6722738cc6f6718d2a4f7ed5b88a38002c72c5` |

## Protected backend conservation

`schemas` and `tools` are byte-identical to their entry values
(`05ceda8c…` and `7a672273…`). This is a Git object identity comparison,
not an assertion: the two subtrees that carry the receipt and projection
contracts and the qualification machinery are the same objects that were
qualified before this ACT.

`src` changed only in `src/ironkeeper/service/dashboard.nim` and the new
`src/ironkeeper/service/dashboardstyle.nim`. Neither file is imported by
the scanner, the SCSI transport, diagnostic acquisition, ownership
policy, worker lifecycle, checkpoint architecture, receipt schema or
media evaluator. No projection field was added; the presentation
consumes existing projections.

Authored whitespace check: `git diff --check 36feba7..HEAD` reports
nothing.
