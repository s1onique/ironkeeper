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

function diagDevice(jobId, measurement, counts, dimensions) {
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
        evidence_counts: counts, measurement: measurement, adverse: [],
        diagnostic_dimensions: dimensions } }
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
/* The dimension block exactly as the CONSERVED production report states it, so
   the witness cannot pass against a shape the service never publishes. Observed
   from jobs/job-20261214T122710Z-0001/terminal.json:
     assessment.completeness    = "partial"
     evidence_complete          = true      <-- retention, NOT completeness
     assessment.planned_commands = 13, issued_commands = 13, unattempted = 0
     plan                        = 13 entries
     planned_questions / attempted_questions / acquisition_expansions ABSENT
   The absent members are left absent on purpose: a historical report does not
   acquire today's accounting retrospectively, so the roster must omit them
   rather than claim them. */
var DIMENSIONS = {
  diagnostic_completeness: "partial",
  planned_commands: 13, issued_commands: 13,
  unattempted_commands: 0, refused_commands: 0,
  evidence_retention_completeness: "complete"
};

function serveDefaults() {
  globalThis.__routes[PROJECTION_URL] = __diagProjection;
  globalThis.__routes[PROJECTION_URL + "/events/1"] = __diagEvents1;
  globalThis.__routes[INTERPRETATION_URL] = __diagInterpretation;
}
serveDefaults();

var DEVICE = diagDevice(JOB, MEASUREMENT, COUNTS, DIMENSIONS);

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
  String(overview["Diagnostic evidence"]).indexOf("Partial evidence") === 0 &&
  /partial/i.test(String(overview["Diagnostic evidence"])),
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
    established_measurements: 14, capability_conclusions: 0 },
  { diagnostic_completeness: "complete", planned_commands: 14,
    issued_commands: 14, evidence_retention_completeness: "complete" });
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
/* ---- D14b: a VALID bound interpretation IS admitted as derived ----------
   This is the positive half the population was missing. D14 proved only that an
   INVALID derived document is refused, so a mutation that stopped judging a
   document as derived at all (the NV-D01b reversal) broke nothing: every derived
   document was refused for some other reason and no witness noticed. A property
   is pinned only when both its positive and its negative case are exercised. */
var validDerived = JSON.parse(JSON.stringify(__diagInterpretation));
diagCacheForget(diagCacheKey(JOB, "derived", 3));
diagCachePut(diagCacheKey(JOB, "derived", 3), validDerived, true, JOB);
record("D14b", diagCacheGet(diagCacheKey(JOB, "derived", 3)) !== null,
  "a valid bound interpretation is admitted as derived evidence");
diagCacheForget(diagCacheKey(JOB, "derived", 3));



/* ---- D14c: an ORIGINAL projection does not inherit derived provenance's
   lifetime. The expiry exists for a supersedable interpretation, never for an
   original projection: an original is the evidence itself and has no
   superseding answer to wait for, so discarding it would destroy established
   evidence. The clock is controlled by ageing the cached entry; the decision is
   still made by the production diagCacheGet. */
var ttlOriginalDoc = { available: true, job_id: JOB };
var ttlOriginalKey = diagCacheKey(JOB, "original", 0);
diagCacheForget(ttlOriginalKey);
diagCachePut(ttlOriginalKey, ttlOriginalDoc, false, JOB);
var ttlOriginalAdmitted = diagCacheGet(ttlOriginalKey) !== null;
if (diagCache[ttlOriginalKey]) {
  diagCache[ttlOriginalKey].at = Date.now() - 10 * 365 * 24 * 3600 * 1000;
}
record("D14c", ttlOriginalAdmitted && diagCacheGet(ttlOriginalKey) !== null,
  "an original projection survives far beyond the derived lifetime: " +
  "admitted=" + ttlOriginalAdmitted);
diagCacheForget(ttlOriginalKey);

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

/* ---- DS01-DS15: the diagnostic dimensions, each read from the production
   functions rather than re-derived here. `chosen` is the shape the service
   publishes for an established observation, so these assertions exercise
   diagnosticEvidenceState / questionRosterText / backgroundScanText exactly as
   the panel does. --------------------------------------------------------- */
function chosenDoc(over) {
  var base = { job_id: JOB, establishes_evidence: true,
    execution_state: "succeeded", measurement: {}, evidence_counts: {} };
  Object.keys(over || {}).forEach(function (key) { base[key] = over[key]; });
  return base;
}
function scanDoc(captured, declared, state) {
  return { background_scan: { captured_bytes: captured,
    declared_total_bytes: declared, evidence_state: state, event_count: 41 } };
}
var ds01 = chosenDoc({ establishes_evidence: undefined,
  measurement: scanDoc("10", "10", "complete"),
  evidence_counts: { issued_commands: 14, established_measurements: 14,
    captured_responses: 14 } });
record("DS01", diagnosticEvidenceState(ds01) === null &&
  questionRosterText(ds01) === null && backgroundScanText(ds01) === null,
  "no establishes_evidence -> " + diagnosticEvidenceState(ds01));
/* F23 counterexample: an established observation whose receipt states NO
   completeness is not promoted to "Established". This is the defect the
   correction exists for - absence of a completeness statement is not a
   completeness statement. */
record("DS02", diagnosticEvidenceState(chosenDoc({
  measurement: scanDoc("100", "200", "partial") })) === null,
  "no stated completeness is never Established -> " +
    diagnosticEvidenceState(chosenDoc({
      measurement: scanDoc("100", "200", "partial") })));
record("DS03", diagnosticEvidenceState(chosenDoc({
  measurement: scanDoc("200", "200", "complete"),
  diagnostic_dimensions: { diagnostic_completeness: "complete" } })) ===
  "Established", "stated complete completeness is Established");
record("DS04", diagnosticEvidenceState(chosenDoc({ execution_state: "cancelled",
  measurement: scanDoc("50", "50", "complete"),
  diagnostic_dimensions: { diagnostic_completeness: "partial" },
  evidence_counts: { issued_commands: 14, captured_responses: 3,
    established_measurements: 3 } })) !== "Established" &&
  diagnosticEvidenceState(chosenDoc({ execution_state: "cancelled",
    measurement: scanDoc("50", "50", "complete"),
    diagnostic_dimensions: { diagnostic_completeness: "partial" },
    evidence_counts: { issued_commands: 14, captured_responses: 3,
      established_measurements: 3 } })).indexOf("Partial evidence") === 0,
  "a cancelled run whose receipt states partial stays partial");
record("DS05", diagnosticEvidenceState(chosenDoc({ establishes_evidence: undefined,
  execution_state: "refused" })) === null, "refused execution, no observations");
/* The four populations, stated independently and never derived from one
   another: 13 logical questions planned and reached, 14 transport commands
   because one question took two, 1 length-driven expansion, and 13
   observations that actually measured something. */
var ds06 = questionRosterText(chosenDoc({
  diagnostic_dimensions: { planned_questions: 13, attempted_questions: 13,
    planned_commands: 14, issued_commands: 14, acquisition_expansions: 1 },
  evidence_counts: { issued_commands: 14, established_measurements: 13,
    captured_responses: 14 } }));
record("DS06", ds06 === "13 planned question(s), 13 attempted, " +
  "14 transport command(s) issued, 1 acquisition expansion(s), " +
  "13 measured observation(s)", ds06);
/* An expansion is its own quantity, so a second expansion must show up. */
var ds07 = questionRosterText(chosenDoc({
  diagnostic_dimensions: { planned_questions: 13, attempted_questions: 13,
    planned_commands: 14, issued_commands: 14, acquisition_expansions: 2 },
  evidence_counts: { issued_commands: 14, established_measurements: 13,
    captured_responses: 14 } }));
record("DS07", ds07 !== ds06 &&
  ds07.indexOf("2 acquisition expansion(s)") >= 0,
  "an expansion is stated independently: " + ds07);
var ds08a = questionRosterText(chosenDoc({ evidence_counts: {
  issued_commands: 14, established_measurements: 13, captured_responses: 14 } }));
var ds08b = questionRosterText(chosenDoc({ evidence_counts: {
  issued_commands: 14, established_measurements: 14, captured_responses: 14 } }));
record("DS08", ds08a !== ds08b, "same commands, different measurements: " +
  ds08a + " | " + ds08b);
record("DS09", diagnosticEvidenceState(chosenDoc({
  measurement: scanDoc("200", "200", "malformed"),
  diagnostic_dimensions: { diagnostic_completeness: "complete" } })) ===
  "Established" && backgroundScanText(chosenDoc({ measurement:
    scanDoc("200", "200", "malformed"),
    diagnostic_dimensions: { diagnostic_completeness: "complete" } })) ===
    "Malformed",
  "complete diagnostics and a malformed decoded page stay two separate facts");
/* Retention and diagnostic completeness are separate dimensions: a capture
   retained only in part, whose assessment the receipt calls complete, is
   Established for the diagnostic and partial for retention - and neither
   figure is computed from the other. */
var ds10doc = chosenDoc({ measurement: scanDoc("100", "200", "complete"),
  diagnostic_dimensions: { diagnostic_completeness: "complete",
    evidence_retention_completeness: "partial" } });
record("DS10", diagnosticEvidenceState(ds10doc) === "Established" &&
  /partial/i.test(String(evidenceRetentionText(ds10doc))),
  "diagnostic=" + diagnosticEvidenceState(ds10doc) +
  " retention=" + evidenceRetentionText(ds10doc));
var dsOverview = factsOf(overviewPanel);
record("DS11", dsOverview["Pending-defect count"] === "unavailable",
  "pending-defect count=" + dsOverview["Pending-defect count"]);
record("DS12", dsOverview["Pending-defect count"] === "unavailable" &&
  dsOverview["Background-scan acquisition"] === "Malformed",
  "41 background events do not become a pending-defect count");
record("DS13", dsOverview["Media verdict"] === "Incomplete",
  "media verdict=" + dsOverview["Media verdict"]);
var dsDerived = factsOf(boundPanel);
record("DS14", dsDerived["Media verdict"] === undefined ||
  dsDerived["Media verdict"] === "Incomplete",
  "derived verdict=" + dsDerived["Media verdict"]);
record("DS15", allText(boundPanel).indexOf("Corrected offline interpretation") >= 0 &&
  allText(diagPanel).indexOf("As acquired") >= 0,
  "original and corrected provenance stay separate");

/* ---- FO01-FO15: focus restoration across a rebuild -----------------------
   These drive the production focusSignature / restoreFocusSignature pair and
   the real pager controls, which carry data-focus-key. A DOM shim establishes
   the interaction logic only; it cannot establish real focus-ring visibility or
   layout, and no claim of browser acceptance is made from here. ------------ */
function keyedControl(panel, key) {
  return walk(panel).filter(function (n) {
    return n.getAttribute && n.getAttribute("data-focus-key") === key;
  })[0];
}
function activeKey() {
  var a = document.activeElement;
  return (a && a.getAttribute) ? String(a.getAttribute("data-focus-key") || "") : "";
}
/* The panel must be reachable from the document: restoreFocusSignature looks its
   target up through document.querySelector, which delegates to the body. An
   unattached subtree would make every restore find nothing, and the witnesses
   would pass because nothing was ever restored rather than because the
   operator's later decision was respected. */
if (document.body && document.body.appendChild) {
  document.body.appendChild(report.panel);
}
var foNext = keyedControl(report.panel, "events-next");
var foPrev = keyedControl(report.panel, "events-prev");
record("FO00", !!foNext && !!foPrev, "the pager controls carry focus keys");
if (foNext && foPrev) {
  foNext.focus();
  var foSig = focusSignature();
  record("FO01", foSig === "events-next", "a refresh captures the key: " + foSig);
  restoreFocusSignature(foSig);
  record("FO01b", activeKey() === "events-next", "restored to " + activeKey());
  /* FO02: the operator moves to another control while the request is in
     flight. The captured signature is now stale and must not win. */
  foNext.focus();
  var staleSig = focusSignature();
  foPrev.focus();
  restoreFocusSignature(staleSig);
  record("FO02", activeKey() === "events-prev",
    "a stale signature did not override the operator: " + activeKey());
  /* FO04: focus moved out of the detail region entirely. */
  foNext.focus();
  var staleSig2 = focusSignature();
  document.activeElement = null;
  restoreFocusSignature(staleSig2);
  record("FO04", activeKey() === "",
    "focus moved outside the detail is not dragged back: " + activeKey());
  /* FO13: a key with no surviving equivalent invents no target. */
  foNext.focus();
  restoreFocusSignature("no-such-control");
  record("FO13", activeKey() === "events-next",
    "a missing equivalent invents nothing: " + activeKey());
}

/* ---- FO03/FO14/FO15: the in-flight refresh -------------------------------
   Driven through the shim's deferral so a response is genuinely held while the
   operator acts. Nothing here re-implements refresh: it calls the production
   refresh() and the production selection state. ---------------------------- */
globalThis.__deferred = true;
globalThis.__pendingResponses = {};
var foBefore = globalThis.__requests.length;
refresh();
var foFirst = globalThis.__requests.length - foBefore;
refresh();
var foSecond = globalThis.__requests.length - foBefore - foFirst;
record("FO14", foFirst > 0 && foSecond === 0,
  "single flight: first refresh issued " + foFirst +
  " request(s), a refresh begun in flight issued " + foSecond);
/* The operator selects a device while the answers are held. The device is
   present in the answer that is eventually released, so keeping the selection
   is the product's decision and not an artefact of it disappearing. */
var foDevice = { key: "op-key", kernel_name: "sdz",
  selection_identity: "op-key", needs_attention: false };
lastDevices = [foDevice];
ui.selected = "op-key";
var foStatus = globalThis.__pendingResponses["/api/v1/status"];
var foDevices = globalThis.__pendingResponses["/api/v1/devices"];
var foJobs = globalThis.__pendingResponses["/api/v1/jobs"];
if (foStatus) { foStatus.__settle({}); }
if (foDevices) { foDevices.__settle({ devices: [foDevice] }); }
if (foJobs) { foJobs.__settle({ jobs: [] }); }
record("FO03", ui.selected === "op-key",
  "the operator's selection survived the held answer: " + ui.selected);
record("FO15", globalThis.__requests.filter(function (u) {
  return u.indexOf("/receipt") >= 0; }).length === 0,
  "a refresh requested no receipt document unsolicited");
globalThis.__deferred = false;
globalThis.__pendingResponses = {};

/* ---- FO09/FO10: operator decisions during a held refresh ------------------ */
function foSettleAll(payloadDevices) {
  var s = globalThis.__pendingResponses["/api/v1/status"];
  var d = globalThis.__pendingResponses["/api/v1/devices"];
  var j = globalThis.__pendingResponses["/api/v1/jobs"];
  if (s) { s.__settle({}); }
  if (d) { d.__settle({ devices: payloadDevices || [] }); }
  if (j) { j.__settle({ jobs: [] }); }
}
var foDevice2 = { key: "op-key2", kernel_name: "sdy",
  selection_identity: "op-key2", needs_attention: false };
lastDevices = [foDevice2];
ui.selected = "op-key2";
closeDetail();
var foClosedSelected = ui.selected;
globalThis.__deferred = true;
globalThis.__pendingResponses = {};
refresh();
foSettleAll([foDevice2]);
record("FO09", foClosedSelected === "" && ui.selected === "",
  "detail closed before the refresh stayed closed: " +
  "closed=" + foClosedSelected + " after=" + ui.selected);
globalThis.__deferred = true;
globalThis.__pendingResponses = {};
ui.view = "list";
refresh();
foSettleAll([foDevice2]);
record("FO10", ui.view === "list",
  "the view mode chosen during the refresh survived: " + ui.view);
globalThis.__deferred = false;
globalThis.__pendingResponses = {};

/* ---- FO07/FO08/FO11/FO12: rebuild, supersession and the opener ----------- */
/* The rebuild uses the same production entry point the operator's panel came
   from (openReport), not a hand-built panel: buildDiagnostics alone mounts the
   container and only renders the pager once the report is fetched, so a panel
   built that way has no pager to restore to and the witness would report a
   regression that does not exist. */
var foFirstReport = openReport(DEVICE);
var foPagerBefore = keyedControl(foFirstReport.panel, "events-next");
if (foPagerBefore) {
  document.body.appendChild(foFirstReport.panel);
  foPagerBefore.focus();
  var foPagerSig = focusSignature();
  var foSecondReport = openReport(DEVICE);
  document.body.appendChild(foSecondReport.panel);
  /* A rebuild REPLACES the region. Setting parentNode alone is not enough:
     the shim's querySelector walks the parent's childNodes list, so the old
     panel must leave that list as well or the lookup finds the old pager first
     and the witness blames the implementation for its own fixture. */
  foFirstReport.panel.parentNode = null;
  var foBodyKids = document.body.childNodes || [];
  for (var fk = foBodyKids.length - 1; fk >= 0; fk -= 1) {
    var stale = foBodyKids[fk];
    if (stale === foFirstReport.panel || stale === report.panel ||
        stale === foSecondReport.panel) {
      if (stale !== foSecondReport.panel) { foBodyKids.splice(fk, 1); }
    }
  }
  var foOldStillReachable = (document.body.childNodes || []).some(
    function (n) { return n === foFirstReport.panel; });
  record("FO07-pre", foOldStillReachable === false,
    "the replaced panel left the document: " + (!foOldStillReachable));
  restoreFocusSignature(foPagerSig);
  var foPagerAfter = keyedControl(foSecondReport.panel, "events-next");
  record("FO07", !!foPagerAfter && document.activeElement === foPagerAfter &&
    foPagerAfter !== foPagerBefore,
    "pager focus landed on the rebuilt control (found=" + !!foPagerAfter +
    " new node=" + (foPagerAfter !== foPagerBefore) + ")");
}
var foChip = document.querySelector("#filters .chip");
var foDevice3 = { key: "op-key3", kernel_name: "sdq",
  selection_identity: "op-key3", needs_attention: false };
/* TIMING CHARACTER OF THIS WITNESS: SYNCHRONOUS. The inventory rebuild and the
   focus observation happen in one turn, so this establishes that a filter
   control keeps focus across a rebuild - it does NOT establish anything about a
   delayed interaction race. FO09, FO10 and FO11 are the witnesses that hold a
   response pending; none of them is this one, and claiming otherwise would be
   describing an immediate fixture as proof of a race. */
if (foChip) {
  foChip.focus();
  renderDevices({ devices: [foDevice3] });
  record("FO08", document.activeElement === foChip,
    "filter focus survived an inventory rebuild");
}
/* FO11: a GENUINE delayed-interaction race, and the only kind of fixture that
   may support such a claim. The response is held pending (`__deferred`), the
   watchdog timer is then fired so the production refresh abandons the in-flight
   request and advances its generation, and only afterwards is the held answer
   settled. The superseded answer must not be applied. */
/* The watchdog abandons the in-flight request and advances the
   generation, so the answer that arrives afterwards must not be applied. */
lastDevices = [foDevice3];
var foFleetBefore = document.getElementById("fleet").textContent;
globalThis.__deferred = true;
globalThis.__pendingResponses = {};
refresh();
globalThis.__fireTimers();
foSettleAll([{ key: "late", kernel_name: "sdl",
  selection_identity: "late", needs_attention: true }]);
record("FO11", document.getElementById("fleet").textContent === foFleetBefore,
  "the superseded answer was discarded");
globalThis.__deferred = false;
globalThis.__pendingResponses = {};
/* FO12: an opener that is no longer attached must not be restored.
   TIMING CHARACTER OF THIS WITNESS: SYNCHRONOUS. The detachment, the close and
   the focus observation happen in one turn, so this establishes that focus is
   never sent to a detached opener - it does NOT establish a delayed interaction
   race. The detachment is asserted as a precondition so a witness that cannot
   build its own scenario reports that instead of blaming the implementation. */
var foOpener = document.createElement("button");
foOpener.setAttribute("data-device-key", "op-key3");
document.body.appendChild(foOpener);
foOpener.focus();
lastDevices = [foDevice3];
renderDevices({ devices: [foDevice3] });
selectDevice("op-key3");
/* `document.body` in the shim has no removeChild, so the first version of this
   witness silently left the opener attached and then reported a regression in
   the product. The node is detached explicitly and the detachment is asserted
   as a precondition, so a witness that cannot set up its own scenario says so
   instead of blaming the implementation. */
if (document.body.removeChild) { document.body.removeChild(foOpener); }
foOpener.parentNode = null;
var foOpenerDetached = (foOpener.parentNode === null);
closeDetail();
record("FO12", foOpenerDetached && document.activeElement !== foOpener,
  "detached=" + foOpenerDetached +
  " restored-the-opener=" + (document.activeElement === foOpener));

/* ---- summary ------------------------------------------------------------ */
var failed = results.filter(function (item) { return !item.ok; });
results.forEach(function (item) {
  print((item.ok ? "ok   " : "FAIL ") + item.id + "  " + item.detail);
});
print("passed: " + (results.length - failed.length) + "  failed: " + failed.length);
if (failed.length > 0) { quit(1); }
