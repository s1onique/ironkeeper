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

## Status

The branch could not be pushed from the sandbox, so no native run of
this subject exists yet. The receipt records the run as outstanding.
