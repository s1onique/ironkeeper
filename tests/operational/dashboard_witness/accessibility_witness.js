/* Accessibility and focus-lifecycle witnesses (K01-K16).
 *
 * The script under test is the real embedded asset, extracted from
 * `dashboard.nim` and concatenated ahead of this file. These witnesses establish
 * *logic* properties with a DOM shim; they do not establish real-browser focus
 * behaviour, layout, visible focus indication or the accessibility tree. That
 * limitation is recorded in the evidence, not hidden.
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
function byAttribute(node, name, value) {
  return walk(node).filter(function (n) {
    return n.getAttribute(name) === value;
  })[0];
}
function activeFocusKey() {
  var active = document.activeElement;
  if (!active || !active.getAttribute) { return null; }
  return active.getAttribute("data-focus-key");
}
function activeDeviceKey() {
  var active = document.activeElement;
  if (!active || !active.getAttribute) { return null; }
  return active.getAttribute("data-device-key");
}
function focus(node) {
  if (node && node.focus) { node.focus(); }
  return node;
}

/* Two devices with confirmed stable identities, and a third that replaces the
   *position* of the first (same kernel name, different world-wide name). */
function device(suffix, attention) {
  return {
    key: "8:" + suffix, kernel_name: "sdj", protocol: "sas",
    vendor: "IBM-EXS", model: "ST9900805SS", registration: "18",
    capacity_bytes: "900185481216", selection_identity: "wwn:naa." + suffix,
    wwn: "naa." + suffix, serial: "SERIAL" + suffix,
    identity_confidence: "confirmed",
    needs_attention: attention === true,
    attention_reasons: attention === true ? ["observation_required"] : [],
    usage: { state: "no_mount_observed" }, evidence: {}
  };
}
var DEVICE_A = device("A", false);
var DEVICE_B = device("B", true);
var REPLACEMENT = device("C", false);
var KEY_A = "wwn:naa.A";
var KEY_B = "wwn:naa.B";
var KEY_C = "wwn:naa.C";

function inventory(devices) {
  return { devices: devices, fleet: {}, complete: true, findings: [] };
}
function renderPopulation(devices) {
  renderDevices(inventory(devices));
}
/* The three refresh routes, so `refresh()` runs its real path. */
function serveRefresh(devices) {
  globalThis.__routes["/api/v1/status"] = { schema_version: 1 };
  globalThis.__routes["/api/v1/devices"] = inventory(devices);
  globalThis.__routes["/api/v1/jobs"] = { jobs: [] };
}

/* A device carrying a diagnostic attempt, so the paginated report can be
   mounted for the pagination-focus witness. The served projection is minimal on
   purpose: this witness is about focus, not about diagnostic content. */
var DIAG_JOB = "job-C1-DIAG";
var DEVICE_D = (function () {
  var d = device("D", false);
  d.evidence = { diagnostic: { latest_established: {
    job_id: DIAG_JOB, operation: "sas_diagnostics",
    execution_state: "succeeded", establishes_evidence: true,
    media_verdict: "INCOMPLETE", evidence_counts: {},
    measurement: {}, adverse: [] } } };
  return d;
})();
/* The production projection positively states its availability and names the
   job it describes; the fixture does the same, so the positive-admission cache
   behaves exactly as it does in service. */
globalThis.__routes["/api/v1/diagnostics/" + DIAG_JOB] = {
  available: true, job_id: DIAG_JOB,
  acquisition: {}, events: {}, distributions: {}, provenance: {},
  capabilities: [], self_test_history: [], informational_exceptions: {}
};

/* ---- K01: the grid opener restores focus on close ----------------------- */
ui.view = "grid";
renderPopulation([DEVICE_A, DEVICE_B]);
var gridOpener = byAttribute(document.getElementById("devices"),
  "data-device-key", KEY_A);
focus(gridOpener);
gridOpener.__fire("click");
var detailOpened = !document.getElementById("detail")
  .classList.contains("hidden");
closeDetail();
record("K01", detailOpened && document.activeElement !== null &&
  activeDeviceKey() === KEY_A &&
  document.activeElement.tagName === "BUTTON",
  "restored to a " + (document.activeElement && document.activeElement.tagName) +
  " naming " + activeDeviceKey());

/* ---- K02: the list opener restores focus on close ----------------------- */
ui.view = "list";
renderPopulation([DEVICE_A, DEVICE_B]);
var listOpener = byAttribute(document.getElementById("devices-list"),
  "data-device-key", KEY_A);
focus(listOpener);
listOpener.__fire("click");
closeDetail();
record("K02", activeDeviceKey() === KEY_A &&
  document.activeElement.tagName === "BUTTON",
  "restored to " + activeDeviceKey());

/* ---- K03: the attention-band opener restores focus on close ------------- */
ui.view = "grid";
renderPopulation([DEVICE_A, DEVICE_B]);
var attentionOpener = byAttribute(document.getElementById("attention-band"),
  "data-device-key", KEY_B);
focus(attentionOpener);
attentionOpener.__fire("click");
closeDetail();
record("K03", activeDeviceKey() === KEY_B &&
  document.activeElement.tagName === "BUTTON",
  "restored to " + activeDeviceKey());

/* ---- K04: operation-origin navigation restores a valid target ----------- */
document.activeElement = null;
renderPopulation([DEVICE_A, DEVICE_B]);
selectDevice(KEY_A);
closeDetail();
record("K04", activeDeviceKey() === KEY_A,
  "restored to " + activeDeviceKey());

/* ---- K05: a removed device uses the documented fallback ----------------- */
renderPopulation([DEVICE_A, DEVICE_B]);
selectDevice(KEY_A);
renderPopulation([DEVICE_B]);
closeDetail();
var fallback = document.activeElement;
record("K05", activeDeviceKey() === null && !!fallback &&
  fallback.getAttribute("data-filter") !== null,
  "fallback is a filter control: " +
  (fallback && fallback.getAttribute("data-filter")));

/* ---- K06: a replacement at the same position inherits nothing ---------- */
renderPopulation([DEVICE_A]);
selectDevice(KEY_A);
renderPopulation([REPLACEMENT]);
closeDetail();
record("K06", activeDeviceKey() !== KEY_C && activeDeviceKey() === null,
  "replacement control was not focused; focus key=" + activeDeviceKey());

/* ---- K07/K08/K09: a refresh preserves the focused control -------------- */
var firstChip = document.querySelector("#filters .chip");
focus(firstChip);
serveRefresh([DEVICE_A, DEVICE_B]);
refresh();
record("K07", document.activeElement === firstChip,
  "filter focus preserved across a refresh");

renderPopulation([DEVICE_A, DEVICE_B]);
selectDevice(KEY_A);
activateDetailTab("surface");
var surfaceTab = byAttribute(document.getElementById("detail"),
  "data-focus-key", "tab:surface");
focus(surfaceTab);
serveRefresh([DEVICE_A, DEVICE_B]);
refresh();
record("K08", activeFocusKey() === "tab:surface",
  "tab focus restored to " + activeFocusKey());

renderPopulation([DEVICE_D]);
selectDevice("wwn:naa.D");
activateDetailTab("diagnostics");
var diagDetails = walk(document.getElementById("detail")).filter(function (n) {
  return n.tagName === "DETAILS" && String(n.textContent)
    .indexOf("diagnostic report") >= 0;
})[0];
if (diagDetails) { diagDetails.open = true; diagDetails.__fire("toggle"); }
var eventsNext = byAttribute(document.getElementById("detail"),
  "data-focus-key", "events-next");
focus(eventsNext);
serveRefresh([DEVICE_D]);
refresh();
record("K09", activeFocusKey() === "events-next",
  "pagination focus restored to " + activeFocusKey());

/* ---- K10/K11/K12: the tablist associations are valid --------------------- */
renderPopulation([DEVICE_A, DEVICE_B]);
selectDevice(KEY_A);
var detailBox = document.getElementById("detail");
var tabs = walk(detailBox).filter(function (n) {
  return n.getAttribute("role") === "tab";
});
var panels = walk(detailBox).filter(function (n) {
  return n.getAttribute("role") === "tabpanel";
});
var controlsResolve = tabs.length === 4 && tabs.every(function (tab) {
  var target = document.getElementById(tab.getAttribute("aria-controls"));
  return !!target && target.getAttribute("role") === "tabpanel";
});
record("K10", controlsResolve,
  tabs.length + " tabs, every aria-controls target exists");

var labelledResolve = panels.length === 4 && panels.every(function (panel) {
  var label = document.getElementById(panel.getAttribute("aria-labelledby"));
  return !!label && label.getAttribute("role") === "tab";
});
record("K11", labelledResolve,
  panels.length + " panels, every aria-labelledby target exists");

var selected = tabs.filter(function (tab) {
  return tab.getAttribute("aria-selected") === "true";
});
var visible = panels.filter(function (panel) { return panel.hidden !== true; });
record("K12", selected.length === 1 && visible.length === 1 &&
  visible[0].getAttribute("aria-labelledby") === selected[0].id,
  selected.length + " selected, " + visible.length + " visible");

/* ---- K13/K14: arrow and Home/End navigation follow the tab order -------- */
function pressKey(control, key) {
  var listeners = (control._listeners || {}).keydown || [];
  for (var i = 0; i < listeners.length; i += 1) {
    listeners[i].call(control, { key: key, preventDefault: function () {} });
  }
}
var overviewTab = byAttribute(detailBox, "data-focus-key", "tab:overview");
pressKey(overviewTab, "ArrowRight");
var afterRight = selectedTabOf(detailBox);
record("K13", afterRight === "tab:surface",
  "ArrowRight selected " + afterRight);
var surfaceTabButton = byAttribute(detailBox, "data-focus-key", "tab:surface");
pressKey(surfaceTabButton, "End");
var afterEnd = selectedTabOf(detailBox);
var endTab = byAttribute(detailBox, "data-focus-key", "tab:evidence");
pressKey(endTab, "Home");
var afterHome = selectedTabOf(detailBox);
record("K14", afterEnd === "tab:evidence" && afterHome === "tab:overview",
  "End->" + afterEnd + " Home->" + afterHome);

function selectedTabOf(scope) {
  var found = walk(scope).filter(function (n) {
    return n.getAttribute("role") === "tab" &&
      n.getAttribute("aria-selected") === "true";
  })[0];
  return found ? found.getAttribute("data-focus-key") : null;
}

/* ---- K15: activating a tab does not duplicate evidence requests --------- */
renderPopulation([DEVICE_D]);
selectDevice("wwn:naa.D");
function diagRequests() {
  return globalThis.__requests.filter(function (url) {
    return url === "/api/v1/diagnostics/" + DIAG_JOB;
  }).length;
}
activateDetailTab("diagnostics");
var diagDetails2 = walk(document.getElementById("detail")).filter(function (n) {
  return n.tagName === "DETAILS" && String(n.textContent)
    .indexOf("diagnostic report") >= 0;
})[0];
if (diagDetails2) { diagDetails2.open = true; diagDetails2.__fire("toggle"); }
var afterFirst = diagRequests();
activateDetailTab("overview");
activateDetailTab("diagnostics");
var diagDetails3 = walk(document.getElementById("detail")).filter(function (n) {
  return n.tagName === "DETAILS" && String(n.textContent)
    .indexOf("diagnostic report") >= 0;
})[0];
if (diagDetails3) { diagDetails3.open = true; diagDetails3.__fire("toggle"); }
record("K15", diagRequests() === afterFirst,
  "requests after first open=" + afterFirst + ", after re-activation=" +
  diagRequests());

/* ---- K16: operation navigation is a real keyboard-operable control ------ */
var DEVICE_OP = device("E", false);
DEVICE_OP.job_id = "job-OP";
DEVICE_OP.operation = "media_qualification";
DEVICE_OP.evidence = {};
renderPopulation([DEVICE_OP]);
var opControl = byAttribute(document.getElementById("devices"), "type",
  "button") && walk(document.getElementById("devices")).filter(function (n) {
  return n.tagName === "BUTTON" &&
    String(n.textContent).indexOf("qualification") >= 0;
})[0];
record("K16", !!opControl && opControl.getAttribute("role") !== "button" &&
  opControl.getAttribute("type") === "button",
  "operation control tag=" + (opControl && opControl.tagName) + " type=" +
  (opControl && opControl.getAttribute("type")));

/* ---- summary ------------------------------------------------------------ */
var failed = results.filter(function (item) { return !item.ok; });
results.forEach(function (item) {
  print((item.ok ? "ok   " : "FAIL ") + item.id + "  " + item.detail);
});
print("passed: " + (results.length - failed.length) + "  failed: " + failed.length);
if (failed.length > 0) { quit(1); }
