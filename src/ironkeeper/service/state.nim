## The shared runtime state of the Ironkeeper service.
##
## The state is the **observation** the two surfaces read: the
## configuration, the last passive inventory, the job registry and the
## identity of the running artefact. It owns no writer of its own: the
## daemon refreshes the inventory and the registry, the operations module
## changes a job, and the surfaces only read.
##
## The module owns no device and no socket.

import std/[json, os, strutils, times, algorithm]

from ironkeeper/core/version import Version, BuildVariant
from ironkeeper/service/atomic import utcNow, textField
from ironkeeper/service/inventory import InventorySnapshot,
  observeInventory, deviceDocument, deviceHeading, DeviceObservation
from ironkeeper/service/jobs import JobRecord, JobState, stateName,
  isTerminal, readProgress, readTerminal, listJobIds, readRecord, recordJson,
  pathsOf
from ironkeeper/service/association import DeviceIdentity, Association,
  AssociationState, associate, resolveAssociation, stateName, confirmed,
  evidenceRank, asNotObserved, asConflict, asUnavailable, asAmbiguous
from ironkeeper/service/progressmath import basisPointsFromText, humanDuration,
  parseExactBytes
from ironkeeper/service/disposition import admissionDecisionOf, classifyReceipt,
  DiagnosticOperationName
from ironkeeper/service/checkpoint import Checkpoint, readCheckpoint,
  conservesIdentity, CheckpointBinding
from ironkeeper/service/diagnostic_view import evidenceMeasurements,
  diagnosticDetail
from ironkeeper/service/submission import readSubmission

from ironkeeper/storage/sysfs import DiscoveryRoots
from ironkeeper/storage/evidence import sha256Hex

const
  DefaultHttpAddress* = "127.0.0.1"
    ## The dashboard is bound to the loopback address and is never widened
    ## by configuration, so it cannot become a network service by accident.
  DefaultHttpPort* = 9187
  DefaultRefreshSeconds* = 60
    ## How often the passive inventory is refreshed.
  DefaultRequestDeadlineSeconds* = 15
    ## How long one control connection may stay incomplete.
  MaxConnections* = 24
    ## The bounded number of simultaneously open connections.
  MaxRequestBytes* = 64 * 1024
    ## The bounded size of one request.
  MinControlSocketMode* = 0o600

const
  DiagnosticReportMembers* = ["schema_version", "subject", "observed_at",
    "plan", "capabilities", "observations", "command_evidence",
    "pending_defects", "background_scan", "self_test_history",
    "error_counters", "non_medium_errors", "temperature", "lifetime",
    "port_inventory", "limitations", "evidence_bytes", "evidence_complete",
    "assessment", "informational_exceptions", "self_test_slots",
    "self_test_established", "self_test_unused_slots", "evidence_semantics"]
    ## The members of a diagnostic report the read-only receipt endpoint
    ## returns. The list is the report's own document, minus the execution
    ## block: the execution state is published as `terminal.execution` so
    ## that the disposition and the report stay separate statements.

type
  ServiceConfig* = object
    ## The configuration of one service process.
    configPath*: string
    stateDirectory*: string
    socketPath*: string
    httpAddress*: string
    httpPort*: int
    refreshSeconds*: int
    controlSocketMode*: int
    allowedUids*: seq[uint32]
      ## The peer identities that may submit an operation. Empty means
      ## **root only**: an operation requires a privileged caller, and a
      ## caller the service cannot place is refused.

  ServiceState* = object
    ## Everything the surfaces read.
    config*: ServiceConfig
    startedAt*: float
    startedAtUtc*: string
    inventory*: InventorySnapshot
    inventoryFailure*: string
    jobs*: seq[JobRecord]
      ## The registry, newest first.
    jobSequence*: int
    sourceVersion*: string
    sourceCommit*: string
    buildVariant*: string
    executablePath*: string
    executableDigest*: string
    executableFailure*: string
    role*: string
      ## `service` or `worker`.
    shutdownRequested*: bool
    lastTickAt*: string
    supervisionFindings*: seq[string]

when defined(ironkeeperSourceCommit):
  const CompiledSourceCommit {.strdefine: "ironkeeperSourceCommit".} = ""
else:
  const CompiledSourceCommit = "unknown"

const SourceCommitHexLength* = 40
  ## The length of a full Git object identity. An abbreviation is not the
  ## subject a commit implements: two different trees can share a prefix, and
  ## the qualified artefact must name the exact commit.

proc validSourceCommitIdentity*(value: string): bool =
  ## Whether a value is a **full** implementation identity: forty lowercase
  ## hexadecimal characters and nothing else.
  ##
  ## This is the shape the build refuses to produce an artefact for, and the
  ## shape the service refuses to call qualified. `unknown`, an abbreviation, an
  ## upper-case identity and a value with trailing text are all refused: they
  ## cannot be compared with the commit a checkout is at.
  if value.len != SourceCommitHexLength:
    return false
  for character in value:
    if character notin {'0' .. '9', 'a' .. 'f'}:
      return false
  true

when defined(ironkeeperSourceQualified):
  const CompiledSourceQualified = true
else:
  const CompiledSourceQualified = false

proc sourceCommitIdentity*(): string =
  ## The source commit the executable was built from.
  ##
  ## The value is a **build input**, not a runtime observation: it is
  ## compiled in by the build. A build that was not given one says so
  ## instead of guessing a commit.
  if CompiledSourceCommit.len > 0:
    CompiledSourceCommit
  else:
    "unknown"

proc sourceQualifiedIdentity*(): bool =
  ## Whether this executable was built from a **clean tree at the exact commit**
  ## it names.
  ##
  ## `false` is not a defect: a developer build and a mutation-test build are
  ## legitimate artefacts and must remain usable. It does mean the bytes are not
  ## the subject the identity names - an uncommitted change, a mutation applied
  ## for a witness, or no identity at all - so the artefact is not a qualified
  ## production artefact, and the delivery account says so from the executable
  ## rather than from a manifest beside it.
  CompiledSourceQualified and validSourceCommitIdentity(sourceCommitIdentity())

proc executableIdentity*(): tuple[path: string, digest: string,
                                  failure: string] =
  ## The identity of the running executable.
  ##
  ## The digest is computed over the bytes of the executable that is
  ## actually running. It is an **integrity check** that binds a receipt to
  ## an artefact; it is not proof of provenance and not an authentication.
  var path = ""
  try:
    path = expandSymlink("/proc/self/exe")
  except CatchableError, OSError:
    path = ""
  if path.len == 0:
    return ("", "", "the path of the running executable is not available")
  try:
    if getFileSize(path) > 512 * 1024 * 1024:
      return (path, "", "the executable is larger than the digest bound")
    let bytes = readFile(path)
    return (path, sha256Hex(bytes), "")
  except CatchableError, OSError:
    return (path, "", "the executable could not be read for its digest")

proc initState*(config: ServiceConfig): ServiceState =
  ## Build the initial state of a service process.
  result = ServiceState(config: config, startedAt: epochTime(),
                        startedAtUtc: utcNow())
  result.sourceVersion = Version
  result.sourceCommit = sourceCommitIdentity()
  result.buildVariant = BuildVariant
  result.role = "service"
  let identity = executableIdentity()
  result.executablePath = identity.path
  result.executableDigest = identity.digest
  result.executableFailure = identity.failure
  result.jobs = @[]
  result.supervisionFindings = @[]

proc refreshInventory*(state: var ServiceState, roots: DiscoveryRoots) =
  ## Refresh the passive inventory.
  ##
  ## The refresh opens no device: it reads sysfs, devtmpfs, the udev
  ## records and the mount table. A failed refresh keeps the previous
  ## observation and records the failure, so the dashboard never presents a
  ## stale observation as a current one.
  try:
    state.inventory = observeInventory(roots)
    state.inventoryFailure = ""
  except CatchableError, OSError:
    state.inventoryFailure = "the passive inventory refresh failed; the " &
      "previous observation is preserved and is not presented as current"

proc attachJobs*(state: var ServiceState) =
  ## Load the registry from the durable state directory.
  state.jobs = @[]
  for jobId in listJobIds(state.config.stateDirectory):
    let record = readRecord(state.config.stateDirectory, jobId)
    if record.ok:
      state.jobs.add record.record
  var ordered = state.jobs
  ordered.sort(proc (a, b: JobRecord): int = cmp(b.jobId, a.jobId))
  state.jobs = ordered

proc findJob*(state: ServiceState, jobId: string):
              tuple[ok: bool, record: JobRecord] =
  ## One job of the registry.
  for record in state.jobs:
    if record.jobId == jobId:
      return (true, record)
  (false, JobRecord())

func recordedIdentity(record: JobRecord): DeviceIdentity =
  ## The device identity a job record states.
  DeviceIdentity(key: record.deviceKey, wwn: record.deviceWwn,
                 serial: record.deviceSerial,
                 registration: record.registration,
                 capacityBytes: record.capacityBytes)

func observedIdentity(observation: DeviceObservation): DeviceIdentity =
  ## The device identity an inventory observation states.
  DeviceIdentity(key: observation.key, kernelName: observation.kernelName,
                 wwn: observation.wwn, serial: observation.serial,
                 registration: observation.registration,
                 capacityBytes: observation.capacityBytes)

proc observedDevice(state: ServiceState, record: JobRecord):
    tuple[found: bool, observation: DeviceObservation, association: Association] =
  ## The observed device a recorded operation belongs to, and why.
  ##
  ## The association is resolved across the **whole** observed inventory: it
  ## is an attribution only when exactly one device confirms the recorded
  ## stable identity. A duplicated world-wide name, a serial that two cards
  ## share and any other ambiguity attribute nothing, so an operation is never
  ## given to the first card that happens to match. A non-confirmed
  ## comparison is returned with the observation that produced it, so that a
  ## surface can say truthfully why an operation is not attributed to a card.
  let recorded = recordedIdentity(record)
  var identities = newSeq[DeviceIdentity](state.inventory.devices.len)
  for index, observation in state.inventory.devices:
    identities[index] = observedIdentity(observation)
  let resolved = resolveAssociation(recorded, identities)
  var observation = DeviceObservation()
  if resolved.deviceIndex >= 0 and resolved.deviceIndex < identities.len:
    observation = state.inventory.devices[resolved.deviceIndex]
  (resolved.unique, observation, resolved.association)

func integerText(node: JsonNode, key: string): string =
  ## The exact decimal text of a non-negative integer member, or the empty
  ## string when the member is absent or is not one.
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JInt and
     node[key].getInt >= 0:
    return $node[key].getInt
  ""

func progressSnapshotId(jobId, publishedAt, bytesRead, capacityBytes: string): string =
  ## The identity of **one** published progress observation.
  ##
  ## It names the job and the exact byte counts of that observation. Two
  ## independent reads of a job view can return two different observations -
  ## the worker replaces the snapshot between them - so a surface that wants
  ## one observation on two cards has to compare this identity rather than
  ## assume that two derivations agree.
  if jobId.len == 0 or bytesRead.len == 0 or capacityBytes.len == 0:
    return ""
  jobId & "@" & (if publishedAt.len > 0: publishedAt else: "unstated") & "#" &
    bytesRead & "/" & capacityBytes

func receiptField(node: JsonNode, key: string): string =
  ## One text member of a receipt document, or the empty string.
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JString:
    return node[key].getStr
  ""

func durabilityOf(receipt: JsonNode, published: bool,
                  checkpoint: Checkpoint): tuple[status, reason: string] =
  ## Whether the acknowledged durability of one readable checkpoint is
  ## established, and why.
  ##
  ## A visible file is not an acknowledgement. The publisher synchronises the
  ## file and its directory and only then reports the publication complete,
  ## and the only evidence this service holds for that is the terminal
  ## receipt's own statement - accepted only when the coverage it acknowledges
  ## is the coverage this checkpoint states. Everything else is `unverified`.
  if not published or receipt.kind != JObject or
     not receipt.hasKey("checkpoint_publication") or
     receipt["checkpoint_publication"].kind != JObject:
    return ("unverified", "the checkpoint file was read, but no terminal " &
      "receipt states that its publication was acknowledged durable; a file " &
      "that exists is not an acknowledged durable checkpoint")
  let publication = receipt["checkpoint_publication"]
  if not publication.hasKey("acknowledged") or
     publication["acknowledged"].kind != JBool:
    return ("unverified", "the terminal receipt states no acknowledged " &
      "durability for its checkpoint, so only the existence of the file is " &
      "known")
  if not publication["acknowledged"].getBool:
    let stated = receiptField(publication, "reason")
    return ("failed", (if stated.len > 0: stated
      else: "the terminal receipt states that its checkpoint publication was " &
        "not acknowledged durable"))
  let acknowledged = receiptField(publication, "covered_bytes")
  if acknowledged.len == 0:
    return ("unverified", "the terminal receipt acknowledges a durable " &
      "publication without stating the coverage it acknowledged, so the " &
      "acknowledgement cannot be bound to this checkpoint")
  if acknowledged != checkpoint.coveredBytes:
    return ("unverified", "the terminal receipt acknowledges the coverage of " &
      acknowledged & " bytes and this checkpoint covers " &
      checkpoint.coveredBytes & " bytes, so the acknowledgement is not " &
      "evidence for this checkpoint")
  # ---- the exact publication, not merely its coverage ----------------------
  #
  # Equal coverage does not mean equal publication: a periodic checkpoint and a
  # terminal one can cover the same number of bytes and still be two different
  # publications, one of which was never acknowledged. The receipt therefore
  # names the identity of the bytes whose synchronisation it acknowledged, and
  # the acknowledgement is accepted only for the checkpoint whose bytes carry
  # that identity.
  let named = receiptField(publication, "publication_digest")
  if named.len == 0:
    return ("unverified", "the terminal receipt acknowledges a durable " &
      "publication without stating the identity of the publication it " &
      "acknowledged, so the acknowledgement names no checkpoint and equal " &
      "coverage is not accepted in its place")
  if checkpoint.documentDigest.len == 0:
    return ("unverified", "the identity of the checkpoint on disk was not " &
      "computed from its published bytes, so it cannot be the publication the " &
      "terminal receipt acknowledges")
  if named != checkpoint.documentDigest:
    return ("unverified", "the terminal receipt acknowledges the publication " &
      named & " and the checkpoint on disk is the publication " &
      checkpoint.documentDigest & ", so the acknowledgement is not evidence " &
      "for this checkpoint")
  ("acknowledged", "the terminal receipt acknowledges the durable publication " &
    "of the exact bytes this checkpoint was read from")

proc checkpointBinding(stateDirectory: string, record: JobRecord):
    CheckpointBinding =
  ## The identities the service holds durably for one job, in the form the
  ## checkpoint identity contract compares against.
  ##
  ## Every field comes from a durable artefact of the job - the registry record
  ## and the submission intent - and never from the checkpoint being judged. A
  ## field the service does not hold stays empty, and an empty field refuses
  ## the checkpoint instead of accepting it: "nobody checked" is not a match.
  let paths = pathsOf(stateDirectory, record.jobId)
  let submission = readSubmission(paths.root)
  result.jobId = record.jobId
  result.attempt = record.attempt
  result.deviceKey = record.deviceKey
  result.registration = record.registration
  # The checkpoint names the boot identity of the host at publication, and a
  # worker of another boot is refused before it publishes anything, so the boot
  # the job was submitted on is the boot its registration was observed on.
  result.deviceBootId = record.workerBootId
  result.capacityBytes = record.capacityBytes
  result.authorityDigest =
    if record.authorityDigest.len > 0: record.authorityDigest
    elif submission.ok: submission.record.authorityDigest
    else: ""
  result.manifestPath = paths.manifest
  result.manifestDigest =
    if submission.ok: submission.record.manifestDigest
    else: ""
  result.workerUnit = record.workerUnit
  result.invocationId = record.workerInvocationId
  result.workerBootId = record.workerBootId
  result.executableDigest = record.pinnedExecutableDigest

proc checkpointCoverage(stateDirectory: string, record: JobRecord,
                        receipt: JsonNode, published: bool): JsonNode =
  ## The durable coverage a readable checkpoint states, apart from the live
  ## reader progress.
  ##
  ## A checkpoint is a different artefact from `progress.json`: it is the
  ## record a restart reads, published on its own schedule and synchronised.
  ## Its sequence, its coverage and its observation instant are therefore
  ## published beside the reader's progress and never merged with it. A
  ## checkpoint that cannot be read, that cannot be bound to this job's
  ## identity, or that contradicts its own extents is reported unavailable, and
  ## nothing about it is presented as coverage.
  ##
  ## The binding is the **same** identity conservation a recovered checkpoint
  ## has to pass before its coverage may be adopted: the job and its attempt,
  ## the medium and its registration, the boot it was observed on, the
  ## capacity, the maintenance authority, the frozen manifest, the submitted
  ## worker and its invocation, and the pinned executable. A checkpoint that
  ## agrees only about the job and the byte range is not this job's coverage -
  ## it is a document that happens to mention it.
  var root = newJObject()
  root["available"] = newJBool(false)
  root["durability"] = newJObject()
  let read = readCheckpoint(pathsOf(stateDirectory, record.jobId).checkpoint)
  var reason = read.reason
  if read.ok:
    let checkpoint = read.checkpoint
    let conserved = conservesIdentity(checkpoint, checkpointBinding(
      stateDirectory, record))
    if not conserved.ok:
      reason = "the checkpoint cannot be bound to this job's identity, so its " &
        "coverage is not presented: " & conserved.reason
    else:
      root["available"] = newJBool(true)
      root["sequence"] = newJInt(checkpoint.sequence)
      root["covered_bytes"] = newJString(checkpoint.coveredBytes)
      root["capacity_bytes"] = newJString(checkpoint.capacityBytes)
      root["complete"] = newJBool(checkpoint.complete)
      root["observed_at"] = newJString(checkpoint.observedAt)
      root["coverage_source"] = newJString(checkpoint.coverageSource)
      let coverage = basisPointsFromText(checkpoint.coveredBytes,
                                         checkpoint.capacityBytes)
      root["coverage_available"] = newJBool(coverage.ok)
      if coverage.ok:
        root["coverage_basis_points"] = newJInt(coverage.basisPoints)
      else:
        root["coverage_reason"] = newJString(coverage.reason)
      let durability = durabilityOf(receipt, published, checkpoint)
      root["durability"]["status"] = newJString(durability.status)
      root["durability"]["reason"] = newJString(durability.reason)
      return root
  root["reason"] = newJString(reason)
  root["durability"]["status"] = newJString("unavailable")
  root["durability"]["reason"] = newJString(reason)
  root

proc jobView*(state: ServiceState, record: JobRecord): JsonNode =
  ## One job as the surfaces publish it.
  ##
  ## The view carries the **published** progress snapshot, the **terminal**
  ## summary, the observation the worker made and the **observed** device
  ## the record belongs to. A value that was never observed is the empty
  ## string, which the dashboard renders as unavailable: it is never
  ## replaced by zero.
  var root = record.recordJson
  root.delete("schema_version")
  var progress = newJObject()
  let published = readProgress(state.config.stateDirectory, record.jobId)
  if published.ok:
    let measured = published.progress
    progress["published_at"] = newJString(measured.publishedAt)
    progress["stage"] = newJString(measured.stage)
    progress["bytes_read"] = newJString(measured.bytesRead)
    progress["capacity_bytes"] = newJString(measured.capacityBytes)
    # The percentage is derived from the exact byte counts of **this**
    # observation. It is not the worker's rounded whole percent and it is
    # never a ratio of counts from two snapshots. `percent_available`
    # separates an absent percentage from a percentage of zero.
    let coverage = basisPointsFromText(measured.bytesRead,
                                       measured.capacityBytes)
    progress["percent_available"] = newJBool(coverage.ok)
    progress["percent_source"] = newJString("bytes_read/capacity_bytes")
    if coverage.ok:
      progress["percent_basis_points"] = newJInt(coverage.basisPoints)
    else:
      progress["percent_reason"] = newJString(coverage.reason)
    progress["bytes_per_second"] =
      newJString(measured.throughputBytesPerSecond)
    progress["elapsed_seconds"] = newJInt(measured.elapsedSeconds)
    progress["elapsed_human"] =
      newJString(humanDuration(measured.elapsedSeconds))
    let remaining = parseExactBytes(measured.remainingSeconds)
    progress["remaining_available"] = newJBool(remaining.ok)
    if remaining.ok:
      progress["remaining_seconds"] = newJString(measured.remainingSeconds)
      progress["remaining_human"] = newJString(
        humanDuration(int(min(remaining.value, uint64(high(int))))))
    progress["temperature_celsius"] = newJString(measured.temperature)
    progress["temperature_status"] = newJString(measured.temperatureStatus)
    progress["read_errors"] = newJString(measured.readErrors)
    progress["admission_state"] = newJString(measured.admissionState)
    progress["execution_state"] = newJString(measured.executionState)
    progress["reason"] = newJString(measured.reason)
    # The identity of this observation, so that two surfaces can establish
    # that they are showing the same one instead of assuming it.
    progress["snapshot_id"] = newJString(
      progressSnapshotId(record.jobId, measured.publishedAt,
                         measured.bytesRead, measured.capacityBytes))
    root["progress_published"] = newJBool(true)
  else:
    root["progress_published"] = newJBool(false)
  root["progress"] = progress
  var terminal = newJObject()
  let receipt = readTerminal(state.config.stateDirectory, record.jobId)
  if receipt.ok and receipt.node.kind == JObject:
    for key in ["verdict", "stage", "admission_decision", "policy_version",
                "coverage", "reasons", "failure", "thermal", "thermal_failure",
                "final_revalidation", "evidence_publication_failure"]:
      if receipt.node.hasKey(key):
        terminal[key] = receipt.node[key]
    terminal["published"] = newJBool(true)
    # ---- the terminal coverage and the terminal execution state --------------
    #
    # The receipt is the last word the execution produced; the periodic
    # progress beside it is an older observation. A finished operation is
    # therefore presented with the coverage the receipt states, and that
    # coverage is validated here: the percentage is derived from the receipt's
    # own two byte counts, and a receipt whose stated basis points disagree
    # with those counts has no validated percentage at all. The execution
    # disposition and the media verdict stay two separate members.
    var coverage = newJObject()
    if terminal.hasKey("coverage") and terminal["coverage"].kind == JObject:
      let stated = terminal["coverage"]
      let bytesRead = integerText(stated, "bytes_read")
      let capacityBytes = integerText(stated, "capacity_bytes")
      coverage["bytes_read"] = newJString(bytesRead)
      coverage["capacity_bytes"] = newJString(capacityBytes)
      coverage["complete"] = newJBool(
        stated.hasKey("complete") and stated["complete"].kind == JBool and
        stated["complete"].getBool)
      let derived = basisPointsFromText(bytesRead, capacityBytes)
      var available = derived.ok
      var coverageReason = derived.reason
      let quoted = integerText(stated, "coverage_basis_points")
      if available and quoted.len > 0 and quoted != $derived.basisPoints:
        available = false
        coverageReason = "the receipt states " & quoted &
          " basis points and its own byte counts give " &
          $derived.basisPoints & ", so the receipt contradicts itself and no " &
          "percentage is presented"
      coverage["percent_available"] = newJBool(available)
      coverage["percent_source"] = newJString(
        "terminal_receipt.coverage.bytes_read/coverage.capacity_bytes")
      if available:
        coverage["percent_basis_points"] = newJInt(derived.basisPoints)
      else:
        coverage["percent_reason"] = newJString(coverageReason)
    else:
      coverage["percent_available"] = newJBool(false)
      coverage["percent_reason"] = newJString("the terminal receipt states no " &
        "coverage, so the execution's coverage is not established and the " &
        "last periodic snapshot is not put in its place")
    terminal["validated_coverage"] = coverage
    var execution = newJObject()
    let classification = classifyReceipt(receipt.node)
    execution["disposition"] = newJString(stateName(classification.state))
    execution["reason"] = newJString(classification.reason)
    execution["media_verdict"] = newJString(classification.mediaVerdict)
    terminal["execution"] = execution
    # ---- the diagnostic report ----------------------------------------------
    #
    # A diagnostic receipt carries the whole report the operation produced:
    # the capabilities, the observations, the assessment and the command
    # evidence behind all of them. The read-only receipt endpoint returns that
    # report rather than a summary of it, because a surface that shows a
    # capability without the response behind it asks the reader to trust a
    # conclusion it cannot check. The members are copied, not recomputed.
    if textField(receipt.node, "operation") == DiagnosticOperationName:
      var diagnostic = newJObject()
      for key in DiagnosticReportMembers:
        if receipt.node.hasKey(key):
          diagnostic[key] = receipt.node[key]
      terminal["diagnostic_report"] = diagnostic
  else:
    terminal["published"] = newJBool(false)
    if receipt.reason.len > 0:
      terminal["reason"] = newJString(receipt.reason)
  root["terminal"] = terminal
  # ---- the telemetry the worker actually observed --------------------------
  #
  # A telemetry block states what was observed and, when nothing was, why.
  # It never substitutes a plausible value: a temperature that was not
  # observed is absent, and a read-error count that was not published is
  # absent, never zero.
  var telemetry = newJObject()
  var admission = newJObject()
  let decision = if receipt.ok: admissionDecisionOf(receipt.node) else: ""
  admission["decision"] = newJString(decision)
  admission["source"] =
    newJString(if decision.len > 0: "terminal_receipt" else: "")
  admission["reason"] = newJString(if decision.len > 0: "" else:
    "no admission decision has been published for this operation; the worker " &
    "publishes the decision in its terminal receipt")
  telemetry["admission"] = admission
  var thermal = newJObject()
  thermal["celsius"] = newJString(published.progress.temperature)
  thermal["live_status"] = newJString(published.progress.temperatureStatus)
  thermal["reason"] = newJString(
    if published.ok and published.progress.temperature.len > 0: ""
    else: "the worker has published no live temperature for this operation")
  if receipt.ok and receipt.node.kind == JObject and
     receipt.node.hasKey("thermal") and receipt.node["thermal"].kind == JObject:
    thermal["terminal"] = receipt.node["thermal"]
  telemetry["thermal"] = thermal
  var readErrors = newJObject()
  readErrors["count"] = newJString(published.progress.readErrors)
  readErrors["reason"] = newJString(
    if published.ok and published.progress.readErrors.len > 0: ""
    else: "the worker has published no read-error count for this operation")
  telemetry["read_errors"] = readErrors
  root["telemetry"] = telemetry
  # ---- the durable coverage a checkpoint states ----------------------------
  #
  # The checkpoint is the record a restart reads, and it is a different
  # observation from the reader's progress: its sequence, its coverage and its
  # observation instant are published separately, and its durability is stated
  # only when the terminal receipt acknowledges it.
  root["checkpoint"] = checkpointCoverage(state.config.stateDirectory, record,
                                          receipt.node, receipt.ok)
  # ---- the observed device the record belongs to ---------------------------
  let device = observedDevice(state, record)
  var observed = newJObject()
  observed["association"] = newJString(stateName(device.association.state))
  observed["basis"] = newJString(device.association.basis)
  observed["reason"] = newJString(device.association.reason)
  observed["registration_note"] =
    newJString(device.association.registrationNote)
  observed["present"] = newJBool(device.found)
  if device.observation.key.len > 0:
    observed["key"] = newJString(device.observation.key)
    observed["kernel_name"] = newJString(device.observation.kernelName)
    observed["vendor"] = newJString(device.observation.vendor)
    observed["model"] = newJString(device.observation.model)
    observed["wwn"] = newJString(device.observation.wwn)
    observed["serial"] = newJString(device.observation.serial)
    observed["registration"] = newJString(device.observation.registration)
    observed["capacity_bytes"] =
      newJString(device.observation.capacityBytes)
    observed["protocol"] = newJString(device.observation.protocol)
    observed["observed_at"] = newJString(device.observation.observedAt)
  root["device"]["observed"] = observed
  root["device"]["heading"] = newJString(
    if device.found:
      deviceHeading(device.observation.kernelName, device.observation.vendor,
                    device.observation.model)
    elif record.deviceModel.len > 0:
      deviceHeading("", "", record.deviceModel)
    else:
      "")
  root

proc jobsDocument*(state: ServiceState): JsonNode =
  ## The whole registry as the surfaces publish it.
  var root = newJObject()
  root["schema_version"] = newJInt(1)
  root["observed_at"] = newJString(utcNow())
  var jobs = newJArray()
  for record in state.jobs:
    jobs.add state.jobView(record)
  root["jobs"] = jobs
  root

proc statusDocument*(state: ServiceState): JsonNode =
  ## The status of the service.
  var root = newJObject()
  root["schema_version"] = newJInt(1)
  root["status"] = newJString(if state.shutdownRequested: "stopping"
                              else: "running")
  root["role"] = newJString(state.role)
  root["observed_at"] = newJString(utcNow())
  root["started_at"] = newJString(state.startedAtUtc)
  root["uptime_seconds"] = newJInt(epochTime().int64 - state.startedAt.int64)
  root["source"] = newJObject()
  root["source"]["version"] = newJString(state.sourceVersion)
  root["source"]["commit"] = newJString(state.sourceCommit)
  root["source"]["build_variant"] = newJString(state.buildVariant)
  root["executable"] = newJObject()
  root["executable"]["path"] = newJString(state.executablePath)
  root["executable"]["digest"] = newJString(state.executableDigest)
  root["executable"]["failure"] = newJString(state.executableFailure)
  root["paths"] = newJObject()
  root["paths"]["state_directory"] = newJString(state.config.stateDirectory)
  root["paths"]["control_socket"] = newJString(state.config.socketPath)
  root["paths"]["config"] = newJString(state.config.configPath)
  root["paths"]["dashboard"] = newJString(state.config.httpAddress & ":" &
                                          $state.config.httpPort)
  root["inventory_complete"] = newJBool(state.inventory.complete)
  root["inventory_observed_at"] = newJString(state.inventory.observedAt)
  root["inventory_failure"] = newJString(state.inventoryFailure)
  root["device_count"] = newJInt(state.inventory.devices.len)
  var active = 0
  for record in state.jobs:
    if not isTerminal(record.state):
      inc active
  root["job_count"] = newJInt(state.jobs.len)
  root["active_job_count"] = newJInt(active)
  var findings = newJArray()
  for finding in state.supervisionFindings:
    findings.add newJString(finding)
  root["findings"] = findings
  root

const
  SurfaceOperationNames* = ["surface_read", "media_qualification"]
    ## The incumbent operation vocabulary of a surface observation.
    ##
    ## Both names are surface reads: `surface_read` is the attestation read and
    ## `media_qualification` is the qualifying read. They read the same medium
    ## under the same policy and establish the same kind of evidence, so a
    ## collection that knew only one of the two would silently drop the other.
    ## The historical physical campaign `job-20261213T153619Z-0001` carries
    ## `media_qualification`, which is why the second name is load-bearing.
  MaxEvidencePerCollection* = 16
    ## The bounded number of attempts of one collection that the fleet
    ## projection examines for one device. A device with a long history is
    ## projected from its newest attempts, and the remainder is reported as
    ## bounded rather than parsed in full on every refresh.

func evidenceOperationKind(operation: string): int =
  ## Which evidence collection an operation belongs to: `1` the surface scan,
  ## `2` the SAS diagnostic, `0` neither. The fleet projection selects
  ## evidence only from the two collections that carry a device-level
  ## observation; any other operation is left to the job history.
  if operation in SurfaceOperationNames:
    1
  elif operation == DiagnosticOperationName:
    2
  else:
    0

func memberText(node: JsonNode, key: string): string =
  ## The string member of one object, or the empty string.
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JString:
    node[key].getStr
  else:
    ""

func exactDecimal(node: JsonNode): string =
  ## The exact decimal text of a numeric member, or the empty string. A value
  ## that is not an exact non-negative integer is absent, never a zero.
  if node.isNil:
    return ""
  case node.kind
  of JInt:
    $node.getInt
  of JString:
    let text = node.getStr
    if text.len > 0 and text.allCharsInSet({'0' .. '9'}): text else: ""
  else:
    ""

func statesPositive(text: string): bool =
  ## Whether an exact decimal text states a value greater than zero.
  for ch in text:
    if ch != '0':
      return true

type
  EvidenceAssessment = object
    ## What a published receipt establishes, and what it reports adversely.
    established: bool
    reason: string
    adverse: seq[string]

func assessEvidence(receipt: JsonNode, kind: int): EvidenceAssessment =
  ## Whether a published receipt establishes an **actual measurement**, and the
  ## adverse observations it states.
  ##
  ## Publication is not establishment. A refusal publishes a durable receipt
  ## that issued no command and read no byte, so it establishes nothing about
  ## the medium; counting it as evidence would let a refusal stand in for an
  ## observation it never made. The rule therefore reads the evidence the
  ## receipt actually carries - the bytes a surface read measured, the command
  ## responses a diagnostic captured - and never the existence of the file.
  ##
  ## A cancelled or incomplete operation that measured a prefix of its work
  ## retains that partial evidence: the question is whether a measurement
  ## happened, not whether it finished.
  result = EvidenceAssessment(established: false, reason: "", adverse: @[])
  if receipt.isNil or receipt.kind != JObject:
    result.reason = "the receipt is not a document this projection can read"
    return
  if kind == 1:
    var bytesRead = ""
    if receipt.hasKey("coverage") and receipt["coverage"].kind == JObject and
       receipt["coverage"].hasKey("bytes_read"):
      bytesRead = exactDecimal(receipt["coverage"]["bytes_read"])
    if bytesRead.len > 0 and statesPositive(bytesRead):
      result.established = true
      result.reason = "the receipt states " & bytesRead & " bytes read, so it " &
        "establishes the measurement it actually made"
    else:
      result.reason = "the receipt states no measured byte, so it establishes " &
        "no observation of the medium"
    return
  # ---- the diagnostic collection -------------------------------------------
  var commands = 0
  if receipt.hasKey("command_evidence") and
     receipt["command_evidence"].kind == JArray:
    commands = receipt["command_evidence"].len
  if commands > 0:
    result.established = true
    result.reason = "the receipt states " & $commands & " captured command " &
      "response(s), so it establishes the diagnostic evidence it acquired"
  else:
    result.reason = "the receipt states no captured command response, so it " &
      "establishes no diagnostic evidence"
  # The adverse observations are the receipt's own statements, never a health
  # score and never a new acceptance policy: an operator is pointed at what the
  # device reported, not told what to conclude about it.
  var codes: seq[string] = @[]
  if receipt.hasKey("reasons") and receipt["reasons"].kind == JArray:
    for entry in receipt["reasons"]:
      let code = memberText(entry, "code")
      if code.len > 0:
        codes.add code
  if codes.len > 0:
    result.adverse.add("the receipt states the reason codes " & codes.join(", "))
  if receipt.hasKey("non_medium_errors") and
     receipt["non_medium_errors"].kind == JArray and
     receipt["non_medium_errors"].len > 0:
    result.adverse.add("the receipt states " & $receipt["non_medium_errors"].len &
      " non-medium error observation(s)")
  if receipt.hasKey("pending_defects") and receipt["pending_defects"].kind == JObject:
    let pending = receipt["pending_defects"]
    if pending.hasKey("count_observed") and pending["count_observed"].kind == JBool and
       pending["count_observed"].getBool:
      let count = exactDecimal(
        if pending.hasKey("count"): pending["count"] else: newJNull())
      if count.len > 0 and statesPositive(count):
        result.adverse.add("the receipt states " & count &
          " grown pending defect(s)")
  if receipt.hasKey("background_scan") and receipt["background_scan"].kind == JObject:
    let scan = receipt["background_scan"]
    if scan.hasKey("events") and scan["events"].kind == JArray:
      var unresolved = 0
      for event in scan["events"]:
        if event.kind == JObject and event.hasKey("unresolved") and
           event["unresolved"].kind == JBool and event["unresolved"].getBool:
          inc unresolved
      if unresolved > 0:
        result.adverse.add("the background scan retains " & $unresolved &
          " unresolved event(s)")

proc evidenceSummary(state: ServiceState, record: JobRecord, kind: int,
                     association: Association): JsonNode =
  ## The bounded summary of one attributed attempt.
  ##
  ## The summary states whether a terminal receipt was published, whether it
  ## establishes a measurement, and what it concluded. It also publishes the
  ## identity the operation was **accepted against** and the consistency facts
  ## the association established, so a historical observation is never
  ## described with attributes the device reports today.
  let receipt = readTerminal(state.config.stateDirectory, record.jobId)
  var summary = newJObject()
  summary["job_id"] = newJString(record.jobId)
  summary["operation"] = newJString(record.operation)
  summary["execution_state"] = newJString(stateName(record.state))
  summary["receipt_published"] = newJBool(receipt.ok)
  # The identity of the attempt, as the record stated it at acceptance.
  summary["capacity_bytes"] = newJString(record.capacityBytes)
  summary["registration"] = newJString(record.registration)
  summary["accepted_at"] = newJString(record.createdAt)
  var adverse: seq[string] = @[]
  if receipt.ok:
    let assessment = assessEvidence(receipt.node, kind)
    adverse = assessment.adverse
    summary["establishes_evidence"] = newJBool(assessment.established)
    summary["evidence_reason"] = newJString(assessment.reason)
    let classification = classifyReceipt(receipt.node)
    summary["media_verdict"] = newJString(classification.mediaVerdict)
    summary["disposition"] = newJString(stateName(classification.state))
    # The bounded measurements the receipt itself publishes, so a card can show
    # the coverage, the duration, the throughput, the thermal range and the
    # defect observations without a second fetch and without inventing a value.
    summary["measurement"] = evidenceMeasurements(receipt.node, kind)
    let observedAt = textField(receipt.node, "observed_at")
    summary["observed_at"] = newJString(
      if observedAt.len > 0: observedAt
      elif record.terminalAt.len > 0: record.terminalAt
      else: record.updatedAt)
  else:
    summary["establishes_evidence"] = newJBool(false)
    summary["evidence_reason"] = newJString("the attempt published no terminal " &
      "receipt, so it establishes no observation")
    summary["media_verdict"] = newJString("")
    summary["disposition"] = newJString("")
    summary["observed_at"] = newJString(
      if record.updatedAt.len > 0: record.updatedAt else: record.createdAt)
    summary["reason"] = newJString(
      if receipt.reason.len > 0: receipt.reason else: record.stateReason)
  # ---- consistency, not identity -------------------------------------------
  #
  # A capacity or registration the device no longer reports is a consistency
  # fact about the same stable identity. It is published beside the evidence,
  # never in place of the operation's own values, and it decides whether a
  # full-device observation still describes the device as it is now.
  summary["capacity_note"] = newJString(association.capacityNote)
  summary["registration_note"] = newJString(association.registrationNote)
  let current = association.capacityNote.len == 0
  summary["applies_to_current_capacity"] = newJBool(current)
  if not current:
    summary["applicability"] = newJString("this observation was made against " &
      "the capacity the operation recorded; it describes that capacity and is " &
      "not presented as a qualification of the capacity the device reports now")
  var adverseNode = newJArray()
  for item in adverse:
    adverseNode.add newJString(item)
  summary["adverse"] = adverseNode
  summary

proc selectEvidence(attempts: seq[JsonNode]): JsonNode =
  ## The explicit three-way selection over one collection's attempts, which
  ## must already be newest first.
  ##
  ## The three answers are different questions and are never collapsed:
  ##
  ##   * `latest_attempt` is the newest attempt whatever its outcome, so a
  ##     newer refusal or cancellation stays visible;
  ##   * `latest_published_receipt` is the newest attempt that published any
  ##     durable receipt - a refusal publishes one and establishes nothing;
  ##   * `latest_established` is the newest attempt that actually established
  ##     a measurement. A newer refusal therefore neither erases the last
  ##     established observation nor is concealed by it.
  var selected = newJObject()
  selected["latest_attempt"] = newJNull()
  selected["latest_published_receipt"] = newJNull()
  selected["latest_established"] = newJNull()
  if attempts.len == 0:
    return selected
  selected["latest_attempt"] = attempts[0]
  for attempt in attempts:
    if selected["latest_published_receipt"].kind == JNull and
       attempt["receipt_published"].getBool:
      selected["latest_published_receipt"] = attempt
    if selected["latest_established"].kind == JNull and
       attempt["establishes_evidence"].getBool:
      selected["latest_established"] = attempt
    if selected["latest_published_receipt"].kind != JNull and
       selected["latest_established"].kind != JNull:
      break
  selected

func includesIndex(indices: seq[int], index: int): bool =
  ## Whether an index appears in a list of indices.
  for candidate in indices:
    if candidate == index:
      return true
  false

proc diagnosticDocument*(state: ServiceState, jobId: string, page: int):
    tuple[ok: bool, reason: string, document: JsonNode] =
  ## The bounded diagnostic detail of one operation.
  ##
  ## Only the operation's own terminal receipt is read. The projection neither
  ## walks the job registry nor another attempt's evidence, so serving one
  ## detail costs exactly one bounded receipt read no matter how much history
  ## the state directory holds.
  let found = state.findJob(jobId)
  if not found.ok:
    return (ok: false, reason: "no_job", document: newJNull())
  let receipt = readTerminal(state.config.stateDirectory, found.record.jobId)
  if not receipt.ok:
    return (ok: false, reason: "no_terminal_receipt", document: newJNull())
  var document = diagnosticDetail(receipt.node, page)
  document["job_id"] = newJString(found.record.jobId)
  document["operation"] = newJString(found.record.operation)
  document["execution_state"] = newJString(stateName(found.record.state))
  document["device_key"] = newJString(found.record.deviceKey)
  document["page"] = newJInt(page)
  (ok: true, reason: "", document: document)

proc devicesDocument*(state: ServiceState): JsonNode =
  ## The inventory as the surfaces publish it.
  ##
  ## An active operation is attributed to a card only when a **stable**
  ## identity matches, and the card carries the same view that
  ## `/api/v1/jobs` publishes, so that the card and the operation cannot
  ## disagree about coverage, throughput or execution state. The association
  ## is resolved once across the whole inventory: an operation that more than
  ## one observed device confirms is attributed to none of them, and a kernel
  ## number that names another disk is reported as such and attributes
  ## nothing.
  type
    ActiveOperation = object
      ## One active job and the device, if any, the inventory singled out.
      record: JobRecord
      unique: bool
      deviceIndex: int
      matchIndices: seq[int]
      association: Association
    AttributedEvidence = object
      ## One terminal job that a stable identity attributes to one observed
      ## device, the evidence collection its operation belongs to, and the
      ## association that decided the attribution.
      record: JobRecord
      deviceIndex: int
      kind: int
      association: Association
  var root = newJObject()
  root["schema_version"] = newJInt(1)
  root["observed_at"] = newJString(state.inventory.observedAt)
  root["complete"] = newJBool(state.inventory.complete)
  root["failure"] = newJString(state.inventoryFailure)
  var devices = newJArray()
  var identities = newSeq[DeviceIdentity](state.inventory.devices.len)
  for index, observation in state.inventory.devices:
    identities[index] = observedIdentity(observation)
  var activeOperations: seq[ActiveOperation] = @[]
  var attributedEvidence: seq[AttributedEvidence] = @[]
  for record in state.jobs:
    let resolved = resolveAssociation(recordedIdentity(record), identities)
    if isTerminal(record.state):
      # A terminal job is not an active operation, but it is still evidence:
      # when a single observed device carries the same stable identity the job
      # is attributed to that device as persistent evidence. An ambiguous,
      # conflicting or unavailable association attributes nothing, so evidence
      # is never handed to an arbitrary disk.
      let kind = evidenceOperationKind(record.operation)
      if kind != 0 and resolved.unique and resolved.deviceIndex >= 0 and
         resolved.deviceIndex < identities.len:
        attributedEvidence.add AttributedEvidence(record: record,
          deviceIndex: resolved.deviceIndex, kind: kind,
          association: resolved.association)
      continue
    activeOperations.add ActiveOperation(record: record, unique: resolved.unique,
      deviceIndex: resolved.deviceIndex, matchIndices: resolved.matchIndices,
      association: resolved.association)
  var fleetSas = 0
  var fleetSata = 0
  var fleetNvme = 0
  var fleetOther = 0
  var surfaceEvidence = 0
  var diagnosticEvidence = 0
  var unassessed = 0
  var attention = 0
  for index, observation in state.inventory.devices:
    var document = deviceDocument(observation)
    document["operation"] = newJString("")
    document["job_id"] = newJString("")
    document["job"] = newJObject()
    var unattributed = newJObject()
    var attributed = false
    for entry in activeOperations:
      if entry.unique and entry.deviceIndex == index:
        let association = entry.association
        document["operation"] = newJString(entry.record.operation)
        document["job_id"] = newJString(entry.record.jobId)
        document["job"] = state.jobView(entry.record)
        var link = newJObject()
        link["state"] = newJString(stateName(association.state))
        link["basis"] = newJString(association.basis)
        link["reason"] = newJString(association.reason)
        link["registration_note"] = newJString(association.registrationNote)
        document["operation_association"] = link
        var eligibility = newJObject()
        eligibility["state"] = newJString("submitted")
        eligibility["reason"] =
          newJString("the worker decides admission before it acquires the " &
                     "device; acceptance is submission, not admission")
        document["eligibility"] = eligibility
        attributed = true
        break
      if not entry.unique and entry.association.state == asAmbiguous and
         includesIndex(entry.matchIndices, index):
        # More than one observed device confirms the operation. This card is
        # one of them and is therefore given nothing: the ambiguity says the
        # inventory cannot single out the disk the operation touched.
        unattributed["job_id"] = newJString(entry.record.jobId)
        unattributed["association"] =
          newJString(stateName(entry.association.state))
        unattributed["reason"] = newJString(entry.association.reason)
      elif not entry.unique and
           entry.association.state in {asConflict, asUnavailable} and
           entry.record.deviceKey == observation.key:
        # The kernel position matches, the identity does not. The operation
        # is **not** attributed to this card; the card states why, so that
        # an operator is never told a replacement disk is being scanned.
        unattributed["job_id"] = newJString(entry.record.jobId)
        unattributed["association"] =
          newJString(stateName(entry.association.state))
        unattributed["reason"] = newJString(entry.association.reason)
    if not attributed and unattributed.len > 0:
      document["operation_unattributed"] = unattributed
    # ---- the device-level evidence projection ------------------------------
    #
    # The evidence is selected from the **terminal** jobs the stable identity
    # attributes to this device, not from the active list: a diagnostic that
    # finished in a second stays attached to its disk after it leaves the
    # active list. Each attempt is summarised once and the three-way selection
    # reads those summaries, so the fleet counters, the card and the detail
    # panel all read one projection.
    var surfaceAttempts: seq[JsonNode] = @[]
    var diagnosticAttempts: seq[JsonNode] = @[]
    for entry in attributedEvidence:
      if entry.deviceIndex != index:
        continue
      if entry.kind == 1 and surfaceAttempts.len >= MaxEvidencePerCollection:
        continue
      if entry.kind == 2 and diagnosticAttempts.len >= MaxEvidencePerCollection:
        continue
      let summary = state.evidenceSummary(entry.record, entry.kind,
                                          entry.association)
      if entry.kind == 1:
        surfaceAttempts.add summary
      elif entry.kind == 2:
        diagnosticAttempts.add summary
    var evidence = newJObject()
    evidence["surface"] = selectEvidence(surfaceAttempts)
    evidence["diagnostic"] = selectEvidence(diagnosticAttempts)
    evidence["collection_bound"] = newJInt(MaxEvidencePerCollection)
    document["evidence"] = evidence
    # ---- the fleet counters -------------------------------------------------
    #
    # A device is counted as carrying established evidence only when an attempt
    # actually established a measurement. A refusal that published a durable
    # receipt but measured nothing therefore never increments the count: the
    # count is of observations, not of files.
    case observation.protocol.toLowerAscii
    of "sas": inc fleetSas
    of "sata": inc fleetSata
    of "nvme": inc fleetNvme
    else: inc fleetOther
    let surfaceEstablished =
      evidence["surface"]["latest_established"].kind != JNull
    let diagnosticEstablished =
      evidence["diagnostic"]["latest_established"].kind != JNull
    if surfaceEstablished: inc surfaceEvidence
    if diagnosticEstablished: inc diagnosticEvidence
    if not surfaceEstablished and not diagnosticEstablished: inc unassessed
    # ---- the attention decision --------------------------------------------
    #
    # Attention is one decision with explicit reasons, and the fleet counter
    # and the frontend filter read the **same** decision rather than each
    # deriving its own. A reason is published only when the evidence the
    # service holds supports it: an established verdict that is not an
    # attestation, an attempt that failed or was refused, or an adverse
    # observation the receipt itself states. There is no health score here and
    # no new media acceptance policy - the reasons point at what was observed.
    var attentionReasons = newJArray()
    if surfaceEstablished:
      let plantedVerdict =
        evidence["surface"]["latest_established"]["media_verdict"].getStr
      if plantedVerdict.len > 0 and plantedVerdict != "SURFACE_ATTESTED":
        attentionReasons.add newJString(
          "the established surface observation concluded " & plantedVerdict)
    for collection in ["surface", "diagnostic"]:
      let attempt = evidence[collection]["latest_attempt"]
      if attempt.kind != JNull and attempt["execution_state"].getStr in
          ["refused", "failed", "cancelled", "abandoned", "unresolved",
           "recovery_required"]:
        attentionReasons.add newJString("the latest " & collection &
          " attempt is " & attempt["execution_state"].getStr)
      let established = evidence[collection]["latest_established"]
      if established.kind != JNull and established.hasKey("adverse") and
         established["adverse"].kind == JArray:
        for reason in established["adverse"]:
          if reason.kind == JString:
            attentionReasons.add reason
    document["attention_reasons"] = attentionReasons
    document["needs_attention"] = newJBool(attentionReasons.len > 0)
    if attentionReasons.len > 0: inc attention
    devices.add document
  root["devices"] = devices
  var fleet = newJObject()
  var transport = newJObject()
  transport["sas"] = newJInt(fleetSas)
  transport["sata"] = newJInt(fleetSata)
  transport["nvme"] = newJInt(fleetNvme)
  transport["other"] = newJInt(fleetOther)
  fleet["transport"] = transport
  fleet["device_count"] = newJInt(state.inventory.devices.len)
  fleet["active_operations"] = newJInt(activeOperations.len)
  fleet["surface_evidence"] = newJInt(surfaceEvidence)
  fleet["diagnostic_evidence"] = newJInt(diagnosticEvidence)
  fleet["unassessed"] = newJInt(unassessed)
  fleet["attention"] = newJInt(attention)
  root["fleet"] = fleet
  var findings = newJArray()
  for finding in state.inventory.findings:
    findings.add newJString(finding)
  root["findings"] = findings
  root
