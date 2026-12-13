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
  textField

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
  publishDurable(path, checkpoint.checkpointDocument.pretty(2) & "\n")

proc readCheckpoint*(path: string):
                     tuple[ok: bool, checkpoint: Checkpoint, reason: string] =
  ## Read the durable checkpoint of one job directory.
  if not fileExists(path):
    return (false, Checkpoint(), "the job has no durable checkpoint")
  let read = readJsonDocument(path, CheckpointLimitBytes)
  if not read.ok:
    return (false, Checkpoint(), read.reason)
  parseCheckpoint(read.node)

