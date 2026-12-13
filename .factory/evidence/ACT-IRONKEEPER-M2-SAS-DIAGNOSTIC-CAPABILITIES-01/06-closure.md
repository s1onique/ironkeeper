# W7 — Closure

ACT: ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-CAPABILITIES-01 (CONTINUATION-01)

Entry HEAD: `aab1507a120b84928b721802ff5d40296a64ebf8`
Qualified commit: `16a2ab41c3bb2d571b7733721c41a708de758758`
Branch: `act/ironkeeper-device-ownership-safety-01`
Production subject of the historical campaign: `8a20f589` (unchanged)

Disposition: **SAS_DIAGNOSTIC_IMPLEMENTATION_INCOMPLETE**

The protocol layer is corrected and natively qualified. The service
integration is *not* landed: there is no authorised diagnostic executor, so
the diagnostic operation is unadvertised rather than partially exposed, and
no physical diagnostic command was issued.

## 1. F01–F14 correction matrix

| Finding | Correction in the committed subject | Witness |
| --- | --- | --- |
| F01 LOG SENSE | ten-byte CDB: length 10, PC 1 in byte 2, subpage in byte 3, parameter pointer 0, reserved byte 6 = 0, allocation length in bytes 7–8, control 0, SP clear | `cdbWitnesses` (golden `4d00400000000000fc00`, `4d0040ff00000003fc00`, `4d005501000000040000`, `4d005500000000040000`, `4d004300000000123400`) |
| F02 transport authority | `BuiltCommand` fields private; `validateCdb` is the single execution-boundary authority; `accepted()` runs before buffer allocation and ioctl; LOG SELECT `0x4c` refused | `authorityWitnesses` |
| F03 sense and transfer | response-code masking, fixed ASC/ASCQ at 12/13, descriptor ASC/ASCQ at **2/3**, declared additional length honoured, distinct classes for invalid command / invalid field / sequence error / invalid message / transport failure / deferred | `senseWitnesses`, `transferWitnesses` |
| F04 background scan | 20-byte minimum payload; minutes 0–3; reassignment status = high nibble of byte 4; sense key = low nibble; ASC 5; ASCQ 6; LBA 12–19; `0x07` no longer reads as "recovered" | `backgroundScanWitnesses`, `backgroundScanNegativeWitnesses` |
| F05 enumeration | dedicated supported-page / supported-subpage grammar, SPF and pair-boundary validation, unhonoured enumeration invents no pair, direct observation records support | `advertisementWitnesses` |
| F06/F07 numerics | temperature at data byte 1 with `0x00` → zero and `0xff` → not available; counters length-aware and unsigned | `temperatureWitnesses`, `counterWitnesses` |
| F08/F10 completeness | attempted / completed / structurally valid / observed / unsupported / complete are separate; malformed, truncated, unavailable, refused and unattempted never satisfy completeness; truncated list keeps its own count only | `reportWitnesses` |
| F09 raw evidence | one `CommandEvidence` per observation: exact CDB, allocation, timeout, ioctl result and errno, SCSI/host/driver status, residual, received length, sense, whole + retained SHA-256, decoder identity, per-command instant; survives `toJson` | `reportWitnesses` |
| F11 self-test history | parameter list, page `0x10`, codes `0x0001`–`0x0014`, 16-byte data, all-ones LBA sentinel → no LBA; reading never starts a test | `selfTestWitnesses` |
| F12 comparison authority | the incumbent identity-bound counter comparison is reused; the duplicate comparison in `scsiltl.nim` is deleted | `counterWitnesses`, `reportWitnesses` |
| F14 scope | PHY/device-health/grown-defect collection reused; informational-exception limits stated rather than invented | `reportWitnesses` |

## 2. Golden-byte and decoder witness results (native Linux)

`ok scsi_protocol_witnesses (197 checks, 3 ms)` on `root@192.168.50.201`
(Linux 7.0.2-6-pve, x86_64, Nim 2.2.4) with the real `when defined(linux)`
SG_IO branch compiled and executed.

The native build found a defect that Darwin `nim check` could not:
`scsitransport.nim` used `SG_DXFER_FROM_DEVICE`, which does not exist in
`scsi/sg.h` (`SG_DXFER_FROM_DEV` does). The Linux branch had therefore never
compiled. Corrected at `src/ironkeeper/storage/scsitransport.nim:320`.

## 3. Non-vacuity results (each reversal applied, run, restored)

| Reversal | Native result |
| --- | --- |
| R1 allocation field moved from bytes 7-8 to 6-7 | `FAIL scsi_protocol_witnesses (20 of 197 checks failed)` |
| R2 SP set on the LOG SENSE command | `FAIL (20 of 197 checks failed)` |
| R3 descriptor ASC/ASCQ read at 12/13 | `FAIL (3 of 197 checks failed)` |
| R4 background-event sense key read from byte 5 | `FAIL (2 of 197 checks failed)` |
| R5 `0xff` temperature admitted as an observation | `FAIL (2 of 197 checks failed)` |
| R6 dispatch separation reversed | `FAIL service-jobs/executor-separation (7 of 13 checks failed)` |

All six were restored; the post-restore native runs are the passing results
above. One witness repair was required to make the reversals informative
instead of fatal: the CDB witnesses aborted on `doAssert`, and `cdbText` now
reports `<refused: no command bytes>` when the closed validator refuses.

## 4. Native aggregate suite

`tests/unit/all_unit_tests.nim` did not include the new suite; it now imports
and runs `storage_scsi_protocol_tests`. One aggregate native run, exit code 0,
every suite `ok`, including `ok scsi_protocol_witnesses (197 checks)`,
`ok service-jobs/executor-separation (13 checks)`, `ok service-jobs/custody`
(17 checks), `ok storage-native (80 checks)` and `ok unit-suites`.

## 5. Committed identity

`16a2ab41c3bb2d571b7733721c41a708de758758`, 17 files, +4631/-3, staged with
explicit pathspecs only. `sas-used-v2` remains **proposed and inactive**: it
appears only in `05-capability-aware-profile-proposal.md`, and
`git diff aab1507..HEAD -- src/ironkeeper/storage/profiles.nim schemas` is
empty. The historical `sas-used-v1` verdict is untouched.

## 6. Deployment and physical witness

No deployment and no physical diagnostic command. Nothing was built for
production and the control plane was not restarted. The operation this ACT
would deploy has no executor, so deploying it would change production without
adding a capability.

## 7. Operator authorization

**Not requested and not granted.** The predecessor identified the target as
WWN `naa.5000c50059ad07db`, serial `6XS362L10000B2399EB6`, model
`IBM-ESXS ST9900805SS`, with a proposed 10-minute window and an explicit wake
decision. Asking for that authorization now would be wrong: the diagnostic
operation does not exist in the build, so an approval could not be honoured.

## 8. Physical diagnostic report

None. No report was produced, and no surface read, self-test, background-scan
activation, counter reset or parameter save occurred in this ACT.

## 9. Pending-defect capability diagnosis

No new device observation was made, so no capability conclusion is stated
here. The protocol layer can now distinguish the cases that matter: a current
ILLEGAL REQUEST / ASC `0x20` on a validated request supports an unsupported
page conclusion, `0x24`/`0x26` do not, and a transport failure or an
unavailable enumeration establishes nothing. Turning that into a statement
about `naa.5000c50059ad07db` requires the executor and the authorised
operation.

## 10. Background-scan and lifetime observations

None new. The background-scan decoder is corrected and witnessed against
hand-computed SBC layouts, and the historical surface-read receipt and
INCOMPLETE media verdict of the original campaign are preserved unmodified.

## 11. Original physical campaign conservation

Preserved: production remains at `8a20f589`, the original physical
surface-read receipt and its INCOMPLETE media verdict are unchanged, and no
historical evidence was modified, moved or re-derived.

## 12. Exact remaining blocker

Two prerequisites, in order:

1. **The atomic integration increment.** `sas_diagnostics` needs an
   authorised executor built on the incumbent admission path (maintenance
   authority, guard admission, stable medium identity, reservation namespace,
   read-only verified handle, wake policy, custody, cancellation,
   remaining-window bound), an immutable diagnostic receipt and the RPC/HTTP
   exposure of the report, landed as one increment and then qualified
   natively. The dispatch hazard is already closed: `service/executor.nim`
   owns a closed table of `surface_read` and `media_qualification`, the worker
   selects from it before opening anything, and `sas_diagnostics` selects no
   executor at all.
2. **Operator authorization** for one bounded diagnostic operation on
   `naa.5000c50059ad07db` (10 minutes, explicit wake decision), which can only
   be requested once (1) exists.

Nothing in this document claims a capability the committed subject does not
exhibit.

