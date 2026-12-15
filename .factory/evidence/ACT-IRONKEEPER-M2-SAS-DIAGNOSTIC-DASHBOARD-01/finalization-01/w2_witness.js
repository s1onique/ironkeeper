/* Witnesses for F03 (the corrected interpretation is fully rendered) and F08
 * (historical full-surface and adverse observations are surfaced distinctly).
 *
 * Runs the **served** dashboard script (extracted from the production
 * DashboardHtml constant) against the DOM shim. It drives the real renderers,
 * not reimplementations, and it proves the corrected panel consumes the
 * document's structured fields rather than re-deriving outcomes from prose.
 */
ObjC.import("Foundation");

var checks = [];
function check(name, condition, detail) {
  checks.push({ name: name, ok: condition === true,
                detail: condition === true ? "" : String(detail || "") });
}
function contains(name, text, needle) {
  check(name, String(text).indexOf(needle) >= 0,
        "expected \"" + needle + "\" in: " + String(text).slice(0, 400));
}
function absent(name, text, needle) {
  check(name, String(text).indexOf(needle) < 0,
        "did not expect \"" + needle + "\" in: " + String(text).slice(0, 400));
}
function allText(node) {
  return node === null || node === undefined ? "" : node.textContent;
}
function freshBox() { return document.createElement("div"); }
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


/* A corrected interpretation in the shape src/ironkeeper/storage/reinterpret.nim
 * actually produces: structured observations, event records, the limitation
 * families, and the correction arithmetic. */
function correctedDoc(overrides) {
  var doc = {
    schema_version: 1, available: true, state: "bound",
    origin: "offline_reinterpretation", offline: true,
    binding: {
      source_receipt_sha256:
        "61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f",
      job_id: "job-20261214T122710Z-0001",
      original_receipt_available: true
    },
    decoder: {
      identity: "irk-scsi-diagnostic-offline-v1",
      interpretation_timestamp: "2026-12-14T19:51:56Z",
      reproducibility_timestamp: "2026-12-14T19:51:56Z"
    },
    correction: { self_test_rows_originally_reported: 20,
                  self_test_established_corrected: 1,
                  self_test_unused_slots_corrected: 19 },
    corrected_observations: {
      background_scan: {
        source_command: "scsi.background_scan", page: "0x15/0x00",
        outcome: "observed", status: "scan_completed_without_error_detail",
        declared_total_bytes: 49172, captured_bytes: 1024,
        unretrieved_bytes: 48148, events: 2, events_complete: false,
        truncated: true,
        detail: "the acquisition retrieved a prefix of the declared page",
        event_records: [
          { index: 0, lba: "9000000000000000123",
            accumulated_power_on_minutes: "3600", sense_key: 3, asc: 17,
            ascq: 4, reassign_status: "not_reassigned", recovered: true,
            unresolved: false },
          { index: 1, lba: "9000000000000000456",
            accumulated_power_on_minutes: "3601", sense_key: 3, asc: 17,
            ascq: 4, reassign_status: "not_reassigned", recovered: true,
            unresolved: false }
        ]
      },
      pending_defects: {
        source_command: "scsi.pending_defects", page: "0x15/0x01",
        outcome: "device_rejected", support: "observed_unsupported",
        count_observed: false, count: "",
        detail: "the device rejected the pending-defects subpage"
      },
      self_test: {
        source_command: "scsi.self_test", page: "0x10/0x00",
        outcome: "observed", slots: 20, established: 1, unused_slots: 19,
        malformed_slots: 0, complete: true, truncated: false,
        detail: "one established self-test; nineteen allocated slots empty",
        tests: [{ index: 1, state: "established",
                  test: "background short self-test",
                  result: "completed without error", result_class: "ok",
                  power_on_hours: "3601", in_progress: false,
                  lba_first_failure: "" }]
      },
      informational_exceptions: {
        source_command: "scsi.informational_exceptions", page: "0x2f/0x00",
        outcome: "exception_reported_by_device",
        parameter_present: true, asc: "0x00", ascq: "0x00",
        ascq_meaning_established: true, temperature: "0",
        temperature_unit: "C", temperature_raw_encoding: 0,
        temperature_at_or_below_zero: true, temperature_unavailable: false,
        no_exception_reported: true, reported_exception: false,
        detail: "the page reported no informational exception",
        parameters: [{ code: 0, control: 0, length: 4,
                       data_hex: "00000000" }]
      }
    },
    acquisition_limitations: [
      "the background-scan acquisition retrieved a prefix: 1024 of 49172 " +
      "declared bytes, so 48148 bytes were never retrieved"
    ],
    historical_decoder_limitations: [
      "the old decoder did not read the informational exceptions page"
    ],
    decoder_limitations: [
      "this reinterpretation establishes no surface coverage and no media verdict"
    ],
    remaining_limitations: [
      "this reinterpretation establishes no media verdict"
    ]
  };
  if (overrides) {
    Object.keys(overrides).forEach(function (k) { doc[k] = overrides[k]; });
  }
  return doc;
}


function runF03() {
  /* The complete corrected document renders every required section. */
  var box = freshBox();
  var threw = null;
  try { renderDerivedPanel(box, correctedDoc(), "job-1"); }
  catch (error) { threw = error; }
  check("F03 the corrected interpretation renders without throwing",
        threw === null, threw && threw.message);
  var text = allText(box);
  contains("F03 the background-scan acquisition is rendered", text,
           "Background-scan acquisition (corrected)");
  contains("F03 the unretrieved bytes are stated", text, "48148");
  contains("F03 the captured/declared bytes are stated", text, "49172");
  contains("F03 the event roster completeness is stated", text,
           "event roster complete");
  contains("F03 the background-scan events are visualized", text,
           "9000000000000000123");
  contains("F03 the pending-defect capability is rendered", text,
           "Pending-defect capability (corrected)");
  contains("F03 the pending-defect capability support is stated", text,
           "observed_unsupported");
  contains("F03 the unavailable pending-defect count is never zero", text,
           "an unavailable count is never a zero count");
  contains("F03 the self-test established count is stated", text,
           "established tests: 1");
  contains("F03 the self-test unused slots are stated", text,
           "unused allocated slots: 19");
  contains("F03 the self-test correction arithmetic is stated", text,
           "published 20 self-test row(s)");
  contains("F03 the acquisition limitation distinction is rendered", text,
           "Acquisition limitations");
  contains("F03 the acquisition limitation text is rendered", text,
           "48148 bytes were never retrieved");
  contains("F03 the historical-decoder limitation is rendered distinctly",
           text, "Historical-decoder limitations");
  contains("F03 the historical-decoder limitation text is rendered", text,
           "the old decoder did not read");
  contains("F03 the current decoder limitation is rendered", text,
           "Current decoder limitations");
  contains("F03 the remaining limitations are rendered", text,
           "Remaining limitations");
  contains("F03 the saturated temperature bound is rendered", text,
           "saturated bound");
  contains("F03 the preserved exception parameters are rendered", text,
           "Preserved exception parameters");
  /* The substring-driven evaluator is gone: the document's `outcome` prose
   * contains "reported", but its structured fields say no exception was
   * reported. The shared renderer must trust the structured fields. */
  contains("F03 the structured no-exception result wins over prose", text,
           "no exception was reported by this observation");
  absent("F03 the prose outcome never fabricates a reported exception", text,
         "an exception was reported");

  /* A reported exception renders through the same structured component. */
  var doc2 = correctedDoc();
  doc2.corrected_observations.informational_exceptions = {
    page: "0x2f/0x00", outcome: "observed", parameter_present: true,
    asc: "0x03", ascq: "0x11", ascq_meaning_established: true,
    temperature: "41", temperature_unit: "C", temperature_raw_encoding: 41,
    temperature_at_or_below_zero: false, temperature_unavailable: false,
    no_exception_reported: false, reported_exception: true,
    detail: "an informational exception was reported" };
  var box2 = freshBox();
  renderDerivedPanel(box2, doc2, "job-1");
  contains("F03 a reported exception renders as reported", allText(box2),
           "an exception was reported");

  /* The unavailable temperature sentinel is a distinct fact. */
  var doc3 = correctedDoc();
  doc3.corrected_observations.informational_exceptions = {
    page: "0x2f/0x00", outcome: "observed", parameter_present: true,
    asc: "0x00", ascq: "0x00", ascq_meaning_established: true,
    temperature: null, temperature_unit: "C", temperature_raw_encoding: -1,
    temperature_at_or_below_zero: false, temperature_unavailable: true,
    no_exception_reported: true, reported_exception: false,
    detail: "the device could not detect a temperature" };
  var box3 = freshBox();
  renderDerivedPanel(box3, doc3, "job-1");
  contains("F03 the unavailable temperature sentinel is rendered",
           allText(box3), "the device could not detect a temperature");
}

function runF08() {
  /* A newer partial observation is the presented one, while an older full
   * surface read and an older adverse observation are two distinct facts the
   * detail must still surface. */
  var collection = {
    latest_attempt: { job_id: "job-20261214T130000Z-0009",
                      execution_state: "completed" },
    latest_established: { job_id: "job-20261214T130000Z-0009",
                          execution_state: "completed",
                          media_verdict: "incomplete",
                          establishes_evidence: true,
                          measurement: {}, adverse: [] },
    latest_full_surface: { job_id: "job-20261201T000000Z-0001",
                           observed_at: "2026-12-01T00:00:00Z",
                           media_verdict: "clean" },
    latest_adverse_established: { job_id: "job-20261101T000000Z-0001",
                                  observed_at: "2026-11-01T00:00:00Z",
                                  media_verdict: "suspect",
                                  adverse: ["reallocated sectors rose"] }
  };

  var card = freshBox();
  var threwCard = null;
  try { appendEvidenceCard(card, "Diagnostic evidence", collection); }
  catch (error) { threwCard = error; }
  check("F08 the evidence card renders without throwing", threwCard === null,
        threwCard && threwCard.message);
  var cardText = allText(card);
  /* The presented observation is the latest established one: its verdict is
   * "incomplete" and its adverse list is empty, so the card must present that
   * verdict and must not adopt the older full-surface "clean" or adverse
   * observation as its own primary statement. */
  contains("F08 the presented observation is the latest established verdict",
           cardText, "incomplete");
  absent("F08 the presented observation does not adopt the full-surface verdict",
         cardText, "incompleteclean");
  contains("F08 the earlier full-surface observation is surfaced", cardText,
           "read the whole surface");
  contains("F08 the full-surface observation names its own job", cardText,
           "job-20261201T000000Z-0001");
  contains("F08 the latest adverse observation is surfaced", cardText,
           "latest established observation that stated an adverse condition");
  contains("F08 the adverse observation names its own job", cardText,
           "job-20261101T000000Z-0001");
  contains("F08 the adverse reason is stated", cardText,
           "reallocated sectors rose");

  var det = freshBox();
  var threwDet = null;
  try { appendEvidenceDetail(det, "Diagnostic evidence", collection,
                             "diagnostic"); }
  catch (error) { threwDet = error; }
  check("F08 the evidence detail renders without throwing", threwDet === null,
        threwDet && threwDet.message);
  var detText = allText(det);
  contains("F08 the detail surfaces the earlier full-surface observation",
           detText, "read the whole surface");
  contains("F08 the detail surfaces the latest adverse observation",
           detText, "latest established observation that stated an adverse condition");

  /* A collection with no full-surface and no adverse observation states
   * neither, so the note is not fabricated. */
  var clean = {
    latest_attempt: { job_id: "job-a", execution_state: "completed" },
    latest_established: { job_id: "job-a", execution_state: "completed",
                          media_verdict: "clean", establishes_evidence: true,
                          measurement: {}, adverse: [] },
    latest_full_surface: null,
    latest_adverse_established: null
  };
  var cleanBox = freshBox();
  appendEvidenceDetail(cleanBox, "Diagnostic evidence", clean, "diagnostic");
  absent("F08 an absent full-surface observation is not invented",
         allText(cleanBox), "read the whole surface");
  absent("F08 an absent adverse observation is not invented",
         allText(cleanBox),
         "latest established observation that stated an adverse condition");
}

function runAll() {
  var threw = null;
  try { runF03(); } catch (e) { threw = e; }
  check("F03 witness completes without throwing", threw === null,
        threw && (threw.message + "\n" + threw.stack));
  threw = null;
  try { runF08(); } catch (e) { threw = e; }
  check("F08 witness completes without throwing", threw === null,
        threw && (threw.message + "\n" + threw.stack));

  var failures = 0;
  var lines = [];
  for (var i = 0; i < checks.length; i += 1) {
    if (!checks[i].ok) { failures += 1; }
    lines.push((checks[i].ok ? "ok   " : "FAIL ") + checks[i].name +
               (checks[i].ok ? "" : " -- " + checks[i].detail));
  }
  lines.push("checks=" + checks.length + " failures=" + failures);
  console.log(lines.join("\n"));
}

runAll();
