## F31 probe: the durable-submission recovery contract, as ASSERTED witnesses.
##
## Every case drives the production `readSubmission()` ingestion path in an
## invocation-owned synthetic job directory and *asserts* the expected outcome.
## A print statement is not an oracle: the probe exits non-zero when the observed
## behaviour contradicts the proposition, so a regression cannot pass as a
## transcript that merely looks complete.
##
## Fixture isolation: each case changes exactly ONE member of an otherwise valid
## record. The earlier `{"job_id":"job-f31","manifest":{}}` fixture claimed to
## isolate the missing `submission` member while the missing `authority` member
## was encountered first, so it exercised the wrong property.
import std/[json, os, strutils]
import ironkeeper/service/submission

var passed = 0
var failed = 0

proc check(ident, statement: string, ok: bool, detail: string) =
  if ok:
    echo "ok   ", ident, "  ", statement
    inc passed
  else:
    echo "FAIL ", ident, "  ", statement, " [", detail, "]"
    inc failed

let root = "/tmp/f31-probe-" & $getCurrentProcessId()
createDir(root)

var sequence = 0

proc fresh(): string =
  ## A new, empty job directory: the only state a case may inherit.
  inc sequence
  result = root / ("case-" & $sequence)
  createDir(result)

proc writeRecord(directory, body: string) =
  writeFile(directory / "submission.json", body & "\n")

proc validRecord(jobId: string): JsonNode =
  ## The shape the producer writes, built member by member so a case can remove
  ## or mistype exactly one of them.
  %*{
    "job_id": jobId,
    "request_identity": "synthetic-request-" & jobId,
    "manifest": {"path": "/synthetic/manifest.json", "digest": "aaaa"},
    "authority": {"document": "/synthetic/authority.json", "digest": "bbbb",
                  "expires_at": "2026-01-01T00:00:00Z"},
    "executable": {"path": "/synthetic/ironkeeper", "digest": "cccc"},
    "source": {"commit": "0000000", "build_variant": "production"},
    "submission": {"state": "pending", "invocation_id": "synthetic-invocation",
                   "boot_id": "synthetic-boot"}
  }

proc readOf(directory: string): tuple[ok: bool, record: SubmissionRecord,
                                      reason: string] =
  readSubmission(directory)

# ---- F31-R01: a genuinely absent durable submission is identified correctly ----
block:
  let directory = fresh()
  let read = readOf(directory)
  check("F31-R01", "an absent durable submission is reported absent",
        (not read.ok) and read.reason.len > 0 and
          not read.reason.contains("malformed"),
        "ok=" & $read.ok & " reason=" & read.reason)

# ---- F31-R02: a malformed submission is distinguished from absence -------------
block:
  let directory = fresh()
  writeRecord(directory, """{"job_id":"job-f31-r02"}""")
  let read = readOf(directory)
  check("F31-R02", "a malformed record is reported malformed, not absent",
        (not read.ok) and read.reason.contains("malformed") and
          read.reason.contains("manifest"),
        read.reason)

# ---- F31-R03: a wrong root type produces the correct refusal -------------------
block:
  let directory = fresh()
  writeRecord(directory, """[]""")
  let read = readOf(directory)

# ---- F31-R03: a wrong root type produces the correct refusal -------------------
block:
  let directory = fresh()
  writeRecord(directory, """[]""")
  let read = readOf(directory)
  check("F31-R03", "a non-document root is refused as malformed",
        (not read.ok) and read.reason.contains("not a document"), read.reason)

# ---- F31-R04..R06: one missing member, everything else intact -----------------
for member in ["manifest", "authority", "submission"]:
  let directory = fresh()
  var document = validRecord("job-f31-missing-" & member)
  document.delete(member)
  writeRecord(directory, $document)
  let read = readOf(directory)
  check("F31-R" & (if member == "manifest": "04"
                   elif member == "authority": "05" else: "06"),
        "a record without its " & member & " member is refused as malformed",
        (not read.ok) and read.reason.contains("malformed") and
          read.reason.contains(member),
        read.reason)

# ---- F31-R07: a mistyped required member --------------------------------------
block:
  let directory = fresh()
  var document = validRecord("job-f31-r07")
  document["manifest"] = %"not-a-document"
  writeRecord(directory, $document)
  let read = readOf(directory)
  check("F31-R07", "a mistyped required member is refused, not stringified",
        (not read.ok) and read.reason.contains("manifest") and
          read.reason.contains("not a document"),
        read.reason)

# ---- F31-R12 (ingestion half): a valid isolated submission reads --------------
block:
  let directory = fresh()
  writeRecord(directory, $validRecord("job-f31-r12"))
  let read = readOf(directory)
  check("F31-R12a", "a valid isolated submission follows the authorized read path",
        read.ok and read.record.jobId == "job-f31-r12" and
          read.record.state == SubmissionState.ssPending and
          read.record.manifestPath == "/synthetic/manifest.json",
        "ok=" & $read.ok & " job=" & read.record.jobId & " reason=" & read.reason)

# ---- F31-R08/R09 (ingestion half): a malformed record is never adopted --------
block:
  let directory = fresh()
  var document = validRecord("job-f31-r08")
  document["executable"] = %[]
  writeRecord(directory, $document)
  let read = readOf(directory)
  check("F31-R08a",
        "a malformed record yields no record, so no claim, replay or recovery " &
          "decision can be derived from it",
        (not read.ok) and read.record.jobId.len == 0,
        "ok=" & $read.ok & " job=" & read.record.jobId & " reason=" & read.reason)

removeDir(root)
echo "passed: ", passed, "  failed: ", failed
if failed > 0:
  quit(1)
