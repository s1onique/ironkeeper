/* Documents in the shapes the **service serializer** publishes.
 *
 * The members and their names are taken from the diagnostic report contract and
 * from the corrected interpretation the release candidate produces for the
 * historical receipt, so the frontend is driven by the shapes it actually
 * receives rather than by shapes invented for the test.
 */
var ACQUISITION = {
  evidence_state: "partial",
  acquisition_complete: false,
  event_count: 41,
  page_count: 1,
  captured_bytes: "1024",
  declared_bytes: "49172",
  unretrieved_bytes: "48148",
  accumulated_power_on_hours: "94",
  accumulated_power_on_remainder_minutes: "7",
  evidence_reason: "the page declared 49172 bytes and 1024 were acquired"
};

var PROVENANCE = {
  original: "the terminal receipt this service published",
  original_statement: "the exact stored bytes",
  derived: "an offline reinterpretation of those bytes",
  derived_statement: "not a fresh physical observation",
  observed_at: "2026-12-14T12:27:10Z"
};

var SELF_TEST = [{
  index: 1,
  state: "established",
  test: "background short self-test",
  result: "completed without error",
  result_class: "ok",
  power_on_hours: "3601",
  lba_first_failure: ""
}];

var EVENTS_41 = [];
for (var e = 0; e < 41; e += 1) {
  EVENTS_41.push({ index: e, lba: String(9000000000000000000 + e * 21950000000000),
                   accumulated_power_on_minutes: String(3600 + e),
                   sense_key: 3, asc: 17, ascq: 4,
                   reassign_status: "not_reassigned", recovered: true,
                   unresolved: false });
}

function diagnosticDetail(overrides) {
  var doc = {
    schema_version: 1,
    available: true,
    job_id: "job-20261214T122710Z-0001",
    provenance: PROVENANCE,
    acquisition: ACQUISITION,
    surface_coverage_distinction:
      "a partial diagnostic prefix is not a full-surface qualification",
    capabilities: [
      { name: "pending defect count", support: "observed_unsupported",
        status: "the subpage was rejected as unsupported" },
      { name: "background scan", support: "observed_supported",
        status: "the acquisition retained a prefix" }
    ],
    lifetime: { "power on hours": "3601", "grown defects": "2" },
    self_test_history: SELF_TEST,
    self_test_established: 1,
    self_test_unused_slots: 19,
    informational_exceptions: {
      page: "0x2f/0x00",
      outcome: "observed",
      parameter_present: true,
      asc: "0x00",
      ascq: "0x00",
      ascq_meaning_established: true,
      no_exception_reported: true,
      reported_exception: false,
      temperature: "29",
      temperature_unit: "C",
      temperature_raw_encoding: 29,
      detail: "the page reported no informational exception"
    },
    events: { page: 0, page_size: 50, page_count: 1, returned: 41,
              event_count: 41, events: EVENTS_41 },
    distributions: {
      available: true,
      mode: "observed_address_range",
      geometry_established: false,
      statement: "the distribution covers the observed address range, not " +
        "the entire medium",
      lba_bucket_basis: "twelve equal-width intervals of the observed " +
        "address range, not of the medium",
      lba_buckets: [{ from_lba: "9000000000000000000",
                      to_lba: "9000089759999000000", count: 41 }],
      operating_time_buckets: [{ from_minutes: "3600", from_hours: "60",
                                 from_remainder_minutes: "0", count: 41 }]
    }
  };
  if (overrides) {
    Object.keys(overrides).forEach(function (key) { doc[key] = overrides[key]; });
  }
  return doc;
}

var DERIVED_DOC = {
  schema_version: 1,
  available: true,
  state: "bound",
  origin: "offline_reinterpretation",
  offline: true,
  binding: {
    source_receipt_sha256:
      "61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f",
    original_receipt_available: true
  },
  original: {
    receipt_sha256:
      "61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f",
    job_id: "job-20261214T122710Z-0001",
    observed_at: "2026-12-14T12:27:10Z",
    modified: false
  },
  decoder: {
    identity: "irk-scsi-diagnostic-offline-v1",
    implementation_commit: "3e0a51239ce24ec349eafa65ff1fbf9e60543c29",
    implementation_commit_established: true,
    interpretation_timestamp: "2026-12-14T19:51:56Z",
    interpretation_timestamp_established: true
  },
  corrected_observations: {
    background_scan: { captured_bytes: 1024, declared_total_bytes: 49172,
                       unretrieved_bytes: 48148, events: 41,
                       events_complete: false },
    pending_defects: { count: "", count_observed: false,
                       support: "observed_unsupported" },
    informational_exceptions: { asc: "0x00", ascq: "0x00",
                                temperature: "29", temperature_unit: "C",
                                no_exception_reported: true },
    self_test: { slots: 20, established: 1, unused_slots: 19,
                 complete: true }
  },
  historical_decoder_limitations: [],
  remaining_limitations: ["this reinterpretation establishes no media verdict"]
};
