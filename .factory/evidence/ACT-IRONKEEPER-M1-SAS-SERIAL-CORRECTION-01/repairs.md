# The repairs of the subject

## The production code

| File | Change |
|---|---|
| `src/ironkeeper/storage/vpdunit.nim` (new) | the decoding of a cached vital product data page 0x80: the page code, the declared payload length, the available bytes and the text representation are validated, and the padding of the payload is removed |
| `src/ironkeeper/storage/unitserial.nim` (new) | the protocol-specific selection of the unit serial: ATA keeps its own semantics, SCSI and SAS use the genuine unit-serial observations, NVMe keeps the controller serial in the controller namespace |
| `src/ironkeeper/storage/sysfs.nim` | the transport is decided before the serial is read; the unit serial is selected through the new module; the cached page 0x80 of the SCSI device directory is read |
| `src/ironkeeper/storage/types.nim` | the serial observation with its provenance, the provenance of the effective serial and the list of the genuine observations |
| `src/ironkeeper/storage/identity.nim` | the provenance of the serial identifier is preserved, and two genuine observations of the same serial number are compared: a disagreement is an explicit identity contradiction |

The world-wide-name reconciliation is **unchanged**. The comparison of
the tool-reported identity is **unchanged**. The continuation authority
is **unchanged**.

## The tests and the fixtures

| File | Change |
|---|---|
| `tests/unit/storage_scsi_serial_tests.nim` (new) | the unit witnesses of the protocol-specific serial discovery |
| `tests/unit/all_unit_tests.nim` | the registration of the new suite |
| `tests/unit/storage_tests.nim` | the synthetic udev record of the unit carries the **unit** serial, so that the duplicated-serial witness holds through a genuine unit serial |
| `tests/integration/storage_cli_tests.nim` | the compiled-CLI witnesses of the inventory, of the attribution and of the continuation |
| `tests/fixtures/storage/sys/class/block/sdz` (new) | the synthetic unit of the live counterexample, with its cached page 0x80 |
| `tests/fixtures/storage/sys/class/block/sdy` (new) | a unit whose two genuine serial sources disagree |
| `tests/fixtures/storage/sys/class/block/sdx` (new) | a unit without any genuine serial observation |
| `tests/fixtures/storage/sys/class/block/sdw` (new) | a unit whose cached page 0x80 is malformed |
| `tests/fixtures/storage/sys/class/block/sdv` (new) | the quarantined unit whose tools cannot open the device |
| `tests/fixtures/storage/run/udev/data/b8:352` … `b8:416` (new) | the udev records of the synthetic units |
| `tests/fixtures/storage/run/udev/data/b8:16` … `b8:256` | the unit serial of the existing SCSI units |
| `tests/fixtures/storage/tools/smartctl` | the responses of the synthetic unit and of the quarantined unit |
| `tests/fixtures/storage/tools/sg_readcap` | the response of the quarantined unit |

## The gates and the documentation

| File | Change |
|---|---|
| `tools/gate_storage_non_vacuity.sh` | the reversal of the unit-serial selection |
| `docs/adr/0012-protocol-specific-unit-serial-discovery.md` (new) | the decision |
| `docs/architecture/storage-observation.md` | the rule of the unit serial number |
| `docs/architecture/overview.md` | the new modules of the identity subsystem |
| `EPICS.md` | the board |

## What was not changed

* No architecture change, no new subsystem, no validator change and no
  dependency change.
* The non-vacuity matrix was not expanded: the gate gained **one**
  mutation, the one of this ACT.
* The ATA and the NVMe semantics are unchanged, and the existing
  fixtures of both are unchanged.
* The world-wide-name reconciliation, the tool-identity reconciliation
  and the continuation authority are unchanged.

## The correction of the wire format of the cached page

The correction of this ACT is the correction of the **wire format** of
the cached page 0x80 and of the **boundary** at which it is read.

| File | Change |
|---|---|
| `src/ironkeeper/storage/vpdunit.nim` | the header of a vital product data page is **four bytes**: the page code is the second byte, the declared payload length is the two bytes that follow it and the payload starts after the header. The invented three byte header is refused and is not a compatibility format. The padding removal and the printable-text validation are unchanged |
| `src/ironkeeper/storage/sysfs.nim` | the protocol-specific serial selection moved to its own boundary, so that the cached page is read and consumed independently of the availability of the udev record. The read is bounded to `MaxCachedPageBytes + 1` bytes instead of a size check followed by an unbounded `readFile`. The transport classification, the ATA semantics and the NVMe semantics are unchanged |
| `tests/unit/storage_scsi_serial_tests.nim` | every fixture constant uses the four byte header; the invented three byte header is a witness of its own; the truncated, the oversized, the wrong page and the invalid text cases are witnessed; a cached page without a udev record is discovered |
| `tests/fixtures/storage/sys/class/block/sdz/device/vpd_pg80` | the cached page of the synthetic unit, in the four byte header form |
| `tests/fixtures/storage/sys/class/block/sdy/device/vpd_pg80` | the cached page that contradicts the udev unit serial, in the four byte header form |
| `tests/fixtures/storage/sys/class/block/sdw/device/vpd_pg80` | the malformed cached page, in the four byte header form |
| `docs/adr/0013-four-byte-header-of-the-cached-vpd-page.md` (new) | the decision |
| `docs/architecture/storage-observation.md` | the header of the cached page and the boundary of its read |
| `.github/workflows/ci.yml` | the identity of the qualified executable is published as an annotation of the job, so that the digest of the artefact can be read without an authenticated download of it. The annotation reports what the job has already computed and decides nothing |
| `.factory/evidence/ACT-IRONKEEPER-M1-SAS-SERIAL-CORRECTION-01/live-requalification.md` | the passive runbook inspects the cached sysfs page instead of issuing an active `sg_inq` inquiry |
