#!/usr/bin/env bash
# The production-authority compilation witness.
#
# W1A of IRK-05 requires that a **production** compilation refuses an
# authority-bearing observation-environment injection. The boundary is a type
# boundary, not a runtime check: the observation roots of a collection pass
# exist only in a build compiled with the isolated test seam of ADR-0011, so a
# caller that tries to hand them to a production pass does not compile at all.
#
# This witness proves that boundary by compiling one probe that does exactly
# what the review counterexample does - assign a synthetic sysfs root to a
# `CollectionRequest` - and requiring the opposite result from the two builds:
#
#   * compiled as production: the compilation MUST be refused, and the refusal
#     must name the missing field;
#   * compiled with `-d:ironkeeperTestSeams`: the compilation MUST succeed,
#     because the synthetic observation environment of a test build is a
#     qualified witness facility and not a defect.
#
# The second half is the positive control. Without it the first half would pass
# on a probe that failed to compile for any reason at all.
#
# Nothing here changes any artefact: both compilations are type-checks only.
#
# Environment:
#   NIM          the nim binary (default: nim from PATH)
#   IRK_DEPS_PATH  extra --path entries, e.g. a jschema checkout

set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

NIM=${NIM:-nim}
DEPS_PATH=${IRK_DEPS_PATH:-$HOME/.nimble/pkgs2/jschema-0.1.0/src}
PATHS=(--path:"$ROOT/src")
if [ -n "$DEPS_PATH" ] && [ -d "$DEPS_PATH" ]; then
  PATHS+=(--path:"$DEPS_PATH")
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

PROBE="$WORK/authority_injection_probe.nim"
cat > "$PROBE" <<'NIM'
# One request built the way an authority-bearing injection would build it: the
# caller names the sysfs tree the collector is supposed to read.
from ironkeeper/storage/ownership/collect import CollectionRequest

var request = CollectionRequest(subjectKey: "8:16")
request.roots.sysfsRoot = "/tmp/fixture-environment/sys"
echo request.roots.sysfsRoot
NIM

FAILED=()

# ---- the production compilation: the injection must be refused -------------
production_output=$("$NIM" check --mm:orc --hints:off "${PATHS[@]}" "$PROBE" 2>&1 || true)
if printf '%s' "$production_output" | grep -q "^.*Error: cannot open file"; then
  echo "gate: FAIL production-authority: the probe could not resolve the project" >&2
  printf '%s\n' "$production_output" | head -5 >&2
  FAILED+=("probe-unresolvable")
elif printf '%s' "$production_output" | grep -q "Error:"; then
  if printf '%s' "$production_output" | grep -q "undeclared field: 'roots'"; then
    echo "gate: PASS production-authority: a production compilation refuses the" \
         "authority-bearing observation roots"
  else
    echo "gate: FAIL production-authority: the compilation was refused, but not" \
         "because the request carries no observation roots" >&2
    printf '%s\n' "$production_output" | grep "Error:" | head -5 >&2
    FAILED+=("refusal-not-the-boundary")
  fi
else
  echo "gate: FAIL production-authority: a production compilation ACCEPTED an" \
       "authority-bearing observation-environment injection" >&2
  FAILED+=("injection-accepted")
fi

# ---- the seam compilation: the same probe must type-check ------------------
seam_output=$("$NIM" check --mm:orc --hints:off -d:ironkeeperTestSeams \
  "${PATHS[@]}" "$PROBE" 2>&1 || true)
if printf '%s' "$seam_output" | grep -q "Error:"; then
  echo "gate: FAIL production-authority: the test-enabled build no longer offers" \
       "the synthetic observation environment, so the control above proves nothing" >&2
  printf '%s\n' "$seam_output" | grep "Error:" | head -5 >&2
  FAILED+=("seam-control-broken")
else
  echo "gate: PASS production-authority: the test-enabled build still accepts the" \
       "qualified synthetic environment (positive control)"
fi

if [ ${#FAILED[@]} -gt 0 ]; then
  echo "gate: FAIL production-authority (${FAILED[*]})" >&2
  exit 1
fi
echo "gate: PASS production-authority"
