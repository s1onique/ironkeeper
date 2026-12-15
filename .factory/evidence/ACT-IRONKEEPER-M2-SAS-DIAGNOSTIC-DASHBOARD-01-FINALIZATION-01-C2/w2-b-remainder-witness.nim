## B04, B09 and B10 against the production bounded observation and the
## production derived-interpretation binding, using a real ServiceState fixture
## over a disposable state directory. Nothing here is reimplemented: every
## observation goes through `observeFile` or `derivedInterpretationDocument`.
import std/[json, os, strutils, times]
import ironkeeper/service/[atomic, derivedevidence, evidenceindex, inventory, jobs, state]

var failures = 0
var checks = 0
proc check(label: string, ok: bool, detail = "") =
  inc checks
  if ok: echo "PASS " & label
  else:
    inc failures
    echo "FAIL " & label & (if detail.len > 0: " :: " & detail else: "")

let root = getTempDir() / ("irk-b-remainder-" & $epochTime().int64)
proc recordOf(jobId: string, state: JobState, operation: string): JobRecord =
  JobRecord(jobId: jobId, state: state, operation: operation,
    deviceKey: "8:144", deviceWwn: "naa.5000c50059ad07db",
    deviceSerial: "6XS362L10000B2399EB6", deviceModel: "IBM-ESXS ST9900805SS",
    registration: "18", capacityBytes: "900185481216", profile: "sas-used-v1",
    createdAt: "2026-12-14T12:00:00Z", updatedAt: "2026-12-14T12:00:00Z",
    terminalAt: "2026-12-14T12:00:00Z")
proc stateOf(records: seq[JobRecord]): ServiceState =
  ServiceState(config: ServiceConfig(stateDirectory: root),
    inventory: InventorySnapshot(complete: true,
      observedAt: "2026-12-14T12:00:00Z", devices: @[], findings: @[]),
    jobs: records, evidenceIndex: newEvidenceIndex(), supervisionFindings: @[])
proc receipt(body: string): string =
  let path = pathsOf(root, "job-b090").terminal
  createDir(path.parentDir)
  writeFile(path, body)
  path

let receiptBody = $ %*{"schema_version": 1, "observed_at": "2026-12-14T12:27:10Z",
  "background_scan": {"outcome": "observed", "events": []}}
echo "witness root: " & root

# ---- B04: a receipt that grows past the bound is refused, not truncated ------
block:
  let path = receipt(receiptBody)
  let small = observeFile(path, 4096)
  check("B04 a receipt inside the bound is read whole",
        small.kind == fokPresent and small.text.len == receiptBody.len,
        $small.reason)
  # It grows past the bound before the next observation sees it.
  writeFile(path, receiptBody & repeat(' ', 8192))
  let grown = observeFile(path, 4096)
  check("B04 a receipt that grew past the bound is refused rather than truncated",
        grown.kind == fokUnobservable and grown.reason.contains("bound"),
        $grown.kind & " " & grown.reason)

# ---- B09: an oversized derived artifact is named, not presented -------------
block:
  let path = receipt(receiptBody)
  let derivedPath = pathsOf(root, "job-b090").root / DerivedInterpretationFile
  createDir(derivedPath.parentDir)
  writeFile(derivedPath, $ %*{"schema_version": 1, "job_id": "job-b090"} &
    repeat(' ', DerivedDocumentLimitBytes + 1024))
  let state = stateOf(@[recordOf("job-b090", jsCompleted, "sas_diagnostics")])
  let found = state.derivedInterpretationDocument("job-b090")
  check("B09 an oversized derived artifact is stated as too_large",
        found.ok and found.document["state"].getStr == "too_large",
        found.reason & " " & $found.document)
  check("B09 the original receipt is still offered beside it",
        found.document.hasKey("original_receipt_available") and
          found.document["original_receipt_available"].getBool,
        $found.document)
  # Non-vacuity: an absent artifact is a different state from too_large.
  removeFile(derivedPath)
  let absent = state.derivedInterpretationDocument("job-b090")
  check("B09 absent and too_large remain distinct states",
        absent.document["state"].getStr == "absent", $absent.document)
  writeFile(path, receiptBody)

# ---- B10: an unobservable original receipt stops the binding -----------------
block:
  let path = pathsOf(root, "job-b10").terminal
  createDir(path.parentDir)
  writeFile(path, receiptBody)
  let derivedPath = pathsOf(root, "job-b10").root / DerivedInterpretationFile
  createDir(derivedPath.parentDir)
  writeFile(derivedPath, $ %*{"schema_version": 1, "job_id": "job-b10"})
  let state = stateOf(@[recordOf("job-b10", jsCompleted, "sas_diagnostics")])
  # The receipt is replaced by an object that is not a regular file, so it must
  # be reported as unobservable rather than read without a bound.
  removeFile(path)
  createDir(path)
  let found = state.derivedInterpretationDocument("job-b10")
  check("B10 an unobservable receipt refuses the binding instead of serving it",
        (not found.ok) and found.reason == "no_terminal_receipt",
        found.reason & " " & $found.document)
  check("B10 no derived document is fabricated while the receipt cannot be read",
        found.document.kind == JNull, $found.document)
  removeDir(path)

# ---- B14: eviction does not hide the historical receipt ----------------------
block:
  let path = pathsOf(root, "job-b14").terminal
  createDir(path.parentDir)
  writeFile(path, receiptBody)
  let index = newEvidenceIndex()
  let first = index.receiptDocument(root, "job-b14")
  check("B14 the historical receipt is served before eviction", first.ok,
        first.reason)
  for number in 1 .. 70:
    let other = pathsOf(root, "job-evict-" & $number).terminal
    createDir(other.parentDir)
    writeFile(other, receiptBody & repeat(' ', 1024))
    discard index.receiptDocument(root, "job-evict-" & $number)
  let report = indexReport(index)
  check("B14 the aggregate cache stayed inside its bound",
        report["entries"].getInt <= IndexedReceiptEntryLimit,
        $report["entries"].getInt)
  let again = index.receiptDocument(root, "job-b14")
  check("B14 the historical receipt is still selectable after eviction",
        again.ok and again.node["observed_at"].getStr == "2026-12-14T12:27:10Z",
        again.reason)

echo ""
echo "checks executed: " & $checks & ", failed: " & $failures
echo "witness root retained at " & root
quit(if failures == 0: 0 else: 1)
