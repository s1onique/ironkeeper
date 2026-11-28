# ADR-0014 — protocol-specific acquisition profiles

* Status: accepted
* Date: 2026-11-29
* Decides: the granularity of the SMART acquisition and the shape of the
  scope record that the observation document carries.

## Context

The M1 acquisition asked for the **whole** extended output of the device
in one command:

```bash
smartctl -x --json=o DEVICE
```

On the live SAS host this command failed with the exit status 4 on two
of the eight devices, while the basic SMART acquisition of the same
devices succeeded and reported a healthy device with zero grown
defects. The exit status 4 reports that a **device command failed**; it
does not say which command failed, and it does not establish that the
device lacks a capability.

A monolithic command therefore couples three different things: the
mandatory observations of a device, the optional extended observations,
and the coverage of the whole operation. When one optional log page
fails, the whole acquisition is reported as incomplete, and the
mandatory observations of a healthy device are lost with it.

The upstream behaviour was qualified against the pinned
`smartmontools` sources: `-a` enables the device information, the health
status, the error counter log and the self-test log, while the extended
log pages are enabled by their own `-l` options. The supported upstream
versions print the non-medium error count in their textual output and
do not publish it in the structured part of their document.

## Decision

### 1. The acquisition is performed in profiles

A profile is a small, closed set of individually bounded commands. For a
SAS or a SCSI device:

| Profile | Command | Purpose |
|---|---|---|
| core | `smartctl -a --json=ov DEVICE` | the mandatory observations |
| background | `smartctl -i -l background --json=ov DEVICE` | the background scan results |
| sasphy | `smartctl -i -l sasphy --json=ov DEVICE` | the SAS PHY counters |
| defects | `smartctl -i -l defects --json=ov DEVICE` | the defect lists |

An ATA or an NVMe device keeps the `-x --json=o` form that it always
had: the behaviour of those protocols is not changed by this decision.

The whole extended output is never requested in one command, and a
counter-reset variant is never invoked. There is no general command
plugin framework, and no way to pass an arbitrary argument to the tool.

### 2. The profile is the unit of authority

Every profile produces an independent **scope record** that preserves
the requested scope, the actual invocation, the process outcome, the
exit status, the observation coverage, the attribution, the
completeness, the findings and the raw evidence references.

The rules are:

* a scope that was not requested is `not_requested`, and an operation
  that was not requested is never a failed operation;
* a successful core acquisition stays complete when an independent
  optional acquisition fails;
* a failed extended scope stays explicitly partial;
* the completeness of the collection is derived from the scopes that
  were actually requested;
* `unsupported` requires positive evidence of an unsupported
  capability, and an exit status alone is never such an evidence;
* the existing exit-bit classification is unchanged, and a health-only
  status keeps its meaning;
* no successful acquisition erases an earlier failure, and no failing
  acquisition contributes a fabricated measurement.

### 3. The evidence of a scope belongs to the scope

Every scope owns its artefacts, so that the evidence of one scope never
overwrites the evidence of another scope. The identity of the device is
reconciled around every invocation, and the existing continuation
restrictions are unchanged.

### 4. The non-medium error count comes from the original textual output

The supported upstream versions do not publish the count in the
structured part of their document. The count is recovered from the
preserved original textual output with a narrowly scoped extraction:
only the exact label is recognised, only a nonnegative decimal literal
is accepted, nothing is ever guessed, two occurrences that disagree are
a conflict, and an absent count is unavailable and never a zero.

## The contract extension and its compatibility implication

The observation contract gains an **optional** `acquisition_groups`
member that carries the scope records.

The compatibility implication is explicit: the version 1 contract
forbids unknown properties, so a document that carries
`acquisition_groups` is **rejected** by a consumer that validates it
against the *previous* copy of the version 1 schema. The property is
optional, so a document that does not carry it remains valid against
both copies.

The schema and the binary are versioned together in this repository, so
a consumer that validates the documents of this build must use the
schema copy of the same build. The alternative - a new schema version
directory - was not chosen because the extension is additive, the
document remains a version 1 document, and the observation contract of
M1 is still the contract of the milestone.

## Consequences

* The mandatory observations of a healthy SAS device survive a failing
  extended log page.
* The operator can see, per scope, what was requested, what was run and
  what was obtained.
* The classification of a partial extended acquisition is explicit and
  is never a fabricated success.
* The evidence bundle carries one artefact set per scope.
* The non-medium error count of the operator's fleet becomes observable
  again, with an explicit provenance.

## Alternatives that were rejected

* **Keep the monolithic command and decode the exit status more
  cleverly.** The exit status does not name the failing command, and a
  blanket suppression of the status would hide a genuine failure.
* **Run `smartctl -x` for every extended observation.** That is the
  monolithic command again, with its coupling.
* **A general command plugin framework.** It would widen the set of
  executed programs without a bound, and it is not needed for a closed
  set of three extended logs.
* **Ignore the extended observations entirely.** The extended logs are
  exactly the observations that the fleet qualification needs.
