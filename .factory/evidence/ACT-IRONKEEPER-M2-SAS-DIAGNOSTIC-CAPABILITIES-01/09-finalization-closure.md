# Superseding closure account — FINALIZATION

This account supersedes `08-superseding-closure.md`. It states what the
finalisation corrected, which witnesses proved it, and what was built and
staged. It does not change any earlier verdict: `06-closure.md` still closes
the protocol layer and `08-superseding-closure.md` still records the
correction of the production composition at `69e7aed`.

* **Branch:** `act/ironkeeper-device-ownership-safety-01`
* **Entry HEAD:** `83ef048532a345eccf033832a91fb0ea11cc4283`
* **Implementation subject that this finalisation supersedes:**
  `69e7aed89edf0005f0e225327013dcee0fbc353b`
* **Finalisation subject:** `d12dcd448f465f0735c867bf2ebf332568f24f94`
* **Verdict:** `SAS_DIAGNOSTIC_FINALIZATION_QUALIFIED`
* **Operator authorisation for the physical operation:** pending, and not
  implied by this verdict.

No physical device was opened. No production deployment was performed. No
profile was activated. No `sas-used-v2` was created or activated. No
historical verdict was modified.

## 1. Correction matrix

| finding | correction | witness |
| --- | --- | --- |
| F01 execution completion conflated with evidence completeness | `settleExecution` in `service/diagnostic_executor.nim` is the one rule that records whether the roster was exhausted (from the guard's own count), and `executionStateOf` in `service/diagnostic_receipt.nim` is the one mapping from a guard stop to a receipt state. A refused, cancelled, interrupted or command-less execution never becomes a completion; a completed execution may carry partial evidence | `service-diagnostic/lifecycle` (cancelled 2/13, withdrawn after 4/13, completed with partial evidence, no command issued) |
| F02 refusal identity established after validation | the receipt identity is created in `runDiagnosticDispatch` before the first validation and extended only as facts are established; `service/diagnostic_receipt.nim` builds both the executed and the refused terminal receipt; the worker reads each manifest field separately so a missing field is a refusal, not an exception | `service-diagnostic/lifecycle` (admission refusal), `service-diagnostic/dispatch` (explicit false, absent authorisation, unreadable manifest — native Linux) |
| F03 ASC 0x24 alone read as an unsupported page | `fieldPointerOf` reads the sense-key-specific field pointer of fixed-format sense and the sense-key-specific descriptor of descriptor-format sense; only a pointer at CDB byte 2 or 3 is a page-specific rejection, anything else stays indeterminate | `service-diagnostic/capability` (pointer at page field, no pointer, pointer elsewhere) |
| F05 enumeration and report truthfulness | malformed, unhonoured, truncated and contradicted enumerations withhold `complete` while valid independent measurements keep their status; capabilities serialize `evidence_id`, `cdb`, `command_rejected`, `field_rejected` and their advertisement; observations carry the instant of their own command and name their command evidence; background-scan events serialize their lifetime reference; the read-only receipt endpoint returns the report with its command evidence | `service-diagnostic/capability`, `service-diagnostic/receipt` |

### Defects the witnesses found

* `worker.nim` read `authorized`, `registration` and `campaign_id` with a
  helper that raises on an absent field, so a manifest missing one field
  crashed the dispatch instead of refusing it durably. Each field is now read
  and refused on its own, with the identity established so far preserved.
* `jobView` returned a summary of a diagnostic receipt that dropped the
  command evidence, so the read-only endpoint could not serve the report it
  claimed to serve. `terminal.diagnostic_report` now carries the report
  members unchanged.
* The protocol fixture encoded a page rejection as a bare ASC 0x24 and
  answered the subpage enumeration with SPF clear. Both were made truthful
  (field pointer at CDB byte 2, SPF set) instead of being excused.
## 2. The actual boundary witnesses

Every witness below drives production code. A receipt is never assembled by
hand where the production builder exists, a private re-serialisation is never
counted as an RPC or HTTP boundary, and a direct classifier call is never
counted as a registry reconciliation.

| boundary | witness | result |
| --- | --- | --- |
| cancellation | `runDiagnosticComposition` under a guard that observes the cancellation before the third question, then `settleExecution` + `diagnosticReceipt` | `jsCancelled`, `questions_asked` 2, the device reached exactly twice, `roster_exhausted` false, job identity preserved |
| authority withdrawal | the same composition under a guard withdrawn after four questions | `jsFailed`, `stop` `gsAuthorityWithdrawn`, the exact reason preserved in `stop_reason`, evidence completeness still `partial` |
| admission refusal with provider rows | the production executor on an unauthorised `GuardContext`, receipt from `diagnosticReceipt` | `jsRefused`, operation, job id and subject identity stated, reasons as a list, `provider_rows` count equal to the boundary's own rows, `preserved` truthful |
| malformed manifest (native Linux) | three real `runWorker` dispatches: explicit false authorisation, absent `authorized`, unreadable JSON | one durable receipt each, `jsRefused`, operation and job named, subject and registration preserved where established |
| completed with partial evidence | roster exhausted, pending-defect page without its count | `jsCompleted`, `completeness` `partial`, `roster_exhausted` true |
| interrupted with partial evidence | roster not exhausted | `jsFailed`, never `jsCompleted` |
| registry reconciliation and restart | `publishDisposition` then `initState` + `attachJobs` over an isolated state directory | job present and terminal, disposition `completed`, receipt node unchanged (no replay, no rewrite) |
| `attestation.report` | `rpc.handleRequest` with a root peer | result carries the diagnostic operation, 13 command evidence rows, execution state and observations |
| read-only receipt endpoint | `http.route("/api/v1/jobs/<id>")` | 200, operation named, `terminal.diagnostic_report.command_evidence` with 13 rows each carrying `cdb` and `raw_hex`, assessment completeness intact |
| generic invalid-field response | a page rejection with no field pointer | `csUnknown`, no `field_rejected` serialized, `unsupportedPages` 0 |
| malformed enumeration | an ordinary enumeration that reports a page other than 0 | completeness not `complete`, `enumerationProblems` 1, the temperature measurement still observed |

## 3. Native results

Workstation (darwin) focused suite, eight suites `ok`: `plan` 7, `guard` 16,
`boundary` 11, `executor` 7, `composition` 29, `lifecycle` 37, `capability`
16, `receipt` 18 checks; `dispatch` skipped because the worker's custody
identity needs `/proc`.

Native Linux (x86_64, Nim 2.2.4, laboratory host), focused suite: every suite
`ok`, including `service-diagnostic/dispatch` (19 checks) with the three
manifest refusals, `FOCUSED_EXIT=0`.

Native Linux aggregate unit suite: **41 suites, every one `ok`**, `unit-suites`
`ok`, no failures — including `scsi_protocol_witnesses` (208 checks),
`service-disposition/terminal-classification` (83), `service-durability` (193)
and `storage-ownership` (513).

## 4. Non-vacuity

Each correction was reversed, built, run and restored; the tree was re-verified
green afterwards.

| reversal | failed witness |
| --- | --- |
| an interrupted execution classified as completed | `an interrupted execution with partial evidence is not completed: expected failed but got completed` |
| receipt identity suppressed for refusals | the receipt suite aborted with `key not found: job_id` |
| ASC 0x24 promoted to a page rejection unconditionally | `an invalid-field response with no pointer establishes nothing: expected csUnknown but got csObservedUnsupported`, plus the three further capability checks |

## 5. The exact production artefact

Built on the laboratory host (`root@192.168.50.201`, Linux x86_64) from
`git archive` of the finalisation subject — not from the working tree — with
the project's own recipe and the native backend requested:

```
git archive d12dcd4 | tar -x -C /root/irk-subject-d12dcd4
IRK_BLKID=1 IRK_DEPS_PATH=$PWD/.deps/jschema sh tools/build.sh
BUILD_EXIT=0
==> build/ironkeeper links libblkid.so.1 /lib/x86_64-linux-gnu/libblkid.so.1
    and references no libblkid writing interface
```

| property | value |
| --- | --- |
| source identity | `d12dcd448f465f0735c867bf2ebf332568f24f94` |
| SHA-256 | `c1444075ecd658d062da70e799eb3465cad35b74306e18385f45f0a74c0d56f6` |
| GNU build id | `6d5e1cf24eafb57364cba24f2cae238df7ed8dd8` |
| build variant | `production` (`ironkeeper version --json`) |
| native linkage | `libblkid.so.1 => /lib/x86_64-linux-gnu/libblkid.so.1` |
| metadata-writing interfaces | none referenced; the recipe fails the build when `blkid_do_wipe` or `blkid_wipe_all` is present |
| test seams | none: `strings -a` finds zero occurrences of `IRONKEEPER_TEST_TOOL_DIR` and zero of `ironkeeperTestSeams` |
| size | 3 671 984 bytes |

## 6. Staging, and what was not done

Staged at `/var/lib/ironkeeper/staging/finalization-d12dcd4/ironkeeper`, with a
`STAMP` recording the subject commit, digest, build id, variant, linkage, size,
the absence of test seams, the build recipe and `deployed=no`. The staged
digest equals the build digest (`c1444075…`), so the staged file is the built
file and nothing was rebuilt to stage it.

The predecessor staged executable is preserved unchanged at
`/var/lib/ironkeeper/staging/continuation-02-69e7aed/ironkeeper`
(`692efdf9a35fdd0a8b44bbf0d055895b0eb2836fe024725050235077533e5a6f`) and is now
marked by a `SUPERSEDED` file naming its replacement and recording
`deployment_authorised=no`. It is **superseded and not authorised for
deployment**; it is retained as predecessor evidence only.

**Not deployed.** No unit file references the staging tree (the check returned
none), no unit was written, changed, enabled, started or stopped, and the
incumbent production executable `/usr/local/bin/ironkeeper` is unchanged at
`aca024b4f96b8b63d5f91d5943028fb45f7ce6dd3f959f0b2f92a298d969c0b8`, with
`ironkeeper.service` still active.

## 7. Conservation

Historical physical campaign, re-observed after staging:

```
09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a  /var/lib/ironkeeper/jobs/job-20261213T153619Z-0001/terminal.json
0f8726f95026e2324b3e7366340dbb122cda23298564523ed5dc51f0aab9bdf9  /var/lib/ironkeeper/jobs/job-20260101T000000Z-9001/job.json
```

Both digests are identical to `08-superseding-closure.md` §5, and the incumbent
executable digest is identical to §5 as well. The historical campaign record
was read, not written; no job store under `/var/lib/ironkeeper/jobs` was
created, modified or removed by this finalisation.

Operator authority is unchanged. Nothing in this finalisation authorises a
physical operation: no manifest, unit or profile carries an authorisation that
did not exist before it, and the isolated witnesses ran entirely on synthetic
transport.

## 8. What remains

One decision, and it is the operator's: whether the single bounded read-only
diagnostic operation on `naa.5000c50059ad07db` may be requested. Deploying the
staged executable is a separate decision that this verdict does not make and
does not anticipate.

## 9. Ledger

* Corrections: F01, F02, F03, F05 — see §1.
* Defects found by the witnesses and fixed: the raising manifest read in the
  worker, the evidence-dropping `jobView`, and two untruthful protocol
  fixtures.
* Vocabulary: unchanged. `sas-used-v2` not created, not activated.
* Witnesses: eleven, all through production paths — see §2.
* Native results: workstation focused, native Linux focused, native Linux
  aggregate (41 suites) — see §3.
* Non-vacuity: three reversals, each failing the intended witness and restored
  — see §4.
* Artefact: subject `d12dcd4`, SHA-256 `c1444075…`, build id `6d5e1cf2…`,
  staged, not deployed — see §5 and §6.
* Verdict: `SAS_DIAGNOSTIC_FINALIZATION_QUALIFIED`.
