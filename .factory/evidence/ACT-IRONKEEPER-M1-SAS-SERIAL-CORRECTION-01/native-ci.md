# The native qualification

The qualification of a subject is a **native Linux** run of the
repository gates: `ubuntu-24.04` for amd64 and `ubuntu-24.04-arm` for
arm64, with no cross-architecture emulation.

## The run of the corrected subject

| Item | Value |
|---|---|
| Run | `46182873515` |
| Head | `e972c3afd56be74026189ee4d8f0e399a9f3ab41` |
| Event | `push` to `act/ironkeeper-m1-invariant-closure-01` |
| Conclusion | `success` — four jobs successful |
| Jobs | `build and test (amd64)`, `build and test (arm64)`, `validator qualification`, `secret scan` |

The run qualified the **changed** implementation: the head of the run is
the implementation commit of the correction, and it carries the four
byte header of the cached page and the independent read of that page.

## The qualified artefact

| Artefact | SHA-256 | Size |
|---|---|---|
| `build/ironkeeper` (production, amd64) | `f18ba21085ba5c17dc3b98dd43682762d14fa92cee5b93d982e59626d91a68a9` | 1227864 |
| `build/ironkeeper` (production, arm64) | `8aac5599f63d4cf804ec120555409abd4c3162fc4747e7da11c2f94653a0b88c` | 1188264 |
| `build/ironkeeper-testing` (amd64) | `b31e70afcc488e4334699aed3c31f98927c90e14648ffb1b88948d405230e86b` | 1233128 |
| `build/ironkeeper-testing` (arm64) | `e6ba03d5cafb4bfac9ffe5c0f01fb5a0985c31bcc4df3129e3572be86cd06227` | 1189528 |

The digests are the ones that the job itself computed and recorded in
`executable-identity.txt`. They are published as an annotation of the
job, so that the identity of the qualified artefact can be read without
an authenticated download of the artefact:

```text
notice | Executable identity | production sha256=f18ba21085ba5c17dc3b98dd43682762d14fa92cee5b93d982e59626d91a68a9 size=1227864; testing sha256=b31e70afcc488e4334699aed3c31f98927c90e14648ffb1b88948d405230e86b size=1233128
```

The build evidence of the run is uploaded as the artefacts
`build-evidence-amd64` and `build-evidence-arm64`:

| Artefact | Id | Archive digest |
|---|---|---|
| `build-evidence-amd64` | `15278312782` | `sha256:f32f9d902d3155c704c9114d0c5b8d29e222311623f70a1786fc4fb7ac4605b3` |
| `build-evidence-arm64` | `15279010146` | `sha256:37ea59c56bd463be8ca07a45fd9bef57b32768e24b7b2e238704e0dd2ed19d49` |

A digest is an integrity check and not a proof of provenance: the
provenance of the artefact is the run `46182873515` and the head
`e972c3afd56be74026189ee4d8f0e399a9f3ab41` that it executed.

## The run of the predecessor

The run `46181415772` qualified the **predecessor** of this correction
(head `2bed3660a3c75203256fb7da6c3d118ca0f50dec`, the metadata-only
successor of the implementation head `8451b9c`). It cannot qualify the
changed implementation, and it is not used as if it could.

## What was run locally

The following gates were run against the subject of this correction on
the development machine, before the push. They are **not** the native
CI jobs, and they are reported as local runs.

| Gate | Result |
|---|---|
| `tools/gate_build_test.sh` (type check, build, unit, contract, integration and isolation) | PASS — `gate: PASS build-test` |
| `tools/gate_storage_non_vacuity.sh` | PASS — `gate: PASS storage-non-vacuity`, including the `unit-serial` mutation of the predecessor |
| the focused unit suite of the correction | `ok   storage-scsi-serial (39 checks, 29 ms)` |
| the whole unit suite | PASS — 13 suites, `ok unit-suites` |
| the contract suite | PASS — `ok contract-suites` |
| the integration suite | PASS — `ok integration-suites` |

Two environment notes, recorded because they are not defects of the
implementation:

* The sandbox cannot create the default Nim cache directory
  (`~/.cache/nim`), so the local runs were given a writable cache
  (`XDG_CACHE_HOME`). The gate scripts themselves were not changed.
* The local runs used the pinned dependency tree of `jschema` at the
  commit `a936862556f24fde475059c560c1a13f00291457`, whose tree digest
  is the one that the CI verifies.

The live acceptance of the operator remains open: the procedure is in
`live-requalification.md`.
