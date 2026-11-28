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

## The run of the coverage correction

The coverage correction is the implementation head
`50643ccfd5890dce2e7c6ebf85d72b2ce61365a1`. It was pushed to the
branch `act/ironkeeper-m1-invariant-closure-01`, and the workflow ran
natively on the same two runners:

| Identity | Value |
|---|---|
| Implementation head | `50643ccfd5890dce2e7c6ebf85d72b2ce61365a1` |
| Run | `46202385534` |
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

The executable identity of that run, as published by the jobs:

| Artefact | SHA-256 | Size |
|---|---|---|
| production, amd64 | `1c00bd4e7393b311824b99ef93a83f1d946a9502c637c0d2f0db39fd9caf5891` | 1289880 |
| testing, amd64 | `13d9cf2adf047459c0a9d3c6df3d7d99279b2d553b87ac303af9b22d5083d225` | 1295144 |
| production, arm64 | `9610c7db55d448e745977a8f6127a39cef7b1a31362a81c1d83105164f7b9bfb` | 1267736 |
| testing, arm64 | `c4e0b62734ceac0c868081f658a1383e9e30450a661beeadab2c0424cb499cd7` | 1268952 |

## The run of the final branch head

The commit that carries the exit receipt is a metadata-only successor of
the implementation head. The workflow ran on it as well:

| Identity | Value |
|---|---|
| Head that carries the exit receipt | `4c772fcdd901fe7186c9d6a6d53a1f7745ebb6d2` |
| Run | `46203281182` |
| Conclusion | `success` (all four jobs) |

That head changes only this evidence directory and the epic board, so
the executable source of the implementation head and the executable
source of that head are the same. The commit that records this run is a
further metadata-only successor of it.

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

## The local gates of the coverage correction

The same repository-owned entry points were run locally against the
coverage correction:

```text
gate: PASS schema-drift
gate: PASS build-test
gate: PASS storage-non-vacuity
RESULT: PASS — every injected fault was detected by the production gate
gate: PASS independent-check
gate: PASS secret-scan: no findings
```

The non-vacuity gate carries the two new mutations of the coverage
correction - the sequence-length coverage and the fabricated pending
defect count - and both of them were shown to fail on the witness that
catches them.
