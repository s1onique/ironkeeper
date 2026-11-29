# The sanitised acceptance facts of milestone M1

The operator accepted M1 with the disposition `M1_ACCEPTED`.

| Acceptance property | Result |
|---|---|
| Native amd64 CI | PASS |
| Native arm64 CI | PASS |
| Validator qualification | PASS |
| Secret scan | PASS |
| Passive SAS discovery | 8 devices |
| Selected SAS candidates | 5/5 |
| Complete core SMART acquisitions | 5/5 |
| Complete READ CAPACITY acquisitions | 5/5 |
| Extended inspections | 2 |
| Independently checked raw comparisons | 144 |
| Inspection-level schema validation | 7/7 |
| Evidence integrity | 7/7 |
| Partial extended defect scopes | correctly preserved |
| Operator verdict | `CORE_VERIFIED_EXTENDED_CLASSIFIED` |

All five candidate devices reported a passed SMART health, zero grown
defects, zero uncorrected read/write/verify errors, a matching capacity,
SCSI type 0 protection and 512-byte logical blocks.

These are **observation-layer** acceptance results. They are not disk
admission decisions, and this milestone does not change them.

The unresolved items that M1 carried are carried forward unchanged:

* public-history hardware-identifier privacy disposition;
* pending-defect telemetry unavailable on two tested SAS devices;
* deferred descriptor lifecycle issues (two of which are repaired in this
  milestone, see `open-findings.md`);
* all-zero persistent identifier rejection (repaired in this milestone);
* exact nonnegative counter semantics (IRK-08);
* unresolved-process custody (IRK-06);
* PCRE1 runtime portability (IRK-10).

No serial number, WWN, SAS address, private IP address or raw telemetry of
the operator's host appears in this repository.
