# Package
#
# The Nimble manifest version must consist only of numbers and dots, so it
# carries the numeric part of the application version. The authoritative
# version, including the `-dev` pre-release marker, is the `Version`
# constant in `src/ironkeeper/core/version.nim`. The contract test
# `tests/contract/version_contract_tests.nim` asserts that the two agree
# on the numeric part.

version       = "0.1.0"
author        = "Ironkeeper Contributors"
description   = "Evidence-driven storage fleet housekeeping daemon"
license       = "MIT"
srcDir        = "src"
bin           = @["ironkeeper"]
binDir        = "build"

# Dependencies
#
# jschema is the JSON Schema Draft 2020-12 validator. It is MIT licensed,
# depends only on the Nim standard library, performs no network access, and
# is qualified against the official JSON Schema Test Suite. See
# docs/architecture/overview.md, section "Validator qualification".
requires "nim >= 2.2.10"
requires "jschema == 0.1.0"

# Tasks

# All tasks delegate to tools/build.sh and the test binaries it produces,
# so that the Nimble tasks, the CI workflow and a developer workstation
# drive exactly the same compiler invocations.

task build, "Build the ironkeeper executable (release mode, ORC memory manager)":
  exec "tools/build.sh"

# The external dependency is on the include path through IRK_DEPS_PATH.
# When it is not set, the default Nimble package location is used, which is
# where `nimble develop` places a developed dependency.
const DepPath = getEnv("IRK_DEPS_PATH", "$HOME/.nimble/pkgs2/jschema-0.1.0/src")

# The C include path of the project's own source tree.
#
# The pinned-namespace boundary of the mount-namespace provider lives in a
# header of this project (`src/ironkeeper/storage/ownership/mounts.h`), and a
# header is only visible to the compiler when its directory is on the C
# include path. The source root is therefore passed to the C compiler, so
# that `<ironkeeper/storage/ownership/mounts.h>` resolves.
const CIncludePath = "--passC:-I" & currentSourcePath().parentDir

# The residual-signature backend is a thin boundary over the low-level probe of
# the system's util-linux libblkid (see `src/ironkeeper/storage/safety/blkidapi.nim`).
# It is compiled only into a build that declares the dependency and links it:
# `IRK_BLKID=1` on a Linux host that has `libblkid-dev` installed. A build
# without it is still a valid build, and it reports the backend **unavailable**
# - which the ownership subsystem never renders as a negative signature
# observation. The dependency is a runtime shared library of the host, not an
# external service: the application remains one executable.
const BlkidFlags =
  if getEnv("IRK_BLKID", "0") == "1":
    # The flags are the native build contract, so they are written out rather
    # than left to a compiler's dialect defaults.
    #
    # `-lblkid` is the only library the boundary calls, and it is the host's own
    # shared library: the emitted block references `blkid_new_probe`,
    # `blkid_probe_set_device`, the two enable/flag configuration calls,
    # `blkid_do_safeprobe`, the iterative `blkid_do_probe`/`blkid_reset_probe`
    # pair, the value-extraction calls and `blkid_free_probe` - and no
    # metadata-writing call.
    #
    # `-pthread` is passed to both the compile and the link step because the
    # boundary owns a worker thread and a semaphore: the worker is what makes the
    # execution bound real (W3D), and a worker that could not be started is
    # reported as a boundary failure rather than run inline.
    #
    # `-D_GNU_SOURCE` fixes the feature-test dialect. `pthread_create`,
    # `sem_init`, `sem_timedwait` and `clock_gettime` are all hidden behind
    # glibc's feature-test macros, so a build whose dialect differs from the
    # compiler's default would not see the very declarations the boundary uses.
    # Making that explicit is what keeps the native contract from depending on a
    # default nobody chose.
    " --define:ironkeeperBlkid --passC:-D_GNU_SOURCE --passC:-pthread" &
    " --passL:-pthread --passL:-lblkid"
  else:
    ""

task check, "Type-check every module without producing a binary":
  exec "nim check --mm:orc --path:src --path:" & DepPath & BlkidFlags & " src/ironkeeper.nim"
  exec "nim check --mm:orc --path:src --path:tests/unit --path:" & DepPath & BlkidFlags & " tests/unit/all_unit_tests.nim"
  exec "nim check --mm:orc --path:src --path:tests/unit --path:tests/contract --path:" & DepPath & BlkidFlags & " tests/contract/all_contract_tests.nim"
  exec "nim check --mm:orc --path:src --path:tests/unit --path:tests/integration --path:" & DepPath & BlkidFlags & " tests/integration/all_integration_tests.nim"

task test, "Run the unit and contract test suites":
  exec "nim c -r --mm:orc --hints:off --path:src --path:tests/unit --path:" & DepPath & BlkidFlags & " -o:build/unit_tests tests/unit/all_unit_tests.nim"
  exec "nim c -r --mm:orc --hints:off --path:src --path:tests/unit --path:tests/contract --path:" & DepPath & BlkidFlags & " -o:build/contract_tests tests/contract/all_contract_tests.nim"

task integrationTest, "Run the integration test suite against the built binary":
  exec "nim c -r --mm:orc --hints:off --path:src --path:tests/unit --path:tests/integration --path:" & DepPath & BlkidFlags & " -o:build/integration_tests tests/integration/all_integration_tests.nim"

task schemas, "Regenerate the embedded schema module from schemas/v1":
  exec "nim r --hints:off tools/embed_schemas.nim"

task ci, "Run the full local CI equivalent: check, test, integration, schema drift":
  exec "nimble check"
  exec "nimble test"
  exec "nimble integrationTest"
  exec "nim r --hints:off tools/embed_schemas.nim --check"
