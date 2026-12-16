/* Surface evidence witnesses (S01-S12).
 *
 * The script under test is the *real* embedded dashboard asset, extracted from
 * `dashboard.nim` and concatenated ahead of this file. Nothing here
 * reimplements a dashboard function: the witnesses call the production
 * `buildSurface()` and let it drive `mountSurfaceReceipt()` against the
 * production `fetchJson()`.
 *
 * The receipts are FIXTURES unless they are explicitly named as the historical
 * acquisition. `__surfaceReceipt` is the conserved original receipt of
 * `job-20261213T153619Z-0001` (SHA-256 09a38300...), copied byte-for-byte; the
 * other receipts are synthetic documents shaped by the production composer
 * (`compose.nim`) and are labelled as fixtures in their own `fixture` member.
 */
var results = [];
function record(id, ok, detail) {
  results.push({ id: id, ok: !!ok, detail: String(detail) });
}

function rowsOf(node) {
  var rows = [], stack = [node];
  while (stack.length > 0) {
    var current = stack.pop();
    if (current.tagName === "TR") { rows.push(current); }
    for (var i = 0; i < (current.childNodes || []).length; i += 1) {
      stack.push(current.childNodes[i]);
    }
  }
  return rows;
}
function tableFacts(node) {
  var facts = {};
  rowsOf(node).forEach(function (row) {
    var cells = (row.childNodes || []).map(function (cell) {
      return String(cell.textContent);
    });
    if (cells.length >= 2) { facts[cells[0]] = cells[1]; }
  });
  return facts;
}
function textOf(node) {
  var parts = [], stack = [node];
  while (stack.length > 0) {
    var current = stack.pop();
    if (current.tagName === "P") { parts.push(String(current.textContent)); }
    for (var i = 0; i < (current.childNodes || []).length; i += 1) {
      stack.push(current.childNodes[i]);
    }
  }
  return parts.join(" | ");
}
function buttonsOf(node) {
  var found = [], stack = [node];
  while (stack.length > 0) {
    var current = stack.pop();
    if (current.tagName === "BUTTON") { found.push(current); }
    for (var i = 0; i < (current.childNodes || []).length; i += 1) {
      stack.push(current.childNodes[i]);
    }
  }
  return found;
}

var JOB = "job-20261213T153619Z-0001";
var OTHER_JOB = "job-20261214T122710Z-0001";
var RECEIPT_URL = "/api/v1/diagnostics/" + JOB + "/receipt";

/* A device projection carrying an established surface observation. The
   measurement mirrors what `evidenceMeasurements()` publishes: exact decimal
   strings, and **no** `direct_io` or reader-error member, because the compact
   projection does not carry them. */
function surfaceDevice(jobId, measurement) {
  return {
    key: "8:144", kernel_name: "sdj", vendor: "IBM-ESXS",
    model: "ST9900805SS", capacity_bytes: "900185481216", protocol: "sas",
    evidence: {
      surface: {
        latest_established: {
          job_id: jobId, operation: "media_qualification",
          execution_state: "succeeded", observed_at: "2026-12-13T19:35:00Z",
          media_verdict: "INCOMPLETE", establishes_evidence: true,
          measurement: measurement, adverse: []
        },
        latest_attempt: null, attempts: []
      }
    }
  };
}
var MEASUREMENT = {
  bytes_read: "900185481216", capacity_bytes: "900185481216",
  coverage_basis_points: "10000", coverage_complete: true,
  duration_ms: "7198956", bytes_per_second: "125043892", transfers: "858484",
  thermal_min_celsius: "29", thermal_max_celsius: "31",
  thermal_observations: "122", thermal_approved_limit_celsius: "60",
  grown_defects: "2", grown_defects_relation: "unchanged",
  non_medium_errors_baseline: "55887", non_medium_errors: "55887"
};

/* A synthetic receipt with the shape `compose.nim` publishes. It is a
   FIXTURE: the `fixture` member names it as one so it can never be read as a
   physical acquisition. */
function fixtureReceipt(jobId, coverage, publication) {
  var receipt = {
    schema_version: 1, campaign_id: jobId, stage: "TERMINAL",
    verdict: "INCOMPLETE", fixture: "synthetic - not a physical acquisition",
    coverage: {
      capacity_bytes: 900185481216, bytes_read: 900185481216,
      bytes_requested: 900185481216, complete: true,
      coverage_basis_points: 10000, transfers: 858484, direct_io: true
    },
    timing: { duration_ms: 7198956, scan_duration_ms: 7198956,
              bytes_per_second: 125043892 },
    checkpoint_publication: { acknowledged: true,
      coverage_source: "terminal_outcome", covered_bytes: "900185481216" }
  };
  if (coverage) {
    Object.keys(coverage).forEach(function (key) {
      receipt.coverage[key] = coverage[key];
    });
  }
  if (publication) {
    Object.keys(publication).forEach(function (key) {
      receipt.checkpoint_publication[key] = publication[key];
    });
  }
  return receipt;
}
function serve(jobId, document_) {
  globalThis.__routes["/api/v1/diagnostics/" + jobId + "/receipt"] = document_;
}
function render(device) {
  var panel = document.createElement("div");
  buildSurface(panel, device);
  return panel;
}
/* The production cache is right to reuse a published receipt, so a witness
   that changes the served document starts from a cold cache, exactly as a
   fresh page load would. */
function clearReceipts() {
  receiptCache = {};
  receiptCacheOrder = [];
}
function serveFresh(jobId, document_) {
  clearReceipts();
  serve(jobId, document_);
}

/* ---- S01: an established direct_io=true is rendered ---------------------- */
serveFresh(JOB, fixtureReceipt(JOB));
var s01 = tableFacts(render(surfaceDevice(JOB, MEASUREMENT)));
record("S01", s01["direct I/O"] === "direct I/O", s01["direct I/O"]);

/* ---- S02: an explicit false stays distinguishable from unavailable ------- */
serveFresh(JOB, fixtureReceipt(JOB, { direct_io: false }));
var s02false = tableFacts(render(surfaceDevice(JOB, MEASUREMENT)));
var noIo = fixtureReceipt(JOB);
delete noIo.coverage.direct_io;
serveFresh(JOB, noIo);
var s02absent = tableFacts(render(surfaceDevice(JOB, MEASUREMENT)));
record("S02", s02false["direct I/O"] === "buffered - direct I/O is disabled" &&
  s02absent["direct I/O"] === "unavailable" &&
  s02false["direct I/O"] !== s02absent["direct I/O"],
  s02false["direct I/O"] + " / " + s02absent["direct I/O"]);

/* ---- S03: a requested extent below capacity is not replaced by it -------- */
serveFresh(JOB, fixtureReceipt(JOB, { bytes_requested: 100000000000 }));
var s03panel = render(surfaceDevice(JOB, MEASUREMENT));
var s03 = tableFacts(s03panel);
record("S03", s03["requested bytes"] === "100000000000 (93.1 GiB)" &&
  s03["capacity stated by the receipt"] === "900185481216 (838.4 GiB)" &&
  textOf(s03panel).indexOf("not replaced by the capacity") >= 0,
  s03["requested bytes"] + " / " + s03["capacity stated by the receipt"]);

/* ---- S04/S05/S06: a reader-error count, its zero and its absence --------- */
serveFresh(JOB, fixtureReceipt(JOB, { reader_errors: 0 }));
var s04 = tableFacts(render(surfaceDevice(JOB, MEASUREMENT)));
record("S04", s04["reader errors"] === "0", s04["reader errors"]);

serveFresh(JOB, fixtureReceipt(JOB, { reader_errors: 7 }));
var s05 = tableFacts(render(surfaceDevice(JOB, MEASUREMENT)));
record("S05", s05["reader errors"] === "7", s05["reader errors"]);

serveFresh(JOB, fixtureReceipt(JOB));
var s06 = tableFacts(render(surfaceDevice(JOB, MEASUREMENT)));
record("S06", s06["reader errors"] === "unavailable" &&
  s06["reader errors"] !== "0", s06["reader errors"]);

/* ---- S07: validated historical checkpoint coverage stays visible --------- */
serveFresh(JOB, fixtureReceipt(JOB));
var s07 = tableFacts(render(surfaceDevice(JOB, MEASUREMENT)));
record("S07", s07["checkpoint covered bytes"] === "900185481216 (838.4 GiB)" &&
  s07["checkpoint coverage source"] === "terminal_outcome",
  s07["checkpoint covered bytes"] + " / " + s07["checkpoint coverage source"]);

/* ---- S08: a missing publication digest does not establish durability ----- */
var s08panel = render(surfaceDevice(JOB, MEASUREMENT));
var s08 = tableFacts(s08panel);
record("S08", s08["checkpoint publication digest"] === "unavailable" &&
  textOf(s08panel).indexOf("acknowledged durability is not established") >= 0,
  s08["checkpoint publication digest"]);

/* ---- S13: a valid publication digest is visible, from the producer's own
   member name. S08 alone cannot distinguish "reads the right member" from
   "reads no member at all", so the positive half is asserted here: the worker
   writes `checkpoint_publication.publication_digest` and the rendered value
   must be that exact string. This is the witness NV-C01 reverses. ---------- */
var VALID_DIGEST =
  "9f2c0d7a4b1e8f36a5c9d0b7e4f1a2c3d4e5f60718293a4b5c6d7e8f90a1b2c3";
serveFresh(JOB, fixtureReceipt(JOB, {}, { publication_digest: VALID_DIGEST }));
var s13 = tableFacts(render(surfaceDevice(JOB, MEASUREMENT)));
record("S13", s13["checkpoint publication digest"] === VALID_DIGEST,
  s13["checkpoint publication digest"]);

/* ---- S09: full coverage does not turn INCOMPLETE into a PASS ------------- */
serveFresh(JOB, fixtureReceipt(JOB, { coverage_basis_points: 10000,
  bytes_requested: 900185481216, complete: true }));
var s09 = tableFacts(render(surfaceDevice(JOB, MEASUREMENT)));
record("S09", s09["coverage"] === "100.00%" &&
  s09["media verdict"] === "Incomplete" &&
  s09["receipt verdict"] === "INCOMPLETE" &&
  s09["media verdict"] !== "Attested",
  s09["coverage"] + " / " + s09["media verdict"] + " / " + s09["receipt verdict"]);

/* ---- S10: a late answer for a previous selection cannot contaminate ------ */
globalThis.__deferred = true;
clearReceipts();
var stalePanel = render(surfaceDevice(JOB, MEASUREMENT));
var currentPanel = render(surfaceDevice(OTHER_JOB, MEASUREMENT));
var staleFact = tableFacts(stalePanel);
var stalePending = globalThis.__pendingResponses[RECEIPT_URL];
if (stalePending) { stalePending.__settle(fixtureReceipt(JOB)); }
var lateFact = tableFacts(stalePanel);
record("S10", staleFact["checkpoint covered bytes"] === undefined &&
  lateFact["checkpoint covered bytes"] === undefined &&
  textOf(stalePanel).indexOf("reading the original receipt") >= 0,
  "late answer did not reach the abandoned panel");

/* the current panel must refuse a document that names another job */
var currentPending = globalThis.__pendingResponses[
  "/api/v1/diagnostics/" + OTHER_JOB + "/receipt"];
if (currentPending) { currentPending.__settle(fixtureReceipt(JOB)); }
record("S10b", textOf(currentPanel).indexOf("does not identify") >= 0,
  "a document naming another job is not rendered against this device");
globalThis.__deferred = false;
globalThis.__pendingResponses = {};

/* ---- S11: a retrieval failure is explicit and retryable ------------------ */
delete globalThis.__routes[RECEIPT_URL];
clearReceipts();
var failPanel = render(surfaceDevice(JOB, MEASUREMENT));
var failNote = textOf(failPanel);
var retry = buttonsOf(failPanel).filter(function (button) {
  return String(button.textContent).indexOf("retry") >= 0;
})[0];
serveFresh(JOB, fixtureReceipt(JOB));
if (retry) { retry.__fire("click"); }
var retried = tableFacts(failPanel);
record("S11", failNote.indexOf("could not be read") >= 0 && !!retry &&
  retried["direct I/O"] === "direct I/O",
  failNote.slice(0, 90) + " / retry=" + (!!retry));

/* ---- S12: the historical physical receipt renders its own evidence ------ */
var historical = (typeof __surfaceReceipt === "undefined") ? null : __surfaceReceipt;
if (!historical) {
  record("S12", false, "the conserved historical receipt was not supplied");
} else {
  serveFresh(JOB, historical);
  var s12panel = render(surfaceDevice(JOB, MEASUREMENT));
  var s12 = tableFacts(s12panel);
  record("S12", s12["direct I/O"] === "direct I/O" &&
    s12["requested bytes"] === "900185481216 (838.4 GiB)" &&
    s12["checkpoint covered bytes"] === "900185481216 (838.4 GiB)" &&
    s12["receipt verdict"] === "INCOMPLETE",
    s12["direct I/O"] + " / " + s12["requested bytes"] + " / " +
    s12["receipt verdict"]);
}

/* ---- RC01-RC17: receipt admission and exact numeric boundaries -----------
   Every assertion reads the production cache and the production numeric
   helpers; nothing here re-implements admission or arithmetic. ------------- */
clearReceipts();
record("RC01", receiptCacheGet(JOB) === null, "an unread cache holds nothing");
receiptCachePut(JOB, fixtureReceipt(JOB));
record("RC02", receiptCacheGet(JOB) !== null &&
  receiptNamesJob(fixtureReceipt(JOB), JOB) === true,
  "a receipt naming its own job is admitted under that job");
var contradiction = fixtureReceipt(JOB);
contradiction.service_job_id = OTHER_JOB;
receiptCacheForget("contradiction");
receiptCachePut(JOB, contradiction);
record("RC03", receiptCacheGet(JOB) === null,
  "contradictory identifiers admitted=" + (receiptCacheGet(JOB) !== null));
var wrongFamily = fixtureReceipt(JOB);
wrongFamily.operation = "sas_diagnostics";
receiptCacheForget(JOB);
receiptCachePut(JOB, wrongFamily);
record("RC04", receiptCacheGet(JOB) === null,
  "a diagnostic receipt admitted as surface=" + (receiptCacheGet(JOB) !== null));
clearReceipts();
receiptCachePut(JOB, { available: false });
record("RC05", receiptCacheGet(JOB) === null, "an invalid positive response is refused");
receiptCachePut(JOB, fixtureReceipt(JOB));
record("RC06", receiptCacheGet(JOB) !== null,
  "a valid response is admitted after an invalid one");
record("RC07", receiptExact({ bytes_requested: 0 }, "bytes_requested") === "0",
  "an established zero is a value");
record("RC08", receiptExact({}, "bytes_requested") === null,
  "a missing observation is unavailable");
clearReceipts();
for (var rc = 0; rc < 12; rc += 1) {
  receiptCachePut("jobRC-" + rc, fixtureReceipt("jobRC-" + rc));
}
var rcKeys = Object.keys(receiptCache).length;
record("RC09", rcKeys <= receiptCacheLimit, "occupancy " + rcKeys +
  " of limit " + receiptCacheLimit);
record("RC10", receiptCacheGet("jobRC-0") === null &&
  receiptCacheGet("jobRC-11") !== null,
  "insertion-order eviction removed the oldest and kept the newest");
receiptCacheForget("jobRC-0");
receiptCachePut("jobRC-0", fixtureReceipt("jobRC-0"));
record("RC10b", receiptCacheGet("jobRC-0") !== null, "an evicted entry can be refetched");
clearReceipts();
record("RC13", exactCountText(9007199254740991) === "9007199254740991",
  "the maximum safe integer is exact");
record("RC14", exactCountText(9007199254740993) !== "9007199254740993",
  "an unsafe Number is not presented as the exact value: " +
  exactCountText(9007199254740993));
record("RC15", exactCountText("9007199254740993") === "9007199254740993",
  "an exact decimal string above the safe range survives");
record("RC16", exactCountText("12a") === "" && exactCountText("-5") === "" &&
  exactCountText("1.5") === "" && exactCountText("") === "",
  "invalid decimal representations are refused");
record("RC17", exactAddText("9007199254740993", "7") === "9007199254741000",
  "exact sum above the safe range: " +
  exactAddText("9007199254740993", "7"));

/* ---- RC12/RC18: the original is immutable, and a partial population is
   disclosed rather than presented as a whole-fleet total. ------------------ */
var rcBefore = JSON.stringify(__surfaceReceipt);
var rcCopy = JSON.parse(rcBefore);
rcCopy.campaign_id = OTHER_JOB;
receiptCachePut(OTHER_JOB, rcCopy);
receiptCacheGet(OTHER_JOB);
receiptCacheForget(OTHER_JOB);
record("RC12", JSON.stringify(__surfaceReceipt) === rcBefore,
  "cache churn left the served original byte-identical (" +
  rcBefore.length + " characters)");
/* One device publishes a capacity, one publishes none, one publishes a value
   that is not a non-negative integer. The rendered figure must state the
   population it covers instead of reading as a total over all three. */
var rcSavedDevices = lastDevices;
lastDevices = [{ capacity_bytes: "1000" }, {}, { capacity_bytes: "abc" }];
renderFleet({ device_count: 3 });
/* The population is disclosed in the **visible** label, which is where the
   figure is read; the per-device exclusion reasons live in the title. A witness
   that looked only at textContent would report the disclosure missing when it is
   present, so both places are read and each is asserted where it actually is. */
var rcFleetNode = document.getElementById("fleet");
var rcFleetText = rcFleetNode.textContent;
/* Local traversal: `walk` belongs to the diagnostic witness, and borrowing it
   here crashed the transcript instead of asserting anything. */
var rcFleetTitles = [];
function rcCollectTitles(node) {
  if (!node) { return; }
  if (node.getAttribute) { rcFleetTitles.push(String(node.getAttribute("title") || "")); }
  var kids = node.childNodes || [];
  for (var t = 0; t < kids.length; t += 1) { rcCollectTitles(kids[t]); }
}
rcCollectTitles(rcFleetNode);
var rcFleetTitle = rcFleetTitles.join(" ");
record("RC18", rcFleetText.indexOf("observed for 1 of 3 devices") >= 0 &&
  rcFleetTitle.indexOf("not a non-negative integer") >= 0,
  "population in label=" + (rcFleetText.indexOf("observed for 1 of 3 devices") >= 0) +
  " exclusion in title=" + (rcFleetTitle.indexOf("not a non-negative integer") >= 0));
lastDevices = rcSavedDevices;

/* ---- summary ------------------------------------------------------------ */
var failed = results.filter(function (item) { return !item.ok; });
results.forEach(function (item) {
  print((item.ok ? "ok   " : "FAIL ") + item.id + "  " + item.detail);
});
print("passed: " + (results.length - failed.length) + "  failed: " + failed.length);
if (failed.length > 0) { quit(1); }
