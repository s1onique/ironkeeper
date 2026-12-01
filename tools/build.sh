#!/bin/sh
# Build every Ironkeeper artefact with the pinned toolchain.
#
#   usage: tools/build.sh [nimble|nim] ...
#
# The script exists so that CI and a developer workstation run exactly the
# same compiler invocations. It does not introduce a second build system:
# it only drives `nim c` with the flags that the project has chosen.
#
# Environment:
#   NIM              path to the nim binary (default: nim from PATH)
#   IRK_DEPS_PATH    extra --path entries, e.g. the location of a vendored
#                    jschema checkout
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

NIM=${NIM:-nim}
# The dependency path is taken from the environment when it is set, and
# otherwise from the default Nimble location that the dependency-resolution
# step installs into. Deriving it here means the build does not depend on
# the caller having exported an environment variable.
DEPS_PATH=${IRK_DEPS_PATH:-$HOME/.nimble/pkgs2/jschema-0.1.0/src}

# The test harness lives in tests/unit and is shared by every layer.
PATHS="--path:$ROOT/src --path:$ROOT/tests/unit --path:$ROOT/tests/contract --path:$ROOT/tests/integration"
if [ -n "$DEPS_PATH" ]; then
  PATHS="$PATHS --path:$DEPS_PATH"
fi

COMMON="--mm:orc --hints:off $PATHS"

mkdir -p build

build_one() {
  echo "==> building $1 -> $2"
  # shellcheck disable=SC2086
  $NIM c $COMMON ${3:-} -o:"$2" "$1"
}

# The application is built in release mode with the ORC memory manager.
# The test binaries are built in the default mode, so that assertions and
# stack traces remain available when a test fails.
#
# ## The two application variants
#
# The application is built **twice**, and the two binaries are different
# artefacts:
#
#   * `build/ironkeeper` is the **production** build. It has no test
#     seams: it does not read `IRONKEEPER_TEST_TOOL_DIR` and it does not
#     read the discovery-root overrides, so an environment variable cannot
#     make it execute an arbitrary program or point it at a synthetic
#     tree.
#   * `build/ironkeeper-testing` is the **test-enabled** build. It is
#     compiled with the `ironkeeperTesting` definition and therefore
#     honours the controlled fixture seams. It exists so that the
#     *production* code path can be exercised against fixtures; it is
#     never shipped and never used for hardware qualification.
#
# ## Why the test-enabled build also carries the isolated test seam
#
# `build/ironkeeper-testing` is compiled with `ironkeeperTestSeams` too.
# The observation-environment substitution of ADR-0017 - the only way a
# compiled-CLI witness can place a collection pass at a **named fixture
# environment** - exists behind that definition (see
# `CollectionRequest.roots` in `storage/ownership/collect.nim` and
# `OwnershipOptions.ownershipRoots` in `cli/ownership.nim`). Without it
# the compiled-CLI ownership witnesses would run their pass against the
# real roots of the machine that happens to execute the gate, so the
# collector's own fresh discovery would withhold the fixture subject and
# the witness would measure the machine instead of the implementation.
# This is a substitution of *where a test build looks*, never a relaxation
# of what a pass may conclude: a substituted pass publishes fixture scope
# and cannot mint host execution authority, and the witnesses of that
# boundary (`storage_strict_host_authority` and the refusal witnesses in
# `tests/integration/storage_cli_tests.nim`) run against this binary. The
# **production** artefact carries neither definition, which is what the
# seam-isolation witness and the production artefact scan check.
#
# The two binaries are never interchangeable: each one reports its own
# variant through `ironkeeper version --json`, and the evidence manifest
# records it.
build_one src/ironkeeper.nim build/ironkeeper "-d:release --opt:speed"
build_one src/ironkeeper.nim build/ironkeeper-testing \
  "-d:release --opt:speed -d:ironkeeperTesting -d:ironkeeperTestSeams"
# The unit tests exercise the **fault-injection controls** of the
# bounded execution boundary. Those controls exist only in a
# test-enabled compilation unit, so the unit tests are compiled with
# their definition. The production binary is not, and therefore cannot
# reach them.
build_one tests/unit/all_unit_tests.nim build/unit_tests "-d:ironkeeperTestSeams"
build_one tests/contract/all_contract_tests.nim build/contract_tests
build_one tests/integration/all_integration_tests.nim build/integration_tests

echo "==> build complete"
