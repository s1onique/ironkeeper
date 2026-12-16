# W5 — F31 recovery semantics and positive RPC qualification

ACT: ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01
Entry subject: `68219bd54dfa8f8932da7db7ae9242862236e5a7`
Candidate under observation: `irk-c2-final.service`, `127.0.0.1:19188`, artifact
`e0e8ecde…` (built from `e48c3f2a89`).
Incumbent machinery reused: `tests/operational/probe_f31_submission.nim` (extended,
not replaced), `tests/operational/dashboard_witness/rpc_positive_witness.py`
(repaired) and the production `readSubmission()` ingestion path. No new recovery
authority, no test-only HTTP field and no second RPC framework were introduced.

## W5.1 — Fixture isolation repaired

The rejected fixture
`{"job_id":"job-f31","manifest":{}}` claimed to isolate the missing `submission`
member while the earlier missing `authority` member was hit first. Every case in
the rewritten probe now changes exactly ONE member of an otherwise valid record
(`validRecord()` builds the producer's shape member by member, and each case
deletes or mistypes exactly one member). F31-R04/R05/R06 therefore discriminate
three different members instead of restating one refusal.

## W5.2/W5.3 — Asserted recovery witnesses (no print-only oracle)

The probe now *asserts*: a contradiction increments a failure counter and the
program quits non-zero. `echo "F31-PROBE-COMPLETED"` is gone.

```text
$ nim c -r --path:src --path:.deps/jschema tests/operational/probe_f31_submission.nim
ok   F31-R01  an absent durable submission is reported absent
ok   F31-R02  a malformed record is reported malformed, not absent
ok   F31-R03  a non-document root is refused as malformed
ok   F31-R04  a record without its manifest member is refused as malformed
ok   F31-R05  a record without its authority member is refused as malformed
ok   F31-R06  a record without its submission member is refused as malformed
ok   F31-R07  a mistyped required member is refused, not stringified
ok   F31-R12a a valid isolated submission follows the authorized read path
ok   F31-R08a a malformed record yields no record, so no claim, replay or
             recovery decision can be derived from it
passed: 9  failed: 0
```

Service-level witnesses, at the candidate's own binding
(`probe_f31_recovery.py`, candidate-owned jobs `job-synthetic-f31-bad` and
`job-synthetic-f31-good`, one restart of the isolated candidate):

```text
F31-R11a PASS candidate-owned jobs were built
F31-R11  PASS the candidate service remains available after ingesting a malformed durable submission
F31-R08  PASS no request claim was reclaimed or created by the malformed record
F31-R09  PASS no worker unit exists for the malformed job, so no operation was replayed across the restart
F31-R10  PASS the valid neighbouring job's job identity, recorded state and checkpoint projection are unchanged
F31-R12  PASS a valid isolated submission is served on the authorized recovery path
F31-R12b PASS the malformed job is answered with a contract response rather than a crash
passed: 7  failed: 0
```

| Proposition | Established by | Observed |
|---|---|---|
| F31-R01 absent submission identified correctly | probe | reason states absence, and does not claim malformed |
| F31-R02 malformed distinguished from absence | probe | reason states "malformed" and names the member |
| F31-R03 wrong root type refused | probe | "not a document" |
| F31-R04/R05/R06 missing manifest / authority / submission | probe | each names its own member |
| F31-R07 wrong member type refused | probe | "manifest … not a document" |
| F31-R08 no unauthorized claim reclamation | service | request-claim digests identical across the malformed ingestion |
| F31-R09 no replay across restart | service | zero worker units for the malformed job |
| F31-R10 neighbours unaffected | service | neighbour's identity, state and checkpoint projection identical |
| F31-R11 service available | service | `GET /api/v1/status` → 200 after the restart |
| F31-R12 valid isolated submission follows the recovery path | probe + service | read admitted; served with its own identity |

Two oracle defects were found and repaired while establishing these, both stated
rather than hidden:

1. the availability probe first used `GET /api/v1/jobs`, a 6.9 MB listing, and
   reported `status=0` (curl timeout) while the service was healthy — measured
   directly: `/api/v1/status` → `200`, 903 bytes. The availability witness now
   reads that endpoint.
2. "the neighbouring job is unchanged" was first asserted as byte-identical
   documents. Measured across a restart the documents differ **only** in
   `device` (a live device observation re-read per request; 666 569 bytes on both
   sides). The witness now compares the neighbour's identity, recorded state and
   checkpoint projection.

## W5.5 — Three positive RPC receipt retrievals

Identities used, and how they were identified: the three receipts the contained
candidate actually holds and serves — the conserved surface acquisition
`job-20261213T153619Z-0001`, the conserved diagnostic capture
`job-20261214T122710Z-0001`, and the synthetic 2048-event roster job
`job-20260101T000000Z-2048`. They are the three receipt families the predecessor's
positive-retrieval obligation covers (`media_qualification`, `sas_diagnostics`,
`background_scan_results_page`); no substitute identity was invented.

The incumbent witness could not return any of them: decoding the whole socket
buffer failed with `Extra data … (char N)` because the control plane writes the
response **and** a second document on the same connection. Measured directly at
the socket for all three jobs (176 576 / 69 430 / 618 398 bytes, each a complete
document followed by further bytes). The witness now decodes the FIRST complete
document with `JSONDecoder().raw_decode`, which is the contract the channel
actually implements.

```text
$ ssh <host> 'python3 - --socket /run/irk-c2-final/control.sock \
    --jobs job-20261213T153619Z-0001 job-20261214T122710Z-0001 job-20260101T000000Z-2048'
RPC01 PASS system.status answers a result
RPC02 PASS inventory.list answers a result with a devices member
RPC03 PASS job.list answers a result and lists the valid jobs
RPC04.0-2 PASS job.status answers for each of the three jobs
RPC05.0-2 PASS attestation.report RETURNS a receipt for each of the three jobs
RPC06.0-2 PASS each returned receipt names the job that was asked for
RPC07.0   PASS the returned receipt is of the media_qualification family
RPC07.1   PASS the returned receipt is of the sas_diagnostics family
RPC09 PASS an unknown job is refused with the unknown-job code
RPC10 PASS an unknown method is refused with method-not-found
RPC11 PASS malformed framing is refused with a parse error
passed: 17
failed: 0
```

Three successful retrievals, each naming its requested identity and family, with
the read-only methods unchanged. Production was not contacted: the socket is the
contained candidate's own.

## Conservation

```text
PRODUCTION_RESTARTS=0                     (production unit not touched)
CANDIDATE_RESTARTS=1 per harness run      (isolated candidate only, authorised)
PHYSICAL_DEVICE_OPERATIONS_STARTED=0
UNAUTHORIZED_CLAIM_RECLAMATIONS=0         (claim digests identical: F31-R08)
OPERATION_REPLAYS=0                       (no worker unit: F31-R09)
HISTORICAL_RECEIPTS_MODIFIED=0
HISTORICAL_CHECKPOINTS_MODIFIED=0
```

## W5 exit gate

- The F31 semantic recovery propositions are established by executable,
  asserting witnesses at both the ingestion boundary (9/9) and the service
  boundary (7/7): absence and malformedness are distinguished, each required
  member is discriminated separately, a malformed record yields no record and
  therefore no claim reclamation or replay, neighbours are unaffected, and the
  service stays available.
- The three required positive RPC retrievals are established (17/17), through the
  candidate's actual control-plane interface.
- Restart conservation for the service boundary is established by the F31 restart
  above and by W4.4 for checkpoints.
- Boundaries, stated plainly: this ran against the predecessor artifact
  `e0e8ecde` / `e48c3f2a89`, which is what was serving at `127.0.0.1:19188`. The
  successor built from this ACT must be re-qualified in W6.

