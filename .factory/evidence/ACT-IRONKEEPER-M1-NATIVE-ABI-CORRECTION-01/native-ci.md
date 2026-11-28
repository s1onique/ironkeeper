# Native CI of the corrected subject

The native ABI witnesses of this ACT execute on the **native** runners of
the CI workflow: `ubuntu-24.04` for amd64 and `ubuntu-24.04-arm` for
arm64. No emulation is used, and no local virtual machine is used.

The workflow is unchanged: the same `build-test` job builds the
artefacts, runs the three test suites, the schema drift check, the
non-vacuity gate, the fault-injection gate and the independent schema
validation on both architectures.

## What the native run has to show

The witnesses that only a native Linux run can show are the ones of the
native ABI:

  * an ordinary directory opens successfully;
  * a regular file is refused by the directory-only operation;
  * a symbolic link is refused under the no-follow policy;
  * the returned descriptor identifies a directory;
  * close-on-exec is established.

On Linux amd64 the predecessor's hardcoded `O_DIRECTORY` value was the
value of `O_PATH`, so the regular file was **accepted**. The corrected
implementation takes the value from `<fcntl.h>`, and the witness must
fail on the predecessor and pass on the corrected subject.

## The run

The branch was pushed and the CI workflow ran the corrected subject:

| field | value |
|---|---|
| the qualified commit | `669028b153fda7edc532889cf5c77dc4de007ae2` (the implementation head) |
| the run | `46174397136` |
| the result | completed, successful |

The runs `46169248217` and `46170000137` qualified the earlier
implementation head `a359995`, whose executable source predates the test
isolation correction. They do not qualify the current subject.

The four jobs of the run:

| job | runner | result |
|---|---|---|
| build and test (amd64) | `ubuntu-24.04` | success |
| build and test (arm64) | `ubuntu-24.04-arm` | success |
| validator qualification | `ubuntu-24.04` | success |
| secret scan | `ubuntu-24.04` | success |

The native ABI witnesses are part of the unit suite that the two
`build and test` jobs run. They therefore executed **natively** on both
architectures, and they passed on both.

The test isolation gate of the correction is a step of the
authoritative build and test gate, so it executed natively on both
architectures as well.
