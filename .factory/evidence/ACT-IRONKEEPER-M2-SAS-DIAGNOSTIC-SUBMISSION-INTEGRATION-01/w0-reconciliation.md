# W0 reconciliation — predecessor state, fixture ownership and the failed staged artifact

Captured 2026-12-14T01:39Z. Entry `HEAD` is `319f69d6407b0d4408258127feeb4567d0433bb4`.
The worktree was clean at entry; the only untracked files produced by W0 are the
three evidence captures beside this note.

Raw observations: `w0-remote-observation.log` and
`w0-staged-artifact-marking.log`.

## Deployed incumbent — preserved, not touched

The production service remains the deployed incumbent:

```
unit=ironkeeper.service             active/running, MainPID=369830
fragment=/etc/systemd/system/ironkeeper.service
invocation=a0cceda3084045b7ba5edb2eeb21a9c9
source=da0d60ae29f0cf48dfc1a2c75fbc16b9c6fd48f4
executable=/usr/local/bin/ironkeeper
sha256=107a3dadb740850ce7a169769c5a192e5ce4978ecf33e0a8cdecd8e23d332303
```

No deployment, restart or mutation of that service was performed.

## Staged `79562ff` — failed and unauthorised for deployment

The artifact read back from `/root/irk-staging/79562ffc613369905d4d861c785bcf0e53b49f95/`
is the subject named by the ACT:

```
subject=79562ffc613369905d4d861c785bcf0e53b49f95
sha256=f93564dbe1b7216ee10ecdaca3f0d061fd0e8cbd06a7b6c1d8a6425537757e78
size=3682856
```

It is preserved unchanged. A sibling `OPERATIONAL_QUALIFICATION.txt` was added
(not an edit of `ironkeeper` or `STAMP.txt`) and states:

```
operational_qualification=failed
deployment_authorised=no
```

The artifact digest after the marking is still
`f93564dbe1b7216ee10ecdaca3f0d061fd0e8cbd06a7b6c1d8a6425537757e78`; the
`STAMP.txt` digest is `63a215c7a179cb5d0fcae9db31c780a90884af25ef9c225c393fcc8bce193e39`.
It remains evidence of the failed predecessor, never a deployment candidate.

## The accepted fixture attempts

Both attempts were submitted over the real socket, accepted with a real job
identity, and terminated by the receipt-composition `SIGSEGV`. Neither
published `terminal.json`.

| Attempt | Unit / invocation | Worker | Custody | Durable registry |
|---|---|---|---|---|
| `job-20261214T011826Z-0001` | `ironkeeper-job-20261214T011826Z-0001.service`, invocation `323e3afae30544e78586aa825b8c41e8`, transient unit, `Result=signal`, `ExecMainStatus=11` | PID `377796`, journal `SIGSEGV` | Established before dispatch, but the durable directory is absent at inspection | The witness log records `accepted` then `abandoned`; no job directory or terminal receipt survives |
| `job-20261214T011848Z-0001` | `ironkeeper-job-20261214T011848Z-0001.service`, invocation `9a53e4be3f2c465c8252d5b49ab936fc`, transient unit, `Result=signal`, `ExecMainStatus=11` | PID `378665`, stack `runWorker -> runDiagnosticDispatch -> diagnosticReceipt -> identityOf` | `custody.json` names the unit, invocation, PID `378665`, pinned executable `32c13145…` and source `1c2271f9…` | `job.json` is `abandoned`, `terminal_at=2026-12-14T01:18:51Z`; `submission.json` is `submitted`; no `terminal.json` |

An earlier attempt, `job-20261214T011801Z-0001`, is also conserved under
`/root/irk-w2/state`: its transient unit invocation is
`cee112aa39624cecb5835f9ea93e68fd`, its record is `accepted` with an
unresolved submission client and no terminal receipt. It is not counted as a
completed attempt.

The absent `011826` directory is not reported as an empty success. The
surviving harness clears its state root at startup
(`/root/irk-w2/w2_witness.py`, `main`: `shutil.rmtree(STATE, ignore_errors=True)`),
and the subsequent `011848` invocation used the same `/var/lib/irk-w2/state`
root. The stack trace itself proves custody was established before
`runDiagnosticDispatch`; what is missing is the durable copy, not the fact of
admission.

### Reservation and fixture disposition

Both attempts named the fixture `7:4`, registration `50`, and ran against
`/dev/loop4`. The executor closes its admission capability with
`defer: closeCapability(capability)` before returning to the receipt builder,
so no reservation from either crashed worker survives. No `device-7-4.lock`
exists in either attempt state root at inspection.

`/dev/loop4` is **not** invocation-owned by this continuation. It remains
attached to `/var/lib/ironkeeper-fixture/campaign.img` and is owned by the
active predecessor fixture service:

```
losetup: /dev/loop4 -> /var/lib/ironkeeper-fixture/campaign.img
sysfs dev: 7:4
fixture service: ironkeeper-fixture.service, active/running, MainPID=4128312
unit env: IRONKEEPER_FIXTURE_AUTHORITY=loop4
working dir: /var/lib/ironkeeper-fixture
```

Its live reservations remain those of the predecessor fixture (`media_qualification`,
PIDs `4155764` and `4130698`). They were neither removed nor detached. This
continuation must create its own fixture and must not reuse `loop4`.

## Operator authority — conserved

The operator's maintenance document and service configuration were read only:

```
868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781  /etc/ironkeeper/maintenance-scope.json
57c3e6fef5029ef1c09edaae186a83060155ec35656b80a51ced3aec1a4e8321  /etc/ironkeeper/ironkeeper.json
```

The maintenance document is the eight-hour `media_qualification` authority for
`8:144` registration `18`, not a diagnostic authority. It was not replaced,
consumed or widened.

## Continuation-01 dirty implementation — preserved, not restarted

The AMENDMENT-01 entry state is a dirty worktree carrying the accepted
CONTINUATION-01 implementation and evidence. It was preserved untouched. The
identities below were re-observed on the entry worktree (not inherited from the
predecessor note above).

```text
head=319f69d6407b0d4408258127feeb4567d0433bb4
branch=act/ironkeeper-device-ownership-safety-01
index_identity_sha256=0165323f7271be787535aad38f1ff966b90a712775de3f349d25680e2ee97c14
index_entries=1306
worktree_diff_sha256=22130992d2c6d7420eb89d3337503a9fb0da3107056f8cb53d2b75de3dfd64bf
source_tree_digest_sha256=2cb9b4f1a63d109995ee20bbe9af229b1d94e38cfe988505330fe25ba561dc6e
harness_w2_witness_sha256=9ab27511fc95a49c3d414c6925c56556ffcb399a89c87aedbd0c70fb172931f4
harness_w1_receipt_crash_sha256=8f69c3b87e5172e2d557144bdf66e75777e975bb98c088e5ee48e689c1705b60
```

The `source_tree_digest_sha256` is the digest of the sorted
`shasum -a 256` lines of every `*.nim` file under `src/`, `tests/` and `tools/`.

Tracked changes (`git status --porcelain=v1`, non-untracked):

```text
 M EPICS.md
 M src/ironkeeper/service/diagnostic_executor.nim
 M src/ironkeeper/service/operations.nim
 M src/ironkeeper/service/worker.nim
 M src/ironkeeper/storage/safety/guard.nim
 M tests/unit/service_diagnostic_tests.nim
```

Untracked evidence and harness custody:

```text
?? .factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-SUBMISSION-INTEGRATION-01/*  (15 files)
?? tests/operational/            (w2_witness.py, w1_receipt_crash.sh)
```

Diff stat of the tracked implementation: 6 files, 251 insertions, 27 deletions.

## Detector qualification record — location, not inherited

The deployment's detector qualification record is the immutable,
library-bound file named by `qualificationrecord.QualificationRecordRelativePath`:

```text
qualification/residual-detectors.record      # relative to the trusted state root
record_version=1
unqualified_until_native_evidence=[zfs_member]
```

The record binds each detector to the exact `libraryVersion`, `libraryDate`,
`superblockFlags` and `partitionFlags` it was established against, plus the
digest of the producer-created witness evidence. The record was **not** read
from the live host in this session; its effect is nevertheless recorded
truthfully in the preserved refusal receipt (`w2-terminal-receipt.json`), which
reports the three residual providers as `unsupported`. Qualifying and rebinding
that record is W1 of this amendment.

## Predecessor fixture resources and their ownership

Conserved from `w0-remote-observation.log`; none were modified, detached,
destroyed or reformatted by this ACT.

```text
/dev/loop4 -> /var/lib/ironkeeper-fixture/campaign.img   sysfs 7:4
fixture service  ironkeeper-fixture.service  active/running  MainPID=4128312
fixture env      IRKEKEEPER_FIXTURE_AUTHORITY=loop4
live reservations media_qualification  PIDs 4155764, 4130698
laboratory fixtures /root/irk-lvm-witness.img, /root/irk-zfs-witness.img   (predecessor-owned, IRK-05)
```

`/dev/loop4` is predecessor-owned and is not invocation-owned by this
continuation. Every continuation fixture must be created exclusively by the
invocation (W2.2), never borrowed from this set.

## W0 disposition

Reconciled and preserved. The failed staged artifact is marked
`operational_qualification=failed` / `deployment_authorised=no`; the deployed
service, operator document, predecessor fixtures and their reservations are
untouched. The two accepted predecessor attempts remain preserved as failed
abandonments without a terminal receipt. The CONTINUATION-01 dirty tree, its
index identity, source-tree digest and harness digests are recorded above and
were not reset, stashed, cleaned or reverted.
