# W2 blocker — fixture admission cannot establish residual ownership

## Exact first unestablished boundary

C07 (`Actual socket-to-worker execution succeeds`) is not established.

The real socket submission, durable submission, pinned executable, systemd
worker, custody and durable receipt all succeeded. Job
`job-20261214T015243Z-0001` was accepted over the Unix socket, supervised by
`ironkeeper-job-20261214T015243Z-0001.service`, and published a terminal
receipt. But the receipt is a refusal, not the positive execution:

```text
execution.state = refused
admission_refused = true
questions_asked = 0
command_evidence = []
fixture journal = absent
```

The admission reason is the post-acquisition ownership revalidation:

> the revalidated collection leaves the mandatory ownership evidence
> incomplete: 0 missing provider(s), 3 unresolved provider(s) and 0
> contradictory provider(s); the revalidated collection leaves the
> prerequisites of an intrusive operation uncovered, so the operation has no
> residual-ownership evidence to act on

The three unresolved providers are:

- `zfs_residual_label` — `unsupported` by the qualified libblkid 2.41.5
  detector set;
- `lvm_residual` — `unsupported` because the set contains no `LVM2_member`
  detector;
- `md_residual` — `unsupported` because the set contains no
  `linux_raid_member` detector.

The fixture identity authority establishes the loop subject and registration.
It does not establish residual metadata. The metadata probe correctly reports
that the linked library has no detector for those formats, and the guard
correctly refuses to treat an unqualified library as evidence of absence.

## Why this was not bypassed

`sas_diagnostics` is a read-only operation, but the incumbent policy places it
in `requiresResidualObligations`, and the guard requires that set from the
post-acquisition boundary. Removing the requirement, or publishing a
test-only residual absence from the fixture, would weaken a mandatory
admission gate. The task explicitly requires that the fixture identity
authority and synthetic transport be established without routing around the
resolver, supervisor, publisher or admission rules, and the engineering rules
forbid reporting PASS without sufficient evidence.

The guard correction that admits `opSasDiagnostics` was retained: it moved the
witness from the operation-identity refusal to the real ownership boundary.
It did not bypass ownership, identity, authority or submission.

## What would unblock

One of the following must be decided and authorised explicitly:

1. A qualified residual-detector set (or an additional qualified detector)
   that can establish the three residual labels for the fixture; or
2. An authorised test-build fixture residual-ownership seam, compiled out of
   production, bound to the exact fixture subject and registration, and
   preserving the distinction between a published fixture observation and an
   observed host; or
3. An explicit policy decision that read-only `sas_diagnostics` does not rest
   on the intrusive residual-obligation set. That is a safety decision, not a
   test fix, and was not taken unilaterally.

Until one of those is authorised, W2 remains unresolved and no new
commissioning-ready production build may be produced.

## Achieved and preserved

- Positive path reached: accepted RPC submission, durable submission/manifest,
  correct operation and policy identity, independently supervised systemd
  worker, exact pinned executable and invocation identity, worker custody, and
  durable terminal receipt.
- No physical device command; the only fixture was an invocation-owned loop
  under `/var/lib/ironkeeper-fixture/irk-w2-cont-fixture.img`.
- The predecessor-owned `/dev/loop4` and `campaign.img` were not touched.
- The incumbent maintenance authority was restored byte for byte
  (`868c96cb...`).
- Evidence: `w2-operational-attempt.log`, `w2-residual-refusal.log`,
  `w2-working-diff-stat.log`.
