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
/* RC05 - the identity is CORRECT and the receipt semantics are not. The
   previous witness inserted `{ available: false }`, a document with no
   identifier at all, so it proved only that a nameless document is refused and
   left the identity-only document - the actual defect - untested. Refusing the
   nameless case is necessary and not sufficient. */
receiptCachePut(JOB, { campaign_id: JOB });
record("RC05", receiptCacheGet(JOB) === null,
  "an identity-only document with the correct job is refused");
receiptCachePut(JOB, fixtureReceipt(JOB));
record("RC06", receiptCacheGet(JOB) !== null,
  "a valid response is admitted after a semantically invalid one");

/* ---- the surface-family population --------------------------------------
   Every document below carries the CORRECT job identity, so a refusal cannot
   come from failing the identity test while the property under test goes
   unexercised. The admission decision is made by the real cache insertion path
   (`receiptCachePut`), not by a reimplementation of the rule. */
clearReceipts();
function rcSurfaceAdmits(receipt) {
  receiptCacheForget(JOB);
  receiptCachePut(JOB, receipt);
  return receiptCacheGet(JOB) !== null;
}
var rcFamily = [
  ["unknown operation family",
    { campaign_id: JOB, operation: "not_a_surface_operation" }, false],
  ["no operation member and no surface assessment",
    { campaign_id: JOB, stage: "TERMINAL", verdict: "INCOMPLETE" }, false],
  ["a diagnostic operation presented as surface evidence",
    { campaign_id: JOB, operation: "sas_diagnostics" }, false],
  ["an operation family that is not a scalar name",
    { campaign_id: JOB, operation: ["surface_read"] }, false],
  ["coverage contradicts itself: bytes read exceed capacity",
    { campaign_id: JOB, stage: "TERMINAL", verdict: "INCOMPLETE",
      coverage: { capacity_bytes: "100", bytes_read: "200", complete: true } },
    false],
  ["coverage contradicts itself: basis points above 10000",
    { campaign_id: JOB, stage: "TERMINAL", verdict: "INCOMPLETE",
      coverage: { coverage_basis_points: "10001", complete: true } }, false],
  ["exact coverage above the safe integer range, self-consistent",
    { campaign_id: JOB, stage: "TERMINAL", verdict: "INCOMPLETE",
      coverage: { capacity_bytes: "900185481216", bytes_read: "900185481216",
        coverage_basis_points: "10000", complete: true } }, true],
  ["the published surface_read family",
    { campaign_id: JOB, operation: "surface_read", stage: "TERMINAL",
      verdict: "INCOMPLETE",
      coverage: { capacity_bytes: "10", bytes_read: "10", complete: true } }, true],
  ["the published media_qualification family",
    { campaign_id: JOB, operation: "media_qualification", stage: "TERMINAL",
      verdict: "INCOMPLETE",
      coverage: { capacity_bytes: "10", bytes_read: "10", complete: true } }, true]
];
var rcFamilyBad = [];
rcFamily.forEach(function (rcCase) {
  var admitted = rcSurfaceAdmits(rcCase[1]);
  if (admitted !== rcCase[2]) {
    rcFamilyBad.push(rcCase[0] + " => admitted=" + admitted);
  }
});
record("RC19", rcFamilyBad.length === 0,
  rcFamilyBad.length === 0
    ? "surface family admission agrees on " + rcFamily.length + " documents"
    : rcFamilyBad.join("; "));

/* RC20 - historical compatibility is EXERCISED, never assumed.
   The previous witness was `historical === null || rcSurfaceAdmits(historical)`,
   so an absent fixture produced PASS: absence of the historical receipt is not
   evidence that the compatibility rule still admits it. The fixture must now
   exist, carry the expected identity, keep its published coverage, and survive
   the real admission path. A missing fixture fails the witness; it never passes. */
clearReceipts();
var rc20Problems = [];
if (historical === null) {
  rc20Problems.push("historical receipt fixture absent - compatibility not exercised");
} else {
  if (historical.campaign_id !== JOB)
    rc20Problems.push("historical identity is " + historical.campaign_id + ", expected " + JOB);
  if (!historical.coverage || historical.coverage.complete !== true)
    rc20Problems.push("historical coverage member does not state complete coverage");
  if (!rcSurfaceAdmits(historical))
    rc20Problems.push("historical receipt refused by the admission path");
}
if (!rcSurfaceAdmits(fixtureReceipt(JOB)))
  rc20Problems.push("supported synthetic receipt refused by the admission path");
record("RC20", rc20Problems.length === 0,
  rc20Problems.length === 0
    ? "the loaded historical receipt (identity " + historical.campaign_id +
      ", preserved coverage) and a supported synthetic receipt are admitted"
    : rc20Problems.join("; "));

/* RC33 - the residual admission counterexamples of the 2026-12-16 review, each
   inside an otherwise valid surface receipt envelope so a refusal cannot come
   from the family or identity test. S02/S03 were falsely admitted (an object is
   not an observation; a malformed quantity must not skip the checks that
   quantity is subject to) and S05/S06 were falsely refused (leading zeroes name
   the same quantity). */
function rc33Envelope(coverage) {
  var doc = { campaign_id: JOB, stage: "TERMINAL", verdict: "INCOMPLETE" };
  if (coverage !== undefined) { doc.coverage = coverage; }
  return doc;
}
var rc33Cases = [
  ["S01 an empty object establishes nothing", rc33Envelope(undefined), false],
  ["S02 coverage replaced by {complete:true}", rc33Envelope({ complete: true }), false],
  ["S03 malformed basis points \"oops\" beside complete coverage",
    rc33Envelope({ capacity_bytes: "900185481216", bytes_read: "900185481216",
      coverage_basis_points: "oops", complete: true }), false],
  ["S04 half the surface claimed as 9999 basis points",
    rc33Envelope({ capacity_bytes: "100", bytes_read: "50",
      coverage_basis_points: "9999", complete: true }), false],
  ["S04b half the surface claimed as 9999 basis points while disclaiming completion",
    rc33Envelope({ capacity_bytes: "100", bytes_read: "50",
      coverage_basis_points: "9999", complete: false }), false],
  ["S05 capacity \"0010\" against read \"10\"", rc33Envelope({ capacity_bytes: "0010",
    bytes_read: "10", coverage_basis_points: "10000", complete: true }), true],
  ["S06 basis points spelled \"010000\"", rc33Envelope({ capacity_bytes: "10",
    bytes_read: "10", coverage_basis_points: "010000", complete: true }), true]
];
var rc33Bad = [];
rc33Cases.forEach(function (rcCase) {
  var admitted = rcSurfaceAdmits(rcCase[1]);
  if (admitted !== rcCase[2]) { rc33Bad.push(rcCase[0] + " => admitted=" + admitted); }
});
record("RC33", rc33Bad.length === 0,
  rc33Bad.length === 0
    ? "residual admission matrix agrees on " + rc33Cases.length + " envelopes"
    : rc33Bad.join("; "));

/* RC34 - arithmetic and semantic invariants beyond the admission matrix: exact
   magnitudes past the safe integer range, the incumbent basis-point ratio, valid
   partial coverage, and two shapes that are not exact quantities at all. */
var rc34BigCapacity = "9007199254740993";
var rc34Half = "4503599627370496";
var rc34Cases = [
  ["above the safe integer range, self-consistent",
    rc33Envelope({ capacity_bytes: rc34BigCapacity, bytes_read: rc34BigCapacity,
      coverage_basis_points: "10000", complete: true }), true],
  ["above the safe integer range, correct partial ratio (4999)",
    rc33Envelope({ capacity_bytes: rc34BigCapacity, bytes_read: rc34Half,
      coverage_basis_points: "4999", complete: false }), true],
  ["above the safe integer range, contradictory ratio (9999)",
    rc33Envelope({ capacity_bytes: rc34BigCapacity, bytes_read: rc34Half,
      coverage_basis_points: "9999", complete: false }), false],
  ["valid partial coverage below the full surface",
    rc33Envelope({ capacity_bytes: "1000", bytes_read: "250",
      coverage_basis_points: "2500", complete: false }), true],
  ["a fractional byte count is not an exact quantity",
    rc33Envelope({ capacity_bytes: "10", bytes_read: 1.5 }), false],
  ["an unsafe Number byte count is not an exact quantity",
    rc33Envelope({ capacity_bytes: JSON.parse("9007199254740993") }), false]
];
var rc34Bad = [];
rc34Cases.forEach(function (rcCase) {
  var admitted = rcSurfaceAdmits(rcCase[1]);
  if (admitted !== rcCase[2]) { rc34Bad.push(rcCase[0] + " => admitted=" + admitted); }
});
if (basisPointExpectation(rc34Half, rc34BigCapacity) !== "4999")
  rc34Bad.push("basisPointExpectation disagrees with the incumbent ratio");
if (basisPointExpectation("900185481216", "900185481216") !== "10000")
  rc34Bad.push("a complete surface does not yield 10000 basis points");
record("RC34", rc34Bad.length === 0,
  rc34Bad.length === 0
    ? "exact arithmetic and semantic matrix agrees on " + rc34Cases.length + " envelopes"
    : rc34Bad.join("; "));

/* RC35 - coverage completeness and the qualification verdict are separate facts.
   A receipt that covered the whole surface and still returned INCOMPLETE must be
   admitted, with its verdict unchanged: the verdict is the reader's conclusion
   about the medium, not a statement about how much was read. */
var rc35Full = rc33Envelope({ capacity_bytes: "10", bytes_read: "10",
  coverage_basis_points: "10000", complete: true });
var rc35Admitted = rcSurfaceAdmits(rc35Full);
record("RC35", rc35Admitted && rc35Full.verdict === "INCOMPLETE",
  "complete coverage with an independent INCOMPLETE verdict is admitted and its verdict is not rewritten");
clearReceipts();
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
/* RC14 - the exact-integer admission rule, exercised on BOTH presentation
   boundaries that publish an exact integer: capacity arithmetic
   (`exactCountText`) and the receipt's byte counts (`receiptExact`). The two
   must agree case for case, so one rule is proven rather than two behaviours.

   This witness previously asserted INEQUALITY between the rendered text and the
   literal `9007199254740993`. That literal is not the value: JavaScript already
   denotes 9007199254740992 for it, so the assertion passed precisely when the
   function published the corrupted value as an exact one - a witness that
   accepted the violation it was written to detect. The property is REFUSAL, and
   every expected value below is stated from the language's own semantics of the
   input, never read back from the function under test. */
var rc14Cases = [
  ["number zero", 0, "0"],
  ["string zero", "0", "0"],
  ["maximum safe integer", 9007199254740991, "9007199254740991"],
  ["unsafe number", 9007199254740992, ""],
  ["corrupted by the Number representation", JSON.parse("9007199254740993"), ""],
  ["exact decimal string above the safe range", "9007199254740993",
    "9007199254740993"],
  ["unsigned 64-bit maximum", "18446744073709551615", "18446744073709551615"],
  ["negative", -1, ""],
  ["fractional number", 1.5, ""],
  ["not a number", NaN, ""],
  ["infinite", Infinity, ""],
  ["boolean", true, ""],
  ["exponent notation", "1e9", ""],
  ["fractional string", "12.5", ""],
  ["empty string", "", ""],
  ["null", null, ""],
  ["undefined", undefined, ""],
  ["non-digit characters", "12a", ""],
  ["leading sign", "+5", ""]
];
var rc14Bad = [];
for (var rc14i = 0; rc14i < rc14Cases.length; rc14i += 1) {
  var rc14c = rc14Cases[rc14i];
  var rc14Capacity = exactCountText(rc14c[1]);
  var rc14Receipt = receiptExact({ v: rc14c[1] }, "v");
  var rc14Wanted = rc14c[2] === "" ? null : rc14c[2];
  if (rc14Capacity !== rc14c[2]) {
    rc14Bad.push("capacity " + rc14c[0] + " => " + JSON.stringify(rc14Capacity));
  }
  if (rc14Receipt !== rc14Wanted) {
    rc14Bad.push("receipt " + rc14c[0] + " => " + JSON.stringify(rc14Receipt));
  }
}
/* The premise of the unsafe cases: the corrupted input really is corrupted.
   Stated from the language, so a runtime that preserved the digit would make
   this witness fail loudly instead of passing vacuously. */
var rc14Premise = JSON.parse("9007199254740993") === 9007199254740992;
record("RC14", rc14Premise && rc14Bad.length === 0,
  rc14Bad.length === 0
    ? "both boundaries admit exactly " + rc14Cases.length + " input classes"
    : "admitted-vs-refused mismatch: " + rc14Bad.join("; "));
record("RC15", exactCountText("9007199254740993") === "9007199254740993",
  "an exact decimal string above the safe range survives");
record("RC16", exactCountText("12a") === "" && exactCountText("-5") === "" &&
  exactCountText("1.5") === "" && exactCountText("") === "",
  "invalid decimal representations are refused");
record("RC17", exactAddText("9007199254740993", "7") === "9007199254741000" &&
  exactAddText(exactAddText("9007199254740991", "9007199254740991"), "3") ===
    "18014398509481985",
  "exact sums above the safe range, one term of which is a two-device sum: " +
  exactAddText(exactAddText("9007199254740991", "9007199254740991"), "3"));

/* ---- RC12/RC18: the original is immutable, and a partial population is
   disclosed rather than presented as a whole-fleet total. ------------------ */
var rcBefore = JSON.stringify(__surfaceReceipt);
/* An absent fixture is an absence, not a crash: `JSON.parse("null")` is null, and
   dereferencing it aborted the whole transcript with an unrelated TypeError
   before RC20 could report that compatibility had not been exercised. The copy
   witness therefore states the absence as its own failure, so an absent fixture
   discriminates the witnesses that own it instead of the engine. */
var rcCopy = JSON.parse(rcBefore);
var rcCopySupplied = rcCopy !== null && typeof rcCopy === "object";
if (rcCopySupplied) {
  rcCopy.campaign_id = OTHER_JOB;
  receiptCachePut(OTHER_JOB, rcCopy);
  receiptCacheGet(OTHER_JOB);
  receiptCacheForget(OTHER_JOB);
}
record("RC12", rcCopySupplied && JSON.stringify(__surfaceReceipt) === rcBefore,
  rcCopySupplied
    ? "cache churn left the served original byte-identical (" +
      rcBefore.length + " characters)"
    : "the served historical fixture was absent, so no original could be conserved");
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

/* ---- F22: semantic invalidity beside a correct family and identity -------
   Every document below carries the requested job identity, and RC22-RC24 also
   carry a known surface operation, so identity AND family both match. What each
   one lacks is semantic validity, and admission has to refuse on that ground
   alone. These exercise the production `receiptCachePut` path, not a copy of
   the rule. */
function f22Doc(coverage) {
  var doc = fixtureReceipt(JOB);
  /* A KNOWN surface operation, so family membership is explicit and the
     historical fallback is not what refuses these documents. Each refusal is
     then attributable to the semantic guard actually under test. */
  doc.operation = "surface_read";
  doc.coverage = coverage;
  return doc;
}
clearReceipts();
receiptCachePut(JOB, { operation: "surface_read", campaign_id: JOB });
record("RC21", receiptCacheGet(JOB) === null,
  "a known surface operation with only an identifier is refused");
clearReceipts();
receiptCachePut(JOB, f22Doc([{ bytes_read: "1", capacity_bytes: "100" }]));
record("RC22", receiptCacheGet(JOB) === null,
  "an array-shaped coverage document is refused");
clearReceipts();
receiptCachePut(JOB, f22Doc({ complete: true, capacity_bytes: "100",
  bytes_read: "1", coverage_basis_points: "10000" }));
record("RC23", receiptCacheGet(JOB) === null,
  "complete=true beside 1 of 100 bytes is refused");
clearReceipts();
receiptCachePut(JOB, f22Doc({ complete: false, capacity_bytes: "100",
  bytes_read: "200", coverage_basis_points: "10001" }));
record("RC24", receiptCacheGet(JOB) === null,
  "complete=false beside 200 of 100 bytes and 10001 basis points is refused");
/* Refusing contradiction must not refuse honest partial coverage: a receipt that
   contradicts nothing stays admissible, so the rule discriminates rather than
   rejecting every partial observation. */
clearReceipts();
receiptCachePut(JOB, f22Doc({ complete: false, capacity_bytes: "100",
  bytes_read: "50", coverage_basis_points: "5000" }));
record("RC25", receiptCacheGet(JOB) !== null,
  "a truthful partial coverage document is admitted");

/* ---- F21: exact decimal comparison on canonical magnitudes ---------------
   The comparison must compare quantities, not spellings: a padded decimal names
   the same value and must not be called greater merely because it is longer. No
   step routes a digit string through Number, so a 64-bit count keeps its exact
   digits. */
record("RC26", exactDecimalGreater("0010", "10") === false &&
  exactDecimalGreater("10", "0010") === false,
  "a padded decimal is not greater than its unpadded equal");
record("RC27", exactDecimalGreater("9", "0010") === false &&
  exactDecimalGreater("0010", "9") === true,
  "9 is not greater than 0010, and 0010 is greater than 9");
record("RC28", exactDecimalGreater("100", "99") === true &&
  exactDecimalGreater("000", "0") === false,
  "length decides magnitudes, and a padded zero equals zero");
record("RC29",
  exactDecimalGreater("9007199254740993", "9007199254740992") === true &&
  exactDecimalGreater("18446744073709551615", "18446744073709551615") === false &&
  exactIntegerText("9007199254740993") === "9007199254740993",
  "past 2^53 the exact text still decides, and uint64 max equals itself");
record("RC30",
  exactIntegerText("0") === "0" && exactIntegerText(0) === "0" &&
  exactIntegerText(9007199254740991) === "9007199254740991" &&
  exactIntegerText(true) === "" && exactIntegerText(1.5) === "" &&
  exactIntegerText(-1) === "" && exactIntegerText(" 1") === "" &&
  exactIntegerText("+1") === "" && exactIntegerText("1e3") === "" &&
  exactIntegerText({}) === "" && exactIntegerText([]) === "" &&
  exactIntegerText(Infinity) === "" && exactIntegerText(NaN) === "",
  "exact integers and an established zero admitted, everything else refused");

/* ---- F22: the two guards that need a witness of their own ---------------
   NV-R03 (closed-vocabulary membership) and NV-R04 (the basis-point ceiling)
   discriminated against NOTHING until these two documents existed: every
   document in the earlier population was already refused by a neighbouring
   guard, so neither rule was independently witnessed. Each document below is
   refused by exactly one of them. */
clearReceipts();
var rc31Doc = f22Doc({ complete: false, capacity_bytes: "100",
  bytes_read: "50", coverage_basis_points: "5000" });
/* An invented family beside otherwise valid coverage: only the closed
   vocabulary refuses it, so NV-R03 has a population to break. */
rc31Doc.operation = "surface_telemetry";
receiptCachePut(JOB, rc31Doc);
record("RC31", receiptCacheGet(JOB) === null,
  "an invented operation family is not surface evidence");
/* Basis points above the maximum, with bytes_read within capacity and NO
   completion claim: only the basis-point ceiling refuses it, so NV-R04 has a
   population to break. */
clearReceipts();
receiptCachePut(JOB, f22Doc({ complete: false, capacity_bytes: "100",
  bytes_read: "50", coverage_basis_points: "10001" }));
record("RC32", receiptCacheGet(JOB) === null,
  "basis points above the maximum are refused without a completion claim");

/* ---- summary ------------------------------------------------------------ */
var failed = results.filter(function (item) { return !item.ok; });
results.forEach(function (item) {
  print((item.ok ? "ok   " : "FAIL ") + item.id + "  " + item.detail);
});
print("passed: " + (results.length - failed.length) + "  failed: " + failed.length);
if (failed.length > 0) { quit(1); }
