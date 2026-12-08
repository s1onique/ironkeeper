## The ownership and preflight commands of the Ironkeeper command line
## application.
##
## Two commands are implemented:
##
## ```text
## ironkeeper device ownership --wwn <wwn> [--json]
## ironkeeper device preflight --wwn <wwn> --operation <name> [--json]
## ```
##
## The ownership command is **passive** by default: it reads sysfs, procfs
## and the already-existing metadata observations, and it never probes the
## sectors of the selected disk.
##
## The preflight command produces an **advisory** report. It never reserves
## the disk, it never acquires a device handle, and it never authorises a
## later operation: the report says so in its `execution_authority` field.
##
## Neither command starts a SMART self-test, reads the surface of a device
## or writes anything to a device.

import std/[json, os]

from ironkeeper/storage/types import DeviceRecord, Inventory,
  confidenceName, icAuthoritative, icAmbiguous, icUnresolved,
  identifierKindName, ikSerial, inLogicalUnit
from ironkeeper/storage/sysfs import discover, DiscoveryRoots
from ironkeeper/storage/identity import reconcile, selectDevice, Selector
from ironkeeper/storage/ownership.types import Decision, decisionName,
  OwnershipEvidence, ecMultipath, ecFilesystemSignature, ecPartitionTable,
  ecLvmPv, ecMdMember, ecZfsLabel, ecSwap, esPresent, esConflicting
from ironkeeper/storage/ownership.graph import buildGraph
from ironkeeper/storage/ownership/reconcile import collectOwnership, coverageName,
  SourceCoverage, covPartial, covComplete, OwnershipReport, applyProvider
from ironkeeper/storage/ownership.providers import ProviderResult, pvResidualSignature,
  poComplete, poPartial, poUnavailable, poUnsupported
from ironkeeper/storage/ownership/collect import OwnershipRoots, readSwaps,
  defaultOwnershipRoots, CollectionRequest, CollectedOwnership,
  collectSubjectOwnership, verifyCollected, reportOf, identityOf
from ironkeeper/storage/ownership.providers import passiveUndertaking
from ironkeeper/storage/evidence import writeBundle, EvidenceArtifact
from ironkeeper/storage/ownership/metadataprobe import ProbeRequest
from ironkeeper/storage/safety/policy import OperationType, operationName,
  parseOperation
from ironkeeper/storage/safety/preflight import newPreflightReport,
  ownershipDocument, preflightDocument
from ironkeeper/storage/documents import nowUtc
from ironkeeper/core.version import TestingBuild
from ironkeeper/core/errors import newIrkError, EInvalidInvocation
from ironkeeper/contracts/validator import newValidator, validateAgainst
from ironkeeper/contracts/schemaregistry import schemaText

const
  ProcRootEnv* = "IRONKEEPER_PROC_ROOT"
    ## The environment variable through which the test harness points the
    ## ownership collection at a synthetic procfs tree.

type
  OwnershipOptions* = object
    ## The options of the ownership and preflight commands.
    selector*: Selector
      ## The explicitly selected target.
    operation*: string
      ## The requested operation, for the preflight command.
    probeMetadata*: bool
      ## True when the operator explicitly authorised a bounded read-only
      ## metadata probe of the selected device.
    allowWake*: bool
      ## True when the operator explicitly authorised the device to be
      ## woken for the metadata probe. The metadata probe is an **active**
      ## operation: it needs both the probe request and this
      ## authorisation.
    roots*: DiscoveryRoots
      ## The discovery roots of this invocation.
    ownershipRoots*: OwnershipRoots
      ## The ownership roots of this invocation.
    evidenceDir*: string
      ## The directory an invocation-scoped evidence bundle is published to.
      ## Empty means that no bundle is published.

  OwnershipResult* = object
    ## The result of an ownership or preflight command.
    document*: JsonNode
      ## The machine-readable document.
    humanLines*: seq[string]
      ## The human-readable rendering.
    exitCode*: int
      ## The exit status of the command.
    evidenceDirectory*: string
      ## The bundle directory that was published, or empty.
    collectionIdentity*: string
      ## The identity of the collection pass that produced the evidence.

proc contractIssue(schemaName: string, document: JsonNode): string =
  ## The reason why a document does not satisfy its contract, or the empty
  ## string when it does.
  let validator = newValidator()
  let schema = parseJson(schemaText(schemaName))
  let outcome = validateAgainst(validator, document, schema)
  if outcome.ok:
    return ""
  if outcome.error != nil:
    return outcome.error.msg
  if outcome.issues.len > 0:
    return outcome.issues[0].message
  "the document does not satisfy the " & schemaName & " contract"

proc selectedDevice*(options: OwnershipOptions): DeviceRecord =
  ## Resolve the explicitly selected target.
  ##
  ## The selection never resolves arbitrarily: an ambiguous selector is
  ## refused, and a device without an authoritative identity is refused for
  ## every operation that requires one.
  var inventory = discover(options.roots)
  reconcile(inventory)
  let selection = selectDevice(inventory, options.selector)
  if not selection.ok:
    raise newIrkError(EInvalidInvocation, selection.message)
  selection.device

proc requireOwnershipRoots*(roots: DiscoveryRoots): OwnershipRoots =
  ## The **advisory** observation roots of this invocation.
  ##
  ## The roots tell the *selection* stage where to look so that the operator can
  ## be shown what a candidate tree contains. They are never the authority of a
  ## collection pass: a pass that produces execution authority reads the
  ## observation environment of the host this process runs on, because its
  ## evidence becomes the authority for an operation on that host. Only a build
  ## compiled with the isolated test seam of ADR-0011 can place a pass at a
  ## fixture environment, and such a pass publishes fixture scope.
  ##
  ## A production build therefore ignores nothing and substitutes nothing: the
  ## roots below are the roots of the host.
  let defaults = defaultOwnershipRoots()
  when defined(ironkeeperTestSeams):
    let procRoot = getEnv(ProcRootEnv)
    OwnershipRoots(sysfsRoot: roots.sysfsRoot,
                   procRoot: (if procRoot.len > 0: procRoot else: defaults.procRoot),
                   devRoot: roots.devRoot,
                   udevDataRoot: defaults.udevDataRoot)
  else:
    defaults

proc publishedIdentity*(evidence: CollectedOwnership): string =
  ## The published identity of the pass that produced `evidence`.
  let identity = identityOf(evidence)
  identity.marker & ":" & $identity.ordinal

proc probedMetadata*(report: OwnershipReport): bool =
  ## True when the collection pass **ran** the bounded metadata probe over a
  ## verified descriptor.
  ##
  ## The command does not probe the device itself: the pass does, inside its own
  ## interval (see `ownership/metadataprobe.nim`). What the command reports is
  ## therefore whether that observation happened, read from the provider result
  ## the pass produced. A probe that was not authorised, that could not be
  ## opened or that the descriptor verification refused left the provider
  ## unavailable, and an unavailable provider probed nothing.
  for p in report.providers:
    if p.provider == pvResidualSignature and p.source == "metadata_probe" and
        (p.outcome == poUnsupported or p.outcome == poComplete):
      return true
  false

proc collectCliOwnership*(device: DeviceRecord,
                          options: OwnershipOptions): CollectedOwnership =
  ## Run the **one** collection pass of a CLI command and verify its evidence.
  ##
  ## The command does not assemble ownership evidence itself: it hands a
  ## request to the production collection boundary, which owns the roots it
  ## reads, the resolution of the subject, the observation of that subject's
  ## identity and registration, the interval of the pass, the reconciliation of
  ## the observations, the digest of the content and the sealing of the result.
  ## The command contributes **no** identity claim, no path mapping, no evidence
  ## record and no provider result: the pass produces them. The evidence a
  ## command publishes is therefore the evidence a pass finalised, and a pass
  ## whose result does not verify is refused instead of published: the command
  ## fails closed.
  let key = device.major & ":" & device.minor
  var undertaken = passiveUndertaking()
  if options.probeMetadata:
    undertaken.add pvResidualSignature
  var request = CollectionRequest(subjectKey: key, undertaken: undertaken,
    probe: ProbeRequest(requested: options.probeMetadata,
                        wakeAuthorized: options.allowWake))
  # The selection this command was handed was made against the record this
  # process resolved moments ago, so the request carries what that selection
  # **expected**: the registration generation the device was registered under
  # and the persistent identifier the operator authorized the operation on.
  # These are constraints and nothing more - the pass publishes what it
  # observed - but the collector reconciles its own fresh observation against
  # them **before any active backend of the pass runs**, so a device that took
  # over the number of the authorized one is refused instead of read.
  request.expectedRegistration = device.diskSequence
  for identity in device.identity.identifiers:
    if identity.value.len > 0 and identity.kind != ikSerial and
        identity.namespace == inLogicalUnit:
      request.expectedIdentityKind = identifierKindName(identity.kind)
      request.expectedIdentityValue = identity.value
      break
  when defined(ironkeeperTestSeams):
    # Only a build compiled with the isolated test seam of ADR-0011 can place a
    # pass at a named fixture environment, and the pass then publishes fixture
    # scope: it is not authority over the host this process runs on. A
    # production command has no such field to set - the pass reads the host.
    request.roots = options.ownershipRoots
  let evidence = collectSubjectOwnership(request)
  let refusal = verifyCollected(evidence, key, device.diskSequence)
  if refusal.len > 0:
    raise newIrkError(EInvalidInvocation,
      "the ownership collection of this invocation is not verifiable: " & refusal)
  evidence

proc publishEvidenceBundle*(options: OwnershipOptions, device: DeviceRecord,
                            document: JsonNode, artifactName: string,
                            ownership: OwnershipReport,
                            evidence: CollectedOwnership): string =
  ## Publish the invocation-scoped evidence bundle of an ownership or
  ## preflight command, or the empty text when no bundle was asked for.
  ##
  ## The bundle carries the command document, the evidence records as the
  ## collection pass finalised them, and the identity of that pass. The
  ## manifest is validated against its schema by the same production bundle
  ## boundary the acquisition command uses. A digest in the manifest is an
  ## integrity check over the preserved bytes and is never presented as a
  ## proof of provenance.
  if options.evidenceDir.len == 0:
    return ""
  let identity = identityOf(evidence)
  var evidenceJson = newJArray()
  for record in ownership.evidence:
    var node = newJObject()
    node["evidence_id"] = newJString(record.evidenceId)
    node["category"] = newJString($record.category)
    node["status"] = newJString($record.status)
    node["claim"] = newJString(record.claim)
    node["scope"] = newJString(record.scope)
    node["collected_at"] = newJString(record.collectedAt)
    node["subject"] = newJString(record.subject)
    node["registration"] = newJString(record.registration)
    node["source"] = newJString(record.source)
    node["reason"] = newJString(record.reason)
    evidenceJson.add node
  var identityJson = newJObject()
  identityJson["ordinal"] = newJInt(identity.ordinal)
  identityJson["marker"] = newJString(identity.marker)
  identityJson["started_at"] = newJString(identity.startedAt)
  identityJson["finished_at"] = newJString(identity.finishedAt)
  identityJson["subject"] = newJString(identity.subjectKey)
  identityJson["registration"] = newJString(identity.registration)
  identityJson["digest"] = newJString(identity.digest)
  var artifacts = @[
    EvidenceArtifact(name: artifactName, content: document.pretty(2) & "\n",
      kind: "normalized_document", note: "the document this command published"),
    EvidenceArtifact(name: "ownership-evidence.json",
      content: $evidenceJson & "\n", kind: "normalized_document",
      note: "the ownership evidence records as the collection pass finalised " &
            "them"),
    EvidenceArtifact(name: "collection-identity.json",
      content: $identityJson & "\n", kind: "normalized_document",
      note: "the identity of the collection pass that produced the evidence, " &
            "including the digest of its content")]
  # The **raw backend artefacts** the pass captured are retained here, so
  # that the digest the pass published can be checked independently: a
  # reader retrieves the bytes from this bundle and hashes them.
  #
  # The artefact is the raw output of a backend. It is retained, not
  # interpreted: what it means is what the collection pass decided it means.
  for artifact in ownership.rawArtifacts:
    artifacts.add EvidenceArtifact(name: artifact.name,
      content: artifact.content, kind: "raw_backend_output",
      tool: artifact.backend, outcome: "captured",
      note: "the raw output of " & artifact.backend &
            ", retained so that the digest " & artifact.digest &
            " published by the collection pass can be checked independently")
  let bundle = writeBundle(options.evidenceDir, nowUtc(), device, artifacts,
    document, true, "the evidence is bound to the collection pass " &
      identity.marker & ":" & $identity.ordinal & ", which observed it inside " &
      "its own interval",
    (if ownership.complete: "complete" else: "partial"),
    (if ownership.complete: ""
     else: "the collection did not cover every obligation it undertook, so the " &
           "requested observation is partial"))
  bundle.directory

proc cmdDeviceOwnership*(options: OwnershipOptions): OwnershipResult =
  ## `ironkeeper device ownership`
  let device = selectedDevice(options)
  let evidence = collectCliOwnership(device, options)
  let ownership = reportOf(evidence)
  result.collectionIdentity = publishedIdentity(evidence)
  result.document = ownershipDocument(ownership, nowUtc())
  let issue = contractIssue("ownership", result.document)
  if issue.len > 0:
    raise newIrkError(EInvalidInvocation,
      "the ownership document does not satisfy its contract: " & issue)
  result.humanLines = @[]
  result.humanLines.add "device: " & device.kernelName
  result.humanLines.add "identity: " & confidenceName(device.identity.confidence)
  for b in ownership.blockers:
    result.humanLines.add "blocker: " & b
  for c in ownership.coverage:
    result.humanLines.add "coverage " & c.name & ": " & coverageName(c.status)
  if not ownership.complete:
    result.humanLines.add "the ownership evidence is not complete"
  result.humanLines.add "collection: " & result.collectionIdentity
  result.evidenceDirectory = publishEvidenceBundle(options, device,
    result.document, "ownership.json", ownership, evidence)
  if result.evidenceDirectory.len > 0:
    result.humanLines.add "evidence: " & result.evidenceDirectory
  result.exitCode = 0

proc cmdDevicePreflight*(options: OwnershipOptions): OwnershipResult =
  ## `ironkeeper device preflight`
  let parsed = parseOperation(options.operation)
  if not parsed.ok:
    raise newIrkError(EInvalidInvocation,
      "unknown operation: " & options.operation)
  let device = selectedDevice(options)
  let evidence = collectCliOwnership(device, options)
  let ownership = reportOf(evidence)
  result.collectionIdentity = publishedIdentity(evidence)
  let key = device.major & ":" & device.minor
  let probed = probedMetadata(ownership)
  let authoritative = device.identity.confidence == icAuthoritative
  let usable = device.identity.confidence != icAmbiguous and
               device.identity.confidence != icUnresolved
  var multipath = false
  for e in ownership.evidence:
    if e.category == ecMultipath:
      multipath = true
  let report = newPreflightReport(parsed.operation, true, ownership,
                                  authoritative, usable, true, multipath, probed)
  result.document = preflightDocument(report, key, nowUtc())
  let issue = contractIssue("preflight", result.document)
  if issue.len > 0:
    raise newIrkError(EInvalidInvocation,
      "the preflight document does not satisfy its contract: " & issue)
  result.humanLines = @[]
  result.humanLines.add "device: " & device.kernelName
  result.humanLines.add "identity: " & confidenceName(device.identity.confidence)
  result.humanLines.add "operation: " & operationName(parsed.operation)
  result.humanLines.add "decision: " & decisionName(report.decision)
  for b in report.blockers:
    result.humanLines.add "blocker: " & b
  for r in report.reasons:
    result.humanLines.add "reason: " & r
  for c in report.coverage:
    result.humanLines.add "coverage " & c.name & ": " & coverageName(c.status)
  result.humanLines.add "execution authority: NOT GRANTED"
  result.humanLines.add "collection: " & result.collectionIdentity
  result.evidenceDirectory = publishEvidenceBundle(options, device,
    result.document, "preflight.json", ownership, evidence)
  if result.evidenceDirectory.len > 0:
    result.humanLines.add "evidence: " & result.evidenceDirectory
  # A denied or indeterminate preflight is a legitimate policy result, not
  # a failure to produce the report. The document was produced, so the
  # command itself succeeded.
  result.exitCode = 0
