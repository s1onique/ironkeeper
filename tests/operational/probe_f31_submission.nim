## F31 probe: reproduce the malformed durable submission defect through the real
## `readSubmission` ingestion path, in an invocation-owned synthetic job directory.
##
## A durable record that names a job but omits a required member must be reported
## as a *malformed* record with a reason - never as an absent one, and never as a
## process-terminating key error.
import std/[json, os]
import ironkeeper/service/submission

let dir = "/tmp/f31-probe-" & $getCurrentProcessId()
createDir(dir)

proc writeRecord(name: string, body: string) =
  writeFile(dir / name, body)

# 1. missing manifest, submission present
writeRecord("submission.json",
  """{"job_id":"job-f31","submission":{"state":"pending"}}""" & "\n")
let missingManifest = readSubmission(dir)
echo "missing-manifest: ok=", missingManifest.ok,
  " reason=", missingManifest.reason

# 2. missing submission member
writeRecord("submission.json", """{"job_id":"job-f31","manifest":{}}""" & "\n")
let missingSubmission = readSubmission(dir)
echo "missing-submission: ok=", missingSubmission.ok,
  " reason=", missingSubmission.reason

# 3. a wrongly-shaped member is not an absent one
writeRecord("submission.json",
  """{"job_id":"job-f31","manifest":"not-a-document","submission":{"state":"pending"}}""" & "\n")
let wrongShape = readSubmission(dir)
echo "wrong-shape: ok=", wrongShape.ok, " reason=", wrongShape.reason

# 4. a well-formed record still reads
writeRecord("submission.json",
  """{"job_id":"job-f31","manifest":{"path":"/m","digest":"d"},"authority":{},"executable":{},"source":{},"submission":{"state":"pending"}}""" & "\n")
let valid = readSubmission(dir)
echo "valid: ok=", valid.ok, " job=", valid.record.jobId,
  " state=", $valid.record.state, " reason=", valid.reason

removeDir(dir)
echo "F31-PROBE-COMPLETED"
