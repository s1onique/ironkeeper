# W4 — Conservation gaps closed: fixture lifecycle, witnesses, crash boundary

Evidence: `w4-campaign-final.out` (the accepted operational campaign, 77 checks,
0 failed), `/root/irk-f1/w4-campaign2.out` on the host, and the unit suites.

## W4.1 — Fixture lifecycle (F09)

The harness has **two** identity procedures, and they are not the same
operation:

| Procedure | What it does | Call sites |
|---|---|---|
| `loop_identity()` (line 104) | **registers** a new attachment with `losetup --find --show`, then verifies the backing file really is this invocation's image | once, line 368 |
| `observe_identity(device)` (line 129) | **re-reads** the key and disk sequence of the attachment already in place; registers nothing | once, line 410 |

So each invocation creates **exactly one** attachment. The comment on
`observe_identity` states the reason: "two attachments to one backing file are
two live registrations and one of them would be settled only by a wildcard this
harness must not run."

The historical triple attachment recorded in W0 (`loop5`, `loop6`, `loop7` all
backed by `/root/irk-w2/fixture.img`) is a residue of that earlier defect, run
before the second call site was changed; it is invocation-owned and is settled
by identity at W6, not by a wildcard.

### Cleanup protection, and its ordering

Before the first resource mutation the harness sets `LOOP` and `SERVICE` to
`None` and enters a `try:` — with the exclusive creation of the invocation root,
the image and the registration *inside* it. The `finally`:

* stops the service only if this invocation started one;
* re-establishes the production authority digest as the last observation;
* detaches the loop **only if it is still backed by this invocation's image**
  (`detach_owned_loop` refuses otherwise, printing `REFUSED detaching …`);
* never recursively deletes the invocation root — it is retained as evidence.

The qualifier's **exit status** is checked, not the existence of its output
record (`check("the native qualifier exited successfully", seeded.returncode == 0, …)`),
followed by a separate check that the record exists.

### Observed lifecycle

```text
run 1 (qualifier binary absent -> exception in the seeding path)
  invocation_attachments_remaining=0     <- the exception path settled the loop
run 2 (campaign passes)
  === loop attachments BEFORE ===  0
  campaign_exit=0
  invocation_attachments_remaining=0     <- settled, and the root retained
```

The aborted run is the important one: an exception between registration and
completion left **no** attachment behind, because the `finally` ran.

## W4.2 — Strengthened operational witnesses (F10, F11)

All of the following are PASS lines from `w4-campaign-final.out`:

| Requirement | Observed |
|---|---|
| duplicate-active proves the first worker is alive, with the matching InvocationID, holding the reservation | `the first worker's unit is active under the recorded InvocationID :: state=active invocation=7bd5380fb5ac437ca0c04216fec17863 pid=599050`; `the active operation still holds its request reservation :: …/requests/b5280687….json` |
| duplicate refusal asserts the exact active-operation authority | `the duplicate is refused by the active-operation authority :: a physical operation is already active: this build permits one physical scan at a time, because concurrent maintenance authority over several devices has not been demonstrated to be safe (the job job-20261214T071655Z-0002 is accepted)` |
| restart requires the exact terminal state `completed` | `the restarted control plane conserves the exact terminal state :: {"job_id": "job-20261214T071650Z-0001", "state": "completed", …}` |
| retrieval after restart equals the preserved receipt | `the receipt retrieved after the restart equals the preserved receipt` |
| replay leaves journal, registry, worker identities and roster unchanged | `the replay wrote no command to the fixture transport journal :: 26 -> 26`; `the replay left the jobs registry unchanged :: 2 -> 2`; `the replay left every worker identity unchanged`; `the replay left the invocation roster unchanged :: ['1f3e18533fe44d72b608796647c2ae7f', '7bd5380fb5ac437ca0c04216fec17863']` |
| unknown subject is absent from sysfs **and** inventory before use | `the unknown subject is absent from sysfs before it is used :: /sys/dev/block/240:0`; `the unknown subject is absent from the inventory before it is used :: 7:10,7:4,259:1,…` (240:0 not present) |
| wrong-authority-subject control uses another synthetic identity, never the physical disk key | `the maintenance authority covers the device 241:0, which is not the selected device 7:10` |
| no surface-reader entry, with the dispatch witness retained | `no surface-scan checkpoint was published for the diagnostic`; `no surface-reader evidence reached the job, though the diagnostic executor did :: authority.json,custody.json,job.json,manifest.json,submission.json,terminal.json,terminal.json.claim,worker.json` |

The last pair is what the ACT asks for: the absence is paired with the positive
fact that the diagnostic executor *did* run (the journal was non-empty), so the
absence is an observation about the dispatch, not about an idle job.

## W4.3 — The request-claim crash boundary (F12)

The duplicate-directory correction moved the persistence order to: **claim the
request identity → publish the job record → submit the worker**. That order is
what makes the crash window decidable, and the five cases the ACT names are
exercised by `witnessOrphanedClaimReclaim` in
`tests/unit/service_durability_tests.nim` over the real claim/record primitives
(`claimRequest`, `publishRecord`, `requestOwner`, `claimIsOrphaned`,
`reclaimOrphanedClaim`), not over a reimplementation:

| # | Case | Witness assertion |
|---|---|---|
| 1 | claim published before job artifacts | `the request claim is published before the job record`; `no job record exists for the orphaned claim` |
| 2 | control-plane interruption immediately after the claim | `the crash-window claim names the reserved job` (the claim names the job identity that was reserved) |
| 3 | partial artifact-publication failure | the claim exists and the record does not → `a claim whose job published no record is orphaned (reclaimable)` |
| 4 | retry after an established failure that submitted no worker | `the orphaned claim is reclaimed by the production action`; `the reclaimed request can be re-claimed`; `the reclaimed request names the same job` |
| 5 | unresolved submission where worker launch cannot be excluded | record present, worker unacknowledged → `an unresolved submission is established, never orphaned`; `an unresolved submission is never replayed by a duplicate` |

The two directions are both pinned: a claim with **no** record is reclaimed, so
the identical request is never refused forever (a permanent strand); a claim
whose job **did** publish a record is never reclaimed and still refuses an
identical duplicate, so no unauthorised duplicate execution is possible.

The operational campaign confirms the same boundary end to end:
`an identical request is not replayed into a second worker :: 2 -> 2` with the
answer `the request was already submitted as the job
job-20261214T071650Z-0001; a request identity launches one worker`.

### Non-vacuity

`claimIsOrphaned`'s discriminator (the existence of the record file) was
temporarily replaced with a constant `false`, so no orphaned claim could ever be
recognised:

```text
FAIL service-durability (3 of 209 checks failed)
  - T: expected a claim whose job published no record is orphaned (reclaimable)
  - T: expected the orphaned claim is reclaimed by the production action
  - T: expected the reclaimed request can be re-claimed
FAIL unit-suites (1 suite(s) failed)
```

The accepted implementation was restored from a byte-identical copy and the
suite returned to `ok service-durability (209 checks, 5093 ms)`. The three
failing checks are exactly the "is a valid request stranded?" direction, which is
the defect the correction exists to prevent.

No defect was reproduced in W4, so no production code was changed for it: the
existing ordering and the existing helper already satisfy the invariant, and the
witnesses now pin it in both directions.

## W4 disposition

Established: one registration per invocation with re-observation rather than a
second attachment; cleanup protection installed before the first mutation that
demonstrably settles the attachment on the exception path; the qualifier's exit
status checked; all eight strengthened operational assertions observed to pass in
a real campaign; and the claim/record crash boundary pinned in both directions
with a reversal that fails the stranding witnesses. The production ownership
guard and the systemd hardening were not weakened.
