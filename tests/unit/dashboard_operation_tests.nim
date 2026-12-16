## Witnesses for the operation presentation and the validated association.
##
## The witnesses exercise the **production** procedures: `associate`,
## `basisPoints`, `humanDuration`, `jobView` and `devicesDocument`. The job
## view and the device document are read back from a service state whose job
## artefacts were published through the production registry, so the figure a
## card shows is the figure the service actually derives.
##
## Three properties are load-bearing and each has a witness that fails
## without the rule it pins:
##
##   * a kernel device number alone never associates an operation with a
##     disk, because the number can name a replacement;
##   * the percentage is exact basis points of the byte counts of **one**
##     published observation, not of the worker's rounded whole percent;
##   * telemetry that was not observed is absent, never zero.

import std/[json, os, strutils]

import testkit

from ironkeeper/service/association import DeviceIdentity, associate,
  resolveAssociation, confirmed, stateName, asConfirmed, asConflict,
  asUnavailable, asNotObserved
from ironkeeper/service/checkpoint import Checkpoint, publishCheckpoint,
  publicationDigest, checkpointBytes, readCheckpoint
from ironkeeper/service/dashboard import DashboardHtml
from ironkeeper/service/inventory import DeviceObservation, InventorySnapshot
from ironkeeper/service/jobs import JobRecord, JobState, publishRecord,
  publishProgress, publishTerminalOnce, pathsOf
from ironkeeper/service/submission import SubmissionRecord, ssPending,
  publishSubmissionOnce, normalizedRequest
from ironkeeper/service/progressmath import basisPoints, basisPointsFromText,
  parseExactBytes, percentText, humanDuration
from ironkeeper/service/state import ServiceConfig, ServiceState, jobView,
  devicesDocument

const
  Capacity = "4000787030016"
    ## Four terabytes, as an exact canonical decimal string.
  JobOne = "job-20260101T000000Z-0001"
  JobTwo = "job-20260101T000000Z-0002"
  JobThree = "job-20260101T000000Z-0003"
  BootId = "0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0"
    ## The boot identity the job and its checkpoints were bound to.
  AuthorityDigest =
    "1111111111111111111111111111111111111111111111111111111111111111"
  ManifestDigest =
    "2222222222222222222222222222222222222222222222222222222222222222"
  ExecutableDigest =
    "3333333333333333333333333333333333333333333333333333333333333333"
  WorkerUnit = "ironkeeper-worker-job-20260101T000000Z-0001.service"
  InvocationId = "6f1e2d3c4b5a69788796a5b4c3d2e1f0"

proc observation(key, kernel, wwn, serial, model: string,
                 vendor = "", registration = "",
                 capacity = Capacity): DeviceObservation =
  ## One passive observation of one device.
  DeviceObservation(key: key, kernelName: kernel, vendor: vendor, wwn: wwn,
                    serial: serial, model: model, protocol: "sas",
                    capacityBytes: capacity, registration: registration,
                    identityConfidence: "strong",
                    observedAt: "2026-01-01T00:01:00Z",
                    usage: "no_mount_observed",
                    usageDetail: "no device number of this disk appears in " &
                      "the mount table",
                    smartHealth: "not_observed",
                    smartReason: "no SMART observation has been made",
                    ownership: "not_established",
                    ownershipReason: "no ownership collection has been made",
                    eligibility: "not_evaluated",
                    eligibilityReason: "no operation was proposed")

proc newRecord(jobId, key, wwn, serial, model: string,
               state = jsRunning): JobRecord =
  ## One durable job record, as the service publishes it.
  JobRecord(jobId: jobId, state: state, operation: "surface_read",
            deviceKey: key, deviceWwn: wwn, deviceSerial: serial,
            deviceModel: model, registration: "41", capacityBytes: Capacity,
            profile: "sas-used-v1", createdAt: "2026-01-01T00:00:00Z",
            updatedAt: "2026-01-01T00:00:00Z")

proc progressDocument(bytesRead: string): JsonNode =
  ## A progress snapshot as the incumbent worker publishes it.
  ##
  ## The snapshot carries the worker's own whole-percent derivation, which
  ## is 3300 here while the exact coverage of these counts is 2499 basis
  ## points: a view that repeats the worker's figure is visible.
  %*{"published_at": "2026-01-01T00:01:05Z", "stage": "READING",
     "bytes_read": bytesRead, "capacity_bytes": Capacity,
     "percent_basis_points": 3300, "bytes_per_second": "104857600",
     "elapsed_seconds": 65, "remaining_seconds": "130",
     "temperature_celsius": "",
     "temperature_status": "observed_periodically_in_receipt",
     "read_errors": "", "admission_state": "decided_by_the_worker",
     "execution_state": "running", "worker_pid": 4242}

proc receiptDocument(): JsonNode =
  ## A terminal receipt with an admission decision and two thermal
  ## observations.
  %*{"schema_version": 1, "verdict": "SURFACE_ATTESTED", "stage": "TERMINAL",
     "authority": {"admission_decision": "granted"},
     "thermal": {"approved_limit_celsius": "55",
       "observations": [
         {"bytes_read": 0, "elapsed_ms": 0, "status": "observed",
          "within_limit": true, "value_celsius": "31"},
         {"bytes_read": 1048576, "elapsed_ms": 1000, "status": "observed",
          "within_limit": true, "value_celsius": "34"}]}}

proc receiptWithCoverage(bytesRead, quoted: int): JsonNode =
  ## A terminal receipt with a coverage block, as the composition publishes it.
  ##
  ## `quoted` is the basis-point figure the receipt itself states, so a
  ## receipt can be built that disagrees with its own byte counts.
  %*{"schema_version": 1, "verdict": "SURFACE_ATTESTED", "stage": "TERMINAL",
     "authority": {"admission_decision": "granted"},
     "coverage": {"capacity_bytes": 4000787030016, "bytes_read": bytesRead,
                  "bytes_requested": 4000787030016, "complete": true,
                  "coverage_basis_points": quoted, "transfers": 10,
                  "direct_io": true}}

proc receiptWithCheckpoint(acknowledged: bool, covered,
                           publication: string): JsonNode =
  ## A terminal receipt that states whether its checkpoint publication was
  ## acknowledged durable, the coverage it acknowledged and the identity of
  ## the exact publication it acknowledged.
  %*{"schema_version": 1, "verdict": "SURFACE_ATTESTED", "stage": "TERMINAL",
     "authority": {"admission_decision": "granted"},
     "coverage": {"capacity_bytes": 4000787030016,
                  "bytes_read": 4000787030016, "complete": true,
                  "coverage_basis_points": 10000},
     "checkpoint_publication": {
       "acknowledged": acknowledged,
       "coverage_source": (if acknowledged: "terminal_outcome" else: "not_sealed"),
       "covered_bytes": covered,
       "publication_digest": publication}}

proc checkpointFor(jobId: string, sequence: int, covered, capacity: string,
                   observedAt = "2026-01-01T00:01:30Z"): Checkpoint =
  ## One durable checkpoint of a job, as the production publisher writes it.
  Checkpoint(jobId: jobId, attempt: 1, sequence: sequence, deviceKey: "8:16",
             registration: "41", capacityBytes: capacity,
             coveredBytes: covered, nextOffset: covered,
             complete: covered == capacity,
             coverageSource: "last_observed_progress", stage: "READING",
             observedAt: observedAt)

proc boundRecord(jobId, key, wwn, serial, model: string,
                 state = jsRunning): JobRecord =
  ## A job whose durable record carries every identity a checkpoint has to
  ## conserve. The service publishes these identities before a worker is
  ## submitted, so a checkpoint of this job is bindable to all of them.
  result = newRecord(jobId, key, wwn, serial, model, state)
  result.attempt = 1
  result.authorityPath = "/etc/ironkeeper/maintenance.json"
  result.authorityDigest = AuthorityDigest
  result.workerUnit = WorkerUnit
  result.workerInvocationId = InvocationId
  result.workerBootId = BootId
  result.pinnedExecutable = "/var/lib/ironkeeper/executables/" &
    ExecutableDigest & "/ironkeeper"
  result.pinnedExecutableDigest = ExecutableDigest

proc publishSubmissionFor(directory: string, record: JobRecord): bool =
  ## The durable submission intent the service publishes before it submits a
  ## worker. Its manifest digest is the identity the checkpoint is bound to.
  let submitted = publishSubmissionOnce(pathsOf(directory, record.jobId).root,
    SubmissionRecord(jobId: record.jobId, requestIdentity: "request-one",
                     request: normalizedRequest(record.operation,
                       record.deviceKey, record.registration, record.profile,
                       "operator", record.authorityPath, record.authorityDigest,
                       "false"),
                     operation: record.operation, profile: record.profile,
                     deviceKey: record.deviceKey,
                     registration: record.registration,
                     operatorIdentity: "operator",
                     manifestPath: pathsOf(directory, record.jobId).manifest,
                     manifestDigest: ManifestDigest,
                     authorityDocument: record.authorityPath,
                     authorityDigest: record.authorityDigest,
                     unit: record.workerUnit,
                     pinnedExecutableDigest: record.pinnedExecutableDigest,
                     state: ssPending, invocationId: record.workerInvocationId,
                     bootId: record.workerBootId,
                     createdAt: "2026-01-01T00:00:00Z",
                     updatedAt: "2026-01-01T00:00:00Z"))
  submitted.ok

proc boundCheckpoint(directory: string, record: JobRecord, sequence: int,
                     covered, capacity: string,
                     observedAt = "2026-01-01T00:01:30Z"): Checkpoint =
  ## One checkpoint of a **bound** job: every identity the record and the
  ## submission state is restated, as the production worker restates it.
  result = checkpointFor(record.jobId, sequence, covered, capacity, observedAt)
  result.deviceKey = record.deviceKey
  result.registration = record.registration
  result.deviceBootId = BootId
  result.manifest = pathsOf(directory, record.jobId).manifest
  result.manifestDigest = ManifestDigest
  result.authorityDocument = "/etc/ironkeeper/maintenance.json"
  result.authorityDigest = AuthorityDigest
  result.workerBootId = BootId
  result.unit = WorkerUnit
  result.invocationId = InvocationId
  result.executableDigest = ExecutableDigest

proc stateOf(directory: string, devices: seq[DeviceObservation],
             jobs: seq[JobRecord]): ServiceState =
  ## A service state over a synthetic inventory and registry.
  ServiceState(config: ServiceConfig(stateDirectory: directory),
               inventory: InventorySnapshot(observedAt: "2026-01-01T00:01:00Z",
                                            devices: devices, complete: true),
               jobs: jobs)

proc textOf(node: JsonNode, path: varargs[string]): string =
  ## The string at a path of a document, or the empty string when the path
  ## is absent, so that a missing member is reported as a failed check
  ## rather than as a crash.
  var current = node
  for key in path:
    if current.kind != JObject or not current.hasKey(key):
      return ""
    current = current[key]
  if current.kind == JString:
    current.getStr
  else:
    ""

proc witnessBasisPoints(t: TestSuite) =
  ## The percentage is exact basis points of two counts of one observation.
  let half = basisPoints(512'u64, 1024'u64)
  t.check("half of a capacity has a percentage", half.ok)
  t.checkEq("half is 5000 basis points", half.basisPoints, 5000)
  t.checkEq("a third truncates to 3333 basis points",
            basisPoints(1'u64, 3'u64).basisPoints, 3333)
  t.checkEq("a full read is 10000 basis points",
            basisPoints(1024'u64, 1024'u64).basisPoints, 10000)
  t.checkEq("a zero read is zero basis points, not an absence",
            basisPoints(0'u64, 1024'u64).basisPoints, 0)
  t.check("a zero capacity has no percentage",
          not basisPoints(0'u64, 0'u64).ok)
  t.check("a read above the capacity is refused",
          not basisPoints(2048'u64, 1024'u64).ok)
  t.check("a capacity beyond the exact bound is refused",
          not basisPoints(1'u64, high(uint64)).ok)
  # An independent expression of the definition, exact at this magnitude:
  # 1.7e12 * 1e4 is well inside the 64-bit range.
  let read = 1_700_000_000_000'u64
  let capacity = 4_000_787_030_016'u64
  t.checkEq("a four-terabyte conversion agrees with exact division",
            basisPoints(read, capacity).basisPoints,
            int(read * 10_000'u64 div capacity))
  let derived = basisPointsFromText("1000000000000", Capacity)
  t.check("two exact counts yield a percentage", derived.ok)
  t.checkEq("one terabyte of four is 2499 basis points",
            derived.basisPoints, 2499)
  t.check("the rounded published figure is not the derived figure",
          derived.basisPoints != 3300)
  for text in ["", "-1", "1.5", "12 MiB", " 1", "1e6", "+1"]:
    t.check("'" & text & "' is not an exact byte count",
            not parseExactBytes(text).ok)
  t.checkEq("a canonical count is read", int(parseExactBytes("00042").value), 42)
  t.check("an overflowing count is refused",
          not parseExactBytes("18446744073709551616").ok)
  t.checkEq("the percentage text is truncated, not rounded",
            percentText(2499), "24.99%")
  t.checkEq("a whole percentage is rendered with its hundredths",
            percentText(10000), "100.00%")

  const Durations = [(0, "0s"), (59, "59s"), (60, "1m"), (61, "1m 01s"),
                     (130, "2m 10s"), (3599, "59m 59s"), (3600, "1h 00m"),
                     (3661, "1h 01m 01s"), (90061, "1d 01h")]
  for (seconds, text) in Durations:
    t.checkEq($seconds & " seconds render as a duration",
              humanDuration(seconds), text)
  t.checkEq("a negative duration is not a duration", humanDuration(-1), "")

proc witnessAssociation(t: TestSuite) =
  ## A stable identity decides; a kernel position never does.
  let recorded = DeviceIdentity(key: "8:16", kernelName: "sdb",
                                wwn: "0x5000", serial: "SN1",
                                registration: "41")
  let renamed = DeviceIdentity(key: "8:32", kernelName: "sdc",
                               wwn: "0x5000", serial: "SN1",
                               registration: "41")
  let confirmedLink = associate(recorded, renamed)
  t.check("the same world-wide name confirms a renamed disk",
          confirmedLink.confirmed)
  t.checkEq("a confirmed association names its basis", confirmedLink.basis,
            "wwn")

  let replaced = DeviceIdentity(key: "8:16", kernelName: "sdb",
                                wwn: "0x6000", serial: "SN2",
                                registration: "77")
  let conflict = associate(recorded, replaced)
  t.check("a replacement at the same kernel number is not confirmed",
          not conflict.confirmed)
  t.checkEq("the replacement is reported as a conflict",
            stateName(conflict.state), "identity_conflict")
  t.checkContains("the conflict names the disk that took the number",
                  conflict.reason, "different disk")

  let anonymous = associate(DeviceIdentity(key: "8:16", kernelName: "sdb"),
                            DeviceIdentity(key: "8:16", kernelName: "sdb"))
  t.check("a matching kernel number alone never confirms an association",
          not anonymous.confirmed)
  t.checkEq("an incomparable identity is reported as unavailable",
            stateName(anonymous.state), "identity_unavailable")

  let viaSerial = associate(DeviceIdentity(key: "8:16", serial: "SN1"),
                            DeviceIdentity(key: "8:48", kernelName: "sdd",
                                           serial: "SN1"))
  t.check("the unit serial confirms a disk with no world-wide name",
          viaSerial.confirmed)
  t.checkEq("a serial association names its basis", viaSerial.basis, "serial")

  let again = associate(recorded, DeviceIdentity(key: "8:16", wwn: "0x5000",
                                                 serial: "SN1",
                                                 registration: "99"))
  t.check("a re-registration of the same disk still confirms", again.confirmed)
  t.check("the re-registration is reported beside the association",
          again.registrationNote.len > 0)

  let absent = associate(recorded, DeviceIdentity(key: "9:0", wwn: "0x7000",
                                                  serial: "SN3"))
  t.checkEq("an absent disk is reported as not observed",
            stateName(absent.state), "not_observed")


proc witnessView(t: TestSuite) =
  ## The job view and the device document publish one observation.
  let directory = uniqueTempDir("irk-dashboard-operation")
  defer: removeDir(directory)
  let record = newRecord(JobOne, "8:16", "0x5000", "SN1", "ST4000NM0023")
  doAssert publishRecord(directory, record)
  doAssert publishProgress(directory, record.jobId,
                           progressDocument("1000000000000"))
  let published = publishTerminalOnce(directory, record.jobId,
                                      receiptDocument())
  doAssert published.ok, published.reason
  let device = observation("8:16", "sdb", "0x5000", "SN1", "ST4000NM0023",
                           vendor = "SEAGATE", registration = "41")
  let state = stateOf(directory, @[device], @[record])
  let view = jobView(state, record)
  let progress = view["progress"]
  t.checkEq("the percentage is the exact basis points of the byte counts",
            progress["percent_basis_points"].getInt, 2499)
  t.check("the percentage is not the worker's rounded whole percent",
          progress["percent_basis_points"].getInt != 3300)
  t.check("the percentage is marked available",
          progress["percent_available"].getBool)
  t.checkEq("the percentage names its basis",
            progress["percent_source"].getStr, "bytes_read/capacity_bytes")
  t.checkEq("the elapsed duration is human readable",
            progress["elapsed_human"].getStr, "1m 05s")
  t.checkEq("the remaining duration is human readable",
            progress["remaining_human"].getStr, "2m 10s")
  t.check("the remaining duration is marked available",
          progress["remaining_available"].getBool)
  t.checkEq("the heading is the kernel name, vendor and model",
            view["device"]["heading"].getStr,
            "sdb \xc2\xb7 SEAGATE \xc2\xb7 ST4000NM0023")
  t.checkEq("the operation is associated by its stable identity",
            view["device"]["observed"]["association"].getStr,
            "identity_confirmed")
  t.check("the association reports the disk as present",
          view["device"]["observed"]["present"].getBool)
  t.checkEq("the admission decision is the observed one",
            view["telemetry"]["admission"]["decision"].getStr, "granted")
  t.checkEq("the live temperature is absent, not zero",
            view["telemetry"]["thermal"]["celsius"].getStr, "")
  t.check("the thermal observations of the receipt are exposed",
          view["telemetry"]["thermal"]["terminal"]["observations"].len == 2)
  t.checkEq("the read-error count is absent, not zero",
            view["telemetry"]["read_errors"]["count"].getStr, "")
  t.check("the absence of a read-error count states why",
          view["telemetry"]["read_errors"]["reason"].getStr.len > 0)

  let devices = devicesDocument(state)["devices"]
  t.checkEq("the inventory publishes one card", devices.len, 1)
  let card = devices[0]
  t.checkEq("the card names the running operation", card["job_id"].getStr,
            JobOne)
  t.checkEq("the card and the operation publish one progress object",
            card["job"]["progress"].pretty, progress.pretty)
  t.checkEq("the card states the validated association",
            card["operation_association"]["state"].getStr,
            "identity_confirmed")
  t.checkEq("the card carries the operation", card["operation"].getStr,
            "surface_read")

  let bareDirectory = uniqueTempDir("irk-dashboard-operation-bare")
  defer: removeDir(bareDirectory)
  let bareRecord = newRecord(JobTwo, "8:32", "0x5001", "SN9", "OTHER")
  doAssert publishRecord(bareDirectory, bareRecord)
  let bare = jobView(stateOf(bareDirectory, @[], @[bareRecord]), bareRecord)
  t.check("an unpublished progress is reported as absent",
          not bare["progress_published"].getBool)
  t.checkEq("an unpublished admission decision is absent",
            bare["telemetry"]["admission"]["decision"].getStr, "")
  t.check("an unpublished admission states why",
          bare["telemetry"]["admission"]["reason"].getStr.len > 0)
  t.check("an unobserved device is not associated",
          not bare["device"]["observed"]["present"].getBool)

proc witnessReplacement(t: TestSuite) =
  ## A historical operation is never moved to the replacement disk.
  let directory = uniqueTempDir("irk-dashboard-replacement")
  defer: removeDir(directory)
  let historical = newRecord(JobOne, "8:16", "0xOLD", "SNOLD", "OLD MODEL",
                             jsCompleted)
  doAssert publishRecord(directory, historical)
  let replacement = observation("8:16", "sdb", "0xNEW", "SNNEW", "NEW MODEL",
                                vendor = "OTHER", registration = "77")
  let state = stateOf(directory, @[replacement], @[historical])
  let view = jobView(state, historical)
  t.checkEq("a historical operation is not moved to the replacement disk",
            view["device"]["observed"]["association"].getStr,
            "identity_conflict")
  t.check("the historical operation is not attributed to the card",
          not view["device"]["observed"]["present"].getBool)
  t.checkContains("the conflict names the replacement",
                  view["device"]["observed"]["reason"].getStr,
                  "different disk")
  let card = devicesDocument(state)["devices"][0]
  t.checkEq("no operation is attributed to the replacement",
            card["job_id"].getStr, "")

  let renameDirectory = uniqueTempDir("irk-dashboard-rename")
  defer: removeDir(renameDirectory)
  let moving = newRecord(JobTwo, "8:16", "0xSAME", "SN1", "ST4000NM0023")
  doAssert publishRecord(renameDirectory, moving)
  let renamed = observation("8:64", "sdz", "0xSAME", "SN1",
                            "ST4000NM0023", vendor = "SEAGATE")
  let renamedCard = devicesDocument(
    stateOf(renameDirectory, @[renamed], @[moving]))["devices"][0]
  t.checkEq("a renamed disk keeps its operation",
            renamedCard["job_id"].getStr, JobTwo)

  let anonymousDirectory = uniqueTempDir("irk-dashboard-unavailable")
  defer: removeDir(anonymousDirectory)
  let anonymous = newRecord(JobTwo, "8:16", "", "", "")
  doAssert publishRecord(anonymousDirectory, anonymous)
  let anonymousCard = devicesDocument(stateOf(anonymousDirectory,
    @[observation("8:16", "sdb", "", "", "")], @[anonymous]))["devices"][0]
  t.checkEq("an incomparable operation is not attributed",
            anonymousCard["job_id"].getStr, "")
  t.checkEq("the card reports the unattributed position",
            textOf(anonymousCard, "operation_unattributed", "association"),
            "identity_unavailable")

proc witnessDocument(t: TestSuite) =
  ## The served document keeps its shape, its policy and its navigation.
  let doc = DashboardHtml
  t.checkContains("the content security policy is unchanged", doc,
    "default-src 'none'; style-src 'unsafe-inline'; " &
    "script-src 'unsafe-inline'; connect-src 'self'")
  let activeAt = doc.find("<h2>Active operations</h2>")
  let devicesAt = doc.find("<h2>Detected media</h2>")
  let historyAt = doc.find("<h2>Historical operations</h2>")
  t.check("active operations are above the inventory",
          activeAt >= 0 and devicesAt > activeAt)
  t.check("historical operations follow the inventory",
          historyAt > devicesAt)
  t.checkContains("historical operations are collapsed by default", doc,
                  "<details id=\"history\">")
  t.checkContains("the operation heading is the device identity", doc,
    "left.appendChild(el(\"div\",\"title\",known(heading)?heading:")
  t.checkContains("a disk card embeds its operation's progress", doc,
                  "appendProgress(card,progressFor(job),job.state)")
  t.checkContains("a disk card links to its operation", doc,
                  "focusOperation(d.job_id)")
  t.checkContains("an operation links to its disk card", doc,
                  "focusDevice(o.key)")
  t.checkContains("the cards share one progress derivation", doc,
    "fill.style.width=(p.percent_available===true&&known(" &
    "p.percent_basis_points)?")
  t.checkContains("elapsed is rendered as a published duration", doc,
                  "known(p.elapsed_human)")
  t.checkContains("the remaining time is rendered as a duration", doc,
                  "known(p.remaining_human)")
  t.checkNotContains("no whole-second formatting remains", doc,
                     "elapsed_seconds+\" s\"")
  t.checkContains("the replacement is reported truthfully", doc,
                  "Operations recorded against another disk at this number")
  t.checkNotContains("the dashboard has no write request", doc, "POST")

proc witnessSnapshotIdentity(t: TestSuite) =
  ## Two independent derivations do not establish snapshot equality; the
  ## published identity does, and one index feeds both cards.
  let directory = uniqueTempDir("irk-dashboard-snapshot")
  defer: removeDir(directory)
  let record = newRecord(JobOne, "8:16", "0x5000", "SN1", "ST4000NM0023")
  doAssert publishRecord(directory, record)
  doAssert publishProgress(directory, record.jobId,
                           progressDocument("1000000000000"))
  let device = observation("8:16", "sdb", "0x5000", "SN1", "ST4000NM0023",
                           vendor = "SEAGATE", registration = "41")
  let state = stateOf(directory, @[device], @[record])
  let before = jobView(state, record)["progress"]
  let firstId = before["snapshot_id"].getStr
  t.check("a published observation has a snapshot identity", firstId.len > 0)
  # The worker replaces the snapshot between the two observations.
  var updated = progressDocument("2000000000000")
  updated["published_at"] = %"2026-01-01T00:02:05Z"
  doAssert publishProgress(directory, record.jobId, updated)
  let after = jobView(state, record)["progress"]
  let secondId = after["snapshot_id"].getStr
  t.check("a progress update between observations changes the identity",
          secondId != firstId)
  t.check("the second identity names the new byte count",
          secondId.contains("2000000000000"))
  t.checkEq("the earlier observation is 2499 basis points",
            before["percent_basis_points"].getInt, 2499)
  t.checkEq("the later observation is 4999 basis points",
            after["percent_basis_points"].getInt, 4999)
  let card = devicesDocument(state)["devices"][0]
  t.check("the card embeds the identity of the observation it presents",
          card["job"]["progress"]["snapshot_id"].getStr.len > 0)
  let doc = DashboardHtml
  t.checkContains("every surface is fetched in one refresh", doc,
    "Promise.all([fetchJson(\"/api/v1/status\"),fetchJson(\"/api/v1/devices\"),")
  t.checkContains("one complete presentation per job is indexed", doc,
    "jobPresentations[key]=newestPresentation(jobPresentations[key],j)")
  t.checkContains("two observations are ordered by their own identity", doc,
    "return sa<sb?b:a")
  t.checkContains("the disk card renders the indexed observation", doc,
    "appendProgress(card,progressFor(job),job.state)")
  t.checkContains("the operation card renders the same observation", doc,
    "appendProgress(card,progressFor(j),j.state)")
  t.checkNotContains("the operation card no longer renders raw progress", doc,
    "appendProgress(card,j.progress||{},j.state)")

proc witnessOperationIdentity(t: TestSuite) =
  ## The operation card carries the whole identity, headed by the name.
  let directory = uniqueTempDir("irk-dashboard-identity")
  defer: removeDir(directory)
  let record = newRecord(JobOne, "8:16", "0x5000", "SN1", "ST4000NM0023")
  doAssert publishRecord(directory, record)
  let device = observation("8:16", "sdb", "0x5000", "SN1", "ST4000NM0023",
                           vendor = "SEAGATE", registration = "41")
  let view = jobView(stateOf(directory, @[device], @[record]), record)
  let observed = view["device"]["observed"]
  t.checkEq("the operation publishes the world-wide name", observed["wwn"].getStr,
            "0x5000")
  t.checkEq("the operation publishes the serial", observed["serial"].getStr, "SN1")
  t.checkEq("the operation publishes the protocol", observed["protocol"].getStr,
            "sas")
  t.checkEq("the operation publishes the capacity",
            observed["capacity_bytes"].getStr, Capacity)
  t.checkEq("the operation publishes the kernel number", observed["key"].getStr,
            "8:16")
  t.checkEq("the operation publishes the registration",
            observed["registration"].getStr, "41")
  t.checkEq("the primary heading stays the kernel name, vendor and model",
            view["device"]["heading"].getStr,
            "sdb \xc2\xb7 SEAGATE \xc2\xb7 ST4000NM0023")
  let doc = DashboardHtml
  t.checkContains("the operation card renders the identity", doc,
                  "appendOperationIdentity(card,j)")
  for label in ["wwn", "serial", "protocol", "device number", "registration"]:
    t.checkContains("the operation card renders the " & label & " row", doc,
                    "value(parent,\"" & label & "\",")
  t.checkContains("the operation card renders the capacity row", doc,
                  "value(parent,\"capacity\",bytes(id.capacity_bytes),missing)")
  let bareDirectory = uniqueTempDir("irk-dashboard-identity-bare")
  defer: removeDir(bareDirectory)
  let bareRecord = newRecord(JobTwo, "8:32", "0x5001", "SN9", "OTHER")
  doAssert publishRecord(bareDirectory, bareRecord)
  let bare = jobView(stateOf(bareDirectory, @[], @[bareRecord]), bareRecord)
  t.checkEq("the record's own world-wide name stays available",
            bare["device"]["wwn"].getStr, "0x5001")
  t.checkEq("the record's own registration stays available",
            bare["device"]["registration"].getStr, "41")
  t.check("the card says that no device was attributed to the operation",
          doc.contains("these identity values are what the job record stated " &
                       "at acceptance"))

proc witnessAssociationUniqueness(t: TestSuite) =
  ## A duplicated stable identity attributes nothing to either card.
  let directory = uniqueTempDir("irk-dashboard-ambiguous")
  defer: removeDir(directory)
  let record = newRecord(JobOne, "8:16", "0x5000", "SN1", "ST4000NM0023")
  doAssert publishRecord(directory, record)
  let first = observation("8:16", "sdb", "0x5000", "SN1", "ST4000NM0023",
                          registration = "41")
  let second = observation("8:32", "sdc", "0x5000", "SN1", "ST4000NM0023",
                           registration = "42")
  let resolved = resolveAssociation(
    DeviceIdentity(key: "8:16", wwn: "0x5000", serial: "SN1"),
    @[DeviceIdentity(key: "8:16", wwn: "0x5000", serial: "SN1"),
      DeviceIdentity(key: "8:32", wwn: "0x5000", serial: "SN1")])
  t.check("a duplicated world-wide name is not a unique association",
          not resolved.unique)
  t.checkEq("the ambiguity is named", stateName(resolved.association.state),
            "identity_ambiguous")
  t.checkEq("both matching devices are named", resolved.matchIndices.len, 2)
  t.checkContains("the ambiguity names the duplicated identity",
                  resolved.association.reason, "0x5000")
  let cards = devicesDocument(stateOf(directory, @[first, second],
                                      @[record]))["devices"]
  t.checkEq("the inventory publishes both cards", cards.len, 2)
  t.checkEq("the first card is given no ambiguous operation",
            cards[0]["job_id"].getStr, "")
  t.checkEq("the second card is given no ambiguous operation either",
            cards[1]["job_id"].getStr, "")
  t.checkEq("the first card reports the ambiguity",
            textOf(cards[0], "operation_unattributed", "association"),
            "identity_ambiguous")
  t.checkEq("the second card reports the ambiguity",
            textOf(cards[1], "operation_unattributed", "association"),
            "identity_ambiguous")
  let contradictory = associate(
    DeviceIdentity(key: "8:16", wwn: "0x5000", serial: "SN1"),
    DeviceIdentity(key: "8:64", wwn: "0x5000", serial: "SN2"))
  t.check("a matching world-wide name beside differing serials is not confirmed",
          not contradictory.confirmed)
  t.checkEq("contradictory evidence is a conflict",
            stateName(contradictory.state), "identity_conflict")
  t.checkContains("the contradiction is stated", contradictory.reason,
                  "contradicts itself")
  let serialOnly = resolveAssociation(
    DeviceIdentity(key: "", serial: "SN1"),
    @[DeviceIdentity(key: "8:16", serial: "SN1"),
      DeviceIdentity(key: "8:32", serial: "SN1")])
  t.check("a duplicated serial is not a unique association", not serialOnly.unique)
  t.checkEq("the duplicated serial is ambiguous",
            stateName(serialOnly.association.state), "identity_ambiguous")
  let single = devicesDocument(stateOf(directory, @[first],
                                       @[record]))["devices"][0]
  t.checkEq("a single match is still attributed", single["job_id"].getStr, JobOne)

proc witnessCapacityConsistency(t: TestSuite) =
  ## A changed capacity for the same stable identity is surfaced as a
  ## consistency note beside a confirmed association, never silently ignored and
  ## never used to deny a stable-identity match. This is the "changed capacity"
  ## case of the device-evidence association matrix.
  let recorded = DeviceIdentity(key: "8:16", wwn: "0x5000", serial: "SN1",
                                registration: "41",
                                capacityBytes: "4000787030016")
  let resized = DeviceIdentity(key: "8:16", wwn: "0x5000", serial: "SN1",
                               registration: "41",
                               capacityBytes: "8001574060032")
  let changed = associate(recorded, resized)
  t.check("W1 a changed capacity keeps the stable identity confirmed",
          changed.confirmed)
  t.check("W1 the capacity change is surfaced beside the association",
          changed.capacityNote.len > 0)
  t.checkContains("W1 the capacity note states the recorded capacity",
                  changed.capacityNote, "4000787030016")
  t.checkContains("W1 the capacity note states the observed capacity",
                  changed.capacityNote, "8001574060032")
  # A unique match with a changed capacity is still unique, and the note travels
  # with the resolved association.
  let resolved = resolveAssociation(recorded, @[resized])
  t.check("W1 a changed capacity does not break a unique attribution",
          resolved.unique)
  t.check("W1 the resolved association carries the capacity note",
          resolved.association.capacityNote.len > 0)
  # An unchanged capacity states no note.
  let same = associate(recorded, DeviceIdentity(key: "8:32", wwn: "0x5000",
                                                serial: "SN1", registration: "41",
                                                capacityBytes: "4000787030016"))
  t.check("W1 an unchanged capacity states no note", same.capacityNote.len == 0)
  # An unstated capacity is not a differing one.
  let unstated = associate(recorded, DeviceIdentity(key: "8:16", wwn: "0x5000",
                                                    serial: "SN1"))
  t.check("W1 an unstated capacity states no note",
          unstated.capacityNote.len == 0)

proc witnessTerminalPresentation(t: TestSuite) =
  ## A finished operation is presented from its validated receipt.
  let directory = uniqueTempDir("irk-dashboard-terminal")
  defer: removeDir(directory)
  let record = newRecord(JobOne, "8:16", "0x5000", "SN1", "ST4000NM0023",
                         jsCompleted)
  doAssert publishRecord(directory, record)
  doAssert publishProgress(directory, record.jobId,
                           progressDocument("1000000000000"))
  let published = publishTerminalOnce(directory, record.jobId,
                                      receiptWithCoverage(4000787030016, 10000))
  doAssert published.ok, published.reason
  let view = jobView(stateOf(directory, @[], @[record]), record)
  let coverage = view["terminal"]["validated_coverage"]
  t.check("the terminal coverage is validated",
          coverage["percent_available"].getBool)
  t.checkEq("the terminal coverage is one hundred percent",
            coverage["percent_basis_points"].getInt, 10000)
  t.checkEq("the terminal coverage names its own source",
            coverage["percent_source"].getStr,
            "terminal_receipt.coverage.bytes_read/coverage.capacity_bytes")
  t.checkEq("the terminal execution is the classified disposition",
            view["terminal"]["execution"]["disposition"].getStr, "completed")
  t.checkEq("the media verdict stays separate from the execution",
            view["terminal"]["execution"]["media_verdict"].getStr,
            "SURFACE_ATTESTED")
  t.checkEq("the stale periodic progress is still published for comparison",
            view["progress"]["percent_basis_points"].getInt, 2499)
  let doc = DashboardHtml
  t.checkContains("a finished operation is presented from its receipt", doc,
    "if(terminalState(j.state)){return terminalCoverage(j)||")
  t.checkContains("the execution disposition prefers the receipt", doc,
    "if(t&&t.published===true&&t.execution&&known(t.execution.disposition)){")
  t.checkContains("the media verdict has its own row", doc,
                  "value(card,\"media verdict\",")
  let contradictingDirectory = uniqueTempDir("irk-dashboard-terminal-quoted")
  defer: removeDir(contradictingDirectory)
  let contradicting = newRecord(JobTwo, "8:32", "0x5001", "SN9", "OTHER",
                                jsCompleted)
  doAssert publishRecord(contradictingDirectory, contradicting)
  let quoted = publishTerminalOnce(contradictingDirectory, contradicting.jobId,
                                   receiptWithCoverage(1000000000000, 9999))
  doAssert quoted.ok, quoted.reason
  let contradicted = jobView(
    stateOf(contradictingDirectory, @[], @[contradicting]),
    contradicting)["terminal"]["validated_coverage"]
  t.check("a receipt whose basis points disagree with its byte counts has no " &
          "percentage", not contradicted["percent_available"].getBool)
  t.checkContains("the disagreement is stated",
                  textOf(contradicted, "percent_reason"), "contradicts itself")

proc witnessMissingTelemetry(t: TestSuite) =
  ## A measured zero is a value; an unavailable one carries its reason.
  let directory = uniqueTempDir("irk-dashboard-telemetry")
  defer: removeDir(directory)
  let record = newRecord(JobOne, "8:16", "0x5000", "SN1", "ST4000NM0023")
  doAssert publishRecord(directory, record)
  var measured = progressDocument("1000000000000")
  measured["read_errors"] = %"0"
  measured["temperature_celsius"] = %"41"
  doAssert publishProgress(directory, record.jobId, measured)
  let view = jobView(stateOf(directory, @[], @[record]), record)
  t.checkEq("a measured zero read-error count is published as zero",
            view["telemetry"]["read_errors"]["count"].getStr, "0")
  t.checkEq("a measured zero states no reason for absence",
            view["telemetry"]["read_errors"]["reason"].getStr, "")
  t.checkEq("an observed temperature is published",
            view["telemetry"]["thermal"]["celsius"].getStr, "41")
  t.checkEq("an observed temperature states no reason for absence",
            view["telemetry"]["thermal"]["reason"].getStr, "")
  let bareDirectory = uniqueTempDir("irk-dashboard-telemetry-bare")
  defer: removeDir(bareDirectory)
  let bareRecord = newRecord(JobTwo, "8:32", "0x5001", "SN9", "OTHER")
  doAssert publishRecord(bareDirectory, bareRecord)
  let bare = jobView(stateOf(bareDirectory, @[], @[bareRecord]), bareRecord)
  t.check("an unpublished read-error count states no count",
          bare["telemetry"]["read_errors"]["count"].getStr == "")
  t.check("an unpublished read-error count states its reason",
          bare["telemetry"]["read_errors"]["reason"].getStr.len > 0)
  t.check("an unpublished temperature states its reason",
          bare["telemetry"]["thermal"]["reason"].getStr.len > 0)
  let doc = DashboardHtml
  t.checkContains("an unavailable value renders its published reason", doc,
    "if(!known(v)&&known(reason)){parent.appendChild(el(\"div\",\"note\",reason))}")
  t.checkContains("the telemetry rows pass their published reasons", doc,
    "value(parent,\"read errors\",known(readErrors.count)?readErrors.count:null,")

proc witnessDurableCoverage(t: TestSuite) =
  ## A readable checkpoint is its own observation, its durability is claimed
  ## only as far as the receipt establishes it, and it is presented only when
  ## the **existing** identity contract binds it to this job.
  let directory = uniqueTempDir("irk-dashboard-checkpoint")
  defer: removeDir(directory)
  let record = boundRecord(JobOne, "8:16", "0x5000", "SN1", "ST4000NM0023")
  doAssert publishRecord(directory, record)
  doAssert publishSubmissionFor(directory, record)
  doAssert publishProgress(directory, record.jobId,
                           progressDocument("2000000000000"))
  let written = publishCheckpoint(pathsOf(directory, record.jobId).checkpoint,
                                  boundCheckpoint(directory, record, 7,
                                                  "1000000000000", Capacity))
  doAssert written.ok, written.reason
  let view = jobView(stateOf(directory, @[], @[record]), record)
  let checkpoint = view["checkpoint"]
  t.check("a readable checkpoint is published", checkpoint["available"].getBool)
  t.checkEq("the checkpoint sequence is published", checkpoint["sequence"].getInt, 7)
  t.checkEq("the checkpoint coverage is published",
            checkpoint["covered_bytes"].getStr, "1000000000000")
  t.checkEq("the checkpoint capacity is published",
            checkpoint["capacity_bytes"].getStr, Capacity)
  t.checkEq("the checkpoint percentage is its own",
            checkpoint["coverage_basis_points"].getInt, 2499)
  t.checkEq("the checkpoint observation instant is published",
            checkpoint["observed_at"].getStr, "2026-01-01T00:01:30Z")
  t.checkEq("the checkpoint states where its coverage came from",
            checkpoint["coverage_source"].getStr, "last_observed_progress")
  t.checkEq("a file that exists is not acknowledged durable",
            checkpoint["durability"]["status"].getStr, "unverified")
  t.check("the unverified durability states why",
          checkpoint["durability"]["reason"].getStr.len > 0)
  t.checkEq("the reader progress stays a separate observation",
            view["progress"]["bytes_read"].getStr, "2000000000000")
  let doc = DashboardHtml
  t.checkContains("the durable coverage is rendered separately", doc,
                  "appendCheckpoint(card,j)")
  t.checkContains("a file that merely exists is not claimed durable", doc,
                  "checkpoint durability")
  # ---- the acknowledgement names one publication ---------------------------
  #
  # A periodic checkpoint and the terminal one can cover the same number of
  # bytes. The receipt below acknowledges the **first** publication while the
  # job directory later holds the second, so equal coverage must not confirm
  # it: the acknowledgement is evidence for a publication, not a byte count.
  let acknowledgedDirectory = uniqueTempDir("irk-dashboard-checkpoint-ack")
  defer: removeDir(acknowledgedDirectory)
  let acknowledgedRecord = boundRecord(JobTwo, "8:32", "0x5001", "SN9", "OTHER",
                                       jsCompleted)
  doAssert publishRecord(acknowledgedDirectory, acknowledgedRecord)
  doAssert publishSubmissionFor(acknowledgedDirectory, acknowledgedRecord)
  let acknowledgedPath =
    pathsOf(acknowledgedDirectory, acknowledgedRecord.jobId).checkpoint
  let twin = boundCheckpoint(acknowledgedDirectory, acknowledgedRecord, 9,
                             Capacity, Capacity, "2026-01-01T00:01:20Z")
  doAssert publishCheckpoint(acknowledgedPath, twin).ok
  let receipt = publishTerminalOnce(acknowledgedDirectory,
                                    acknowledgedRecord.jobId,
                                    receiptWithCheckpoint(true, Capacity,
                                      twin.publicationDigest))
  doAssert receipt.ok, receipt.reason
  let acknowledged = jobView(
    stateOf(acknowledgedDirectory, @[], @[acknowledgedRecord]),
    acknowledgedRecord)["checkpoint"]
  t.checkEq("an acknowledged publication of these bytes is acknowledged",
            acknowledged["durability"]["status"].getStr, "acknowledged")
  let replacement = boundCheckpoint(acknowledgedDirectory,
                                    acknowledgedRecord, 10, Capacity,
                                    Capacity, "2026-01-01T00:01:40Z")
  doAssert publishCheckpoint(acknowledgedPath, replacement).ok
  let superseded = jobView(
    stateOf(acknowledgedDirectory, @[], @[acknowledgedRecord]),
    acknowledgedRecord)["checkpoint"]
  t.checkEq("a later publication of equal coverage is not the acknowledged one",
            superseded["durability"]["status"].getStr, "unverified")
  t.checkContains("the superseded acknowledgement says it names another " &
                  "publication", textOf(superseded, "durability", "reason"),
                  "acknowledges the publication")
  # ---- a refuted acknowledgement is not merely an unverified one ----------
  #
  # The authority publishes three distinct states and the distinction is
  # load-bearing: `failed` means the receipt itself says the publication was
  # not durable, `unverified` means nothing establishes it, and `unavailable`
  # means the checkpoint is not this job's. Collapsing `failed` into
  # `unverified` would hide a stated failure behind an absence of evidence, and
  # a witness that only asserted "not acknowledged" would accept any of the
  # three. Each variant below therefore asserts the exact disposition.
  #
  # A malformed identity is also not a coverage question: it fails equality
  # against the on-disk publication, which is a different branch from the
  # equal-coverage substitution above.
  proc durabilityOfReceipt(label: string, receipt: JsonNode): tuple[
      status, reason: string] =
    let directory = uniqueTempDir("irk-dashboard-checkpoint-" & label)
    defer: removeDir(directory)
    let record = boundRecord(JobTwo, "8:32", "0x5001", "SN9", "OTHER",
                             jsCompleted)
    doAssert publishRecord(directory, record)
    doAssert publishSubmissionFor(directory, record)
    let path = pathsOf(directory, record.jobId).checkpoint
    doAssert publishCheckpoint(path, boundCheckpoint(directory, record, 9,
      Capacity, Capacity, "2026-01-01T00:01:20Z")).ok
    let published = publishTerminalOnce(directory, record.jobId, receipt)
    doAssert published.ok, published.reason
    let durability = jobView(stateOf(directory, @[], @[record]),
                             record)["checkpoint"]["durability"]
    (durability["status"].getStr, durability["reason"].getStr)

  # CP05: an identity that is not the published one.
  let malformed = durabilityOfReceipt("cp05",
    receiptWithCheckpoint(true, Capacity, "not-a-digest"))
  t.checkEq("CP05 a malformed publication identity is unverified",
            malformed.status, "unverified")
  t.checkContains("CP05 the refusal names the publication it acknowledged",
                  malformed.reason, "acknowledges the publication")
  # CP05: a truncated identity is not a prefix match.
  t.checkEq("CP05 a truncated publication identity is unverified",
    durabilityOfReceipt("cp05b",
      receiptWithCheckpoint(true, Capacity,
        twin.publicationDigest[0 ..< 32])).status, "unverified")
  # CP05: an acknowledgement that names no publication at all.
  t.checkEq("CP05 an acknowledgement that names no publication is unverified",
    durabilityOfReceipt("cp05c",
      receiptWithCheckpoint(true, Capacity, "")).status, "unverified")
  # CP06: the receipt states the publication was NOT durable.
  let refused = durabilityOfReceipt("cp06",
    receiptWithCheckpoint(false, Capacity, twin.publicationDigest))
  t.checkEq("CP06 a stated refusal of durability is failed, not unverified",
            refused.status, "failed")
  t.check("CP06 the failure states why", refused.reason.len > 0)
  # ---- CP08: the acknowledged identity is the bytes that were published ----
  #
  # The digest a terminal receipt acknowledges must be the digest of the exact
  # bytes on disk, computed over them once. A document regenerated to an equal
  # shape is a different publication with a different identity, so the property
  # is asserted against the file the publisher wrote, not against a
  # re-serialisation of the same fields.
  let cp08Directory = uniqueTempDir("irk-dashboard-checkpoint-cp08")
  defer: removeDir(cp08Directory)
  let cp08Record = boundRecord(JobTwo, "8:32", "0x5001", "SN9", "OTHER",
                               jsCompleted)
  doAssert publishRecord(cp08Directory, cp08Record)
  doAssert publishSubmissionFor(cp08Directory, cp08Record)
  let cp08Path = pathsOf(cp08Directory, cp08Record.jobId).checkpoint
  let cp08 = boundCheckpoint(cp08Directory, cp08Record, 9, Capacity, Capacity,
                             "2026-01-01T00:01:20Z")
  doAssert publishCheckpoint(cp08Path, cp08).ok
  let cp08Bytes = readFile(cp08Path)
  t.checkEq("CP08 the checkpoint bytes are the published bytes",
            cp08.checkpointBytes, cp08Bytes)
  t.check("CP08 the publication bytes are not empty", cp08Bytes.len > 0)
  t.check("CP08 the publication is two-space pretty JSON and one newline",
          cp08Bytes.endsWith("}\n") and cp08Bytes.contains("\n  \""))
  let cp08Read = readCheckpoint(cp08Path)
  t.check("CP08 the published checkpoint is readable", cp08Read.ok)
  t.checkEq("CP08 the reader computes the identity over the bytes it read",
            cp08Read.checkpoint.documentDigest, cp08.publicationDigest)
  t.checkEq("CP08 reading the publication does not change its bytes",
            readFile(cp08Path), cp08Bytes)
  # CP08: the acknowledged publication is accepted end to end for these bytes.
  doAssert publishTerminalOnce(cp08Directory, cp08Record.jobId,
    receiptWithCheckpoint(true, Capacity, cp08.publicationDigest)).ok
  let cp08View = jobView(stateOf(cp08Directory, @[], @[cp08Record]),
                         cp08Record)
  t.checkEq("CP08 the original publication is acknowledged",
    cp08View["checkpoint"]["durability"]["status"].getStr, "acknowledged")
  # ---- a checkpoint of another identity is not this job's coverage ---------
  #
  # Each field below is an identity the service holds durably for the job. A
  # checkpoint that disagrees about one of them covers bytes that are not this
  # job's, so none of its coverage is presented.
  let identityDirectory = uniqueTempDir("irk-dashboard-checkpoint-identity")
  defer: removeDir(identityDirectory)
  let identityRecord = boundRecord(JobThree, "8:16", "0x5000", "SN1",
                                   "ST4000NM0023")
  doAssert publishRecord(identityDirectory, identityRecord)
  doAssert publishSubmissionFor(identityDirectory, identityRecord)
  let identityPath = pathsOf(identityDirectory, identityRecord.jobId).checkpoint
  let base = boundCheckpoint(identityDirectory, identityRecord, 11,
                             Capacity, Capacity)
  var variants: seq[(string, Checkpoint)] = @[]
  var variant: Checkpoint
  variant = base
  variant.deviceKey = "8:144"
  variants.add ("medium", variant)
  variant = base
  variant.registration = "42"
  variants.add ("registration", variant)
  variant = base
  variant.deviceBootId = "another-boot"
  variants.add ("device boot identity", variant)
  variant = base
  variant.authorityDigest =
    "4444444444444444444444444444444444444444444444444444444444444444"
  variants.add ("authority digest", variant)
  variant = base
  variant.manifestDigest =
    "5555555555555555555555555555555555555555555555555555555555555555"
  variants.add ("baseline digest", variant)
  variant = base
  variant.invocationId = ""
  variants.add ("worker invocation", variant)
  variant = base
  variant.executableDigest =
    "6666666666666666666666666666666666666666666666666666666666666666"
  variants.add ("pinned executable digest", variant)
  for (label, altered) in variants:
    doAssert publishCheckpoint(identityPath, altered).ok
    let refused = jobView(stateOf(identityDirectory, @[], @[identityRecord]),
                          identityRecord)["checkpoint"]
    t.check("a checkpoint that disagrees about the " & label &
            " is not presented as coverage",
            not refused["available"].getBool)
    t.checkContains("the refusal names the " & label,
                    textOf(refused, "reason"), label)

proc witnessRefreshConsistency(t: TestSuite) =
  ## One refresh, one generation, one complete presentation per job.
  ##
  ## The served document is the artefact under test: the browser refreshes from
  ## it. The witnesses below pin the mechanism that keeps an older answer from
  ## overwriting a newer observation and keeps a disk card and its operation
  ## card from combining two fetched documents.
  let doc = DashboardHtml
  t.checkContains("a refresh in flight excludes a second one", doc,
                  "if(refreshing){return}")
  t.checkContains("a response of an older generation is not applied", doc,
                  "if(generation!==refreshGeneration){return}")
  t.checkContains("a stalled refresh is abandoned instead of blocking", doc,
                  "refreshGeneration++")
  t.checkContains("the refresh is driven by one timer", doc,
                  "refresh();setInterval(refresh,3000);")
  t.check("the old timer entry point is gone", doc.find("setInterval(tick") < 0)
  t.check("the progress-only index is gone", doc.find("indexSnapshots") < 0)
  t.checkContains("the presentation index is built from whole views", doc,
                  "jobPresentations[key]=newestPresentation(jobPresentations[key],j)")
  t.checkContains("a view that carries a terminal receipt wins the job", doc,
                  "if(ta!==tb){return ta?a:b}")
  t.checkContains("the disk card renders the indexed presentation", doc,
                  "var job=presentationFor(d.job_id)||d.job||{};")
  t.checkContains("the operation card renders the indexed presentation", doc,
                  "listed.forEach(function(j){jobs.push(presentationFor(j.job_id)||j)});")
  t.checkContains("coverage and execution read the same presentation", doc,
                  "var j=presentationFor(view&&view.job_id)||view;")

proc witnessDeviceEvidence(t: TestSuite) =
  ## Persistent device evidence: a newer refused attempt that **published a
  ## durable refusal receipt** neither erases nor conceals an older established
  ## observation, and the fleet counts are derived from that same evidence
  ## rather than asserted as constants.
  ##
  ## The two receipts are deliberately different in the way that matters: the
  ## established one carries the coverage a real surface read publishes, and
  ## the refusal one carries no measured byte. Receipt publication alone is
  ## therefore not what the projection counts - the measurement is.
  let directory = uniqueTempDir("irk-dashboard-evidence")
  defer: removeDir(directory)
  let established = newRecord(JobOne, "8:16", "0x5000", "SN1", "ST4000NM0023",
                              jsCompleted)
  doAssert publishRecord(directory, established)
  let incomplete = publishTerminalOnce(directory, established.jobId,
    %*{"schema_version": 1, "verdict": "INCOMPLETE", "stage": "TERMINAL",
       "authority": {"admission_decision": "granted"},
       "coverage": {"capacity_bytes": 4000787030016,
                    "bytes_read": 4000787030016,
                    "bytes_requested": 4000787030016, "complete": true,
                    "coverage_basis_points": 10000, "transfers": 10,
                    "direct_io": true}})
  doAssert incomplete.ok, incomplete.reason
  # A newer attempt of the same operation that **actually publishes** a durable
  # refusal receipt. It read no byte, so it must appear as the latest attempt
  # and as the latest published receipt, and must establish nothing.
  let refused = newRecord(JobTwo, "8:16", "0x5000", "SN1", "ST4000NM0023",
                          jsRefused)
  doAssert publishRecord(directory, refused)
  let refusal = publishTerminalOnce(directory, refused.jobId,
    %*{"schema_version": 1, "verdict": "REFUSED", "stage": "TERMINAL",
       "authority": {"admission_decision": "denied"}})
  doAssert refusal.ok, refusal.reason
  let scanned = observation("8:16", "sdb", "0x5000", "SN1", "ST4000NM0023",
                            vendor = "SEAGATE", registration = "41")
  let untouched = observation("8:32", "sdc", "0x5001", "SN9", "OTHER",
                              vendor = "OTHER", registration = "77")
  let document = devicesDocument(
    stateOf(directory, @[scanned, untouched], @[refused, established]))
  let card = document["devices"][0]
  t.checkEq("the latest attempt is the newer refused job",
            textOf(card, "evidence", "surface", "latest_attempt", "job_id"),
            JobTwo)
  let attemptReceipt = card["evidence"]["surface"]["latest_attempt"]
  t.check("the newer refusal published its durable receipt",
          attemptReceipt["receipt_published"].getBool)
  t.check("a refusal with zero bytes read establishes no measurement",
          not attemptReceipt["establishes_evidence"].getBool)
  t.checkEq("the refusal is the latest published receipt",
            textOf(card, "evidence", "surface", "latest_published_receipt",
                    "job_id"), JobTwo)
  t.checkEq("the refusal does not erase the established observation",
            textOf(card, "evidence", "surface", "latest_established", "job_id"),
            JobOne)
  t.checkEq("the established observation keeps its media verdict",
            textOf(card, "evidence", "surface", "latest_established",
                    "media_verdict"), "INCOMPLETE")
  t.check("the established observation states it establishes a measurement",
          card["evidence"]["surface"]["latest_established"][
            "establishes_evidence"].getBool)
  t.check("a device with no diagnostic has no established diagnostic",
          card["evidence"]["diagnostic"]["latest_established"].kind == JNull)
  let untouchedEstablished =
    document["devices"][1]["evidence"]["surface"]["latest_established"]
  t.check("the untouched device has no established surface evidence",
          untouchedEstablished.kind == JNull)
  let fleet = document["fleet"]
  t.checkEq("both disks are counted by transport",
            fleet["transport"]["sas"].getInt, 2)
  t.checkEq("one device has established surface evidence",
            fleet["surface_evidence"].getInt, 1)
  t.checkEq("no device has established diagnostic evidence",
            fleet["diagnostic_evidence"].getInt, 0)
  t.checkEq("the untouched device is unassessed",
            fleet["unassessed"].getInt, 1)
  t.checkEq("the incomplete verdict requires review",
            fleet["attention"].getInt, 1)
  t.checkEq("no operation is active", fleet["active_operations"].getInt, 0)

proc witnessMediaQualificationEvidence(t: TestSuite) =
  ## F01: the historical physical campaign carries `media_qualification`. A
  ## surface collection that knew only `surface_read` would silently drop it, so
  ## the projected device must retain its established surface coverage and its
  ## historical INCOMPLETE verdict.
  let directory = uniqueTempDir("irk-dashboard-mq")
  defer: removeDir(directory)
  var qualification = newRecord(JobOne, "8:16", "0x5000", "SN1",
                                "ST4000NM0023", jsCompleted)
  qualification.operation = "media_qualification"
  doAssert publishRecord(directory, qualification)
  let receipt = publishTerminalOnce(directory, qualification.jobId,
    %*{"schema_version": 1, "verdict": "INCOMPLETE", "stage": "TERMINAL",
       "authority": {"admission_decision": "granted"},
       "coverage": {"capacity_bytes": 900185481216, "bytes_read": 900185481216,
                    "complete": true, "coverage_basis_points": 10000}})
  doAssert receipt.ok, receipt.reason
  let scanned = observation("8:16", "sdj", "0x5000", "SN1", "ST4000NM0023",
                            vendor = "IBM-ESXS", registration = "18",
                            capacity = "900185481216")
  let document = devicesDocument(stateOf(directory, @[scanned], @[qualification]))
  let card = document["devices"][0]
  t.checkEq("F01 a media qualification is surface evidence",
            textOf(card, "evidence", "surface", "latest_established", "job_id"),
            JobOne)
  t.checkEq("F01 the historical INCOMPLETE verdict is retained",
            textOf(card, "evidence", "surface", "latest_established",
                    "media_verdict"), "INCOMPLETE")
  t.check("F01 the historical coverage is retained",
          card["evidence"]["surface"]["latest_established"][
            "establishes_evidence"].getBool)
  t.checkEq("F01 the device retains established surface coverage",
            document["fleet"]["surface_evidence"].getInt, 1)

proc witnessApplicability(t: TestSuite) =
  ## F03: a historical full scan against a different capacity is published with
  ## the capacity it was accepted against, and is not presented as a current
  ## full-device qualification.
  let directory = uniqueTempDir("irk-dashboard-applicability")
  defer: removeDir(directory)
  var recorded = newRecord(JobOne, "8:16", "0x5000", "SN1", "ST4000NM0023",
                           jsCompleted)
  recorded.capacityBytes = "4000787030016"
  doAssert publishRecord(directory, recorded)
  let receipt = publishTerminalOnce(directory, recorded.jobId,
    %*{"schema_version": 1, "verdict": "SURFACE_ATTESTED", "stage": "TERMINAL",
       "authority": {"admission_decision": "granted"},
       "coverage": {"bytes_read": 4000787030016, "complete": true}})
  doAssert receipt.ok, receipt.reason
  # The same stable identity now reports twice the capacity.
  let resized = observation("8:16", "sdb", "0x5000", "SN1", "ST4000NM0023",
                            vendor = "SEAGATE", registration = "41",
                            capacity = "8001574060032")
  let document = devicesDocument(stateOf(directory, @[resized], @[recorded]))
  let established =
    document["devices"][0]["evidence"]["surface"]["latest_established"]
  t.checkEq("F03 the original capacity is published",
            established["capacity_bytes"].getStr, "4000787030016")
  t.check("F03 the consistency note is published",
          established["capacity_note"].getStr.len > 0)
  t.check("F03 the historical scan is not a current qualification",
          not established["applies_to_current_capacity"].getBool)
  t.check("F03 the applicability statement is published",
          established["applicability"].getStr.len > 0)

proc witnessAttentionDecision(t: TestSuite) =
  ## F04/F05: attention is one decision with explicit reasons. A diagnostic
  ## failure and an evidence-backed adverse observation are included, and the
  ## fleet count reads the same decision the device card publishes.
  let directory = uniqueTempDir("irk-dashboard-attention")
  defer: removeDir(directory)
  var diagnostic = newRecord(JobOne, "8:16", "0x5000", "SN1", "ST4000NM0023",
                             jsCompleted)
  diagnostic.operation = "sas_diagnostics"
  doAssert publishRecord(directory, diagnostic)
  let receipt = publishTerminalOnce(directory, diagnostic.jobId,
    %*{"schema_version": 1, "operation": "sas_diagnostics",
       "execution": {"state": "completed", "completeness": "partial"},
       "command_evidence": [{"page": "0x15"}],
       "observations": [{"name": "scsi.pending_defect_count",
                         "status": "observed", "value": "3",
                         "unit": "defects"}],
       "pending_defects": {"count_observed": true, "count": "3"},
       "reasons": [{"code": "mandatory_observation_missing"}]})
  doAssert receipt.ok, receipt.reason
  let scanned = observation("8:16", "sdb", "0x5000", "SN1", "ST4000NM0023",
                            vendor = "SEAGATE", registration = "41")
  let document = devicesDocument(stateOf(directory, @[scanned], @[diagnostic]))
  let card = document["devices"][0]
  t.check("F04 the diagnostic establishes the observation it measured",
          card["evidence"]["diagnostic"]["latest_established"][
            "establishes_evidence"].getBool)
  t.checkEq("F04 establishment comes from the measured observation, not the row",
            card["evidence"]["diagnostic"]["latest_established"][
              "evidence_counts"]["established_measurements"].getInt, 1)
  t.checkEq("F04 the command row is counted as an issued command only",
            card["evidence"]["diagnostic"]["latest_established"][
              "evidence_counts"]["captured_responses"].getInt, 0)
  t.check("F05 the device needs attention", card["needs_attention"].getBool)
  let reasons = $card["attention_reasons"]
  t.checkContains("F05 the grown defects are an attention reason", reasons,
                  "grown pending defect")
  t.checkContains("F05 the receipt reason code is an attention reason", reasons,
                  "mandatory_observation_missing")
  t.checkEq("F05 the fleet count reads the same decision",
            document["fleet"]["attention"].getInt, 1)
  t.checkEq("F09 the projection publishes the bound it puts on presentation",
            card["evidence"]["attempts_published_bound"].getInt, 8)
  t.check("F09 the projection states that selection examines every attempt",
          card["evidence"]["selection_scope"].getStr.contains(
            "every attributed terminal attempt"))

proc runSuite*(): int =
  var t = newTestSuite("dashboard-operation-presentation")
  witnessBasisPoints(t)
  witnessAssociation(t)
  witnessView(t)
  witnessReplacement(t)
  witnessDocument(t)
  witnessSnapshotIdentity(t)
  witnessOperationIdentity(t)
  witnessAssociationUniqueness(t)
  witnessCapacityConsistency(t)
  witnessDeviceEvidence(t)
  witnessMediaQualificationEvidence(t)
  witnessApplicability(t)
  witnessAttentionDecision(t)
  witnessTerminalPresentation(t)
  witnessMissingTelemetry(t)
  witnessDurableCoverage(t)
  witnessRefreshConsistency(t)
  t.finish()
