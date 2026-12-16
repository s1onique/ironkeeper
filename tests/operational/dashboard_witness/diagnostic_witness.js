/* Diagnostic presentation witnesses (D01-D20).
 *
 * The script under test is the real embedded asset, extracted from
 * `dashboard.nim` and concatenated ahead of this file. The documents are the
 * conserved served projections of `job-20261214T122710Z-0001`, captured from
 * the incumbent candidate; the receipt of that job is conserved separately with
 * SHA-256 61cbc4a2... Nothing here reimplements a dashboard function.
 */
var results = [];
function record(id, ok, detail) {
  results.push({ id: id, ok: !!ok, detail: String(detail) });
}
function walk(node) {
  var found = [], stack = [node];
  while (stack.length > 0) {
    var current = stack.pop();
    found.push(current);
    for (var i = 0; i < (current.childNodes || []).length; i += 1) {
      stack.push(current.childNodes[i]);
    }
  }
  return found;
}
function allText(node) {
  return walk(node).map(function (n) {
    return String(n.textContent === undefined ? "" : n.textContent);
  }).join(" ");
}
function headingsOf(node) {
  return walk(node).filter(function (n) {
    return n.tagName === "H3" || n.tagName === "H4";
  }).map(function (n) { return String(n.textContent); });
}
function rowsOf(node) {
  return walk(node).filter(function (n) { return n.tagName === "TR"; })
    .map(function (row) {
      return (row.childNodes || []).map(function (cell) {
        return String(cell.textContent);
      });
    });
}
function factsOf(node) {
  var facts = {};
  rowsOf(node).forEach(function (cells) {
    if (cells.length >= 2) { facts[cells[0]] = cells[1]; }
  });
  return facts;
}
function findDetails(node, summaryFragment) {
  return walk(node).filter(function (n) {
    return n.tagName === "DETAILS" &&
      allText(n).indexOf(summaryFragment) >= 0;
  })[0];
}
function findButton(node, text) {
  return walk(node).filter(function (n) {
    return n.tagName === "BUTTON" &&
      String(n.textContent).indexOf(text) >= 0;
  })[0];
}

var JOB = "job-20261214T122710Z-0001";
var OTHER_JOB = "job-20261213T153619Z-0001";
var PROJECTION_URL = "/api/v1/diagnostics/" + JOB;
var INTERPRETATION_URL = PROJECTION_URL + "/interpretation";

function diagDevice(jobId, measurement, counts) {
  return {
    key: "8:144", kernel_name: "sdj", wwn: "naa.5000c50059ad07db",
    serial: "6XS362L10000B2399EB6", vendor: "IBM-EXS", model: "ST9900805SS",
    registration: "18", protocol: "sas", capacity_bytes: "900185481216",
    identity_confidence: "confirmed",
    evidence: {
      surface: { latest_established: {
        job_id: "job-20261213T153619Z-0001", operation: "media_qualification",
        execution_state: "succeeded", observed_at: "2026-12-13T19:35:00Z",
        media_verdict: "INCOMPLETE", establishes_evidence: true,
        measurement: { bytes_read: "900185481216",
          capacity_bytes: "900185481216", coverage_basis_points: "10000",
          coverage_complete: true },
        adverse: [] } },
      diagnostic: { latest_established: {
        job_id: jobId, operation: "sas_diagnostics",
        execution_state: "succeeded", observed_at: "2026-12-14T12:27:10Z",
        media_verdict: "INCOMPLETE", establishes_evidence: true,
        evidence_counts: counts, measurement: measurement, adverse: [] } }
    }
  };
}
var MEASUREMENT = {
  background_scan: { evidence_state: "malformed", captured_bytes: "1024",
    declared_total_bytes: "49172", event_count: 41 },
  pending_defect_capability: "unsupported",
  pending_defect_count_observed: false
};
var COUNTS = { issued_commands: 14, captured_responses: 13,
               established_measurements: 13, capability_conclusions: 0 };

function serveDefaults() {
  globalThis.__routes[PROJECTION_URL] = __diagProjection;
  globalThis.__routes[PROJECTION_URL + "/events/1"] = __diagEvents1;
  globalThis.__routes[INTERPRETATION_URL] = __diagInterpretation;
}
serveDefaults();

var DEVICE = diagDevice(JOB, MEASUREMENT, COUNTS);

function openReport(device, jobId) {
  var panel = document.createElement("div");
  appendDiagnosticPanel(panel, jobId || device.evidence.diagnostic
    .latest_established.job_id);
  var details = findDetails(panel, "diagnostic report");
  if (details) { details.open = true; details.__fire("toggle"); }
  return { panel: panel, details: details };
}

/* ---- D01-D04: the built capabilities are reachable from a tab ------------ */
var report = openReport(DEVICE);
var reportHeadings = headingsOf(report.panel);
var reportText = allText(report.panel);
record("D01", reportText.indexOf("Capability matrix") >= 0,
  "capability matrix heading=" + (reportText.indexOf("Capability matrix") >= 0));
record("D02", reportText.indexOf("Lifetime telemetry") >= 0,
  "lifetime telemetry heading=" + (reportText.indexOf("Lifetime telemetry") >= 0));
record("D03", reportText.indexOf("Self-test history") >= 0,
  "self-test heading=" + (reportText.indexOf("Self-test history") >= 0));
record("D04", reportText.indexOf("Informational exceptions") >= 0,
  "exceptions heading=" + (reportText.indexOf("Informational exceptions") >= 0));
record("D01-mount", !!report.details &&
  reportText.indexOf("could not be read") < 0,
  "the report mounted and accepted the served projection");

/* ---- D05/D06: original acquisition and corrected interpretation visible -- */
var diagPanel = document.createElement("div");
buildDiagnostics(diagPanel, DEVICE);
var diagText = allText(diagPanel);
var originalPresent = diagText.indexOf("As acquired") >= 0;
var derivedPresent = diagText.indexOf("Corrected offline interpretation") >= 0;
record("D05", originalPresent, "original classification heading present");
record("D06", derivedPresent &&
  diagText.indexOf("is distinct from the original classification") >= 0,
  "corrected interpretation is presented as distinct evidence");

/* ---- D07: the complete original receipt is reachable by a real control --- */
globalThis.__opened = [];
var receiptLink = walk(report.panel).filter(function (n) {
  return String(n.textContent).indexOf("open the complete original receipt") >= 0 &&
    n.tagName === "SPAN";
})[0];
if (receiptLink) { receiptLink.__fire("click"); }
record("D07", globalThis.__opened.length === 1 &&
  globalThis.__opened[0] === "/api/v1/diagnostics/" + JOB + "/receipt",
  "opened=" + JSON.stringify(globalThis.__opened));

/* ---- D08/D09/D10: histograms and bounded event pagination --------------- */
record("D08", reportText.indexOf("LBA distribution") >= 0,
  "address histogram present");
record("D09", reportText.indexOf("Operating-time distribution") >= 0 &&
  reportText.indexOf(" min") >= 0, "operating-time histogram present");
var pagerText = (report.panel.childNodes || []).length > 0
  ? allText(report.panel) : "";
record("D10", /page 1 of \d+/.test(pagerText) && !!findButton(report.panel, "next"),
  (pagerText.match(/page 1 of \d+ - \d+ of \d+ events/) || ["no pager"])[0]);

/* ---- D11/D12: the completeness dimensions stay distinct ------------------ */
var overviewPanel = document.createElement("div");
buildOverview(overviewPanel, DEVICE);
var overview = factsOf(overviewPanel);
record("D11", overview["Surface coverage"] === "100.00%" &&
  overview["Diagnostic evidence"] === "Partial evidence",
  "surface coverage=" + overview["Surface coverage"] +
  " diagnostic evidence=" + overview["Diagnostic evidence"]);
record("D12", overview["Background-scan acquisition"] === "Malformed" &&
  overview["Diagnostic evidence"] !== overview["Background-scan acquisition"],
  "background-scan=" + overview["Background-scan acquisition"] +
  " diagnostic evidence=" + overview["Diagnostic evidence"]);

/* the independence is a property of the function, not of one fixture */
var completeScan = diagDevice(JOB, { background_scan: {
  evidence_state: "malformed", captured_bytes: "49172",
  declared_total_bytes: "49172", event_count: 41 },
  pending_defect_capability: "observed", pending_defect_count_observed: true,
  pending_defect_count: "3" },
  { issued_commands: 14, captured_responses: 14,
    established_measurements: 14, capability_conclusions: 0 });
record("D12-independent", diagnosticEvidenceState(
  completeScan.evidence.diagnostic.latest_established) === "Established" &&
  backgroundScanText(completeScan.evidence.diagnostic.latest_established) ===
    "Malformed",
  "a complete capture stays 'Established' while the scan page stays 'Malformed'");

/* ---- D13: a bound derived report changes only its own presentation ------ */
var boundPanel = document.createElement("div");
buildDiagnostics(boundPanel, DEVICE);
var boundFacts = factsOf(boundPanel);
record("D13", boundFacts["execution"] === "succeeded" &&
  allText(boundPanel).indexOf("Corrected offline interpretation") >= 0,
  "original execution disposition=" + boundFacts["execution"]);

/* ---- D14: a derived report bound to another receipt is refused ---------- */
var wrongJob = JSON.parse(JSON.stringify(__diagInterpretation));
if (wrongJob.binding) { wrongJob.binding.job_id = OTHER_JOB; }
diagCacheForget(diagCacheKey(JOB, "derived", 0));
diagCachePut(diagCacheKey(JOB, "derived", 0), wrongJob, true, JOB);
var wrongShape = JSON.parse(JSON.stringify(__diagInterpretation));
if (wrongShape.binding) { wrongShape.binding.source_receipt_sha256 = "aa11"; }
diagCacheForget(diagCacheKey(JOB, "derived", 2));
diagCachePut(diagCacheKey(JOB, "derived", 2), wrongShape, true, JOB);
record("D14", diagCacheGet(diagCacheKey(JOB, "derived", 0)) === null &&
  diagCacheGet(diagCacheKey(JOB, "derived", 2)) === null,
  "a document bound to another job, or naming a non-digest, is not admitted");

/* ---- D15/D16: an absent or malformed derived report is not admitted ----- */
var absentDoc = { available: false, state: "absent", job_id: JOB };
diagCacheForget(diagCacheKey(OTHER_JOB, "derived", 0));
diagCachePut(diagCacheKey(OTHER_JOB, "derived", 0), absentDoc, true, OTHER_JOB);
var malformedDoc = JSON.parse(JSON.stringify(__diagInterpretation));
malformedDoc.state = "malformed";
diagCacheForget(diagCacheKey(OTHER_JOB, "derived", 1));
diagCachePut(diagCacheKey(OTHER_JOB, "derived", 1), malformedDoc, true, OTHER_JOB);
record("D15", diagCacheGet(diagCacheKey(OTHER_JOB, "derived", 0)) === null &&
  allText(diagPanel).indexOf("As acquired") >= 0,
  "an absent derived report leaves the original summary standing");
record("D16", diagCacheGet(diagCacheKey(OTHER_JOB, "derived", 1)) === null,
  "a malformed derived report is never admitted to the positive cache");

/* ---- D17/D18: pending-defect count and media verdict are not invented --- */
record("D17", overview["Pending-defect count"] === "unavailable",
  "pending-defect count=" + overview["Pending-defect count"]);
record("D18", overview["Media verdict"] === "Incomplete" &&
  factsOf(boundPanel)["execution"] !== "Incomplete",
  "media verdict=" + overview["Media verdict"]);

/* ---- D19: a late answer for a superseded load is rejected --------------- */
globalThis.__deferred = true;
var staleReport = openReport(DEVICE);
var staleDocument = JSON.parse(JSON.stringify(__diagProjection));
staleDocument.acquisition = staleDocument.acquisition || {};
staleDocument.acquisition.captured_bytes = "999999";
globalThis.__deferred = false;
var markerDocument = JSON.parse(JSON.stringify(__diagProjection));
markerDocument.acquisition = markerDocument.acquisition || {};
markerDocument.acquisition.captured_bytes = "4242";
globalThis.__routes[PROJECTION_URL] = markerDocument;
diagCacheForget(diagCacheKey(JOB, "original", 0));
staleReport.details.open = true;
staleReport.details.__fire("toggle");
var pending = globalThis.__pendingResponses[PROJECTION_URL];
if (pending) { pending.__settle(staleDocument); }
var staleText = allText(staleReport.panel);
record("D19", staleText.indexOf("4242") >= 0 &&
  staleText.indexOf("999999") < 0,
  "the superseded answer did not replace the current one");

/* ---- D20: repeated opening does not issue unbounded requests ------------ */
function projectionRequests() {
  return globalThis.__requests.filter(function (url) {
    return url === PROJECTION_URL;
  }).length;
}
var before = projectionRequests();
staleReport.details.open = false;
staleReport.details.__fire("toggle");
staleReport.details.open = true;
staleReport.details.__fire("toggle");
record("D20", projectionRequests() === before,
  "projection requests before=" + before + " after=" + projectionRequests());

/* ---- summary ------------------------------------------------------------ */
var failed = results.filter(function (item) { return !item.ok; });
results.forEach(function (item) {
  print((item.ok ? "ok   " : "FAIL ") + item.id + "  " + item.detail);
});
print("passed: " + (results.length - failed.length) + "  failed: " + failed.length);
if (failed.length > 0) { quit(1); }
