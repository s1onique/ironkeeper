# The native CI runs of the subject

The CI runs on every push to an `act/**` branch and on every pull
request. It builds and tests **natively** on `ubuntu-24.04` (amd64) and
on `ubuntu-24.04-arm` (arm64). No cross-architecture emulation is used,
so an arm64 result is a genuine arm64 execution.

## The run of the implementation subject

| Identity | Value |
|---|---|
| Implementation head | `68b8191959baade6867d09b7e54be7b1a701035e` |
| Run | `46194358769` |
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
| production, amd64 | `cb31f3cf46cd67a58697c386e7158a63ec8daede05ecb3f8a6b50c2ed5e49e76` | 1275112 |
| testing, amd64 | `d844443cfbe1899d98da59c0fd1edf0bf606dab85256f32c1a4e1e4c6f34203a` | 1276280 |
| production, arm64 | `babd9f074cd10de9f3e9b04f383d77fbcdc841fc2de4de3572a4d5a0a887c453` | 1265184 |
| testing, arm64 | `95012896ee93de9f63aba8de8c945c16b338e3ca6059ad0268b9c6c166827e24` | 1266424 |

The **production amd64** digest is the identity of the artefact that the
operator runs. The operator verifies it against the
`executable-identity.txt` of the downloaded artefact before the first
invocation:

```sh
sha256sum build/ironkeeper
# cb31f3cf46cd67a58697c386e7158a63ec8daede05ecb3f8a6b50c2ed5e49e76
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
