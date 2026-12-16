## CP01-CP08: the checkpoint publication and acknowledgement contract.
##
## These cases drive the PRODUCTION `durabilityOf` function directly. A test
## that reimplemented the rule would prove only that the reimplementation
## agrees with itself, which is exactly what the engineering rules forbid, so
## the real function is the subject here.
##
## What the contract requires, and each case below exercises one clause of it:
## the receipt must state an acknowledgement, the coverage it acknowledges must
## be the coverage this checkpoint states, it must NAME the publication it
## acknowledged, the checkpoint's own identity must have been computed from the
## bytes on disk, and the two identities must be the same publication. Equal
## coverage is never accepted in place of equal identity, because a periodic
## checkpoint and a terminal one can cover the same bytes and still be two
## different publications of which only one was acknowledged.
import std/json
import ironkeeper/service/[checkpoint, state]

var passed = 0
var failures = 0

proc expect(name, want: string; got: tuple[status, reason: string]) =
  if got.status != want:
    echo "FAIL ", name, " expected ", want, " got ", got.status,
         " (", got.reason, ")"
    inc failures
  else:
    echo "ok   ", name, " ", got.status
    inc passed

proc checkpointOf(digest: string): Checkpoint =
  ## A readable checkpoint whose identity is `digest`. The identity is passed in
  ## so a case can choose between "computed from the bytes" and "never
  ## computed", which the contract treats as different facts.
  Checkpoint(jobId: "job-synthetic-cp", attempt: 1, sequence: 4,
    deviceKey: "synthetic-device", registration: "synthetic-registration",
    deviceBootId: "synthetic-boot", capacityBytes: "900185481216",
    coveredBytes: "900185481216", nextOffset: "900185481216",
    complete: true, documentDigest: digest)

proc receiptOf(acknowledged: bool; covered, digest: string): JsonNode =
  ## A terminal receipt stating one checkpoint publication.
  var publication = newJObject()
  publication["acknowledged"] = %acknowledged
  if covered.len > 0:
    publication["covered_bytes"] = %covered
  if digest.len > 0:
    publication["publication_digest"] = %digest
  result = newJObject()
  result["checkpoint_publication"] = publication

block:
  ## CP01: the receipt acknowledges durability but names no publication, so the
  ## acknowledgement names no checkpoint and coverage is not accepted instead.
  expect("CP01", "unverified",
    durabilityOf(receiptOf(true, "900185481216", ""), true,
                 checkpointOf("ab12")))

block:
  ## CP03: the acknowledged identity is exactly the publication on disk.
  let cp = checkpointOf("ab12")
  expect("CP03", "acknowledged",
    durabilityOf(receiptOf(true, cp.coveredBytes, cp.documentDigest), true, cp))

block:
  ## CP04: equal coverage, different publication. This is the case a
  ## coverage-only rule would wrongly accept.
  let cp = checkpointOf("ab12")
  expect("CP04", "unverified",
    durabilityOf(receiptOf(true, cp.coveredBytes, "ffff"), true, cp))

block:
  ## CP05: the checkpoint's own identity was never computed from its bytes, so
  ## it cannot be the publication any receipt acknowledges.
  let cp = checkpointOf("")
  expect("CP05", "unverified",
    durabilityOf(receiptOf(true, cp.coveredBytes, "ab12"), true, cp))

block:
  ## CP06: the receipt states the publication was NOT acknowledged durable. A
  ## stated negative is a failure, never an absence to be read as success.
  let cp = checkpointOf("ab12")
  expect("CP06", "failed",
    durabilityOf(receiptOf(false, cp.coveredBytes, cp.documentDigest), true, cp))

block:
  ## Guard: a readable file with no acknowledgement at all is not durable
  ## evidence. This is the distinction between "the file exists" and "the
  ## publication was acknowledged", which the whole contract exists to keep.
  expect("CP-GUARD-unacknowledged", "unverified",
    durabilityOf(newJObject(), false, checkpointOf("ab12")))

block:
  ## CP02: a valid publication identity is visible and is derived from the
  ## published bytes, so a projection can SHOW it rather than guess it. The
  ## coverage the document publishes must be the coverage the identity was
  ## computed over, or the visible digest names some other publication.
  let cp = checkpointOf("ab12")
  let digest = publicationDigest(cp)
  let visible = checkpointDocument(cp)["coverage"]["covered_bytes"].getStr
  if digest.len == 64 and visible == cp.coveredBytes:
    echo "ok   CP02 identity visible ", digest[0 .. 11], " over coverage ", visible
    inc passed
  else:
    echo "FAIL CP02 digest len ", digest.len, " visible coverage ", visible
    inc failures

block:
  ## CP08: the published bytes ARE the identity. A checkpoint read back from
  ## its own serialized bytes must reproduce those bytes exactly and compute
  ## the same publication identity; otherwise the writer and a reader would
  ## disagree about which publication a receipt acknowledged, and the
  ## acknowledgement could never be bound to a file.
  let cp = checkpointOf("ab12")
  let bytes = checkpointBytes(cp)
  let digest = publicationDigest(cp)
  let parsed = parseCheckpoint(parseJson(bytes))
  if not parsed.ok:
    echo "FAIL CP08 the published bytes did not parse back: ", parsed.reason
    inc failures
  elif checkpointBytes(parsed.checkpoint) != bytes:
    echo "FAIL CP08 the read-back bytes differ from the published bytes"
    inc failures
  elif publicationDigest(parsed.checkpoint) != digest:
    echo "FAIL CP08 the read-back identity differs from the published identity"
    inc failures
  else:
    echo "ok   CP08 byte-identical round trip, identity ", digest[0 .. 11]
    inc passed

proc fullCheckpoint(): Checkpoint =
  ## A checkpoint that states EVERY identity the binding compares. This exists
  ## so the CP07 refusal can only be caused by the identity that is made
  ## foreign: a checkpoint missing other members would be refused for absence
  ## and would prove nothing about identity conservation.
  Checkpoint(jobId: "job-synthetic-cp", attempt: 2, sequence: 7,
    deviceKey: "synthetic-device", registration: "synthetic-registration",
    deviceBootId: "synthetic-boot", capacityBytes: "900185481216",
    alignmentObserved: false, alignmentBytes: "",
    coveredBytes: "900185481216", nextOffset: "900185481216",
    complete: true, readErrors: "0", coverageSource: "reader",
    manifest: "/synthetic/manifest.json", manifestDigest: "manifest-digest",
    authorityDocument: "synthetic-authority",
    authorityDigest: "authority-digest",
    authorityExpiresAt: "2026-01-01T00:00:00Z",
    executablePath: "/synthetic/ironkeeper", executableDigest: "exe-digest",
    unit: "irk-synthetic-worker.service", invocationId: "synthetic-invocation",
    workerBootId: "synthetic-boot", workerPid: 4242,
    workerStartTicks: "1000", stage: "scanning",
    startedAt: "2026-01-01T00:00:00Z", observedAt: "2026-01-01T00:10:00Z",
    documentDigest: "published-digest")

proc bindingOf(): CheckpointBinding =
  ## The identities the service holds for the synthetic job above.
  CheckpointBinding(jobId: "job-synthetic-cp", attempt: 2,
    deviceKey: "synthetic-device", registration: "synthetic-registration",
    deviceBootId: "synthetic-boot", capacityBytes: "900185481216",
    authorityDigest: "authority-digest",
    manifestPath: "/synthetic/manifest.json", manifestDigest: "manifest-digest",
    workerUnit: "irk-synthetic-worker.service",
    invocationId: "synthetic-invocation", workerBootId: "synthetic-boot",
    executableDigest: "exe-digest")

block:
  ## CP07: a checkpoint bound to a FOREIGN job must be refused. The same
  ## checkpoint is first shown to pass against its own binding, because
  ## without that positive control a refusal could be caused by any other
  ## member being empty rather than by the foreign identity - absence is
  ## neither a match nor a mismatch, and the contract refuses it either way.
  let cp = fullCheckpoint()
  let own = conservesIdentity(cp, bindingOf())
  var foreignBinding = bindingOf()
  foreignBinding.jobId = "job-other-cp"
  let foreign = conservesIdentity(cp, foreignBinding)
  if not own.ok:
    echo "FAIL CP07 the positive control refused its own binding: ", own.reason
    inc failures
  elif foreign.ok:
    echo "FAIL CP07 a foreign job identity was accepted as this job's coverage"
    inc failures
  else:
    echo "ok   CP07 foreign identity refused, own identity accepted"
    inc passed

echo "passed: ", passed
echo "failed: ", failures
if failures > 0:
  quit(1)
