# C1R — claim-recovery inference correction and commissioning handoff

Subject: `ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-SUBMISSION-INTEGRATION-01` /
FINALIZATION-C1R. Corrected at the entry worktree `030d434` and exercised on the
isolated Linux amd64 host `192.168.50.201`. No deployment, no physical command,
no profile activation and no storage admission were performed; see §6.

## 1. The inference that was wrong

`classifyRequestClaim` treated a **completed `systemd-run` client run with a
non-zero status** followed by a unit that **does not exist now** as positive
evidence that the unit was never created, classified the claim `rcsRefused` and
**reclaimed** it. That inference does not hold:

* a non-zero client result is the client's error code, and a reply lost after
  the manager accepted the start job looks identical from the client side;
* a completed transient unit is **garbage-collected**, so a unit that does not
  exist now is not a unit that never existed.

Reclaiming on that evidence lets one request identity launch a second worker
over a first one that may still be running. The same class of error ran through
the two "missing successor" branches: a missing job record or a missing
submission intent was treated as conclusive even while a document that
**outranks** it survived.

## 2. The corrected decision (`src/ironkeeper/service/operations.nim`)

* `rcsRefused` is removed from `RequestClaimState` and from
  `ReclaimableClaimStates`, which is now `{rcsUnpublished, rcsUnsubmitted}`.
  Reclamation requires positive evidence that no worker launched, and a
  completed non-zero client run does not provide it.
* `ssRejected` without an acknowledged worker identity returns `rcsUnresolved`
  with a reason that names the garbage-collection ambiguity and requires
  **explicit operator reconciliation**.
* `survivingSuccessorEvidence(paths, includeSubmission)` observes the submission
  intent, the worker identity (`worker.json`), the custody identity
  (`custody.json`) and the terminal receipt (`terminal.json`) with the typed
  `observeFile` observation, and any of them surviving - or being
  **unobservable**, which is not absence - outranks a missing record or intent
  and preserves the claim.
* No supervision or authorization architecture was added: this is the incumbent
  state machine, corrected.

## 3. Witnesses at the final committed subject

Native Linux run of the authoritative unit suite at `146f3498…`
(`c1r-native-durability.txt`):

```
ok   service-diagnostic-submission (27 checks, 3181 ms)
ok   service-durability (300 checks, 8173 ms)
ok   service-units (56 checks, 0 ms)
```

The claim witnesses inside `service-durability` are the ones this correction
adds or changes: rejected-and-absent-unit is unresolved and not reclaimable;
missing record with surviving submission intent is unresolved and preserved;
missing intent with surviving custody identity, and with surviving worker
identity; previously completed worker with surviving terminal receipt; and the
existing pending, unresolved, acknowledged and acknowledged-worker witnesses
remain green. The genuine pre-submission interruption witnesses still reclaim.


## 4. Non-vacuity, against the actual reclamation decision

Reversing only the decision - `ssRejected` returning a reclaimable state and the
surviving-evidence precedence disabled - in the clone at the subject
(`c1r-nonvacuity.log`):

```
FAIL service-durability (10 of 300 checks failed)
  - T: expected a rejected submission with an absent transient unit is unresolved
  - T: expected a rejected submission is not reclaimable
  - T: expected a surviving submission intent preserves a missing-record claim
  - T: expected a missing record with surviving submission evidence is never reclaimed
  - T: expected a missing intent with a surviving custody identity is unresolved
  - T: expected a missing intent with a surviving custody identity preserves the claim
  - T: expected a missing intent with a surviving worker identity is unresolved
  - T: expected a missing intent with a surviving worker identity preserves the claim
  - T: expected a surviving terminal receipt preserves a missing-intent claim
  - T: expected a completed worker with surviving terminal evidence is never reclaimed
```

The pre-submission interruption witnesses do **not** appear among the failures,
so they stay green under the reversal: they witness recovery, not this
correction. The decision file was restored from a saved copy and
`git status --porcelain` reported `restored_dirty=0`; nothing reversed was
committed.

## 5. Mandatory gates and the delivered artefact

One run of the incumbent mandatory gates at the subject, from a clone whose
`HEAD` is exactly `146f3498ca062f79c390e47d7fee819ea19a92cc` with a clean tree
(`c1r-gates-status.txt`):

```
subject: 146f3498ca062f79c390e47d7fee819ea19a92cc
tree_clean: yes
ok   gate_build_test
ok   gate_schema_drift
ok   gate_mutation_isolation
ok   gate_storage_non_vacuity
ok   gate_fault_injection
ALL_GATES_DONE
```

`gate_requalification_decision.sh` passes at the same subject (21 passed, 0
failed, "the requalification decision is fail-closed").

The successor artefact (`c1r-successor-identity.txt`), read back from the bytes:

| property | observed |
| --- | --- |
| staged | `/root/irk-stage/c1-146f349/ironkeeper` |
| source commit | `146f3498ca062f79c390e47d7fee819ea19a92cc`, `source_qualified=true` |
| build variant | `production` |
| SHA-256 | `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1` |
| size | `3729192` bytes |
| architecture | `ELF 64-bit LSB pie executable, x86-64`, `BuildID[sha1]=e44218602384647b8867890cff2a9cc8d7d37185` |
| linked library | `libblkid.so.1 => /lib/x86_64-linux-gnu/libblkid.so.1` |
| metadata-writing interfaces | none: the 15 undefined `blkid_*` symbols are read-only probe calls |
| fixture seams | none: `IRONKEEPER_FIXTURE_AUTHORITY`, `IRONKEEPER_TEST_TOOL_DIR`, `ironkeeperTestSeams`, `fixtureTransport`, `IRONKEEPER_FIXTURE` all 0 (the testing build of the same subject reports 4, as the detecting control) |
| detector record | conserved byte for byte, sha256 `9ca2dbe6f7aeb8ba19395c06f7ba1d4398844d3cba58fe1a0f3f7205a27da06c`, 919 bytes, 7 entries |
| superseded predecessor | `/root/irk-stage/c1-3a17e47` preserved in place, marked `SUPERSEDED-BY-c1-146f349.md` |

## 6. What was not performed

No deployment, no service unit created, replaced, restarted or stopped, no
physical command issued, no profile activated, no device opened and no storage
admitted. The production artefact was not observed running a worker: a
production build compiles the fixture path out, so that observation would
require a physical submission, which this instruction does not authorise.

Two failures seen during the gate effort were **environment and transfer**
artefacts and are recorded as such, never as passes: a hand-made export omitted
the tracked `examples/` directory, so `config validate` produced an error report
and the integration witness raised `KeyError: report_type`; and the same export
carried no git repository for `gate_mutation_isolation`'s `git archive`. Both
disappeared when the run used a clone at the exact subject; no gate was weakened
and no product byte was changed for them.

Terminal disposition: `SAS_DIAGNOSTIC_READY_FOR_PHYSICAL_COMMISSIONING`.
