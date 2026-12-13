# ACT-IRONKEEPER-M2-DASHBOARD-OPERATION-UX-01 — operation presentation and device association

## Scope

A bounded presentation and **read-only** API improvement. No device is
opened, no worker is started, no unit is changed and no campaign artefact is
touched.

Files changed:

* `src/ironkeeper/service/association.nim` (new) — the validated
  stable-identity association rule.
* `src/ironkeeper/service/progressmath.nim` (new) — exact basis points from
  one observation's byte counts and human-readable durations.
* `src/ironkeeper/service/inventory.nim` — the passive `vendor` observation
  and the device heading.
* `src/ironkeeper/service/state.nim` — `jobView` and `devicesDocument`: the
  derived percentage, human durations, the observed-device section, the
  telemetry block and the identity-validated card association.
* `src/ironkeeper/service/worker.nim` — the progress snapshot publishes
  exact basis points instead of the reader's whole percent.
* `src/ironkeeper/service/dashboard.nim` — the embedded document: active
  operations above the inventory, collapsed history, identity headings,
  card progress bars, bidirectional navigation and observed telemetry.
* `tests/unit/dashboard_operation_tests.nim` (new) — 90 checks.
* `tests/unit/all_unit_tests.nim` — suite registration.

The HTTP surface, the content security policy, the transport badge and the
design tokens are unchanged. The route set is still four read-only routes
plus the page; the dashboard still posts nothing.

## Association

An operation is attributed to a device card only when a **stable** identity
matches: the world-wide name first, the unit serial second. The kernel
device number (`major:minor`) and the kernel name are positions, never
identities:

| recorded vs observed | state | attributed |
|---|---|---|
| same WWN, renamed kernel device | `identity_confirmed` | yes |
| same serial, no WWN | `identity_confirmed` | yes |
| same WWN, new registration (`diskseq`) | `identity_confirmed` + note | yes |
| same kernel number, different WWN/serial | `identity_conflict` | **no** |
| same kernel number, no comparable identity | `identity_unavailable` | **no** |
| nothing matches | `not_observed` | no |

A historical operation whose disk was replaced therefore stays attributed
to the disk it touched: the card that took the number is not given the
operation, and the detail panel lists the operation under "Operations
recorded against another disk at this number". The campaign's own job is
associated by its recorded WWN, independent of the kernel number.

## Percentage and durations

`progressmath.basisPoints` is exact integer arithmetic:
`floor(bytes_read * 10000 / capacity_bytes)`, carried out as quotient and
remainder so the product cannot wrap within the declared bound (about
1.8 PB), refusing a zero capacity, a read count above the capacity and a
capacity beyond that bound. The service derives the figure from the byte
counts of **one** published snapshot, so the card and the operation show
one number; the worker's rounded whole percent is not used even when it
disagrees (the witness publishes 3300 while the counts are 2499 basis
points).

`humanDuration` renders `0s`, `1m 05s`, `2m 10s`, `1h 01m 01s`, `1d 01h`;
a negative duration is the empty string. The service publishes
`elapsed_human` and `remaining_human`, and the document renders them.

## Telemetry

`telemetry.admission.decision` is the admission decision of the terminal
receipt, and nothing else; an unpublished decision is absent with its
reason. `telemetry.thermal` carries the live temperature only when the
worker published one, plus the receipt's own `thermal` block (approved
limit, observations, failure) verbatim. `telemetry.read_errors.count` is
the published count only. Nothing is filled in with zero, and no safe value
is invented.

## Witnesses

Command (the project's own unit aggregator, compiled the way
`tools/build.sh` compiles it, with the repository's writable Nim cache):

```
nim c -r --mm:orc --hints:off --nimcache:$PWD/.nimcache \
  -d:ironkeeperTestSeams --path:src --path:tests/unit \
  --path:.deps/jschema --passC:-I$PWD/src \
  -o:build/unit_tests tests/unit/all_unit_tests.nim
```

* `dashboard-operation-presentation`: **90 checks, pass** (`suite-pass.log`).
* `dashboard-transport-badge`: 44 checks, pass — the badge contract is
  unchanged.

Non-vacuity: each reversal was applied to the production code, the suite
was run, and the implementation was then restored to the files this record
qualifies (the `sha256` of the restored files is below).

| reversal | result | log |
|---|---|---|
| confirm on the kernel position | the unattributed-card witness aborts the suite; attribution changed | `reversal-association.log` |
| use the reader's whole percent and raw seconds | 4 checks fail (2499→3300, basis name, `1m 05s`→`65 s`) | `reversal-progress.log` |
| render history expanded | 1 check fails (collapsed-by-default) | `reversal-history.log` |

After the association reversal the test was made to report a missing
member as a failed check instead of a crash; the restored implementation is
the one the final run exercises.

Restored sources:

```
6c97dadc6c68365a3080eb56cb6919c80772f3543d21964ffdd4868f12804400  src/ironkeeper/service/dashboard.nim
54075325ed3a641d0d5798a62c222bda5951584833924bf4d52277ed4212389c  src/ironkeeper/service/state.nim
79aea2307f29cf28b5c77fc10a9c78f019b995523523a0c38a4bcc6c02bf4214  src/ironkeeper/service/association.nim
```

## Environment note

The aggregate suite reports `service-durability` failing 6 of 177 checks.
The failures are the systemd-unit observation on a macOS workstation ("the
state of the unit … could not be observed") and are independent of this
change: they are recorded as an environment failure, not repaired here and
not hidden by weakening any check.

## Conservation

The running physical campaign is untouched: its worker unit, pinned
executable, maintenance authority, admission reservation, checkpoint and
evidence were not modified, stopped or restarted, and no physical operation
was initiated. Deployment of this change is deferred until the campaign
finishes or the operator authorises a control-plane-only upgrade.

## Finalization — bounded presentation corrections

Six presentation defects were closed in the same implementation. No new
architecture, dependency or frontend framework was introduced, and nothing
about the durable artefacts, the worker, the checkpoint or the campaign was
touched.

| # | correction | production seam | witness |
|---|---|---|---|
| 1 | disk card and operation card render **one fetched job observation** | `jobView` publishes `progress.snapshot_id`; the document indexes one observation per job from the same tick's two fetches and both cards read `progressFor(...)` | `witnessSnapshotIdentity` |
| 2 | the operation card states the whole identity under the name heading | `jobView.device.observed`; `appendOperationIdentity` renders wwn, serial, protocol, capacity, device number and registration | `witnessOperationIdentity` |
| 3 | an association must be **unambiguous across the inventory** | `resolveAssociation` / `contradiction` / `asAmbiguous`; `devicesDocument` attributes only a unique match | `witnessAssociationUniqueness` |
| 4 | a finished operation is presented from its validated receipt | `terminal.validated_coverage` (recomputed from the receipt's own counts) and `terminal.execution`; `progressFor` never substitutes stale progress | `witnessTerminalPresentation` |
| 5 | an unavailable observation shows its published reason | `telemetry.*.reason`; `value(...,reason)`; a measured zero stays a value | `witnessMissingTelemetry` |
| 6 | durable coverage is its own observation with explicit durability | `checkpointCoverage` (job/attempt binding, `coverageConsistent`, sequence, coverage, observed_at) and `durabilityOf` (acknowledged only when the receipt names this coverage) | `witnessDurableCoverage` |

The **90** operation-presentation checks of the first phase are preserved.
One of them pinned the literal call site of the disk card's progress; that
literal *was* the defect, so the check was retargeted to the corrected
production path (`appendProgress(card,progressFor(job),job.state)`) while the
invariant it establishes — a disk card embeds its operation's progress — is
unchanged and now stronger. The finalization adds 77 checks; the suite runs
**167** checks, and the transport-badge contract still runs its **44**.

### Focused regression

```
ok   dashboard-operation-presentation (167 checks)
ok   dashboard-transport-badge (44 checks)
```

The two suites were run through a focused runner that imports both production
suites, built with the same flags `tools/build.sh` uses. The aggregate suite
and the mutation campaign were not re-run; the log in `focused-pass.log`
records the source identity of the run.

### Reversal witnesses (non-vacuity)

Each correction was reversed in the production code, the focused runner was
executed, and the implementation was restored. The restored files are the
ones the final run exercises and their digests are below.

| reversal | result | log |
|---|---|---|
| withhold the published snapshot identity (defect 1) | 4 checks fail: identity absent, identity unchanged after an update, the new count is not named, the card embeds no identity | `reversal-finalization-snapshot.log` |
| attribute the first confirmed match again (defect 3) | 9 checks fail: the duplicate is confirmed, the ambiguity is not named, only one device is named, and both cards are given the operation | `reversal-finalization-association.log` |
| report an existing checkpoint file as acknowledged (defect 6) | 1 check fails: "a file that exists is not acknowledged durable" | `reversal-finalization-durability.log` |
| trust a self-contradicting receipt (defect 4) | 2 checks fail: the percentage is claimed and no disagreement is stated | `reversal-finalization-terminal.log` |

The counts above are read from the logs rather than restated from memory. The
association log is the raw captured output of that reversal and reports
**nine** failing checks; an earlier version of this table said eight, and the
log is the authority. Captured logs are preserved byte for byte - the trailing
whitespace in them is part of the text the runner printed - so the evidence
bundle is excluded from `git diff --check` by `.gitattributes`, while
hand-authored Markdown and source keep strict whitespace.

The transport-badge suite passed in every reversal run, which is the
expected behaviour of an unrelated contract that the correction must not
disturb.

Restored sources (the files the final focused run exercises):

```
ce934b3f0e48b504fae683dcb7f1aaa9b4f0bce8d38791187ef7d1a2066f73c1  src/ironkeeper/service/dashboard.nim
efe2cf3343b1214cc3014c315b3395d309f93c313fb297b4fc6b753a303dff9d  src/ironkeeper/service/state.nim
0d032f7c0603926a532c02ff225600f31dcacd8602d1456920ea0afe59ad15f2  src/ironkeeper/service/association.nim
2bc87247ffb8af9f3c15e25c5399ff806dd57449d6513ea08859cde069894329  src/ironkeeper/service/progressmath.nim
5f00cf1111e7b7c27e435bb61532565e911acd36c89da0f5768000671ba52e4d  tests/unit/dashboard_operation_tests.nim
```

Conservation for this finalization: no device was opened, no worker, unit,
pinned executable, checkpoint, maintenance authority, reservation or campaign
evidence was modified, and no physical operation was started. The
control plane was not deployed or restarted.
