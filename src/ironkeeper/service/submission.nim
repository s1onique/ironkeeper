## The durable submission record of one job.
##
## ## Why the record precedes the unit
##
## A unit is created by systemd, outside this process. Between the moment a
## control plane decides to submit and the moment systemd answers, the
## control plane can die: the unit may exist, may not exist, or may exist
## without the control plane ever learning its invocation identity. A record
## written **before** the submission is the only thing that makes those three
## cases distinguishable afterwards.
##
## The record therefore carries, durably and before systemd is asked:
##
##   * the job identity and the **request identity** (a digest of the
##     normalized request), so the same request cannot be submitted twice;
##   * the normalized request itself, so an operator can read what was asked;
##   * the manifest and its digest, and the authority reference with its
##     digest, so the execution is bound to the evidence it was judged on;
##   * the intended **unit identity** and the **pinned executable** identity,
##     so reconciliation never has to guess either;
##   * the **submission state**, which distinguishes *pending* (published,
##     systemd not yet acknowledged), *submitted*, *rejected* and
##     *unresolved* (systemd returned without an error and the unit could not
##     be observed).
##
## ## Kernel exclusivity, not check-then-act
##
## The record is created with `O_CREAT|O_EXCL`, and the request index entry
## is created the same way. Two submissions of one job, or two submissions of
## one request, are therefore decided by the kernel: exactly one wins and the
## other is told that the identity is taken.

import std/[algorithm, json, os, strutils]

from ironkeeper/service/atomic import publishExclusive, publishDurable,
  readJsonDocument, textField
from ironkeeper/storage/evidence import sha256Hex

const
  SubmissionFileName* = "submission.json"
    ## The durable submission record of one job directory.
  SubmissionSchemaVersion* = 1
  SubmissionLimitBytes* = 256 * 1024
  RequestsDirectoryName* = "requests"
    ## The request index, one document per request identity.

type
  SubmissionState* = enum
    ## The durable state of one submission.
    ssPending = "pending"
      ## The intent was published and systemd has not acknowledged it yet.
    ssSubmitted = "submitted"
      ## systemd accepted the unit and its identity was read back.
    ssRejected = "rejected"
      ## systemd refused the submission. Nothing was started.
    ssUnresolved = "unresolved"
      ## `systemd-run` returned without an error and the unit's identity
      ## could not be observed. The outcome is unknown and must not be
      ## assumed absent.

  SubmissionRecord* = object
    ## The durable intent of one submission.
    jobId*: string
    requestIdentity*: string
      ## The digest of the normalized request.
    request*: JsonNode
      ## The normalized request document.
    operation*: string
    profile*: string
    deviceKey*: string
    registration*: string
    operatorIdentity*: string
    manifestPath*: string
    manifestDigest*: string
      ## The identity of the frozen manifest the worker will execute.
    evidenceSnapshot*: string
      ## The identity of the observation the request was judged on: the
      ## inventory instant and the authority digest.
    authorityDocument*: string
    authorityDigest*: string
    authorityExpiresAt*: string
    unit*: string
      ## The intended unit identity, recorded before it exists.
    slice*: string
    pinnedExecutable*: string
      ## The content-addressed worker executable this job is bound to.
    pinnedExecutableDigest*: string
    sourceCommit*: string
    buildVariant*: string
    state*: SubmissionState
    invocationId*: string
    bootId*: string
    mainPid*: int
    createdAt*: string
    updatedAt*: string

func canonicalJson*(node: JsonNode): string =
  ## A canonical serialisation of a JSON value.
  ##
  ## Object members are ordered by name and every nested value is
  ## canonicalised, so two requests that differ only in member order produce
  ## the same bytes and therefore the same request identity.
  case node.kind
  of JObject:
    var keys: seq[string] = @[]
    for key in node.keys: keys.add key
    keys.sort()
    result = "{"
    for index, key in keys:
      if index > 0: result.add ","
      result.add canonicalJson(newJString(key))
      result.add ":"
      result.add canonicalJson(node[key])
    result.add "}"
  of JArray:
    result = "["
    for index in 0 ..< node.len:
      if index > 0: result.add ","
      result.add canonicalJson(node[index])
    result.add "]"
  of JString: result = escapeJson(node.getStr)
  else: result = node.pretty(0)

proc requestIdentityOf*(normalizedRequestDocument: JsonNode): string =
  ## The identity of one normalized request.
  sha256Hex(canonicalJson(normalizedRequestDocument))

proc normalizedRequest*(operation, deviceKey, registration, profile,
                        operatorIdentity, authorityDocument, authorityDigest,
                        normalisedAllowWake: string): JsonNode =
  ## The normalized form of one request.
  ##
  ## Only values the service itself reconciled are in it: no path, no
  ## executable, no unit name and nothing a caller can vary outside the
  ## closed vocabulary of the request.
  var root = newJObject()
  root["schema_version"] = newJInt(1)
  root["operation"] = newJString(operation)
  root["device"] = newJString(deviceKey)
  root["registration"] = newJString(registration)
  root["profile"] = newJString(profile)
  root["operator"] = newJString(operatorIdentity)
  root["authority_document"] = newJString(authorityDocument)
  root["authority_digest"] = newJString(authorityDigest)
  root["allow_wake"] = newJString(normalisedAllowWake)
  root

proc submissionDocument*(record: SubmissionRecord): JsonNode =
  ## The durable document of one submission record.
  var root = newJObject()
  root["schema_version"] = newJInt(SubmissionSchemaVersion)
  root["job_id"] = newJString(record.jobId)
  root["request_identity"] = newJString(record.requestIdentity)
  root["request"] = record.request
  root["manifest"] = newJObject()
  root["manifest"]["path"] = newJString(record.manifestPath)
  root["manifest"]["digest"] = newJString(record.manifestDigest)
  root["evidence_snapshot"] = newJString(record.evidenceSnapshot)
  root["authority"] = newJObject()
  root["authority"]["document"] = newJString(record.authorityDocument)
  root["authority"]["digest"] = newJString(record.authorityDigest)
  root["authority"]["expires_at"] = newJString(record.authorityExpiresAt)
  root["unit"] = newJString(record.unit)
  root["slice"] = newJString(record.slice)
  root["executable"] = newJObject()
  root["executable"]["path"] = newJString(record.pinnedExecutable)
  root["executable"]["digest"] = newJString(record.pinnedExecutableDigest)
  root["source"] = newJObject()
  root["source"]["commit"] = newJString(record.sourceCommit)
  root["source"]["build_variant"] = newJString(record.buildVariant)
  root["submission"] = newJObject()
  root["submission"]["state"] = newJString($record.state)
  root["submission"]["invocation_id"] = newJString(record.invocationId)
  root["submission"]["boot_id"] = newJString(record.bootId)
  root["submission"]["main_pid"] = newJInt(record.mainPid)
  root["created_at"] = newJString(record.createdAt)
  root["updated_at"] = newJString(record.updatedAt)
  root

proc submissionPath*(jobDirectory: string): string =
  ## The durable submission record of one job directory.
  jobDirectory / SubmissionFileName

proc requestIndexPath*(stateDirectory, requestIdentity: string): string =
  ## The request index entry of one request identity.
  stateDirectory / RequestsDirectoryName / (requestIdentity & ".json")

proc publishSubmissionOnce*(jobDirectory: string, record: SubmissionRecord):
                            tuple[ok: bool, reason: string] =
  ## Publish the submission intent of one job **once**.
  ##
  ## The exclusive creation is what makes "one job, one unit" a kernel fact
  ## rather than a hope: a second submission for the same job cannot create
  ## the record and is told that it already exists.
  if record.jobId.len == 0:
    return (false, "a submission without a job identity is not published")
  if record.state != ssPending:
    return (false, "a submission is published in the pending state and only " &
      "then updated")
  publishExclusive(submissionPath(jobDirectory),
                   record.submissionDocument.pretty(2) & "\n")

proc updateSubmission*(jobDirectory: string, record: SubmissionRecord):
                       tuple[ok: bool, reason: string] =
  ## Replace the submission record after the submission was attempted.
  ##
  ## The replacement is durable but not exclusive: the record already exists,
  ## and what changes is the observed outcome of the submission it recorded.
  publishDurable(submissionPath(jobDirectory),
                 record.submissionDocument.pretty(2) & "\n")

proc readSubmission*(jobDirectory: string):
                    tuple[ok: bool, record: SubmissionRecord, reason: string] =
  ## Read the durable submission record of one job directory.
  let read = readJsonDocument(submissionPath(jobDirectory),
                              SubmissionLimitBytes)
  if not read.ok:
    return (false, SubmissionRecord(), read.reason)
  let node = read.node
  # A record that is not a document cannot be read as one, and saying so is
  # different from saying that no record exists.
  if node.kind != JObject:
    return (false, SubmissionRecord(),
      "the submission record is not a document, so it is malformed rather " &
      "than absent")
  var record = SubmissionRecord()
  record.jobId = textField(node, "job_id")
  if record.jobId.len == 0:
    return (false, SubmissionRecord(),
      "the submission record names no job identity")
  record.requestIdentity = textField(node, "request_identity")
  if node.hasKey("request"):
    record.request = node["request"]
  # ---- every nested member is validated before it is read -------------------
  #
  # The record is durable evidence, so a member that is missing or has the wrong
  # shape is a **malformed** record: it is reported as such, naming the member
  # that failed, instead of terminating the reader with a key error. Absence of a
  # member is never read as an absent submission, because the file exists and
  # names a job - a fact an "absent" answer would contradict.
  for key in ["manifest", "authority", "executable", "source", "submission"]:
    if not node.hasKey(key):
      return (false, SubmissionRecord(),
        "the submission record carries no " & key & " member, so it is " &
        "malformed rather than absent")
    if node[key].kind != JObject:
      return (false, SubmissionRecord(),
        "the submission record member " & key & " is not a document, so the " &
        "record is malformed rather than absent")
  record.manifestPath = textField(node["manifest"], "path")
  record.manifestDigest = textField(node["manifest"], "digest")
  record.evidenceSnapshot = textField(node, "evidence_snapshot")
  record.authorityDocument = textField(node["authority"], "document")
  record.authorityDigest = textField(node["authority"], "digest")
  record.authorityExpiresAt = textField(node["authority"], "expires_at")
  record.unit = textField(node, "unit")
  record.slice = textField(node, "slice")
  record.pinnedExecutable = textField(node["executable"], "path")
  record.pinnedExecutableDigest = textField(node["executable"], "digest")
  record.sourceCommit = textField(node["source"], "commit")
  record.buildVariant = textField(node["source"], "build_variant")
  let stateText = textField(node["submission"], "state")
  var known = false
  for state in SubmissionState:
    if $state == stateText:
      record.state = state
      known = true
  if not known:
    return (false, SubmissionRecord(),
      "the submission record states the unknown state " & stateText)
  record.invocationId = textField(node["submission"], "invocation_id")
  record.bootId = textField(node["submission"], "boot_id")
  if node["submission"].hasKey("main_pid") and
     node["submission"]["main_pid"].kind == JInt:
    record.mainPid = node["submission"]["main_pid"].getInt
  record.createdAt = textField(node, "created_at")
  record.updatedAt = textField(node, "updated_at")
  (true, record, "")

proc claimRequest*(stateDirectory, requestIdentity, jobId,
                   deviceKey: string): tuple[ok: bool, reason: string] =
  ## Claim one request identity, once.
  ##
  ## The claim names the job it was granted to, so a duplicate request can be
  ## answered with the job that already exists instead of starting a second
  ## worker for the same authorisation.
  if requestIdentity.len == 0 or jobId.len == 0:
    return (false, "a request claim needs a request identity and a job")
  var document = newJObject()
  document["schema_version"] = newJInt(1)
  document["request_identity"] = newJString(requestIdentity)
  document["job_id"] = newJString(jobId)
  document["device"] = newJString(deviceKey)
  document["claimed_at"] = newJString(textField(newJObject(), ""))
  publishExclusive(requestIndexPath(stateDirectory, requestIdentity),
                   document.pretty(2) & "\n")

proc requestOwner*(stateDirectory, requestIdentity: string):
                   tuple[ok: bool, jobId: string, reason: string] =
  ## The job a request identity was granted to, when it was granted.
  let read = readJsonDocument(requestIndexPath(stateDirectory,
                                               requestIdentity), 64 * 1024)
  if not read.ok:
    return (false, "", read.reason)
  let jobId = textField(read.node, "job_id")
  if jobId.len == 0:
    return (false, "", "the request claim names no job")
  (true, jobId, "")
