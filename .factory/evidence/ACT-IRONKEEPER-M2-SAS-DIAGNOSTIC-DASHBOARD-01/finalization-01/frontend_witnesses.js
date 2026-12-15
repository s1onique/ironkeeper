/* Witnesses U01-U20 against the **served** dashboard script.
 *
 * Every check calls a function the served script defines - `renderDiagnosticPanel`,
 * `renderDerivedPanel`, `appendDiagnosticPanel`, `renderDevices`, `renderDetail`,
 * `selectKeyOf`, `ui` - so the behaviour under test is the behaviour an
 * operator's browser executes. The DOM is the shim; the logic is production.
 */
ObjC.import("Foundation");

var checks = [];
function check(name, condition, detail) {
  checks.push({ name: name, ok: condition === true,
                detail: condition === true ? "" : String(detail || "") });
}
function checkEq(name, actual, expected) {
  check(name, actual === expected, "expected " + expected + " but got " + actual);
}
function contains(name, text, needle) {
  check(name, String(text).indexOf(needle) >= 0,
        "expected the text to contain \"" + needle + "\"");
}
function absent(name, text, needle) {
  check(name, String(text).indexOf(needle) < 0,
        "expected the text NOT to contain \"" + needle + "\"");
}
function allText(node) {
  return node === null || node === undefined ? "" : node.textContent;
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
function buttonByText(node, text) {
  var buttons = tags(node, "BUTTON");
  for (var i = 0; i < buttons.length; i += 1) {
    if (buttons[i].textContent === text) { return buttons[i]; }
  }
  return null;
}
function freshBox() { return document.createElement("div"); }
function noop() {}
var JOB = "job-20261214T122710Z-0001";


/* ---- U01-U08: the diagnostic report renders the real shapes -------------- */
function witnessDiagnosticRendering() {
  var box = freshBox();
  var threw = null;
  try {
    renderDiagnosticPanel(box, diagnosticDetail(), JOB, 0, noop);
  } catch (error) { threw = error; }
  var text = allText(box);
  check("U01 the object-shaped informational-exceptions page renders",
        threw === null, threw && threw.message);
  contains("U01 the ASC is rendered", text, "0x00");
  contains("U01 the panel names the ASC row", text, "ASC");
  contains("U01 the page outcome is rendered", text, "0x2f/0x00");

  var none = freshBox();
  var threwNone = null;
  try {
    renderDiagnosticPanel(none,
      diagnosticDetail({ informational_exceptions: undefined }), "job-1", 0,
      noop);
  } catch (error) { threwNone = error; }
  var noneText = allText(none);
  check("U02 an absent report renders without throwing", threwNone === null,
        threwNone && threwNone.message);
  contains("U02 an absent report states it establishes nothing", noneText,
           "carries no informational-exceptions observation");
  absent("U02 an absent report is never read as a clean observation", noneText,
         "no exception was reported by this observation");

  var observed = freshBox();
  renderDiagnosticPanel(observed, diagnosticDetail(), "job-1", 0, noop);
  contains("U03 an observed no-exception response renders truthfully",
           allText(observed), "no exception was reported by this observation");
}

function witnessAdverseAndBounds() {
  var adverse = freshBox();
  renderDiagnosticPanel(adverse, diagnosticDetail({
    informational_exceptions: {
      page: "0x2f/0x00", outcome: "observed", parameter_present: true,
      asc: "0x03", ascq: "0x11", ascq_meaning_established: true,
      reported_exception: true, no_exception_reported: false,
      temperature: "41", temperature_unit: "C", temperature_raw_encoding: 41 }}),
    "job-1", 0, noop);
  var adverseText = allText(adverse);
  contains("U04 an adverse exception renders as reported", adverseText,
           "an exception was reported");
  contains("U04 the adverse ASC is rendered", adverseText, "0x03");
  contains("U04 the adverse ASCQ is rendered", adverseText, "0x11");
  contains("U04 the established ASCQ meaning is stated", adverseText, "yes");

  var saturated = freshBox();
  renderDiagnosticPanel(saturated, diagnosticDetail({
    informational_exceptions: {
      page: "0x2f/0x00", outcome: "observed", parameter_present: true,
      asc: "0x00", ascq: "0x00", ascq_meaning_established: true,
      no_exception_reported: true, temperature: "0",
      temperature_at_or_below_zero: true, temperature_unavailable: false }}),
    "job-1", 0, noop);
  var saturatedText = allText(saturated);
  contains("U05 a saturated temperature renders as a bound", saturatedText,
           "saturated bound");
  contains("U05 the bound is an at-or-below statement", saturatedText,
           "at or below zero");

  var unavailable = freshBox();
  renderDiagnosticPanel(unavailable, diagnosticDetail({
    informational_exceptions: {
      page: "0x2f/0x00", outcome: "observed", parameter_present: true,
      asc: "0x00", ascq: "0x00", ascq_meaning_established: true,
      no_exception_reported: true, temperature: null,
      temperature_unavailable: true, temperature_at_or_below_zero: false }}),
    "job-1", 0, noop);
  contains("U06 an unavailable temperature renders as unavailable",
           allText(unavailable), "the device could not detect a temperature");

  var original = freshBox();
  renderDiagnosticPanel(original, diagnosticDetail(), "job-1", 0, noop);
  var derived = freshBox();
  var threwDerived = null;
  try { renderDerivedPanel(derived, DERIVED_DOC, "job-1"); }
  catch (error) { threwDerived = error; }
  check("U07 the original report renders", allText(original).length > 0);
  check("U07 the corrected interpretation renders without throwing",
        threwDerived === null, threwDerived && threwDerived.message);
  check("U07 both panels render distinct content",
        allText(derived).length > 0 && allText(derived) !== allText(original));
  contains("U07 the corrected panel states its source receipt",
           allText(derived),
           "61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f");
  contains("U07 the corrected panel states it is not a fresh observation",
           allText(derived), "offline reinterpretation");

  var selfTest = freshBox();
  renderDiagnosticPanel(selfTest, diagnosticDetail(), "job-1", 0, noop);
  var selfTestText = allText(selfTest);
  contains("U08 the established test count is stated", selfTestText,
           "established tests: 1");
  contains("U08 the unused slots are stated separately", selfTestText,
           "unused allocated slots: 19");
}

/* ---- U09-U15: operator state survives the periodic refresh --------------- */
function pageEvents(page, count) {
  var events = [];
  for (var i = 0; i < count; i += 1) {
    events.push({ index: page * 50 + i,
                  lba: String(9000000000000000000 + (page * 50 + i) * 1000000),
                  accumulated_power_on_minutes: String(3600 + page * 50 + i),
                  sense_key: 3, asc: 17, ascq: 4,
                  reassign_status: "not_reassigned", recovered: true,
                  unresolved: false });
  }
  return events;
}

function installRoutes() {
  var root = "/api/v1/diagnostics/" + JOB;
  __routes[root] = diagnosticDetail();
  __routes[root + "/events/2"] = diagnosticDetail({
    events: { page: 2, page_size: 50, page_count: 41, returned: 50,
              event_count: 2048, events: pageEvents(2, 50) } });
  __routes[root + "/events/40"] = diagnosticDetail({
    events: { page: 40, page_size: 50, page_count: 41, returned: 48,
              event_count: 2048, events: pageEvents(40, 48) } });
  __routes[root + "/interpretation"] = DERIVED_DOC;
}

function mountPanel() {
  var parent = freshBox();
  var id = "diag-" + JOB;
  ui.open[id] = true;
  appendDiagnosticPanel(parent, JOB);
  var details = tags(parent, "DETAILS");
  return { parent: parent, details: details.length > 0 ? details[0] : null };
}

function eventsTableRows(box) {
  var tables = tags(box, "TABLE");
  for (var i = 0; i < tables.length; i += 1) {
    var rows = tags(tables[i], "TR");
    if (rows.length > 0 && rows[0].textContent.indexOf("indexlba") === 0) {
      return rows.length - 1;
    }
  }
  return -1;
}

function witnessStateAcrossRefresh() {
  installRoutes();
  var id = "diag-" + JOB;

  /* U09: page two stays selected across three periodic refreshes. */
  ui.diagPage[id] = 2;
  var first = mountPanel();
  check("U09 page two renders after the first mount",
        allText(first.parent).indexOf("page 3 of 41") >= 0,
        allText(first.parent).slice(0, 200));
  for (var interval = 0; interval < 3; interval += 1) {
    mountPanel();
  }
  checkEq("U09 the chosen page survives three refresh intervals",
          ui.diagPage[id], 2);
  var after = mountPanel();
  contains("U09 the refreshed panel still shows page three", allText(after.parent),
           "page 3 of 41");

  /* U10: the final page of the 2,048-event report renders its exact 48 rows. */
  ui.diagPage[id] = 40;
  var last = mountPanel();
  var lastText = allText(last.parent);
  contains("U10 the final page states its exact position", lastText,
           "page 41 of 41 - 48 of 2048 events");
  checkEq("U10 the final page renders its exact 48 event rows",
          eventsTableRows(last.parent), 48);

  /* U15: an unchanged, immutable detail is fetched once, not on every mount. */
  ui.diagChoice[id] = "original";
  ui.diagPage[id] = 0;
  mountPanel();
  mountPanel();
  mountPanel();
  var detailUrl = "/api/v1/diagnostics/" + JOB;
  var fetched = __requests.filter(function (url) {
    return url === detailUrl; }).length;
  checkEq("U15 the immutable page-zero detail is fetched exactly once",
          fetched, 1);

  /* U13: the original-versus-derived choice survives a refresh. */
  ui.diagPage[id] = 0;
  ui.diagChoice[id] = "derived";
  var derivedPanel = mountPanel();
  contains("U13 the corrected interpretation is the chosen report",
           allText(derivedPanel.parent),
           "61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f");
  mountPanel();
  checkEq("U13 the interpretation choice survives a refresh",
          ui.diagChoice[id], "derived");
  var again = mountPanel();
  contains("U13 the refreshed panel still shows the corrected interpretation",
           allText(again.parent),
           "61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f");

  /* U11: two deliberately reordered answers; the newest request wins. */
  ui.diagChoice[id] = "original";
  diagCache = {};
  __deferred = true;
  __pendingResponses = {};
  var older = mountPanel();
  ui.diagPage[id] = 1;
  var newer = mountPanel();
  var newerUrl = "/api/v1/diagnostics/" + JOB + "/events/1";
  __routes[newerUrl] = diagnosticDetail({
    events: { page: 1, page_size: 50, page_count: 41, returned: 50,
              event_count: 2048, events: pageEvents(1, 50) } });
  __routes["/api/v1/diagnostics/" + JOB] = diagnosticDetail();
  /* The newer answer arrives first, then the older one. */
  __pendingResponses[newerUrl].__settle(__routes[newerUrl]);
  __pendingResponses["/api/v1/diagnostics/" + JOB].__settle(
    diagnosticDetail());
  __deferred = false;
  contains("U11 the newest request renders", allText(newer.parent),
           "page 2 of 41");
  absent("U11 the stale answer never overwrites the newest one",
         allText(newer.parent), "page 1 of 41");

  /* U14: a detail closed while a request is outstanding stays closed. */
  diagCache = {};
  __deferred = true;
  __pendingResponses = {};
  ui.diagPage[id] = 0;
  var closing = mountPanel();
  if (closing.details) {
    closing.details.open = false;
    closing.details.__fire("toggle");
  }
  __pendingResponses["/api/v1/diagnostics/" + JOB].__settle(
    diagnosticDetail());
  __deferred = false;
  check("U14 the closed detail stays closed",
        closing.details !== null && closing.details.open === false);
  checkEq("U14 the closed detail is remembered as closed", ui.open[id], false);
}

/* ---- U16-U20: selection follows the stable identity, never the number ----- */
function deviceDoc(heading, key, identity, extra) {
  var d = { heading: heading, key: key, protocol: "sas",
            capacity_bytes: 900185481216,
            usage: { state: "no_mount_observed" },
            eligibility: { state: "ok" } };
  if (identity !== undefined) { d.selection_identity = identity; }
  if (extra) {
    Object.keys(extra).forEach(function (name) { d[name] = extra[name]; });
  }
  return d;
}
function cardFor(device) {
  return document.getElementById(deviceCardId(device));
}
function witnessIdentity() {
  var identity = "wwn:naa.5000c50059ad07db";
  var original = deviceDoc("slot 8", "8:144", identity);
  var moved = deviceDoc("slot 9", "8:152", identity, { kernel_name: "sdk" });

  checkEq("U16 the stable identity is the selection key",
          selectKeyOf(original), identity);
  checkEq("U16 the selection survives a changed device number and name",
          selectKeyOf(moved), identity);
  ui.selected = identity;
  lastDevices = [moved];
  renderDevices({ devices: [moved], fleet: {}, complete: true, findings: [] });
  var movedCard = cardFor(moved);
  check("U16 the moved disk is rendered as the selected disk",
        movedCard !== null && movedCard.classList.contains("selected"),
        movedCard === null ? "no card" : movedCard.className);

  /* U18: another disk receives the number the selected one had. */
  var replacement = deviceDoc("slot 8", "8:144", "wwn:naa.5000c500deadbeef");
  lastDevices = [replacement];
  renderDevices({ devices: [replacement], fleet: {}, complete: true,
                  findings: [] });
  var replacementCard = cardFor(replacement);
  check("U18 a disk that inherits the device number is not selected",
        replacementCard !== null &&
        !replacementCard.classList.contains("selected"),
        replacementCard === null ? "no card" : replacementCard.className);

  /* U19: an ambiguous association is inspectable, but never silently selected.
     The service publishes no stable identity for it, so the selection must not
     survive the disk behind that transient key being replaced. */
  var transient = deviceDoc("slot 12", "8:160", undefined,
    { association: "identity_ambiguous", serial: "6XS362L10000B2399EB6" });
  checkEq("U19 an ambiguous device has only a transient key",
          selectKeyOf(transient), "transient:8:160");
  lastDevices = [transient];
  renderDevices({ devices: [transient], fleet: {}, complete: true,
                  findings: [] });
  var selectThrew = null;
  try { selectDevice("transient:8:160"); }
  catch (error) { selectThrew = error; }
  check("U19 the transient entry is inspectable while it is the same disk",
        selectThrew === null &&
        document.getElementById("detail").textContent.length > 0,
        selectThrew ? String(selectThrew)
                    : "the detail panel stayed empty for the same disk");
  /* A different disk now answers to the same transient key. */
  var impostor = deviceDoc("slot 12", "8:160", undefined,
    { association: "identity_ambiguous", serial: "6XS362L10000B2488ERT" });
  lastDevices = [impostor];
  renderDetail();
  checkEq("U19 a replaced transient entry does not inherit the selection",
          ui.selected, "");

  /* U20: a historical job stays attributed to its confirmed subject only. */
  var job = { job_id: "job-20261213T153619Z-0001",
              device: { observed: { present: true, key: "8:144",
                                    association: "identity_confirmed" } } };
  var subject = deviceDoc("slot 8", "8:144", identity);
  var stranger = deviceDoc("slot 9", "8:152", "wwn:naa.5000c500deadbeef");
  check("U20 the job is listed against the disk it confirmed",
        associatedWith(job, subject) === true);
  check("U20 the job is not listed against another disk",
        associatedWith(job, stranger) === false);
}

/* ---- F14: lifecycle - real periodic refresh, cross-device async, focus --- */
function witnessLifecycle() {
  /* Real periodic refresh: the served script registers setInterval(refresh,3000).
   * Drive that captured callback rather than calling mountPanel in a loop, so the
   * interval under test is the production timer, not a witness loop. */
  var intervals = globalThis.__intervals || [];
  var periodic = null;
  for (var i = 0; i < intervals.length; i += 1) {
    if (intervals[i].ms === 3000 && typeof intervals[i].fn === "function") {
      periodic = intervals[i];
    }
  }
  check("F14 the served script registers a 3000 ms periodic refresh",
        periodic !== null, "intervals=" + intervals.length);
  if (periodic) {
    var threwPeriodic = null;
    try { periodic.fn(); } catch (e) { threwPeriodic = e; }
    check("F14 the real periodic callback runs through the served refresh",
          threwPeriodic === null, threwPeriodic && threwPeriodic.message);
  }

  /* Cross-device asynchronous requests: two devices outstanding at once, their
   * answers delivered in reverse order. Each panel keeps its own device's
   * answer, so a later answer for one device never overwrites the other. */
  var JOB2 = "job-20261214T130000Z-0002";
  var rootA = "/api/v1/diagnostics/" + JOB;
  var rootB = "/api/v1/diagnostics/" + JOB2;
  var docB = diagnosticDetail({ acquisition: Object.assign({}, ACQUISITION,
      { unretrieved_bytes: "99999" }) });
  installRoutes();
  __routes[rootB] = docB;
  diagCache = {};
  __deferred = true;
  __pendingResponses = {};
  ui.open["diag-" + JOB] = true;
  ui.open["diag-" + JOB2] = true;
  var panelA = freshBox();
  appendDiagnosticPanel(panelA, JOB);
  var panelB = freshBox();
  appendDiagnosticPanel(panelB, JOB2);
  var requestA = __requests.filter(function (u) {
    return u === rootA; }).length;
  var requestB = __requests.filter(function (u) {
    return u === rootB; }).length;
  check("F14 both devices had their own request outstanding at once",
        requestA >= 1 && requestB >= 1,
        "A=" + requestA + " B=" + requestB);
  if (__pendingResponses[rootB]) {
    __pendingResponses[rootB].__settle(docB);
  }
  if (__pendingResponses[rootA]) {
    __pendingResponses[rootA].__settle(diagnosticDetail());
  }
  __deferred = false;
  check("F14 the first device rendered after the reversed answers",
        allText(panelA).length > 0);
  check("F14 the second device rendered after the reversed answers",
        allText(panelB).length > 0);
  absent("F14 the first device never adopts the second device's answer",
         allText(panelA), "99999");

  /* Actual focus retention: focus a chooser chip, then operate the other chip
   * so the report body is replaced. The chosen control must survive the swap
   * and remain the focused element. */
  var panelC = mountPanel();
  var control = null;
  var pageButtons = tags(panelC.parent, "BUTTON");
  for (var b = 0; b < pageButtons.length; b += 1) {
    if (pageButtons[b].textContent === "next") {
      control = pageButtons[b];
      break;
    }
  }
  check("F14 an operator paging control exists to receive focus",
        control !== null,
        "buttons=" + tags(panelC.parent, "BUTTON").map(function (x) {
          return x.textContent; }).join("|"));
  if (control) {
    control.focus();
    checkEq("F14 the paging control holds focus", document.activeElement,
            control);
    control.__fire("click");
    /* CLAIM WITHDRAWN. The previous assertion combined
       `document.activeElement === control` with `control.parentNode !== null`
       and described that as the control surviving the replacement. It does not
       establish that: this shim removes children by clearing its child array
       while the removed child keeps its `parentNode` reference, so
       `parentNode !== null` is true whether or not the node is attached to a
       document - and there is no real document here to be attached to. What
       this witness does establish is narrower: the click handler ran and the
       shim's own focus bookkeeping still names this control. Real attachment,
       visibility and keyboard focus are established only by browser acceptance
       (UI15, UI16). */
    check("F14 the paging control's click handler runs and the shim still names it",
          document.activeElement === control,
          "shim focus bookkeeping only; real attachment and browser focus are " +
          "established by browser acceptance UI15/UI16, not here");

  }
}


/* ---- the runner ---------------------------------------------------------- */
function runAll() {
  var failures = 0;
  var lines = [];
  var outcomes = [
    ["witnessDiagnosticRendering", witnessDiagnosticRendering],
    ["witnessAdverseAndBounds", witnessAdverseAndBounds],
    ["witnessStateAcrossRefresh", witnessStateAcrossRefresh],
    ["witnessIdentity", witnessIdentity],
    ["witnessLifecycle", witnessLifecycle]
  ];
  for (var i = 0; i < outcomes.length; i += 1) {
    try {
      outcomes[i][1]();
    } catch (error) {
      failures += 1;
      lines.push("ERROR " + outcomes[i][0] + ": " + error +
                 (error && error.stack ? "\n" + error.stack : ""));
    }
  }
  for (var j = 0; j < checks.length; j += 1) {
    if (!checks[j].ok) { failures += 1; }
    lines.push((checks[j].ok ? "ok   " : "FAIL ") + checks[j].name +
               (checks[j].ok ? "" : " -- " + checks[j].detail));
  }
  lines.push("checks=" + checks.length + " failures=" + failures);
  var text = lines.join("\n") + "\n";
  var path = "/tmp/irk-frontend-witness.txt";
  var configured = $.NSProcessInfo.processInfo.environment
    .objectForKey("IRK_WITNESS_OUT");
  if (configured && !configured.isNil()) { path = ObjC.unwrap(configured); }
  var string = $.NSString.alloc.initWithUTF8String(text);
  string.writeToFileAtomicallyEncodingError(path, true,
    $.NSUTF8StringEncoding, null);
  return text;
}

console.log(runAll());




