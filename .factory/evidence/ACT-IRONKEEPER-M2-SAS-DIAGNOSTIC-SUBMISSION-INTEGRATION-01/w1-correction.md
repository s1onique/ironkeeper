# W1 — receipt-composition crash: cause, correction and witness

## Exact failure

The failure was reproduced on native Linux with a test-seam worker built from
the predecessor source, an invocation-owned loop fixture, and the frozen job
shape of `job-20261214T011848Z-0001`.

Observed chain:

```text
runWorker
  -> runDiagnosticDispatch
  -> diagnosticReceipt        (diagnostic_receipt.nim:129)
  -> identityOf
  -> SIGSEGV: Illegal storage access. (Attempt to read from nil?)
```

The reverted predecessor executable
`32c13145036badb87ddfd9b34b04f6c673dd7a95a22bf518e13a6a65c7b03916`
reproduces it; the corrected clean build publishes a durable refusal receipt
instead.

## Causal operand and branch

The invalid operand was the `operation` string field of the
`DiagnosticReceiptIdentity` held in the dispatch closure environment. The
branch was:

1. `runDiagnosticDispatch` created the identity and a nested `proc refuse`.
2. The nested refusal procedure captured `identity`, so the compiler hoisted
   the identity into a closure environment (`:colonenv_1.identity0`).
3. Later in the same dispatch, the `cancelled` and `clock` nested closures were
   created; the generated C emitted `eqwasMoved(&:colonenv_1)`, moving and
   zeroing the environment.
4. `diagnosticReceipt` then called `identityOf` with the zeroed environment;
   `identityOf` read `identity.operation`, a nil string, and dereferenced it.

Device identity had been resolved sufficiently to construct the guard context,
but the maintenance admission refused the operation, so no diagnostic command
was issued. The worker had custody but the receipt publisher never ran.

The receipt constructor itself is total over its defined fields: the probe
with a default identity and with an empty identity completed. The defect was
the closure-environment lifetime, not a missing receipt state.

## Correction

`src/ironkeeper/service/worker.nim`:

- Added top-level `refuseDiagnostic(stateDirectory, jobId, identity, reason)`.
- Removed the nested `proc refuse` that captured `identity`.
- Replaced every refusal call site with an explicit `identity` argument.

The dispatch now owns the identity in its own frame. There is no nil
suppression, no substitution of requested identity for observed identity, and
no second disposition classifier: `classifyReceipt` remains the authority.

`tests/unit/service_diagnostic_tests.nim` adds the missing-observed-identity
case: the requested operation and job remain named, the observed subject,
registration and campaign are omitted, and an empty report is not reported as
a successful completion.

## Focused regression and non-vacuity

`tests/operational/w1_receipt_crash.sh` drives the real `service-worker`
dispatch over an invocation-owned loop fixture. It writes no maintenance
authority. Admission refuses the loop fixture, which keeps the witness away
from a physical device while still exercising the receipt path.

Clean corrected test-seam build:

```text
worker_rc=3
service-worker: the admission authority refused the diagnostic operation; no command was issued and this is not an observation of the medium
PASS: the production receipt constructor published a truthful receipt
```

Reverted predecessor build:

```text
worker_rc=139
worker.nim(991)          runWorker
worker.nim(859)          runDiagnosticDispatch
diagnostic_receipt.nim(129) diagnosticReceipt
diagnostic_receipt.nim   identityOf
SIGSEGV: Illegal storage access. (Attempt to read from nil?)
FAIL: no terminal receipt was published
```

The witness therefore fails without the correction and passes with it.

## Focused unit result

`tests/unit/service_diagnostic_tests.nim` (test-seam build):

```text
ok   service-diagnostic/plan (7 checks)
ok   service-diagnostic/guard (16 checks)
ok   service-diagnostic/boundary (11 checks)
ok   service-diagnostic/executor (7 checks)
ok   service-diagnostic/composition (29 checks)
ok   service-diagnostic/lifecycle (43 checks)
ok   service-diagnostic/capability (16 checks)
ok   service-diagnostic/receipt (18 checks)
skip service-diagnostic/dispatch (worker custody requires /proc)
```

The focused lifecycle group covers established identity with a populated
report, admission refusal before report creation, partial evidence,
cancellation/interruption, and the completed roster. The newly added case
covers missing observed identity and a missing report.

## Scope

No change was made to `diagnostic_receipt.nim`, `diagnostic_executor.nim`,
`sas-used-v1`, systemd hardening, protocol decoding, or the operation
resolver. No physical device was opened. The maintenance authority document
was not rewritten by this witness; its digest before and after the run was
`868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781`.
