# W0 — Repository reconciliation and physical evidence oracle

ACT: ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-EVIDENCE-CORRECTION-01

## Repository identity

| Fact | Value |
| --- | --- |
| Branch | `act/ironkeeper-device-ownership-safety-01` |
| ENTRY_HEAD | `49c51e435a72fb29b2ca8c71f755231f4f61596b` |
| Worktree at entry | clean (no tracked modifications) |

## Physical receipt oracle

| Fact | Value |
| --- | --- |
| Receipt path | `.factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-PHYSICAL-COMMISSIONING-01/receipt/terminal.json` |
| Receipt SHA-256 at entry | `61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f` |
| Receipt SHA-256 re-verified | `61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f` (byte-for-byte match) |
| Receipt size | 65065 bytes |
| Job identity | `job-20261214T122710Z-0001` |
| Media verdict (historical) | `null` (INCOMPLETE) |

The receipt was **not modified**: the digest observed before extraction and after
extraction is identical.

## Extracted command responses (immutable source values)

| Command | Page | Requested | Available | Residual | Outcome |
| --- | --- | --- | --- | --- | --- |
| cmd-9 | `0x10/0x00` | 1024 | 404 | 620 | observed |
| cmd-10 | `0x15/0x00` | 1024 | 1024 | 0 | truncated |
| cmd-11 | `0x15/0x01` | 1024 | 0 | 1024 | device_rejected |
| cmd-13 | `0x2F/0x00` | 1024 | 16 | 1008 | observed |

## Deterministic regression fixture

`tests/fixtures/diagnostics/physical-diagnostic-20261214T122710Z.json`
(fixture SHA-256 `6445a1c02d9d73ab0d5c66a34fe356d42e63c610a5d672966f74b9bcb7eb9e03`,
6.6 KiB). It carries:

* the source receipt path, its SHA-256 and its byte length;
* the job and campaign identity and the observation instant;
* per command: `id`, command text, CDB, timeout, ioctl/scsi/host/driver status,
  residual, support, outcome, requested/available/raw lengths, raw and retained
  digests, sense bytes, the verbatim `raw_hex`, the truncation flag, the
  timestamp and the decoder identity.

Only the four commands the correction depends on are duplicated; the remaining
receipt bytes stay in the single authoritative receipt file.

## Defects established through the production decoding boundary

The incumbent decoders were run over the extracted bytes with the scratch probe
`w0-reproduction-probe.nim.txt`; the raw output is `w0-incumbent-decode.txt`.

### F01 — REPRODUCED: acquisition-limited background-scan response classified malformed

`parseLogPage(raw, 0x15, 0x00)` over cmd-10 establishes
`declaredLength=49168`, `availableLength=1020`, `truncated=true`, and also
`malformed=true` with `problem="parameter 0x002A runs past the end of the page"`.
`decodeBackgroundScan` therefore returns `outcome=malformed`, not `truncated`.

The declared complete response is 49172 bytes; Ironkeeper requested 1024 and
received 1024. The device answered correctly at the transport level
(`scsi_status=0`, `residual=0`). The condition is an **acquisition** limitation,
yet it surfaces as device-data malformation.

### F02 — REPRODUCED: unused self-test slots interpreted as completed tests

`decodeSelfTestHistory` over cmd-9 returns `entries=20`, and every entry carries
`result=completed`. Only slot 1 is a real result
(`background_long`, `poh=34063`); slots 2–20 carry an all-zero sixteen-byte
payload with a valid parameter code (`0x0002`–`0x0014`), control `0x03` and
length `16`. The decoder counts allocated slots as established tests.

### F03 — REPRODUCED: standard informational-exceptions page not decoded

`parseLogPage(raw, 0x2f, 0x00)` over cmd-13 parses the page structurally —
one parameter `code=0x0000`, `control=0x03`, `len=8`,
`data=00001D4443000000` — but the composition carries only the limitation
"this decoder does not read the informational exceptions log page". No
ASC/ASCQ/temperature is decoded, and the plan names the page `vendor_page_2f`.

### F04 — REPRODUCED: inconsistent completeness and evidence semantics

1. The outer capability record for `0x15/0x00` reports `outcome=truncated`,
   while the nested `decodeBackgroundScan` for the same response reports
   `malformed`: the two levels contradict each other (W1.4 forbids this).
2. The historical receipt reports `evidence_complete=true` while the
   background-scan event roster is `events_complete=false` and completeness is
   `partial`; retention completeness and diagnostic completeness are conflated.
3. Nineteen unused self-test slots contribute to health-assessment counts via
   `result=completed` (see F02).
4. `pending_defects` correctly stays `device_rejected`/unavailable — this part is
   **not** a defect and is conserved (W4.3).

## Contradictions recorded

None. Every proposed defect in W0 was reproduced by execution; no RED was
manufactured and none was contradicted.
