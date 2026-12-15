/* W2 / FL01-FL16 and L01-L16 - frontend lifecycle qualification.
 *
 * Concatenated **after** the actual served dashboard script (the bytes the
 * production module renders through DashboardHtml) and after the established
 * DOM shim. Nothing here reimplements the frontend: every case calls production
 * functions - refresh, appendDiagnosticPanel, openCorrectedInterpretation,
 * selectDevice, renderDevices, renderDetail, operationCard, terminalState,
 * diagCachePut/Get - and reads production state (diagCache, diagCacheOrder, ui).
 *
 * This establishes JAVASCRIPT_LOGIC_QUALIFIED only. It does not establish real
 * DOM attachment, focus, layout, CSP enforcement or visual acceptance.
 */
var w2Out = [];
function L(id, ok, detail) {
  w2Out.push((ok ? "PASS " : "FAIL ") + id + " " + (detail || ""));
}

var w2Clock = 1700000000000;
Date.now = function () { return w2Clock; };

function cacheReset() {
  Object.keys(diagCache).forEach(function (k) { delete diagCache[k]; });
  diagCacheOrder.length = 0;
  w2Clock = 1700000000000;
}
function routesReset() {
  globalThis.__routes = {};
  globalThis.__deferred = false;
  globalThis.__pendingResponses = {};
  globalThis.__requests.length = 0;
}
function panelOf(box) {
  var found = box.querySelectorAll("details");
  return found.length === 0 ? null : found[0];
}
function detailText() {
  var box = document.getElementById("detail");
  return box ? box.textContent : "";
}
function deviceDoc(list) { return { devices: list, complete: true }; }

/* ---------------------------- L01 ------------------------------------------
 * An older detail response cannot replace a newer one: the newer answer is
 * applied and cached, and the older answer is recognised as a stale generation.
 */
function l01() {
  cacheReset(); routesReset();
  globalThis.__deferred = true;
  var box = document.createElement("div");
  appendDiagnosticPanel(box, "J-L01");
  var det = panelOf(box);
  det.open = true;
  det.__fire("toggle");
  var older = globalThis.__pendingResponses["/api/v1/diagnostics/J-L01"];
  det.__fire("toggle");
  var newer = globalThis.__pendingResponses["/api/v1/diagnostics/J-L01"];
  var NEWER = { available: true, job_id: "J-L01", marker: "newer" };
  var OLDER = { available: true, job_id: "J-L01", marker: "older" };
  newer.__settle(NEWER);
  var appliedNewer = diagCacheGet(diagCacheKey("J-L01", "original", 0)) === NEWER;
  older.__settle(OLDER);
  var keptNewer = diagCacheGet(diagCacheKey("J-L01", "original", 0)) === NEWER;
  L("L01", appliedNewer && keptNewer,
    "newer response applied and cached; older stale generation ignored");
}

/* ---------------------------- L02 ------------------------------------------
 * An older interpretation cannot replace a newer interpretation.
 */
function l02() {
  cacheReset(); routesReset();
  globalThis.__deferred = true;
  openCorrectedInterpretation("J-L02");
  var older = globalThis.__pendingResponses[
    "/api/v1/diagnostics/J-L02/interpretation"];
  openCorrectedInterpretation("J-L02");
  var newer = globalThis.__pendingResponses[
    "/api/v1/diagnostics/J-L02/interpretation"];
  var NEWER = { available: true, state: "bound",
                binding: { source_receipt_sha256: "newer" } };
  var OLDER = { available: true, state: "bound",
                binding: { source_receipt_sha256: "older" } };
  newer.__settle(NEWER);
  var applied = diagCacheGet(diagCacheKey("J-L02", "derived", 0)) === NEWER;
  older.__settle(OLDER);
  var kept = diagCacheGet(diagCacheKey("J-L02", "derived", 0)) === NEWER;
  L("L02", applied && kept,
    "newer interpretation applied and cached; older ignored");
}

/* ---------------------------- L03 ------------------------------------------
 * A response for device A cannot corrupt the selected device B.
 */
function l03() {
  cacheReset(); routesReset();
  var A = { key: "8:0", selection_identity: "wwn:AA", serial: "SERIAL-A",
            heading: "sda", evidence: {} };
  var B = { key: "8:16", selection_identity: "wwn:BB", serial: "SERIAL-B",
            heading: "sdb", evidence: {} };
  renderDevices(deviceDoc([A, B]));
  selectDevice("wwn:BB");
  var showsB = detailText().indexOf("SERIAL-B") >= 0;
  globalThis.__deferred = true;
  var box = document.createElement("div");
  appendDiagnosticPanel(box, "J-A");
  var det = panelOf(box);
  det.open = true;
  det.__fire("toggle");
  var pending = globalThis.__pendingResponses["/api/v1/diagnostics/J-A"];
  pending.__settle({ available: true, job_id: "J-A", marker: "A" });
  var stillB = detailText().indexOf("SERIAL-B") >= 0 && ui.selected === "wwn:BB";
  L("L03", showsB && stillB,
    "device A projection confined to A's panel; B remains selected");
}

/* ---------------------------- L04 ------------------------------------------
 * A replacement device does not inherit a transient selection.
 */
function l04() {
  cacheReset(); routesReset();
  var first = { key: "8:32", serial: "SERIAL-1", model: "MODEL", evidence: {} };
  renderDevices(deviceDoc([first]));
  var key = selectKeyOf(first);
  selectDevice(key);
  var selectedTransient = ui.selected === key && key.indexOf("transient:") === 0;
  var replacement = { key: "8:32", serial: "SERIAL-2", model: "MODEL",
                      evidence: {} };
  renderDevices(deviceDoc([replacement]));
  renderDetail();
  var dropped = ui.selected === "" && detailText().indexOf("SERIAL-2") < 0;
  L("L04", selectedTransient && dropped,
    "transient selection dropped on replacement; nothing inherited");
}

/* ---------------------------- L05 ------------------------------------------
 * A stable device selection survives a compatible refresh.
 */
function l05() {
  cacheReset(); routesReset();
  var device = { key: "8:48", selection_identity: "wwn:CC", serial: "SERIAL-C",
                 heading: "sdc", evidence: {} };
  renderDevices(deviceDoc([device]));
  selectDevice("wwn:CC");
  renderDevices(deviceDoc([device]));
  renderDetail();
  L("L05", ui.selected === "wwn:CC" && detailText().indexOf("SERIAL-C") >= 0,
    "stable selection and its detail survive a compatible refresh");
}

/* ---------------------------- L06 ------------------------------------------
 * A selected interpretation survives a compatible refresh: the re-derived
 * panel requests the interpretation the operator chose.
 */
function l06() {
  cacheReset(); routesReset();
  ui.diagChoice["diag-J-L06"] = "derived";
  globalThis.__deferred = true;
  var box = document.createElement("div");
  appendDiagnosticPanel(box, "J-L06");
  var det = panelOf(box);
  det.open = true;
  det.__fire("toggle");
  var url = globalThis.__requests[globalThis.__requests.length - 1] || "";
  L("L06", url === "/api/v1/diagnostics/J-L06/interpretation",
    "chosen interpretation preserved across a re-mount: " + url);
}

/* ---------------------------- L07 ------------------------------------------
 * A selected page survives a compatible refresh: the re-derived panel requests
 * the page the operator chose rather than returning to page zero.
 */
function l07() {
  cacheReset(); routesReset();
  ui.diagPage["diag-J-L07"] = 3;
  globalThis.__deferred = true;
  var box = document.createElement("div");
  appendDiagnosticPanel(box, "J-L07");
  var det = panelOf(box);
  det.open = true;
  det.__fire("toggle");
  var url = globalThis.__requests[globalThis.__requests.length - 1] || "";
  L("L07", url === "/api/v1/diagnostics/J-L07/events/3",
    "chosen page preserved across a re-mount: " + url);
}

/* ---------------------------- L08 ------------------------------------------
 * A superseded derived interpretation is genuinely refetched after TTL: the
 * entry is not served past its freshness window and the panel issues a new
 * request rather than reusing the stale document.
 */
function l08() {
  cacheReset(); routesReset();
  var key = diagCacheKey("J-L08", "derived", 0);
  var stale = { available: true, state: "bound",
                binding: { source_receipt_sha256: "stale" } };
  diagCachePut(key, stale, true);
  var cachedBefore = diagCacheGet(key) === stale;
  w2Clock += diagDerivedTtlMs + 1;
  var servedAfterTtl = diagCacheGet(key);
  globalThis.__deferred = true;
  openCorrectedInterpretation("J-L08");
  var refetched = Object.prototype.hasOwnProperty.call(
    globalThis.__pendingResponses, "/api/v1/diagnostics/J-L08/interpretation");
  L("L08", cachedBefore && servedAfterTtl === null && refetched,
    "stale derived entry expires and is refetched after TTL");
}

/* ---------------------------- L09 ------------------------------------------
 * A negative response followed by a valid response is not poisoned: the
 * negative answer is presented but not retained, so the valid answer is what a
 * later read sees.
 */
function l09() {
  cacheReset(); routesReset();
  var key = diagCacheKey("J-L09", "original", 0);
  diagCachePut(key, { available: false, state: "absent" }, false);
  var afterNegative = diagCacheGet(key);
  var valid = { available: true, job_id: "J-L09", marker: "valid" };
  diagCachePut(key, valid, false);
  var afterValid = diagCacheGet(key) === valid;
  L("L09", afterNegative === null && afterValid,
    "negative answer not retained; later valid answer is served");
}

/* ---------------------------- L10 ------------------------------------------
 * A cache hit updates the LRU ordering without renewing freshness.
 */
function l10() {
  cacheReset(); routesReset();
  var a = { available: true, job_id: "A" };
  var b = { available: true, job_id: "B" };
  var c = { available: true, job_id: "C" };
  diagCachePut(diagCacheKey("A", "original", 0), a, false);
  diagCachePut(diagCacheKey("B", "original", 0), b, false);
  diagCachePut(diagCacheKey("C", "original", 0), c, false);
  var orderBefore = diagCacheOrder.slice();
  diagCacheGet(diagCacheKey("A", "original", 0));
  var orderAfter = diagCacheOrder.slice();
  L("L10",
    orderBefore.join(",") === "A|original|0,B|original|0,C|original|0" &&
      orderAfter.join(",") === "B|original|0,C|original|0,A|original|0",
    "hit moved A to the most-recently-used end");
}

/* ---------------------------- L11 ------------------------------------------
 * A cache hit does not renew the derived freshness stamp: repeated reuse does
 * not keep a supersedable interpretation alive past its window.
 */
function l11() {
  cacheReset(); routesReset();
  var key = diagCacheKey("J-L11", "derived", 0);
  var doc = { available: true, state: "bound",
              binding: { source_receipt_sha256: "aa11" } };
  diagCachePut(key, doc, true);
  w2Clock += 3000;
  var hitInsideWindow = diagCacheGet(key) === doc;
  w2Clock += 1500;                       /* 4500 > diagDerivedTtlMs */
  var servedPastWindow = diagCacheGet(key);
  L("L11", hitInsideWindow && servedPastWindow === null,
    "reuse inside the window did not extend it");
}

/* ---------------------------- L12 ------------------------------------------
 * Eviction conserves the cache and the recency index: neither grows past the
 * limit and both name the same keys.
 */
function l12() {
  cacheReset(); routesReset();
  var i = 0;
  for (i = 0; i < diagCacheLimit + 6; i += 1) {
    diagCachePut(diagCacheKey("E" + i, "original", 0),
                 { available: true, job_id: "E" + i }, false);
  }
  var size = Object.keys(diagCache).length;
  var order = diagCacheOrder.length;
  var conserved = size === diagCacheLimit && order === diagCacheLimit;
  var firstSixGone = true;
  for (i = 0; i < 6; i += 1) {
    if (diagCacheGet(diagCacheKey("E" + i, "original", 0)) !== null) {
      firstSixGone = false;
    }
  }
  L("L12", conserved && firstSixGone,
    "cache=" + size + " order=" + order + "; six oldest evicted");
}

/* ---------------------------- L13 ------------------------------------------
 * Pagination works after eviction/refetch: an evicted page is genuinely
 * re-requested rather than served from a stale entry.
 */
function l13() {
  cacheReset(); routesReset();
  var key = diagCacheKey("J-L13", "original", 2);
  diagCachePut(key, { available: true, job_id: "J-L13", page: 2 }, false);
  var i = 0;
  for (i = 0; i < diagCacheLimit; i += 1) {   /* push the page out */
    diagCachePut(diagCacheKey("X" + i, "original", 0),
                 { available: true, job_id: "X" + i }, false);
  }
  var evicted = diagCacheGet(key) === null;
  ui.diagPage["diag-J-L13"] = 2;
  globalThis.__deferred = true;
  var box = document.createElement("div");
  appendDiagnosticPanel(box, "J-L13");
  var det = panelOf(box);
  det.open = true;
  det.__fire("toggle");
  var url = globalThis.__requests[globalThis.__requests.length - 1] || "";
  L("L13", evicted && url === "/api/v1/diagnostics/J-L13/events/2",
    "evicted page 2 refetched: " + url);
}

/* ---------------------------- L14 ------------------------------------------
 * A refresh remains single-flight: a refresh started while one is in flight is
 * dropped rather than issued concurrently.
 */
function l14() {
  routesReset();
  globalThis.__deferred = true;
  refresh();
  var afterFirst = globalThis.__requests.length;
  var inFlight = refreshing === true;
  refresh();
  var afterSecond = globalThis.__requests.length;
  L("L14", inFlight && afterFirst === 3 && afterSecond === 3,
    "second refresh dropped while one was in flight (" + afterFirst + "/" +
    afterSecond + " requests)");
}

/* ---------------------------- L15 ------------------------------------------
 * A timed-out or superseded refresh cannot overwrite newer state: the watchdog
 * abandons the request and advances the generation, so its late answer is not
 * applied.
 */
function l15() {
  routesReset();
  /* L14 intentionally leaves a refresh in flight; release it through the
   * production watchdog so this case starts from a settled single-flight state. */
  if (refreshing === true) { globalThis.__fireTimers(); }
  var pill = document.getElementById("status-pill");
  pill.textContent = "sentinel";
  globalThis.__deferred = true;
  refresh();
  var generationBefore = refreshGeneration;
  var abandoned = globalThis.__pendingResponses["/api/v1/status"];
  globalThis.__fireTimers();                 /* watchdog fires */
  var generationAfter = refreshGeneration;
  var released = refreshing === false;
  abandoned.__settle({ status: "running", observed_at: "late" });
  var lateApplied = pill.textContent !== "sentinel";
  refresh();
  var newerGeneration = refreshGeneration;
  L("L15",
    generationAfter === generationBefore + 1 && released && !lateApplied &&
      newerGeneration > generationAfter,
    "watchdog advanced the generation; late answer not applied");
}

/* ---------------------------- L16 ------------------------------------------
 * A terminal receipt cannot regress to stale active progress: a completed job
 * is presented as terminal, and terminal states are recognised.
 */
function l16() {
  routesReset();
  var card = operationCard({ job_id: "J-L16", state: "completed",
                             created_at: "2026-12-14T12:27:10Z" });
  var terminalCard = card.className.indexOf("terminal") >= 0 &&
                     card.className.indexOf("active") < 0;
  var seenAsTerminal = terminalState("completed") === true &&
                       terminalState("refused") === true &&
                       terminalState("running") === false;
  L("L16", terminalCard && seenAsTerminal,
    "completed job rendered terminal, not active progress");
}

var w2Cases = [l01, l02, l03, l04, l05, l06, l07, l08, l09, l10, l11, l12,
               l13, l14, l15, l16];
for (var w2i = 0; w2i < w2Cases.length; w2i += 1) {
  try { w2Cases[w2i](); }
  catch (error) {
    L("L" + String(w2i + 1 < 10 ? "0" + (w2i + 1) : (w2i + 1)), false,
      "threw: " + (error && error.message ? error.message : String(error)));
  }
}
print(w2Out.join("\n"));
print("SUMMARY passed=" + w2Out.filter(function (l) {
  return l.indexOf("PASS") === 0; }).length + " total=" + w2Out.length);
