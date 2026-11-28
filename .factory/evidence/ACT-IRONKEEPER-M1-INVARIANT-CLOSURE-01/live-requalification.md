# Live requalification procedure

No live hardware execution was authorised for this ACT, and the
development agent performed none. This is the operator procedure for the
live acceptance of the **final** implementation subject of this ACT.

## What the operator uses

The operator uses **one** of the two, and records which one:

1. the **production artefact** from the qualified native run of the
   final subject, or
2. an **exact-source host build** with recorded provenance.

The operator records the following before the inspection:

| item | content |
|---|---|
| full source revision | the full 40-character commit of the final subject |
| full qualification subject identity | the commit that the qualified native run exercised - the same commit, because this ACT changed the production code |
| architecture and production build variant | for example `x86_64` and `production`; the variant is reported by `ironkeeper version --json` as `build_variant` |
| actual executable SHA-256 | the SHA-256 of the **executable file itself**, which is distinct from the SHA-256 of the artefact archive; both are recorded separately |
| runtime prerequisites | the PCRE1 runtime library, because the binary loads it dynamically |
| read-only observation and manifest acceptance criteria | the table below |

## The runtime prerequisite

The binary loads PCRE1 dynamically at start-up, and a host without the
library cannot run the binary at all. The storage host of the predecessor
carries a PCRE 8.45 build under `/tmp/pcre-8.45`, with the shared
library in `/tmp/pcre-8.45/.libs`:

```sh
LD_LIBRARY_PATH=/tmp/pcre-8.45/.libs ironkeeper version --json
```

The `version` command is a pure start-up check and opens no device.

The PCRE1 runtime portability is **IRK-10 / P1** and is **mandatory
before the production daemon is deployed**. It is not resolved by this
ACT. The operator does not install any package on the storage host: the
library is a prerequisite of the artefact, and the host prerequisite is
recorded, not created by this procedure.

## The procedure

The procedure performs **one** inspection that produces **both** the
stdout observation and its associated evidence bundle. Two independent
acquisitions are **not** required in order to compare the stored
document with the stdout document.

```sh
# the passive inventory of the storage host (optional, read-only)
ironkeeper inventory list --json > inventory.json

# the read-only observations of the one device the operator selects,
# with the evidence bundle of the same invocation
ironkeeper device inspect --wwn "$EXPECTED_WWN" \
    --smart --capacity --allow-wake \
    --evidence-dir ./evidence --json > observation.json
```

The operator supplies `EXPECTED_WWN` locally. It is **not** committed.

The evidence bundle is the **directory** that the command created below
`./evidence`. It carries `manifest.json`, `observation.json` and the raw
tool responses. The `observation.json` of the bundle is the document
that the same invocation printed on stdout; the manifest lists every
artefact with its exact byte length and its SHA-256.

## The acceptance criteria

| item | expected |
|---|---|
| the capacity | the exact byte count, with every digit; `capacity.total_bytes` must equal the capacity that the host reports, and the comparison observation must not be `conflicting` |
| the protection format | the protection type must be one of `type_0`, `type_1`, `type_2`, `type_3`; a `missing` or `reserved_unsupported` value means that the tool did not report the protection information |
| the attribution | `attribution.status` must be `bound`; a `refused` status names the reason, for example a contradictory persistent identifier |
| the device counters | the counters of the observation document must equal the counters that the tool reported, digit for digit, including the counters beyond 64 bits |
| the manifest completeness | `completeness.status` must be `complete`; a `partial` status names the observation that is missing in its `reason` |
| the manifest validity | the manifest must satisfy `schemas/v1/evidence.schema.json`; the export refuses to publish a manifest that does not |
| the evidence hashes | every `sha256` of the manifest must equal the SHA-256 of the preserved file |
| the bundle ownership | the bundle directory must be owned by the invocation, and the caller-owned content of the evidence parent must be unchanged |
| the previously unopenable device | a launch failure, a timeout or a refused attribution is a **report**, not a defect of the operator's procedure |

## The exit status

The exit status of the inspection follows the authoritative completeness:
`0` when every requested observation was obtained, `3` when it was not.
A `3` is **not** a crash: the document on stdout is still the
machine-readable result, and it names the reason in
`completeness.reason`.

## No host modification

The procedure installs nothing on the storage host and modifies nothing
on it. The only artefact that the procedure writes is the evidence
bundle that the operator asked for.
