# W8 — Native qualification at commit 2fe05f6

Subject commit: `2fe05f6543d873f54d5103a341822ea002b77e1a`
Host: laboratory Linux host `root@192.168.50.201` (Nim 2.2.4, amd64)
Source tree: `git archive` of the subject commit, extracted to `/root/irk-w8-src`

## Results (terminal conclusions recorded)

- `tools/build.sh`: exit 0. Produced `build/ironkeeper` (4,122,064 bytes),
  `build/ironkeeper-testing` and the test binaries.
- `build/unit_tests` (compiled by `tools/build.sh` with `-d:ironkeeperTestSeams`):
  exit 0, ending `ok unit-suites`. Notably `service-evidence-finalization`
  (169 checks) and `diagnostic-visualization` (97 checks) pass.
- `build/contract_tests`: exit 0, ending `ok contract-suites`
  (`contracts` 90 checks, `version-contract` 6 checks).

Logs: `w8-native-build.log`, `w8-native-unit-suite.log`,
`w8-native-contract-suite.log`.

Note: an ad-hoc `nim c -r` of the unit suite without
`-d:ironkeeperTestSeams` fails to compile `selectDeviceTransportForWitness`,
which is defined only under that define. The repository's gate
(`tools/build.sh`, `tools/gate_build_test.sh`) passes the define; the run
recorded here uses the gate-built binary.

## Qualification toolchain (bounded environment blockers)

- `check-jsonschema`: ABSENT on the host — independent schema validation was
  not executable.
- `gitleaks`: ABSENT on the host — secret scanning was not executable.

These are qualifications-toolchain absences, not product defects.

## Not executed in this bounded run

- The operational/live HTTP and device campaign (`tests/operational/w2_witness.py`)
  requires a live service and the SAS device environment; it was not executed.
- Automated browser qualification was not executed. The frontend witnesses ran
  under the JXA DOM shim against the `served-dashboard.js` regenerated from the
  corrected Nim source (`f01_f02_witness.js` 19/0; `frontend_witnesses.js` 53/0).
  An operator browser-acceptance handoff remains.

## Epic board

The task work ledger records W1–W8 for this ACT. The repository contains no
separate epic-board file; the durable board is the task work ledger.
