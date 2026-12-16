# C2 - W5 / F17, F18 and F19: verification integrity

## Positive live RPC retrieval - NOT_EXECUTED

The only RPC work in this session was read-only and directed at *production*:
`system.status`, `inventory.list` and `job.list`, plus (against a scratch
instance) nothing at all through the control socket. `attestation.report` was
never exercised with a valid job on either historical identity, so C1-AC47's
narrowing stands: refusal was established historically, successful positive
retrieval was not, and it still is not.

No operation-starting method was sent at any point.

## Witness runner integrity - NOT_CORRECTED

The predecessor runner still admits `passed: 0 failed: 0` and an incomplete
population (`grep -q "^passed: "` plus `grep -q "failed: 0$"`). WR01-WR12 were
not implemented and the output-independent expected manifest was not written.
The witnesses in this ACT therefore print a summary in the same permissive form,
and their PASS counts are reported with that limitation stated rather than
being treated as a contract.

## Non-vacuity - PARTIAL

One causally discriminating control was executed, for W2: reversing the
out-of-range page guard made exactly PG04/PG04b fail and nothing else, and the
implementation was restored byte-for-byte (see 03).

The NV-S01/S02, NV-D01-D03, NV-C01, NV-F01, NV-R01, NV-N01, NV-I01 and NV-B01
population was NOT executed, and the predecessor NV04/NV05/NV11 identifier
mapping was not reconciled. C1-AC33 therefore remains withdrawn.
