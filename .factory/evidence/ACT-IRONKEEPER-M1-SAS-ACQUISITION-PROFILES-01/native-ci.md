# The native CI runs of the subject

The CI runs on every push to an `act/**` branch and on every pull
request. It builds and tests **natively** on `ubuntu-24.04` (amd64) and
on `ubuntu-24.04-arm` (arm64). No cross-architecture emulation is used,
so an arm64 result is a genuine arm64 execution.

## The run of the implementation subject

| Identity | Value |
|---|---|
| Implementation head | `7a34e43b010968dd94ba74e1f9c55091c5c1a18a` |
| Run | `46192797248` |
| Conclusion | `success` (all four jobs) |

| Job | Result |
|---|---|
| build and test (amd64, native) | success |
| build and test (arm64, native) | success |
| validator qualification | success |
| secret scan | success |

The jobs of that run, as reported by the workflow:

```text
validator qualification completed success
secret scan completed success
build and test (arm64) completed success
build and test (amd64) completed success
```

The amd64 job ran, among others, the following steps:

```text
 8 Type-check, build and test success
 9 Verify the embedded schemas match the repository success
10 Check the storage observation fixtures success
12 Check the storage non-vacuity witnesses success
13 Fault-inject the production gates success
18 Independent schema validation and cross-check success
19 Release-mode compilation success
20 Record the executable identity success
```

## The executable identity

The identity of the qualified artefact is published by the job as an
annotation, so that the digest of the executable that the run produced
can be read without an authenticated download of the artefact.

| Artefact | SHA-256 | Size |
|---|---|---|
| production, amd64 | `6485a56ec436a64094ded10505421562684b341ad0b2bc40fd1a31efb032f6c0` | 1275064 |
| testing, amd64 | `2f07ee3c9a8269764f20a3f64a6f1bbae5fa980df490e5c0c5bd2e23d7cb7e9d` | 1276224 |
| production, arm64 | `7e3afd1b2cb58fad706d45a1e757b0ee610367dac5c44db881403aa17ff42440` | 1265136 |
| testing, arm64 | `f1d8bd7db0ee531f2d076e78842ead757ec4fd95751accd961f690d28e301bb1` | 1266368 |

The **production amd64** digest is the identity of the artefact that the
operator runs. The operator verifies it against the
`executable-identity.txt` of the downloaded artefact before the first
invocation:

```sh
sha256sum build/ironkeeper
# 6485a56ec436a64094ded10505421562684b341ad0b2bc40fd1a31efb032f6c0
```

A digest is an integrity check over the published bytes. It is not a
proof of provenance or of authenticity.

## The local gates of the subject

The same repository-owned entry points were run locally against the
subject:

```text
embed_schemas: OK (10 schemas, no drift)
gate: ok   schema-drift
gate: PASS schema-drift
gate: PASS test-isolation
gate: ok   test-isolation
gate: PASS build-test
RESULT: PASS — every injected fault was detected by the production gate
```

The local runs of the three suites:

```text
ok   unit-suites
ok   contract-suites
ok   integration-suites
```
