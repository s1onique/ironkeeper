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

COMMON="--mm:orc --hints:off $PATHS --passC:-I$ROOT/src"

# ## The native residual-signature backend
#
# `IRK_BLKID=1` requests the descriptor-bound libblkid provider. The same
# environment variable is what `ironkeeper.nimble` reads, so `nimble build`, this
# script and CI drive one and the same native contract (see the `BlkidFlags`
# block there for why each flag is present).
#
# The flag block is applied to **every** artefact below, including the two
# application binaries, and not only to the test binaries. That is the point of
# this block: a backend that is compiled only into a test binary is a backend the
# shipped programme never runs, and a build whose provider is silently compiled
# out would then report "backend unavailable" as though it were a fact about the
# host rather than a fact about the build. So an unavailable backend must be a
# decision, never an accident of the build line.
#
# Requesting the backend and not being able to honour that request is a build
# failure, not a degraded build. A host without the development header cannot
# compile the boundary, and a non-Linux host has no such boundary at all
# (`BlkidBoundaryCompiled` is `defined(linux) and defined(ironkeeperBlkid)`), so
# both are refused here rather than quietly producing a binary that answers
# "unavailable" forever. The build stays supported **without** the variable, which
# is a legitimate configuration: the provider reports itself unavailable and the
# ownership subsystem never renders that as a negative signature observation.
BLKID_FLAGS=""
if [ "${IRK_BLKID:-0}" = "1" ]; then
  if [ "$(uname -s)" != "Linux" ]; then
    echo "IRK_BLKID=1 was requested, but the libblkid boundary is Linux-only." >&2
    echo "Unset IRK_BLKID to build without the residual-signature backend." >&2
    exit 1
  fi
  BLKID_CFLAGS=""
  if pkg-config --exists blkid 2>/dev/null; then
    BLKID_CFLAGS=$(pkg-config --cflags blkid)
  elif [ ! -e /usr/include/blkid/blkid.h ]; then
    echo "IRK_BLKID=1 was requested, but <blkid/blkid.h> is absent." >&2
    echo "Install the libblkid development package (libblkid-dev on Debian/Ubuntu)." >&2
    exit 1
  fi
  BLKID_FLAGS="--define:ironkeeperBlkid --passC:-D_GNU_SOURCE --passC:-pthread \
--passL:-pthread --passL:-lblkid $BLKID_CFLAGS"
  echo "==> libblkid backend requested: header $BLKID_CFLAGS, library -lblkid"
fi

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
build_one src/ironkeeper.nim build/ironkeeper "-d:release --opt:speed $BLKID_FLAGS"
build_one src/ironkeeper.nim build/ironkeeper-testing \
  "-d:release --opt:speed -d:ironkeeperTesting -d:ironkeeperTestSeams $BLKID_FLAGS"
# The unit tests exercise the **fault-injection controls** of the
# bounded execution boundary. Those controls exist only in a
# test-enabled compilation unit, so the unit tests are compiled with
# their definition. The production binary is not, and therefore cannot
# reach them.
build_one tests/unit/all_unit_tests.nim build/unit_tests "-d:ironkeeperTestSeams $BLKID_FLAGS"
build_one tests/contract/all_contract_tests.nim build/contract_tests "$BLKID_FLAGS"
build_one tests/integration/all_integration_tests.nim build/integration_tests "$BLKID_FLAGS"

# ## The requested linkage is read back from the artefact
#
# A build flag is not evidence about the produced programme. When the backend was
# requested, the two application artefacts are asked what they actually load, and
# two things have to be true: the executable resolves the host's own
# `libblkid.so.1`, and it references neither of the metadata-writing interfaces
# that library happens to export. The first is what makes the provider live in the
# shipped artefact rather than only in a test binary; the second is a safety
# property of this boundary, and it is checked against the artefact because a
# promise in a comment is not a reason to believe a binary.
#
# A failure here stops the build. It is not softened into a warning, because an
# artefact that does not link the library it was built to link would otherwise go
# on to report an unavailable backend as if that were a fact about the host.
if [ -n "$BLKID_FLAGS" ]; then
  for artefact in build/ironkeeper build/ironkeeper-testing; do
    ldd "$artefact" > "$artefact.linkage.txt"
    if ! grep -q 'libblkid.so.1' "$artefact.linkage.txt"; then
      echo "$artefact does not resolve libblkid.so.1 although IRK_BLKID=1 was requested" >&2
      cat "$artefact.linkage.txt" >&2
      exit 1
    fi
    if nm -D --undefined-only "$artefact" |
       grep -E 'blkid_(do_wipe|wipe_all)' > "$artefact.writing-interfaces.txt"; then
      echo "$artefact references a libblkid metadata-writing interface:" >&2
      cat "$artefact.writing-interfaces.txt" >&2
      exit 1
    fi
    rm -f "$artefact.writing-interfaces.txt"
    echo "==> $artefact links $(awk '/libblkid\.so\.1/{print $1, $3}' "$artefact.linkage.txt") and references no libblkid writing interface"
  done
fi

echo "==> build complete"
