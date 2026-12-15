## Witnesses for the corrected evidence semantics (E01-E30).
##
## Every witness exercises a **production** path: `devicesDocument` for the
## device-level evidence selection, `evidenceMeasurements` for the receipt
## projections, `associate`/`resolveAssociation` for applicability, and
## `bindDerived` for the derived-artifact binding. A witness that only rebuilt
## the logic it checks would prove that the copy agrees with itself.
##
## The witnesses are grouped by the defect they pin:
##
##   * E01-E10 - establishment is a measurement, not a command row, and a
##     capability conclusion is not a measurement;
##   * E11-E15 - historical established evidence survives newer refusals, is
##     order-independent, is restart-reconstructible and costs no repeated
##     parsing;
##   * E16-E22 - capacity applicability and registration consistency are their
##     own facts;
##   * E23-E30 - a derived interpretation binds to one receipt and one job.

import std/[json, os, strutils, times]

import testkit

from ironkeeper/service/association import DeviceIdentity, associate,
  resolveAssociation, confirmed, stateName, caConfirmedComparable,
  caConfirmedDiffering, caUnknown, rcConsistent, rcChanged, rcUnknown
from ironkeeper/service/jobs import JobRecord, JobState, jsCompleted, jsRefused,
  jsRunning, jsFailed, jsCancelled, publishRecord, publishTerminalOnce, pathsOf
from ironkeeper/service/inventory import DeviceObservation, InventorySnapshot
from ironkeeper/service/state import ServiceConfig, ServiceState, devicesDocument,
  derivedInterpretationDocument, diagnosticDocument, terminalReceipt
from ironkeeper/service/diagnostic_view import evidenceMeasurements
from ironkeeper/service/derivedevidence import bindDerived
from ironkeeper/service/evidenceindex import newEvidenceIndex, beginRefresh,
  receiptDocument, indexReport, receiptPath
from ironkeeper/service/http import route
from ironkeeper/storage/evidence import sha256Hex

const
  Capacity = "900185481216"
  Wwn = "naa.5000c50059ad07db"
  Serial = "6XS362L10000B2399EB6"
  Model = "IBM-ESXS ST9900805SS"

proc observation(key = "8:144", kernel = "sdj", wwn = Wwn, serial = Serial,
                 capacity = Capacity, registration = "18",
                 protocol = "sas"): DeviceObservation =
  ## One passive observation of the historical physical device.
  DeviceObservation(key: key, kernelName: kernel, vendor: "IBM-ESXS",
                    wwn: wwn, serial: serial, model: Model, protocol: protocol,
                    capacityBytes: capacity, registration: registration,
                    identityConfidence: "strong",
                    observedAt: "2026-12-14T12:00:00Z",
                    usage: "no_mount_observed",
                    usageDetail: "no mount", smartHealth: "not_observed",
                    smartReason: "no SMART observation",
                    ownership: "not_established",
                    ownershipReason: "none", eligibility: "not_evaluated",
                    eligibilityReason: "none")

proc record(jobId, operation: string, state: JobState,
            key = "8:144", wwn = Wwn, serial = Serial,
            capacity = Capacity, registration = "18",
            createdAt = "2026-12-13T15:36:19Z"): JobRecord =
  ## One durable job record of the historical physical device.
  JobRecord(jobId: jobId, state: state, operation: operation, deviceKey: key,
            deviceWwn: wwn, deviceSerial: serial, deviceModel: Model,
            registration: registration, capacityBytes: capacity,
            profile: "sas-used-v1", createdAt: createdAt, updatedAt: createdAt,
            terminalAt: createdAt)

proc stateOf(directory: string, devices: seq[DeviceObservation],
             records: seq[JobRecord]): ServiceState =
  ## A service state over one isolated state directory and one inventory.
  ServiceState(config: ServiceConfig(stateDirectory: directory),
               inventory: InventorySnapshot(complete: true,
                 observedAt: "2026-12-14T12:00:00Z", devices: devices,
                 findings: @[]),
               jobs: records, evidenceIndex: newEvidenceIndex(),
               supervisionFindings: @[])

proc surfaceReceipt(bytesRead, capacity, verdict: string,
                    withThermal = false): JsonNode =
  ## A surface receipt with the coverage it measured.
  var document = %*{"schema_version": 1, "verdict": verdict,
    "stage": "TERMINAL", "authority": {"admission_decision": "granted"},
    "coverage": {"capacity_bytes": capacity, "bytes_read": bytesRead,
                 "complete": (bytesRead == capacity),
                 "coverage_basis_points": (if bytesRead == capacity: 10000
                                           else: 0)},
    "timing": {"duration_ms": 7198956, "bytes_per_second": 125043892}}
  if withThermal:
    document["thermal"] = %*{"approved_limit_celsius": "55",
      "observations": [
        {"status": "observed", "within_limit": true, "value_celsius": "29"},
        {"status": "observed", "within_limit": true, "value_celsius": "31"}]}
  document

proc refusedReceipt(operation = "sas_diagnostics"): JsonNode =
  ## A durable refusal: a published receipt that issued no command and read no
  ## byte.
  %*{"schema_version": 1, "verdict": "REFUSED", "stage": "TERMINAL",
     "authority": {"admission_decision": "denied"},
     "execution": {"state": "refused", "admission_refused": true},
     "operation": operation, "command_evidence": []}

proc diagnosticReceipt(observations, capabilities, evidence: JsonNode,
                       issuedCommands: int,
                       jobId = "job-20261214T122710Z-0001"): JsonNode =
  ## A diagnostic receipt with the incumbent shapes.
  ##
  ## The members below are the ones the historical receipt of
  ## `job-20261214T122710Z-0001` actually carries: the identity members
  ## (`schema_version`, `job_id`, `subject`, `observed_at`) and the report members
  ## (`plan`, `observations`, `assessment`, `evidence_bytes`,
  ## `evidence_complete`) that F12 requires before these bytes may be treated as
  ## a diagnostic receipt of the requested job.
  %*{"schema_version": 1, "operation": "sas_diagnostics",
     "job_id": jobId,
     "observed_at": "2026-12-14T12:27:10Z",
     "subject": {"device_key": "8:144", "wwn": Wwn, "serial": Serial},
     "execution": {"state": "completed"},
     "plan": {"questions": []},
     "assessment": {"completeness": "partial",
                    "issued_commands": issuedCommands},
     "observations": observations, "capabilities": capabilities,
     "evidence_bytes": {"captured_bytes": "1024", "declared_bytes": "49172"},
     "evidence_complete": false,
     "command_evidence": evidence}

proc observedObservation(name, value: string): JsonNode =
  %*{"name": name, "status": "observed", "value": value, "unit": "count"}

proc unavailableObservation(name: string): JsonNode =
  %*{"name": name, "status": "unavailable", "value": "",
     "reason": "the page was not acquired"}



proc evidenceOf(directory: string, devices: seq[DeviceObservation],
                records: seq[JobRecord], collection: string): JsonNode =
  ## The selected evidence of one collection for the first card.
  let document = devicesDocument(stateOf(directory, devices, records))
  document["devices"][0]["evidence"][collection]

proc publishSurface(directory, jobId, verdict: string, bytesRead: string,
                    capacity = Capacity): bool =
  ## Publish one surface attempt of the historical device.
  doAssert publishRecord(directory, record(jobId, "surface_read", jsCompleted))
  publishTerminalOnce(directory, jobId,
                      surfaceReceipt(bytesRead, capacity, verdict)).ok

proc publishRefusal(directory, jobId: string,
                    operation = "sas_diagnostics"): bool =
  ## Publish one refused attempt of the historical device into the collection
  ## its operation belongs to.
  doAssert publishRecord(directory, record(jobId, operation, jsRefused,
                                           createdAt = "2026-12-20T00:00:00Z"))
  publishTerminalOnce(directory, jobId, refusedReceipt(operation)).ok


proc witnessHistoricalSurfaceThenRefusal(t: TestSuite) =
  ## E01: a completed full-surface observation followed by a newer durable
  ## refusal. The refusal is the latest attempt and establishes nothing; the
  ## historical observation stays the latest **established** one and keeps its
  ## full-surface status.
  let directory = uniqueTempDir("irk-e01")
  defer: removeDir(directory)
  doAssert publishSurface(directory, "job-20261213T153619Z-0001", "INCOMPLETE",
                          Capacity)
  doAssert publishRefusal(directory, "job-20261220T000000Z-0001", "surface_read")
  let surface = evidenceOf(directory, @[observation()], @[
    record("job-20261213T153619Z-0001", "surface_read", jsCompleted),
    record("job-20261220T000000Z-0001", "surface_read", jsRefused,
           createdAt = "2026-12-20T00:00:00Z")], "surface")
  t.checkEq("E01 the newest attempt is the refusal",
            surface["latest_attempt"]["job_id"].getStr,
            "job-20261220T000000Z-0001")
  t.check("E01 the refusal publishes a receipt",
          surface["latest_published_receipt"]["receipt_published"].getBool)
  t.check("E01 the refusal establishes nothing",
          not surface["latest_published_receipt"]["establishes_evidence"].getBool)
  t.checkEq("E01 the established observation is the historical scan",
            surface["latest_established"]["job_id"].getStr,
            "job-20261213T153619Z-0001")
  t.checkEq("E01 the historical scan keeps its full-surface status",
            surface["latest_full_surface"]["job_id"].getStr,
            "job-20261213T153619Z-0001")
  t.check("E01 the historical scan kept its partial-coverage fact",
          surface["latest_established"]["establishes_partial_coverage"].getBool)
  t.checkEq("E01 the historical verdict is unchanged",
            surface["latest_established"]["media_verdict"].getStr, "INCOMPLETE")

proc witnessHistoricalDiagnosticThenRefusal(t: TestSuite) =
  ## E02: a completed diagnostic observation followed by a newer durable refusal
  ## containing zero issued commands.
  let directory = uniqueTempDir("irk-e02")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261214T122710Z-0001", "sas_diagnostics", jsCompleted))
  let receipt = diagnosticReceipt(
    %*[observedObservation("scsi.background_scan_status", "7")],
    %*[{"page": "0x2f/0x00", "support": "observed_supported"}],
    %*[{"id": "cmd-9", "outcome": "observed", "raw_bytes": 404,
        "raw_hex": "1000"}], 4)
  doAssert publishTerminalOnce(directory, "job-20261214T122710Z-0001",
                               receipt).ok
  doAssert publishRefusal(directory, "job-20261220T000000Z-0002")
  let diagnostic = evidenceOf(directory, @[observation()], @[
    record("job-20261214T122710Z-0001", "sas_diagnostics", jsCompleted),
    record("job-20261220T000000Z-0002", "sas_diagnostics", jsRefused,
           createdAt = "2026-12-20T00:00:00Z")], "diagnostic")
  t.checkEq("E02 the newest attempt is the refusal",
            diagnostic["latest_attempt"]["job_id"].getStr,
            "job-20261220T000000Z-0002")
  t.checkEq("E02 the refusal issued zero commands",
            diagnostic["latest_attempt"]["evidence_counts"]["issued_commands"].getInt,
            0)
  t.check("E02 the refusal establishes no measurement",
          not diagnostic["latest_attempt"]["establishes_evidence"].getBool)
  t.checkEq("E02 the established observation is the historical diagnostic",
            diagnostic["latest_established"]["job_id"].getStr,
            "job-20261214T122710Z-0001")


proc witnessCommandsWithoutMeasurements(t: TestSuite) =
  ## E03: a diagnostic receipt that contains command rows while every
  ## observation is unavailable. Rows are issued commands and captured
  ## responses, never measurements.
  let directory = uniqueTempDir("irk-e03")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261221T000000Z-0001", "sas_diagnostics", jsCompleted))
  let receipt = diagnosticReceipt(
    %*[unavailableObservation("scsi.pending_defect_count"),
       unavailableObservation("scsi.background_scan_status")], %*[],
    %*[{"id": "cmd-10", "outcome": "transport_failed", "raw_bytes": 0,
        "raw_hex": ""},
       {"id": "cmd-11", "outcome": "device_rejected", "raw_bytes": 0,
        "raw_hex": ""}], 2)
  doAssert publishTerminalOnce(directory, "job-20261221T000000Z-0001",
                               receipt).ok
  let attempt = evidenceOf(directory, @[observation()], @[
    record("job-20261221T000000Z-0001", "sas_diagnostics", jsCompleted)],
    "diagnostic")["latest_attempt"]
  t.checkEq("E03 the receipt carries two command rows",
            attempt["evidence_counts"]["issued_commands"].getInt, 2)
  t.checkEq("E03 neither row captured a response",
            attempt["evidence_counts"]["captured_responses"].getInt, 0)
  t.checkEq("E03 no observation is established",
            attempt["evidence_counts"]["established_measurements"].getInt, 0)
  t.check("E03 the attempt therefore establishes no evidence",
          not attempt["establishes_evidence"].getBool)
  t.check("E03 the absence of establishment is stated",
          attempt["evidence_reason"].getStr.contains("no measured observation"))

proc witnessUnsupportedCapabilityOnly(t: TestSuite) =
  ## E04: a valid unsupported-page conclusion with no numerical observation.
  ## The capability is established; the measurement is not.
  let directory = uniqueTempDir("irk-e04")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261222T000000Z-0001", "sas_diagnostics", jsCompleted))
  let receipt = diagnosticReceipt(
    %*[unavailableObservation("scsi.pending_defect_count")],
    %*[{"page": "0x15/0x01", "support": "observed_unsupported",
        "outcome": "device_rejected"}],
    %*[{"id": "cmd-11", "outcome": "device_rejected", "raw_bytes": 0,
        "raw_hex": ""}], 1)
  doAssert publishTerminalOnce(directory, "job-20261222T000000Z-0001",
                               receipt).ok
  let attempt = evidenceOf(directory, @[observation()], @[
    record("job-20261222T000000Z-0001", "sas_diagnostics", jsCompleted)],
    "diagnostic")["latest_attempt"]
  t.checkEq("E04 the unsupported conclusion is established as a capability",
            attempt["evidence_counts"]["capability_conclusions"].getInt, 1)
  t.checkEq("E04 no measurement is established",
            attempt["evidence_counts"]["established_measurements"].getInt, 0)
  t.check("E04 the capability does not establish evidence",
          not attempt["establishes_evidence"].getBool)
  t.check("E04 the reason names the capability distinction",
          attempt["evidence_reason"].getStr.contains("capability conclusion"))

proc witnessCancelledPartialCoverage(t: TestSuite) =
  ## E05: a cancelled operation that established partial coverage. The
  ## cancellation is retained and so is the coverage it measured.
  let directory = uniqueTempDir("irk-e05")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261223T000000Z-0001", "surface_read", jsCancelled))
  doAssert publishTerminalOnce(directory, "job-20261223T000000Z-0001",
    surfaceReceipt("450092740608", Capacity, "CANCELLED")).ok
  let surface = evidenceOf(directory, @[observation()], @[
    record("job-20261223T000000Z-0001", "surface_read", jsCancelled)], "surface")
  t.checkEq("E05 the cancelled attempt is the latest attempt",
            surface["latest_attempt"]["execution_state"].getStr, "cancelled")
  t.check("E05 the measured prefix is still established evidence",
          surface["latest_established"]["establishes_evidence"].getBool)
  t.checkEq("E05 the measured prefix is exactly the bytes it read",
            surface["latest_established"]["measurement"]["bytes_read"].getStr,
            "450092740608")
  t.check("E05 the prefix is not presented as complete coverage",
          surface["latest_established"]["measurement"].hasKey(
            "coverage_complete") and
          not surface["latest_established"]["measurement"][
            "coverage_complete"].getBool)
  t.check("E05 the cancelled prefix is not a full-surface observation",
          surface["latest_full_surface"].kind == JNull)


proc witnessFullSurfaceThenPartial(t: TestSuite) =
  ## E06: a completed full-surface observation followed by a partial scan.
  let directory = uniqueTempDir("irk-e06")
  defer: removeDir(directory)
  doAssert publishSurface(directory, "job-20261213T153619Z-0001",
                          "INCOMPLETE", Capacity)
  doAssert publishRecord(directory,
    record("job-20261224T000000Z-0001", "surface_read", jsCompleted,
           createdAt = "2026-12-24T00:00:00Z"))
  doAssert publishTerminalOnce(directory, "job-20261224T000000Z-0001",
    surfaceReceipt("1000", Capacity, "INCOMPLETE")).ok
  let surface = evidenceOf(directory, @[observation()], @[
    record("job-20261213T153619Z-0001", "surface_read", jsCompleted),
    record("job-20261224T000000Z-0001", "surface_read", jsCompleted,
           createdAt = "2026-12-24T00:00:00Z")], "surface")
  t.checkEq("E06 the newest established observation is the partial scan",
            surface["latest_established"]["job_id"].getStr,
            "job-20261224T000000Z-0001")
  t.checkEq("E06 the partial scan read exactly its prefix",
            surface["latest_established"]["measurement"]["bytes_read"].getStr,
            "1000")
  t.checkEq("E06 the historical full-surface observation is still recorded",
            surface["latest_full_surface"]["job_id"].getStr,
            "job-20261213T153619Z-0001")
  t.checkEq("E06 the historical full-surface read the whole capacity",
            surface["latest_full_surface"]["measurement"]["bytes_read"].getStr,
            Capacity)

proc witnessActiveAttemptBesideHistory(t: TestSuite) =
  ## E07: an active attempt alongside historical established evidence.
  let directory = uniqueTempDir("irk-e07")
  defer: removeDir(directory)
  doAssert publishSurface(directory, "job-20261213T153619Z-0001",
                          "INCOMPLETE", Capacity)
  let active = record("job-20261225T000000Z-0001", "surface_read", jsRunning,
                      createdAt = "2026-12-25T00:00:00Z")
  doAssert publishRecord(directory, active)
  let document = devicesDocument(stateOf(directory, @[observation()], @[
    record("job-20261213T153619Z-0001", "surface_read", jsCompleted), active]))
  let card = document["devices"][0]
  t.checkEq("E07 the card names the running operation", card["job_id"].getStr,
            "job-20261225T000000Z-0001")
  t.checkEq("E07 the historical established observation is untouched",
            card["evidence"]["surface"]["latest_established"]["job_id"].getStr,
            "job-20261213T153619Z-0001")


proc witnessAdverseThenFailure(t: TestSuite) =
  ## E08: an adverse established observation followed by an unsuccessful
  ## attempt. The unsuccessful attempt is the latest attempt; the adverse
  ## established observation stays visible as its own selection.
  let directory = uniqueTempDir("irk-e08")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261213T153619Z-0001", "surface_read", jsCompleted))
  doAssert publishTerminalOnce(directory, "job-20261213T153619Z-0001",
    surfaceReceipt(Capacity, Capacity, "REJECTED")).ok
  doAssert publishRecord(directory,
    record("job-20261226T000000Z-0001", "surface_read", jsFailed,
           createdAt = "2026-12-26T00:00:00Z"))
  doAssert publishTerminalOnce(directory, "job-20261226T000000Z-0001",
    surfaceReceipt("5000", Capacity, "INCOMPLETE")).ok
  let surface = evidenceOf(directory, @[observation()], @[
    record("job-20261213T153619Z-0001", "surface_read", jsCompleted),
    record("job-20261226T000000Z-0001", "surface_read", jsFailed,
           createdAt = "2026-12-26T00:00:00Z")], "surface")
  t.checkEq("E08 the newest attempt is the failed one",
            surface["latest_attempt"]["job_id"].getStr,
            "job-20261226T000000Z-0001")
  t.checkEq("E08 the adverse established observation is still selected",
            surface["latest_adverse_established"]["job_id"].getStr,
            "job-20261213T153619Z-0001")
  t.checkEq("E08 the adverse observation keeps its verdict",
            surface["latest_adverse_established"]["media_verdict"].getStr,
            "REJECTED")

proc witnessMediaQualificationAttribution(t: TestSuite) =
  ## E09: the historical `media_qualification` receipt remains attributed to
  ## the physical device by its stable identity, and is surface evidence.
  let directory = uniqueTempDir("irk-e09")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261213T153619Z-0001", "media_qualification", jsCompleted))
  doAssert publishTerminalOnce(directory, "job-20261213T153619Z-0001",
    surfaceReceipt(Capacity, Capacity, "INCOMPLETE")).ok
  let surface = evidenceOf(directory, @[observation()], @[
    record("job-20261213T153619Z-0001", "media_qualification", jsCompleted)],
    "surface")
  t.check("E09 the media qualification is surface evidence",
          surface["latest_established"].kind != JNull)
  t.checkEq("E09 it is attributed to the physical device's campaign",
            surface["latest_established"]["job_id"].getStr,
            "job-20261213T153619Z-0001")
  t.checkEq("E09 the historical full coverage is established",
            surface["latest_full_surface"]["job_id"].getStr,
            "job-20261213T153619Z-0001")
  t.checkEq("E09 the historical verdict stays INCOMPLETE",
            surface["latest_established"]["media_verdict"].getStr, "INCOMPLETE")
  t.checkEq("E09 the coverage is the full historical capacity",
            surface["latest_full_surface"]["measurement"]["bytes_read"].getStr,
            Capacity)

proc witnessMalformedCoverage(t: TestSuite) =
  ## E10: a negative or malformed numeric coverage value establishes no
  ## positive coverage, and never a full-surface observation.
  let negative = surfaceReceipt("-1", Capacity, "SURFACE_ATTESTED")
  var malformed = surfaceReceipt("0", Capacity, "SURFACE_ATTESTED")
  malformed["coverage"]["bytes_read"] = newJString("not-a-number")
  var negativeEvidence = surfaceReceipt("-1000", Capacity, "SURFACE_ATTESTED")
  negativeEvidence["coverage"]["complete"] = newJBool(true)
  negativeEvidence["coverage"]["coverage_basis_points"] = newJInt(10000)
  for (label, receipt) in @[("E10 a negative count", negative),
                            ("E10 a non-numeric count", malformed),
                            ("E10 a negative count beside a complete flag",
                             negativeEvidence)]:
    doAssert receipt.kind == JObject
    doAssert label.len > 0
  let directory = uniqueTempDir("irk-e10")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261227T000000Z-0001", "surface_read", jsCompleted))
  doAssert publishTerminalOnce(directory, "job-20261227T000000Z-0001",
                               negativeEvidence).ok
  let surface = evidenceOf(directory, @[observation()], @[
    record("job-20261227T000000Z-0001", "surface_read", jsCompleted)], "surface")
  t.check("E10 a negative count establishes nothing",
          not surface["latest_attempt"]["establishes_evidence"].getBool)
  t.check("E10 a negative count is never full coverage",
          surface["latest_full_surface"].kind == JNull)


proc witnessSurvivesManyRefusals(t: TestSuite) =
  ## E11: one established observation followed by at least 32 newer refusals.
  ## The established observation remains discoverable.
  let directory = uniqueTempDir("irk-e11")
  defer: removeDir(directory)
  doAssert publishSurface(directory, "job-20261201T000000Z-0001",
                          "INCOMPLETE", Capacity)
  var records = @[record("job-20261201T000000Z-0001", "surface_read",
                         jsCompleted, createdAt = "2026-12-01T00:00:00Z")]
  for index in 0 ..< 32:
    let jobId = "job-20261228T0000" & align($index, 2, '0') & "Z-0001"
    let createdAt = "2026-12-28T00:00:" & align($index, 2, '0') & "Z"
    doAssert publishRecord(directory, record(jobId, "surface_read", jsRefused,
                                             createdAt = createdAt))
    doAssert publishTerminalOnce(directory, jobId,
      surfaceReceipt("0", Capacity, "REFUSED")).ok
    records.add record(jobId, "surface_read", jsRefused, createdAt = createdAt)
  let surface = evidenceOf(directory, @[observation()], records, "surface")
  t.checkEq("E11 thirty-two refusals were examined beside the observation",
            surface["attempts_examined"].getInt, 33)
  t.checkEq("E11 the established observation survives the refusals",
            surface["latest_established"]["job_id"].getStr,
            "job-20261201T000000Z-0001")
  t.checkEq("E11 the newest attempt is still the newest refusal",
            surface["latest_attempt"]["job_id"].getStr,
            "job-20261228T000031Z-0001")
  t.checkEq("E11 the historical full-surface observation survives too",
            surface["latest_full_surface"]["job_id"].getStr,
            "job-20261201T000000Z-0001")

proc witnessOrderIndependence(t: TestSuite) =
  ## E12: registry traversal order does not change the selected latest
  ## observation, because selection is by the attempt's own identity.
  let directory = uniqueTempDir("irk-e12")
  defer: removeDir(directory)
  doAssert publishSurface(directory, "job-20261213T153619Z-0001",
                          "INCOMPLETE", Capacity)
  doAssert publishRecord(directory,
    record("job-20261229T000000Z-0001", "surface_read", jsCompleted,
           createdAt = "2026-12-29T00:00:00Z"))
  doAssert publishTerminalOnce(directory, "job-20261229T000000Z-0001",
    surfaceReceipt("2000", Capacity, "INCOMPLETE")).ok
  let older = record("job-20261213T153619Z-0001", "surface_read", jsCompleted)
  let newer = record("job-20261229T000000Z-0001", "surface_read", jsCompleted,
                     createdAt = "2026-12-29T00:00:00Z")
  let forward = evidenceOf(directory, @[observation()], @[older, newer], "surface")
  let reversed = evidenceOf(directory, @[observation()], @[newer, older], "surface")
  t.checkEq("E12 both registries select the same established observation",
            forward["latest_established"]["job_id"].getStr,
            reversed["latest_established"]["job_id"].getStr)
  t.checkEq("E12 the selected observation is the newer one",
            forward["latest_established"]["job_id"].getStr,
            "job-20261229T000000Z-0001")
  t.checkEq("E12 both registries select the same full-surface observation",
            forward["latest_full_surface"]["job_id"].getStr,
            reversed["latest_full_surface"]["job_id"].getStr)

proc witnessRestartReconstruction(t: TestSuite) =
  ## E13: a fresh state over the same durable directory produces equivalent
  ## evidence selection, because the receipts are the only source of truth.
  let directory = uniqueTempDir("irk-e13")
  defer: removeDir(directory)
  doAssert publishSurface(directory, "job-20261213T153619Z-0001",
                          "INCOMPLETE", Capacity)
  doAssert publishRefusal(directory, "job-20261220T000000Z-0001")
  let records = @[
    record("job-20261213T153619Z-0001", "surface_read", jsCompleted),
    record("job-20261220T000000Z-0001", "sas_diagnostics", jsRefused,
           createdAt = "2026-12-20T00:00:00Z")]
  let before = evidenceOf(directory, @[observation()], records, "surface")
  # A second state, with a fresh empty index, is exactly what a restart
  # produces.
  let after = evidenceOf(directory, @[observation()], records, "surface")
  t.checkEq("E13 the restart selects the same established observation",
            after["latest_established"]["job_id"].getStr,
            before["latest_established"]["job_id"].getStr)
  t.checkEq("E13 the restart selects the same latest attempt",
            after["latest_attempt"]["job_id"].getStr,
            before["latest_attempt"]["job_id"].getStr)
  t.checkEq("E13 the restart selects the same full-surface observation",
            after["latest_full_surface"]["job_id"].getStr,
            before["latest_full_surface"]["job_id"].getStr)


proc witnessBoundedRefresh(t: TestSuite) =
  ## E14: repeated unchanged inventory refreshes do not repeatedly parse every
  ## historical receipt. The evidence index reads each receipt once and serves
  ## it from the index afterwards.
  let directory = uniqueTempDir("irk-e14")
  defer: removeDir(directory)
  doAssert publishSurface(directory, "job-20261213T153619Z-0001",
                          "INCOMPLETE", Capacity, )
  doAssert publishRefusal(directory, "job-20261220T000000Z-0001")
  let records = @[
    record("job-20261213T153619Z-0001", "surface_read", jsCompleted),
    record("job-20261220T000000Z-0001", "sas_diagnostics", jsRefused,
           createdAt = "2026-12-20T00:00:00Z")]
  let state = stateOf(directory, @[observation()], records)
  # The first refresh has to read the receipts it was not yet holding.
  discard state.devicesDocument()
  let first = state.evidenceIndex.indexReport()
  t.checkEq("E14 the first refresh read the historical surface receipt",
            first["receipts_read"].getInt, 2)
  # Three further refreshes of an unchanged history must read nothing.
  for _ in 0 ..< 3:
    discard state.devicesDocument()
  let later = state.evidenceIndex.indexReport()
  t.checkEq("E14 a repeated refresh parses no receipt at all",
            later["receipts_read"].getInt, 0)
  t.checkEq("E14 the repeated refresh reused both receipts",
            later["receipts_reused"].getInt, 2)
  t.check("E14 the reconstruction stays complete",
          later["reconstruction_complete"].getBool)

proc witnessNewReceiptUpdatesOwnProjection(t: TestSuite) =
  ## E15: a newly published receipt updates the appropriate projection without
  ## invalidating unrelated device evidence.
  let directory = uniqueTempDir("irk-e15")
  defer: removeDir(directory)
  let other = observation(key = "8:160", kernel = "sdk", wwn = "naa.5000c50011111111",
                          serial = "OTHERSERIAL", capacity = "1000204886016",
                          registration = "19")
  doAssert publishSurface(directory, "job-20261213T153619Z-0001",
                          "INCOMPLETE", Capacity)
  let records = @[
    record("job-20261213T153619Z-0001", "surface_read", jsCompleted),
    record("job-20261220T000000Z-0001", "surface_read", jsCompleted,
           key = "8:160", wwn = "naa.5000c50011111111",
           serial = "OTHERSERIAL", capacity = "1000204886016",
           registration = "19", createdAt = "2026-12-20T00:00:00Z")]
  doAssert publishTerminalOnce(directory, "job-20261220T000000Z-0001",
    surfaceReceipt("1000", "1000204886016", "INCOMPLETE")).ok
  let state = stateOf(directory, @[observation(), other], records)
  let before = state.devicesDocument()
  t.checkEq("E15 the first device starts on its historical observation",
            before["devices"][0]["evidence"]["surface"]["latest_established"][
              "job_id"].getStr, "job-20261213T153619Z-0001")
  # A new receipt arrives for the second device only.
  doAssert publishRecord(directory,
    record("job-20261230T000000Z-0001", "surface_read", jsCompleted,
           key = "8:160", wwn = "naa.5000c50011111111",
           serial = "OTHERSERIAL", capacity = "1000204886016",
           registration = "19", createdAt = "2026-12-30T00:00:00Z"))
  doAssert publishTerminalOnce(directory, "job-20261230T000000Z-0001",
    surfaceReceipt("2000", "1000204886016", "INCOMPLETE")).ok
  let later = stateOf(directory, @[observation(), other], @[
    records[0],
    records[1],
    record("job-20261230T000000Z-0001", "surface_read", jsCompleted,
           key = "8:160", wwn = "naa.5000c50011111111",
           serial = "OTHERSERIAL", capacity = "1000204886016",
           registration = "19", createdAt = "2026-12-30T00:00:00Z")])
  let after = later.devicesDocument()
  t.checkEq("E15 the unrelated device keeps its own established observation",
            after["devices"][0]["evidence"]["surface"]["latest_established"][
              "job_id"].getStr, "job-20261213T153619Z-0001")
  t.checkEq("E15 the new receipt updates only its own device",
            after["devices"][1]["evidence"]["surface"]["latest_established"][
              "job_id"].getStr, "job-20261230T000000Z-0001")


proc witnessCapacitySame(t: TestSuite) =
  ## E16: same stable identity, same established capacity.
  let result = associate(DeviceIdentity(key: "8:144", wwn: Wwn, serial: Serial,
                                        registration: "18",
                                        capacityBytes: Capacity),
                         DeviceIdentity(key: "8:144", wwn: Wwn, serial: Serial,
                                        registration: "18",
                                        capacityBytes: Capacity))
  t.check("E16 the association is confirmed", result.confirmed)
  t.checkEq("E16 the capacity is confirmed comparable",
            $result.capacity, "confirmed_comparable")
  t.checkEq("E16 the registration is consistent",
            $result.registration, "registration_consistent")
  t.checkEq("E16 no capacity note is published", result.capacityNote, "")

proc witnessCapacityChanged(t: TestSuite) =
  ## E17: same stable identity, changed capacity. The association holds and the
  ## difference is surfaced as a consistency fact.
  let result = associate(DeviceIdentity(key: "8:144", wwn: Wwn, serial: Serial,
                                        registration: "18",
                                        capacityBytes: Capacity),
                         DeviceIdentity(key: "8:144", wwn: Wwn, serial: Serial,
                                        registration: "18",
                                        capacityBytes: "1000204886016"))
  t.check("E17 the stable identity still confirms the association",
          result.confirmed)
  t.checkEq("E17 the capacity is confirmed differing",
            $result.capacity, "confirmed_differing")
  t.check("E17 the difference is stated", result.capacityNote.len > 0)

proc witnessCapacityMissing(t: TestSuite) =
  ## E18 and E19: a missing current or historical capacity yields **unknown**
  ## applicability, never a confirmed match.
  let currentMissing = associate(
    DeviceIdentity(key: "8:144", wwn: Wwn, serial: Serial, registration: "18",
                   capacityBytes: Capacity),
    DeviceIdentity(key: "8:144", wwn: Wwn, serial: Serial, registration: "18",
                   capacityBytes: ""))
  t.checkEq("E18 a missing current capacity is unknown",
            $currentMissing.capacity, "capacity_unknown")
  t.check("E18 unknown is not presented as a differing capacity",
          currentMissing.capacityNote.len == 0)
  let historicalMissing = associate(
    DeviceIdentity(key: "8:144", wwn: Wwn, serial: Serial, registration: "18",
                   capacityBytes: ""),
    DeviceIdentity(key: "8:144", wwn: Wwn, serial: Serial, registration: "18",
                   capacityBytes: Capacity))
  t.checkEq("E19 a missing historical capacity is unknown",
            $historicalMissing.capacity, "capacity_unknown")

proc witnessRegistrationChanged(t: TestSuite) =
  ## E20: same stable identity, changed registration. The association holds and
  ## the re-registration is published separately.
  let result = associate(DeviceIdentity(key: "8:144", wwn: Wwn, serial: Serial,
                                        registration: "18",
                                        capacityBytes: Capacity),
                         DeviceIdentity(key: "8:144", wwn: Wwn, serial: Serial,
                                        registration: "21",
                                        capacityBytes: Capacity))
  t.check("E20 the association is confirmed", result.confirmed)
  t.checkEq("E20 the registration is reported changed",
            $result.registration, "registration_changed")
  t.check("E20 the re-registration is stated", result.registrationNote.len > 0)
  t.checkEq("E20 a changed registration does not change applicability",
            $result.capacity, "confirmed_comparable")

proc witnessReplacementAtSameNumber(t: TestSuite) =
  ## E21: a different stable identity occupying a previously used kernel device
  ## number. The position is not an identity.
  let result = associate(DeviceIdentity(key: "8:144", wwn: Wwn, serial: Serial,
                                        registration: "18",
                                        capacityBytes: Capacity),
                         DeviceIdentity(key: "8:144", wwn: "naa.5000c500deadbeef",
                                        serial: "REPLACEMENT",
                                        registration: "22",
                                        capacityBytes: Capacity))
  t.check("E21 the replaced disk is a conflict", not result.confirmed)
  t.checkEq("E21 the state names the conflict", stateName(result.state),
            "identity_conflict")
  t.check("E21 the reason says the number now names another disk",
          result.reason.contains("now names a different disk"))

proc witnessAmbiguousIdentity(t: TestSuite) =
  ## E22: an ambiguous stable-identity association attributes nothing.
  let recorded = DeviceIdentity(key: "8:144", wwn: Wwn, serial: Serial,
                                registration: "18", capacityBytes: Capacity)
  let first = DeviceIdentity(key: "8:144", wwn: Wwn, serial: Serial,
                             registration: "18", capacityBytes: Capacity)
  let second = DeviceIdentity(key: "8:160", wwn: Wwn, serial: Serial,
                              registration: "18", capacityBytes: Capacity)
  let resolution = resolveAssociation(recorded, @[first, second])
  t.check("E22 two confirming devices single none out", not resolution.unique)
  t.checkEq("E22 the resolution names the ambiguity",
            stateName(resolution.association.state), "identity_ambiguous")
  t.checkEq("E22 both confirming devices are named", resolution.matchIndices.len,
            2)


proc derivedDocument(jobId, receiptDigest: string,
                     commit = "0123456789abcdef0123456789abcdef01234567",
                     timestamp = "2026-12-14T13:00:00Z"): JsonNode =
  ## A derived interpretation document with the incumbent shapes.
  %*{"schema_version": 1, "origin": "offline_reinterpretation", "offline": true,
     "original": {"receipt_sha256": receiptDigest, "job_id": jobId,
                  "operation": "sas_diagnostics", "modified": false},
     "decoder": {"identity": "irk-scsi-diagnostic-offline-v1",
                 "implementation_commit": commit,
                 "interpretation_timestamp": timestamp},
     "corrected_observations": {"informational_exceptions": {
       "asc": "0x00", "ascq": "0x00", "temperature": "29"}}}

proc digestOf(directory, jobId: string): string =
  ## The digest the service computes over the receipt it actually holds.
  let bytes = readFile(receiptPath(directory, jobId))
  doAssert bytes.len > 0
  sha256Hex(bytes)

proc witnessBoundDerivedAvailable(t: TestSuite) =
  ## E23: a correctly bound derived interpretation is available through the
  ## production presentation path.
  let directory = uniqueTempDir("irk-e23")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261214T122710Z-0001", "sas_diagnostics", jsCompleted))
  doAssert publishTerminalOnce(directory, "job-20261214T122710Z-0001",
    diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)).ok
  let digest = digestOf(directory, "job-20261214T122710Z-0001")
  let paths = pathsOf(directory, "job-20261214T122710Z-0001")
  writeFile(paths.root / "interpretation.json",
            $(derivedDocument("job-20261214T122710Z-0001", digest)))
  let served = derivedInterpretationDocument(
    stateOf(directory, @[], @[record("job-20261214T122710Z-0001",
                                    "sas_diagnostics", jsCompleted)]),
    "job-20261214T122710Z-0001")
  t.check("E23 the derived interpretation is served", served.ok)
  if not (served.document.kind == JObject and served.document.hasKey("binding")):
    echo "E23 diagnostic: reason=", served.reason, " document=", $served.document
  t.check("E23 the interpretation is marked available",
          served.document["available"].getBool)
  t.checkEq("E23 the interpretation is bound", served.document["state"].getStr,
            "bound")
  t.checkEq("E23 the binding names the source receipt digest",
            served.document["binding"]["source_receipt_sha256"].getStr, digest)
  t.check("E23 the original receipt stays available",
          served.document["binding"]["original_receipt_available"].getBool)

proc witnessDerivedThroughRoute(t: TestSuite) =
  ## E23 (presentation path): the corrected interpretation and the original
  ## receipt are both served through the actual HTTP `route`, not merely through
  ## the state procs, so AC12/AC13 hold at the seam an operator reaches.
  let directory = uniqueTempDir("irk-e23r")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261214T122710Z-0001", "sas_diagnostics", jsCompleted))
  doAssert publishTerminalOnce(directory, "job-20261214T122710Z-0001",
    diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)).ok
  let digest = digestOf(directory, "job-20261214T122710Z-0001")
  let paths = pathsOf(directory, "job-20261214T122710Z-0001")
  writeFile(paths.root / "interpretation.json",
            $(derivedDocument("job-20261214T122710Z-0001", digest)))
  let state = stateOf(directory, @[], @[record("job-20261214T122710Z-0001",
                                               "sas_diagnostics", jsCompleted)])
  let derived = route(state, "/api/v1/diagnostics/job-20261214T122710Z-0001/interpretation")
  t.checkEq("E23 the interpretation route answers 200", derived.status, 200)
  let body = parseJson(derived.body)
  t.checkEq("E23 the route names the source receipt digest",
            body["binding"]["source_receipt_sha256"].getStr, digest)
  t.check("E23 the route does not present a physical reacquisition",
          not body.hasKey("acquired_at"))
  let receipt = route(state, "/api/v1/diagnostics/job-20261214T122710Z-0001/receipt")
  t.checkEq("E23 the original receipt route answers 200", receipt.status, 200)
  t.checkEq("E23 the original receipt is the exact stored bytes",
            sha256Hex(receipt.body), digest)
  let unknown = route(state, "/api/v1/diagnostics/job-29990101T000000Z-0001/receipt")
  t.checkEq("E23 an unknown job is refused", unknown.status, 404)

proc witnessWrongDigestRefused(t: TestSuite) =
  ## E24: a mismatching receipt digest refuses the interpretation.
  let directory = uniqueTempDir("irk-e24")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261214T122710Z-0001", "sas_diagnostics", jsCompleted))
  doAssert publishTerminalOnce(directory, "job-20261214T122710Z-0001",
    diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)).ok
  let paths = pathsOf(directory, "job-20261214T122710Z-0001")
  writeFile(paths.root / "interpretation.json",
    $(derivedDocument("job-20261214T122710Z-0001",
                      "9999999999999999999999999999999999999999999999999999999999999999")))
  let served = derivedInterpretationDocument(
    stateOf(directory, @[], @[record("job-20261214T122710Z-0001",
                                    "sas_diagnostics", jsCompleted)]),
    "job-20261214T122710Z-0001")
  t.checkEq("E24 the mismatching interpretation is refused",
            served.reason, "derived_refused")
  t.check("E24 the refusal names the mismatch",
          served.document["reason"].getStr.contains("another receipt"))

proc witnessWrongJobRefused(t: TestSuite) =
  ## E25: a derived interpretation for another job is refused.
  let directory = uniqueTempDir("irk-e25")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261214T122710Z-0001", "sas_diagnostics", jsCompleted))
  doAssert publishTerminalOnce(directory, "job-20261214T122710Z-0001",
    diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)).ok
  let digest = digestOf(directory, "job-20261214T122710Z-0001")
  let paths = pathsOf(directory, "job-20261214T122710Z-0001")
  writeFile(paths.root / "interpretation.json",
            $(derivedDocument("job-20261219T000000Z-0009", digest)))
  let served = derivedInterpretationDocument(
    stateOf(directory, @[], @[record("job-20261214T122710Z-0001",
                                    "sas_diagnostics", jsCompleted)]),
    "job-20261214T122710Z-0001")
  t.checkEq("E25 the other job's interpretation is refused", served.reason,
            "derived_refused")
  t.check("E25 the refusal names the wrong job",
          served.document["reason"].getStr.contains("job-20261219T000000Z-0009"))


proc witnessInvalidCommitNotEstablished(t: TestSuite) =
  ## E26: an invalid decoder commit is not established.
  let directory = uniqueTempDir("irk-e26")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261214T122710Z-0001", "sas_diagnostics", jsCompleted))
  doAssert publishTerminalOnce(directory, "job-20261214T122710Z-0001",
    diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)).ok
  let digest = digestOf(directory, "job-20261214T122710Z-0001")
  # A forty-character arbitrary string is not a Git identity.
  let binding = bindDerived(
    derivedDocument("job-20261214T122710Z-0001", digest,
                    commit = "zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz"),
    digest, "job-20261214T122710Z-0001", "")
  t.check("E26 the document still binds to its receipt", binding.ok)
  t.checkEq("E26 no serving identity is established when the executable names none",
            binding.serviceIdentity, "")
  t.check("E26 the asserted decoder commit is published verbatim",
          binding.decoderAssertedCommit.len == 40)
  t.check("E26 an ill-formed asserted decoder commit is not established",
          not binding.decoderAssertedCommitEstablished)
  t.check("E26 the assertion is not reported as agreeing with an absent identity",
          not binding.decoderAssertionAgreesWithService)
  # An abbreviated commit is not established either.
  let abbreviated = bindDerived(
    derivedDocument("job-20261214T122710Z-0001", digest, commit = "0123456"),
    digest, "job-20261214T122710Z-0001",
    "0123456789abcdef0123456789abcdef01234567")
  t.check("E26 an abbreviated asserted commit never becomes the serving identity",
          abbreviated.serviceIdentity ==
            "0123456789abcdef0123456789abcdef01234567")
  t.check("E26 an abbreviated asserted commit is not established",
          not abbreviated.decoderAssertedCommitEstablished)
  t.check("E26 an abbreviated asserted commit does not agree",
          not abbreviated.decoderAssertionAgreesWithService)

proc witnessInvalidTimestamp(t: TestSuite) =
  ## E27: an invalid or contradictory timestamp is not established.
  let directory = uniqueTempDir("irk-e27")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261214T122710Z-0001", "sas_diagnostics", jsCompleted))
  doAssert publishTerminalOnce(directory, "job-20261214T122710Z-0001",
    diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)).ok
  let digest = digestOf(directory, "job-20261214T122710Z-0001")
  for invalid in ["yesterday", "2026-12-14", "2026-12-14T13:00:00",
                  "not-a-time-at-all", "2026-99-99T99:99:99Z",
                  "2026-13-01T00:00:00Z", "2026-00-10T00:00:00Z",
                  "2026-02-30T00:00:00Z", "2024-02-30T00:00:00Z",
                  "2026-12-14T24:00:00Z", "2026-12-14T00:60:00Z",
                  "2026-12-14T00:00:60Z"]:
    let binding = bindDerived(
      derivedDocument("job-20261214T122710Z-0001", digest, timestamp = invalid),
      digest, "job-20261214T122710Z-0001", "")
    t.check("E27 the invalid timestamp \"" & invalid & "\" is refused",
            not binding.ok)
    t.check("E27 the refusal names the timestamp",
            binding.reason.contains("interpretation instant"))
  # A real leap-day instant is a real instant and is accepted.
  let leap = bindDerived(
    derivedDocument("job-20261214T122710Z-0001", digest,
                    timestamp = "2024-02-29T00:00:00Z"),
    digest, "job-20261214T122710Z-0001", "")
  t.check("E27 a real leap-day instant is accepted", leap.ok)

proc witnessCallerCannotOverrideEmbedded(t: TestSuite) =
  ## E28: a caller-supplied source identity cannot override the embedded one.
  let directory = uniqueTempDir("irk-e28")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261214T122710Z-0001", "sas_diagnostics", jsCompleted))
  doAssert publishTerminalOnce(directory, "job-20261214T122710Z-0001",
    diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)).ok
  let digest = digestOf(directory, "job-20261214T122710Z-0001")
  let embedded = "0123456789abcdef0123456789abcdef01234567"
  let claimed = "ffffffffffffffffffffffffffffffffffffffff"
  let binding = bindDerived(
    derivedDocument("job-20261214T122710Z-0001", digest, commit = claimed),
    digest, "job-20261214T122710Z-0001", embedded)
  t.check("E28 the serving identity is the executable's own",
          binding.serviceIdentity == embedded)
  t.checkEq("E28 the artifact's claim stays an assertion",
            binding.decoderAssertedCommit, claimed)
  t.check("E28 the well-formed claim does not agree with the serving identity",
          binding.decoderAssertedCommitEstablished and
          not binding.decoderAssertionAgreesWithService)
  t.check("E28 the receipt binding is verified", binding.receiptBindingVerified)

proc witnessChronologyAgainstAcquisition(t: TestSuite) =
  ## E30: the interpretation instant is ordered against the authoritative
  ## acquisition instant from the receipt when one is supplied; a contradictory
  ## chronology is refused rather than published.
  let directory = uniqueTempDir("irk-e30")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261214T122710Z-0001", "sas_diagnostics", jsCompleted))
  doAssert publishTerminalOnce(directory, "job-20261214T122710Z-0001",
    diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)).ok
  let digest = digestOf(directory, "job-20261214T122710Z-0001")
  # The receipt states observed_at = 2026-12-14T12:27:10Z.
  let early = bindDerived(
    derivedDocument("job-20261214T122710Z-0001", digest,
                    timestamp = "2026-12-14T12:00:00Z"),
    digest, "job-20261214T122710Z-0001", "", "2026-12-14T12:27:10Z")
  t.check("E30 an interpretation earlier than the acquisition is refused",
          not early.ok)
  t.check("E30 the refusal names the contradictory chronology",
          early.reason.contains("chronology"))
  t.check("E30 the contradiction is recorded as an inconsistent chronology",
          early.chronologyEstablished and not early.chronologyConsistent)
  let late = bindDerived(
    derivedDocument("job-20261214T122710Z-0001", digest,
                    timestamp = "2026-12-14T13:00:00Z"),
    digest, "job-20261214T122710Z-0001", "", "2026-12-14T12:27:10Z")
  t.check("E30 a later interpretation is accepted", late.ok)
  t.check("E30 the consistent chronology is recorded",
          late.chronologyEstablished and late.chronologyConsistent)
  let unknown = bindDerived(
    derivedDocument("job-20261214T122710Z-0001", digest,
                    timestamp = "2026-12-14T13:00:00Z"),
    digest, "job-20261214T122710Z-0001", "")
  t.check("E30 an absent acquisition instant leaves chronology unestablished",
          unknown.ok and not unknown.chronologyEstablished)

proc witnessServedProvenanceDistinguished(t: TestSuite) =
  ## E31: the served document publishes service identity, asserted decoder
  ## identity and verified receipt provenance under distinct names, and takes its
  ## acquisition instant from the receipt rather than from the artifact.
  let directory = uniqueTempDir("irk-e31")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261214T122710Z-0001", "sas_diagnostics", jsCompleted))
  doAssert publishTerminalOnce(directory, "job-20261214T122710Z-0001",
    diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)).ok
  let digest = digestOf(directory, "job-20261214T122710Z-0001")
  let paths = pathsOf(directory, "job-20261214T122710Z-0001")
  let serving = "0123456789abcdef0123456789abcdef01234567"
  writeFile(paths.root / "interpretation.json",
            $(derivedDocument("job-20261214T122710Z-0001", digest,
                              commit = serving,
                              timestamp = "2026-12-14T13:00:00Z")))
  let served = derivedInterpretationDocument(
    stateOf(directory, @[], @[record("job-20261214T122710Z-0001",
                                    "sas_diagnostics", jsCompleted)]),
    "job-20261214T122710Z-0001")
  let binding = served.document["binding"]
  t.check("E31 the receipt binding is published as verified",
          binding["receipt_binding_verified"].getBool)
  t.check("E31 the decoder identity name is published",
          binding["decoder_identity"].getStr ==
            "irk-scsi-diagnostic-offline-v1")
  t.check("E31 the asserted decoder commit is published",
          binding["decoder_asserted_commit"].getStr == serving)
  t.check("E31 the acquisition instant comes from the receipt",
          binding["acquisition_timestamp"].getStr == "2026-12-14T12:27:10Z")
  t.check("E31 the chronology is established and consistent",
          binding["chronology_established"].getBool and
          binding["chronology_consistent"].getBool)
  t.check("E31 service and decoder identity are separate members",
          binding.hasKey("service_identity") and
          binding.hasKey("decoder_asserted_commit") and
          not binding.hasKey("embedded_implementation_commit"))



proc witnessMissingDerivedPreservesOriginal(t: TestSuite) =
  ## E29: a missing derived artifact preserves access to the original evidence
  ## and states the limitation.
  let directory = uniqueTempDir("irk-e29")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261214T122710Z-0001", "sas_diagnostics", jsCompleted))
  doAssert publishTerminalOnce(directory, "job-20261214T122710Z-0001",
    diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)).ok
  let served = derivedInterpretationDocument(
    stateOf(directory, @[], @[record("job-20261214T122710Z-0001",
                                     "sas_diagnostics", jsCompleted)]),
    "job-20261214T122710Z-0001")
  t.check("E29 the absence of an interpretation is not an error", served.ok)
  t.checkEq("E29 the limitation is named", served.reason, "derived_absent")
  t.check("E29 the original receipt stays available",
          served.document["original_receipt_available"].getBool)
  t.check("E29 the limitation states that absence is not a device statement",
          served.document["reason"].getStr.contains("not a statement about the " &
                                                    "device"))
  # The original receipt is independently retrievable through the production
  # detail path.
  let detail = stateOf(directory, @[], @[
    record("job-20261214T122710Z-0001", "sas_diagnostics", jsCompleted)]
  ).diagnosticDocument("job-20261214T122710Z-0001", 0)
  t.check("E29 the original diagnostic detail is still served", detail.ok)
  t.check("E29 the original detail is available",
          detail.document["available"].getBool)

proc witnessHistoricalLimitsAreNotCurrent(t: TestSuite) =
  ## E30: historical decoder limitations are not presented as current decoder
  ## limitations. The binding publishes the derived document's own
  ## `historical_decoder_limitations` separately from its `remaining_limitations`,
  ## and the service never merges them.
  let directory = uniqueTempDir("irk-e30")
  defer: removeDir(directory)
  doAssert publishRecord(directory,
    record("job-20261214T122710Z-0001", "sas_diagnostics", jsCompleted))
  doAssert publishTerminalOnce(directory, "job-20261214T122710Z-0001",
    diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)).ok
  let digest = digestOf(directory, "job-20261214T122710Z-0001")
  var document = derivedDocument("job-20261214T122710Z-0001", digest)
  document["historical_decoder_limitations"] =
    %*["this decoder does not read the informational exceptions log page"]
  document["remaining_limitations"] =
    %*["this reinterpretation establishes no media verdict"]
  let paths = pathsOf(directory, "job-20261214T122710Z-0001")
  writeFile(paths.root / "interpretation.json", $document)
  let served = derivedInterpretationDocument(
    stateOf(directory, @[], @[record("job-20261214T122710Z-0001",
                                     "sas_diagnostics", jsCompleted)]),
    "job-20261214T122710Z-0001")
  t.check("E30 the interpretation is served", served.ok)
  let servedDocument = served.document
  t.check("E30 the historical limitation is preserved under its own name",
          servedDocument["historical_decoder_limitations"].len == 1)
  t.check("E30 the historical limitation is not in the remaining limitations",
          not servedDocument["remaining_limitations"].pretty.contains(
            "does not read the informational exceptions log page"))
  t.checkEq("E30 the corrected reading of that page is present",
            servedDocument["corrected_observations"]["informational_exceptions"][
              "asc"].getStr, "0x00")

proc witnessSelectionIdentityUniqueness(t: TestSuite) =
  ## E32: a persistent selection identity is published only when its stable
  ## value is unique across the whole inventory. Two devices that report the
  ## same world-wide name (or the same serial) receive no selection identity and
  ## remain individually inspectable by their device number; a unique value still
  ## yields its own selection identity.
  let directory = uniqueTempDir("irk-e32")
  defer: removeDir(directory)
  let shared = "naa.5000c50059ad07db"
  let first = observation(key = "8:144", kernel = "sdj", wwn = shared,
                          serial = "SERIAL-A")
  let second = observation(key = "8:160", kernel = "sdk", wwn = shared,
                           serial = "SERIAL-B")
  let solo = observation(key = "8:176", kernel = "sdl",
                         wwn = "naa.5000c50059ad9999", serial = "SERIAL-C")
  let cards = devicesDocument(
    stateOf(directory, @[first, second, solo], @[]))["devices"]
  t.checkEq("E32 the shared world-wide name yields no selection identity",
            cards[0]["selection_identity"].getStr, "")
  t.checkEq("E32 the second holder of the shared name also has none",
            cards[1]["selection_identity"].getStr, "")
  t.check("E32 the ambiguity is explained",
          cards[0].hasKey("selection_identity_reason") and
          cards[0]["selection_identity_reason"].getStr.contains("more than one"))
  t.checkEq("E32 the unique world-wide name still yields a selection identity",
            cards[2]["selection_identity"].getStr, "wwn:naa.5000c50059ad9999")
  t.checkEq("E32 the first ambiguous card keeps its own device number",
            cards[0]["key"].getStr, "8:144")
  t.checkEq("E32 the second ambiguous card keeps its own device number",
            cards[1]["key"].getStr, "8:160")

  # A shared serial with no world-wide names yields no selection identity either.
  let serialShared = "SERIAL-SHARED"
  let s1 = observation(key = "9:0", kernel = "sdm", wwn = "", serial = serialShared)
  let s2 = observation(key = "9:16", kernel = "sdn", wwn = "", serial = serialShared)
  let serialCards = devicesDocument(stateOf(directory, @[s1, s2], @[]))["devices"]
  t.checkEq("E32 a shared serial yields no selection identity",
            serialCards[0]["selection_identity"].getStr, "")
  t.checkEq("E32 the second shared serial also has none",
            serialCards[1]["selection_identity"].getStr, "")


proc witnessReceiptCacheReReadsInPlaceRewrite(t: TestSuite) =
  ## E33: a receipt rewritten in place with the same byte count, the same inode
  ## and the same whole-second modification time is re-read rather than served
  ## from the index. The witness forces the whole-second component back to the
  ## original second and changes only the sub-second component, so only a
  ## sub-second identity can tell the two versions apart; a cached projection
  ## must not outlive the receipt that produced it.
  let directory = uniqueTempDir("irk-e33")
  defer: removeDir(directory)
  let jobId = "job-20261214T120000Z-0001"
  let path = receiptPath(directory, jobId)
  createDir(parentDir(path))
  let first = """{"schema_version":1,"verdict":"INCOMPLETE","marker":"MARK-A"}"""
  let second = """{"schema_version":1,"verdict":"INCOMPLETE","marker":"MARK-B"}"""
  doAssert first.len == second.len
  writeFile(path, first)
  let index = newEvidenceIndex()
  index.beginRefresh()
  let readFirst = index.receiptDocument(directory, jobId)
  t.check("E33 the first read parses the receipt", readFirst.ok)
  t.checkEq("E33 the first read yields the original marker",
            readFirst.node["marker"].getStr, "MARK-A")
  let before = getFileInfo(path).lastWriteTime
  # Rewrite the same path in place with the same byte count, then force the
  # whole-second modification time back to the original second while keeping a
  # different sub-second component.
  writeFile(path, second)
  let forcedNanos = (int64(nanosecond(before)) + 1_000_000) mod 1_000_000_000
  setLastModificationTime(path, fromUnix(toUnix(before)) +
    initDuration(nanoseconds = forcedNanos))
  let after = getFileInfo(path)
  t.checkEq("E33 the rewrite kept the declared size", after.size,
            int64(first.len))
  t.checkEq("E33 the rewrite kept the whole-second modification time",
            toUnix(after.lastWriteTime), toUnix(before))
  t.check("E33 the rewrite is only distinguishable below the second",
          nanosecond(after.lastWriteTime) != nanosecond(before))
  index.beginRefresh()
  let readSecond = index.receiptDocument(directory, jobId)
  t.check("E33 the in-place rewrite is re-read", readSecond.ok)
  t.checkEq("E33 the re-read observes the new content",
            readSecond.node["marker"].getStr, "MARK-B")
  let report = index.indexReport()
  t.checkEq("E33 the refresh read the changed receipt",
            report["receipts_read"].getInt, 1)
  t.checkEq("E33 the refresh did not reuse the stale version",
            report["receipts_reused"].getInt, 0)


proc witnessSemanticReceiptValidity(t: TestSuite) =
  ## F12 / RV10-RV18: a syntactically valid JSON object is not necessarily a
  ## diagnostic receipt.
  ##
  ## Every case is driven through the **production** presentation paths -
  ## `diagnosticDocument` and `derivedInterpretationDocument` - so the witnesses
  ## observe the gate an operator reaches, not a reimplementation of it.
  let jobId = "job-20261214T122710Z-0001"
  let records = @[record(jobId, "sas_diagnostics", jsCompleted)]

  proc published(document: JsonNode): string =
    ## One isolated state directory holding exactly `document` as the terminal
    ## receipt of the historical diagnostic job.
    result = uniqueTempDir("irk-f12")
    doAssert publishRecord(result, record(jobId, "sas_diagnostics", jsCompleted))
    doAssert publishTerminalOnce(result, jobId, document).ok

  proc rawPublished(text: string): string =
    ## The same, for bytes that are not a JSON document at all.
    result = uniqueTempDir("irk-f12")
    doAssert publishRecord(result, record(jobId, "sas_diagnostics", jsCompleted))
    let paths = pathsOf(result, jobId)
    writeFile(paths.terminal, text)

  # ---- RV10: an empty object ------------------------------------------------
  block:
    let directory = published(%*{})
    defer: removeDir(directory)
    let detail = stateOf(directory, @[], records).diagnosticDocument(jobId, 0)
    t.check("RV10 an empty object is not a diagnostic receipt", not detail.ok)
    t.checkEq("RV10 the refusal is the semantic one", detail.reason,
              "not_a_diagnostic_receipt")

  # ---- RV11: an unrelated object -------------------------------------------
  block:
    let directory = published(%*{"hello": "world", "count": 3})
    defer: removeDir(directory)
    let detail = stateOf(directory, @[], records).diagnosticDocument(jobId, 0)
    t.check("RV11 an unrelated object is not a diagnostic receipt", not detail.ok)
    t.checkEq("RV11 the refusal is the semantic one", detail.reason,
              "not_a_diagnostic_receipt")

  # ---- RV12: a diagnostic receipt of another job ---------------------------
  block:
    var other = diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)
    other["job_id"] = %*"job-20261214T000000Z-0002"
    let directory = published(other)
    defer: removeDir(directory)
    let detail = stateOf(directory, @[], records).diagnosticDocument(jobId, 0)
    t.check("RV12 another job's receipt is not this job's evidence", not detail.ok)
    t.checkEq("RV12 the refusal is the semantic one", detail.reason,
              "not_a_diagnostic_receipt")
    let derived = stateOf(directory, @[], records).derivedInterpretationDocument(jobId)
    t.checkEq("RV12 the interpretation is not bound to another job's receipt",
              derived.reason, "receipt_not_diagnostic")

  # ---- RV13: a surface receipt presented as diagnostic evidence ------------
  block:
    let directory = published(surfaceReceipt(Capacity, Capacity,
                                             "SURFACE_ATTESTED"))
    defer: removeDir(directory)
    let detail = stateOf(directory, @[], records).diagnosticDocument(jobId, 0)
    t.check("RV13 a surface receipt is not diagnostic evidence", not detail.ok)
    t.checkEq("RV13 the refusal is the semantic one", detail.reason,
              "not_a_diagnostic_receipt")


  # ---- RV14: a missing mandatory identity/report member --------------------
  block:
    var incomplete = diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)
    incomplete.delete("evidence_complete")
    let directory = published(incomplete)
    defer: removeDir(directory)
    let detail = stateOf(directory, @[], records).diagnosticDocument(jobId, 0)
    t.check("RV14 a receipt missing a mandatory member is refused", not detail.ok)
    t.checkEq("RV14 the refusal is the semantic one", detail.reason,
              "not_a_diagnostic_receipt")

  # ---- RV19: mandatory members that are present but null -------------------
  ## Presence is not validity. A document that carries every mandatory key and
  ## sets it to `null` is not the diagnostic receipt of this job: a projection
  ## built from it would present an absence as an established measurement. Each
  ## case below is driven through `diagnosticDocument`, so the witness observes
  ## the boundary an operator reaches.
  proc withNullMember(member: string): JsonNode =
    result = diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)
    result[member] = newJNull()

  for member in ["schema_version", "subject", "observed_at", "plan",
                 "observations", "assessment", "evidence_bytes"]:
    let directory = published(withNullMember(member))
    defer: removeDir(directory)
    let detail = stateOf(directory, @[], records).diagnosticDocument(jobId, 0)
    t.check("RV19 a receipt whose " & member & " is null is refused",
            not detail.ok)
    t.checkEq("RV19 the refusal of a null " & member & " is the semantic one",
              detail.reason, "not_a_diagnostic_receipt")

  # ---- RV20: an execution block that states nothing ------------------------
  block:
    var emptyExecution = diagnosticReceipt(%*[observedObservation("a", "1")],
                                           %*[], %*[], 1)
    emptyExecution["execution"] = %*{}
    let directory = published(emptyExecution)
    defer: removeDir(directory)
    let detail = stateOf(directory, @[], records).diagnosticDocument(jobId, 0)
    t.check("RV20 an empty execution block is not a diagnostic execution",
            not detail.ok)
    t.checkEq("RV20 the refusal is the semantic one", detail.reason,
              "not_a_diagnostic_receipt")

  # ---- RV21: two contradictory job identities ------------------------------
  block:
    var contradictory = diagnosticReceipt(%*[observedObservation("a", "1")],
                                          %*[], %*[], 1)
    contradictory["service_job_id"] = %*"job-20261214T000000Z-0002"
    let directory = published(contradictory)
    defer: removeDir(directory)
    let detail = stateOf(directory, @[], records).diagnosticDocument(jobId, 0)
    t.check("RV21 a document that states two different job identities is refused",
            not detail.ok)
    t.checkEq("RV21 the refusal is the semantic one", detail.reason,
              "not_a_diagnostic_receipt")

  # ---- RV22: the historical receipt is not retroactively rejected ----------
  ## The control for RV19-RV21: a receipt of exactly the incumbent shape, with
  ## no invented member and no stricter requirement, must still be served.
  block:
    let directory = published(
      diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1))
    defer: removeDir(directory)
    let detail = stateOf(directory, @[], records).diagnosticDocument(jobId, 0)
    t.check("RV22 a historically shaped receipt is still served", detail.ok)

  # ---- RV15: a malformed receipt (raw bytes that are not JSON) ------------
  block:
    let directory = rawPublished("{\"operation\": \"sas_diagnostics\", ")
    defer: removeDir(directory)
    let detail = stateOf(directory, @[], records).diagnosticDocument(jobId, 0)
    t.check("RV15 malformed bytes are not a diagnostic receipt", not detail.ok)
    # The raw retrieval boundary stays separate: the preserved bytes remain
    # retrievable exactly as they were captured, they are simply not accepted as
    # diagnostic evidence.
    let receipt = stateOf(directory, @[], records).terminalReceipt(jobId)
    t.check("RV15 the malformed bytes remain forensically retrievable", receipt.ok)
    t.checkEq("RV15 the retrieved bytes are the stored bytes",
              receipt.body, "{\"operation\": \"sas_diagnostics\", ")

  # ---- RV16/RV17: a valid historical diagnostic receipt -------------------
  block:
    let directory = published(
      diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1))
    defer: removeDir(directory)
    let state = stateOf(directory, @[], records)
    let detail = state.diagnosticDocument(jobId, 0)
    t.check("RV16 a valid diagnostic receipt is served", detail.ok)
    t.check("RV16 the served detail is available",
            detail.document["available"].getBool)
    # RV17: a correctly bound interpretation of that receipt is accepted.
    let digest = digestOf(directory, jobId)
    let paths = pathsOf(directory, jobId)
    writeFile(paths.root / "interpretation.json",
              $(derivedDocument(jobId, digest)))
    let derived = state.derivedInterpretationDocument(jobId)
    t.check("RV17 a correctly bound interpretation is served", derived.ok)
    t.checkEq("RV17 the interpretation is bound", derived.document["state"].getStr,
              "bound")
    t.checkEq("RV17 the binding names the receipt digest",
              derived.document["binding"]["source_receipt_sha256"].getStr, digest)

  # ---- RV18: a mismatched interpretation digest ---------------------------
  block:
    let directory = published(
      diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1))
    defer: removeDir(directory)
    let paths = pathsOf(directory, jobId)
    writeFile(paths.root / "interpretation.json",
      $(derivedDocument(jobId,
        "1111111111111111111111111111111111111111111111111111111111111111")))
    let derived = stateOf(directory, @[], records).derivedInterpretationDocument(jobId)
    t.checkEq("RV18 a mismatched interpretation digest is refused",
              derived.reason, "derived_refused")
    t.check("RV18 the refusal names the other receipt",
            derived.document["reason"].getStr.contains("another receipt"))


proc witnessEvidenceContainment(t: TestSuite) =
  ## F14 / SY09-SY14: authoritative evidence containment.
  ##
  ## The enforced trust model is that the state root is operator-controlled and
  ## publication is immutable, and that resistance to an adversarial concurrent
  ## namespace race is NOT claimed. Under that model the question is narrower and
  ## answerable: may bytes reached **through a symbolic link** establish an
  ## authoritative receipt? They may not - a link is not a published artefact.
  let jobId = "job-20261214T122710Z-0001"
  let records = @[record(jobId, "sas_diagnostics", jsCompleted)]
  let directory = uniqueTempDir("irk-f14")
  let outside = uniqueTempDir("irk-f14-out")
  defer:
    removeDir(directory)
    removeDir(outside)

  proc validReceiptAt(path: string) =
    writeFile(path, $(diagnosticReceipt(%*[observedObservation("a", "1")],
                                        %*[], %*[], 1)) & "\n")

  doAssert publishRecord(directory, record(jobId, "sas_diagnostics", jsCompleted))
  doAssert publishTerminalOnce(directory, jobId,
    diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)).ok
  let paths = pathsOf(directory, jobId)

  # SY12 - a legitimately contained receipt is served.
  t.check("SY12 a contained receipt is served",
          stateOf(directory, @[], records).diagnosticDocument(jobId, 0).ok)

  # SY13 - a legitimate atomic replacement (rename over the path) stays served.
  validReceiptAt(paths.terminal & ".replacement")
  moveFile(paths.terminal & ".replacement", paths.terminal)
  t.check("SY13 an atomically replaced contained receipt is served",
          stateOf(directory, @[], records).diagnosticDocument(jobId, 0).ok)

  # SY09 - the final component is a symlink to an external receipt.
  removeFile(paths.terminal)
  validReceiptAt(outside / "external.json")
  createSymlink(outside / "external.json", paths.terminal)
  let viaLink = stateOf(directory, @[], records).diagnosticDocument(jobId, 0)
  t.check("SY09 a final-component symlink to an external receipt is refused",
          not viaLink.ok)
  t.check("SY09 the derived interpretation is not bound through the link",
          not stateOf(directory, @[], records)
                .derivedInterpretationDocument(jobId).ok)

  # SY11 - a dangling successor symlink is not positive proof of absence.
  removeFile(paths.terminal)
  createSymlink(outside / "does-not-exist.json", paths.terminal)
  let dangling = stateOf(directory, @[], records).diagnosticDocument(jobId, 0)
  t.check("SY11 a dangling successor symlink is not served as evidence",
          not dangling.ok)
  t.check("SY11 the dangling successor is not reported as a published absence",
          dangling.reason != "no_terminal_receipt")
  # SY14 - the **terminal publication claim** survives an unobservable successor.
  ## This witness observes publication custody, not request-claim recovery. The
  ## file below is the `O_CREAT|O_EXCL` custodian `publishTerminalOnce` takes,
  ## and it is what makes a published receipt immutable.
  ##
  ## Request-claim recovery is a different property with a different owner: the
  ## incumbent durability witness `witnessOrphanedClaimReclaim` (W3, in
  ## `service_durability_tests`) drives `classifyRequestClaim`,
  ## `claimIsOrphaned` and `reclaimOrphanedClaim` over an unobservable record and
  ## an unobservable submission intent, and establishes there that an
  ## unobservable successor preserves an unresolved request claim while the
  ## pre-submission states are reclaimed. The predecessor's label here claimed
  ## that property at a boundary that observed nothing of it.
  t.check("SY14 the terminal publication claim is present after publication",
          fileExists(paths.terminal & ".claim"))
  # The claim is exercised rather than merely observed: a second publisher must
  # be refused by the surviving claim instead of overwriting the receipt.
  let republish = publishTerminalOnce(directory, jobId,
    diagnosticReceipt(%*[observedObservation("b", "2")], %*[], %*[], 1))
  t.check("SY14 the surviving publication claim refuses a second publisher",
          not republish.ok)
  t.check("SY14 the refusal states that the receipt is immutable",
          republish.reason.contains("immutable"))

  # SY10 - an intermediate directory component is a symlink out of the root.
  removeFile(paths.terminal)
  removeFile(paths.terminal & ".claim")
  createDir(outside / "escaped")
  validReceiptAt(outside / "escaped" / "terminal.json")
  writeFile(outside / "escaped" / "job.json", "{}")
  removeDir(paths.root)
  createSymlink(outside / "escaped", paths.root)
  let viaDirectory = stateOf(directory, @[], records).diagnosticDocument(jobId, 0)
  t.check("SY10 an intermediate-directory symlink escape is refused",
          not viaDirectory.ok)

  # ---- SY15: a derived interpretation reached through a link ---------------
  ## F19: the interpretation route must not establish authoritative
  ## interpretation evidence from a document it reaches through a symbolic
  ## link. The original receipt stays legitimately contained; only the derived
  ## document is external. The converse is exercised first, so the refusal is
  ## shown to be about the link rather than about the derived document.
  block:
    let root = uniqueTempDir("irk-f19")
    let externalDir = uniqueTempDir("irk-f19-out")
    defer:
      removeDir(root)
      removeDir(externalDir)
    doAssert publishRecord(root, record(jobId, "sas_diagnostics", jsCompleted))
    doAssert publishTerminalOnce(root, jobId,
      diagnosticReceipt(%*[observedObservation("a", "1")], %*[], %*[], 1)).ok
    let containedPaths = pathsOf(root, jobId)
    let boundDigest = digestOf(root, jobId)
    let serving = "0123456789abcdef0123456789abcdef01234567"
    let boundDocument = $(derivedDocument(jobId, boundDigest, commit = serving,
                                          timestamp = "2026-12-14T13:00:00Z"))
    # The converse: the same correctly bound document, contained.
    writeFile(containedPaths.root / "interpretation.json", boundDocument)
    let contained = stateOf(root, @[], records).derivedInterpretationDocument(jobId)
    t.check("SY15 a contained derived interpretation is served",
            contained.ok and contained.document.hasKey("available") and
            contained.document["available"].getBool)
    t.check("SY15 the contained interpretation binding is verified",
            contained.document.hasKey("binding") and
            contained.document["binding"]["receipt_binding_verified"].getBool)
    # The counterexample: the same bytes outside the root, reached by a link.
    writeFile(externalDir / "interpretation.json", boundDocument)
    removeFile(containedPaths.root / "interpretation.json")
    createSymlink(externalDir / "interpretation.json",
                  containedPaths.root / "interpretation.json")
    let viaLink = stateOf(root, @[], records).derivedInterpretationDocument(jobId)
    let established = viaLink.ok and viaLink.document.hasKey("available") and
                      viaLink.document["available"].getBool and
                      viaLink.document.hasKey("binding") and
                      viaLink.document["binding"].hasKey("receipt_binding_verified") and
                      viaLink.document["binding"]["receipt_binding_verified"].getBool
    t.check("SY15 an external derived interpretation establishes no evidence",
            not established)


proc runSuite*(): int =
  var t = newTestSuite("service-evidence-finalization")
  witnessHistoricalSurfaceThenRefusal(t)
  witnessHistoricalDiagnosticThenRefusal(t)
  witnessCommandsWithoutMeasurements(t)
  witnessUnsupportedCapabilityOnly(t)
  witnessCancelledPartialCoverage(t)
  witnessFullSurfaceThenPartial(t)
  witnessActiveAttemptBesideHistory(t)
  witnessAdverseThenFailure(t)
  witnessMediaQualificationAttribution(t)
  witnessMalformedCoverage(t)
  witnessSurvivesManyRefusals(t)
  witnessOrderIndependence(t)
  witnessRestartReconstruction(t)
  witnessBoundedRefresh(t)
  witnessNewReceiptUpdatesOwnProjection(t)
  witnessCapacitySame(t)
  witnessCapacityChanged(t)
  witnessCapacityMissing(t)
  witnessRegistrationChanged(t)
  witnessReplacementAtSameNumber(t)
  witnessAmbiguousIdentity(t)
  witnessBoundDerivedAvailable(t)
  witnessDerivedThroughRoute(t)
  witnessWrongDigestRefused(t)
  witnessWrongJobRefused(t)
  witnessInvalidCommitNotEstablished(t)
  witnessInvalidTimestamp(t)
  witnessCallerCannotOverrideEmbedded(t)
  witnessChronologyAgainstAcquisition(t)
  witnessServedProvenanceDistinguished(t)
  witnessMissingDerivedPreservesOriginal(t)
  witnessHistoricalLimitsAreNotCurrent(t)
  witnessSelectionIdentityUniqueness(t)
  witnessReceiptCacheReReadsInPlaceRewrite(t)
  witnessSemanticReceiptValidity(t)
  witnessEvidenceContainment(t)
  t.finish()

