# ACT-IRONKEEPER-M1-SAS-ACQUISITION-PROFILES-01

The acquisition of a SAS device is separated into **protocol-specific
profiles**: a core SMART acquisition and three individually bounded
extended observations, plus the SCSI capacity acquisition.

## What the ACT changed

The **coverage correction** of the same ACT is recorded in
`coverage-correction.md`. It corrects the coverage of the extended
scopes, the wire format of the defect scope, the authority of the
unsupported capability, the provenance of the observations and the
extraction of the non-medium error count. The acquisition-profile
architecture itself is unchanged.

* `smartctl -x --json=o` is no longer the acquisition of a SAS or a SCSI
  device. The core profile is `smartctl -a --json=ov`, and the extended
  observations are `smartctl -i -l background`, `-l sasphy` and
  `-l defects`, each with `--json=ov`.
* Every scope produces an independent **scope record** that carries the
  requested scope, the actual invocation, the process outcome, the exit
  status, the observation coverage, the attribution, the completeness,
  the findings and the raw evidence references. The records are
  published in the `acquisition_groups` member of the observation
  document.
* The evidence of a scope belongs to that scope: the core evidence is
  never overwritten by the extended output.
* The **non-medium error count** is recovered from the preserved
  original textual output of the tool, because the supported upstream
  versions do not publish it in the structured part of their document.
* The CLI gained the explicit `--smart-extended` option, which requires
  `--smart`.

## What the ACT preserved

* The identity, the attribution and the continuation authority.
* The exit-bit classification of `smartctl`, including the health-only
  semantics.
* The exact numeric representations and the original textual output.
* The behaviour of ATA and NVMe devices: they keep the `-x --json=o`
  acquisition that they always had.
* The strict ingestion, the strict contracts and the runtime validation.

## The documents

| Document | Content |
|---|---|
| `entry-identity.md` | the entry and the implementation subject |
| `acquisition-profiles.md` | the profiles, the scope record and the CLI contract |
| `coverage-correction.md` | the coverage correction of the scopes, the pending defect wire format, the unsupported-capability authority and the scope provenance |
| `non-medium-normalization.md` | the recovery of the non-medium error count |
| `regression-witnesses.md` | the witnesses of the required scenarios |
| `non-vacuity.md` | the demonstration that the witnesses are not vacuous |
| `contract-compatibility.md` | the extension of the observation contract |
| `operator-handoff.md` | the qualified artefact and the runbook |
| `native-ci.md` | the native CI runs of the subject |
| `exit-receipt.yaml` | the exit receipt of the ACT |

The decision is recorded in
[ADR-0014](../../../docs/adr/0014-protocol-specific-acquisition-profiles.md).
