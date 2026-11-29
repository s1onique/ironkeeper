# The native ABI of the descriptor path

## The constants

The descriptor path uses three target-native constants:

| Constant | Source |
|---|---|
| `O_CLOEXEC`, `O_NOFOLLOW`, `O_EXCL` | `<fcntl.h>` of the target platform |
| `BLKGETSIZE64`, `BLKGETDISKSEQ` | `<linux/fs.h>` of the target platform |
| the major/minor extraction | `<sys/sysmacros.h>` of the target platform |

They are obtained through a minimal C shim
(`src/ironkeeper/storage/fsauth.nim` and
`src/ironkeeper/storage/safety/devicehandle.nim`), so the C compiler
resolves the macros of the platform it compiles for. A hardcoded numeric
ioctl constant would be wrong by construction on at least one of the
supported architectures.

## The qualification status

| Property | Status |
|---|---|
| Source-level implementation | complete |
| Synthetic qualification | complete (`tests/unit/storage_ownership_tests.nim`) |
| Native ABI qualification (amd64 and arm64) | **pending**: the native CI run of this milestone has not been observed yet |
| Actual kernel block-device behaviour | **pending**: Tier B was not executed |

The macOS workstation of the implementation run cannot establish the Linux
ioctl behaviour: cross-compilation and a non-Linux execution do not
establish native ioctl semantics. The native run is therefore reported as
pending rather than as passed.

## The Tier B procedure that was prepared but not executed

The procedure is documented in `operator-handoff.md`. It uses an
invocation-owned file-backed loop device on an isolated runner, records the
allocated device identity, verifies the ownership before every cleanup
operation, and never touches an existing loop device or a physical disk.
