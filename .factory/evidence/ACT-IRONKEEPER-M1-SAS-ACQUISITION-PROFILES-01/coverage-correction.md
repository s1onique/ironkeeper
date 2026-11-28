# The coverage correction of the acquisition profiles

The acquisition-profile architecture is accepted. This correction does not
redesign it: it corrects the **coverage** of the scopes, the **wire
format** of the defect scope, the **authority** of the unsupported
capability and the **provenance** of the observations.

## W1 — the requested observation coverage

The coverage of an extended scope was derived from the length of the
normalised observation sequence. A scope that produced an *unavailable*,
an *invalid* or a *conflicting* observation of its quantity therefore
claimed a complete coverage. The three counterexamples of the
assignment are now reproduced against the **compiled CLI**:

| Counterexample | Fixture | Result |
|---|---|---|
| the background invocation exits 0 and carries no background scan result | `sdc` | the scope is `partial` |
| the defect invocation exits 0 and carries no pending defect count | `sdc` | the scope is `partial` |
| the SAS PHY invocation returns a PHY object without usable counters | `sdc` | the scope is `partial` |

The coverage is now decided by a **scope-specific predicate** in
`src/ironkeeper/storage/smartcollect.nim`:

| Scope | Mandatory observation | Satisfied when |
|---|---|---|
| `extended_background` | `scsi.background_scans_performed` | the observation is observed or derived |
| `extended_sasphy` | `sas.phy_counters` | at least one PHY counter is observed or derived |
| `extended_defects` | `scsi.pending_defect_count` | the observation is observed or derived |

A PHY object that carries the identity of a PHY but none of its counters
does not satisfy the coverage: the identity of a PHY is not a counter.

The **core** mandatory observation set is unchanged and is now documented
exactly: the device-reported health (`device_reported_health` for an ATA
or a SCSI device, `nvme.critical_warning` for an NVMe namespace) and
nothing else. Every other quantity of the core acquisition is optional
or capability-dependent, and a complete acquisition therefore does **not**
guarantee its availability. The observation names are documented in
`docs/architecture/storage-observation.md`.

## W2 — the pending defect wire format

The defect scope reads the **SCSI pending defect log**, not the grown
defect list. The upstream representation is the member
`scsi_pending_defects`, with the member `count` and the member `table`:

```json
{"scsi_pending_defects": {"count": 1,
  "table": [{"lba": 123456, "accum_power_on_hours": 30000}]}}
```

The count is normalised as the distinct exact nonnegative observation
`scsi.pending_defect_count`. The **grown** defect count stays in the core
SMART acquisition as `scsi.grown_defect_count`, and the defect scope
reports it as well: the two counts are distinct quantities, and neither
of them substitutes for the other. The table itself is preserved in the
raw evidence of the scope
(`smartctl.extended.defects.stdout`); the detailed normalisation of the
individual records is deferred.

The count is never fabricated: it is never the length of the table, and
it is never the grown defect count. A missing count is `unavailable`, a
count that cannot be interpreted is `invalid`, a negative count is
`invalid`, and two representations of it that disagree are `conflicting`.

The synthetic fixtures were corrected to the upstream wire format.

## W3 — the authority of an unsupported capability

The sticky-failure invariant is preserved. An unsupported capability is
reported **last**, so that it never overwrites a failed capture, an
unresolved execution, a refused attribution, a contradictory observation
or a failed execution.

The positive evidence is an **exact recognized line** of the preserved
original textual output of the tool. A substring of the serialised JSON
document is never such an evidence, and neither is an exit status.

| Witness | Result |
|---|---|
| a genuine unsupported marker with a reliable execution | `unsupported` |
| an unsupported marker beside a failed capture | `partial` |
| an unsupported marker beside a contradictory identity | `partial` |
| similar but nonmatching text | `partial` |
| the exit status 4 without positive capability evidence | `partial` |

## W4 — the scope provenance and the option semantics

Every normalised observation that an active backend produced carries the
**scope** that produced it. The provenance is part of the observation:
the repeated exit-bit observations of the four scopes are told apart by
it. The contract gained the optional `scope` member of an observation.

`--smart-extended` is refused on a device that is neither a SAS nor a
SCSI device, **before** any backend invocation. The refusal is an
invalid invocation, and the ordinary core behaviour of the ATA and the
NVMe devices is preserved.

The exit status of a scope that was **not** invoked is **absent**. It is
never rendered as an observed zero, and the contract no longer requires
it.

The required sequence witness is a fixture device (`sdt`) whose core
acquisition succeeds, whose first extended scope fails with the status
that reports a failed command and whose next extended scope succeeds.
The three process statuses (0, 4, 0) and the provenance of the
observations of every scope are preserved.

## W5 — the non-medium error extraction

Two counterexamples are corrected:

1. a valid textual count followed by an **empty** malformed occurrence
   does not produce a successful observed value any more. The
   malformation is recorded by an **explicit flag**
   (`NonMediumCount.malformed`), and never by an empty value;
2. a valid **structured** count does not hide a contradictory or a
   malformed textual count any more. The structured value is used only
   when the textual source agrees with it, is absent, or is absent
   altogether.

The missing-versus-zero semantics and the exact nonnegative arithmetic
are unchanged.

## The witnesses

| Suite | File | Checks |
|---|---|---|
| unit | `tests/unit/storage_coverage_tests.nim` | 39 |
| compiled CLI | `tests/integration/storage_profiles_tests.nim` | 101 |

The compiled-CLI witnesses exercise the **actual evidence export**: the
scope state, the observation status and provenance, the overall
completeness, the exit status of the process, the consistency of the
manifest, and the contents and the digests of the scope-owned artefacts.

## The native CI run of the correction

| Identity | Value |
|---|---|
| Implementation head | `50643ccfd5890dce2e7c6ebf85d72b2ce61365a1` |
| Run | `46202385534` |
| Conclusion | `success` (all four jobs) |

The job `build and test (amd64)` succeeded on the native runner
`ubuntu-24.04` and the job `build and test (arm64)` succeeded on the
native runner `ubuntu-24.04-arm`. No emulation is used. The job
`validator qualification` and the job `secret scan` succeeded as well.

The **production amd64** executable of that run has the SHA-256 digest
`1c00bd4e7393b311824b99ef93a83f1d946a9502c637c0d2f0db39fd9caf5891`. The
operator verifies it against the `executable-identity.txt` of the
downloaded artefact before the first invocation. A digest is an integrity
check over the published bytes; it is not a proof of provenance.

The local repository gates were green against the same subject:

```text
gate: PASS schema-drift
gate: PASS build-test
gate: PASS storage-non-vacuity
RESULT: PASS — every injected fault was detected by the production gate
gate: PASS independent-check
gate: PASS secret-scan: no findings
```
