/* Witnesses for F01 (page-zero projection endpoint) and F02 (the
 * interpretation chooser survives report replacement).
 *
 * This witness runs the **served** dashboard script (extracted from the
 * production `DashboardHtml` constant) against the DOM shim. It operates the
 * actual chooser buttons - it never assigns `ui.diagChoice` to simulate a
 * click - so the behaviour it observes is the behaviour an operator's browser
 * executes.
 */
ObjC.import("Foundation");

var checks = [];
function check(name, condition, detail) {
  checks.push({ name: name, ok: condition === true,
                detail: condition === true ? "" : String(detail || "") });
}
function checkEq(name, actual, expected) {
  check(name, actual === expected,
        "expected " + JSON.stringify(expected) + " but got " +
        JSON.stringify(actual));
}
function tags(node, tag) {
  var found = [];
  function walk(n) {
    for (var i = 0; i < n.childNodes.length; i += 1) {
      var child = n.childNodes[i];
      if (child.tagName === tag) { found.push(child); }
      walk(child);
    }
  }
  walk(node);
  return found;
}
function byText(node, text) {
  var buttons = tags(node, "BUTTON");
  for (var i = 0; i < buttons.length; i += 1) {
    if (buttons[i].textContent === text) { return buttons[i]; }
  }
  return null;
}
function countText(node, text) {
  var buttons = tags(node, "BUTTON");
  var n = 0;
  for (var i = 0; i < buttons.length; i += 1) {
    if (buttons[i].textContent === text) { n += 1; }
  }
  return n;
}
function allText(node) {
  return node === null || node === undefined ? "" : node.textContent;
}
function containersOf(node, cls) {
  return node.querySelectorAll("." + cls);
}

var JOB = "job-20261214T122710Z-0001";
var BASE = "/api/v1/diagnostics/" + JOB;


/* The service publishes the dashboard projection at `/diagnostics/{id}` and
 * the original terminal receipt at `/diagnostics/{id}/receipt`. The fixture
 * deliberately serves a **receipt-shaped** document at `/receipt` so a loader
 * that mistook it for the projection would render the wrong member set; the
 * projection-only members make the difference observable. */
function installRoutes() {
  __routes[BASE] = diagnosticDetail();
  __routes[BASE + "/receipt"] = { original_terminal_receipt: true,
                                  rows: ["the raw receipt bytes"] };
  __routes[BASE + "/interpretation"] = DERIVED_DOC;
}

function mountOpenPanel() {
  var parent = document.createElement("div");
  var id = "diag-" + JOB;
  ui.open[id] = true;
  appendDiagnosticPanel(parent, JOB);
  var details = tags(parent, "DETAILS");
  return { parent: parent, details: details.length > 0 ? details[0] : null,
           id: id };
}

function runF01() {
  installRoutes();
  diagCache = {};
  __requests.length = 0;
  var panel = mountOpenPanel();
  var text = allText(panel.parent);

  /* F01: page zero must request the dashboard projection, never the receipt. */
  var projected = __requests.filter(function (u) { return u === BASE; }).length;
  var receipt = __requests.filter(function (u) {
    return u === BASE + "/receipt"; }).length;
  checkEq("F01 page zero requests the projection endpoint exactly once",
          projected, 1);
  checkEq("F01 page zero never requests the receipt endpoint", receipt, 0);

  /* The projection carries the acquisition/events members the renderer needs;
   * a receipt-shaped body would leave the panel without them. */
  check("F01 the projection renders the acquisition member",
        text.indexOf("48148") >= 0 || text.indexOf("48.1 KiB") >= 0,
        text.slice(0, 300));
  check("F01 the projection renders the scan event roster",
        text.indexOf("Scan events") >= 0, text.slice(0, 300));
  check("F01 the projection renders the distribution section",
        text.indexOf("Event distributions") >= 0, text.slice(0, 300));
}

function runF02() {
  installRoutes();
  diagCache = {};
  __requests.length = 0;
  var panel = mountOpenPanel();

  /* Controls and report content are separate containers. */
  var controls = containersOf(panel.parent, "diag-controls");
  var body = containersOf(panel.parent, "diag-body");
  checkEq("F02 exactly one control container exists", controls.length, 1);
  checkEq("F02 exactly one report body exists", body.length, 1);

  /* The chooser is present before any selection. */
  check("F02 the original chip is present on mount",
        byText(panel.parent, "Original receipt") !== null);
  check("F02 the corrected chip is present on mount",
        byText(panel.parent, "Corrected interpretation") !== null);

  /* Operate the real button, not ui.diagChoice. */
  var derivedChip = byText(panel.parent, "Corrected interpretation");
  derivedChip.__fire("click");

  var derivedRequested = __requests.filter(function (u) {
    return u === BASE + "/interpretation"; }).length;
  checkEq("F02 clicking the corrected chip requests the interpretation",
          derivedRequested, 1);
  checkEq("F02 the corrected choice is recorded in UI state",
          ui.diagChoice[panel.id], "derived");

  /* The decisive F02 assertion: after the response settles and the report body
   * is replaced, BOTH chooser chips still exist. Before the fix, present()
   * cleared the shared node and removed the chooser entirely. */
  checkEq("F02 the original chip survives the settled derived response",
          countText(panel.parent, "Original receipt"), 1);
  checkEq("F02 the corrected chip survives the settled derived response",
          countText(panel.parent, "Corrected interpretation"), 1);

  /* And the chooser can be operated again to switch back. */
  var originalChip = byText(panel.parent, "Original receipt");
  check("F02 the original chip is operable after the derived response",
        originalChip !== null);
  originalChip.__fire("click");
  checkEq("F02 clicking original switches the choice back",
          ui.diagChoice[panel.id], "original");
  checkEq("F02 the corrected chip survives the settled original response",
          countText(panel.parent, "Corrected interpretation"), 1);
  check("F02 the returned original report renders the projection",
        allText(panel.parent).indexOf("Scan events") >= 0,
        allText(panel.parent).slice(0, 300));
}

function runAll() {
  var threw = null;
  try { runF01(); } catch (e) { threw = e; }
  check("F01 witness completes without throwing", threw === null,
        threw && (threw.message + "\n" + threw.stack));
  threw = null;
  try { runF02(); } catch (e) { threw = e; }
  check("F02 witness completes without throwing", threw === null,
        threw && (threw.message + "\n" + threw.stack));

  var failures = 0;
  var lines = [];
  for (var i = 0; i < checks.length; i += 1) {
    if (!checks[i].ok) { failures += 1; }
    lines.push((checks[i].ok ? "ok   " : "FAIL ") + checks[i].name +
               (checks[i].ok ? "" : " -- " + checks[i].detail));
  }
  lines.push("checks=" + checks.length + " failures=" + failures);
  var text = lines.join("\n");
  console.log(text);
  return text;
}

runAll();
