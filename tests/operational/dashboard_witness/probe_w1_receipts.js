/* W1 focused probe: surface receipt admission and canonical decimal semantics
 * exercised through the PRODUCTION path of the embedded dashboard asset
 * (`receiptCachePut` / `receiptCacheGet`, unchanged), never through a
 * reimplementation. Concatenated after frontend_shim.js and the extracted
 * dashboard asset, exactly like run_surface_witness.sh does.
 *
 * Every case is wrapped in an otherwise valid surface receipt envelope so a
 * refusal cannot come from the family or identity test while the property under
 * test goes unexercised.
 */
var JOB = "job-20261213T153619Z-0001";

function envelope(coverage) {
  var doc = { campaign_id: JOB, stage: "TERMINAL", verdict: "INCOMPLETE" };
  if (coverage !== undefined) { doc.coverage = coverage; }
  return doc;
}
function admits(doc) {
  receiptCacheForget(JOB);
  receiptCachePut(JOB, doc);
  return receiptCacheGet(JOB) !== null;
}

var cases = [
  ["S01", "empty object inside a valid envelope", envelope(undefined), false],
  ["S02", "coverage replaced by {complete:true} only", envelope({ complete: true }), false],
  ["S03", "complete receipt, malformed basis points \"oops\"",
    envelope({ capacity_bytes: "900185481216", bytes_read: "900185481216",
               coverage_basis_points: "oops", complete: true }), false],
  ["S04", "capacity \"100\", read \"50\", basis points \"9999\"",
    envelope({ capacity_bytes: "100", bytes_read: "50",
               coverage_basis_points: "9999", complete: true }), false],
  ["S05", "capacity \"0010\", read \"10\", basis points \"10000\"",
    envelope({ capacity_bytes: "0010", bytes_read: "10",
               coverage_basis_points: "10000", complete: true }), true],
  ["S06", "capacity \"10\", read \"10\", basis points \"010000\"",
    envelope({ capacity_bytes: "10", bytes_read: "10",
               coverage_basis_points: "010000", complete: true }), true]
];

var failed = 0;
cases.forEach(function (c) {
  var observed = admits(c[2]);
  var ok = observed === c[3];
  if (!ok) { failed += 1; }
  print("W1-CASE " + c[0] + " expected=" + (c[3] ? "ADMIT" : "REFUSE") +
        " observed=" + (observed ? "ADMIT" : "REFUSE") + " " + (ok ? "OK" : "MISMATCH") +
        " :: " + c[1]);
});
print("W1-PROBE-TOTAL cases=" + cases.length + " mismatches=" + failed);
