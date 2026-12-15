#!/usr/bin/env bash
# Observed publication boundary of the production mutation runner.
#
# This probe answers one question with an execution rather than with a textual
# match: **where in a campaign does the runner publish the accepted
# executables, and what are they built from?**
#
# It runs the real `tools/gate_storage_non_vacuity.sh` - optionally a patched
# variant of it - inside a disposable sandbox of the repository, with a
# stand-in compiler and with `cp`/`mv` shims on PATH that record two events:
#
#   publish <destination>   a write of an accepted executable into the
#                           sandbox's primary `build/`
#   restore <destination>   a restoration of a saved source file inside the
#                           runner's own disposable source tree
#
# The stand-in compiler bakes the digest of the source tree it was told to
# compile into the executable it writes, and that executable passes only when
# the tree it was built from is the pristine tree. A mutated build therefore
# fails its witness, as a real mutation must, and a restored build passes. That
# is what lets a whole campaign run to completion in a few seconds and reach
# the publication boundary.
#
# Usage:
#   tools/mutation_publication_probe.sh [--patch MODE] [--expect EXPECT]
#                                      [--force-fail] [--selector LABELS]
#                                      [--runner PATH] [--keep DIR]
#
#   --patch   none | no-publication | early-publication |
#             unconditional-publication    (default: none)
#   --expect  ordered | none | violation | published-despite-failure
#                                       (default: ordered)
#   --force-fail   the stand-in suite always passes, so no mutation is caught
#
# Exit status: 0 when the observation matched `--expect`, 1 otherwise.

set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

RUNNER=""
REPO=""
PATCH=none
EXPECT=ordered
FORCE_FAIL=0
SELECTOR=""
KEEP=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --runner) RUNNER="$2"; shift 2 ;;
    --repo) REPO="$2"; shift 2 ;;
    --patch) PATCH="$2"; shift 2 ;;
    --expect) EXPECT="$2"; shift 2 ;;
    --force-fail) FORCE_FAIL=1; shift ;;
    --selector) SELECTOR="$2"; shift 2 ;;
    --keep) KEEP="$2"; shift 2 ;;
    *) echo "mutation_publication_probe: unknown argument: $1" >&2; exit 2 ;;
  esac
done

case "$PATCH" in
  none|no-publication|early-publication|unconditional-publication) ;;
  *) echo "mutation_publication_probe: unknown patch mode: $PATCH" >&2; exit 2 ;;
esac
case "$EXPECT" in
  ordered|none|violation|published-despite-failure) ;;
  *) echo "mutation_publication_probe: unknown expectation: $EXPECT" >&2; exit 2 ;;
esac

PASSED=0
FAILED=0
ok() { echo "ok   $1"; PASSED=$((PASSED + 1)); }
bad() { echo "FAIL $1"; shift; while [ "$#" -gt 0 ]; do echo "    | $1"; shift; done; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/irk-publication-probe.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

SANDBOX="$WORK/repo"
mkdir -p "$SANDBOX"
# The sources come from the repository the caller names. The probe itself may
# live inside an already-isolated copy (which has no `.git`), so the archive
# source is explicit rather than inferred from the script's own location.
if [ -z "$REPO" ]; then
  REPO="$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null || true)"
fi
# A linked worktree keeps `.git` as a file, not a directory, and the caller may be
# a metadata-free sandbox naming the source authority explicitly. Git decides
# whether the named root is a repository and whether it has a resolvable commit.
#
# F16: a successful `--show-toplevel` does not prove the discovered root **is** the
# root the caller named. Git answers with the *enclosing* repository for any
# directory nested inside one, so `--repo <valid repo>/sub` (or a probe living in
# such a subdirectory) would archive the enclosing repository and report it under
# the requested subject. The **requested** root - `--repo` when given, `$ROOT`
# otherwise - and the top level Git discovers from it are therefore compared in
# canonical form: `pwd -P` resolves symbolic links and `..`, and Git reports a
# resolved path, so a legitimate canonical equivalent (`/tmp/x` vs `/private/tmp/x`)
# still matches while a genuinely nested directory does not.
REQUESTED_ROOT="${REPO:-$ROOT}"
canonical_path() { ( cd "$1" 2>/dev/null && pwd -P ) || true; }
CANON_REQUESTED="$(canonical_path "$REQUESTED_ROOT")"
CANON_TOP="$(canonical_path "$(git -C "$REQUESTED_ROOT" rev-parse \
  --show-toplevel 2>/dev/null || true)")"
if [ -z "$REPO" ] || [ -z "$CANON_REQUESTED" ] || [ -z "$CANON_TOP" ] || \
        [ "$CANON_REQUESTED" != "$CANON_TOP" ] || \
        ! git -C "$REPO" rev-parse --show-toplevel >/dev/null 2>&1 || \
        ! git -C "$REPO" rev-parse --verify 'HEAD^{commit}' >/dev/null 2>&1; then
  echo "FAIL publication-probe: the requested root is not the root of the" >&2
  echo "    | repository it discovers (requested: ${REQUESTED_ROOT:-none}," >&2
  echo "    | discovered: $(git -C "${REQUESTED_ROOT:-/nonexistent}" rev-parse \
  --show-toplevel 2>/dev/null || echo none))" >&2
  echo "    | pass --repo <path> naming the repository root this probe archives" >&2
  exit 1
fi
# MR07: when the caller names the source subject it expects, an actually different
# repository subject must be refused rather than silently archived. Archiving some
# other commit and reporting it under the requested subject would attach every
# later verdict to the wrong source. An unnamed expectation is not an expectation,
# so this applies only when a subject is supplied at all.
if [ -n "${IRK_SOURCE_COMMIT:-}" ]; then
  ACTUAL_SUBJECT="$(git -C "$REPO" rev-parse HEAD 2>/dev/null || true)"
  if [ "$ACTUAL_SUBJECT" != "$IRK_SOURCE_COMMIT" ]; then
    echo "FAIL publication-probe: the repository is at $ACTUAL_SUBJECT and the" >&2
    echo "    | caller named $IRK_SOURCE_COMMIT as the source subject" >&2
    exit 1
  fi
fi
git -C "$REPO" archive HEAD | tar x -C "$SANDBOX"
if [ "$ROOT" != "$SANDBOX" ]; then
  cp "$ROOT"/tools/gate*.sh "$ROOT"/tools/mutation_publication_probe.sh "$SANDBOX/tools/" 2>/dev/null || true
  chmod +x "$SANDBOX"/tools/*.sh 2>/dev/null || true
fi

SOURCE_RUNNER="${RUNNER:-$ROOT/tools/gate_storage_non_vacuity.sh}"
PATCHED="$SANDBOX/tools/gate_storage_non_vacuity.sh"
cp "$SOURCE_RUNNER" "$PATCHED"
chmod +x "$PATCHED"

# The patched variants are derived from the runner under test by python3, and
# the patcher asserts that its anchor was found exactly once: a patch that
# silently does nothing would make its control vacuous.
patch_runner() {
  local mode="$1"
  local file="$2"
  python3 - "$mode" "$file" <<'PY'
import sys
mode, path = sys.argv[1], sys.argv[2]
text = open(path).read()
call = "\npublish_accepted_executables\n"
guard = ('  if [ "${#FAILED[@]}" -gt 0 ]; then\n'
         '    echo "gate: FAIL publication-withheld')
if mode == "no-publication":
    assert text.count(call) == 1, "the publication call was not found exactly once"
    text = text.replace(call, "\n", 1)
elif mode == "early-publication":
    start_marker = "\npublish_accepted_executables() {\n"
    end_marker = "\n}\npublish_accepted_executables\n"
    assert text.count(start_marker) == 1, "the publication definition was not found exactly once"
    assert text.count(end_marker) == 1, "the publication call was not found exactly once"
    start = text.index(start_marker)
    end = text.index(end_marker) + len(end_marker)
    block = text[start:end]
    text = text[:start] + "\n" + text[end:]
    anchor = 'ALL_PHASES="${ALL_PHASES:-} admission-record-exact'
    assert text.count(anchor) == 1, "the pre-campaign anchor was not found exactly once"
    idx = text.index(anchor)
    text = text[:idx] + block.lstrip("\n") + text[idx:]
elif mode == "unconditional-publication":
    assert text.count(guard) == 1, "the publication guard was not found exactly once"
    text = text.replace(guard, guard.replace(
        'if [ "${#FAILED[@]}" -gt 0 ]; then', 'if false; then'), 1)
else:
    assert mode == "none", mode
open(path, "w").write(text)
PY
  local status=$?
  if [ "$status" -ne 0 ]; then
    echo "FAIL the '$mode' patch could not be applied to the runner" >&2
    exit 1
  fi
}
patch_runner "$PATCH" "$PATCHED"
echo "runner: ${SOURCE_RUNNER} (patch: ${PATCH})"

EVENTS="$WORK/events.log"
: > "$EVENTS"
mkdir -p "$WORK/bin"

# `cp` and `mv` record the two events this probe is about and then do what they
# were asked to do. A publication is a write of an executable into the primary
# `build/`; a restoration is a write of a source file inside the disposable
# source tree.
cat > "$WORK/bin/cp" <<'SHIM'
#!/bin/sh
last=""
for a in "$@"; do last="$a"; done
case "$last" in
  */build/ironkeeper|*/build/ironkeeper-testing)
    case "$last" in */source/*) : ;; *) printf 'publish %s\n' "$last" >> "$IRK_PROBE_EVENTS" ;; esac ;;
  *.nim)
    case "$last" in */source/*) printf 'restore %s\n' "$last" >> "$IRK_PROBE_EVENTS" ;; esac ;;
esac
exec /bin/cp "$@"
SHIM
cat > "$WORK/bin/mv" <<'SHIM'
#!/bin/sh
last=""
for a in "$@"; do last="$a"; done
case "$last" in
  */build/ironkeeper|*/build/ironkeeper-testing)
    case "$last" in */source/*) : ;; *) printf 'publish %s\n' "$last" >> "$IRK_PROBE_EVENTS" ;; esac ;;
esac
exec /bin/mv "$@"
SHIM
chmod +x "$WORK/bin/cp" "$WORK/bin/mv"

PRISTINE="$(cd "$SANDBOX/src" && find . -type f -name '*.nim' | LC_ALL=C sort |
  xargs shasum -a 256 | shasum -a 256 | cut -d' ' -f1)"
PHRASES="$(grep -o 'expect_\(unit\|integration\)_failure [a-z0-9-]* "[^"]*"' "$PATCHED" |
  sed 's/.*"\(.*\)"$/\1/' | tr '\n' ' ')"
echo "pristine source digest: ${PRISTINE}"
echo "witness phrases carried by the stand-in: $(printf '%s' "$PHRASES" | wc -w | tr -d ' ')"

cat > "$WORK/bin/nim" <<'STUB'
#!/bin/sh
out=""
src=""
defs=""
for a in "$@"; do
  case "$a" in
    -o:*) out="${a#-o:}" ;;
    -d:*) defs="$defs $a" ;;
    --path:*) case "${a#--path:}" in
        */src) [ -n "$src" ] || src="${a#--path:}" ;;
        *) [ -n "$src" ] || src="${a#--path:}" ;;
      esac ;;
  esac
done
if [ -n "$out" ]; then
  if [ -n "$src" ] && [ -d "$src" ]; then
    d=$(cd "$src" && find . -type f -name '*.nim' | LC_ALL=C sort |
      xargs shasum -a 256 | shasum -a 256 | cut -d' ' -f1)
  else
    d="no-source-path"
  fi
  {
    printf '#!/bin/sh\n'
    printf 'echo "source:%s"\n' "$d"
    printf 'if [ -n "${IRK_PROBE_FORCE_PASS}" ]; then exit 0; fi\n'
    printf '# variant:%s\n' "$defs"
    printf 'if [ "%s" = "${IRK_PROBE_PRISTINE}" ]; then exit 0; fi\n' "$d"
    printf 'printf "%%s\\n" "%s"\n' "$IRK_PROBE_PHRASES"
    printf 'exit 1\n'
  } > "$out"
  chmod +x "$out"
fi
exit 0
STUB
chmod +x "$WORK/bin/nim"

echo "=== campaign ==="
START=$(date +%s)
if [ "$FORCE_FAIL" -eq 1 ]; then
  export IRK_PROBE_FORCE_PASS=1
fi
if [ -n "$SELECTOR" ]; then
  export IRK_NONVACUITY_PHASES="$SELECTOR"
fi
env PATH="$WORK/bin:$PATH" IRK_PROBE_EVENTS="$EVENTS" \
  IRK_PROBE_PRISTINE="$PRISTINE" IRK_PROBE_PHRASES="$PHRASES" \
  NIM="$WORK/bin/nim" GATE_LOG_DIR="$WORK/logs" \
  bash "$PATCHED" > "$WORK/runner.out" 2>&1
STATUS=$?
echo "runner exit status: ${STATUS} ($(( $(date +%s) - START ))s)"
if [ -n "$KEEP" ]; then
  mkdir -p "$KEEP"
  cp "$EVENTS" "$KEEP/events.log" 2>/dev/null || true
  cp "$WORK/runner.out" "$KEEP/runner.out" 2>/dev/null || true
fi

# The facts of the campaign, observed rather than assumed.
EVENT_TOTAL=$(wc -l < "$EVENTS" | tr -d ' ')
PUB_LINES="$(grep -n '^publish' "$EVENTS" || true)"
PUB_COUNT=$(printf '%s' "$PUB_LINES" | grep -c . || true)
RESTORE_COUNT=$(grep -c '^restore' "$EVENTS" || true)
FIRST_PUB=$(printf '%s' "$PUB_LINES" | head -1 | cut -d: -f1)
LAST_REST=$(grep -n '^restore' "$EVENTS" | tail -1 | cut -d: -f1)
RES_AFTER_PUB=0
PUB_BEFORE_LAST_REST=0
if [ -n "${FIRST_PUB:-}" ]; then
  RES_AFTER_PUB=$(awk -v p="$FIRST_PUB" 'NR>p && /^restore/' "$EVENTS" | wc -l | tr -d ' ')
fi
if [ -n "${LAST_REST:-}" ]; then
  PUB_BEFORE_LAST_REST=$(awk -v p="$LAST_REST" 'NR<p && /^publish/' "$EVENTS" | wc -l | tr -d ' ')
fi

echo "observed: events=${EVENT_TOTAL} restorations=${RESTORE_COUNT:-0} publications=${PUB_COUNT}"
echo "observed: first-publication=${FIRST_PUB:-none} last-restoration=${LAST_REST:-none}"
echo "observed: restorations-after-publication=${RES_AFTER_PUB} publications-before-last-restoration=${PUB_BEFORE_LAST_REST}"
if grep -q 'gate: PASS storage-non-vacuity' "$WORK/runner.out"; then
  VERDICT=PASS
elif grep -q 'gate: FAIL storage-non-vacuity' "$WORK/runner.out"; then
  VERDICT=FAIL
else
  VERDICT=none
fi
echo "observed: gate-verdict=${VERDICT}"

# What each published executable says about the source tree it was built from.
PUBLISHED=""
PUB_DEST_OK=0
PUB_DEST_BAD=0
PUB_DIGESTS=""
while IFS= read -r line; do
  [ -n "$line" ] || continue
  dest="${line#*:}"
  dest="${dest#publish }"
  case "$dest" in
    "$SANDBOX"/build/*) PUB_DEST_OK=$((PUB_DEST_OK + 1)) ;;
    *) PUB_DEST_BAD=$((PUB_DEST_BAD + 1)) ;;
  esac
  PUBLISHED="$PUBLISHED $dest"
  if [ -x "$dest" ]; then
    said="$("$dest" 2>/dev/null | head -1)"
    said="${said#source:}"
    PUB_DIGESTS="$PUB_DIGESTS ${said:-unreadable}"
  else
    PUB_DIGESTS="$PUB_DIGESTS not-executable"
  fi
done <<EOF
$PUB_LINES
EOF
echo "observed: publication-destinations-inside-disposable-primary=${PUB_DEST_OK} outside=${PUB_DEST_BAD}"
echo "observed: published-variant-sources:${PUB_DIGESTS:- none}"
UNTRIMMED="$PUB_DIGESTS"
PUB_DIGESTS="$(printf '%s' "$UNTRIMMED" | sed 's/^ *//')"

FROM_RESTORED=0
FROM_OTHER=0
for d in $PUB_DIGESTS; do
  if [ "$d" = "$PRISTINE" ]; then FROM_RESTORED=$((FROM_RESTORED + 1)); else FROM_OTHER=$((FROM_OTHER + 1)); fi
done
echo "observed: published-from-restored-sources=${FROM_RESTORED} from-other-sources=${FROM_OTHER}"

DISTINCT=0
if [ "$PUB_COUNT" -eq 2 ]; then
  set -- $PUBLISHED
  first_hash=$(shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1 || true)
  second_hash=$(shasum -a 256 "$2" 2>/dev/null | cut -d' ' -f1 || true)
  echo "observed: published-file-digests=${first_hash:-none} ${second_hash:-none}"
  if [ -n "${first_hash:-}" ] && [ -n "${second_hash:-}" ] &&
     [ "$first_hash" != "$second_hash" ]; then
    DISTINCT=1
  fi
fi

echo
echo "=== the expectation ==="
case "$EXPECT" in
  ordered)
    if [ "$STATUS" -eq 0 ] && [ "$VERDICT" = PASS ]; then
      ok "campaign-verdict: a complete campaign publishes its verdict"
    else
      bad "campaign-verdict: the campaign did not finish green" "exit ${STATUS}" "verdict ${VERDICT}"
    fi
    if [ "$PUB_COUNT" -eq 2 ]; then
      ok "publication-count: two accepted executables are published"
    else
      bad "publication-count: expected two publications, observed ${PUB_COUNT}"
    fi
    if [ "$PUB_DEST_BAD" -eq 0 ] && [ "$PUB_DEST_OK" -eq 2 ]; then
      ok "publication-destination: both are published into the primary build"
    else
      bad "publication-destination: a publication landed outside the primary build" \
          "inside=${PUB_DEST_OK} outside=${PUB_DEST_BAD}"
    fi
    if [ "$PUB_BEFORE_LAST_REST" -eq 0 ] && [ "$RES_AFTER_PUB" -eq 0 ]; then
      ok "publication-order: publication follows the last restoration"
    else
      bad "publication-order: publication does not follow the last restoration" \
          "publications-before-last-restoration=${PUB_BEFORE_LAST_REST}" \
          "restorations-after-publication=${RES_AFTER_PUB}"
    fi
    if [ "$FROM_RESTORED" -eq 2 ] && [ "$FROM_OTHER" -eq 0 ]; then
      ok "restored-derivation: both variants are built from the restored sources"
    else
      bad "restored-derivation: a published variant was not built from the restored sources" \
          "restored=${FROM_RESTORED} other=${FROM_OTHER} pristine=${PRISTINE}"
    fi
    if [ "$DISTINCT" -eq 1 ]; then
      ok "variant-identity: the two published variants are distinct"
    else
      bad "variant-identity: the two published variants are not distinct"
    fi
    ;;
  none)
    if [ "$PUB_COUNT" -eq 0 ]; then
      ok "publication-absent: no accepted executable was published"
    else
      bad "publication-absent: ${PUB_COUNT} accepted executable(s) were published" "$PUB_LINES"
    fi
    ;;
  violation)
    if [ "$RES_AFTER_PUB" -gt 0 ] || [ "$PUB_BEFORE_LAST_REST" -gt 0 ]; then
      ok "publication-order-violation: a restoration follows the publication" \
         "publications-before-last-restoration=${PUB_BEFORE_LAST_REST}" \
         "restorations-after-publication=${RES_AFTER_PUB}"
    else
      bad "publication-order-violation: the defect was not reproduced" \
          "publications=${PUB_COUNT} restorations=${RESTORE_COUNT:-0}"
    fi
    ;;
  published-despite-failure)
    if [ "$PUB_COUNT" -gt 0 ] && [ "$VERDICT" = FAIL ]; then
      ok "publication-after-failure: a failed campaign still published" \
         "publications=${PUB_COUNT}"
    else
      bad "publication-after-failure: the defect was not reproduced" \
          "publications=${PUB_COUNT}" "verdict=${VERDICT}"
    fi
    ;;
esac

echo
echo "checked: ${PASSED}  failed: ${FAILED}"
if [ "$FAILED" -gt 0 ]; then
  echo "RESULT: FAIL (the campaign did not match the expectation '${EXPECT}')"
  exit 1
fi
echo "RESULT: PASS (the campaign matched the expectation '${EXPECT}')"
exit 0
