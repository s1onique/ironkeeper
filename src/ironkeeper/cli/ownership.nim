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

import std/[json, strutils, tables, os, posix]

from ironkeeper/storage/types import DeviceRecord, Inventory,
  confidenceName, icAuthoritative, icAmbiguous, icUnresolved
from ironkeeper/storage/sysfs import discover, DiscoveryRoots
from ironkeeper/storage/identity import reconcile, selectDevice, Selector
from ironkeeper/storage/ownership.types import Decision, decisionName,
  OwnershipEvidence, ecMultipath, ecFilesystemSignature, ecPartitionTable,
  ecLvmPv, ecMdMember, ecZfsLabel, ecSwap, esPresent, esConflicting
from ironkeeper/storage/ownership.graph import buildGraph
from ironkeeper/storage/ownership/mounts import enumerateNamespaces
from ironkeeper/storage/ownership/reconcile import collectOwnership, coverageName,
  SourceCoverage, covPartial, covComplete, OwnershipReport, applyProvider
from ironkeeper/storage/ownership.providers import ProviderResult, pvResidualSignature,
  poComplete, poPartial, poUnavailable, poUnsupported
from ironkeeper/storage/ownership/collect import OwnershipRoots, readSwaps,
  defaultOwnershipRoots
from ironkeeper/storage/ownership/collection import issueCollection
from ironkeeper/storage/ownership/signatures import SignatureProbe, SignatureKind,
  skPartitionTable, skLvmPhysicalVolume, skMdMember, skZfsMember, skSwap
import ironkeeper/storage/ownership/signatures as signatures
from ironkeeper/storage/safety.devicehandle import acquireReadOnly, close,
  verifyHandle, GeometryExpectation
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

  OwnershipResult* = object
    ## The result of an ownership or preflight command.
    document*: JsonNode
      ## The machine-readable document.
    humanLines*: seq[string]
      ## The human-readable rendering.
    exitCode*: int
      ## The exit status of the command.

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

proc devicePathMap*(inventory: Inventory): Table[string, string] =
  ## The map from an access path to the device number of the device.
  result = initTable[string, string]()
  for d in inventory.devices:
    let key = d.major & ":" & d.minor
    if key == ":":
      continue
    for p in d.paths:
      if not result.hasKey(p):
        result[p] = key
    for a in d.aliases:
      if not result.hasKey(a):
        result[a] = key
    # The kernel name is a join key too: the kernel reports the swap
    # source as an absolute path of the host, and the device root of the
    # invocation may be a synthetic tree.
    if not result.hasKey(d.kernelName):
      result[d.kernelName] = key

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
  ## The ownership roots of this invocation.
  ##
  ## The defaults are the real roots of a Linux host. A **test-enabled**
  ## build overrides the procfs root through the documented environment
  ## variable, so that the production code path can be exercised against
  ## fixtures. A production build does not read that variable at all.
  let defaults = defaultOwnershipRoots()
  when TestingBuild:
    let procRoot = getEnv(ProcRootEnv)
    OwnershipRoots(sysfsRoot: roots.sysfsRoot,
                   procRoot: (if procRoot.len > 0: procRoot else: defaults.procRoot),
                   devRoot: roots.devRoot)
  else:
    OwnershipRoots(sysfsRoot: roots.sysfsRoot, procRoot: defaults.procRoot,
                   devRoot: roots.devRoot)

proc addSignatureEvidence*(ownership: var OwnershipReport,
                           probe: SignatureProbe, collectedAt: string,
                           registration: string) =
  ## Add the residual-metadata evidence of one probe to the report.
  ##
  ## A recognised signature is a **blocker**: under the initial
  ## conservative policy, residual ownership metadata prevents a future
  ## qualification. A probe that failed is an incomplete coverage, never an
  ## absence.
  if not probe.performed:
    return
  if not probe.ok:
    ownership.coverage.add SourceCoverage(name: "signatures", status: covPartial,
      reason: probe.reason)
    applyProvider(ownership, ProviderResult(provider: pvResidualSignature,
      outcome: poPartial, reason: probe.reason, source: "metadata_probe"),
      false)
    ownership.findings.add "the metadata probe did not complete: " & probe.reason
    return
  ownership.coverage.add SourceCoverage(name: "signatures", status: covPartial,
    reason: "the residual signature provider of this build is not qualified")
  # The **positive** findings are evidence: a recognised signature is a
  # blocker, and a blocker survives every other failure.
  for f in probe.findings:
    var category = ecFilesystemSignature
    if f.kind == skPartitionTable:
      category = ecPartitionTable
    elif f.kind == skLvmPhysicalVolume:
      category = ecLvmPv
    elif f.kind == skMdMember:
      category = ecMdMember
    elif f.kind == skZfsMember:
      category = ecZfsLabel
    elif f.kind == skSwap:
      category = ecSwap
    var status = esPresent
    var reason = ""
    if f.ambiguous:
      status = esConflicting
      reason = "the probed region carries more than one recognised signature"
    let claim = "the metadata probe found the signature " & f.name &
      " at offset " & f.offset
    ownership.evidence.add OwnershipEvidence(
      evidenceId: "signature:" & f.name & ":" & f.offset,
      subject: ownership.subjectKey, registration: registration,
      source: "metadata_probe", sourceVersion: "", scope: "signatures",
      collectedAt: collectedAt, category: category, status: status,
      claim: claim, relationships: @[], reason: reason)
    ownership.blockers.add claim
  # The **negative** observation is not an absence of residual ownership
  # metadata: the recogniser of this build is not a qualified residual
  # signature provider, so a completed probe leaves the obligation
  # **unsupported** rather than complete. An intrusive operation therefore
  # stays unavailable until a qualified provider (a narrow libblkid
  # low-level probe) replaces it.
  applyProvider(ownership, ProviderResult(provider: pvResidualSignature,
    outcome: poUnsupported,
    reason: "the residual signature provider of this build is not qualified; " &
            "a completed probe establishes no absence of residual ownership " &
            "metadata",
    source: "metadata_probe"), false)

proc probeSelectedDevice*(device: DeviceRecord, options: OwnershipOptions,
                          ownership: var OwnershipReport): bool =
  ## Probe the selected device, when the operator authorised the probe.
  ##
  ## The probe is an **explicitly authorised active operation**: it needs
  ## both the metadata-probe request and the explicit wake authorisation.
  ##
  ## The probe opens the device **read-only** and reads a bounded set of
  ## regions. It never writes anything and it never reads the whole
  ## device.
  ##
  ## The **authority** of the probe is the opened descriptor, not the
  ## pathname: after the descriptor is opened, the actual object, its
  ## device number, its registration and its geometry are verified
  ## against the selected device. A substituted regular file, a character
  ## device or another block device is refused **before** any read.
  result = false
  if not options.probeMetadata:
    return
  if not options.allowWake:
    ownership.coverage.add SourceCoverage(name: "signatures", status: covPartial,
      reason: "the metadata probe was requested without the explicit wake " &
              "authorisation")
    applyProvider(ownership, ProviderResult(provider: pvResidualSignature,
      outcome: poUnavailable,
      reason: "the metadata probe was not authorised by the operator",
      source: "metadata_probe"), false)
    ownership.findings.add "the metadata probe was not authorised"
    return
  var path = ""
  for p in device.paths:
    path = p
    break
  if path.len == 0:
    ownership.coverage.add SourceCoverage(name: "signatures", status: covPartial,
      reason: "the selected device has no access path")
    applyProvider(ownership, ProviderResult(provider: pvResidualSignature,
      outcome: poUnavailable, reason: "the selected device has no access path",
      source: "metadata_probe"), false)
    return
  # The path is **canonicalised** before it is opened, so that the
  # descriptor names a stable object rather than a link that could be
  # replaced between the selection and the probe.
  var canonical = path
  var buffer: array[4096, char]
  let resolved = posix.realpath(path.cstring, cast[cstring](addr buffer[0]))
  if not resolved.isNil:
    canonical = $resolved
  let acquired = acquireReadOnly(canonical)
  if not acquired.ok:
    ownership.coverage.add SourceCoverage(name: "signatures", status: covPartial,
      reason: acquired.reason)
    applyProvider(ownership, ProviderResult(provider: pvResidualSignature,
      outcome: poUnavailable, reason: acquired.reason,
      source: "metadata_probe"), false)
    ownership.findings.add acquired.reason
    return
  var handle = acquired.handle
  # The opened descriptor is verified against the **selected** device
  # before a single byte is read.
  #
  # The geometry of the selected record is **mandatory**: a probe that does
  # not know the capacity and the sector sizes of the device it is about to
  # read cannot establish where a signature offset lives, so an unobserved
  # or contradictory geometry refuses the probe rather than letting it read
  # an unknown object.
  let expectedGeometry = GeometryExpectation(
    capacityBytes: device.capacityBytes,
    logicalSectorSizeBytes: (if device.logicalBlockSize > 0:
                              $device.logicalBlockSize else: ""),
    physicalSectorSizeBytes: (if device.physicalBlockSize > 0:
                               $device.physicalBlockSize else: ""))
  let verified = verifyHandle(handle, device.major, device.minor,
                              device.diskSequence, expectedGeometry)
  if not verified.ok:
    close(handle)
    ownership.coverage.add SourceCoverage(name: "signatures", status: covPartial,
      reason: "the opened descriptor does not name the selected device: " &
              verified.reason)
    applyProvider(ownership, ProviderResult(provider: pvResidualSignature,
      outcome: poUnavailable,
      reason: "the opened descriptor does not name the selected device: " &
              verified.reason, source: "metadata_probe"), false)
    ownership.findings.add "the metadata probe refused the opened descriptor: " &
      verified.reason
    return
  let probe = signatures.probe(handle.fd)
  close(handle)
  addSignatureEvidence(ownership, probe, nowUtc(), device.diskSequence)
  result = probe.ok

proc cmdDeviceOwnership*(options: OwnershipOptions): OwnershipResult =
  ## `ironkeeper device ownership`
  let device = selectedDevice(options)
  var inventory = discover(options.roots)
  reconcile(inventory)
  let paths = devicePathMap(inventory)
  let collectionStartedAt = nowUtc()
  let graph = buildGraph(options.ownershipRoots.sysfsRoot, collectionStartedAt,
                          nowUtc())
  let namespaces = enumerateNamespaces(options.ownershipRoots.procRoot)
  let swaps = readSwaps(options.ownershipRoots, paths)
  let key = device.major & ":" & device.minor
  var ownership = collectOwnership(key, device.kernelName,
                                    confidenceName(device.identity.confidence),
                                    device.diskSequence, graph, namespaces.records,
                                    namespaces.coverage, swaps.entries,
                                    swaps.provider, @[], nowUtc(),
                                    issueCollection(key, device.diskSequence,
                                                    collectionStartedAt,
                                                    nowUtc()))
  discard probeSelectedDevice(device, options, ownership)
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
  result.exitCode = 0

proc cmdDevicePreflight*(options: OwnershipOptions): OwnershipResult =
  ## `ironkeeper device preflight`
  let parsed = parseOperation(options.operation)
  if not parsed.ok:
    raise newIrkError(EInvalidInvocation,
      "unknown operation: " & options.operation)
  let device = selectedDevice(options)
  var inventory = discover(options.roots)
  reconcile(inventory)
  let paths = devicePathMap(inventory)
  let collectionStartedAt = nowUtc()
  let graph = buildGraph(options.ownershipRoots.sysfsRoot, collectionStartedAt,
                          nowUtc())
  let namespaces = enumerateNamespaces(options.ownershipRoots.procRoot)
  let swaps = readSwaps(options.ownershipRoots, paths)
  let key = device.major & ":" & device.minor
  var ownership = collectOwnership(key, device.kernelName,
                                    confidenceName(device.identity.confidence),
                                    device.diskSequence, graph, namespaces.records,
                                    namespaces.coverage, swaps.entries,
                                    swaps.provider, @[], nowUtc(),
                                    issueCollection(key, device.diskSequence,
                                                    collectionStartedAt,
                                                    nowUtc()))
  let authoritative = device.identity.confidence == icAuthoritative
  let usable = device.identity.confidence != icAmbiguous and
               device.identity.confidence != icUnresolved
  var multipath = false
  for e in ownership.evidence:
    if e.category == ecMultipath:
      multipath = true
  let probed = probeSelectedDevice(device, options, ownership)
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
  # A denied or indeterminate preflight is a legitimate policy result, not
  # a failure to produce the report. The document was produced, so the
  # command itself succeeded.
  result.exitCode = 0
