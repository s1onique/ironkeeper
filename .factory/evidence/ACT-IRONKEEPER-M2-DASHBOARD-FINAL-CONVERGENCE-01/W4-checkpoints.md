# W4 — Live checkpoint publication qualification (CP01–CP08)

ACT: ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01
Entry subject: `68219bd54dfa8f8932da7db7ae9242862236e5a7`
Candidate under observation: `irk-c2-final.service` on the lab host `pve`,
binding `127.0.0.1:19188`, artifact sha256 `e0e8ecde…` (built from `e48c3f2a89`).
Incumbent machinery reused: the production `checkpointCoverage()` /
`durabilityOf()` path in `src/ironkeeper/service/state.nim`, the served
`GET /api/v1/jobs/{id}` projection, the existing isolated candidate unit and its
state directory. The unit witness `tests/unit/checkpoint_publication_tests.nim`
is retained unchanged; it is no longer the only evidence.

## W4.1 — Candidate-owned fixtures

New harness: `tests/operational/dashboard_witness/run_checkpoint_live_witness.py`.
It builds synthetic jobs (`job-synthetic-cp01`, `…-cp03`, `…-cp04`, `…-cp05`,
`…-cp06`, `…-cp07`) inside the candidate's own state directory
`/var/lib/irk-c2-final/state/jobs`, derived from the existing synthetic
candidate job `job-20260101T000000Z-2048`:

- `checkpoint.json` — an actually serialized publication, written as bytes;
- the digest is computed **independently** in the harness over exactly those
  bytes (`sha256`), never taken from the service, never a literal such as
  `"ab12"`;
- `terminal.json` — the durable receipt whose `checkpoint_publication` member
  states `acknowledged`, `covered_bytes` and (per case) `publication_digest`;
- `job.json` / `submission.json` — rewritten so the fixture's own identity
  (job id, manifest and baseline paths) is internally consistent. CP07
  deliberately keeps a **foreign** job identity.

Only read-only or fixture-scoped access is used on production: the harness reads
`sha256sum /usr/local/bin/ironkeeper` and the historical production checkpoint
digest before and after. Production jobs, receipts and checkpoints are never
written. Historical candidate evidence (`job-20260101T000000Z-2048`) is read
only, before and after.

Fixture-defect note, recorded because it was observed and corrected: the first
attempt did not rewrite the checkpoint's own manifest and baseline paths, so
every fixture was correctly refused by the identity-binding rule ("the checkpoint
names the baseline …/job-20260101T000000Z-2048/manifest.json and not …"). That
was a defect in the fixture, not in the service; the product refusal was correct
and is preserved as CP07's authority.

## W4.2/W4.3 — The complete causal path, observed

```text
serialized publication (bytes on disk)
  -> independent sha256 over those exact bytes
  -> durable checkpoint ingestion (readCheckpoint)
  -> receipt binding (checkpoint_publication.publication_digest == digest,
     covered_bytes == coverage)
  -> service projection (jobView -> checkpoint.durability)
  -> observed acknowledgement over HTTP
```

Observed (`exit=0`):

```text
CP00 PASS the isolated candidate restarted and serves
CP01 PASS job-synthetic-cp01: available=True durability=unverified
CP03 PASS job-synthetic-cp03: available=True durability=acknowledged
CP04 PASS job-synthetic-cp04: available=True durability=unverified
CP05 PASS job-synthetic-cp05: available=True durability=unverified
CP06 PASS job-synthetic-cp06: available=True durability=failed
CP07 PASS job-synthetic-cp07: available=False durability=unavailable
CP02 PASS the acknowledged publication is visible with its sequence and exact covered bytes
CP02b PASS an independent digest of the publication bytes was computed and is the identity the receipt acknowledged
CP05b PASS an invalid digest and an unavailable digest are distinguished by their stated reasons
passed: 14  failed: 0
```

| Witness | Condition | Observed |
|---|---|---|
| CP01 | historical publication without digest is represented conservatively | `unverified`, reason: no terminal receipt states acknowledgement (also observed live on the historical job before any fixture existed) |
| CP02 | actual publication identity becomes visible | `available: true`, integer `sequence`, `covered_bytes: "2048"`, receipt names the independently computed digest |
| CP03 | exact publication and digest match establishes the required acknowledgement | `acknowledged` |
| CP04 | equal covered bytes with a wrong digest does not establish acknowledgement | `unverified` |
| CP05 | invalid digest yields the contractually correct unestablished state | `unverified` with its own reason |
| CP05b | invalid vs unavailable digest are distinct cases | two different stated reasons |
| CP06 | explicit negative acknowledgement remains negative | `failed`, carrying the receipt's stated reason |
| CP07 | foreign publication identity is refused | `available: false`, `unavailable`, reason names the foreign job identity |
| CP08 | original historical evidence conserved | historical projection and production digests identical before and after |

## W4.4 — Restart conservation (candidate-owned only)

The isolated candidate was restarted twice by the harness
(`systemctl restart irk-c2-final`); production was not restarted. Observed:

```text
CP00b PASS the isolated candidate restarted a second time
CP-R1 PASS every acknowledgement state is identical after the restart
CP-R2 PASS the publication bytes were not rewritten: every independently computed digest is stable across the restart
CP08  PASS the historical candidate projection is unchanged and production evidence is untouched
```

`CP-R1` compares every case's `(available, durability.status)` before and after
the restart: `acknowledged` stays `acknowledged`, `failed` stays `failed`, the
three `unverified` cases stay `unverified`, and CP07 stays refused. `CP-R2`
recomputes every fixture checkpoint digest on the host after the restart and
compares it with the digest the harness computed at publication time: no
acknowledgement is created, withdrawn or rewritten by a restart, and no
publication byte moves. `CP08` re-reads the historical projection, the production
executable digest and the historical production checkpoint digest: all identical.

## W4 exit gate

- C212 and C227 no longer rest on an unexecuted observation. The disclosure that
  ended the predecessor's PASS — "CP01-CP06 were not exercised live through the
  served projection" — is reversed by an executed live campaign in which CP01,
  CP02, CP03, CP04, CP05, CP06, CP07 and CP08 are each observed at the service
  binding and projection boundary, plus restart conservation.
- A correct historical refusal is not offered as a substitute for the missing
  positive fixture: CP03 establishes the positive path with a real serialized
  publication and an independently computed digest.
- Boundaries, stated plainly: the campaign ran against the **predecessor**
  artifact `e0e8ecde` (`e48c3f2a89`) that was serving at `127.0.0.1:19188` when
  this phase ran. Re-observation against the frozen successor artifact belongs to
  W6, and will reuse this same harness unchanged.
- No historical checkpoint, receipt or production artefact was modified. The
  candidate now carries six additional synthetic jobs; they are contained,
  marked synthetic in their own documents, and are listed in the W6 settlement.

Remaining obligation for W4: re-run this harness against the successor artifact
after the W6 subject freeze.

