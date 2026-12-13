# W4 — Persistent operational state

ACT-IRONKEEPER-M2-SERVICE-AND-VISUAL-ATTESTATION-01
Observed: 2026-12-13 on `root@192.168.50.201`, executable
`5164e1915637514c29f873333f286eeba77d57599977f0d0d020068cae459386`

State lives under `/var/lib/ironkeeper/jobs/<job-id>/`:

```
job.json            the durable record of the job
manifest.json       the frozen manifest handed to the worker
authority.json      the authority snapshot the job relies on
progress.json       the last bounded progress snapshot
terminal.json       the terminal receipt, once
terminal.json.claim the exclusive claim taken before the receipt is published
worker.json         the identity of the submitted worker
worker.stdout.log   worker output (bounded by the worker, not by this module)
worker.stderr.log
```

## 1. Every job carries its full binding

The record written for a real submission and read back by `job.list` names
its job identity, operator (`uid:0 pid:1` in the witness), device identity
(`8:144`, `naa.5000c50059ad07db`, `6XS362L10000B2399EB6`, `ST9900805SS`),
registration (`18`), capacity, operation, policy version, profile, the
maintenance authority (path, digest, operator, expiry), wake authorisation,
the service's source identity, the executable path and digest, and the
supervision identity (`service_pid`, `worker_pid`, `worker_start_ticks`,
`supervisor`).

`receipt_witness.nim` round-trips every one of those bindings through the
production `publishRecord`/`readRecord` pair and reports one `PASS` per
binding — twelve lines, all passing on the native host.

## 2. Progress is bounded and atomic, and it is the measured coverage

Publication is write-temp-then-rename (`publishAtomic`), so a reader sees the
previous complete snapshot or the new one, never half of either. The size is
bounded by `ProgressLimitBytes` (64 KiB): a snapshot larger than that is
**refused rather than truncated**, because a truncated progress document
would report coverage that was never published. Witness:

```
PASS  progress reflects the measured coverage        (bytes_read 4194304 of 8388608, 5000 bp)
PASS  oversized snapshot refused rather than truncated
```

## 3. The terminal receipt is immutable — and now genuinely exclusive

The receipt is written to a temporary file and renamed into place, so a
reader never sees a partial receipt; and it is published **once**.

The previous implementation tested `fileExists` before the rename. That is a
check-then-act: POSIX `rename` replaces its destination, so two publishers
that both passed the test would both "succeed" and the later one would
silently overwrite the earlier receipt. The claim file is now created with
`O_CREAT|O_EXCL`, so exactly one publisher reaches the rename and every other
publisher is told the receipt is claimed and immutable.

Witness, and its control — the same program against a copy of the tree whose
claim check was reversed (`if false and claimFd < 0`):

```
fixed tree                                reversed tree
PASS  first receipt published             (same)
PASS  second receipt refused              (same)
PASS  the first receipt still stands      (same)
PASS  a pre-existing claim blocks publication
                                          FAIL  a pre-existing claim blocks publication
WITNESS HELD: every durable-state property held
                                          WITNESS FAILED: 1 property
```

The fourth property is the one the old implementation could not have: it had
no claim at all, so a claim present without a receipt would have been
overwritten. That is the regression witness.

## 4. Restart classifies custody truthfully, and refuses conflicts

Two synthetic records were written by `custody_witness.py` into the real
registry, and the service was restarted between observations.

**A job whose worker is alive keeps its custody.** The witness started a
`sleep` process, read its kernel start ticks from `/proc/<pid>/stat` (after
the last `)`), and recorded it as the worker identity:

```
job_id: job-20260101T000000Z-9002
state:  accepted
state_reason: the worker is alive and has published no coverage yet
```

It was **not** abandoned, **not** resumed and **not** turned into a
completion. While that custody was held, a conflicting submission for the
same physical device was refused:

```
"the submission was refused"
"a physical operation is already active: this build permits one physical scan
 at a time, because concurrent maintenance authority over several devices has
 not been demonstrated to be safe (the job job-20260101T000000Z-9002 is accepted)"
```

**When the worker disappears, the same job becomes abandoned.** The sleeper
was killed and the service restarted:

```
job_id: job-20260101T000000Z-9002   state: abandoned
job_id: job-20260101T000000Z-9001   state: abandoned
```

Both synthetic jobs reached a terminal classification from evidence, and the
service started no worker of its own for either: every restart printed
"no operation is started by the service", and neither holds a receipt
(`terminal.published: false` with the missing file named).

## 5. What "not resumed" means concretely

Recovery never calls the submission path. It reads the record, asks the
kernel whether the named worker (pid **and** start ticks) still exists, and
writes a classification. There is no replay of a physical scan: an
interrupted physical scan is never restarted behind the operator's back, and
a device whose custody is unresolved cannot be re-claimed.

## 6. Bounds that keep the registry from growing without limit

A snapshot is one document replaced in place, not an append log, so a
ten-hour scan costs the same disk as a ten-second one. A record is read under
`JobRecordLimitBytes` (128 KiB) and a receipt under
`TerminalReceiptLimitBytes` (4 MiB); anything larger is refused rather than
truncated. Every read goes through the same strict reader the CLI uses, so a
document with duplicate keys or trailing content is rejected here too.

## 7. Defects found and corrected in this item

* **The terminal receipt was not exclusive.** `fileExists` followed by
  `rename` is a check-then-act, and `rename` overwrites: two publishers could
  both "succeed". The receipt is now published only by the holder of an
  `O_CREAT|O_EXCL` claim. Found by reading the module against its own doc
  comment, pinned by the claim property of the witness and its reversed-tree
  control above.
* **The documented progress bound was not the bound in force.** `readProgress`
  applied the 128 KiB record bound while the module documented 64 KiB for
  progress snapshots. It now reads under `ProgressLimitBytes`.
