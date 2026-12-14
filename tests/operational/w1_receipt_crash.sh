#!/bin/bash
#
# Focused regression for the diagnostic receipt-composition crash.
#
# The subject is an invocation-owned loop fixture. No physical device is
# opened, no authority document is written, and no state is left behind.
#
# The worker binary must be a Linux test-seam build:
#
#   nim c --mm:orc --hints:off --path:src --path:.deps/jschema \
#     --passC:-Isrc -d:ironkeeperTestSeams -d:ironkeeperBlkid \
#     --passC:-D_GNU_SOURCE --passC:-pthread --passL:-pthread --passL:-lblkid \
#     -o:build/ironkeeper-w1 src/ironkeeper.nim
#
# The job carries no maintenance authority for the loop fixture, so the
# execution is refused by admission. That is intentional: the regression is
# the receipt constructor after the execution, not the admission decision. The
# pre-correction worker crashes in identityOf before it can publish anything;
# the corrected worker publishes a durable refusal receipt.
set -u

BIN=${IRONKEEPER_BIN:-}
if [ -z "$BIN" ] || [ ! -x "$BIN" ]; then
  echo "FAIL: set IRONKEEPER_BIN to an executable Linux test-seam build" >&2
  exit 2
fi
if ! strings "$BIN" | grep -q 'IRONKEEPER_FIXTURE_AUTHORITY'; then
  echo "FAIL: the binary is not a test-seam build (fixture authority absent)" >&2
  exit 2
fi
if [ "$(id -u)" -ne 0 ]; then
  echo "FAIL: an invocation-owned loop fixture requires root" >&2
  exit 2
fi

STATE=$(mktemp -d /var/lib/irk-w1-receipt.XXXXXX) || exit 2
LOOP=""
JOB=job-20261214T000000Z-9001
cleanup() {
  if [ -n "$LOOP" ]; then losetup -d "$LOOP" 2>/dev/null || true; fi
  if [ "${IRONKEEPER_KEEP_STATE:-0}" != "1" ]; then rm -rf "$STATE"; fi
}
trap cleanup EXIT

truncate -s 8M "$STATE/fixture.img" || exit 2
LOOP=$(losetup --find --show "$STATE/fixture.img") || exit 2
NAME=${LOOP#/dev/}
KEY=$(cat "/sys/block/$NAME/dev") || exit 2
REG=$(cat "/sys/block/$NAME/diskseq") || exit 2

JDIR="$STATE/jobs/$JOB"
mkdir -p "$JDIR" || exit 2
cat > "$JDIR/job.json" <<JSON
{
  "schema_version": 1,
  "job_id": "$JOB",
  "state": "accepted",
  "state_reason": "w1 receipt-composition regression",
  "operation": "sas_diagnostics",
  "profile": "sas-used-v1",
  "allow_wake": true,
  "attempt": 1,
  "device": {
    "key": "$KEY",
    "registration": "$REG",
    "wwn": "",
    "serial": "",
    "model": "",
    "capacity_bytes": "8388608"
  },
  "supervision": {
    "worker_pid": 0,
    "worker_start_ticks": "",
    "supervisor": "ironkeeper-service",
    "unit": "",
    "invocation_id": "",
    "boot_id": ""
  },
  "created_at": "2026-12-14T00:00:00Z",
  "updated_at": "2026-12-14T00:00:00Z",
  "terminal_at": ""
}
JSON
cat > "$JDIR/manifest.json" <<JSON
{
  "schema_version": 1,
  "subject": "$KEY",
  "registration": "$REG",
  "campaign_id": "$JOB",
  "profile": "sas-used-v1",
  "authorized": "true",
  "operation": "sas_diagnostics",
  "policy_version": "irk-ownership-policy-1",
  "wwn": "",
  "serial": ""
}
JSON

set +e
IRONKEEPER_FIXTURE_AUTHORITY="$NAME" "$BIN" service-worker --job "$JDIR" \
  > "$STATE/worker.out" 2> "$STATE/worker.err"
RC=$?
set -e

echo "worker_rc=$RC"
echo "fixture=$LOOP key=$KEY registration=$REG"
echo "--- worker stderr ---"
sed -n '1,80p' "$STATE/worker.err"
echo "--- terminal receipt ---"
if [ ! -f "$JDIR/terminal.json" ]; then
  echo "FAIL: no terminal receipt was published" >&2
  exit 1
fi
if [ "$RC" -eq 139 ]; then
  echo "FAIL: the worker died with SIGSEGV before publishing its receipt" >&2
  exit 1
fi
if ! grep -q '"operation": "sas_diagnostics"' "$JDIR/terminal.json"; then
  echo "FAIL: the receipt does not state the diagnostic operation" >&2
  exit 1
fi
if ! grep -q "\"job_id\": \"$JOB\"" "$JDIR/terminal.json"; then
  echo "FAIL: the receipt does not state the job identity" >&2
  exit 1
fi
if ! grep -q '"execution"' "$JDIR/terminal.json"; then
  echo "FAIL: the receipt does not state the execution" >&2
  exit 1
fi
echo "PASS: the production receipt constructor published a truthful receipt"
