## The JSON-RPC 2.0 surface of the Ironkeeper control socket.
##
## The framing is newline-delimited: one request per line, one response per
## line. Every request is bounded and every method belongs to a closed
## vocabulary. No method executes a command, opens a caller-named path or
## names an executable: the caller identifies a **device** and an
## **operation**, and the service decides everything else.
##
## Authorisation is the kernel-provided peer identity. A caller the service
## cannot place is refused, and a caller that is not privileged is refused
## an operation even when it can reach the socket.

import std/[json, strutils]

from ironkeeper/service/state import ServiceState, statusDocument,
  devicesDocument, jobsDocument, jobView, findJob
from ironkeeper/service/operations import prepareJob, startJob, cancelJob
from ironkeeper/service/jobs import readTerminal, JobState, stateName
from ironkeeper/service/inventory import findDevice
from ironkeeper/service/net import PeerIdentity
from ironkeeper/service/atomic import textField

const
  JsonRpcVersion* = "2.0"
  ParseErrorCode* = -32700
  InvalidRequestCode* = -32600
  MethodNotFoundCode* = -32601
  InvalidParamsCode* = -32602
  UnauthorizedCode* = 1001
  RefusedCode* = 1002
  UnknownJobCode* = 1003

type
  RpcOutcome* = object
    ## One response of the control plane.
    body*: string
      ## The JSON document, without the framing newline.
    closeAfter*: bool
      ## True when the connection must be closed after the response.

proc errorResponse*(id: JsonNode, code: int, message: string,
                   data: string = ""): string =
  ## One JSON-RPC error document.
  var root = newJObject()
  root["jsonrpc"] = newJString(JsonRpcVersion)
  root["id"] = (if id == nil or id.kind == JNull: newJNull() else: id)
  var error = newJObject()
  error["code"] = newJInt(code)
  error["message"] = newJString(message)
  if data.len > 0:
    error["data"] = newJString(data)
  root["error"] = error
  root.pretty(2)

proc resultResponse*(id: JsonNode, value: JsonNode): string =
  ## One JSON-RPC result document.
  var root = newJObject()
  root["jsonrpc"] = newJString(JsonRpcVersion)
  root["id"] = (if id == nil or id.kind == JNull: newJNull() else: id)
  root["result"] = (if value == nil: newJNull() else: value)
  root.pretty(2)

proc authorizedFor(state: ServiceState, peer: PeerIdentity): bool =
  ## Whether the peer may use the control plane at all.
  ##
  ## Root always may. Another identity may only when the configuration names
  ## it. A peer the kernel could not identify is refused: an unverified
  ## caller is not authorised.
  if not peer.available:
    return false
  if peer.uid == 0:
    return true
  peer.uid in state.config.allowedUids

proc booleanField(params: JsonNode, name: string): bool =
  ## One boolean parameter, false when it is absent or not a boolean.
  if params.kind != JObject or not params.hasKey(name):
    return false
  let value = params[name]
  value.kind == JBool and value.getBool

# ---- the method vocabulary -------------------------------------------------

proc deviceDocument(state: ServiceState, selector: string): JsonNode =
  ## The published document of one device, or nil when it is not found.
  let found = findDevice(state.inventory, selector)
  if not found.ok:
    return nil
  let all = state.devicesDocument()
  for document in all["devices"]:
    if document["key"].getStr == found.device.key:
      return document
  nil

proc dispatch(state: var ServiceState, id: JsonNode, methodName: string,
              params: JsonNode, peer: PeerIdentity): RpcOutcome =
  ## Execute one method of the closed vocabulary.
  let operatorIdentity = "uid:" & $peer.uid & " pid:" & $peer.pid
  case methodName
  of "system.status":
    RpcOutcome(body: resultResponse(id, state.statusDocument()))
  of "inventory.list":
    var document = state.devicesDocument()
    document["peer_uid"] = newJInt(int(peer.uid))
    RpcOutcome(body: resultResponse(id, document))
  of "device.inspect":
    let document = state.deviceDocument(textField(params, "device"))
    if document == nil:
      return RpcOutcome(body: errorResponse(id, InvalidParamsCode,
        "no physical device matches the named identity"))
    var result = newJObject()
    result["schema_version"] = newJInt(1)
    result["observed_at"] = newJString(state.inventory.observedAt)
    result["device"] = document
    var jobs = newJArray()
    for record in state.jobs:
      if record.deviceKey == document["key"].getStr:
        jobs.add state.jobView(record)
    result["jobs"] = jobs
    RpcOutcome(body: resultResponse(id, result))
  of "attestation.prepare":
    let outcome = prepareJob(state, operatorIdentity,
      textField(params, "device"), textField(params, "operation"),
      textField(params, "profile"), textField(params, "authorization"),
      booleanField(params, "allow_wake"))
    if not outcome.ok:
      return RpcOutcome(body: errorResponse(id, RefusedCode,
        "the preparation was refused", outcome.reason))
    var document = newJObject()
    document["job_id"] = newJString(outcome.jobId)
    document["state"] = newJString(stateName(JobState.jsPrepared))
    document["plan"] = outcome.plan
    document["note"] = newJString("a preparation starts nothing; the " &
      "operation is submitted by attestation.start")
    RpcOutcome(body: resultResponse(id, document))
  of "attestation.start":
    let started = startJob(state, operatorIdentity,
      textField(params, "device"), textField(params, "operation"),
      textField(params, "profile"), textField(params, "authorization"),
      booleanField(params, "allow_wake"))
    if not started.ok:
      return RpcOutcome(body: errorResponse(id, RefusedCode,
        "the submission was refused", started.reason))
    var document = newJObject()
    document["job_id"] = newJString(started.jobId)
    document["state"] = newJString(stateName(JobState.jsAccepted))
    document["plan"] = started.plan
    document["note"] = newJString("the job was submitted; admission is " &
      "decided by the worker immediately before it acquires the device")
    RpcOutcome(body: resultResponse(id, document))
  of "job.list":
    RpcOutcome(body: resultResponse(id, state.jobsDocument()))
  of "job.status":
    let jobId = textField(params, "job_id")
    let found = state.findJob(jobId)
    if not found.ok:
      return RpcOutcome(body: errorResponse(id, UnknownJobCode,
        "no job " & jobId & " is registered"))
    RpcOutcome(body: resultResponse(id, state.jobView(found.record)))
  of "job.cancel":
    let jobId = textField(params, "job_id")
    let cancelled = cancelJob(state, jobId, operatorIdentity)
    if not cancelled.ok:
      return RpcOutcome(body: errorResponse(id, RefusedCode,
        "the cancellation was refused", cancelled.reason))
    var document = newJObject()
    document["job_id"] = newJString(jobId)
    document["state"] = newJString(cancelled.state)
    document["note"] = newJString("the cancellation reached the worker; the " &
      "receipt keeps the coverage the reader achieved")
    RpcOutcome(body: resultResponse(id, document))
  of "attestation.report":
    let jobId = textField(params, "job_id")
    let found = state.findJob(jobId)
    if not found.ok:
      return RpcOutcome(body: errorResponse(id, UnknownJobCode,
        "no job " & jobId & " is registered"))
    let receipt = readTerminal(state.config.stateDirectory, jobId)
    if not receipt.ok:
      return RpcOutcome(body: errorResponse(id, RefusedCode,
        "the job " & jobId & " has published no terminal receipt",
        receipt.reason))
    RpcOutcome(body: resultResponse(id, receipt.node))
  else:
    RpcOutcome(body: errorResponse(id, MethodNotFoundCode,
      "the method " & methodName &
      " is not in the vocabulary of this service"))

proc handleRequest*(state: var ServiceState, line: string,
                    peer: PeerIdentity): RpcOutcome =
  ## Serve one newline-delimited request.
  ##
  ## A malformed document, an unsupported version, an unknown method and an
  ## unauthorised caller each receive an explicit error, and nothing that
  ## failed to parse is executed.
  let empty = newJNull()
  if line.strip.len == 0:
    return RpcOutcome(body: errorResponse(empty, InvalidRequestCode,
      "the request is empty"))
  var document: JsonNode
  try:
    document = parseJson(line)
  except CatchableError:
    return RpcOutcome(body: errorResponse(empty, ParseErrorCode,
      "the request is not valid JSON"))
  if document.kind != JObject:
    return RpcOutcome(body: errorResponse(empty, InvalidRequestCode,
      "the request is not a JSON object"))
  let requestId = if document.hasKey("id"): document["id"] else: newJNull()
  if textField(document, "jsonrpc") != JsonRpcVersion:
    return RpcOutcome(body: errorResponse(requestId, InvalidRequestCode,
      "the request does not declare jsonrpc 2.0"))
  let methodName = textField(document, "method")
  if methodName.len == 0:
    return RpcOutcome(body: errorResponse(requestId, InvalidRequestCode,
      "the request names no method"))
  if not authorizedFor(state, peer):
    return RpcOutcome(body: errorResponse(requestId, UnauthorizedCode,
      "the caller is not authorised to use the control socket",
      peer.reason), closeAfter: true)
  let params = if document.hasKey("params"): document["params"]
               else: newJObject()
  dispatch(state, requestId, methodName, params, peer)
