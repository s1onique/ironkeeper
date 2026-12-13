## Focused witness for the durable state properties of the Ironkeeper service.
##
## It exercises the production modules (`jobs`, `atomic`) rather than a
## reimplementation: every property below is the one a worker and the daemon
## rely on. Run on the native host against the committed tree.
##
##   nim c -r --path:/root/irk-svc/src --path:<jschema> receipt-witness.nim

import std/[json, os, strutils, times]
import ironkeeper/service/jobs
import ironkeeper/service/atomic

var failures = 0
proc check(name: string, condition: bool, detail: string) =
  if condition:
    echo "PASS  ", name
  else:
    echo "FAIL  ", name, "  (", detail, ")"
    inc failures

let base = "/tmp/irk-state-witness-" & $getCurrentProcessId()
if dirExists(base):
  removeDir(base)
if not ensureDirectory(base):
  echo "FAIL  the witness directory could not be created"
  quit(1)

# 1. Everything a job is bound to survives the round trip.
var record = JobRecord(jobId: "job-20260101T000000Z-9701", state: jsAccepted,
  operatorIdentity: "uid:0 pid:4242",
  deviceKey: "8:144", deviceWwn: "naa.5000c50059ad07db",
  deviceSerial: "6XS362L10000B2399EB6", deviceModel: "ST9900805SS",
  registration: "18", capacityBytes: "900185481216",
  operation: "media_qualification",
  policyVersion: "irk-media-qualification-policy-1", profile: "sas-used",
  authorityPath: "maintenance-scope.json", authorityDigest: "digest-of-authority",
  authorityOperator: "lab", authorityExpiresAt: "2026-12-13T19:00:00Z",
  allowWake: true, sourceVersion: "0.1.0-dev", sourceCommit: "b7d9175",
  executablePath: "/usr/local/bin/ironkeeper", executableDigest: "exec-digest",
  servicePid: 4057195, workerPid: 4057999, workerStartTicks: "123456",
  supervisor: "ironkeeper-service", createdAt: utcNow(), updatedAt: utcNow())
check("record published", publishRecord(base, record), "")
let back = readRecord(base, record.jobId)
check("record read back", back.ok, back.reason)
check("binding: job identity", back.record.jobId == record.jobId, back.record.jobId)
check("binding: operator", back.record.operatorIdentity == record.operatorIdentity,
      back.record.operatorIdentity)
check("binding: device identity",
      back.record.deviceWwn == record.deviceWwn and
      back.record.deviceSerial == record.deviceSerial and
      back.record.deviceKey == record.deviceKey, back.record.deviceWwn)
check("binding: registration", back.record.registration == record.registration,
      back.record.registration)
check("binding: operation", back.record.operation == record.operation,
      back.record.operation)
check("binding: policy", back.record.policyVersion == record.policyVersion,
      back.record.policyVersion)
check("binding: authority",
      back.record.authorityPath == record.authorityPath and
      back.record.authorityDigest == record.authorityDigest,
      back.record.authorityPath)
check("binding: source identity",
      back.record.sourceCommit == record.sourceCommit, back.record.sourceCommit)
check("binding: executable digest",
      back.record.executableDigest == record.executableDigest,
      back.record.executableDigest)
check("binding: worker identity",
      back.record.workerPid == record.workerPid and
      back.record.workerStartTicks == record.workerStartTicks,
      $back.record.workerPid)

# 2. A progress snapshot is the measured coverage, and it is bounded.
var progress = newJObject()
progress["bytes_read"] = newJString("4194304")
progress["capacity_bytes"] = newJString("8388608")
progress["percent_basis_points"] = newJInt(5000)
check("progress published", publishProgress(base, record.jobId, progress), "")
let readBack = readProgress(base, record.jobId)
check("progress reflects the measured coverage",
      readBack.ok and readBack.progress.bytesRead == "4194304" and
      readBack.progress.percentBasisPoints == 5000, readBack.reason)
var huge = newJObject()
huge["bytes_read"] = newJString(repeat("9", ProgressLimitBytes + 1024))
discard publishProgress(base, record.jobId, huge)
let big = readProgress(base, record.jobId)
check("oversized snapshot refused rather than truncated", not big.ok, big.reason)
discard publishProgress(base, record.jobId, progress)

# 3. A terminal receipt is published once and the first one stands.
var receipt = newJObject()
receipt["verdict"] = newJString("PASS")
let first = publishTerminalOnce(base, record.jobId, receipt)
check("first receipt published", first.ok, first.reason)
var second = newJObject()
second["verdict"] = newJString("SECOND")
let again = publishTerminalOnce(base, record.jobId, second)
check("second receipt refused", not again.ok, again.reason)
let stored = readTerminal(base, record.jobId)
check("the first receipt still stands",
      stored.ok and textField(stored.node, "verdict") == "PASS",
      stored.reason)

# 4. Exclusivity is the kernel's: a claim without a receipt blocks publishing.
#    This is the property a check-then-act implementation cannot have.
let claimed = "job-20260101T000000Z-9702"
discard ensureDirectory(base / "jobs" / claimed)
var claimFile: File
check("claim file created",
      open(claimFile, base / "jobs" / claimed / "terminal.json.claim", fmWrite), "")
close(claimFile)
let blocked = publishTerminalOnce(base, claimed, receipt)
check("a pre-existing claim blocks publication", not blocked.ok, blocked.reason)

removeDir(base)
if failures > 0:
  echo "WITNESS FAILED: ", failures, " propert", (if failures == 1: "y" else: "ies")
  quit(1)
echo "WITNESS HELD: every durable-state property held"
