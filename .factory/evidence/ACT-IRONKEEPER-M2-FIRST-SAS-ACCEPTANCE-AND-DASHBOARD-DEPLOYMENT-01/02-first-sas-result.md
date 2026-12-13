# 02 — first physical SAS evidence assessment (W1): DEFERRED, operation running

**Status: not executed in this work item, because the operation has not
terminated.** No terminal receipt exists
(`/var/lib/ironkeeper/jobs/job-20261213T153619Z-0001/terminal.json` is
absent at every observation of this ACT, and `attestation.report` refuses
with error `1002`). A running operation does not satisfy terminal
acceptance, and an incomplete observation must not be promoted to a media
verdict.

Nothing below is an assessment. It is the recorded reason the assessment
cannot yet be made, plus the exact inputs a successor will read.

## Observed state at the handoff

| Quantity | Observation (`2026-12-13T16:34:30Z`) |
|---|---|
| Worker unit | `ironkeeper-job-20261213T153619Z-0001.service`, `active (running)`, InvocationID `d7e1db4e91b0458498a12d1a3b0615c6`, MainPID `64546` |
| Coverage | `505376931840` of `900185481216` bytes (`5600` basis points) |
| Measured rate | `145039539` B/s |
| Elapsed / remaining (worker estimate) | `3484` s / `2722` s |
| Read errors | not published during the run (`read_errors` empty; `admission_state = decided_by_the_worker`) |
| Temperature | not published during the run (`temperature_status = observed_periodically_in_receipt`) |
| Terminal receipt | not published |
| Maintenance authority | valid to `2026-12-13T23:36:03Z`, digest `868c96cb…09781` |

## What W1 must read when the worker terminates

1. `attestation.report` for `job-20261213T153619Z-0001` — the immutable
   terminal receipt, which is the only admissible source for coverage,
   read-error count, reader outcome, execution disposition, the
   `sas-used-v1` verdict and the baseline/final SMART pair.
2. `checkpoint.json` — the terminal checkpoint, for the identity binding
   and the terminal coverage comparison against the receipt.
3. The per-job `attestation-job-20261213T153619Z-0001-8:144/` directory for
   the observations the worker published.
4. `job.json` / `terminal.json` for the execution disposition, which is
   derived from the receipt and not from the exit code.

## Expected limitations the successor must respect

* The worker executing this first campaign **predates** the
  `publication_digest` receipt field. Its absence is expected, must not be
  manufactured retrospectively, and its checkpoint-publication
  acknowledgement must be preserved as published. The exact-publication
  binding limitation is a property of this worker, not a defect of the
  receipt.
* Mean throughput must be computed from the receipt's authoritative
  timestamps and byte counts, not from the live `bytes_per_second`
  estimates quoted above.
* Thermal safety must be argued from the receipt's own temperature
  observations against the authorised 60 °C limit — never from the fact
  that the scan reached its end.
* Counter resets must not be reported as zero deltas, gauge values must
  not be treated as cumulative counters, and unknown/unsupported/malformed
  observations must stay distinguishable.
