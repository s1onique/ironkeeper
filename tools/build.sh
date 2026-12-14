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

# ## The embedded source subject
#
# `ironkeeperSourceCommit` is the **incumbent** build-time injection
# (`service/state.nim:CompiledSourceCommit`, `strdefine`): the executable states
# the committed implementation subject it was built from and no second version
# authority is introduced. What was missing was not the mechanism but its use:
# the authoritative build never supplied the definition, so every artefact of
# this tree reported `unknown` and an operator had to trust an external manifest
# instead of the executable.
#
# The value is taken from `IRK_SOURCE_COMMIT` when the caller states it - the
# only case in which an uncommitted tree can be labelled deliberately - and
# otherwise from the repository itself. A build that cannot establish an
# identity at all refuses to produce an application artefact: a shipped
# programme that says it does not know what it implements is exactly the state
# this injection exists to prevent.
SOURCE_COMMIT=${IRK_SOURCE_COMMIT:-}
GIT_HEAD=""
if git -C "$ROOT" rev-parse --verify --quiet HEAD >/dev/null 2>&1; then
  GIT_HEAD=$(git -C "$ROOT" rev-parse HEAD)
fi
# ## The identity contract
#
# An identity is the **full** forty-character commit and nothing else. An
# abbreviation, an upper-case form, `unknown` and a value with trailing text are
# all refused: a qualified artefact names the exact subject it implements, and
# the shape is what makes "the same commit" a comparable statement.
if [ -n "$SOURCE_COMMIT" ]; then
  case "$SOURCE_COMMIT" in
    *[!0-9a-f]*)
      echo "IRK_SOURCE_COMMIT=$SOURCE_COMMIT is not a full lowercase commit" >&2
      echo "identity: the application artefacts are not built." >&2
      exit 1
      ;;
  esac
  if [ "${#SOURCE_COMMIT}" -ne 40 ]; then
    echo "IRK_SOURCE_COMMIT=$SOURCE_COMMIT is not a full commit identity" >&2
    echo "(40 lowercase hexadecimal characters are required)." >&2
    exit 1
  fi
fi
# An explicit override must agree with the checkout it is building: a tree whose
# Git metadata says one commit and whose label says another is not that commit.
if [ -n "$SOURCE_COMMIT" ] && [ -n "$GIT_HEAD" ] && [ "$SOURCE_COMMIT" != "$GIT_HEAD" ]; then
  echo "IRK_SOURCE_COMMIT=$SOURCE_COMMIT does not agree with the checkout at" >&2
  echo "$GIT_HEAD: the application artefacts are not built." >&2
  exit 1
fi
if [ -z "$SOURCE_COMMIT" ] && [ -n "$GIT_HEAD" ]; then
  SOURCE_COMMIT=$GIT_HEAD
fi
# ## Archive builds
#
# A `git archive` tree carries no `.git`, so the identity is bound to a
# **provenance file** that Git itself substitutes at archive time from the
# `export-subst` attribute (`$Format:%H$`). The stated identity must equal the
# one the provenance file carries; a tree that cannot show its provenance has no
# identity that can be verified against it.
SOURCE_PROVENANCE=${IRK_SOURCE_PROVENANCE:-$ROOT/.git-archive-commit}
PROVENANCE_COMMIT=""
if [ -f "$SOURCE_PROVENANCE" ]; then
  PROVENANCE_COMMIT=$(tr -d '[:space:]' < "$SOURCE_PROVENANCE")
fi
# A provenance value is only provenance if it is an identity Git could have
# substituted. An unsubstituted placeholder (`$Format:%H$`) means the tree was
# never exported, and a malformed value cannot bind anything, so neither is
# accepted as provenance.
if [ -n "$PROVENANCE_COMMIT" ]; then
  case "$PROVENANCE_COMMIT" in
    *[!0-9a-f]*)
      echo "==> $SOURCE_PROVENANCE does not carry a substituted commit" >&2
      echo "    identity (found '$PROVENANCE_COMMIT'), so it is not treated as" >&2
      echo "    archive provenance." >&2
      PROVENANCE_COMMIT=""
      ;;
  esac
  if [ -n "$PROVENANCE_COMMIT" ] && [ "${#PROVENANCE_COMMIT}" -ne 40 ]; then
    echo "==> $SOURCE_PROVENANCE carries '$PROVENANCE_COMMIT', which is not a" >&2
    echo "    full commit identity, so it is not treated as archive provenance." >&2
    PROVENANCE_COMMIT=""
  fi
fi
if [ -z "$GIT_HEAD" ] && [ -n "$PROVENANCE_COMMIT" ]; then
  if [ -n "$SOURCE_COMMIT" ] && [ "$SOURCE_COMMIT" != "$PROVENANCE_COMMIT" ]; then
    echo "IRK_SOURCE_COMMIT=$SOURCE_COMMIT does not agree with the archive" >&2
    echo "provenance $PROVENANCE_COMMIT: the application artefacts are not built." >&2
    exit 1
  fi
  SOURCE_COMMIT=$PROVENANCE_COMMIT
fi
# ## Clean, dirty and qualification
#
# A dirty tree is a legitimate **development** build and stays usable; it is not
# the subject its identity names, so it is not qualified. A build that requests
# qualification (`IRK_QUALIFIED_BUILD=1`) from a dirty tree is refused rather
# than mislabelled.
SOURCE_DIRTY=0
if [ -n "$GIT_HEAD" ] && [ -n "$(git -C "$ROOT" status --porcelain 2>/dev/null || true)" ]; then
  SOURCE_DIRTY=1
fi
if [ "$SOURCE_DIRTY" = "1" ] && [ "${IRK_QUALIFIED_BUILD:-0}" = "1" ]; then
  echo "IRK_QUALIFIED_BUILD=1 was requested from a worktree with uncommitted" >&2
  echo "changes: a qualified artefact is built from a clean tree at the" >&2
  echo "recorded commit, so the application artefacts are not built." >&2
  exit 1
fi
SOURCE_FLAGS=""
SOURCE_QUALIFIED_FLAGS=""
if [ -n "$SOURCE_COMMIT" ]; then
  # Only a clean tree **and** a verified provenance path may call itself
  # qualified: `GIT_HEAD` at the stated commit, or an archive provenance file
  # that agrees with it.
  QUALIFIED=0
  if [ -n "$GIT_HEAD" ] && [ "$GIT_HEAD" = "$SOURCE_COMMIT" ] && [ "$SOURCE_DIRTY" = "0" ]; then
    QUALIFIED=1
  fi
  if [ -z "$GIT_HEAD" ] && [ -n "$PROVENANCE_COMMIT" ] && [ "$PROVENANCE_COMMIT" = "$SOURCE_COMMIT" ] && [ "$SOURCE_DIRTY" = "0" ]; then
    QUALIFIED=1
  fi
  # A qualified build that cannot verify its provenance is refused: the label
  # would be a claim, and a claim is not a subject.
  if [ "$QUALIFIED" = "0" ] && [ "${IRK_QUALIFIED_BUILD:-0}" = "1" ]; then
    echo "IRK_QUALIFIED_BUILD=1 was requested, but the source identity" >&2
    echo "$SOURCE_COMMIT cannot be verified against this tree (no matching" >&2
    echo "checkout and no agreeing archive provenance): the application" >&2
    echo "artefacts are not built." >&2
    exit 1
  fi
  SOURCE_FLAGS="--define:ironkeeperSourceCommit:$SOURCE_COMMIT"
  if [ "$QUALIFIED" = "1" ]; then
    SOURCE_QUALIFIED_FLAGS="--define:ironkeeperSourceQualified"
  fi
  echo "==> embedded source subject: $SOURCE_COMMIT (qualified=$QUALIFIED, dirty=$SOURCE_DIRTY)"
  if [ "$SOURCE_DIRTY" = "1" ]; then
    echo "==> note: the worktree carries uncommitted changes, so this build's" >&2
    echo "    bytes are not the subject $SOURCE_COMMIT implements. It must not be" >&2
    echo "    accepted as a qualified artefact; the qualified build is made from a" >&2
    echo "    clean tree at the recorded commit." >&2
  fi
else
  echo "==> no source identity is available (no IRK_SOURCE_COMMIT, no git" >&2
  echo "    repository, no archive provenance): the application artefacts are" >&2
  echo "    not built, because an executable that cannot state its subject is not" >&2
  echo "    qualified." >&2
fi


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
if [ -z "$SOURCE_FLAGS" ]; then
  echo "==> refusing to build the application artefacts without a source identity." >&2
  exit 1
fi
build_one src/ironkeeper.nim build/ironkeeper \
  "-d:release --opt:speed $BLKID_FLAGS $SOURCE_FLAGS $SOURCE_QUALIFIED_FLAGS"
build_one src/ironkeeper.nim build/ironkeeper-testing \
  "-d:release --opt:speed -d:ironkeeperTesting -d:ironkeeperTestSeams $BLKID_FLAGS $SOURCE_FLAGS $SOURCE_QUALIFIED_FLAGS"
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
