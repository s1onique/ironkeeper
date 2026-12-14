# W3 — operational qualification over qualified residual detectors

Subject: `act/ironkeeper-device-ownership-safety-01`, entry HEAD
`319f69d6407b0d4408258127feeb4567d0433bb4` plus the uncommitted
CONTINUATION-01/AMENDMENT-01 tree. Lab host `root@192.168.50.201`
(Linux amd64, Nim 2.2.4, `libblkid` 2.41.5).

Campaign evidence: `w3-campaign.log` (49 `PASS`, 1 `FAIL`), seam build log
`w3-build.log`. Nothing was deployed, no physical device was opened, and the
production maintenance authority digest `868c96cb00e45f58…` was identical
before, during and after every campaign run.

## What was actually established — acceptance A12

The complete positive witness ran over the **actual** socket and the **actual**
production admission path:

`unix socket submission → resolver → admission (maintenance authority) →
durable submission → systemd worker unit → worker re-admission → diagnostic
executor → fixture transport roster → durable receipt → RPC → HTTP`

Checks that passed in that run, from `w3-campaign.log`:

| Check | Evidence |
|---|---|
| Submission accepted over the control socket | `state: accepted`, plan carries key `7:10`, registration `117` |
| Worker independently supervised by systemd | `ironkeeper-job-…service` with an `InvocationID` |
| Worker runs the pinned executable | `state/executables/<digest>/ironkeeper` |
| Receipt carries every command evidence row | `13 rows` |
| Execution asked every planned question | `13` |
| Positive fixture produced complete diagnostic evidence | `complete` |
| Fixture transport received the intended roster | `13 issued, 13 intended` |
| Terminal state classified from the receipt | `completed` |
| No surface-scan checkpoint published | absent |
| No surface-reader evidence reached the job | `authority.json,custody.json,job.json,manifest.json,submission.json,terminal.json,terminal.json.claim,worker.json` |
| RPC returns the same receipt | `attestation.report` equality |
| HTTP carries the same evidence | published terminal, `disposition=completed`, report members equal to the receipt |

The guard consumed **real qualified residual-detector results**: the
invocation-owned state root was seeded by the incumbent native qualification
over the producer-created media, and the record qualifies `zfs_member`,
`LVM2_member` and `linux_raid_member` for the exact linked library
configuration. No synthetic residual-absence provider was substituted.

## Defects found and corrected to get there

The submission path could not be exercised at all at the start of W3. Three
distinct causes were found, each at its earliest responsible boundary:

1. **`authorityPath` and `authorityDirectory()` disagreed under the seam.**
   `authorityPath` resolved a document name under the production
   `AuthorityRoot` while the maintenance boundary observed
   `authorityDirectory()`, so under an isolated authority the two could never
   name the same document and no submission was admissible. `authorityPath`
   now resolves through `authorityDirectory()`. In a production build
   `authorityDirectory()` *is* `AuthorityRoot`, so the resolved path is
   unchanged; only the seam build acquires a coherent pair.

2. **The worker unit never received the isolated authority root.** The control
   plane judged the invocation's document while the worker observed the
   production one and refused for a scope mismatch (observed refusal naming a
   real disk, `8:144`, that the production document covers). The
   test-seam-only forwarding block now forwards `IRONKEEPER_TEST_AUTHORITY_ROOT`
   alongside the fixture-authority and transport entries. A production build
   has no such block.

3. **Harness identity staleness.** The qualification seeding opens the fixture
   and re-registers the loop, so the identity captured before seeding
   (`8:144`-class mismatch) was not the identity submitted. The witness
   re-observes the loop identity after seeding.

The witness also asserted the wrong HTTP route (`/api/v1/receipts/<id>`) and
then the wrong shape: the surface publishes `/api/v1/jobs/<id>` whose terminal
projection carries a **derived** classification plus the receipt's report
members. It now compares what the surface actually serves.

## Acceptance A13 - the causal negative matrix (established)

Evidence: `w3-campaign11.log` and `w3-campaign13.log` (66 checks, 0 failed).
Each negative runs against the **matched passing baseline** of the same
campaign - the accepted positive submission - and mutates exactly one
prerequisite. Each one asserts four things rather than a generic error code:

1. the submission is refused before any worker is submitted;
2. the refusal names the **expected rejecting authority**;
3. no durable job was created;
4. the diagnostic transport received **no command** (journal `26 -> 26`).

| Negative | Expected rejecting authority (asserted) |
|---|---|
| operation outside the closed vocabulary | `is not in the closed operation vocabulary` |
| operation this build has no executor for | `is not implemented by this service` |
| subject that is not in the inventory | `no physical device matches` |
| submission with no maintenance authority | `the maintenance authority was not observed` |
| submission under an expired authority | `the maintenance authority expired` |
| authority that names another operation | `does not include sas_diagnostics` |
| authority that names another subject | `is not the selected device` |
| authority that names another registration | `was issued for the registration` |

The inventory negative now uses a subject no device can have (major 240 is
unused) **with an authority that covers it**, so the resolver is the only
authority that can refuse it. The previous selector produced a scope refusal
and therefore never exercised the resolver at all.

The duplicate-active witness establishes an actual live worker and an accepted
reservation (`job-...-0002 is accepted`) before the second submission, which is
refused with `a physical operation is already active`. The existence of
`worker.json` alone is not accepted as evidence.

## Acceptance A14 - restart conservation and resolver non-vacuity (established)

Evidence: `w3-campaign13.log`.

* the restarted control plane conserves the terminal disposition (`completed`,
  recovered from the published receipt);
* the terminal receipt is **unchanged** across the restart (same digest);
* the receipt is still retrievable after the restart;
* an identical request is **not** replayed into a second worker (`2 -> 2`),
  refused with `the request was already submitted as the job ...; a request
  identity launches one worker`.

Replay required a **product fix**, not a witness relaxation. The witness was
first corrected to replay under the exact authority bytes the positive
submission was admitted under, because the request identity covers
`authority_digest` and a rewritten window is a different request by contract.
That then exposed a real defect: `prepareSubmission` wrote the job artifacts
**before** consulting the request identity, so a refused duplicate left an
empty job directory (`w3-campaign10.log`: 50 checks, 1 failed, `2 -> 3`, with
`job-...-0001` present and no `job.json`). The identity decision and the
exclusive claim now precede every durable artefact, and a failed artifact
publication releases the claim. The same witness is green in
`w3-campaign13.log` (66 checks, 0 failed).

Resolver non-vacuity was demonstrated by experiment rather than asserted:
`w3-campaign12-omitted.log` is the same witness run against a temporarily
restored resolver omission (any name beginning `sas_diagnostics` resolved to
the diagnostic operation). It **fails** on
`an operation outside the closed vocabulary: refused by the expected authority`
- the refusal read `the maintenance authority covers sas_diagnostics, which does
not include ...` instead of the closed-vocabulary refusal. The omission was then
removed, the build rebuilt and the witness re-ran green (`w3-campaign13.log`,
`RUN_EXIT=0`). The accepted implementation is what stands in the tree: the
temporary omission is absent (`grep -c TEMPORARY-NON-VACUITY` = 0).

## Disposition

A12, A13 and A14 are established by execution for the test-seam build over the
invocation-owned fixture, with the production maintenance authority unchanged
throughout. No production artifact was built, staged or deployed in this step;
W4 (focused regressions, native aggregate suite, the single explicit-pathspec
commit and the exact Linux amd64 artifact) remains.
