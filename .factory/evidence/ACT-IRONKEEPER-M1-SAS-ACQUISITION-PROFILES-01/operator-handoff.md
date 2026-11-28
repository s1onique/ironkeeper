# The operator handoff

## The qualified artefact

The CI publishes the production artefact as `build-evidence-<architecture>`
together with `executable-identity.txt`, which records the SHA-256 digest
of the binary. The digest of the subject of this ACT is recorded in
`exit-receipt.yaml` and in `native-ci.md`.

The artefact must be verified **before** it is run:

```sh
sha256sum build/ironkeeper
# Compare with the digest in executable-identity.txt.
```

## The runbook

The live runbook is
[LAB-IRK-SAS-INVENTORY-01](../../../docs/labs/LAB-IRK-SAS-INVENTORY-01.md).
It was updated for this ACT:

1. **Stage B** — the core SMART and the capacity acceptance. The core
   acquisition is `smartctl -a --json=ov`, and the cross-check table
   names the command that produces every quantity.
2. **Stage B2** — the optional extended observations, with
   `--smart-extended`. The stage checks the scope records of the
   document: the core scope is complete, each extended scope is
   complete, explicitly partial, or explicitly unsupported with
   positive evidence, and the scopes that were not requested are
   `not_requested`.
3. **The partial classification** — a scope that is `partial` is an
   explicit classification of the acquisition, not a failure of the
   device: the core observations of the same device remain in the
   document and remain `observed`.
4. **The independent validation** — every public document of the run is
   validated with `check-jsonschema` against the schema copy of the
   qualified build.

## What the operator repeats

Only the affected live observations:

* the core SMART and capacity acceptance of the selected device;
* the optional extended observations of the selected device;
* the inspection of the remaining selected devices.

The historical M1 observations are **not** repeated.

## What the operator must not do

* No self-test may be started, aborted or modified.
* No surface read may be initiated.
* No disk may be qualified, admitted, retired or erased.
* No PHY counter may be reset.
* No Proxmox configuration may be changed.
* No `smartctl` argument may be added by hand: the extended
  observations are requested with `--smart-extended`, and the tool
  arguments are fixed by the profiles.

## The recording

The observations stay **outside** the public repository. Only a
sanitised summary may be committed: the counts, the classifications and
the verdicts, never the serials, the WWNs, the host names or the raw
captures.
