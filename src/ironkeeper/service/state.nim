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
from ironkeeper/service/atomic import utcNow, textField, observeFile,
  FileObservationKind
from ironkeeper/service/inventory import InventorySnapshot,
  observeInventory, deviceDocument, deviceHeading, DeviceObservation
from ironkeeper/service/jobs import JobRecord, JobState, stateName,
  isTerminal, readProgress, readTerminal, listJobIds, readRecord, recordJson,
  pathsOf, TerminalReceiptLimitBytes
from ironkeeper/service/association import DeviceIdentity, Association,
  AssociationState, associate, resolveAssociation, stateName, confirmed,
  evidenceRank, asNotObserved, asConflict, asUnavailable, asAmbiguous,
  CapacityApplicability, RegistrationConsistency, caConfirmedComparable,
  caConfirmedDiffering, caUnknown, rcConsistent, rcChanged, rcUnknown,
  countStableIdentity
from ironkeeper/service/progressmath import basisPointsFromText, humanDuration,
  parseExactBytes, BasisPointMaximum
from ironkeeper/service/disposition import admissionDecisionOf, classifyReceipt,
  DiagnosticOperationName
from ironkeeper/service/checkpoint import Checkpoint, readCheckpoint,
  conservesIdentity, CheckpointBinding
from ironkeeper/service/diagnostic_view import evidenceMeasurements,
  diagnosticDetail
from ironkeeper/service/submission import readSubmission
from ironkeeper/service/evidenceindex import EvidenceIndex, newEvidenceIndex,
  beginRefresh, receiptDocument, indexReport
from ironkeeper/service/derivedevidence import bindDerived,
  DerivedDocumentLimitBytes, DerivedInterpretationFile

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
    evidenceIndex*: EvidenceIndex
      ## The per-process index of the terminal receipts already read. The
      ## module that owns it is `service/evidenceindex`; the state only holds
      ## the handle, so a refresh reads an unchanged receipt once and a
      ## changed one again.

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
  result.evidenceIndex = newEvidenceIndex()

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

func durabilityOf*(receipt: JsonNode, published: bool,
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
  MaxAttemptsPublished* = 8
    ## The bounded number of attempt summaries one device document restates.
    ##
    ## This bounds the **document**, not the selection: every attributed
    ## terminal attempt is examined, so an established observation is never
    ## lost behind a run of newer refusals, and each receipt is read once
    ## through the process evidence index, so an unchanged history costs no
    ## parsing on a repeated refresh.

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
    ##
    ## The facts a receipt can state are counted **separately**, because a
    ## surface that collapses them reports an observation that was never made:
    ##
    ##   * `issuedCommands` - commands that reached a transport (a refused
    ##     command reached no device and is not counted here);
    ##   * `capturedResponses` - evidence rows carrying retained response
    ##     bytes;
    ##   * `establishedMeasurements` - observations the incumbent contract
    ##     marks `observed` and that carry a value;
    ##   * `capabilityConclusions` - pages whose support the receipt
    ##     established (a conclusion about the device, not a measurement);
    ##   * `partialCoverage` / `fullCoverage` - the surface coverage the read
    ##     measured;
    ##   * `established` - a **measurement** exists, and nothing else.
    issuedCommands: int
    capturedResponses: int
    establishedMeasurements: int
    capabilityConclusions: int
    partialCoverage: bool
    fullCoverage: bool
    established: bool
    reason: string
    adverse: seq[string]

func establishedStatus(status: string): bool =
  ## Whether an observation status the incumbent vocabulary publishes states a
  ## measurement. `observed` is the only status that does: `derived` is a
  ## computation over another value, and `unavailable`, `unsupported`,
  ## `invalid` and `conflicting` all state the absence of one.
  status == "observed"

func capabilityConclusive(support: string): bool =
  ## Whether a capability record states an established conclusion about the
  ## device. `unknown` and `advertised` state nothing the device demonstrated.
  support in ["observed_supported", "observed_unsupported",
              "command_unsupported", "contradictory"]

func capturedResponseCount(receipt: JsonNode): int =
  ## The number of diagnostic evidence rows that carry retained bytes.
  ##
  ## A row is published for every command the plan issued, so the number of
  ## rows is a fact about the attempt. Only a row with bytes behind it carries
  ## a response a decoder could read.
  if not receipt.hasKey("command_evidence") or
     receipt["command_evidence"].kind != JArray:
    return 0
  for entry in receipt["command_evidence"]:
    if entry.kind != JObject:
      continue
    let rawBytes = exactDecimal(
      if entry.hasKey("raw_bytes"): entry["raw_bytes"] else: newJNull())
    let rawHex = if entry.hasKey("raw_hex") and entry["raw_hex"].kind == JString:
                   entry["raw_hex"].getStr else: ""
    if (rawBytes.len > 0 and statesPositive(rawBytes)) or rawHex.len > 0:
      inc result

func issuedCommandCount(receipt: JsonNode): int =
  ## The number of commands that reached a transport.
  ##
  ## The receipt's own `assessment.issued_commands` is authoritative when it is
  ## published; otherwise the evidence rows are counted and the rows a guard
  ## refused are excluded, because a refused command reached no device.
  if receipt.hasKey("assessment") and receipt["assessment"].kind == JObject:
    let published = exactDecimal(
      if receipt["assessment"].hasKey("issued_commands"):
        receipt["assessment"]["issued_commands"] else: newJNull())
    if published.len > 0:
      try:
        return parseInt(published)
      except ValueError:
        return 0
  if not receipt.hasKey("command_evidence") or
     receipt["command_evidence"].kind != JArray:
    return 0
  for entry in receipt["command_evidence"]:
    if entry.kind == JObject and memberText(entry, "outcome") ==
       "refused_by_authority":
      continue
    inc result

func measurementCount(receipt: JsonNode): int =
  ## The number of observations the incumbent contract establishes as
  ## measured: status `observed`, with a value behind it.
  if not receipt.hasKey("observations") or
     receipt["observations"].kind != JArray:
    return 0
  for observation in receipt["observations"]:
    if observation.kind != JObject:
      continue
    if not establishedStatus(memberText(observation, "status")):
      continue
    if memberText(observation, "value").len == 0:
      continue
    inc result

func capabilityConclusionCount(receipt: JsonNode): int =
  ## The number of pages whose support the receipt established.
  if not receipt.hasKey("capabilities") or
     receipt["capabilities"].kind != JArray:
    return 0
  for record in receipt["capabilities"]:
    if record.kind == JObject and
       capabilityConclusive(memberText(record, "support")):
      inc result

func collectAdverse(receipt: JsonNode): seq[string] =
  # The adverse observations are the receipt's own statements, never a health
  # score and never a new acceptance policy: an operator is pointed at what the
  # device reported, not told what to conclude about it. The collection runs for
  # **both** collections, because a surface receipt states adverse facts of its
  # own - a rejection verdict, a reason code, a grown defect count - and a
  # surface observation that reports one is as adverse as a diagnostic one.
  result = @[]
  var codes: seq[string] = @[]
  if receipt.hasKey("reasons") and receipt["reasons"].kind == JArray:
    for entry in receipt["reasons"]:
      let code = memberText(entry, "code")
      if code.len > 0:
        codes.add code
  if codes.len > 0:
    result.add("the receipt states the reason codes " & codes.join(", "))
  let verdict = memberText(receipt, "verdict")
  if verdict == "REJECTED":
    result.add("the established surface observation concluded REJECTED, " &
      "which is not approvable storage")
  if receipt.hasKey("non_medium_errors") and
     receipt["non_medium_errors"].kind == JArray and
     receipt["non_medium_errors"].len > 0:
    result.add("the receipt states " & $receipt["non_medium_errors"].len &
      " non-medium error observation(s)")
  if receipt.hasKey("pending_defects") and receipt["pending_defects"].kind == JObject:
    let pending = receipt["pending_defects"]
    if pending.hasKey("count_observed") and pending["count_observed"].kind == JBool and
       pending["count_observed"].getBool:
      let count = exactDecimal(
        if pending.hasKey("count"): pending["count"] else: newJNull())
      if count.len > 0 and statesPositive(count):
        result.add("the receipt states " & count & " grown pending defect(s)")
  if receipt.hasKey("comparisons") and receipt["comparisons"].kind == JArray:
    for entry in receipt["comparisons"]:
      if memberText(entry, "name") != "scsi.grown_defect_count":
        continue
      let relation = memberText(entry, "relation")
      if relation.len > 0 and relation != "unchanged":
        result.add("the receipt states the grown defect count is " & relation)
  if receipt.hasKey("background_scan") and receipt["background_scan"].kind == JObject:
    let scan = receipt["background_scan"]
    if scan.hasKey("events") and scan["events"].kind == JArray:
      var unresolved = 0
      for event in scan["events"]:
        if event.kind == JObject and event.hasKey("unresolved") and
           event["unresolved"].kind == JBool and event["unresolved"].getBool:
          inc unresolved
      if unresolved > 0:
        result.add("the background scan retains " & $unresolved &
          " unresolved event(s)")

func assessEvidence(receipt: JsonNode, kind: int): EvidenceAssessment =
  ## Whether a published receipt establishes an **actual measurement**, and the
  ## adverse observations it states.
  ##
  ## Publication is not establishment, and neither is a command row. A refusal
  ## publishes a durable receipt that issued no command and read no byte; a
  ## diagnostic that ran may publish one row per planned command while every
  ## response was a transport failure, a guard refusal, a malformed page or an
  ## unsupported subpage. None of those is a measured device quantity, so none
  ## of them makes `established` true.
  ##
  ## The rule therefore reads the evidence the receipt **itself** establishes,
  ## in the incumbent vocabulary: a surface receipt establishes the byte
  ## coverage it measured, and a diagnostic receipt establishes the
  ## observations its own `status` marks `observed`. A capability conclusion
  ## and a measured value are both published, and they are never each other.
  ##
  ## A cancelled or incomplete operation that measured a prefix of its work
  ## retains that partial evidence: the question is whether a measurement
  ## happened, not whether it finished.
  result = EvidenceAssessment(established: false, reason: "",
                              adverse: @[], issuedCommands: 0,
                              capturedResponses: 0, establishedMeasurements: 0,
                              capabilityConclusions: 0, partialCoverage: false,
                              fullCoverage: false)
  if receipt.isNil or receipt.kind != JObject:
    result.reason = "the receipt is not a document this projection can read"
    return
  # The adverse statements are collected once, for **both** collections: a
  # surface receipt states adverse facts of its own - a rejection verdict, a
  # reason code, a grown defect count - and an observation that reports one is
  # as adverse as a diagnostic one.
  result.adverse = collectAdverse(receipt)
  if kind == 1:
    var bytesRead = ""
    var capacity = ""
    var claimedComplete = false
    if receipt.hasKey("coverage") and receipt["coverage"].kind == JObject:
      let coverage = receipt["coverage"]
      bytesRead = exactDecimal(
        if coverage.hasKey("bytes_read"): coverage["bytes_read"] else: newJNull())
      capacity = exactDecimal(
        if coverage.hasKey("capacity_bytes"): coverage["capacity_bytes"]
        else: newJNull())
      claimedComplete = coverage.hasKey("complete") and
        coverage["complete"].kind == JBool and coverage["complete"].getBool
    if bytesRead.len > 0 and statesPositive(bytesRead):
      result.established = true
      result.partialCoverage = true
      # ---- the validated coverage projection -------------------------------
      #
      # A full-surface observation is established from the **exact byte
      # counts**, never from the receipt's self-reported basis points or its
      # `complete` flag alone: a contradictory pair of counts must not produce
      # a full-coverage indicator. The conversion is the incumbent exact one,
      # so a count that would overflow it refuses rather than wrapping.
      let validated = basisPointsFromText(bytesRead, capacity)
      if claimedComplete and validated.ok and
         validated.basisPoints == BasisPointMaximum and bytesRead == capacity:
        result.fullCoverage = true
      result.reason = "the receipt states " & bytesRead & " of " &
        (if capacity.len > 0: capacity else: "an unstated capacity") &
        " bytes read, so it establishes the partial surface coverage it " &
        "measured" &
        (if result.fullCoverage:
           "; the exact counts state the whole capacity, so the observation " &
             "completed the full surface"
         else:
           "; no full-surface observation is claimed from it")
    else:
      result.reason = "the receipt states no measured byte, so it establishes " &
        "no observation of the medium"
    return
  # ---- the diagnostic collection -------------------------------------------
  result.issuedCommands = issuedCommandCount(receipt)
  result.capturedResponses = capturedResponseCount(receipt)
  result.establishedMeasurements = measurementCount(receipt)
  result.capabilityConclusions = capabilityConclusionCount(receipt)
  result.established = result.establishedMeasurements > 0
  if result.established:
    result.reason = "the receipt establishes " &
      $result.establishedMeasurements & " measured observation(s) whose status " &
      "is observed, out of " & $result.issuedCommands & " issued command(s) " &
      "and " & $result.capturedResponses & " captured response(s)"
  elif result.capabilityConclusions > 0:
    result.reason = "the receipt establishes " & $result.capabilityConclusions &
      " capability conclusion(s) but no measured observation: " &
      $result.issuedCommands & " command(s) were issued and " &
      $result.capturedResponses & " response(s) captured, and a capability " &
      "conclusion is not a measurement"
  else:
    result.reason = "the receipt establishes no measured observation: " &
      $result.issuedCommands & " command(s) were issued and " &
      $result.capturedResponses & " response(s) captured, and neither an " &
      "issued command nor a captured response is a measured device quantity"

func optionalCount(assessment: JsonNode, key: string): JsonNode =
  ## A count the receipt itself states, or an explicit null.
  ##
  ## A receipt published before a member existed does not acquire it
  ## retrospectively: absence stays unknown rather than becoming zero, so a
  ## historical report is never described with today's accounting.
  if assessment.kind == JObject and assessment.hasKey(key) and
     assessment[key].kind == JInt:
    newJInt(assessment[key].getInt)
  else:
    newJNull()

func diagnosticDimensions(receipt: JsonNode): JsonNode =
  ## The diagnostic dimensions the receipt itself states, kept apart.
  ##
  ## Diagnostic completeness is the receipt's own `assessment.completeness`.
  ## It is **not** the top-level `evidence_complete` member, which states
  ## whether the retained bytes are the whole declared capture: retention
  ## completeness stays retention completeness. The logical question roster, the
  ## transport command roster, acquisition expansions and evidence retention are
  ## published as separate members, so no consumer can derive one of them from
  ## another - a successful execution is not completeness, a response count is
  ## not an answered question, and retained bytes are not a measured quantity.
  result = newJObject()
  let assessment =
    if receipt.kind == JObject and receipt.hasKey("assessment") and
       receipt["assessment"].kind == JObject: receipt["assessment"]
    else: newJNull()
  var completeness = ""
  if assessment.kind == JObject:
    completeness = textField(assessment, "completeness")
  result["diagnostic_completeness"] =
    if completeness.len > 0: newJString(completeness) else: newJNull()
  # The logical questions the profile planned and the ones the run reached. A
  # report published before these members existed leaves them unknown: the
  # current plan is never attached to it retrospectively.
  result["planned_questions"] = optionalCount(assessment, "planned_questions")
  result["attempted_questions"] = optionalCount(assessment, "attempted_questions")
  # The transport commands that carried the questions. One logical question can
  # take several commands, so a command is not a question.
  result["planned_commands"] = optionalCount(assessment, "planned_commands")
  result["issued_commands"] = optionalCount(assessment, "issued_commands")
  result["unattempted_commands"] = optionalCount(assessment, "unattempted_commands")
  result["refused_commands"] = optionalCount(assessment, "refused_commands")
  result["acquisition_expansions"] =
    optionalCount(assessment, "acquisition_expansions")
  # Evidence retention is its own dimension: how much of the declared capture
  # was retained, not whether the questions were answered.
  result["evidence_retention_completeness"] =
    if receipt.kind == JObject and receipt.hasKey("evidence_complete") and
       receipt["evidence_complete"].kind == JBool:
      newJString(if receipt["evidence_complete"].getBool: "complete" else: "partial")
    else: newJNull()

proc evidenceSummary(state: ServiceState, index: EvidenceIndex,
                     record: JobRecord, kind: int,
                     association: Association): JsonNode =
  ## The bounded summary of one attributed attempt.
  ##
  ## The summary states whether a terminal receipt was published, whether it
  ## establishes a measurement, and what it concluded. It also publishes the
  ## identity the operation was **accepted against** and the consistency facts
  ## the association established, so a historical observation is never
  ## described with attributes the device reports today.
  ##
  ## The receipt is read through the process evidence index, so an unchanged
  ## receipt is parsed once and reused: the correctness of the selection below
  ## does not depend on how many attempts precede an observation, and the cost
  ## of a refresh does not grow with the history it already knows.
  let receipt = index.receiptDocument(state.config.stateDirectory,
                                      record.jobId)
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
    summary["establishes_full_surface"] = newJBool(assessment.fullCoverage)
    summary["establishes_partial_coverage"] = newJBool(assessment.partialCoverage)
    summary["evidence_counts"] = newJObject()
    summary["evidence_counts"]["issued_commands"] = newJInt(assessment.issuedCommands)
    summary["evidence_counts"]["captured_responses"] =
      newJInt(assessment.capturedResponses)
    summary["evidence_counts"]["established_measurements"] =
      newJInt(assessment.establishedMeasurements)
    summary["evidence_counts"]["capability_conclusions"] =
      newJInt(assessment.capabilityConclusions)
    summary["evidence_reason"] = newJString(assessment.reason)
    # The dimension block is additive: the four counts above remain as they are,
    # and the independent dimensions the receipt states are published beside
    # them, so a consumer never has to infer one from another.
    summary["diagnostic_dimensions"] = diagnosticDimensions(receipt.node)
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
  # The three-valued applicability is published as its own fact. An empty note
  # is **not** read as agreement: a pair of records that state no capacity
  # cannot be compared, and presenting that silence as a confirmed match would
  # qualify a capacity nobody measured.
  summary["capacity_applicability"] = newJString($association.capacity)
  summary["registration_consistency"] = newJString($association.registration)
  case association.capacity
  of caConfirmedComparable:
    summary["applies_to_current_capacity"] = newJBool(true)
  of caConfirmedDiffering:
    summary["applies_to_current_capacity"] = newJBool(false)
    summary["applicability"] = newJString("this observation was made against " &
      "the capacity the operation recorded; it describes that capacity and is " &
      "not presented as a qualification of the capacity the device reports now")
  of caUnknown:
    # Unknown applicability is not `false` and not `true`: the key is absent so
    # that a reader cannot mistake it for either.
    discard
  if association.capacity == caUnknown:
    summary["applicability"] = newJString("the recorded and the observed " &
      "capacity cannot be compared, so whether this observation describes the " &
      "device as it is now is unknown; it is not presented as a current " &
      "qualification")
  var adverseNode = newJArray()
  for item in adverse:
    adverseNode.add newJString(item)
  summary["adverse"] = adverseNode
  summary

proc selectEvidence(attempts: seq[JsonNode]): JsonNode =
  ## The explicit selection over one collection's attempts.
  ##
  ## The attempts are ordered here by their **own** identity - the acceptance
  ## instant the record stated, then the job identity as a deterministic
  ## tie-break - so that the answer does not depend on the order the registry
  ## happened to be traversed in. A caller that supplies a different traversal
  ## order still gets the same newest attempt.
  ##
  ## The answers are different questions and are never collapsed:
  ##
  ##   * `latest_attempt` is the newest attempt whatever its outcome, so a
  ##     newer refusal or cancellation stays visible;
  ##   * `latest_published_receipt` is the newest attempt that published any
  ##     durable receipt - a refusal publishes one and establishes nothing;
  ##   * `latest_established` is the newest attempt that actually established
  ##     a measurement. A newer refusal therefore neither erases the last
  ##     established observation nor is concealed by it;
  ##   * `latest_full_surface` is the newest attempt that **completed the whole
  ##     surface**. A newer partial scan establishes its own partial coverage
  ##     and does not erase the fact that the medium was once read in full;
  ##   * `latest_adverse_established` is the newest established attempt that
  ##     stated an adverse observation, so an adverse fact is not hidden by a
  ##     newer clean or empty one.
  var selected = newJObject()
  selected["latest_attempt"] = newJNull()
  selected["latest_published_receipt"] = newJNull()
  selected["latest_established"] = newJNull()
  selected["latest_full_surface"] = newJNull()
  selected["latest_adverse_established"] = newJNull()
  # How many attempts this collection actually examined. It is published on the
  # selection itself because that is the fact the selection rests on: an
  # established observation behind a run of newer refusals is only discoverable
  # because every attempt was examined.
  selected["attempts_examined"] = newJInt(attempts.len)
  if attempts.len == 0:
    return selected
  var ordered = attempts
  ordered.sort(proc (a, b: JsonNode): int =
    let byTime = cmp(memberText(b, "accepted_at"), memberText(a, "accepted_at"))
    if byTime != 0: byTime
    else: cmp(memberText(b, "job_id"), memberText(a, "job_id")))
  selected["latest_attempt"] = ordered[0]
  for attempt in ordered:
    if selected["latest_published_receipt"].kind == JNull and
       attempt["receipt_published"].getBool:
      selected["latest_published_receipt"] = attempt
    if selected["latest_established"].kind == JNull and
       attempt["establishes_evidence"].getBool:
      selected["latest_established"] = attempt
    if selected["latest_full_surface"].kind == JNull and
       attempt.hasKey("establishes_full_surface") and
       attempt["establishes_full_surface"].kind == JBool and
       attempt["establishes_full_surface"].getBool:
      selected["latest_full_surface"] = attempt
    if selected["latest_adverse_established"].kind == JNull and
       attempt["establishes_evidence"].getBool and
       attempt.hasKey("adverse") and attempt["adverse"].kind == JArray and
       attempt["adverse"].len > 0:
      selected["latest_adverse_established"] = attempt
  selected

func includesIndex(indices: seq[int], index: int): bool =
  ## Whether an index appears in a list of indices.
  for candidate in indices:
    if candidate == index:
      return true
  false

const
  DiagnosticReceiptIdentityMembers = ["schema_version", "subject", "observed_at"]
    ## The identity members a diagnostic receipt states about itself.
  DiagnosticReceiptReportMembers = ["plan", "observations", "assessment",
    "evidence_bytes", "evidence_complete"]
    ## The report members the diagnostic projection reads. A document that is a
    ## JSON object but carries none of these is not a diagnostic report, however
    ## well-formed it is.

func diagnosticReceiptFailure(node: JsonNode, jobId: string): string =
  ## Why a document is **not** the diagnostic receipt of `jobId`, or the empty
  ## string when it is.
  ##
  ## Retrieval and validity are different statements. `terminalReceipt` answers
  ## "were the preserved bytes retrieved"; this answers "are those bytes the
  ## diagnostic receipt of the job that was asked for". A syntactically valid
  ## JSON object is not a diagnostic receipt: an empty object, an unrelated
  ## document, another job's receipt or a *surface* receipt are all well-formed
  ## and none of them may establish a diagnostic interpretation as if it were
  ## the evidence for this operation.
  ##
  ## The vocabulary is the incumbent one - `DiagnosticOperationName` is the
  ## operation name the classifier in `disposition` already recognises, and the
  ## members named here are the members the operation actually publishes (taken
  ## from the historical receipt, not invented).
  if node.isNil or node.kind != JObject:
    return "the bytes are not a document this service can read"
  # ---- the operation and the report type -----------------------------------
  # A diagnostic report is recognised by the operation name the incumbent
  # classifier uses and by the `execution` block it publishes. A surface
  # receipt has neither, so presenting one as diagnostic evidence is refused
  # rather than projected.
  let operation = textField(node, "operation")
  if operation != DiagnosticOperationName:
    return "the document names the operation \"" & operation & "\" and a " &
      "diagnostic receipt names \"" & DiagnosticOperationName & "\""
  if not node.hasKey("execution") or node["execution"].kind != JObject:
    return "the document publishes no execution block, so it is not a " &
      "diagnostic report"
  # ---- the requested job ---------------------------------------------------
  # A receipt that belongs to another job is another operation's evidence. The
  # identity is taken from the receipt itself, never from the request.
  var statedJob = textField(node, "job_id")
  if statedJob.len == 0:
    statedJob = textField(node, "service_job_id")
  if statedJob.len == 0:
    return "the document states no job identity, so it cannot be attributed " &
      "to the requested job"
  if statedJob != jobId:
    return "the document belongs to the job " & statedJob & " and the request " &
      "names " & jobId & ", so it is another operation's evidence"
  # ---- the identity and report members the projection reads ----------------
  var missing: seq[string] = @[]
  for member in DiagnosticReceiptIdentityMembers:
    if not node.hasKey(member):
      missing.add member
  for member in DiagnosticReceiptReportMembers:
    if not node.hasKey(member):
      missing.add member
  if missing.len > 0:
    return "the document omits the mandatory member(s) " & missing.join(", ") &
      ", so it is not a complete diagnostic receipt"
  # ---- the mandatory members must also be **valid** ------------------------
  # Presence alone is not validity. A document that carries every mandatory key
  # and sets it to `null` establishes nothing, and a projection built from it
  # would publish an absence as an established measurement: a null `observations`
  # would present "the acquisition observed nothing" for a document that never
  # made that statement.
  #
  # The kinds checked below are the ones the incumbent evidence actually
  # publishes, so no shape is invented and the historical receipt is not
  # retroactively rejected: the historical receipt of `job-20261214T122710Z-0001`
  # states `schema_version` as an integer, `subject` as a ten-member object,
  # `observed_at` as a timestamp string, `plan` as an **array**, `observations`
  # as an array, `assessment` as an object, `evidence_bytes` as an **integer**
  # and `evidence_complete` as a boolean, while the fixtures publish `plan` as an
  # object and `evidence_bytes` as an object. A member is therefore accepted in
  # either published shape and refused when it is null, empty or of a kind
  # neither shape uses.
  if node["schema_version"].kind != JInt:
    return "the document does not state an integer schema_version"
  if node["subject"].kind != JObject or node["subject"].len == 0:
    return "the document states no subject"
  if node["observed_at"].kind != JString or
     node["observed_at"].getStr.len == 0:
    return "the document states no observation instant"
  if node["plan"].kind notin {JObject, JArray}:
    return "the document publishes no plan"
  if node["observations"].kind != JArray:
    return "the document publishes no observation list"
  if node["assessment"].kind != JObject:
    return "the document publishes no assessment"
  if node["evidence_bytes"].kind notin {JInt, JObject}:
    return "the document publishes no captured-byte count"
  if node["evidence_complete"].kind != JBool:
    return "the document does not state whether its evidence is complete"
  # ---- the execution block must state an execution -------------------------
  # An empty execution object is the shape of a report that carries the member
  # without making the statement the member exists to make.
  if not node["execution"].hasKey("state") or
     textField(node["execution"], "state").len == 0:
    return "the execution block states no execution state"
  # ---- two contradictory job identities ------------------------------------
  # A document that names one job in `job_id` and another in `service_job_id`
  # does not establish which operation it is the evidence of, so it is refused
  # rather than attributed to whichever member was read first.
  let statedJobId = textField(node, "job_id")
  let statedServiceJobId = textField(node, "service_job_id")
  if statedJobId.len > 0 and statedServiceJobId.len > 0 and
     statedJobId != statedServiceJobId:
    return "the document states job_id \"" & statedJobId & "\" and " &
      "service_job_id \"" & statedServiceJobId & "\", so it does not " &
      "establish which operation it is the evidence of"
  ""

proc linkEscape(stateDirectory, path: string): string =
  ## The first component of `path` at or below `stateDirectory` that is a
  ## symbolic link, or the empty string when every component is a real entry.
  ##
  ## A symbolic link is not a published artefact: it is a namespace entry that
  ## can name bytes this service never wrote, including bytes outside the state
  ## root. The enforced trust model says the state root is operator-controlled
  ## and publication is immutable, and it does **not** claim resistance to an
  ## adversarial concurrent namespace race. Under exactly that model there is one
  ## containment fact the service can and must establish: the authoritative
  ## evidence it reads is reached through real components only.
  ##
  ## The question is asked with `followSymlink = false`, so a link is reported as
  ## a link rather than being followed. A component that cannot be observed ends
  ## the walk: absence is the reader's statement to make, not this function's.
  if path.len == 0 or stateDirectory.len == 0:
    return ""
  var root = stateDirectory
  while root.len > 1 and root[^1] == '/':
    root = root[0 ..< root.len - 1]
  if not path.startsWith(root):
    return path
  var relative = path[root.len .. ^1]
  while relative.len > 0 and relative[0] == '/':
    relative = relative[1 .. ^1]
  var current = root
  for part in relative.split('/'):
    if part.len == 0:
      continue
    current = current / part
    var info: FileInfo
    try:
      info = getFileInfo(current, followSymlink = false)
    except OSError:
      return ""
    if info.kind == pcLinkToFile or info.kind == pcLinkToDir:
      return current
  ""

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
  # F14: the authoritative receipt must be reached through real components. A
  # symbolic link is a namespace entry, not a published artefact, so evidence
  # reached through one is refused rather than projected.
  if linkEscape(state.config.stateDirectory,
                pathsOf(state.config.stateDirectory,
                        found.record.jobId).terminal).len > 0:
    return (ok: false, reason: "receipt_not_contained", document: newJNull())
  let receipt = readTerminal(state.config.stateDirectory, found.record.jobId)
  if not receipt.ok:
    return (ok: false, reason: "no_terminal_receipt", document: newJNull())
  # F12: the bytes that were retrieved must also **be** the diagnostic receipt of
  # this job. A syntactically valid JSON object is not one: an empty object, an
  # unrelated document, another job's receipt or a surface receipt would
  # otherwise be projected as this operation's diagnostic evidence.
  let invalid = diagnosticReceiptFailure(receipt.node, found.record.jobId)
  if invalid.len > 0:
    return (ok: false, reason: "not_a_diagnostic_receipt", document: newJNull())
  var document = diagnosticDetail(receipt.node, page)
  # F12: a page identity is a coordinate the response is checked against, so a
  # page the roster does not contain is refused here rather than projected. An
  # *absent* roster is not an empty one: only a roster this receipt establishes
  # as present or empty is range-checked, and an established empty roster serves
  # page 0 explicitly instead of being refused.
  if page < 0:
    return (ok: false, reason: "page_out_of_range", document: newJNull())
  let eventsPage = document["events"]
  if eventsPage.kind == JObject and eventsPage.hasKey("roster_state"):
    let rosterState = eventsPage["roster_state"]
    if rosterState.kind == JString:
      let rosterName = rosterState.getStr
      if rosterName == "present":
        let pageCount =
          if eventsPage.hasKey("page_count") and
             eventsPage["page_count"].kind == JInt:
            eventsPage["page_count"].getInt
          else:
            0
        if page >= pageCount:
          return (ok: false, reason: "page_out_of_range", document: newJNull())
      elif rosterName == "empty":
        if page != 0:
          return (ok: false, reason: "page_out_of_range", document: newJNull())
  document["job_id"] = newJString(found.record.jobId)
  document["operation"] = newJString(found.record.operation)
  document["execution_state"] = newJString(stateName(found.record.state))
  document["device_key"] = newJString(found.record.deviceKey)
  document["page"] = newJInt(page)
  (ok: true, reason: "", document: document)

proc terminalReceipt*(state: ServiceState, jobId: string):
    tuple[ok: bool, reason: string, body: string] =
  ## The **original** terminal receipt of one job, byte for byte.
  ##
  ## This is the preserved evidence itself, not a projection of it: a dashboard
  ## that summarises a receipt in bounded form must be checkable against the
  ## exact bytes it summarised. The path is derived from the job identity the
  ## service already validated, never from a path a client supplies, and the
  ## read is bounded by the receipt limit the worker publish respected.
  let found = state.findJob(jobId)
  if not found.ok:
    return (ok: false, reason: "no_job", body: "")
  let paths = pathsOf(state.config.stateDirectory, found.record.jobId)
  # F14: this boundary hands back the service's **own** preserved receipt. Bytes
  # reached through a symbolic link are not that receipt, so they are refused
  # here rather than presented as the preserved evidence itself.
  if linkEscape(state.config.stateDirectory, paths.terminal).len > 0:
    return (ok: false, reason: "receipt_not_contained", body: "")
  # The retrieval goes through the incumbent bounded observation, so the bound
  # applies to the bytes actually read rather than to a size taken before the
  # read: a file that grows between the check and the read would otherwise be
  # read past the limit. The three outcomes stay distinct - absent, too large,
  # and unobservable - because they are different statements about the evidence.
  let observed = observeFile(paths.terminal, TerminalReceiptLimitBytes)
  case observed.kind
  of fokAbsent:
    (ok: false, reason: "no_terminal_receipt", body: "")
  of fokTooLarge:
    # An oversized receipt is **not** absence and **not** an unreadable one: the
    # bytes exist and this service will not consume them, which is a statement
    # about the retrieval bound rather than about the artefact.
    (ok: false, reason: "receipt_too_large", body: "")
  of fokUnobservable:
    # The receipt may exist. Reporting it as missing would be a claim the
    # observation did not establish, so the distinct reason is published.
    (ok: false, reason: "receipt_unobservable", body: "")
  of fokPresent:
    if observed.text.len == 0:
      # A published receipt is never empty. A zero-byte object at that path is
      # therefore an artefact this reader does not accept, and it is not
      # reported as "no receipt was ever published".
      (ok: false, reason: "receipt_empty", body: "")
    else:
      (ok: true, reason: "", body: observed.text)

proc derivedInterpretationDocument*(state: ServiceState, jobId: string):
    tuple[ok: bool, reason: string, document: JsonNode] =
  ## The corrected offline interpretation of one job's captured bytes.
  ##
  ## The derived document is read from the job's own directory - never from a
  ## path a client supplies - and is served only when it binds to the receipt
  ## this service holds. The original receipt stays independently retrievable,
  ## so a reader can always compare the corrected reading with the bytes it
  ## read; a missing or unbound derived document states that limitation rather
  ## than substituting another job's interpretation.
  let found = state.findJob(jobId)
  if not found.ok:
    return (ok: false, reason: "no_job", document: newJNull())
  let paths = pathsOf(state.config.stateDirectory, found.record.jobId)
  # F14: an interpretation may only be bound to a receipt reached through real
  # components. Bytes reached through a symbolic link are not this service's
  # evidence, so no binding is established from them.
  if linkEscape(state.config.stateDirectory, paths.terminal).len > 0:
    return (ok: false, reason: "receipt_not_contained", document: newJNull())
  # The binding is computed from exactly the bytes that were accepted under the
  # bound, so the digest this service compares with the derived document is the
  # digest of the receipt it actually holds - not of a file it read without a
  # limit, and not of a size it checked before reading.
  let receiptRead = observeFile(paths.terminal, TerminalReceiptLimitBytes)
  # A receipt that could not be read never establishes a binding. Only the bytes
  # that were actually accepted may be digested, because an unreadable or
  # oversized receipt has no bytes this service holds, and a derived document
  # must not be bound to a receipt whose content was never established.
  case receiptRead.kind
  of fokPresent:
    if receiptRead.text.len == 0:
      return (ok: false, reason: "receipt_empty", document: newJNull())
  of fokTooLarge:
    return (ok: false, reason: "receipt_too_large", document: newJNull())
  of fokUnobservable:
    return (ok: false, reason: "receipt_unobservable", document: newJNull())
  of fokAbsent:
    return (ok: false, reason: "no_terminal_receipt", document: newJNull())
  let receiptBytes = receiptRead.text
  # ## The binding is to a receipt, not to a non-empty byte string
  #
  # Retrieval and validation are different statements, and this is where they must
  # not be confused. `terminalReceipt` is a **raw forensic** boundary: it hands back
  # the preserved bytes byte for byte, so that a projection can be checked against
  # the evidence it summarised. Succeeding there means "the bytes were retrieved".
  # It does not mean "the bytes are a receipt".
  #
  # An applicable interpretation is a stronger claim than a retrieval, so it needs a
  # stronger basis. Bytes that are not a parseable object cannot establish one:
  # malformed evidence must never become a diagnostic result merely because it is
  # non-empty and readable. Without this guard the derived document was bound to a
  # receipt whose content had never been established, which is precisely the
  # conflation of raw evidence with validated evidence that this boundary exists to
  # prevent.
  var receiptNode: JsonNode
  try:
    receiptNode = parseJson(receiptBytes)
  except JsonParsingError:
    return (ok: false, reason: "receipt_malformed", document: newJNull())
  if receiptNode.kind != JObject:
    # A receipt is a document with members. Structural depth beyond this belongs to
    # the semantic layer; what is refused here is the absence of a document at all.
    return (ok: false, reason: "receipt_invalid", document: newJNull())
  # F12: being a JSON object is not being a diagnostic receipt. The interpretation
  # is bound to the receipt of *this* diagnostic operation, so the bytes must
  # carry that operation's identity and report - an empty object, an unrelated
  # object, another job's receipt or a surface receipt are all refused here
  # rather than bound as if they were this operation's evidence.
  let notDiagnostic = diagnosticReceiptFailure(receiptNode, found.record.jobId)
  if notDiagnostic.len > 0:
    return (ok: false, reason: "receipt_not_diagnostic", document: newJNull())
  let derivedPath = paths.root / DerivedInterpretationFile
  # F19: the derived interpretation is this service's own artefact, so it must be
  # reached through real components exactly as the receipt is. A symbolic link is
  # a namespace entry that can name bytes this service never wrote, including
  # bytes outside the state root, so a document reached through one establishes
  # no interpretation - the same rule the receipt already obeys.
  #
  # The receipt check above does not cover this: a link at the *interpretation*
  # path left the receipt legitimately contained and was, in the predecessor,
  # bound as if the service had published it.
  if linkEscape(state.config.stateDirectory, derivedPath).len > 0:
    var limitation = newJObject()
    limitation["available"] = newJBool(false)
    limitation["state"] = newJString("not_contained")
    limitation["reason"] = newJString("the stored corrected interpretation is " &
      "reached through a symbolic link, so it is not presented; a link is not " &
      "an artefact this service published, this is not a statement that no " &
      "interpretation was produced, and the original terminal receipt remains " &
      "available")
    limitation["original_receipt_available"] = newJBool(true)
    limitation["job_id"] = newJString(found.record.jobId)
    return (ok: true, reason: "derived_not_contained", document: limitation)
  let derivedRead = observeFile(derivedPath, DerivedDocumentLimitBytes)
  if derivedRead.kind != fokPresent:
    var limitation = newJObject()
    limitation["available"] = newJBool(false)
    # The three reasons a reader cannot present an interpretation are kept
    # apart, because they say different things about the artefact: nothing was
    # produced, something was produced but could not be read, and something was
    # produced that is larger than this service will read.
    case derivedRead.kind
    of fokTooLarge:
      limitation["state"] = newJString("too_large")
      limitation["reason"] = newJString("the stored corrected interpretation " &
        "is larger than the derived-document bound, so it is not presented; " &
        "the original terminal receipt remains available")
    of fokUnobservable:
      limitation["state"] = newJString("unobservable")
      limitation["reason"] = newJString("the stored corrected interpretation " &
        "could not be observed, so it is not presented; this is not a claim " &
        "that no interpretation was produced, and the original terminal " &
        "receipt remains available")
    of fokAbsent:
      limitation["state"] = newJString("absent")
      limitation["reason"] = newJString("no corrected offline interpretation " &
        "has been produced for this operation, so only the original terminal " &
        "receipt is available; the absence of an interpretation is not a " &
        "statement about the device")
    of fokPresent:
      discard
    limitation["original_receipt_available"] = newJBool(true)
    limitation["job_id"] = newJString(found.record.jobId)
    return (ok: true, reason: "derived_absent", document: limitation)
  let derivedBytes = derivedRead.text
  var derived: JsonNode
  try:
    derived = parseJson(derivedBytes)
  except JsonParsingError:
    var limitation = newJObject()
    limitation["available"] = newJBool(false)
    limitation["state"] = newJString("malformed")
    limitation["reason"] = newJString("the stored corrected interpretation is " &
      "not a document this service can read, so it is not presented; the " &
      "original terminal receipt remains available")
    limitation["original_receipt_available"] = newJBool(true)
    limitation["job_id"] = newJString(found.record.jobId)
    return (ok: true, reason: "derived_malformed", document: limitation)
  # The authoritative acquisition instant comes from the receipt bytes this
  # service holds, not from anything the derived document asserts about itself.
  var acquisitionTimestamp = ""
  try:
    let receiptNode = parseJson(receiptBytes)
    if receiptNode.kind == JObject and receiptNode.hasKey("observed_at") and
       receiptNode["observed_at"].kind == JString:
      acquisitionTimestamp = receiptNode["observed_at"].getStr
  except JsonParsingError:
    discard
  let binding = bindDerived(derived, sha256Hex(receiptBytes),
                            found.record.jobId, state.sourceCommit,
                            acquisitionTimestamp)
  if not binding.ok:
    var refused = newJObject()
    refused["available"] = newJBool(false)
    refused["state"] = newJString("refused")
    refused["reason"] = newJString(binding.reason)
    refused["original_receipt_available"] = newJBool(true)
    refused["job_id"] = newJString(found.record.jobId)
    return (ok: true, reason: "derived_refused", document: refused)
  var document = binding.document
  document["available"] = newJBool(true)
  document["state"] = newJString("bound")
  document["binding"] = newJObject()
  document["binding"]["job_id"] = newJString(found.record.jobId)
  document["binding"]["source_receipt_sha256"] =
    newJString(binding.sourceReceiptDigest)
  # Service identity, decoder identity, asserted provenance and verified
  # provenance are four separate facts and are published under four names.
  document["binding"]["service_identity"] =
    newJString(binding.serviceIdentity)
  document["binding"]["service_identity_established"] =
    newJBool(binding.serviceIdentityEstablished)
  document["binding"]["service_identity_statement"] = newJString(
    "the implementation serving this dashboard; it does not establish which " &
    "implementation produced the derived interpretation")
  document["binding"]["decoder_identity"] = newJString(binding.decoderIdentity)
  document["binding"]["decoder_asserted_commit"] =
    newJString(binding.decoderAssertedCommit)
  document["binding"]["decoder_asserted_commit_established"] =
    newJBool(binding.decoderAssertedCommitEstablished)
  document["binding"]["decoder_assertion_agrees_with_service"] =
    newJBool(binding.decoderAssertionAgreesWithService)
  document["binding"]["receipt_binding_verified"] =
    newJBool(binding.receiptBindingVerified)
  document["binding"]["interpretation_timestamp"] =
    newJString(binding.interpretationTimestamp)
  document["binding"]["interpretation_timestamp_established"] =
    newJBool(binding.interpretationTimestampEstablished)
  document["binding"]["acquisition_timestamp"] =
    newJString(binding.acquisitionTimestamp)
  document["binding"]["acquisition_timestamp_established"] =
    newJBool(binding.acquisitionTimestampEstablished)
  document["binding"]["chronology_established"] =
    newJBool(binding.chronologyEstablished)
  document["binding"]["chronology_consistent"] =
    newJBool(binding.chronologyConsistent)
  document["binding"]["original_receipt_available"] = newJBool(true)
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
  # The index is owned by the process when the state was built by `initState`.
  # A state assembled directly (a witness, or a test of one surface) carries
  # none, so a fresh one is used for that pass: selection stays correct, and a
  # refresh simply reads the receipts it has not yet indexed.
  let evidenceIndex = if state.evidenceIndex.isNil: newEvidenceIndex()
                      else: state.evidenceIndex
  evidenceIndex.beginRefresh()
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
    # ---- the selection identity ---------------------------------------------
    #
    # A card is selected by a **stable** identity, never by its kernel major/
    # minor: the number names a position that a different disk can take over
    # after a replace. A stable identity is published as the selection identity
    # only when that exact `wwn`/`serial` value is carried by **exactly one**
    # observed device across the whole inventory - the same whole-inventory
    # uniqueness authority the association uses (`countStableIdentity`). Two
    # devices that report the same world-wide name therefore receive no
    # selection identity at all: they stay individually inspectable by their
    # device number, but neither acquires a persistent selection that could be
    # attributed to the other. When the value is absent or shared, a reason is
    # published rather than a silent empty field.
    var selectionIdentity = ""
    var selectionReason = ""
    if observation.identityConfidence.toLowerAscii in ["strong", "confirmed"]:
      if observation.wwn.len > 0:
        if countStableIdentity(identities, "wwn", observation.wwn) == 1:
          selectionIdentity = "wwn:" & observation.wwn
        else:
          selectionReason = "the world-wide name " & observation.wwn &
            " is carried by more than one observed device, so this card has no " &
            "persistent stable selection identity; it remains individually " &
            "inspectable by its device number"
      elif observation.serial.len > 0:
        if countStableIdentity(identities, "serial", observation.serial) == 1:
          selectionIdentity = "serial:" & observation.serial
        else:
          selectionReason = "the unit serial " & observation.serial &
            " is carried by more than one observed device, so this card has no " &
            "persistent stable selection identity; it remains individually " &
            "inspectable by its device number"
    document["selection_identity"] = newJString(selectionIdentity)
    if selectionReason.len > 0:
      document["selection_identity_reason"] = newJString(selectionReason)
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
      let summary = state.evidenceSummary(evidenceIndex, entry.record,
                                          entry.kind, entry.association)
      if entry.kind == 1:
        surfaceAttempts.add summary
      elif entry.kind == 2:
        diagnosticAttempts.add summary
    var evidence = newJObject()
    evidence["surface"] = selectEvidence(surfaceAttempts)
    evidence["diagnostic"] = selectEvidence(diagnosticAttempts)
    # The retrieval bound is stated as what it actually is: every attributed
    # attempt of this device is **examined**, because an established
    # observation must not disappear behind a run of newer refusals, and the
    # receipts themselves are read once each through the process index. What is
    # bounded is the number of attempt summaries the document carries, not the
    # number of attempts selection considers.
    evidence["selection_scope"] = newJString("every attributed terminal " &
      "attempt of this device is examined; a newer refusal neither erases an " &
      "older established observation nor is concealed by it")
    evidence["attempts_examined"] = newJObject()
    evidence["attempts_examined"]["surface"] = newJInt(surfaceAttempts.len)
    evidence["attempts_examined"]["diagnostic"] = newJInt(diagnosticAttempts.len)
    evidence["attempts_published_bound"] = newJInt(MaxAttemptsPublished)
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
