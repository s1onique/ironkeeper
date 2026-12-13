## The crash-durable checkpoint of a running attestation.
##
## ## Why a second artefact and not a bigger progress snapshot
##
## `progress.json` is the **live** snapshot the dashboard reads. It is
## published every few seconds, it is atomically replaced, and it is not
## synchronised: a human reads it, and a human is not a crash.
##
## A **checkpoint** is the record a *restart* reads. It has to survive a power
## loss, it has to be exactly restartable-to-a-boundary, and it must never
## claim a byte that was not read. It is therefore published on its own
## schedule (~30 s and at every terminal boundary), through a temporary file
## in the same directory, with the file and the containing directory
## synchronised before the publication is reported as complete.
##
## ## What it refuses to say
##
##   * It never reports a covered byte range larger than the bytes the reader
##     really returned.
##   * It never reports an alignment it did not observe. `alignment_observed`
##     distinguishes "the transfer geometry is known" from "it is not", which
##     is a fact about the observation and not a zero.
##   * It never turns a missing value into a zero: a field that was not
##     observed is the empty string.
##
## The module owns the document and its durable publication. It opens no
## device and decides nothing about the medium.

import std/[json, os, strutils]

from ironkeeper/service/atomic import publishDurable, readJsonDocument,
  readBounded, textField, syncFile, syncDirectory
from ironkeeper/json/strictjson import parseStrict
from ironkeeper/storage/evidence import sha256Hex

const
  CheckpointFileName* = "checkpoint.json"
    ## The durable checkpoint of one job directory.
  CheckpointSchemaVersion* = 1
  CheckpointLimitBytes* = 64 * 1024
    ## The largest checkpoint the service reads back.
  CheckpointIntervalSeconds* = 30
    ## How often a running worker publishes a durable checkpoint.

type
  Checkpoint* = object
    ## The durable state of one attempt of one job.
    jobId*: string
    attempt*: int
      ## The attempt number of the worker that wrote it.
    sequence*: int
      ## A monotonic checkpoint sequence, so a reader can order two
      ## checkpoints of the same job without trusting a wall clock.
    deviceKey*: string
    registration*: string
    deviceBootId*: string
      ## The boot identity the device registration was observed on.
    capacityBytes*: string
    alignmentBytes*: string
      ## The observed transfer alignment, or the empty string when the
      ## observation did not report one.
    alignmentObserved*: bool
    coveredBytes*: string
      ## The contiguous byte range from `0` that was successfully read.
    nextOffset*: string
      ## The aligned offset the reader would continue from. It is never
      ## greater than `coveredBytes`.
    complete*: bool
      ## True only when the covered range is the exact capacity.
    readErrors*: string
      ## The read-error observations the reader reported, or empty.
    coverageSource*: string
      ## Where the coverage came from. `terminal_outcome` states that the
      ## final reader outcome of the attempt is the source, and
      ## `last_observed_progress` states that the run produced no outcome at
      ## all, so the last observed coverage is the only truthful one. A reader
      ## that imports coverage must be able to tell the two apart.
    manifest*: string
    manifestDigest*: string
      ## The identity of the frozen evidence the attempt started from.
    authorityDocument*: string
    authorityDigest*: string
    authorityExpiresAt*: string
    executablePath*: string
    executableDigest*: string
    unit*: string
    invocationId*: string
    workerBootId*: string
    workerPid*: int
    workerStartTicks*: string
    stage*: string
    startedAt*: string
    observedAt*: string
    documentDigest*: string
      ## The SHA-256 of the **exact bytes** of the publication this checkpoint
      ## was read from.
      ##
      ## It is never parsed from the document: it is computed over the bytes a
      ## reader actually read, so it names one publication and not merely one
      ## set of numbers. Two checkpoints that cover the same number of bytes
      ## are two publications and therefore carry two digests, which is what
      ## lets a terminal acknowledgement be bound to **this** checkpoint
      ## instead of to any checkpoint of that coverage. A checkpoint that was
      ## not read from bytes carries the empty digest, and the empty digest
      ## never confirms anything.

func checkpointPath*(jobDirectory: string): string =
  ## The durable checkpoint of one job directory.
  jobDirectory / CheckpointFileName

proc checkpointDocument*(checkpoint: Checkpoint): JsonNode =
  ## The durable document of one checkpoint.
  var root = newJObject()
  root["schema_version"] = newJInt(CheckpointSchemaVersion)
  root["job_id"] = newJString(checkpoint.jobId)
  root["attempt"] = newJInt(checkpoint.attempt)
  root["sequence"] = newJInt(checkpoint.sequence)
  root["device"] = newJObject()
  root["device"]["key"] = newJString(checkpoint.deviceKey)
  root["device"]["registration"] = newJString(checkpoint.registration)
  root["device"]["boot_id"] = newJString(checkpoint.deviceBootId)
  root["device"]["capacity_bytes"] = newJString(checkpoint.capacityBytes)
  root["geometry"] = newJObject()
  root["geometry"]["alignment_bytes"] = newJString(checkpoint.alignmentBytes)
  root["geometry"]["alignment_observed"] = newJBool(checkpoint.alignmentObserved)
  root["geometry"]["next_offset"] = newJString(checkpoint.nextOffset)
  root["coverage"] = newJObject()
  root["coverage"]["contiguous_from"] = newJString("0")
  root["coverage"]["covered_bytes"] = newJString(checkpoint.coveredBytes)
  root["coverage"]["complete"] = newJBool(checkpoint.complete)
  root["read_errors"] = newJString(checkpoint.readErrors)
  root["coverage_source"] = newJString(checkpoint.coverageSource)
  root["baseline"] = newJObject()
  root["baseline"]["manifest"] = newJString(checkpoint.manifest)
  root["baseline"]["manifest_digest"] = newJString(checkpoint.manifestDigest)
  root["authority"] = newJObject()
  root["authority"]["document"] = newJString(checkpoint.authorityDocument)
  root["authority"]["digest"] = newJString(checkpoint.authorityDigest)
  root["authority"]["expires_at"] = newJString(checkpoint.authorityExpiresAt)
  root["executable"] = newJObject()
  root["executable"]["path"] = newJString(checkpoint.executablePath)
  root["executable"]["digest"] = newJString(checkpoint.executableDigest)
  root["worker"] = newJObject()
  root["worker"]["unit"] = newJString(checkpoint.unit)
  root["worker"]["invocation_id"] = newJString(checkpoint.invocationId)
  root["worker"]["boot_id"] = newJString(checkpoint.workerBootId)
  root["worker"]["pid"] = newJInt(checkpoint.workerPid)
  root["worker"]["start_ticks"] = newJString(checkpoint.workerStartTicks)
  root["stage"] = newJString(checkpoint.stage)
  root["started_at"] = newJString(checkpoint.startedAt)
  root["observed_at"] = newJString(checkpoint.observedAt)
  root

func checkpointBytes*(checkpoint: Checkpoint): string =
  ## The exact bytes one checkpoint publication writes.
  ##
  ## The publisher and a reader that wants to name the publication derive the
  ## identity from the same bytes: the writer's digest and the reader's digest
  ## agree only when the reader read what the writer wrote.
  checkpoint.checkpointDocument.pretty(2) & "\n"

func publicationDigest*(checkpoint: Checkpoint): string =
  ## The identity of one checkpoint publication.
  ##
  ## A digest is an integrity check over the published bytes. It names the
  ## publication; it is not proof of provenance and it does not authenticate
  ## the writer.
  sha256Hex(checkpointBytes(checkpoint))

proc parseCheckpoint*(node: JsonNode):
                      tuple[ok: bool, checkpoint: Checkpoint, reason: string] =
  ## Read a checkpoint document back.
  ##
  ## A document without a job identity, a sequence or a coverage value is
  ## refused: a checkpoint that cannot be ordered or cannot say what it
  ## covers is not a checkpoint, and reading it as an empty one would invent
  ## a completed coverage of nothing.
  if node.kind != JObject:
    return (false, Checkpoint(), "the checkpoint is not a JSON object")
  var checkpoint = Checkpoint()
  checkpoint.jobId = textField(node, "job_id")
  if checkpoint.jobId.len == 0:
    return (false, Checkpoint(), "the checkpoint names no job identity")
  if not node.hasKey("sequence") or node["sequence"].kind != JInt:
    return (false, Checkpoint(), "the checkpoint carries no sequence")
  checkpoint.sequence = node["sequence"].getInt
  if checkpoint.sequence <= 0:
    return (false, Checkpoint(), "the checkpoint sequence is not positive")
  if node.hasKey("attempt") and node["attempt"].kind == JInt:
    checkpoint.attempt = node["attempt"].getInt
  if node.hasKey("device") and node["device"].kind == JObject:
    checkpoint.deviceKey = textField(node["device"], "key")
    checkpoint.registration = textField(node["device"], "registration")
    checkpoint.deviceBootId = textField(node["device"], "boot_id")
    checkpoint.capacityBytes = textField(node["device"], "capacity_bytes")
  if node.hasKey("geometry") and node["geometry"].kind == JObject:
    checkpoint.alignmentBytes = textField(node["geometry"], "alignment_bytes")
    checkpoint.nextOffset = textField(node["geometry"], "next_offset")
    if node["geometry"].hasKey("alignment_observed") and
       node["geometry"]["alignment_observed"].kind == JBool:
      checkpoint.alignmentObserved =
        node["geometry"]["alignment_observed"].getBool
  if node.hasKey("coverage") and node["coverage"].kind == JObject:
    checkpoint.coveredBytes = textField(node["coverage"], "covered_bytes")
    if node["coverage"].hasKey("complete") and
       node["coverage"]["complete"].kind == JBool:
      checkpoint.complete = node["coverage"]["complete"].getBool
  if checkpoint.coveredBytes.len == 0:
    return (false, Checkpoint(), "the checkpoint claims no covered range")
  if checkpoint.nextOffset.len == 0:
    return (false, Checkpoint(),
      "the checkpoint carries no next offset, so it cannot be continued")
  try:
    if parseBiggestUInt(checkpoint.nextOffset) >
       parseBiggestUInt(checkpoint.coveredBytes):
      return (false, Checkpoint(), "the checkpoint promises a next offset " &
        "beyond the bytes that were read")
    if checkpoint.capacityBytes.len > 0 and
       parseBiggestUInt(checkpoint.coveredBytes) >
         parseBiggestUInt(checkpoint.capacityBytes):
      return (false, Checkpoint(), "the checkpoint claims more coverage " &
        "than the device capacity")
  except ValueError:
    return (false, Checkpoint(),
      "the checkpoint carries a non-numeric extent")
  checkpoint.readErrors = textField(node, "read_errors")
  checkpoint.coverageSource = textField(node, "coverage_source")
  if node.hasKey("baseline") and node["baseline"].kind == JObject:
    checkpoint.manifest = textField(node["baseline"], "manifest")
    checkpoint.manifestDigest = textField(node["baseline"], "manifest_digest")
  if node.hasKey("authority") and node["authority"].kind == JObject:
    checkpoint.authorityDocument = textField(node["authority"], "document")
    checkpoint.authorityDigest = textField(node["authority"], "digest")
    checkpoint.authorityExpiresAt = textField(node["authority"], "expires_at")
  if node.hasKey("executable") and node["executable"].kind == JObject:
    checkpoint.executablePath = textField(node["executable"], "path")
    checkpoint.executableDigest = textField(node["executable"], "digest")
  if node.hasKey("worker") and node["worker"].kind == JObject:
    checkpoint.unit = textField(node["worker"], "unit")
    checkpoint.invocationId = textField(node["worker"], "invocation_id")
    checkpoint.workerBootId = textField(node["worker"], "boot_id")
    if node["worker"].hasKey("pid") and node["worker"]["pid"].kind == JInt:
      checkpoint.workerPid = node["worker"]["pid"].getInt
    checkpoint.workerStartTicks = textField(node["worker"], "start_ticks")
  checkpoint.stage = textField(node, "stage")
  checkpoint.startedAt = textField(node, "started_at")
  checkpoint.observedAt = textField(node, "observed_at")
  (true, checkpoint, "")

proc publishCheckpoint*(path: string, checkpoint: Checkpoint):
                        tuple[ok: bool, reason: string] =
  ## Publish a checkpoint durably.
  ##
  ## The publication is reported complete only after the file and its
  ## directory were synchronised. A caller that is told `ok` may treat the
  ## coverage as durable; a caller that is told otherwise **must not** report
  ## an advancement.
  if checkpoint.jobId.len == 0:
    return (false, "a checkpoint without a job identity is not published")
  if checkpoint.sequence <= 0:
    return (false, "a checkpoint without a sequence is not published")
  publishDurable(path, checkpoint.checkpointBytes)

type
  CheckpointBinding* = object
    ## Everything a recovered checkpoint has to agree with before its coverage
    ## may be adopted as this job's.
    ##
    ## Every field is an identity the service already holds durably for the
    ## job: the job and its attempt, the device and the boot it was registered
    ## on, its capacity, the maintenance authority, the frozen manifest, the
    ## worker that was submitted and the executable it was pinned to. A
    ## checkpoint that cannot be bound to **all** of them is not this job's
    ## coverage. An empty field here means "the service has nothing to
    ## compare", never "anything is acceptable".
    jobId*: string
    attempt*: int
      ## The attempt the job is on. Zero means the binding states no attempt,
      ## and then the checkpoint's attempt cannot be confirmed.
    deviceKey*: string
    registration*: string
    deviceBootId*: string
    capacityBytes*: string
    authorityDigest*: string
    manifestPath*: string
    manifestDigest*: string
    workerUnit*: string
    invocationId*: string
    workerBootId*: string
    executableDigest*: string

func coverageConsistent*(checkpoint: Checkpoint):
                         tuple[ok: bool, reason: string] =
  ## Whether the coverage and the geometry agree with the completeness the
  ## checkpoint states.
  ##
  ## A checkpoint that claims `complete` without covering the capacity, or
  ## whose next offset is not a multiple of the alignment it says it observed,
  ## is internally inconsistent. Its numbers are not evidence of anything, so
  ## it is refused rather than partially trusted.
  var covered = 0'u64
  var capacity = 0'u64
  var nextOffset = 0'u64
  try:
    covered = parseBiggestUInt(checkpoint.coveredBytes)
    if checkpoint.capacityBytes.len > 0:
      capacity = parseBiggestUInt(checkpoint.capacityBytes)
    nextOffset = parseBiggestUInt(checkpoint.nextOffset)
  except ValueError:
    return (false, "the checkpoint carries a non-numeric extent")
  if checkpoint.complete:
    if capacity == 0'u64:
      return (false, "the checkpoint claims a complete coverage but states " &
        "no capacity, so completeness cannot be confirmed")
    if covered != capacity:
      return (false, "the checkpoint claims a complete coverage of " &
        $covered & " bytes of a capacity of " & $capacity)
  elif capacity > 0'u64 and covered >= capacity:
    return (false, "the checkpoint states an incomplete coverage of " &
      $covered & " bytes that is not smaller than the capacity " & $capacity)
  if nextOffset > covered:
    return (false, "the checkpoint names a next offset of " & $nextOffset &
      " bytes beyond the " & $covered & " bytes it covers")
  if checkpoint.alignmentObserved:
    if checkpoint.alignmentBytes.len == 0:
      return (false, "the checkpoint claims an observed alignment and states " &
        "no alignment value")
    var alignment = 0'u64
    try:
      alignment = parseBiggestUInt(checkpoint.alignmentBytes)
    except ValueError:
      return (false, "the checkpoint carries a non-numeric alignment")
    if alignment == 0'u64 or nextOffset mod alignment != 0'u64:
      return (false, "the checkpoint names a next offset of " & $nextOffset &
        " bytes that is not a multiple of the alignment " &
        checkpoint.alignmentBytes & " bytes it says it observed")
  elif checkpoint.alignmentBytes.len > 0:
    return (false, "the checkpoint states an alignment of " &
      checkpoint.alignmentBytes & " bytes as not observed")
  (true, "")

proc conservesIdentity*(checkpoint: Checkpoint, binding: CheckpointBinding):
                        tuple[ok: bool, reason: string] =
  ## Whether a checkpoint may be imported as the coverage of **this** job.
  ##
  ## A checkpoint is the durable state of one attempt of one job, and the only
  ## reason to read it is to conserve that attempt's coverage. It therefore has
  ## to agree with every identity the service holds: the job and attempt, the
  ## medium, its registration **and the boot it was registered on**, its
  ## capacity, the maintenance authority, the frozen manifest and its digest,
  ## the submitted worker and its systemd invocation, and the pinned
  ## executable.
  ##
  ## Absence is neither a match nor a mismatch: a field the checkpoint does not
  ## state cannot confirm the binding, so the checkpoint is refused rather
  ## than trusted. That is the difference between "the identity agrees" and
  ## "nobody checked" - and it is why an unbound historical checkpoint stays
  ## evidence without becoming resume authority.
  let consistency = coverageConsistent(checkpoint)
  if not consistency.ok:
    return consistency
  template agree(label, observed, expected: string) =
    block:
      if observed.len == 0:
        return (false, "the checkpoint states no " & label &
          ", so it cannot establish the identity of this job")
      if expected.len == 0:
        return (false, "the service holds no " & label &
          " for this job, so the checkpoint's " & label &
          " cannot be confirmed")
      if observed != expected:
        let disagreement = "the checkpoint names the " & label & " \"" &
          observed & "\" and not \"" & expected & "\""
        return (false, disagreement)
  if binding.attempt <= 0:
    return (false, "the binding states no attempt, so the checkpoint's " &
      "attempt cannot be confirmed")
  if checkpoint.attempt != binding.attempt:
    return (false, "the checkpoint is the attempt " & $checkpoint.attempt &
      " and not the attempt " & $binding.attempt)
  agree("job identity", checkpoint.jobId, binding.jobId)
  agree("medium", checkpoint.deviceKey, binding.deviceKey)
  agree("registration", checkpoint.registration, binding.registration)
  agree("device boot identity", checkpoint.deviceBootId, binding.deviceBootId)
  agree("capacity", checkpoint.capacityBytes, binding.capacityBytes)
  agree("authority digest", checkpoint.authorityDigest, binding.authorityDigest)
  agree("baseline", checkpoint.manifest, binding.manifestPath)
  agree("baseline digest", checkpoint.manifestDigest, binding.manifestDigest)
  agree("worker unit", checkpoint.unit, binding.workerUnit)
  agree("worker invocation", checkpoint.invocationId, binding.invocationId)
  agree("worker boot identity", checkpoint.workerBootId, binding.workerBootId)
  agree("pinned executable digest", checkpoint.executableDigest,
        binding.executableDigest)
  (true, "")

proc readCheckpoint*(path: string):
                     tuple[ok: bool, checkpoint: Checkpoint, reason: string]

proc adoptRecoveredCheckpoint*(path: string):
                               tuple[ok: bool, checkpoint: Checkpoint,
                                     reason: string, observation: string] =
  ## Read the checkpoint left behind by an attempt whose worker is known
  ## **absent**, and make its publication durable before its coverage is
  ## adopted.
  ##
  ## ## Why a visible checkpoint is not yet a durable one
  ##
  ## A checkpoint becomes visible when its temporary file is renamed onto the
  ## destination name. If the directory was not synchronised **after** that
  ## rename - or if the process died between the two - the name exists in the
  ## running kernel and may not exist after a crash. Reporting that coverage
  ## as acknowledged durable coverage would claim a restart boundary the medium
  ## never received.
  ##
  ## The reconciliation therefore synchronises the recovered file and its
  ## containing directory itself, and only then adopts the coverage. What it
  ## establishes is reported as an observation of **this** reconciliation: it
  ## is not retrospective success of the original publication, and the original
  ## publication stays unacknowledged history.
  ##
  ## Nothing is resumed here. The caller decides what an adopted checkpoint
  ## means, and no caller resumes an operation automatically.
  let read = readCheckpoint(path)
  if not read.ok:
    return (false, Checkpoint(), read.reason, "")
  if not syncFile(path):
    return (false, read.checkpoint,
            "the recovered checkpoint " & path & " could not be synchronised, " &
            "so its coverage is not adopted", "")
  let directory = parentDir(path)
  if directory.len == 0 or not syncDirectory(directory):
    return (false, read.checkpoint,
            "the directory of the recovered checkpoint " & path &
            " could not be synchronised, so its coverage is not adopted", "")
  (true, read.checkpoint, "",
   "the reconciliation synchronised the recovered checkpoint and its " &
     "directory; the durability is established now and is not a " &
     "retrospective acknowledgement of the original publication")

proc readCheckpoint*(path: string):
                     tuple[ok: bool, checkpoint: Checkpoint, reason: string] =
  ## Read the durable checkpoint of one job directory.
  ##
  ## The bytes are read **once** and the publication identity is computed over
  ## exactly those bytes, so the digest a caller compares against an
  ## acknowledgement names the publication that produced the fields the
  ## caller is about to use. Reading the file twice would let a replacement
  ## between the two reads lend one publication's identity to another's
  ## coverage.
  if not fileExists(path):
    return (false, Checkpoint(), "the job has no durable checkpoint")
  let read = readBounded(path, CheckpointLimitBytes)
  if not read.ok:
    return (false, Checkpoint(), read.reason)
  let parsed = parseStrict(read.text)
  if not parsed.ok:
    return (false, Checkpoint(), "the checkpoint " & path &
      " was rejected by the strict reader: " & parsed.error.message)
  let decoded = parseCheckpoint(parsed.node)
  if not decoded.ok:
    return decoded
  var checkpoint = decoded.checkpoint
  checkpoint.documentDigest = sha256Hex(read.text)
  (true, checkpoint, "")

