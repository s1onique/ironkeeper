## Aggregated unit test suite.
##
## Each module exposes a `runSuite()` procedure that prints its own summary
## and returns a process exit code. The aggregator runs them all and fails
## if any of them fails.

import attestation_qualification_tests
import attestation_surface_tests
import boundedread_tests
import cli_args_tests
import config_semantics_tests
import dashboard_badge_tests
import dashboard_operation_tests
import diagnostic_visualization_tests
import outputbounds_tests
import qualification_tests
import schemapolicy_tests
import service_bounded_evidence_tests
import service_jobs_tests
import service_diagnostic_tests
import service_diagnostic_submission_tests
import service_disposition_tests
import service_durability_tests
import service_evidence_finalization_tests
import service_units_tests
import storage_blkid_native_tests
import storage_coverage_tests
import storage_devicehandle_tests
import storage_invariant_tests
import storage_native_tests
import storage_ownership_tests
import storage_provider_merge_tests
import storage_zfs_tests
import storage_profiles_tests
import storage_scsi_protocol_tests
import storage_scsi_diagnostic_correction_tests
import storage_scsi_serial_tests
import storage_tests
import storage_witness_tests
import strictjson_tests
import validator_tests

proc main(): int =
  var failures = 0
  failures += attestation_qualification_tests.runSuite()
  failures += attestation_surface_tests.runSuite()
  failures += boundedread_tests.runSuite()
  failures += cli_args_tests.runSuite()
  failures += config_semantics_tests.runSuite()
  failures += dashboard_badge_tests.runSuite()
  failures += dashboard_operation_tests.runSuite()
  failures += diagnostic_visualization_tests.runSuite()
  failures += outputbounds_tests.runSuite()
  failures += qualification_tests.runSuite()
  failures += schemapolicy_tests.runSuite()
  failures += service_bounded_evidence_tests.runSuite()
  failures += service_jobs_tests.runSuite()
  failures += service_diagnostic_tests.runSuite()
  failures += service_diagnostic_submission_tests.runSuite()
  failures += service_disposition_tests.runSuite()
  failures += service_durability_tests.runSuite()
  failures += service_evidence_finalization_tests.runSuite()
  failures += service_units_tests.runSuite()
  failures += storage_blkid_native_tests.runSuite()
  failures += storage_coverage_tests.runSuite()
  failures += storage_devicehandle_tests.runSuite()
  failures += storage_invariant_tests.runSuite()
  failures += storage_native_tests.runSuite()
  failures += storage_ownership_tests.runSuite()
  failures += storage_provider_merge_tests.runSuite()
  failures += storage_zfs_tests.runSuite()
  failures += storage_profiles_tests.runSuite()
  failures += storage_scsi_protocol_tests.runSuite()
  failures += storage_scsi_diagnostic_correction_tests.runSuite()
  failures += storage_scsi_serial_tests.runSuite()
  failures += storage_tests.runSuite()
  failures += storage_witness_tests.runSuite()
  failures += strictjson_tests.runSuite()
  failures += validator_tests.runSuite()
  if failures == 0:
    echo "ok   unit-suites"
    return 0
  echo "FAIL unit-suites (", failures, " suite(s) failed)"
  return 1

when isMainModule:
  quit(main())
