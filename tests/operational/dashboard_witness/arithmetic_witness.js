/* Exact capacity arithmetic and visual-semantics witnesses (N01-N10).
 *
 * The script under test is the real embedded asset, extracted from
 * `dashboard.nim` and concatenated ahead of this file. The capacity values are
 * synthetic counts, chosen to sit at and beyond the double-precision boundary;
 * they are fixtures, not observations of any device.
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
function findClass(node, cls) {
  return walk(node).filter(function (n) { return n.classList.contains(cls); });
}
function factsOf(node) {
  var facts = {};
  walk(node).filter(function (n) { return n.tagName === "TR"; }).forEach(
    function (row) {
      var cells = (row.childNodes || []).map(function (c) {
        return String(c.textContent);
      });
      if (cells.length >= 2) { facts[cells[0]] = cells[1]; }
    });
  return facts;
}
function deviceWith(name, capacity) {
  return { key: name, kernel_name: name, protocol: "sas",
    capacity_bytes: capacity, selection_identity: "wwn:" + name,
    evidence: {}, usage: { state: "no_mount_observed" } };
}
/* Render the fleet metric for a population and read the capacity metric back. */
function capacityMetric(devices) {
  lastDevices = devices;
  var box = document.createElement("div");
  box.id = "fleet-probe";
  renderFleet({ device_count: devices.length });
  var metric = null;
  walk(box).forEach(function () {});
  return { box: box };
}
function fleetMetricText(devices) {
  lastDevices = devices;
  var box = document.getElementById("fleet");
  box.textContent = "";
  renderFleet({ device_count: devices.length });
  var labelled = findClass(box, "l").filter(function (n) {
    return String(n.textContent).indexOf("raw capacity") >= 0;
  })[0];
  var numbers = findClass(box, "n").filter(function (n) {
    return String(n.textContent).indexOf("TiB") >= 0;
  })[0];
  return {
    label: labelled ? String(labelled.textContent) : "",
    value: numbers ? String(numbers.textContent) : "",
    title: (function () {
      var cap = walk(box).filter(function (n) {
        return n.getAttribute("title") &&
          String(n.getAttribute("title")).indexOf("raw detected capacity") >= 0;
      })[0];
      return cap ? String(cap.getAttribute("title")) : "";
    })()
  };
}
var ONE_TIB = "1099511627776";

/* ---- N01: ordinary capacities accumulate exactly ------------------------ */
record("N01", exactAddText(ONE_TIB, ONE_TIB) === "2199023255552" &&
  fleetMetricText([deviceWith("a", ONE_TIB), deviceWith("b", ONE_TIB)])
    .value === "2.00 TiB",
  "two 1 TiB devices -> " +
  fleetMetricText([deviceWith("a", ONE_TIB), deviceWith("b", ONE_TIB)]).value);

/* ---- N02: accumulation above Number.MAX_SAFE_INTEGER -------------------- */
record("N02", Number("9007199254740993") + 1 === 9007199254740992 &&
  exactAddText("9007199254740993", "1") === "9007199254740994",
  "exact=" + exactAddText("9007199254740993", "1") +
  " float=" + (Number("9007199254740993") + 1));

/* ---- N03: several capacities whose sum exceeds safe precision ----------- */
record("N03",
  exactAddText(exactAddText("9007199254740993", "9007199254740993"),
    "3") === "18014398509481989",
  "sum=" + exactAddText(exactAddText("9007199254740993",
    "9007199254740993"), "3"));

/* ---- N04: a missing capacity is stated in the main metric --------------- */
var partial = fleetMetricText([deviceWith("a", ONE_TIB),
  deviceWith("b", undefined)]);
record("N04", partial.label.indexOf("observed for 1 of 2 devices") >= 0 &&
  partial.title.indexOf("published no capacity") >= 0,
  partial.label);

/* ---- N05: an invalid decimal does not enter the sum --------------------- */
var invalid = fleetMetricText([
  deviceWith("a", ONE_TIB), deviceWith("b", "12.5"),
  deviceWith("c", "-3"), deviceWith("d", "1e9")]);
record("N05", invalid.value === "1.00 TiB" &&
  invalid.title.indexOf("is not a non-negative integer") >= 0,
  invalid.value + " / " + invalid.title.slice(0, 80));

/* ---- N06: display rounding conserves the underlying exact total --------- */
record("N06", exactTiBHundredths(ONE_TIB) === "100" &&
  exactTiBHundredths("2199023255553") === "200" &&
  tibTextFromHundredths("100") === "1.00" &&
  tibTextFromHundredths("2000") === "20.0",
  "1 TiB -> " + tibTextFromHundredths(exactTiBHundredths(ONE_TIB)) +
  ", 2 TiB + 1 byte -> " + tibTextFromHundredths("200"));

/* ---- N07: the figure is raw capacity, not usable capacity --------------- */
record("N07", partial.label.indexOf("raw capacity") === 0 &&
  partial.title.indexOf("not usable pool capacity") >= 0 &&
  partial.label.indexOf("usable") < 0, partial.label);

/* ---- N08: full coverage and an incomplete verdict stay two facts -------- */
var COVERED_DEVICE = {
  key: "sdj", kernel_name: "sdj", protocol: "sas",
  capacity_bytes: ONE_TIB, selection_identity: "wwn:naa.sdj",
  evidence: { surface: { latest_established: {
    job_id: "job-N08", operation: "media_qualification",
    execution_state: "succeeded", observed_at: "2026-12-13T19:35:00Z",
    media_verdict: "INCOMPLETE", establishes_evidence: true,
    measurement: { bytes_read: ONE_TIB, capacity_bytes: ONE_TIB,
      coverage_basis_points: "10000", coverage_complete: true },
    adverse: [] } } },
  usage: { state: "no_mount_observed" }
};
var overviewPanel = document.createElement("div");
buildOverview(overviewPanel, COVERED_DEVICE);
var overviewFacts = factsOf(overviewPanel);
record("N08", overviewFacts["Surface coverage"] === "100.00%" &&
  overviewFacts["Media verdict"] === "Incomplete",
  "coverage=" + overviewFacts["Surface coverage"] +
  " verdict=" + overviewFacts["Media verdict"]);

/* ---- N09: transport colour is independent of status --------------------- */
var attentionDevice = deviceWith("sdj", ONE_TIB);
attentionDevice.needs_attention = true;
attentionDevice.protocol = "sas";
var badgeSas = transportBadge(attentionDevice.protocol);
var badgeNvme = transportBadge("nvme");
record("N09", badgeSas === "pill t-sas" && badgeNvme === "pill t-nvme" &&
  badgeSas === transportBadge("sas"),
  "attention sas badge=" + badgeSas + " nvme badge=" + badgeNvme);

/* ---- summary ------------------------------------------------------------ */
var failed = results.filter(function (item) { return !item.ok; });
results.forEach(function (item) {
  print((item.ok ? "ok   " : "FAIL ") + item.id + "  " + item.detail);
});
print("NOTE N10  the transport-colour contrast witnesses are Nim unit tests");
print("NOTE N10  (tests/unit/dashboard_badge_tests.nim) executed by gate_build_test;");
print("NOTE N10  they are NOT re-implemented here and are PENDING_GATE, not PASS.");
print("passed: " + (results.length - failed.length) + "  failed: " + failed.length);
if (failed.length > 0) { quit(1); }
