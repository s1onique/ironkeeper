# W3 witness execution status

Status category: **executed witness**.
These runs qualify the *refusal* semantics of the descriptor-bound libblkid
provider's qualification switch. None of them qualifies libblkid's behaviour:
that needs a native Linux runner, and what is native is recorded as pending.

Tracked subject these runs were built from: `8865f550f481154135a92f448b87327580376a2f`
plus the then-uncommitted paths `tests/unit/storage_blkid_native_tests.nim` (new),
`tests/unit/all_unit_tests.nim` and `.github/workflows/ci.yml`. Nim 2.2.4, jschema
`a625b704…` at `/tmp/irkdeps/jschema/src`. Every `nim c` below passes
`--nimcache:` into scratch space; see the stale-binary note at the end.

## What was executed, and what each run can and cannot support

| Artefact | Command | Result | What it supports | What it does not support |
| --- | --- | --- | --- | --- |
| `unit-suite-w3-native-witness.log` | `nim c -d:ironkeeperTestSeams … all_unit_tests.nim` (no libblkid), then the binary | build exit 0, run exit 0, every suite `ok`, including `ok storage-blkid-native (6 checks)` | The tree builds and the whole unit suite runs **without** the library, and the provider reports its own absence instead of answering: `blkid-backend: linked=no … this is not a signature observation`, `blkid-refused-descriptor: outcome=bkUnavailable matches=0 configured=no`, `blkid-native: not-executed` | Any statement about what libblkid detects |
| `unit-suite-blkid-mandatory-refusal.log` | same binary, `IRONKEEPER_BLKID_QUALIFICATION=mandatory` | exit 1, `FAIL storage-blkid-native (1 of 7 checks failed)`, `FAIL unit-suites` | A mandatory native claim cannot be minted by a build that does not link the library — the refusal is named: *"a mandatory libblkid qualification needs a build that links libblkid"* | The same claim on a build that **does** link it, which has not been executed |
| `unit-build-blkid-defined-nonlinux.log`, `unit-suite-blkid-defined-nonlinux-refusal.log` | same build plus `-d:ironkeeperBlkid` on macOS | build exit 0, then mandatory mode exit 1 with `linked=no` and the same named refusal | The platform guard is real: the boundary is compiled only under `defined(linux) and defined(ironkeeperBlkid)`, so setting the define on a non-Linux host fabricates nothing | Any native behaviour |
| (not committed; scratch) the same build with `--passL:-lblkid` added | `nim c … --passL:-lblkid` | link failure: the host has no `libblkid` to link | This workstation cannot become a native qualifier even by asking for the library | — |

## Prepared, not executed

`.github/workflows/ci.yml` gained a `libblkid-qualification` job: `ubuntu-24.04`
and `ubuntu-24.04-arm`, recording the runner's runtime SONAME, package versions
and header presence before and after installing `libblkid-dev`, the exported
symbol version tags of the entry points the boundary calls (including the two
metadata-writing interfaces it must not reference), a type-check **without** the
define, a compile **with** it against the real header, an assertion that the
produced artefact links `libblkid.so.1` and references neither writing
interface, the mandatory witness run, and the same mandatory mode against a build
without the library — which has to fail.

Locally that job has been parsed and every one of its twelve `run` blocks has been
`bash -n` checked (zero failures). **The job has not run.** Branch publication has
been unavailable, so no run id exists, and no native libblkid fixture has ever been
executed. The job is a prepared gate, not a qualification.

## Why the earlier suite log does not contain this suite

An earlier attempt at the full-suite run reported success from a **stale binary**:
the build had actually failed with `cannot create directory
~/.cache/nim/all_unit_tests_d`, and the log came from a binary that predated the
new suite. `unit-suite-w3-subject.log` therefore predates this suite and must not
be read as covering it. The failure was a sandbox restriction on the default
nimcache location, fixed by passing `--nimcache:` into scratch space, and the rows
above are from runs whose build was confirmed to have succeeded.

## Superseded by the published run

The job has run, and its run ids are recorded in `w4-native-ci-published-run.md`: `46835339330`,
`46836980191`, `46838309916`. It is no longer merely a prepared gate — it is an executed gate that
passes its dependency/contract/linkage steps and **fails** its native witness steps on both
architectures. The witness-status table in this file therefore describes the pre-publication state;
read the published-run record for the current one.

